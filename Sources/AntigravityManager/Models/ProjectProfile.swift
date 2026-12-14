import Foundation

public struct ProjectProfile: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var path: String
    public var enabledMCPServerIds: Set<String>
    public var enabledSkillIds: Set<String>
    public var enabledPluginIds: Set<String>
    public var dismissedRecommendationKeys: Set<String>
    /// Transient runtime flag indicating that `path` was not present on disk when loaded (not persisted to `projects.json`).
    public var isMissingOnDisk: Bool = false

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case path
        case enabledMCPServerIds
        case enabledSkillIds
        case enabledPluginIds
        case dismissedRecommendationKeys
    }

    public init(
        id: String,
        name: String,
        path: String,
        enabledMCPServerIds: Set<String> = [],
        enabledSkillIds: Set<String> = [],
        enabledPluginIds: Set<String> = [],
        dismissedRecommendationKeys: Set<String> = [],
        isMissingOnDisk: Bool = false
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.enabledMCPServerIds = enabledMCPServerIds
        self.enabledSkillIds = enabledSkillIds
        self.enabledPluginIds = enabledPluginIds
        self.dismissedRecommendationKeys = dismissedRecommendationKeys
        self.isMissingOnDisk = isMissingOnDisk
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        path = try container.decode(String.self, forKey: .path)
        enabledMCPServerIds = try container.decodeIfPresent(Set<String>.self, forKey: .enabledMCPServerIds) ?? []
        enabledSkillIds = try container.decodeIfPresent(Set<String>.self, forKey: .enabledSkillIds) ?? []
        enabledPluginIds = try container.decodeIfPresent(Set<String>.self, forKey: .enabledPluginIds) ?? []
        dismissedRecommendationKeys = try container.decodeIfPresent(Set<String>.self, forKey: .dismissedRecommendationKeys) ?? []
        isMissingOnDisk = false
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(name)
        hasher.combine(path)
        hasher.combine(enabledMCPServerIds)
        hasher.combine(enabledSkillIds)
        hasher.combine(enabledPluginIds)
        hasher.combine(dismissedRecommendationKeys)
        hasher.combine(isMissingOnDisk)
    }

    /// Compares only the persisted fields serialized to `projects.json` (excluding transient `isMissingOnDisk`).
    public func persistedEquals(_ other: ProjectProfile) -> Bool {
        id == other.id &&
        name == other.name &&
        path == other.path &&
        enabledMCPServerIds == other.enabledMCPServerIds &&
        enabledSkillIds == other.enabledSkillIds &&
        enabledPluginIds == other.enabledPluginIds &&
        dismissedRecommendationKeys == other.dismissedRecommendationKeys
    }

    /// Deterministic sort comparator for `projects.json` persistence so equal-name projects never flip order across loads.
    public static func persistedSortComparator(_ lhs: ProjectProfile, _ rhs: ProjectProfile) -> Bool {
        let lhsName = lhs.name.lowercased()
        let rhsName = rhs.name.lowercased()
        if lhsName != rhsName { return lhsName < rhsName }
        if lhs.path != rhs.path { return lhs.path < rhs.path }
        return lhs.id < rhs.id
    }

    public static func == (lhs: ProjectProfile, rhs: ProjectProfile) -> Bool {
        lhs.persistedEquals(rhs) &&
        lhs.isMissingOnDisk == rhs.isMissingOnDisk
    }
}
