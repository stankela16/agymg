import Foundation
import Carbon.HIToolbox
import AppKit
import Observation

/// Represents a Carbon global keyboard shortcut persisted by `GlobalHotkeyManager`.
public struct GlobalHotkeyShortcut: Codable, Equatable, Sendable, Hashable {
    public let keyCode: UInt32
    public let carbonModifiers: UInt32
    public let displayString: String

    /// Default system-wide hotkey: Control + Option + A (⌃⌥A).
    public static let defaultShortcut = GlobalHotkeyShortcut(
        keyCode: UInt32(kVK_ANSI_A),
        carbonModifiers: UInt32(controlKey | optionKey),
        displayString: "⌃⌥A"
    )

    public init(keyCode: UInt32, carbonModifiers: UInt32, displayString: String) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.displayString = displayString
    }

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
        self.displayString = Self.formatDisplayString(keyCode: keyCode, carbonModifiers: carbonModifiers)
    }

    /// Requires at least one primary modifier (Control, Option, or Command) so plain typing is never captured globally.
    public var isValid: Bool {
        let primaryMask = UInt32(controlKey | optionKey | cmdKey)
        return (carbonModifiers & primaryMask) != 0
    }

    public var eventModifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if (carbonModifiers & UInt32(controlKey)) != 0 { flags.insert(.control) }
        if (carbonModifiers & UInt32(optionKey)) != 0 { flags.insert(.option) }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { flags.insert(.shift) }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { flags.insert(.command) }
        return flags
    }

    public static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var mods: UInt32 = 0
        if flags.contains(.control) { mods |= UInt32(controlKey) }
        if flags.contains(.option) { mods |= UInt32(optionKey) }
        if flags.contains(.shift) { mods |= UInt32(shiftKey) }
        if flags.contains(.command) { mods |= UInt32(cmdKey) }
        return mods
    }

    public static func formatDisplayString(keyCode: UInt32, carbonModifiers: UInt32) -> String {
        var result = ""
        if (carbonModifiers & UInt32(controlKey)) != 0 { result += "⌃" }
        if (carbonModifiers & UInt32(optionKey)) != 0 { result += "⌥" }
        if (carbonModifiers & UInt32(shiftKey)) != 0 { result += "⇧" }
        if (carbonModifiers & UInt32(cmdKey)) != 0 { result += "⌘" }
        result += keyDisplayName(for: keyCode)
        return result
    }

    public static func keyDisplayName(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_ANSI_Minus: return "-"
        case kVK_ANSI_Equal: return "="
        case kVK_ANSI_LeftBracket: return "["
        case kVK_ANSI_RightBracket: return "]"
        case kVK_ANSI_Backslash: return "\\"
        case kVK_ANSI_Semicolon: return ";"
        case kVK_ANSI_Quote: return "'"
        case kVK_ANSI_Comma: return ","
        case kVK_ANSI_Period: return "."
        case kVK_ANSI_Slash: return "/"
        case kVK_ANSI_Grave: return "`"
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_Escape: return "⎋"
        case kVK_Delete: return "⌫"
        case kVK_ForwardDelete: return "⌦"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key(\(keyCode))"
        }
    }
}

/// Native Carbon `RegisterEventHotKey` global hotkey manager.
/// Requires zero macOS Accessibility TCC permissions and cleanly bridges C event callbacks to `@MainActor`.
@MainActor
@Observable
public final class GlobalHotkeyManager {
    private final class CallbackRegistry: @unchecked Sendable {
        static let shared = CallbackRegistry()
        private let lock = NSLock()
        private var nextInstanceId: UInt32 = 1
        private var handlers: [UInt32: @Sendable () -> Void] = [:]

        func allocateId() -> UInt32 {
            lock.lock()
            defer { lock.unlock() }
            let id = nextInstanceId
            nextInstanceId &+= 1
            if nextInstanceId == 0 { nextInstanceId = 1 }
            return id
        }

        func setHandler(_ handler: @escaping @Sendable () -> Void, for id: UInt32) {
            lock.lock()
            handlers[id] = handler
            lock.unlock()
        }

        func removeHandler(for id: UInt32) {
            lock.lock()
            handlers.removeValue(forKey: id)
            lock.unlock()
        }

        func handler(for id: UInt32) -> (@Sendable () -> Void)? {
            lock.lock()
            defer { lock.unlock() }
            return handlers[id]
        }
    }

    public static let shared = GlobalHotkeyManager()
    public static let shortcutDefaultsKey = "agymg.globalHotkey.shortcut"
    public static let enabledDefaultsKey = "agymg.globalHotkey.enabled"

