import Foundation
import AppKit
import Observation

@MainActor
@Observable
public final class WindowRouter {
    public static let shared = WindowRouter()
    public static let showDockIconWhenClosedDefaultsKey = "agymg.showDockIconWhenClosed"

    @ObservationIgnored
    private let userDefaults: UserDefaults
    @ObservationIgnored
    private let usesStandardDefaults: Bool
    @ObservationIgnored
    private nonisolated(unsafe) var willCloseObserver: NSObjectProtocol?
    @ObservationIgnored
    private nonisolated(unsafe) var didBecomeKeyObserver: NSObjectProtocol?
    @ObservationIgnored
    public var activationPolicyHandler: ((NSApplication.ActivationPolicy) -> Void)?

    public var openControlCenter: (() -> Void)?
    public var onToggleQuickSwitcher: (@MainActor () -> Void)?
    public var focusSearchToken: UUID = UUID()
    public var isOmniImportPresented: Bool = false
    public var toggleInspectorToken: UUID = UUID()
    public var isFeatureGuidePresented: Bool = false
    public var featureGuideInitialTab: FeatureGuideTab = .howItWorks

    /// When `false` (Menu Bar First default), `agymg` runs quietly in `.accessory` mode
    /// and only elevates to `.regular` while the Control Center window is open.
    public var showDockIconWhenClosed: Bool {
        didSet {
            if !usesStandardDefaults || !PathConstants.isRunningUnderTests {
                userDefaults.set(showDockIconWhenClosed, forKey: Self.showDockIconWhenClosedDefaultsKey)
            }
            syncActivationPolicyForCurrentWindows()
        }
    }

    public init(userDefaults: UserDefaults = .standard, observeWindowLifecycle: Bool = true) {
        self.userDefaults = userDefaults
        self.usesStandardDefaults = (userDefaults === UserDefaults.standard)
        self.showDockIconWhenClosed = (userDefaults.object(forKey: Self.showDockIconWhenClosedDefaultsKey) as? Bool) ?? false

        if observeWindowLifecycle && !PathConstants.isRunningUnderTests {
            installWindowLifecycleObservers()
        }
    }

    deinit {
        if let willCloseObserver {
            NotificationCenter.default.removeObserver(willCloseObserver)
        }
        if let didBecomeKeyObserver {
            NotificationCenter.default.removeObserver(didBecomeKeyObserver)
        }
    }

