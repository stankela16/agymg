import SwiftUI
import AppKit

/// Apple HIG compliant menu bar commands structure for agymg 2.0.
/// - App Menu: About, Settings… (⌘,)
/// - File Menu: New Project… (⌘N), Open Project… (⌘O), Import MCP or Skill… (⌘I), Open Recent, Sync All (⌘R), Sync Active (⌥⌘R), Reveal Vault (⇧⌘R)
/// - Edit Menu: Standard clipboard & editing (TextEditingCommands), Find… (⌘F)
/// - View Menu: Library & Health navigation (⌘1–⌘4), Quick Switcher… (⌘K), Toggle Inspector (⌥⌘I), Sidebar toggle (⌃⌘S)
/// - Window Menu: Antigravity Control Center (⌘0)
/// - Help Menu: Feature Guide & Playbooks… (⇧⌘/), Keyboard Shortcuts & CLI…, agymg Documentation, Report an Issue
public struct AntigravityCommands: Commands {
    @Bindable var state: AppState

    public init(state: AppState) {
        self.state = state
    }

    public var body: some Commands {
        // MARK: - Standard Edit Menu (Undo, Redo, Cut, Copy, Paste, Select All) + Search Focus
        TextEditingCommands()

        CommandGroup(after: .textEditing) {
            Divider()

            Button("Find…") {
                WindowRouter.shared.requestSearchFocus()
            }
            .keyboardShortcut("f", modifiers: [.command])
        }

        // MARK: - Standard Sidebar Commands (Show/Hide Sidebar with ⌃⌘S)
        SidebarCommands()

        // MARK: - File Menu
        CommandGroup(replacing: .newItem) {
            Button("New Project…") {
                state.newProjectDialog()
            }
            .keyboardShortcut("n", modifiers: [.command])

            Button("Open Project…") {
                state.openProjectDialog()
            }
            .keyboardShortcut("o", modifiers: [.command])

            Button("Import MCP or Skill…") {
                WindowRouter.shared.requestOmniImport()
            }
            .keyboardShortcut("i", modifiers: [.command])

            Divider()

            Menu("Open Recent") {
                if state.projects.isEmpty {
                    Text("No Recent Workspaces")
                } else {
                    ForEach(state.projects) { project in
                        Button(project.name) {
                            state.selectedProjectId = project.id
                            state.navigationSelection = .project(project.id)
                            WindowRouter.triggerOpen()
                        }
                    }
                }
            }
        }

        CommandGroup(replacing: .saveItem) {
            Button("Sync All Workspaces") {
                state.syncAll()
            }
            .keyboardShortcut("r", modifiers: [.command])
            .disabled(state.isSyncing)

            Button("Sync Active Workspace") {
                if let project = state.selectedProject {
                    state.syncProject(project)
                } else {
                    state.syncAll()
                }
            }
            .keyboardShortcut("r", modifiers: [.command, .option])
            .disabled(state.isSyncing)

            Divider()

            Button("Reload System Data") {
                Task { await state.loadData() }
            }
            .keyboardShortcut("r", modifiers: [.command, .option, .shift])

            Button("Reveal Master Vault in Finder") {
                NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: PathConstants.vaultDirectory.path)
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])
        }

        // MARK: - View Menu (v2.0 Library & Health Navigation + Quick-Switcher + Inspector)
        CommandGroup(before: .sidebar) {
            Toggle("MCP Servers", isOn: Self.sectionBinding(.libraryMCPs, state: state))
            .keyboardShortcut("1", modifiers: [.command])

            Toggle("Skills", isOn: Self.sectionBinding(.librarySkills, state: state))
            .keyboardShortcut("2", modifiers: [.command])

            Toggle("Plugins", isOn: Self.sectionBinding(.libraryPlugins, state: state))
            .keyboardShortcut("3", modifiers: [.command])

            Toggle("Health & Diagnostics", isOn: Self.sectionBinding(.health, state: state))
            .keyboardShortcut("4", modifiers: [.command])

            Divider()

            Button("Quick Switcher…") {
                WindowRouter.shared.toggleQuickSwitcher()
            }
            .keyboardShortcut("k", modifiers: [.command])
        }

        CommandGroup(after: .sidebar) {
            Button("Toggle Inspector") {
                WindowRouter.shared.requestToggleInspector()
            }
            .keyboardShortcut("i", modifiers: [.command, .option])
        }

        // MARK: - Window Menu
        CommandGroup(after: .windowArrangement) {
            Button("Antigravity Control Center") {
                WindowRouter.triggerOpen()
            }
            .keyboardShortcut("0", modifiers: [.command])
        }

        // MARK: - Help Menu
        CommandGroup(replacing: .help) {
            Button("Feature Guide & Playbooks…") {
                WindowRouter.shared.requestFeatureGuide(tab: .howItWorks)
            }
            .keyboardShortcut("/", modifiers: [.command, .shift])

            Button("Keyboard Shortcuts & CLI…") {
                WindowRouter.shared.requestFeatureGuide(tab: .shortcutsAndCLI)
            }

            Divider()

            Button("agymg Documentation") {
                if let url = URL(string: "https://github.com/stankela16/agymg#readme") {
                    NSWorkspace.shared.open(url)
                }
            }

            Divider()

            // HIG: No ellipsis because it immediately opens an external link without prompting for inputs
            Button("Report an Issue") {
                if let url = URL(string: "https://github.com/stankela16/agymg/issues") {
                    NSWorkspace.shared.open(url)
                }
            }
        }
    }

    @MainActor
    internal static func sectionBinding(_ section: NavigationSection, state: AppState) -> Binding<Bool> {
        Binding(
            get: { state.navigationSelection == section },
            set: { _ in
                state.navigationSelection = section
                WindowRouter.triggerOpen()
            }
        )
    }
}
