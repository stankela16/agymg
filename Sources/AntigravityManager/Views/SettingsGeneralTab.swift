import SwiftUI
import AppKit
import Carbon.HIToolbox
import ServiceManagement

@MainActor
private final class ShortcutEventMonitorBox {
    private nonisolated(unsafe) var eventMonitor: Any?

    deinit {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }

    func install(
        handler: @escaping @MainActor (_ isKeyDown: Bool, _ keyCode: UInt32, _ carbonModifiers: UInt32) -> Bool
    ) {
        remove()
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let isKeyDown = (event.type == .keyDown)
            let isFlagsChanged = (event.type == .flagsChanged)
            guard isKeyDown || isFlagsChanged else { return event }

            let keyCode = isKeyDown ? UInt32(event.keyCode) : 0
            let relevantFlags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let carbonMods = GlobalHotkeyShortcut.carbonModifiers(from: relevantFlags)

            let shouldConsume = MainActor.assumeIsolated {
                handler(isKeyDown, keyCode, carbonMods)
            }
            return shouldConsume ? nil : event
        }
    }

    func remove() {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
            eventMonitor = nil
        }
    }
}

public struct SettingsGeneralTab: View {
    @Bindable var state: AppState
    private let launchManager = LaunchAtLoginManager.shared
    private let hotkeyManager = GlobalHotkeyManager.shared

    @State private var isRecordingShortcut = false
    @State private var liveModifierSymbols = ""
    @State private var shortcutValidationMessage: String? = nil
    @State private var isHoveringRecorder = false
    @State private var monitorBox = ShortcutEventMonitorBox()
    @State private var didResetGuidanceTips = false
    @State private var resetFeedbackTask: Task<Void, Never>? = nil

    private static let modifierKeyCodes: Set<Int> = [
        kVK_Command,
        kVK_RightCommand,
        kVK_Shift,
        kVK_RightShift,
        kVK_Option,
        kVK_RightOption,
        kVK_Control,
        kVK_RightControl,
        kVK_CapsLock,
        kVK_Function
    ]

    public init(state: AppState) {
        self.state = state
    }

    public var body: some View {
        Form {
            startupAndPresenceSection
            quickSwitcherSection
            workflowAndNotificationsSection
            guidanceAndHelpSection
        }
        .formStyle(.grouped)
        .onAppear {
            launchManager.refresh()
        }
        .onDisappear {
            stopRecordingShortcut()
            resetFeedbackTask?.cancel()
        }
        .onChange(of: hotkeyManager.isEnabled) { _, enabled in
            if !enabled {
                stopRecordingShortcut()
            }
        }
    }

    // MARK: - Startup & Presence

