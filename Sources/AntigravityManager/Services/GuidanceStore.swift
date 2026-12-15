import Foundation
import Observation

/// Milestones tracked by the endowed-progress Mastery Checklist.
public enum GuidanceMilestone: String, CaseIterable, Identifiable, Sendable {
    case vaultReady
    case workspacesConnected
    case isolatedProjectTool
    case triedQuickSwitcher
    case checkedHealthOrInspector

    public var id: String { rawValue }
}

/// Dismissible one-line contextual tip identifiers rendered inline across views.
public enum GuidanceTipID: String, CaseIterable, Identifiable, Sendable {
    case workspaceInspector = "tip.workspace.inspector"
    case globalCoreLean = "tip.library.globalCoreLean"

    public var id: String { rawValue }
}

/// Pure view-model row representing one milestone inside `GuidanceChecklistStrip`.
public struct GuidanceChecklistItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let milestone: GuidanceMilestone
    public let title: String
    public let subtitle: String
    public let actionLabel: String
    public let action: FeatureGuideAction
    public let isCompleted: Bool

    public init(
        id: String? = nil,
        milestone: GuidanceMilestone,
        title: String,
        subtitle: String,
        actionLabel: String,
        action: FeatureGuideAction,
        isCompleted: Bool
    ) {
        self.id = id ?? milestone.rawValue
        self.milestone = milestone
        self.title = title
        self.subtitle = subtitle
        self.actionLabel = actionLabel
        self.action = action
        self.isCompleted = isCompleted
    }
}

/// Zero-body-I/O `@Observable` guidance store managing endowed-progress milestones,
/// dismissible inline tips, and Right Inspector layout persistence.
///
/// Reads `UserDefaults` once in `init` and writes strictly on mutation. Under `swift test`,
/// instances backed by `UserDefaults.standard` stay in-memory only so host defaults are never read or modified.
@MainActor
@Observable
public final class GuidanceStore {
    public static let shared = GuidanceStore()

    public static let checklistDismissedKey = "agymg.guidance.checklistDismissed"
    public static let dismissedTipIdsKey = "agymg.guidance.dismissedTipIds"
    public static let completedMilestonesKey = "agymg.guidance.completedMilestones"
    public static let rememberedInspectorOpenKey = "agymg.guidance.rememberedInspectorOpen"

    @ObservationIgnored
    private let userDefaults: UserDefaults
    @ObservationIgnored
    private let usesStandardDefaults: Bool

    private var shouldPersist: Bool {
        !usesStandardDefaults || !PathConstants.isRunningUnderTests
    }

    public var isChecklistDismissed: Bool {
        didSet {
            guard isChecklistDismissed != oldValue, shouldPersist else { return }
            userDefaults.set(isChecklistDismissed, forKey: Self.checklistDismissedKey)
        }
    }

    public var dismissedTipIds: Set<String> {
        didSet {
            guard dismissedTipIds != oldValue, shouldPersist else { return }
            userDefaults.set(Array(dismissedTipIds).sorted(), forKey: Self.dismissedTipIdsKey)
        }
    }

    public var completedInteractionMilestones: Set<GuidanceMilestone> {
        didSet {
            guard completedInteractionMilestones != oldValue, shouldPersist else { return }
            let rawValues = completedInteractionMilestones.map(\.rawValue).sorted()
            userDefaults.set(rawValues, forKey: Self.completedMilestonesKey)
        }
    }

    public var rememberedInspectorOpen: Bool {
        didSet {
            guard rememberedInspectorOpen != oldValue, shouldPersist else { return }
            userDefaults.set(rememberedInspectorOpen, forKey: Self.rememberedInspectorOpenKey)
        }
    }

    public init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let isStandard = (userDefaults === UserDefaults.standard)
        self.usesStandardDefaults = isStandard

