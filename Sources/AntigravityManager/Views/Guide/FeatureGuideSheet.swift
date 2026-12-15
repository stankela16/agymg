import SwiftUI
import AppKit

/// Interactive 4-tab Feature Guide sheet providing a live mental model of Master Vault,
/// outcome playbooks with 1-click actions, a searchable Feature Atlas, and dynamic
/// keyboard shortcuts + copyable CLI 2.0 commands.
public struct FeatureGuideSheet: View {
    @Bindable var state: AppState
    public let initialTab: FeatureGuideTab
    public let onOpenInspector: (() -> Void)?
    public let onDismiss: (() -> Void)?
    public let onPerformAction: ((FeatureGuideAction) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    @State private var selectedTab: FeatureGuideTab
    @State private var atlasSearchQuery: String = ""
    @State private var expandedAtlasIds: Set<String> = []
    @State private var copiedCommandId: String? = nil
    @State private var copyFeedbackTask: Task<Void, Never>? = nil
    @State private var tipsRestoredFeedback: Bool = false
    @State private var tipsResetTask: Task<Void, Never>? = nil

    private let guidanceStore = GuidanceStore.shared

    private static let shortcutCategoryOrder: [String] = [
        "Global",
        "Navigation",
        "Actions",
        "Help & Settings"
    ]

    private static let cliCategoryOrder: [String] = [
        "Inspect",
        "Configure",
        "Automate"
    ]

    public init(
        state: AppState,
        initialTab: FeatureGuideTab = .howItWorks,
        onOpenInspector: (() -> Void)? = nil,
        onDismiss: (() -> Void)? = nil,
        onPerformAction: ((FeatureGuideAction) -> Void)? = nil
    ) {
        self.state = state
        self.initialTab = initialTab
        self.onOpenInspector = onOpenInspector
        self.onDismiss = onDismiss
        self.onPerformAction = onPerformAction
        self._selectedTab = State(initialValue: initialTab)
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerSection
            Divider()

            tabContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 720, height: 560)
        .background(DesignTokens.windowBackground)
        .onChange(of: initialTab) { _, newTab in
            selectedTab = newTab
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
            tipsResetTask?.cancel()
        }
    }

    // MARK: - Top Header & Segmented Tab Bar

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
                AppLogoView(size: 28, cornerRadius: 6)

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text("agymg Feature Guide")
                        .font(DesignTokens.Typography.sheetTitle)
                        .foregroundStyle(Color.primary)

