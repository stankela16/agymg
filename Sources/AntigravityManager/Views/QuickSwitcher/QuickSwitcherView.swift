import SwiftUI
import AppKit
import Observation

// MARK: - Quick-Switcher Scope & Item Models

public enum QuickSwitcherScope: Hashable, Sendable, Identifiable {
    case global
    case project(String)

    public var id: String {
        switch self {
        case .global:
            return "scope:global"
        case .project(let projectId):
            return "scope:project:\(projectId)"
        }
    }
}

public enum QuickSwitcherItem: Identifiable, Equatable, Sendable {
    case mcp(MCPServerDefinition)
    case skill(SkillDefinition)
    case plugin(PluginDefinition)
    case project(ProjectProfile)

    public var id: String {
        switch self {
        case .mcp(let s): return "mcp:\(s.id)"
        case .skill(let s): return "skill:\(s.id)"
        case .plugin(let p): return "plugin:\(p.id)"
        case .project(let p): return "project:\(p.id)"
        }
    }

    public var sectionTitle: String {
        switch self {
        case .mcp: return "MCP Servers"
        case .skill: return "Skills"
        case .plugin: return "Plugins"
        case .project: return "Projects"
        }
    }

    public var title: String {
        switch self {
        case .mcp(let s): return s.name
        case .skill(let s): return s.name
        case .plugin(let p): return p.name
        case .project(let p): return p.name
        }
    }

    public var subtitle: String {
        switch self {
        case .mcp(let s): return s.displayEndpoint
        case .skill(let s): return s.description.isEmpty ? s.category : s.description
        case .plugin(let p): return p.description.isEmpty ? p.id : p.description
        case .project(let p): return MCPServerDefinition.abbreviatingHome(p.path)
        }
    }

    public var kindKeyword: String {
        switch self {
        case .mcp: return "mcp server"
        case .skill: return "skill"
        case .plugin: return "plugin"
        case .project: return "project workspace"
        }
    }
}

// MARK: - Fast Zero-I/O Fuzzy & Substring Matcher

public enum QuickSwitcherMatcher: Sendable {
    /// Returns a positive match score (higher is better) or `nil` if `query` does not match any field.
    public static func score(query: String, primary: String, secondary: [String]) -> Int? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return 0 }

        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return 0 }

        let primaryLower = primary.lowercased()
        let secondaryLowers = secondary.map { $0.lowercased() }

        var totalScore = 0
        for token in tokens {
            if let primaryScore = scoreToken(token, in: primaryLower) {
                totalScore += primaryScore * 2
            } else {
                var bestSecondary: Int? = nil
                for field in secondaryLowers {
                    if let s = scoreToken(token, in: field) {
                        if let currentBest = bestSecondary {
                            if s > currentBest {
                                bestSecondary = s
                            }
                        } else {
                            bestSecondary = s
                        }
                    }
                }
                guard let matchedSecondary = bestSecondary else {
                    return nil
                }
                totalScore += matchedSecondary
            }
        }
        return totalScore
    }

    private static func scoreToken(_ token: String, in text: String) -> Int? {
        guard !text.isEmpty else { return nil }
        if text == token { return 120 }
        if text.hasPrefix(token) { return 100 }
        if let range = text.range(of: token) {
            let isWordBoundary: Bool
            if range.lowerBound == text.startIndex {
                isWordBoundary = true
            } else {
                let prev = text[text.index(before: range.lowerBound)]
                isWordBoundary = prev == "-" || prev == "_" || prev == " " || prev == "/" || prev == "."
            }
            return isWordBoundary ? 85 : 65
        }

        // Ordered fuzzy subsequence match
        var textIdx = text.startIndex
        var consecutive = 0
        var bonus = 0
        var lastMatchedIndex: String.Index? = nil

        for ch in token {
            guard let found = text[textIdx...].firstIndex(of: ch) else {
                return nil
            }
            if let last = lastMatchedIndex, text.index(after: last) == found {
                consecutive += 1
                bonus += 6 * consecutive
            } else {
                consecutive = 0
                if found == text.startIndex {
                    bonus += 8
                } else {
                    let prev = text[text.index(before: found)]
                    if prev == "-" || prev == "_" || prev == " " || prev == "/" || prev == "." {
                        bonus += 6
                    }
                }
            }
            lastMatchedIndex = found
            textIdx = text.index(after: found)
        }
        return max(10, 30 + bonus - min(20, text.count / 4))
    }
}