        if isStandard && PathConstants.isRunningUnderTests {
            self.isChecklistDismissed = false
            self.dismissedTipIds = []
            self.completedInteractionMilestones = []
            self.rememberedInspectorOpen = false
        } else {
            self.isChecklistDismissed = (userDefaults.object(forKey: Self.checklistDismissedKey) as? Bool) ?? false
            let storedTips = userDefaults.stringArray(forKey: Self.dismissedTipIdsKey) ?? []
            self.dismissedTipIds = Set(storedTips)
            let storedMilestones = userDefaults.stringArray(forKey: Self.completedMilestonesKey) ?? []
            self.completedInteractionMilestones = Set(storedMilestones.compactMap(GuidanceMilestone.init(rawValue:)))
            self.rememberedInspectorOpen = (userDefaults.object(forKey: Self.rememberedInspectorOpenKey) as? Bool) ?? false
        }
    }

    // MARK: - Pure Zero-I/O Evaluators

    /// Evaluates the 5 endowed-progress milestones by combining live `AppState` truth
    /// with recorded interaction milestones so existing setups start credited automatically.
    public func milestones(for state: AppState) -> [GuidanceChecklistItem] {
        let hasVaultResources = !state.servers.isEmpty
            || !state.skills.isEmpty
            || !state.plugins.isEmpty
            || completedInteractionMilestones.contains(.vaultReady)

        let hasWorkspaces = !state.projects.isEmpty
            || completedInteractionMilestones.contains(.workspacesConnected)

        let hasProjectScopedTool = state.projects.contains { project in
            !project.enabledMCPServerIds.isEmpty
                || !project.enabledSkillIds.isEmpty
                || !project.enabledPluginIds.isEmpty
        } || completedInteractionMilestones.contains(.isolatedProjectTool)

        let hasTriedQuickSwitcher = completedInteractionMilestones.contains(.triedQuickSwitcher)
        let hasCheckedHealthOrInspector = completedInteractionMilestones.contains(.checkedHealthOrInspector)

        return [
            GuidanceChecklistItem(
                milestone: .vaultReady,
                title: "Populate your Master Vault",
                subtitle: "Store MCP servers, skills, and plugins in one safe catalog — nothing runs until enabled.",
                actionLabel: "Import Tool",
                action: .openOmniImport,
                isCompleted: hasVaultResources
            ),
            GuidanceChecklistItem(
                milestone: .workspacesConnected,
                title: "Connect a workspace",
                subtitle: "Link your repositories so agymg can isolate tools per project and follow your active IDE.",
                actionLabel: "Open Workspace",
                action: .openActiveWorkspace,
                isCompleted: hasWorkspaces
            ),
            GuidanceChecklistItem(
                milestone: .isolatedProjectTool,
                title: "Scope a tool to one project",
                subtitle: "Keep Global Core lean and enable specialized MCPs or skills only in the repo that needs them.",
                actionLabel: "Configure Project",
                action: .openActiveWorkspace,
                isCompleted: hasProjectScopedTool
            ),
            GuidanceChecklistItem(
                milestone: .triedQuickSwitcher,
                title: "Try Quick-Switcher",
                subtitle: "Toggle any MCP server, skill, or plugin in two seconds without leaving your editor.",
                actionLabel: "Try Now",
                action: .openQuickSwitcher,
                isCompleted: hasTriedQuickSwitcher
            ),
            GuidanceChecklistItem(
                milestone: .checkedHealthOrInspector,
                title: "Inspect Health or Right Inspector",
                subtitle: "Review startup context cost, 30-day dormant tools, live agent pulse, and git safety audits.",
                actionLabel: "Open Health",
                action: .openHealth,
                isCompleted: hasCheckedHealthOrInspector
            )
        ]
    }

    public func completedCount(for state: AppState) -> Int {
        milestones(for: state).filter(\.isCompleted).count
    }

    public func isTipVisible(_ tip: GuidanceTipID) -> Bool {
        !dismissedTipIds.contains(tip.rawValue)
    }

    // MARK: - Mutations

    public func dismissTip(_ tip: GuidanceTipID) {
        guard !dismissedTipIds.contains(tip.rawValue) else { return }
        dismissedTipIds.insert(tip.rawValue)
    }

    public func dismissChecklist() {
        isChecklistDismissed = true
    }

    public func markMilestone(_ milestone: GuidanceMilestone) {
        guard !completedInteractionMilestones.contains(milestone) else { return }
        completedInteractionMilestones.insert(milestone)
    }

    /// Restores the dismissed checklist, all inline tips, and interaction milestones.
    public func resetAllGuidance() {
        isChecklistDismissed = false
        dismissedTipIds = []
        completedInteractionMilestones = []
    }
}
