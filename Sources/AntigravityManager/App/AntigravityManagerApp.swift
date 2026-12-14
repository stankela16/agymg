import SwiftUI
import AppKit
import Darwin

/// Prevents duplicate GUI `agymg` instances from fighting over the menu bar item and Vault files.
public enum SingleInstanceGuard {
    public static func shouldTerminateDuplicate(
        matchingPIDs: [pid_t],
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> Bool {
        matchingPIDs.contains { $0 != currentPID }
    }

    @MainActor
    public static func existingRunningInstance(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> NSRunningApplication? {
        guard !PathConstants.isRunningUnderTests,
              let bundleId = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleId.isEmpty else {
            return nil
        }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
            .first { $0.processIdentifier != currentPID && !$0.isTerminated }
    }

    @MainActor
    @discardableResult
    public static func activateExistingInstanceIfNeeded(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        currentPID: pid_t = ProcessInfo.processInfo.processIdentifier
    ) -> Bool {
        guard let existing = existingRunningInstance(bundleIdentifier: bundleIdentifier, currentPID: currentPID) else {
            return false
        }
        existing.activate(options: [])
        return true
    }
}

@main
enum MainEntry {
    static func main() {
        let args = CommandLine.arguments
        if CLIRunner.shouldHandle(arguments: args) {
            let code = CLIRunner.runFromCommandLine(arguments: args)
            Darwin.exit(code)
        }
        let alreadyRunning = MainActor.assumeIsolated {
            SingleInstanceGuard.activateExistingInstanceIfNeeded()
        }
        if alreadyRunning {
            Darwin.exit(0)
        }
        AntigravityManagerApp.main()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu Bar First: stay in `.accessory` unless the user opted into keeping the Dock icon visible.
        WindowRouter.shared.applyInitialActivationPolicy()

        // Start system-wide Carbon global hotkey (safe no-op under XCTest).
        GlobalHotkeyManager.shared.start {
            WindowRouter.shared.toggleQuickSwitcher()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        WindowRouter.triggerOpen()
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        GlobalHotkeyManager.shared.unregister()
    }
}

struct AntigravityManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState: AppState
    @Environment(\.openWindow) private var openWindow

    init() {
        let state = AppState()
        _appState = State(initialValue: state)
        WindowRouter.shared.onToggleQuickSwitcher = { [weak state] in
            guard let state else { return }
            QuickSwitcherController.shared.toggle(state: state)
        }
    }

    var body: some Scene {
        // Menu Bar First: declare MenuBarExtra as the primary scene so login launches stay quiet in the menu bar.
        MenuBarExtra {
            MenuBarPopoverView(state: appState)
                .task {
                    setupWindowRouter()
                }
                .onAppear {
                    setupWindowRouter()
                    appState.setPulseUIActive(true)
                }
                .onDisappear {
                    appState.setPulseUIActive(false)
                }
        } label: {
            Group {
                if let icon = MenuBarIconProvider.icon(for: appState.menuBarStatusState) {
                    Image(nsImage: icon)
                } else {
                    Image(systemName: "bolt.shield")
                }
            }
            .accessibilityLabel(appState.menuBarTooltip)
            .help(appState.menuBarTooltip)
            .task {
                setupWindowRouter()
            }
        }
        .menuBarExtraStyle(.window)

        Window("agymg", id: "control-center") {
            ControlCenterView(state: appState)
                .task {
                    setupWindowRouter()
                }
                .onAppear {
                    setupWindowRouter()
                    appState.setPulseUIActive(true)
                }
                .onDisappear {
                    appState.setPulseUIActive(false)
                }
        }
        .commands {
            AntigravityCommands(state: appState)
        }

        Settings {
            SettingsView(state: appState)
                .onAppear {
                    setupWindowRouter()
                    WindowRouter.shared.handleSettingsWindowDidAppear()
                }
        }
    }

    private func setupWindowRouter() {
        let state = appState
        WindowRouter.shared.openControlCenter = {
            openWindow(id: "control-center")
        }
        WindowRouter.shared.onToggleQuickSwitcher = { [weak state] in
            guard let state else { return }
            QuickSwitcherController.shared.toggle(state: state)
        }
    }
}
