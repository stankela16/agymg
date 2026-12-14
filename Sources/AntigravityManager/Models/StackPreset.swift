import Foundation

public struct StackPreset: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var summary: String
    public var iconName: String
    public var isBuiltIn: Bool
    /// Explicit resource IDs preferred by this preset (used directly for custom presets and exact matches).
    public var mcpServerIds: [String]
    public var skillIds: [String]
    public var pluginIds: [String]
    /// Keyword tags used to dynamically match resources present in the user's Vault.
    public var mcpKeywords: [String]
    public var skillKeywords: [String]
    public var pluginKeywords: [String]

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case summary
        case iconName
        case isBuiltIn
        case mcpServerIds
        case skillIds
        case pluginIds
        case mcpKeywords
        case skillKeywords
        case pluginKeywords
    }

    public init(
        id: String,
        name: String,
        summary: String,
        iconName: String = "square.stack.3d.up",
        isBuiltIn: Bool = false,
        mcpServerIds: [String] = [],
        skillIds: [String] = [],
        pluginIds: [String] = [],
        mcpKeywords: [String] = [],
        skillKeywords: [String] = [],
        pluginKeywords: [String] = []
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.iconName = iconName
        self.isBuiltIn = isBuiltIn
        self.mcpServerIds = mcpServerIds
        self.skillIds = skillIds
        self.pluginIds = pluginIds
        self.mcpKeywords = mcpKeywords
        self.skillKeywords = skillKeywords
        self.pluginKeywords = pluginKeywords
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        summary = try container.decodeIfPresent(String.self, forKey: .summary) ?? ""
        iconName = try container.decodeIfPresent(String.self, forKey: .iconName) ?? "square.stack.3d.up"
        isBuiltIn = try container.decodeIfPresent(Bool.self, forKey: .isBuiltIn) ?? false
        mcpServerIds = try container.decodeIfPresent([String].self, forKey: .mcpServerIds) ?? []
        skillIds = try container.decodeIfPresent([String].self, forKey: .skillIds) ?? []
        pluginIds = try container.decodeIfPresent([String].self, forKey: .pluginIds) ?? []
        mcpKeywords = try container.decodeIfPresent([String].self, forKey: .mcpKeywords) ?? []
        skillKeywords = try container.decodeIfPresent([String].self, forKey: .skillKeywords) ?? []
        pluginKeywords = try container.decodeIfPresent([String].self, forKey: .pluginKeywords) ?? []
    }
}

public struct ResolvedStackPreset: Sendable, Equatable {
    public let preset: StackPreset
    public let matchedMCPServerIds: Set<String>
    public let matchedSkillIds: Set<String>
    public let matchedPluginIds: Set<String>

    public var totalMatchedCount: Int {
        matchedMCPServerIds.count + matchedSkillIds.count + matchedPluginIds.count
    }

    public init(
        preset: StackPreset,
        matchedMCPServerIds: Set<String>,
        matchedSkillIds: Set<String>,
        matchedPluginIds: Set<String>
    ) {
        self.preset = preset
        self.matchedMCPServerIds = matchedMCPServerIds
        self.matchedSkillIds = matchedSkillIds
        self.matchedPluginIds = matchedPluginIds
    }
}