// MARK: - Observable Session State

@MainActor
@Observable
public final class QuickSwitcherSession {
    public var query: String = "" {
        didSet {
            if oldValue != query {
                selectedIndex = 0
                hasNavigatedList = false
            }
        }
    }

    public var scope: QuickSwitcherScope = .global {
        didSet {
            if oldValue != scope {
                selectedIndex = 0
            }
        }
    }

    public var selectedIndex: Int = 0
    public var hasNavigatedList: Bool = false
    public var isPresented: Bool = false
    public var presentationToken: UUID = UUID()
    public var focusRequestToken: UUID = UUID()

    /// Frozen snapshot of item IDs that were enabled when the current scope/session opened,
    /// keeping list ordering stable during toggles so pressing Return twice toggles the same item.
    @ObservationIgnored private var pinnedActiveOrderIds: Set<String>? = nil

    public var shouldSpaceToggle: Bool {
        query.isEmpty
    }

    public init() {}

    public func requestFocus() {
        focusRequestToken = UUID()
    }

    public func captureActiveOrderSnapshot(for state: AppState) {
        var ids = Set<String>()
        for server in state.servers {
            let item = QuickSwitcherItem.mcp(server)
            if isItemEnabled(item, state: state) { ids.insert(item.id) }
        }
        for skill in state.skills {
            let item = QuickSwitcherItem.skill(skill)
            if isItemEnabled(item, state: state) { ids.insert(item.id) }
        }
        for plugin in state.plugins {
            let item = QuickSwitcherItem.plugin(plugin)
            if isItemEnabled(item, state: state) { ids.insert(item.id) }
        }
        for project in state.projects {
            let item = QuickSwitcherItem.project(project)
            if isItemEnabled(item, state: state) { ids.insert(item.id) }
        }
        pinnedActiveOrderIds = ids
    }

    public func reset(for state: AppState) {
        query = ""
        selectedIndex = 0
        hasNavigatedList = false
        if let activeProject = state.selectedProject {
            scope = .project(activeProject.id)
        } else {
            scope = .global
        }
        captureActiveOrderSnapshot(for: state)
        presentationToken = UUID()
    }

    public func setScope(_ newScope: QuickSwitcherScope, state: AppState) {
        scope = newScope
        captureActiveOrderSnapshot(for: state)
    }

    public func availableScopes(for state: AppState) -> [QuickSwitcherScope] {
        var result: [QuickSwitcherScope] = []
        var seenProjectIds: Set<String> = []

        if let activeProject = state.selectedProject {
            result.append(.project(activeProject.id))
            seenProjectIds.insert(activeProject.id)
        }

        result.append(.global)

        for project in state.projects where !seenProjectIds.contains(project.id) {
            result.append(.project(project.id))
            seenProjectIds.insert(project.id)
        }
        return result
    }

    public func cycleScope(state: AppState, reverse: Bool = false) {
        let scopes = availableScopes(for: state)
        guard !scopes.isEmpty else { return }
        if let currentIndex = scopes.firstIndex(of: scope) {
            let nextIndex: Int
            if reverse {
                nextIndex = (currentIndex - 1 + scopes.count) % scopes.count
            } else {
                nextIndex = (currentIndex + 1) % scopes.count
            }
            setScope(scopes[nextIndex], state: state)
        } else {
            setScope(scopes[0], state: state)
        }
    }