                    Text(selectedTab.subtitle)
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: DesignTokens.Spacing.xs)

                Button("Done") {
                    closeSheet()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .keyboardShortcut(.cancelAction)
                .help("Close Feature Guide (Esc)")
                .accessibilityLabel("Done")
            }

            Picker("Feature Guide Section", selection: $selectedTab) {
                ForEach(FeatureGuideTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Feature Guide Section")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    // MARK: - Active Tab Content (Single ScrollView per Tab)

    @ViewBuilder
    private var tabContent: some View {
        switch selectedTab {
        case .howItWorks:
            howItWorksTab
        case .playbooks:
            playbooksTab
        case .features:
            featuresTab
        case .shortcutsAndCLI:
            shortcutsAndCLITab
        }
    }

    // MARK: - Tab 1: How It Works

    private var howItWorksTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                liveArchitectureFlow
                reassuranceStrip
                howItWorksFooterStrip
            }
            .padding(DesignTokens.Spacing.md)
        }
    }

    private var liveArchitectureFlow: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.xs) {
            masterVaultStageCard
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            stageFlowArrow

            scopesStageCard
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            stageFlowArrow

            harnessesStageCard
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var stageFlowArrow: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(DesignTokens.inkTertiary)
            .padding(.top, DesignTokens.Spacing.xl)
            .accessibilityHidden(true)
    }

    private var masterVaultStageCard: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            stageHeader(step: "1", icon: "archivebox", title: "Master Vault")

            Text("\(state.servers.count) MCPs · \(state.skills.count) Skills · \(state.plugins.count) Plugins")
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(Color.accentColor)
                .fixedSize(horizontal: false, vertical: true)

            Text("~/.gemini/manager-vault/")
                .font(DesignTokens.Typography.code)
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .background(DesignTokens.underPageBackground)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous)
                        .strokeBorder(DesignTokens.hairline, lineWidth: DesignTokens.borderHairline)
                )

            Text("Central catalog. Nothing activates until you toggle it.")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface()
    }

    private var scopesStageCard: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            stageHeader(step: "2", icon: "square.split.2x1", title: "Two Scopes")

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Image(systemName: "globe")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(DesignTokens.tierOrange)
                            .accessibilityHidden(true)
                        Text("Global Core")
                            .font(DesignTokens.Typography.rowTitleCompact)
                            .foregroundStyle(Color.primary)
                    }

                    Text("\(state.globalServerIds.count) MCPs · \(state.globalSkillIds.count) Skills · \(state.globalPluginIds.count) Plugins")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .monospacedDigit()
                        .foregroundStyle(Color.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("Active in every workspace.")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                hairlineDivider

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .accessibilityHidden(true)
                        Text("Project Scope")
                            .font(DesignTokens.Typography.rowTitleCompact)
                            .foregroundStyle(Color.primary)
                    }

                    Text("\(state.projects.count) \(state.projects.count == 1 ? "workspace" : "workspaces")")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .monospacedDigit()
                        .foregroundStyle(Color.primary)

                    Text("Active in one repository only, hidden from git via .git/info/exclude.")
                        .font(DesignTokens.Typography.rowSubtitle)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface()
    }

    private var harnessesStageCard: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            stageHeader(step: "3", icon: "arrow.triangle.2.circlepath", title: "Synced Harnesses")

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                harnessSummaryRow(
                    name: "Antigravity",
                    paths: "mcp_config.json, .agents/plugins/agy-manager, .agents/skills"
                )

                hairlineDivider

                harnessSummaryRow(
                    name: "Claude Code",
                    paths: "~/.claude.json, .claude/skills"
                )

                hairlineDivider

                harnessSummaryRow(
                    name: "OpenCode",
                    paths: "opencode.json (when installed)"
                )
            }

            Spacer(minLength: 0)
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface()
    }

    private func stageHeader(step: String, icon: String, title: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Text(step)
                .font(DesignTokens.Typography.metaMonospaced)
                .foregroundStyle(Color.accentColor)
                .frame(width: 20, height: 20)
                .background(DesignTokens.brandTint)
                .clipShape(Circle())

            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.primary)
                .accessibilityHidden(true)

            Text(title)
                .font(DesignTokens.Typography.sectionTitle)
                .foregroundStyle(Color.primary)
                .lineLimit(1)
        }
    }

    private func harnessSummaryRow(name: String, paths: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            Text(name)
                .font(DesignTokens.Typography.rowTitleCompact)
                .foregroundStyle(Color.primary)

            Text(paths)
                .font(DesignTokens.Typography.code)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var reassuranceStrip: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(DesignTokens.Colors.statusSuccess)
                .accessibilityHidden(true)

            Text("Safe & reversible — disabling never deletes from Master Vault, Global changes show an Undo toast, and automatic pre-sync backups live in Settings → Vault & Harnesses.")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DesignTokens.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DesignTokens.Colors.statusSuccessBg)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous)
                .strokeBorder(DesignTokens.Colors.statusSuccess.opacity(0.28), lineWidth: DesignTokens.borderHairline)
        )
    }

    private var hasDismissedGuidance: Bool {
        guidanceStore.isChecklistDismissed || !guidanceStore.dismissedTipIds.isEmpty
    }

    private var howItWorksFooterStrip: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Text("Configure hotkeys, harness backups, or contextual guidance anytime.")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: DesignTokens.Spacing.xs)

            if tipsRestoredFeedback {
                HStack(spacing: DesignTokens.Spacing.xxs) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DesignTokens.Colors.statusSuccess)
                        .accessibilityHidden(true)
                    Text("Tips Restored")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(DesignTokens.Colors.statusSuccess)
                }
            } else if hasDismissedGuidance {
                Button("Reset Checklist & Tips") {
                    restoreGuidanceTips()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Restore dismissed getting-started checklist and inline tips")
                .accessibilityLabel("Reset Checklist and Tips")
            }

            Button("Open Settings…") {
                runActionAfterDismiss(.openSettings)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Open agymg Settings (⌘,)")
            .accessibilityLabel("Open Settings")
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface()
    }

    // MARK: - Tab 2: Playbooks

    private var playbooksTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(FeatureGuideCatalog.playbooks.enumerated()), id: \.element.id) { index, playbook in
                    if index > 0 {
                        hairlineDivider
                    }
                    playbookRow(playbook)
                }
            }
            .nativeCardSurface()
            .padding(DesignTokens.Spacing.md)
        }
    }

    private func playbookRow(_ playbook: FeaturePlaybook) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
                Image(systemName: playbook.icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 28, height: 28)
                    .background(DesignTokens.brandTint)
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    Text(playbook.title)
                        .font(DesignTokens.Typography.sectionTitle)
                        .foregroundStyle(Color.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(playbook.summary)
                        .font(DesignTokens.Typography.body)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: DesignTokens.Spacing.xs)

                Button("Try It Now") {
                    runActionAfterDismiss(playbook.action)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .help("\(playbook.actionLabel) — \(playbook.title)")
                .accessibilityLabel("Try It Now: \(playbook.title)")
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                ForEach(Array(playbook.steps.enumerated()), id: \.offset) { stepIndex, step in
                    HStack(alignment: .top, spacing: DesignTokens.Spacing.xs) {
                        Text("\(stepIndex + 1).")
                            .font(DesignTokens.Typography.metaMonospaced)
                            .monospacedDigit()
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 18, alignment: .trailing)

                        Text(step)
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.leading, DesignTokens.Spacing.xxl)
        }
        .padding(DesignTokens.Spacing.md)
    }

    // MARK: - Tab 3: Features (Searchable Atlas)

    private var featuresTab: some View {
        let filteredEntries = FeatureGuideCatalog.filteredAtlasEntries(query: atlasSearchQuery)

        return VStack(spacing: 0) {
            atlasSearchBar(matchCount: filteredEntries.count, totalCount: FeatureGuideCatalog.atlasEntries.count)
            Divider()

            ScrollView {
                if filteredEntries.isEmpty {
                    atlasEmptyState
                        .padding(DesignTokens.Spacing.xl)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(filteredEntries.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 {
                                hairlineDivider
                            }
                            atlasEntryRow(entry)
                        }
                    }
                    .nativeCardSurface()
                    .padding(DesignTokens.Spacing.md)
                }
            }
        }
    }

    private func atlasSearchBar(matchCount: Int, totalCount: Int) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.secondary)
                    .accessibilityHidden(true)

                TextField("Search features, e.g. dormant, opencode, fork, cli…", text: $atlasSearchQuery)
                    .textFieldStyle(.plain)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(Color.primary)
                    .accessibilityLabel("Search features")

                if !atlasSearchQuery.isEmpty {
                    Button {
                        atlasSearchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Clear feature search")
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, DesignTokens.Spacing.xs)
            .background(DesignTokens.textBackground)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                    .strokeBorder(DesignTokens.separator, lineWidth: DesignTokens.borderHairline)
            )

            Text("\(matchCount)/\(totalCount)")
                .font(DesignTokens.Typography.metaMonospaced)
                .monospacedDigit()
                .foregroundStyle(Color.secondary)
                .fixedSize()
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    private var atlasEmptyState: some View {
        VStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(DesignTokens.inkTertiary)
                .accessibilityHidden(true)

            Text("No features match \"\(atlasSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines))\"")
                .font(DesignTokens.Typography.sectionTitle)
                .foregroundStyle(Color.primary)

            Text("Try searching for vault, global, dormant, opencode, fork, presets, or cli.")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)

            Button("Clear Search") {
                atlasSearchQuery = ""
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .padding(.top, DesignTokens.Spacing.xxs)
        }
        .frame(maxWidth: .infinity)
    }

    private func atlasEntryRow(_ entry: FeatureAtlasEntry) -> some View {
        let isExpanded = expandedAtlasIds.contains(entry.id)

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(DesignTokens.snappySpring) {
                    if isExpanded {
                        expandedAtlasIds.remove(entry.id)
                    } else {
                        expandedAtlasIds.insert(entry.id)
                    }
                }
            } label: {
                HStack(alignment: .top, spacing: DesignTokens.Spacing.sm) {
                    Image(systemName: entry.icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 24, height: 24)
                        .background(DesignTokens.brandTint)
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            Text(entry.title)
                                .font(DesignTokens.Typography.rowTitle)
                                .foregroundStyle(Color.primary)

                            Text(entry.category)
                                .font(DesignTokens.Typography.meta)
                                .foregroundStyle(Color.secondary)
                                .padding(.horizontal, DesignTokens.Spacing.xs)
                                .padding(.vertical, DesignTokens.Spacing.xxs)
                                .background(DesignTokens.surfaceContainer)
                                .clipShape(Capsule())
                        }

                        Text(entry.summary)
                            .font(DesignTokens.Typography.body)
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: DesignTokens.Spacing.xs)

                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                        .padding(.top, DesignTokens.Spacing.xxs)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, DesignTokens.Spacing.md)
                .padding(.vertical, DesignTokens.Spacing.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(entry.title). \(isExpanded ? "Collapse details" : "Expand details")")

            if isExpanded {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    atlasDetailLine(label: "When to use it", value: entry.whenToUse)
                    atlasDetailLine(label: "Where to find it", value: entry.whereToFind)

                    if let action = entry.action {
                        HStack {
                            Button {
                                runActionAfterDismiss(action)
                            } label: {
                                Label(entry.actionLabel ?? action.defaultLabel, systemImage: action.systemImage)
                                    .font(DesignTokens.Typography.metaMedium)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(entry.whereToFind)
                            .accessibilityLabel("\(entry.actionLabel ?? action.defaultLabel): \(entry.title)")

                            Spacer(minLength: 0)
                        }
                        .padding(.top, DesignTokens.Spacing.xxs)
                    }
                }
                .padding(.leading, DesignTokens.Spacing.md + 24 + DesignTokens.Spacing.sm)
                .padding(.trailing, DesignTokens.Spacing.md)
                .padding(.bottom, DesignTokens.Spacing.sm)
            }
        }
    }

    private func atlasDetailLine(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            Text(label.uppercased())
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(DesignTokens.inkTertiary)

            Text(value)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Tab 4: Shortcuts & CLI

    private var shortcutsAndCLITab: some View {
        let shortcuts = FeatureGuideCatalog.shortcutItems(
            quickSwitcherShortcut: GlobalHotkeyManager.shared.shortcut.displayString
        )
        let groupedShortcuts = groupedItems(shortcuts, preferredOrder: Self.shortcutCategoryOrder) { $0.category }
        let groupedCLI = groupedItems(FeatureGuideCatalog.cliExamples, preferredOrder: Self.cliCategoryOrder) { $0.category }

        return ScrollView {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                    Text("Keyboard Shortcuts")
                        .font(DesignTokens.Typography.sectionTitle)
                        .foregroundStyle(Color.primary)

                    ForEach(groupedShortcuts, id: \.category) { group in
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                            Text(group.category.uppercased())
                                .font(DesignTokens.Typography.sectionHeader)
                                .foregroundStyle(Color.secondary)

                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, item in
                                    if index > 0 {
                                        hairlineDivider
                                    }
                                    shortcutRow(item)
                                }
                            }
                            .nativeCardSurface()
                        }
                    }
                }

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        Text("Headless CLI 2.0 Commands")
                            .font(DesignTokens.Typography.sectionTitle)
                            .foregroundStyle(Color.primary)

                        Text("Automate workspace syncing, audits, and skill imports from Terminal, scripts, or AI agents.")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color.secondary)
                    }

                    ForEach(groupedCLI, id: \.category) { group in
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                            Text(group.category.uppercased())
                                .font(DesignTokens.Typography.sectionHeader)
                                .foregroundStyle(Color.secondary)

                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(group.items.enumerated()), id: \.element.id) { index, example in
                                    if index > 0 {
                                        hairlineDivider
                                    }
                                    cliExampleRow(example)
                                }
                            }
                            .nativeCardSurface()
                        }
                    }
                }
            }
            .padding(DesignTokens.Spacing.md)
        }
    }

    private func shortcutRow(_ item: ShortcutReferenceItem) -> some View {
        HStack(alignment: .center, spacing: DesignTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text(item.title)
                    .font(DesignTokens.Typography.rowTitleCompact)
                    .foregroundStyle(Color.primary)

                Text(item.detail)
                    .font(DesignTokens.Typography.rowSubtitle)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: DesignTokens.Spacing.xs)

            Text(item.keys)
                .font(DesignTokens.Typography.metaMonospaced)
                .foregroundStyle(Color.primary)
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, DesignTokens.Spacing.xxs)
                .background(DesignTokens.underPageBackground)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous)
                        .strokeBorder(DesignTokens.separator, lineWidth: DesignTokens.borderHairline)
                )
                .fixedSize()
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.xs)
    }

    private func cliExampleRow(_ example: CLICommandExample) -> some View {
        let isCopied = copiedCommandId == example.id

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.xs) {
                Text(example.title)
                    .font(DesignTokens.Typography.rowTitleCompact)
                    .foregroundStyle(Color.primary)

                Spacer(minLength: DesignTokens.Spacing.xs)

                Button {
                    copyCLICommand(example)
                } label: {
                    HStack(spacing: DesignTokens.Spacing.xxs) {
                        Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                        Text(isCopied ? "Copied" : "Copy")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .foregroundStyle(isCopied ? DesignTokens.Colors.statusSuccess : Color.primary)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Copy command to clipboard")
                .accessibilityLabel(isCopied ? "Copied \(example.title)" : "Copy \(example.title) command")
            }

            Text(example.command)
                .font(DesignTokens.Typography.code)
                .foregroundStyle(Color.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, DesignTokens.Spacing.xs)
                .padding(.vertical, DesignTokens.Spacing.xs)
                .background(DesignTokens.underPageBackground)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous)
                        .strokeBorder(DesignTokens.hairline, lineWidth: DesignTokens.borderHairline)
                )

            Text(example.description)
                .font(DesignTokens.Typography.rowSubtitle)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, DesignTokens.Spacing.sm)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    // MARK: - Helpers & Actions

    private var hairlineDivider: some View {
        Rectangle()
            .fill(DesignTokens.hairline)
            .frame(height: DesignTokens.borderHairline)
    }

    private func groupedItems<T>(
        _ items: [T],
        preferredOrder: [String],
        categoryOf: (T) -> String
    ) -> [(category: String, items: [T])] {
        var buckets: [String: [T]] = [:]
        var discoveredOrder: [String] = []
        for item in items {
            let category = categoryOf(item)
            if buckets[category] == nil {
                discoveredOrder.append(category)
            }
            buckets[category, default: []].append(item)
        }

        var orderedCategories: [String] = []
        for category in preferredOrder where buckets[category] != nil {
            orderedCategories.append(category)
        }
        for category in discoveredOrder where !orderedCategories.contains(category) {
            orderedCategories.append(category)
        }

        return orderedCategories.compactMap { category in
            guard let groupItems = buckets[category], !groupItems.isEmpty else { return nil }
            return (category: category, items: groupItems)
        }
    }

    private func closeSheet() {
        onDismiss?()
        dismiss()
    }

    private func runActionAfterDismiss(_ action: FeatureGuideAction) {
        if let onPerformAction {
            onPerformAction(action)
            closeSheet()
            return
        }
        let stateRef = state
        let inspectorHandler = onOpenInspector
        let openSettingsAction = openSettings
        closeSheet()
        Task { @MainActor in
            await Task.yield()
            action.perform(
                state: stateRef,
                onOpenInspector: inspectorHandler,
                onOpenSettings: {
                    if !PathConstants.isRunningUnderTests {
                        openSettingsAction()
                    }
                }
            )
        }
    }

    private func copyCLICommand(_ example: CLICommandExample) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(example.command, forType: .string)

        withAnimation(DesignTokens.snappySpring) {
            copiedCommandId = example.id
        }
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(DesignTokens.snappySpring) {
                if copiedCommandId == example.id {
                    copiedCommandId = nil
                }
            }
        }
    }

    private func restoreGuidanceTips() {
        guidanceStore.resetAllGuidance()
        withAnimation(DesignTokens.snappySpring) {
            tipsRestoredFeedback = true
        }
        tipsResetTask?.cancel()
        tipsResetTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(DesignTokens.snappySpring) {
                tipsRestoredFeedback = false
            }
        }
    }
}
