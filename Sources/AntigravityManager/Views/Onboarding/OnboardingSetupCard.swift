import SwiftUI
import AppKit

private struct SuggestedProjectsFolder: Equatable, Sendable {
    let url: URL
    let displayPath: String
    let canQuickConnect: Bool
}

private enum ProjectsFolderDetector {
    nonisolated static func detectSuggestedFolder() -> SuggestedProjectsFolder? {
        let fm = FileManager.default
        let candidate = PathConstants.defaultProjectsDirectory.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        let displayPath = MCPServerDefinition.abbreviatingHome(candidate.path)
        let canQuickConnect = !PathConstants.isTCCProtectedPath(candidate.path)
        return SuggestedProjectsFolder(
            url: candidate,
            displayPath: displayPath,
            canQuickConnect: canQuickConnect
        )
    }

    nonisolated static func hasConnectedProjectsFolder() -> Bool {
        ProjectFolderAccessManager.shared.hasSavedFolderAuthorization
            || ProjectFolderAccessManager.shared.authorizedDirectoryURL != nil
    }
}

/// Interactive setup card used during onboarding to connect a projects folder or skip immediately.
public struct OnboardingSetupCard: View {
    @Bindable var state: AppState
    public let onConnected: (String) -> Void
    public let onSkip: () -> Void

    @State private var suggestedFolder: SuggestedProjectsFolder? = nil
    @State private var isConnecting: Bool = false

    public init(
        state: AppState,
        onConnected: @escaping (String) -> Void = { _ in },
        onSkip: @escaping () -> Void = {}
    ) {
        self.state = state
        self.onConnected = onConnected
        self.onSkip = onSkip
    }

    public var body: some View {
        VStack(spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.sm) {
                if let suggested = suggestedFolder, suggested.canQuickConnect {
                    Button {
                        Task {
                            await connectSuggestedFolder(suggested)
                        }
                    } label: {
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            if isConnecting {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "folder.badge.plus")
                            }
                            Text("Connect \(suggested.displayPath)")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .frame(minWidth: 180)
                        .padding(.vertical, DesignTokens.Spacing.xxs)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isConnecting || state.isAuthorizingFolder)
                    .keyboardShortcut(.defaultAction)
                    .help("Connect \(suggested.displayPath) and discover your repositories")
                    .accessibilityLabel("Connect \(suggested.displayPath)")

                    Button {
                        Task {
                            await chooseCustomFolder()
                        }
                    } label: {
                        Text("Choose Folder…")
                            .font(.system(size: 13, weight: .medium))
                            .padding(.vertical, DesignTokens.Spacing.xxs)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(isConnecting || state.isAuthorizingFolder)
                    .help("Choose a different root projects folder")
                    .accessibilityLabel("Choose Projects Folder")
                } else {
                    Button {
                        Task {
                            await chooseCustomFolder()
                        }
                    } label: {
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            if isConnecting || state.isAuthorizingFolder {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "folder.badge.plus")
                            }
                            Text("Choose Folder…")
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .frame(minWidth: 200)
                        .padding(.vertical, DesignTokens.Spacing.xxs)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(isConnecting || state.isAuthorizingFolder)
                    .keyboardShortcut(.defaultAction)
                    .help("Choose your projects folder to discover repositories (Return)")
                    .accessibilityLabel("Choose Projects Folder")
                }
            }

            Button {
                onSkip()
            } label: {
                Text("Skip for Now")
                    .font(DesignTokens.Typography.rowTitleCompact)
                    .foregroundStyle(DesignTokens.inkSecondary)
            }
            .buttonStyle(.plain)
            .disabled(isConnecting)
            .help("Open Control Center immediately and connect a projects folder later")
            .accessibilityLabel("Skip for Now")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
        .task {
            let detected = await Task.detached(priority: .utility) {
                ProjectsFolderDetector.detectSuggestedFolder()
            }.value
            guard !Task.isCancelled else { return }
            suggestedFolder = detected
        }
    }

    private func connectSuggestedFolder(_ suggested: SuggestedProjectsFolder) async {
        isConnecting = true
        defer { isConnecting = false }
        ProjectFolderAccessManager.shared.saveAuthorization(url: suggested.url)
        await state.applyAuthorizedDirectory(url: suggested.url, updateAuthorizationState: false)
        onConnected(suggested.displayPath)
    }

