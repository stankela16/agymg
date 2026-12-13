import Foundation

public struct PluginDefinition: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var description: String
    public var path: String
    public var hasMCP: Bool
    public var hasSkills: Bool
    public var hasBinariesOrAuth: Bool
    public var version: String?

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case description
        case path
        case hasMCP
        case hasSkills
        case hasBinariesOrAuth
        case version
    }

    public init(
        id: String,
        name: String? = nil,
        description: String = "",
        path: String,
        hasMCP: Bool = false,
        hasSkills: Bool = false,
        hasBinariesOrAuth: Bool = false,
        version: String? = nil
    ) {
        self.id = id
        self.name = name ?? PluginDefinition.formatName(id)
        self.description = description
        self.path = path
        self.hasMCP = hasMCP
        self.hasSkills = hasSkills
        self.hasBinariesOrAuth = hasBinariesOrAuth
        self.version = version
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        path = try container.decode(String.self, forKey: .path)
        hasMCP = try container.decodeIfPresent(Bool.self, forKey: .hasMCP) ?? false
        hasSkills = try container.decodeIfPresent(Bool.self, forKey: .hasSkills) ?? false
        hasBinariesOrAuth = try container.decodeIfPresent(Bool.self, forKey: .hasBinariesOrAuth) ?? false
        version = try container.decodeIfPresent(String.self, forKey: .version)
    }

    public static func formatName(_ id: String) -> String {
        id.replacingOccurrences(of: "-plugin", with: "")
            .split(separator: "-")
            .map { $0.capitalized }
            .joined(separator: " ")
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(name)
        hasher.combine(description)
        hasher.combine(path)
        hasher.combine(hasMCP)
        hasher.combine(hasSkills)
        hasher.combine(hasBinariesOrAuth)
        hasher.combine(version)
    }

    public static func == (lhs: PluginDefinition, rhs: PluginDefinition) -> Bool {
        lhs.id == rhs.id &&
        lhs.name == rhs.name &&
        lhs.description == rhs.description &&
        lhs.path == rhs.path &&
        lhs.hasMCP == rhs.hasMCP &&
        lhs.hasSkills == rhs.hasSkills &&
        lhs.hasBinariesOrAuth == rhs.hasBinariesOrAuth &&
        lhs.version == rhs.version
    }
}