    public func activeProject(in state: AppState) -> ProjectProfile? {
        guard case .project(let id) = scope else { return nil }
        return state.projects.first { $0.id == id }
    }

    public func isItemEnabled(_ item: QuickSwitcherItem, state: AppState) -> Bool {
        switch item {
        case .mcp(let server):
            if state.globalServerIds.contains(server.id) { return true }
            if let project = activeProject(in: state) {
                return project.enabledMCPServerIds.contains(server.id)
            }
            return false
        case .skill(let skill):
            if state.globalSkillIds.contains(skill.id) { return true }
            if let project = activeProject(in: state) {
                return project.enabledSkillIds.contains(skill.id)
            }
            return false
        case .plugin(let plugin):
            if state.globalPluginIds.contains(plugin.id) { return true }
            if let project = activeProject(in: state) {
                return project.enabledPluginIds.contains(plugin.id)
            }
            return false
        case .project(let project):
            if case .project(let currentId) = scope {
                return project.id == currentId
            }
            return false
        }
    }

    public func isItemGlobal(_ item: QuickSwitcherItem, state: AppState) -> Bool {
        switch item {
        case .mcp(let server): return state.globalServerIds.contains(server.id)
        case .skill(let skill): return state.globalSkillIds.contains(skill.id)
        case .plugin(let plugin): return state.globalPluginIds.contains(plugin.id)
        case .project: return false
        }
    }

    public func filteredItems(for state: AppState) -> [QuickSwitcherItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        var candidates: [(item: QuickSwitcherItem, score: Int, active: Bool, sectionOrder: Int)] = []

        func appendIfMatched(_ item: QuickSwitcherItem, primary: String, secondary: [String], sectionOrder: Int) {
            let sortActive = pinnedActiveOrderIds?.contains(item.id) ?? isItemEnabled(item, state: state)
            if trimmed.isEmpty {
                candidates.append((item, sortActive ? 10 : 0, sortActive, sectionOrder))
            } else if let score = QuickSwitcherMatcher.score(query: trimmed, primary: primary, secondary: secondary) {
                candidates.append((item, score, sortActive, sectionOrder))
            }
        }

        for server in state.servers {
            appendIfMatched(
                .mcp(server),
                primary: server.name,
                secondary: [server.id, server.category, server.transportLabel, server.displayEndpoint, "mcp", "server"],
                sectionOrder: 0
            )
        }

        for skill in state.skills {
            appendIfMatched(
                .skill(skill),
                primary: skill.name,
                secondary: [skill.id, skill.category, skill.description, "skill"],
                sectionOrder: 1
            )
        }

        for plugin in state.plugins {
            appendIfMatched(
                .plugin(plugin),
                primary: plugin.name,
                secondary: [plugin.id, plugin.description, "plugin"],
                sectionOrder: 2
            )
        }

        for project in state.projects {
            appendIfMatched(
                .project(project),
                primary: project.name,
                secondary: [project.id, project.path, "project", "workspace"],
                sectionOrder: 3
            )
        }

        if trimmed.isEmpty {
            candidates.sort { lhs, rhs in
                if lhs.sectionOrder != rhs.sectionOrder { return lhs.sectionOrder < rhs.sectionOrder }
                if lhs.active != rhs.active { return lhs.active && !rhs.active }
                return lhs.item.title.localizedCaseInsensitiveCompare(rhs.item.title) == .orderedAscending
            }
        } else {
            candidates.sort { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                if lhs.active != rhs.active { return lhs.active && !rhs.active }
                if lhs.sectionOrder != rhs.sectionOrder { return lhs.sectionOrder < rhs.sectionOrder }
                return lhs.item.title.localizedCaseInsensitiveCompare(rhs.item.title) == .orderedAscending
            }
        }

        return candidates.map(\.item)
    }