    private func chooseCustomFolder() async {
        isConnecting = true
        defer { isConnecting = false }
        let success = await state.authorizeProjectsFolder(
            customURL: suggestedFolder?.url,
            updateAuthorizationState: false
        )
        guard success else { return }
        let displayPath = await Task.detached(priority: .utility) {
            if let url = ProjectFolderAccessManager.shared.authorizedDirectoryURL {
                return MCPServerDefinition.abbreviatingHome(url.path)
            }
            return "your projects folder"
        }.value
        onConnected(displayPath)
    }
}

/// Compact, dismissible top banner shown inside Control Center when the user skipped connecting a projects folder.
public struct ProjectsFolderSetupBanner: View {
    @Bindable var state: AppState
    public let onDismiss: (() -> Void)?

    @State private var hasCheckedDisk: Bool = false
    @State private var hasConnectedFolder: Bool = false
    @State private var suggestedFolder: SuggestedProjectsFolder? = nil
    @State private var isDismissed: Bool = false
    @State private var isConnecting: Bool = false

    public init(state: AppState, onDismiss: (() -> Void)? = nil) {
        self.state = state
        self.onDismiss = onDismiss
    }

    public var body: some View {
        Group {
            if hasCheckedDisk && !hasConnectedFolder && !isDismissed {
                bannerContent
            }
        }
        .task {
            await refreshFolderStatus()
        }
        .onChange(of: state.projects.count) { _, _ in
            Task {
                await refreshFolderStatus()
            }
        }
        .onChange(of: state.isProjectsFolderAuthorized) { _, _ in
            Task {
                await refreshFolderStatus()
            }
        }
    }

    private var bannerContent: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            Text(bannerMessage)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.ink)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: DesignTokens.Spacing.xs)

            if let suggested = suggestedFolder, suggested.canQuickConnect {
                Button {
                    Task {
                        await quickConnect(suggested)
                    }
                } label: {
                    if isConnecting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Connect \(suggested.displayPath)")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isConnecting)
                .help("Connect \(suggested.displayPath) to discover repositories")
                .accessibilityLabel("Connect \(suggested.displayPath)")

                Button("Choose Folder…") {
                    Task {
                        await chooseFolder()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isConnecting)
                .help("Select a different projects folder")
                .accessibilityLabel("Choose Projects Folder")
            } else {
                Button("Choose Folder…") {
                    Task {
                        await chooseFolder()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(isConnecting)
                .help("Select your projects folder to discover repositories")
                .accessibilityLabel("Choose Projects Folder")
            }

            Button {
                withAnimation(DesignTokens.snappySpring) {
                    isDismissed = true
                }
                onDismiss?()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DesignTokens.inkSecondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .help("Dismiss for this session")
            .accessibilityLabel("Dismiss Projects Folder Banner")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.xs)
        .background(Color.accentColor.opacity(0.08))
        .overlay(
            Divider().background(DesignTokens.separator),
            alignment: .bottom
        )
    }

    private var bannerMessage: String {
        if let suggested = suggestedFolder, suggested.canQuickConnect {
            return "Connect \(suggested.displayPath) to discover repositories and isolate MCPs per project."
        }
        return "Connect your projects folder to discover repositories and isolate MCPs per project."
    }

    private func quickConnect(_ suggested: SuggestedProjectsFolder) async {
        isConnecting = true
        defer { isConnecting = false }
        ProjectFolderAccessManager.shared.saveAuthorization(url: suggested.url)
        await state.applyAuthorizedDirectory(url: suggested.url, updateAuthorizationState: true)
        await refreshFolderStatus()
    }

    private func chooseFolder() async {
        isConnecting = true
        defer { isConnecting = false }
        let ok = await state.authorizeProjectsFolder(customURL: suggestedFolder?.url, updateAuthorizationState: true)
        if ok {
            await refreshFolderStatus()
        }
    }

    private func refreshFolderStatus() async {
        let result = await Task.detached(priority: .utility) { () -> (Bool, SuggestedProjectsFolder?) in
            let connected = ProjectsFolderDetector.hasConnectedProjectsFolder()
            let suggested = connected ? nil : ProjectsFolderDetector.detectSuggestedFolder()
            return (connected, suggested)
        }.value
        guard !Task.isCancelled else { return }
        hasConnectedFolder = result.0
        suggestedFolder = result.1
        hasCheckedDisk = true
    }
}