    private func installWindowLifecycleObservers() {
        if willCloseObserver == nil {
            willCloseObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.willCloseNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let closingWindow = notification.object as? NSWindow else { return }
                MainActor.assumeIsolated {
                    self?.handleWindowWillClose(closingWindow)
                }
            }
        }
        if didBecomeKeyObserver == nil {
            didBecomeKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let keyWindow = notification.object as? NSWindow else { return }
                MainActor.assumeIsolated {
                    self?.handleWindowDidBecomeKey(keyWindow)
                }
            }
        }
    }

    private func applyActivationPolicy(_ policy: NSApplication.ActivationPolicy, app: NSApplication = .shared) {
        if let activationPolicyHandler {
            activationPolicyHandler(policy)
            return
        }
        guard !PathConstants.isRunningUnderTests else { return }
        if app.activationPolicy() != policy {
            app.setActivationPolicy(policy)
        }
    }

    public func applyInitialActivationPolicy(app: NSApplication = .shared) {
        applyActivationPolicy(showDockIconWhenClosed ? .regular : .accessory, app: app)
    }

    public func syncActivationPolicyForCurrentWindows(app: NSApplication = .shared) {
        if showDockIconWhenClosed {
            applyActivationPolicy(.regular, app: app)
        } else if !hasAnyAppWindowOpen(in: app) {
            applyActivationPolicy(.accessory, app: app)
        }
    }

    public func handleSettingsWindowDidAppear(in app: NSApplication = .shared) {
        dismissPopover(in: app)
        applyActivationPolicy(.regular, app: app)
        if !PathConstants.isRunningUnderTests, !app.isActive {
            app.activate(ignoringOtherApps: true)
        }
    }

    public func handleWindowDidBecomeKey(_ window: NSWindow, in app: NSApplication = .shared) {
        if isSettingsWindow(window) {
            handleSettingsWindowDidAppear(in: app)
        }
    }

    public func handleWindowWillClose(_ closingWindow: NSWindow, in app: NSApplication = .shared) {
        guard isControlCenterWindow(closingWindow) || isSettingsWindow(closingWindow),
              !showDockIconWhenClosed else {
            return
        }
        guard !hasAnyAppWindowOpen(excluding: closingWindow, in: app) else { return }
        applyActivationPolicy(.accessory, app: app)
    }

    public func isSettingsWindow(_ window: NSWindow) -> Bool {
        guard window.level != .statusBar,
              !window.className.contains("MenuBar"),
              !window.className.contains("Popover") else {
            return false
        }
        if window is NSOpenPanel || window is NSSavePanel {
            return false
        }
        if window is NSPanel, window.level == .floating {
            return false
        }
        if let id = window.identifier?.rawValue {
            if id == "control-center" || id.contains("control-center") {
                return false
            }
            if id == "com_apple_SwiftUI_Settings_window" || id.contains("SwiftUI_Settings") {
                return true
            }
        }
        return window.title == "Settings" || window.title == "Preferences"
    }

    public func findSettingsWindow(in app: NSApplication = .shared) -> NSWindow? {
        app.windows.first { window in
            guard window.isVisible || window.isMiniaturized else { return false }
            return isSettingsWindow(window)
        }
    }

    public func hasAnyAppWindowOpen(excluding excludedWindow: NSWindow? = nil, in app: NSApplication = .shared) -> Bool {
        app.windows.contains { window in
            window !== excludedWindow
                && (window.isVisible || window.isMiniaturized)
                && (isControlCenterWindow(window) || isSettingsWindow(window))
        }
    }

    public func dismissPopover(in app: NSApplication = .shared) {
        for window in app.windows where window.isVisible && (window.level == .statusBar || window.className.contains("MenuBar") || window.className.contains("Popover")) {
            window.orderOut(nil)
        }
    }

    public func isControlCenterWindow(_ window: NSWindow) -> Bool {
        // Exclude status bar items, popovers, menus, and floating HUD panels
        guard window.level != .statusBar,
              !window.className.contains("MenuBar"),
              !window.className.contains("Popover") else {
            return false
        }

        // Exclude open/save dialog panels and floating quick-switcher panels
        if window is NSOpenPanel || window is NSSavePanel {
            return false
        }
        if window is NSPanel, window.level == .floating {
            return false
        }

        // 1. Primary check: SwiftUI Window Scene Identifier ("control-center")
        if let id = window.identifier?.rawValue, id == "control-center" || id.contains("control-center") {
            return true
        }

        // Exclude standalone Settings / Preferences window (only if NOT control-center)
        if window.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" || (window.title == "Settings" && window.identifier?.rawValue != "control-center") {
            return false
        }

        // 2. Secondary check: Default or legacy window titles
        if window.title == "agymg" || window.title.contains("agymg") || window.title.contains("Control Center") {
            return true
        }

        // 3. Tertiary check: Dynamic Navigation Section titles set by ControlCenterView
        let knownNavTitles = [
            "Master Vault",
            "Global Core",
            "Plugins Catalog",
            "System Built-ins",
            "Skill Editor",
            "Sync Engine Logs",
            "Sync Engine Status",
            "MCP Servers",
            "Skills",
            "Plugins",
            "Health",
            "Health & Diagnostics"
        ]
        if knownNavTitles.contains(where: { window.title.hasPrefix($0) }) {
            return true
        }

        return false
    }

    public func findControlCenterWindow(in app: NSApplication = .shared) -> NSWindow? {
        app.windows.first { window in
            // Must be currently open (either visible on screen or miniaturized in the Dock)
            guard window.isVisible || window.isMiniaturized else { return false }
            return isControlCenterWindow(window)
        }
    }

    public func triggerOpen(in app: NSApplication = .shared) {
        dismissPopover(in: app)

        if let existing = findControlCenterWindow(in: app) {
            applyActivationPolicy(.regular, app: app)
            if !PathConstants.isRunningUnderTests {
                app.activate(ignoringOtherApps: true)
            }
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.makeKeyAndOrderFront(nil)
            existing.orderFrontRegardless()
        } else if let openControlCenter {
            applyActivationPolicy(.regular, app: app)
            if !PathConstants.isRunningUnderTests {
                app.activate(ignoringOtherApps: true)
            }
            openControlCenter()
        }
    }

    public func toggleQuickSwitcher() {
        GuidanceStore.shared.markMilestone(.triedQuickSwitcher)
        dismissPopover()
        onToggleQuickSwitcher?()
    }

    public func requestSearchFocus() {
        focusSearchToken = UUID()
    }

    public func requestOmniImport(openControlCenterIfNeeded: Bool = true) {
        isOmniImportPresented = true
        if openControlCenterIfNeeded {
            triggerOpen()
        }
    }

    public func requestFeatureGuide(
        tab: FeatureGuideTab = .howItWorks,
        openControlCenterIfNeeded: Bool = true
    ) {
        featureGuideInitialTab = tab
        isFeatureGuidePresented = true
        if openControlCenterIfNeeded {
            triggerOpen()
        }
    }

    public func requestToggleInspector() {
        GuidanceStore.shared.markMilestone(.checkedHealthOrInspector)
        toggleInspectorToken = UUID()
    }

    // MARK: - Backward-Compatible Static Convenience API

    public static var openControlCenter: (() -> Void)? {
        get { shared.openControlCenter }
        set { shared.openControlCenter = newValue }
    }

    public static var onToggleQuickSwitcher: (@MainActor () -> Void)? {
        get { shared.onToggleQuickSwitcher }
        set { shared.onToggleQuickSwitcher = newValue }
    }

    public static func dismissPopover() {
        shared.dismissPopover()
    }

    public static func findControlCenterWindow(in app: NSApplication = .shared) -> NSWindow? {
        shared.findControlCenterWindow(in: app)
    }

    public static func triggerOpen() {
        shared.triggerOpen()
    }

    public static func toggleQuickSwitcher() {
        shared.toggleQuickSwitcher()
    }

    public static func requestSearchFocus() {
        shared.requestSearchFocus()
    }

    public static func requestOmniImport(openControlCenterIfNeeded: Bool = true) {
        shared.requestOmniImport(openControlCenterIfNeeded: openControlCenterIfNeeded)
    }

    public static func requestFeatureGuide(
        tab: FeatureGuideTab = .howItWorks,
        openControlCenterIfNeeded: Bool = true
    ) {
        shared.requestFeatureGuide(tab: tab, openControlCenterIfNeeded: openControlCenterIfNeeded)
    }

    public static func requestToggleInspector() {
        shared.requestToggleInspector()
    }
}
