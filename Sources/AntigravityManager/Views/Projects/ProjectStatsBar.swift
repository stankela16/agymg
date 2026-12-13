import SwiftUI

/// Compact single-line segmented tab switcher & active resource summary for ProjectDetailView.
/// Replaces the bulky multi-card stats bar so resource toggles sit immediately above the fold.
public struct ProjectStatsBar: View {
    @Bindable var state: AppState
    public let project: ProjectProfile
    @Binding public var selectedTab: Int

    public init(state: AppState, project: ProjectProfile, selectedTab: Binding<Int>) {
        self.state = state
        self.project = project
        self._selectedTab = selectedTab
    }

    private var activeMCPCount: Int {
        state.globalServerIds.union(project.enabledMCPServerIds).count
    }

    private var activeSkillsCount: Int {
        let localIds = Set(state.localSkills(for: project).map(\.id))
        return state.globalSkillIds.union(project.enabledSkillIds).union(localIds).count
    }

    private var activePluginsCount: Int {
        state.globalPluginIds.union(project.enabledPluginIds).count
    }

    public var body: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Picker("Project Resources", selection: $selectedTab) {
                Text("MCP Servers (\(activeMCPCount))").tag(0)
                Text("Skills (\(activeSkillsCount))").tag(1)
                Text("Plugins (\(activePluginsCount))").tag(2)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .monospacedDigit()
            .frame(maxWidth: 420)
            .accessibilityLabel("Project Resource Category")

            Spacer(minLength: DesignTokens.Spacing.xs)

            Text(scopeBreakdownText)
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
        }
    }

    private var scopeBreakdownText: String {
        switch selectedTab {
        case 0:
            return "\(state.globalServerIds.count) global · \(project.enabledMCPServerIds.count) project"
        case 1:
            let localCount = state.localSkills(for: project).count
            return "\(state.globalSkillIds.count) global · \(project.enabledSkillIds.count) project\(localCount > 0 ? " · \(localCount) repo" : "")"
        default:
            return "\(state.globalPluginIds.count) global · \(project.enabledPluginIds.count) project"
        }
    }
}
