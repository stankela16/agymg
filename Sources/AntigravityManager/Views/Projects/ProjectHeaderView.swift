import SwiftUI
import AppKit

/// Slim 1-line Project View header:
/// Project name + stack chips + Stack Preset dropdown (`Apply Preset ▾`) + `Sync` + `⋯` actions menu.
public struct ProjectHeaderView: View {
    @Bindable var state: AppState
    public let project: ProjectProfile

    @State private var copiedPath: Bool = false

    public init(state: AppState, project: ProjectProfile) {
        self.state = state
        self.project = project
    }

    private var stackLabels: [String] {
        state.projectStackLabels[project.id] ?? []
    }

    private var displayPath: String {
        MCPServerDefinition.abbreviatingHome(project.path)
    }

    private var copySourceProjects: [ProjectProfile] {
        state.projects.filter {
            $0.id != project.id && (
                !$0.enabledMCPServerIds.isEmpty
                || !$0.enabledSkillIds.isEmpty
                || !$0.enabledPluginIds.isEmpty
            )
        }
    }

    public var body: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            // Project name & stack chips
            HStack(spacing: DesignTokens.Spacing.xs) {
                Text(project.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)

                if project.isMissingOnDisk {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                        Text("Missing")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .foregroundStyle(DesignTokens.Colors.statusWarning)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, 2)
                    .background(DesignTokens.Colors.statusWarningBg)
                    .clipShape(Capsule())
                    .help("Folder not found on disk at \(project.path)")
                }

                ForEach(Array(stackLabels.prefix(3)), id: \.self) { label in
                    Text(label)
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, 2)
                        .background(DesignTokens.brandTint)
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                        .lineLimit(1)
                }

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(project.path, forType: .string)
                    withAnimation(DesignTokens.snappySpring) { copiedPath = true }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 1_400_000_000)
                        withAnimation(DesignTokens.snappySpring) { copiedPath = false }
                    }
                } label: {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Image(systemName: copiedPath ? "checkmark" : "folder")
                            .font(.system(size: 11))
                        Text(copiedPath ? "Copied" : displayPath)
                            .font(DesignTokens.Typography.code)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .foregroundStyle(copiedPath ? DesignTokens.Colors.statusSuccess : Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Click to copy full path: \(project.path)")
                .accessibilityLabel("Copy project path \(displayPath)")
            }

            Spacer(minLength: DesignTokens.Spacing.xs)

            // Trailing Actions: Apply Preset ▾ | Sync | ⋯
            HStack(spacing: DesignTokens.Spacing.xs) {
                presetMenu

                Button {
                    state.syncProject(project)
                } label: {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Sync")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(project.isMissingOnDisk || state.isSyncing)
                .help("Synchronize MCP servers, skills, and plugins for \(project.name) (⌥⌘R)")
                .accessibilityLabel("Sync \(project.name)")

                overflowMenu
            }
        }
    }

    private var presetMenu: some View {
        Menu {
            Section("Merge Stack Preset") {
                ForEach(state.stackPresets) { preset in
                    Button {
                        state.applyStackPreset(preset, to: project, replaceExisting: false)
                    } label: {
                        Label(preset.name, systemImage: preset.iconName)
                    }
                }
            }

            if !state.stackPresets.isEmpty {
                Divider()
                Menu("Replace Scope With Preset") {
                    ForEach(state.stackPresets) { preset in
                        Button(role: .destructive) {
                            state.applyStackPreset(preset, to: project, replaceExisting: true)
                        } label: {
                            Label(preset.name, systemImage: preset.iconName)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.xxs) {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: 11))
                Text("Apply Preset")
                    .font(DesignTokens.Typography.metaMedium)
            }
        }
        .menuStyle(.borderedButton)
        .controlSize(.small)
        .fixedSize()
        .disabled(state.stackPresets.isEmpty || project.isMissingOnDisk)
        .help("Apply a built-in or custom stack preset to \(project.name)")
        .accessibilityLabel("Apply Stack Preset")
    }

    private var overflowMenu: some View {
        Menu {
            Button {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: project.path)
            } label: {
                Label("Open in Finder", systemImage: "folder")
            }
            .disabled(project.isMissingOnDisk)

            Button {
                state.openTerminal(for: project.path)
            } label: {
                Label("Open in Terminal", systemImage: "terminal")
            }
            .disabled(project.isMissingOnDisk)

            if !copySourceProjects.isEmpty {
                Menu("Copy Setup") {
                    Section("Merge From Workspace") {
                        ForEach(copySourceProjects) { source in
                            Button {
                                state.copySetup(from: source.id, to: project.id, mode: .merge)
                            } label: {
                                Text("\(source.name) (\(source.enabledMCPServerIds.count) MCP · \(source.enabledSkillIds.count) Sk)")
                            }
                        }
                    }
                    Menu("Replace Setup Instead") {
                        ForEach(copySourceProjects) { source in
                            Button(role: .destructive) {
                                state.copySetup(from: source.id, to: project.id, mode: .replace)
                            } label: {
                                Text("Replace with \(source.name)")
                            }
                        }
                    }
                }
            }

            Divider()

            Button {
                WindowRouter.shared.requestToggleInspector()
            } label: {
                Label("Toggle Inspector", systemImage: "sidebar.right")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 13))
                .foregroundStyle(Color.secondary)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("More workspace actions (Finder, Terminal, Copy Setup, Inspector)")
        .accessibilityLabel("More actions for \(project.name)")
    }
}
