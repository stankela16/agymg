import Foundation

public struct MCPServerDefinition: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var category: String
    public var config: [String: JSONValue]

    public init(id: String, name: String? = nil, category: String? = nil, config: [String: JSONValue]) {
        self.id = id
        self.name = name ?? id
        self.category = category ?? MCPServerDefinition.guessCategory(for: id)
        self.config = config
    }

    public var serverUrl: String? {
        config["serverUrl"]?.stringValue ?? config["url"]?.stringValue
    }

    public var command: String? {
        config["command"]?.stringValue
    }

    public var isRemote: Bool {
        serverUrl != nil
    }

    public var transportLabel: String {
        if let explicitType = config["type"]?.stringValue?.lowercased(), explicitType == "sse" {
            return "Remote SSE"
        }
        return isRemote ? "Remote HTTP" : "Local stdio"
    }

    public var displayEndpoint: String {
        if let url = serverUrl {
            return url
        }
        return Self.abbreviatingHome(summary)
    }

    public static func abbreviatingHome(_ text: String) -> String {
        let candidates = [
            PathConstants.homeDirectory.path,
            PathConstants.effectiveHomeDirectory.path,
            NSHomeDirectory()
        ]
        var result = text
        for prefix in candidates where !prefix.isEmpty && prefix != "/" {
            if result.contains(prefix) {
                result = result.replacingOccurrences(of: prefix, with: "~")
            }
        }
        return result
    }

    public var summary: String {
        if let url = serverUrl {
            return url
        }
        if let cmd = command {
            if let args = config["args"]?.arrayValue {
                let stringArgs = args.compactMap(\.stringValue)
                if let targetArg = stringArgs.first(where: { !$0.hasPrefix("-") }) ?? stringArgs.first {
                    return "\(cmd) \(targetArg)"
                }
            }
            return cmd
        }
        return "Custom MCP Server"
    }

    public static func guessCategory(for id: String) -> String {
        let lower = id.lowercased()
        if lower.contains("supabase") || lower.contains("db") || lower.contains("sql") {
            return "Database"
        } else if lower.contains("git") {
            return "Git"
        } else if lower.contains("cloud") || lower.contains("digitalocean") || lower.contains("vercel") || lower.contains("netlify") || lower.contains("gcloud") {
            return "Cloud"
        } else if lower.contains("umami") || lower.contains("posthog") || lower.contains("analytics") {
            return "Analytics"
        } else if lower.contains("brevo") || lower.contains("mail") || lower.contains("telegram") {
            return "Communication"
        } else if lower.contains("polar") {
            return "Payments"
        } else if lower.contains("figma") {
            return "Design"
        } else {
            return "Tools"
        }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(name)
        hasher.combine(category)
        for key in config.keys.sorted() {
            hasher.combine(key)
            if let val = config[key] {
                Self.hashJSONValue(val, into: &hasher)
            }
        }
    }

    public static func == (lhs: MCPServerDefinition, rhs: MCPServerDefinition) -> Bool {
        lhs.id == rhs.id &&
        lhs.name == rhs.name &&
        lhs.category == rhs.category &&
        lhs.config == rhs.config
    }

    private static func hashJSONValue(_ value: JSONValue, into hasher: inout Hasher) {
        switch value {
        case .string(let s):
            hasher.combine(0)
            hasher.combine(s)
        case .int(let i):
            hasher.combine(1)
            hasher.combine(i)
        case .double(let d):
            hasher.combine(2)
            hasher.combine(d)
        case .bool(let b):
            hasher.combine(3)
            hasher.combine(b)
        case .object(let dict):
            hasher.combine(4)
            for k in dict.keys.sorted() {
                hasher.combine(k)
                if let v = dict[k] {
                    hashJSONValue(v, into: &hasher)
                }
            }
        case .array(let arr):
            hasher.combine(5)
            hasher.combine(arr.count)
            for item in arr {
                hashJSONValue(item, into: &hasher)
            }
        case .null:
            hasher.combine(6)
        }
    }
}