    public func moveSelection(delta: Int, itemCount: Int) {
        guard itemCount > 0 else {
            selectedIndex = 0
            return
        }
        hasNavigatedList = true
        let clampedCurrent = min(max(selectedIndex, 0), itemCount - 1)
        selectedIndex = (clampedCurrent + delta + itemCount) % itemCount
    }

    public func activateSelected(state: AppState, items: [QuickSwitcherItem]) {
        guard !items.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), items.count - 1)
        let targetItem = items[idx]
        if pinnedActiveOrderIds == nil {
            captureActiveOrderSnapshot(for: state)
        }
        activate(item: targetItem, state: state)
        if case .project = targetItem {
            return
        }
        let updatedItems = filteredItems(for: state)
        if let anchored = updatedItems.firstIndex(where: { $0.id == targetItem.id }) {
            selectedIndex = anchored
        }
    }

    public func activate(item: QuickSwitcherItem, state: AppState) {
        switch item {
        case .project(let project):
            state.selectedProjectId = project.id
            setScope(.project(project.id), state: state)
            query = ""
            selectedIndex = 0
            hasNavigatedList = false

        case .mcp(let server):
            switch scope {
            case .global:
                state.toggleGlobalServer(id: server.id)
            case .project(let projectId):
                if state.globalServerIds.contains(server.id) {
                    // ADR-0001: Turning off a Global resource from a Project scope disables it globally with inline Undo
                    state.disableGlobalServerFromProject(id: server.id)
                } else {
                    state.toggleProjectServer(projectId: projectId, serverId: server.id)
                }
            }

        case .skill(let skill):
            switch scope {
            case .global:
                state.toggleGlobalSkill(id: skill.id)
            case .project(let projectId):
                if state.globalSkillIds.contains(skill.id) {
                    state.disableGlobalSkillFromProject(id: skill.id)
                } else {
                    state.toggleProjectSkill(projectId: projectId, skillId: skill.id)
                }
            }

        case .plugin(let plugin):
            switch scope {
            case .global:
                state.toggleGlobalPlugin(id: plugin.id)
            case .project(let projectId):
                if state.globalPluginIds.contains(plugin.id) {
                    state.disableGlobalPluginFromProject(id: plugin.id)
                } else {
                    state.toggleProjectPlugin(projectId: projectId, pluginId: plugin.id)
                }
            }
        }
    }

    /// ADR-0001 (`⌘Return`): Demote a Global Core resource to Project-only in the current/active project.
    public func demoteSelectedToProjectOnly(state: AppState, items: [QuickSwitcherItem]) {
        guard !items.isEmpty else { return }
        let idx = min(max(selectedIndex, 0), items.count - 1)
        let targetItem = items[idx]
        if pinnedActiveOrderIds == nil {
            captureActiveOrderSnapshot(for: state)
        }
        demoteToProjectOnly(item: targetItem, state: state)
        if case .project = targetItem {
            return
        }
        let updatedItems = filteredItems(for: state)
        if let anchored = updatedItems.firstIndex(where: { $0.id == targetItem.id }) {
            selectedIndex = anchored
        }
    }

    public func demoteToProjectOnly(item: QuickSwitcherItem, state: AppState) {
        let targetProjectId: String? = {
            if case .project(let pid) = scope { return pid }
            return state.selectedProjectId
        }()

        switch item {
        case .mcp(let server):
            if state.globalServerIds.contains(server.id) {
                if let pid = targetProjectId {
                    state.demoteGlobalResourceToProjects(kind: .mcp, id: server.id, projectIds: [pid])
                } else {
                    state.moveGlobalResourceToUsedProjects(kind: .mcp, id: server.id)
                }
            } else if let pid = targetProjectId,
                      let project = state.projects.first(where: { $0.id == pid }),
                      !project.enabledMCPServerIds.contains(server.id) {
                state.toggleProjectServer(projectId: pid, serverId: server.id)
            }

        case .skill(let skill):
            if state.globalSkillIds.contains(skill.id) {
                if let pid = targetProjectId {
                    state.demoteGlobalResourceToProjects(kind: .skill, id: skill.id, projectIds: [pid])
                } else {
                    state.moveGlobalResourceToUsedProjects(kind: .skill, id: skill.id)
                }
            } else if let pid = targetProjectId,
                      let project = state.projects.first(where: { $0.id == pid }),
                      !project.enabledSkillIds.contains(skill.id) {
                state.toggleProjectSkill(projectId: pid, skillId: skill.id)
            }

        case .plugin(let plugin):
            if state.globalPluginIds.contains(plugin.id) {
                if let pid = targetProjectId {
                    state.demoteGlobalResourceToProjects(kind: .plugin, id: plugin.id, projectIds: [pid])
                } else {
                    state.moveGlobalResourceToUsedProjects(kind: .plugin, id: plugin.id)
                }
            } else if let pid = targetProjectId,
                      let project = state.projects.first(where: { $0.id == pid }),
                      !project.enabledPluginIds.contains(plugin.id) {
                state.toggleProjectPlugin(projectId: pid, pluginId: plugin.id)
            }

        case .project(let project):
            state.selectedProjectId = project.id
            setScope(.project(project.id), state: state)
        }
    }
}