    private var startupAndPresenceSection: some View {
        Section("Startup & Presence") {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                Toggle(isOn: Binding(
                    get: { launchManager.isEnabled },
                    set: { launchManager.isEnabled = $0 }
                )) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            Text("Launch at Login")
                                .font(DesignTokens.Typography.rowTitle)
                                .foregroundStyle(DesignTokens.ink)
                            if launchManager.status == .requiresApproval {
                                statusPill("Approval Needed", color: DesignTokens.Colors.statusWarning)
                            }
                        }
                        Text("Start agymg automatically in the menu bar when you sign in to macOS.")
                            .font(DesignTokens.Typography.rowSubtitle)
                            .foregroundStyle(DesignTokens.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .accessibilityLabel("Launch at Login")

                if launchManager.status == .requiresApproval {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(DesignTokens.Colors.statusWarning)
                        Text("Allow agymg in System Settings → Login Items to finish enabling.")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(DesignTokens.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: DesignTokens.Spacing.xs)
                        Button("Open Login Items…") {
                            launchManager.openSystemLoginItemsSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("Open Login Items in macOS System Settings")
                        .accessibilityLabel("Open System Settings Login Items")
                    }
                    .padding(DesignTokens.Spacing.xs)
                    .background(DesignTokens.Colors.statusWarningBg)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                }

                if launchManager.status == .notFound {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(DesignTokens.inkSecondary)
                        Text("Move agymg.app into /Applications (or run `agymg install-app`) to enable Launch at Login.")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(DesignTokens.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(DesignTokens.Spacing.xs)
                    .background(DesignTokens.surfaceContainer)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                }

                if let error = launchManager.lastErrorMessage {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(DesignTokens.Colors.statusError)
                        Text(error)
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(DesignTokens.Colors.statusError)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Toggle(isOn: $state.showDockIconWhenClosed) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text("Show Dock Icon When Closed")
                        .font(DesignTokens.Typography.rowTitle)
                        .foregroundStyle(DesignTokens.ink)
                    Text("Keep the agymg icon in the Dock even when Control Center is closed.")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(DesignTokens.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .accessibilityLabel("Show Dock Icon When Closed")
        }
    }

    // MARK: - Global Quick-Switcher

    private var quickSwitcherSection: some View {
        Section("Global Quick-Switcher") {
            Toggle(isOn: Binding(
                get: { hotkeyManager.isEnabled },
                set: { hotkeyManager.setEnabled($0) }
            )) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text("Enable Global Shortcut")
                        .font(DesignTokens.Typography.rowTitle)
                        .foregroundStyle(DesignTokens.ink)
                    Text("Summon the Quick-Switcher HUD from any app to toggle MCPs, skills, and workspaces.")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(DesignTokens.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .accessibilityLabel("Enable Global Shortcut")

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        Text("Quick-Switcher Shortcut")
                            .font(DesignTokens.Typography.rowTitle)
                            .foregroundStyle(hotkeyManager.isEnabled ? DesignTokens.ink : DesignTokens.inkSecondary)
                        Text(isRecordingShortcut
                             ? "Press your new shortcut (Esc to cancel)."
                             : "Click the shortcut pill to record a custom combination.")
                            .font(DesignTokens.Typography.rowSubtitle)
                            .foregroundStyle(isRecordingShortcut ? Color.accentColor : DesignTokens.inkSecondary)
                    }

                    Spacer(minLength: DesignTokens.Spacing.xs)

                    shortcutRecorderButton

                    Button("Reset") {
                        stopRecordingShortcut()
                        shortcutValidationMessage = nil
                        hotkeyManager.resetToDefault()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!hotkeyManager.isEnabled || hotkeyManager.shortcut == .defaultShortcut)
                    .help("Reset shortcut to default (\(GlobalHotkeyShortcut.defaultShortcut.displayString))")
                    .accessibilityLabel("Reset Global Shortcut to \(GlobalHotkeyShortcut.defaultShortcut.displayString)")
                }

                if let validationMessage = shortcutValidationMessage {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Image(systemName: "exclamationmark.triangle")
                            .font(.system(size: 11))
                            .foregroundStyle(DesignTokens.Colors.statusWarning)
                        Text(validationMessage)
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(DesignTokens.Colors.statusWarning)
                    }
                } else if hotkeyManager.isEnabled && !hotkeyManager.isPaused && hotkeyManager.lastRegistrationStatus != noErr {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 11))
                            .foregroundStyle(DesignTokens.Colors.statusError)
                        Text("Shortcut \(hotkeyManager.shortcut.displayString) may conflict with another app. Try recording a different combination.")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(DesignTokens.Colors.statusError)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private var shortcutRecorderButton: some View {
        Button {
            if isRecordingShortcut {
                stopRecordingShortcut()
            } else {
                startRecordingShortcut()
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.xxs) {
                if isRecordingShortcut {
                    Circle()
                        .fill(Color.accentColor)
                        .frame(width: 6, height: 6)
                    Text(liveModifierSymbols.isEmpty ? "Type shortcut…" : "\(liveModifierSymbols)…")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .foregroundStyle(Color.accentColor)
                } else {
                    Text(hotkeyManager.shortcut.displayString)
                        .font(DesignTokens.Typography.metaMonospaced)
                        .foregroundStyle(hotkeyManager.isEnabled ? DesignTokens.ink : DesignTokens.inkTertiary)
                }
            }
            .frame(minWidth: 108, minHeight: 24)
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                    .fill(
                        isRecordingShortcut
                            ? Color.accentColor.opacity(0.12)
                            : (isHoveringRecorder && hotkeyManager.isEnabled
                                ? Color(nsColor: .controlBackgroundColor)
                                : Color(nsColor: .textBackgroundColor))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                    .strokeBorder(
                        isRecordingShortcut
                            ? Color.accentColor
                            : (isHoveringRecorder && hotkeyManager.isEnabled
                                ? Color.accentColor.opacity(0.55)
                                : Color(nsColor: .separatorColor)),
                        lineWidth: isRecordingShortcut ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!hotkeyManager.isEnabled)
        .onHover { hovering in
            isHoveringRecorder = hovering
        }
        .help(isRecordingShortcut
              ? "Press a modifier + key to save, or click to cancel"
              : "Click to record a new Quick-Switcher shortcut")
        .accessibilityLabel(isRecordingShortcut
                            ? "Recording Quick-Switcher Shortcut"
                            : "Quick-Switcher Shortcut \(hotkeyManager.shortcut.displayString)")
    }

    // MARK: - Shortcut Recorder Lifecycle

    private func startRecordingShortcut() {
        guard !isRecordingShortcut else { return }
        isRecordingShortcut = true
        liveModifierSymbols = ""
        shortcutValidationMessage = nil
        hotkeyManager.pauseForRecording()

        monitorBox.install { isKeyDown, keyCode, carbonMods in
            handleCapturedKeyEvent(isKeyDown: isKeyDown, keyCode: keyCode, carbonModifiers: carbonMods)
        }
    }

    private func stopRecordingShortcut() {
        monitorBox.remove()
        let wasRecording = isRecordingShortcut
        isRecordingShortcut = false
        liveModifierSymbols = ""
        if wasRecording || hotkeyManager.isPaused {
            hotkeyManager.resumeAfterRecording()
        }
    }

    private func handleCapturedKeyEvent(
        isKeyDown: Bool,
        keyCode: UInt32,
        carbonModifiers: UInt32
    ) -> Bool {
        guard isRecordingShortcut else { return false }

        if !isKeyDown {
            liveModifierSymbols = Self.formatModifiers(carbonModifiers)
            return false
        }

        if Self.modifierKeyCodes.contains(Int(keyCode)) {
            return true
        }

        if keyCode == UInt32(kVK_Escape) && carbonModifiers == 0 {
            shortcutValidationMessage = nil
            stopRecordingShortcut()
            return true
        }

        let candidate = GlobalHotkeyShortcut(keyCode: keyCode, carbonModifiers: carbonModifiers)
        guard candidate.isValid else {
            shortcutValidationMessage = "Include ⌃ Control, ⌥ Option, or ⌘ Command with a key."
            return true
        }

        shortcutValidationMessage = nil
        hotkeyManager.updateShortcut(candidate)
        stopRecordingShortcut()
        return true
    }

    private static func formatModifiers(_ carbonModifiers: UInt32) -> String {
        var result = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { result += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0 { result += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { result += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { result += "⌘" }
        return result
    }

    // MARK: - Workflow & Notifications

    private var workflowAndNotificationsSection: some View {
        Section("Workflow & Notifications") {
            Toggle(isOn: $state.notifyOnAgentAttention) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text("Notify when an agent waits for approval")
                        .font(DesignTokens.Typography.rowTitle)
                        .foregroundStyle(DesignTokens.ink)
                    Text("Send a macOS notification when Antigravity, Claude Code, or OpenCode pauses for your input.")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(DesignTokens.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .accessibilityLabel("Notify when an agent waits for approval")

            Toggle(isOn: $state.autoFollowWorkspace) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text("Auto-follow active IDE / Terminal")
                        .font(DesignTokens.Typography.rowTitle)
                        .foregroundStyle(DesignTokens.ink)
                    Text("Automatically focus the repository open in your active editor or terminal.")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(DesignTokens.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .accessibilityLabel("Auto-follow active IDE or Terminal")

            Picker(selection: $state.preferredTerminal) {
                ForEach(PreferredTerminal.allCases) { terminal in
                    Text(terminal == .auto ? "Auto" : terminal.displayName)
                        .tag(terminal)
                }
            } label: {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text("Preferred Terminal")
                        .font(DesignTokens.Typography.rowTitle)
                        .foregroundStyle(DesignTokens.ink)
                    Text("Used when opening a repository in your terminal from agymg.")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(DesignTokens.inkSecondary)
                }
            }
            .pickerStyle(.menu)
            .accessibilityLabel("Preferred Terminal")
        }
    }

    // MARK: - Guidance & Help

    private var guidanceAndHelpSection: some View {
        Section("Guidance & Help") {
            HStack(spacing: DesignTokens.Spacing.xs) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text("Feature Guide & Playbooks")
                        .font(DesignTokens.Typography.rowTitle)
                        .foregroundStyle(DesignTokens.ink)
                    Text("Walk through Master Vault, scope isolation, playbooks, keyboard shortcuts, and CLI 2.0.")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(DesignTokens.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: DesignTokens.Spacing.xs)

                Button("Open Guide…") {
                    WindowRouter.shared.requestFeatureGuide(tab: .howItWorks)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Open Feature Guide & Playbooks (⇧⌘/)")
                .accessibilityLabel("Open Feature Guide and Playbooks")
            }

            HStack(spacing: DesignTokens.Spacing.xs) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Text("Checklist & Contextual Tips")
                            .font(DesignTokens.Typography.rowTitle)
                            .foregroundStyle(DesignTokens.ink)
                        if didResetGuidanceTips {
                            statusPill("Restored", color: DesignTokens.Colors.statusSuccess)
                        }
                    }
                    Text("Bring back the getting-started checklist and any dismissed inline tips across views.")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(DesignTokens.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: DesignTokens.Spacing.xs)

                Button("Reset Tips") {
                    GuidanceStore.shared.resetAllGuidance()
                    withAnimation(DesignTokens.snappySpring) {
                        didResetGuidanceTips = true
                    }
                    resetFeedbackTask?.cancel()
                    resetFeedbackTask = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 2_500_000_000)
                        guard !Task.isCancelled else { return }
                        withAnimation(DesignTokens.snappySpring) {
                            didResetGuidanceTips = false
                        }
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Restore dismissed checklist and contextual tips")
                .accessibilityLabel("Reset Checklist and Contextual Tips")
            }
        }
    }

    private func statusPill(_ title: String, color: Color) -> some View {
        HStack(spacing: DesignTokens.Spacing.xxs) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(title)
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(color)
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .background(color.opacity(0.12))
        .clipShape(Capsule())
    }
}