    // FourCC 'AGYM'
    private nonisolated static let hotKeySignature: OSType = 0x4147_594D

    public private(set) var shortcut: GlobalHotkeyShortcut
    public private(set) var isEnabled: Bool
    public private(set) var isPaused: Bool = false
    public private(set) var isRegistered: Bool = false
    public private(set) var lastRegistrationStatus: OSStatus = noErr

    @ObservationIgnored
    public var onTrigger: (@MainActor @Sendable () -> Void)?

    @ObservationIgnored
    private let userDefaults: UserDefaults
    @ObservationIgnored
    private let instanceID: UInt32
    @ObservationIgnored
    private nonisolated(unsafe) var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored
    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.instanceID = CallbackRegistry.shared.allocateId()

        if let data = userDefaults.data(forKey: Self.shortcutDefaultsKey),
           let decoded = try? JSONDecoder().decode(GlobalHotkeyShortcut.self, from: data),
           decoded.isValid {
            self.shortcut = decoded
        } else {
            self.shortcut = .defaultShortcut
        }

        if userDefaults.object(forKey: Self.enabledDefaultsKey) != nil {
            self.isEnabled = userDefaults.bool(forKey: Self.enabledDefaultsKey)
        } else {
            self.isEnabled = true
        }
    }

    deinit {
        let id = instanceID
        CallbackRegistry.shared.removeHandler(for: id)
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
        }
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
        }
    }

    public func start(onTrigger: @escaping @MainActor @Sendable () -> Void) {
        self.onTrigger = onTrigger
        syncRegistration()
    }

    public func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        userDefaults.set(enabled, forKey: Self.enabledDefaultsKey)
        syncRegistration()
    }

    public func updateShortcut(_ newShortcut: GlobalHotkeyShortcut) {
        guard newShortcut.isValid else { return }
        shortcut = newShortcut
        if let data = try? JSONEncoder().encode(newShortcut) {
            userDefaults.set(data, forKey: Self.shortcutDefaultsKey)
        }
        syncRegistration()
    }

    public func resetToDefault() {
        updateShortcut(.defaultShortcut)
    }

    public func pauseForRecording() {
        guard !isPaused else { return }
        isPaused = true
        unregisterCarbonHotKey()
    }

    public func resumeAfterRecording() {
        guard isPaused else { return }
        isPaused = false
        syncRegistration()
    }

    public func unregister() {
        unregisterCarbonHotKey()
        removeEventHandlerIfNeeded()
        CallbackRegistry.shared.removeHandler(for: instanceID)
    }

    // MARK: - Carbon Registration

    private func syncRegistration() {
        unregisterCarbonHotKey()
        guard isEnabled, !isPaused, shortcut.isValid else {
            return
        }
        guard !PathConstants.isRunningUnderTests else {
            isRegistered = false
            lastRegistrationStatus = noErr
            return
        }

        installEventHandlerIfNeeded()
        CallbackRegistry.shared.setHandler({ [weak self] in
            Task { @MainActor in
                self?.onTrigger?()
            }
        }, for: instanceID)

        let hotKeyID = EventHotKeyID(signature: Self.hotKeySignature, id: instanceID)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        lastRegistrationStatus = status
        if status == noErr, let ref {
            hotKeyRef = ref
            isRegistered = true
        } else {
            hotKeyRef = nil
            isRegistered = false
        }
    }

    private func installEventHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        var handlerRef: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            Self.carbonHotKeyEventHandler,
            1,
            &eventSpec,
            nil,
            &handlerRef
        )
        if status == noErr {
            eventHandlerRef = handlerRef
        }
    }

    private func unregisterCarbonHotKey() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
        isRegistered = false
    }

    private func removeEventHandlerIfNeeded() {
        if let handler = eventHandlerRef {
            RemoveEventHandler(handler)
            eventHandlerRef = nil
        }
    }

    private nonisolated static let carbonHotKeyEventHandler: EventHandlerUPP = { _, event, _ in
        guard let event else { return OSStatus(eventNotHandledErr) }
        var hotKeyID = EventHotKeyID()
        let status = GetEventParameter(
            event,
            EventParamName(kEventParamDirectObject),
            EventParamType(typeEventHotKeyID),
            nil,
            MemoryLayout<EventHotKeyID>.size,
            nil,
            &hotKeyID
        )
        guard status == noErr, hotKeyID.signature == GlobalHotkeyManager.hotKeySignature else {
            return OSStatus(eventNotHandledErr)
        }
        guard let handler = CallbackRegistry.shared.handler(for: hotKeyID.id) else {
            return OSStatus(eventNotHandledErr)
        }
        handler()
        return noErr
    }
}