// MARK: - Quick-Switcher SwiftUI View

public struct QuickSwitcherView: View {
    @Bindable var state: AppState
    @Bindable var session: QuickSwitcherSession
    public let onDismiss: @MainActor () -> Void

    @FocusState private var isSearchFocused: Bool

    public init(
        state: AppState,
        session: QuickSwitcherSession,
        onDismiss: @escaping @MainActor () -> Void
    ) {
        self.state = state
        self.session = session
        self.onDismiss = onDismiss
    }

    public var body: some View {
        let items = session.filteredItems(for: state)
        let safeSelectedIndex = items.isEmpty ? 0 : min(max(session.selectedIndex, 0), items.count - 1)
        let scopes = session.availableScopes(for: state)

        VStack(spacing: 0) {
            searchHeader
            Divider()
            scopeBar(scopes: scopes)
            Divider()

            if let feedback = state.popoverFeedback {
                feedbackBanner(feedback)
                Divider()
            }

            resultsList(items: items, selectedIndex: safeSelectedIndex)

            Divider()
            footerHintsBar(selectedItem: items.indices.contains(safeSelectedIndex) ? items[safeSelectedIndex] : nil)
        }
        .frame(width: DesignTokens.Dimensions.quickSwitcherWidth)
        .frame(minHeight: 280, maxHeight: DesignTokens.Dimensions.quickSwitcherMaxHeight)
        .background(DesignTokens.Materials.hudBackground)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.md, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderStandard)
        )
        .onAppear {
            if session.isPresented {
                focusSearchField()
            }
        }
        .onChange(of: session.isPresented) { _, presented in
            if !presented {
                isSearchFocused = false
            }
        }
        .onChange(of: session.focusRequestToken) { _, _ in
            if session.isPresented {
                focusSearchField()
            }
        }
    }

    private func focusSearchField() {
        isSearchFocused = false
        Task { @MainActor in
            await Task.yield()
            guard session.isPresented else { return }
            isSearchFocused = true
        }
    }

    // MARK: - Search Header

    private var searchHeader: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.secondary)
                .accessibilityHidden(true)

            TextField("Search MCPs, skills, plugins, or projects…", text: $session.query)
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .regular))
                .foregroundStyle(Color.primary)
                .focused($isSearchFocused)
                .accessibilityLabel("Quick-Switcher Search")

            if !session.query.isEmpty {
                Button {
                    session.query = ""
                    focusSearchField()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear search query")
                .accessibilityLabel("Clear search query")
            }

            Button {
                onDismiss()
            } label: {
                Text("Esc")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, DesignTokens.Spacing.xxs)
                    .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
            }
            .buttonStyle(.plain)
            .help("Dismiss Quick-Switcher (Esc)")
            .accessibilityLabel("Close Quick-Switcher")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    // MARK: - Scope Bar

    private func scopeBar(scopes: [QuickSwitcherScope]) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    ForEach(scopes) { scopeOption in
                        scopePill(for: scopeOption)
                            .id(scopeOption.id)
                    }
                }
                .padding(.horizontal, DesignTokens.Spacing.md)
                .padding(.vertical, DesignTokens.Spacing.xs)
            }
            .onChange(of: session.scope) { _, newScope in
                withAnimation(.easeInOut(duration: 0.14)) {
                    proxy.scrollTo(newScope.id, anchor: .center)
                }
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.45))
    }

    private func scopePill(for scopeOption: QuickSwitcherScope) -> some View {
        let isActive = session.scope == scopeOption
        let label: String
        let icon: String
        let isDetectedActive: Bool

        switch scopeOption {
        case .global:
            label = "Global Core"
            icon = "globe"
            isDetectedActive = false
        case .project(let pid):
            let proj = state.projects.first { $0.id == pid }
            label = proj?.name ?? pid
            icon = "folder.fill"
            isDetectedActive = (state.selectedProjectId == pid && state.activeWorkspaceSource != nil)
        }

        return Button {
            session.setScope(scopeOption, state: state)
            if case .project(let pid) = scopeOption {
                state.selectedProjectId = pid
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.xxs) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                Text(label)
                    .font(DesignTokens.Typography.metaMedium)
                    .lineLimit(1)
                if isDetectedActive {
                    Circle()
                        .fill(Color(nsColor: .systemGreen))
                        .frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(isActive ? Color.white : Color.primary)
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, DesignTokens.Spacing.xxs)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                    .fill(isActive ? Color.accentColor : Color(nsColor: .controlBackgroundColor).opacity(0.7))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                    .strokeBorder(
                        isActive ? Color.clear : Color(nsColor: .separatorColor).opacity(0.6),
                        lineWidth: DesignTokens.borderHairline
                    )
            )
        }
        .buttonStyle(.plain)
        .help("Switch Quick-Switcher target scope to \(label) (Tab)")
        .accessibilityLabel("Scope \(label)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    // MARK: - Inline Feedback Banner (ADR-0001 Undo)

    private func feedbackBanner(_ feedback: PopoverFeedback) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: feedback.requiresChatReload ? "arrow.triangle.2.circlepath.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(feedback.requiresChatReload ? Color(nsColor: .systemOrange) : Color(nsColor: .systemGreen))

            VStack(alignment: .leading, spacing: 0) {
                Text(feedback.message)
                    .font(DesignTokens.Typography.metaMedium)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Text(feedback.detail)
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: DesignTokens.Spacing.xs)

            if feedback.undoAction != nil {
                Button("Undo") {
                    state.performPopoverUndo()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Undo last Global Core change")
                .accessibilityLabel("Undo last Global Core change")
            }

            Button {
                state.dismissPopoverFeedback()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss notification")
            .accessibilityLabel("Dismiss notification")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.xs)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.75))
    }

    // MARK: - Results List

    private func resultsList(items: [QuickSwitcherItem], selectedIndex: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                if items.isEmpty {
                    VStack(spacing: DesignTokens.Spacing.xs) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 20))
                            .foregroundStyle(Color.secondary)
                        Text("No matching resources")
                            .font(DesignTokens.Typography.rowTitle)
                            .foregroundStyle(Color.primary)
                        Text("Try another server, skill, plugin, or project name.")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, DesignTokens.Spacing.xxl)
                } else {
                    LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            if shouldShowSectionHeader(at: index, in: items) {
                                Text(item.sectionTitle.uppercased())
                                    .font(DesignTokens.Typography.sectionHeader)
                                    .foregroundStyle(Color.secondary)
                                    .padding(.horizontal, DesignTokens.Spacing.xs)
                                    .padding(.top, index == 0 ? DesignTokens.Spacing.xxs : DesignTokens.Spacing.sm)
                                    .padding(.bottom, DesignTokens.Spacing.xxs)
                            }

                            quickSwitcherRow(
                                item: item,
                                isSelected: index == selectedIndex
                            )
                            .id(item.id)
                            .onTapGesture {
                                session.selectedIndex = index
                                session.activate(item: item, state: state)
                            }
                        }
                    }
                    .padding(.horizontal, DesignTokens.Spacing.xs)
                    .padding(.vertical, DesignTokens.Spacing.xs)
                }
            }
            .onChange(of: selectedIndex) { _, newIdx in
                guard items.indices.contains(newIdx) else { return }
                withAnimation(.easeOut(duration: 0.1)) {
                    proxy.scrollTo(items[newIdx].id, anchor: .center)
                }
            }
        }
    }

    private func shouldShowSectionHeader(at index: Int, in items: [QuickSwitcherItem]) -> Bool {
        guard session.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        if index == 0 { return true }
        return items[index].sectionTitle != items[index - 1].sectionTitle
    }

    private func quickSwitcherRow(item: QuickSwitcherItem, isSelected: Bool) -> some View {
        let isEnabled = session.isItemEnabled(item, state: state)
        let isGlobal = session.isItemGlobal(item, state: state)

        return HStack(spacing: DesignTokens.Spacing.xs) {
            rowIcon(for: item, isEnabled: isEnabled, isGlobal: isGlobal)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Text(item.title)
                        .font(DesignTokens.Typography.rowTitle)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)

                    if let badge = transportOrKindBadge(for: item) {
                        Text(badge)
                            .font(DesignTokens.Typography.metaMonospaced)
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, DesignTokens.Spacing.xxs)
                            .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                    }
                }

                Text(item.subtitle)
                    .font(DesignTokens.Typography.rowSubtitle)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: DesignTokens.Spacing.xs)

            if let calls = callCount30d(for: item) {
                let isDormant = isEnabled && calls == 0
                Text("\(calls)x")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .monospacedDigit()
                    .foregroundStyle(isDormant ? Color(nsColor: .systemOrange) : Color.secondary)
                    .frame(minWidth: 28, alignment: .trailing)
            }

            if let footprint = footprintTokens(for: item), footprint > 0 {
                Text("~\(ResourceFootprint.formatTokens(footprint))")
                    .font(DesignTokens.Typography.metaMonospaced)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondary)
                    .frame(minWidth: 40, alignment: .trailing)
            }

            rowTrailingBadge(for: item, isEnabled: isEnabled, isGlobal: isGlobal)
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .frame(minHeight: DesignTokens.Dimensions.rowHeight)
        .highDensityRowSurface(isHovered: false, isSelected: isSelected)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.sectionTitle): \(item.title), \(isEnabled ? "Enabled" : "Disabled")")
    }

    private func rowIcon(for item: QuickSwitcherItem, isEnabled: Bool, isGlobal: Bool) -> some View {
        let iconName: String
        let color: Color
        switch item {
        case .mcp:
            iconName = "server.rack"
            color = isGlobal ? Color(nsColor: .systemOrange) : (isEnabled ? Color.accentColor : Color.secondary)
        case .skill:
            iconName = "sparkles"
            color = isGlobal ? Color(nsColor: .systemOrange) : (isEnabled ? Color.accentColor : Color.secondary)
        case .plugin:
            iconName = "puzzlepiece.extension"
            color = isGlobal ? Color(nsColor: .systemOrange) : (isEnabled ? Color.accentColor : Color.secondary)
        case .project:
            iconName = "folder.fill"
            color = isEnabled ? Color.accentColor : Color.secondary
        }

        return Image(systemName: iconName)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(color)
            .frame(width: DesignTokens.Dimensions.iconFrameWidth)
    }

    private func transportOrKindBadge(for item: QuickSwitcherItem) -> String? {
        switch item {
        case .mcp(let s):
            if let explicit = s.config["type"]?.stringValue?.lowercased(), explicit == "sse" {
                return "SSE"
            }
            return s.isRemote ? "HTTP" : "stdio"
        case .skill:
            return nil
        case .plugin(let p):
            if p.hasMCP && p.hasSkills { return "MCP+Skills" }
            if p.hasMCP { return "MCP" }
            if p.hasSkills { return "Skills" }
            return nil
        case .project:
            return "Workspace"
        }
    }

    @ViewBuilder
    private func rowTrailingBadge(for item: QuickSwitcherItem, isEnabled: Bool, isGlobal: Bool) -> some View {
        switch item {
        case .project:
            Text(isEnabled ? "Active" : "Switch")
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(isEnabled ? Color.accentColor : Color.secondary)
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .background(
                    isEnabled
                        ? Color.accentColor.opacity(0.14)
                        : Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
                )
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))

        case .mcp, .skill, .plugin:
            HStack(spacing: DesignTokens.Spacing.xs) {
                if isGlobal {
                    Text("Global")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color(nsColor: .systemOrange))
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, DesignTokens.Spacing.xxs)
                        .background(Color(nsColor: .systemOrange).opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                } else if isEnabled {
                    Text("Project")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, DesignTokens.Spacing.xxs)
                        .background(Color.accentColor.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                }

                Image(systemName: isEnabled ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(
                        isEnabled
                            ? (isGlobal ? Color(nsColor: .systemOrange) : Color.accentColor)
                            : Color(nsColor: .tertiaryLabelColor)
                    )
            }
        }
    }

    private func callCount30d(for item: QuickSwitcherItem) -> Int? {
        guard state.contextUsage.scannedSessionsCount > 0 else { return nil }
        let projectId: String? = {
            if case .project(let pid) = session.scope { return pid }
            return nil
        }()

        switch item {
        case .mcp(let s):
            let stats = state.contextUsage.mcpStats(for: s.id)
            return projectId.map { stats.calls(inProject: $0) } ?? stats.totalCalls30d
        case .skill(let s):
            let stats = state.contextUsage.skillStats(for: s.id)
            return projectId.map { stats.calls(inProject: $0) } ?? stats.totalCalls30d
        case .plugin(let p):
            return PluginUsageHelper.calls30d(
                for: p.id,
                projectId: projectId,
                in: state.contextUsage
            )
        case .project:
            return nil
        }
    }

    private func footprintTokens(for item: QuickSwitcherItem) -> Int? {
        switch item {
        case .mcp(let s):
            let fp = state.contextUsage.mcpFootprint(for: s.id)
            return max(fp.antigravityStartupTokens, fp.claudeStartupTokens)
        case .skill(let s):
            let fp = state.contextUsage.skillFootprint(for: s.id)
            return max(fp.antigravityStartupTokens, fp.claudeStartupTokens)
        case .plugin(let p):
            let fp = state.contextUsage.pluginFootprint(for: p.id)
            return max(fp.antigravityStartupTokens, fp.claudeStartupTokens)
        case .project:
            return nil
        }
    }

    // MARK: - Bottom Keyboard Hints Bar

    private func footerHintsBar(selectedItem: QuickSwitcherItem?) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Text("↑↓ Navigate · ↵ Toggle · ⌘↵ Project-only · ⇥ Scope · Esc Close")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)

            Spacer(minLength: DesignTokens.Spacing.xs)

            if let selectedItem, session.isItemGlobal(selectedItem, state: state) {
                Button {
                    session.demoteToProjectOnly(item: selectedItem, state: state)
                } label: {
                    Text("Move to Project-only")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color.accentColor)
                }
                .buttonStyle(.plain)
                .help("Remove from Global Core and enable only in the current project (⌘Return)")
                .accessibilityLabel("Move selected global resource to project-only")
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.xs)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.5))
    }
}
