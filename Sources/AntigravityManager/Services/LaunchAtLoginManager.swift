import Foundation
import ServiceManagement
import Observation

/// Manages Launch at Login for Antigravity Manager using Apple's modern SMAppService.mainApp API.
/// Fully compliant with Mac App Store Review Guidelines 2.4.5:
/// - Discloses purpose and background behavior to the user.
/// - Requires explicit user opt-in (disabled by default).
/// - Provides full control to enable/disable at any time.
/// - Detects .requiresApproval and links to macOS System Settings.
@MainActor
@Observable
public final class LaunchAtLoginManager {
    public static let shared = LaunchAtLoginManager()

    public private(set) var status: SMAppService.Status = .notRegistered
    public var lastErrorMessage: String? = nil

    private let statusProvider: () -> SMAppService.Status
    private let registerAction: () throws -> Void
    private let unregisterAction: () throws -> Void
    private let bundleURLProvider: () -> URL

    public init() {
        self.statusProvider = { SMAppService.mainApp.status }
        self.registerAction = { try SMAppService.mainApp.register() }
        self.unregisterAction = { try SMAppService.mainApp.unregister() }
        self.bundleURLProvider = { Bundle.main.bundleURL }
        refresh()
    }

    internal init(
        statusProvider: @escaping () -> SMAppService.Status,
        registerAction: @escaping () throws -> Void,
        unregisterAction: @escaping () throws -> Void,
        bundleURLProvider: @escaping () -> URL = { Bundle.main.bundleURL }
    ) {
        self.statusProvider = statusProvider
        self.registerAction = registerAction
        self.unregisterAction = unregisterAction
        self.bundleURLProvider = bundleURLProvider
        refresh()
    }

    public func refresh() {
        status = statusProvider()
    }

    public var isEnabled: Bool {
        get {
            status == .enabled
        }
        set {
            setEnabled(newValue)
        }
    }

    public func setEnabled(_ enabled: Bool) {
        lastErrorMessage = nil
        refresh()
        do {
            if enabled {
                if status != .enabled {
                    try registerAction()
                }
            } else {
                if status == .enabled || status == .requiresApproval {
                    try unregisterAction()
                }
            }
        } catch {
            refresh()
            if status == .notFound || !isInstalledInApplications || error.localizedDescription.contains("Operation not permitted") {
                lastErrorMessage = "Apple SMAppService requires the app to be installed in /Applications or ~/Applications and code-signed before registering as a Login Item."
            } else {
                lastErrorMessage = error.localizedDescription
            }
        }
        refresh()
    }

    public func toggle() {
        refresh()
        setEnabled(status != .enabled)
    }

    public var isInstalledInApplications: Bool {
        Self.isInstalledInApplications(bundleURL: bundleURLProvider())
    }

    nonisolated public static func isInstalledInApplications(
        bundleURL: URL,
        homeDirectory: URL = PathConstants.homeDirectory
    ) -> Bool {
        let stdPath = bundleURL.standardizedFileURL.path
        let resolvedPath = bundleURL.resolvingSymlinksInPath().path
        let userAppsStd = homeDirectory.appendingPathComponent("Applications", isDirectory: true).standardizedFileURL.path
        let userAppsResolved = homeDirectory.appendingPathComponent("Applications", isDirectory: true).resolvingSymlinksInPath().path

        let prefixes = [
            "/Applications/",
            userAppsStd.hasSuffix("/") ? userAppsStd : userAppsStd + "/",
            userAppsResolved.hasSuffix("/") ? userAppsResolved : userAppsResolved + "/"
        ]
        return prefixes.contains { prefix in
            stdPath.hasPrefix(prefix) || resolvedPath.hasPrefix(prefix)
        }
    }

    public var statusDescription: String {
        switch status {
        case .enabled:
            return "Enabled (Active at login)"
        case .notRegistered:
            return "Disabled"
        case .requiresApproval:
            return "Requires approval in macOS System Settings"
        case .notFound:
            return "Not configured (Requires installation in /Applications or ~/Applications)"
        @unknown default:
            return "Unknown status"
        }
    }

    public func openSystemLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
