import SwiftUI
import AppKit

public struct RuntimeManifestPreviewView: View {
    public let project: ProjectProfile
    public let state: AppState

    @State var manifestJSON: String = ""

    private struct ManifestInputKey: Hashable, Sendable {
        let project: ProjectProfile
        let servers: [MCPServerDefinition]
    }

    public init(project: ProjectProfile, state: AppState) {
        self.project = project
        self.state = state
    }

    private nonisolated static let sensitiveParamKeys: Set<String> = [
        "token", "access_token", "api_key", "apikey", "key", "secret", "password", "auth"
    ]

    private nonisolated static func redactURLSecrets(_ rawURL: String) -> String {
        guard var components = URLComponents(string: rawURL),
              let items = components.queryItems, !items.isEmpty else {
            return rawURL
        }
        var changed = false
        components.queryItems = items.map { item in
            if let val = item.value, !val.isEmpty,
               sensitiveParamKeys.contains(item.name.lowercased()) {
                changed = true
                return URLQueryItem(name: item.name, value: "<REDACTED>")
            }
            return item
        }
        return changed ? (components.string ?? rawURL) : rawURL
    }

    private nonisolated static func redactArgsSecrets(_ args: [Any]) -> [Any] {
        let sensitiveFlags: Set<String> = ["--api-key", "--apikey", "--token", "--access-token", "--secret", "--password"]
        var redacted: [Any] = []
        var redactNext = false
        for rawArg in args {
            guard let str = rawArg as? String else {
                redacted.append(rawArg)
                redactNext = false
                continue
            }
            if redactNext {
                redacted.append(str.isEmpty ? str : "<REDACTED>")
                redactNext = false
                continue
            }
            let lower = str.lowercased()
            if sensitiveFlags.contains(lower) {
                redacted.append(str)
                redactNext = true
            } else if let eqIndex = str.firstIndex(of: "=") {
                let prefix = String(str[..<eqIndex])
                let suffix = String(str[str.index(after: eqIndex)...])
                if sensitiveFlags.contains(prefix.lowercased()) && !suffix.isEmpty {
                    redacted.append("\(prefix)=<REDACTED>")
                } else {
                    redacted.append(str)
                }
            } else {
                redacted.append(str)
            }
        }
        return redacted
    }

    nonisolated static func generateManifestJSON(project: ProjectProfile, servers: [MCPServerDefinition]) -> String {
        let serverMap = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
        var projectServers: [String: [String: Any]] = [:]

        for serverId in project.enabledMCPServerIds.sorted() where PathConstants.isSafeResourceId(serverId) {
            guard let server = serverMap[serverId] else { continue }
            var raw = server.config.mapValues { $0.toAny() }
            raw.removeValue(forKey: "disabled")

            if let envDict = raw["env"] as? [String: Any] {
                var redactedEnv: [String: Any] = [:]
                for (k, v) in envDict {
                    if let s = v as? String, !s.isEmpty {
                        redactedEnv[k] = "<REDACTED>"
                    } else {
                        redactedEnv[k] = v
                    }
                }
                raw["env"] = redactedEnv
            }

            if let headersDict = raw["headers"] as? [String: Any] {
                var redactedHeaders: [String: Any] = [:]
                for (k, v) in headersDict {
                    if let s = v as? String, !s.isEmpty {
                        redactedHeaders[k] = "<REDACTED>"
                    } else {
                        redactedHeaders[k] = v
                    }
                }
                raw["headers"] = redactedHeaders
            }

            if let argsArray = raw["args"] as? [Any] {
                raw["args"] = redactArgsSecrets(argsArray)
            }

            if let serverUrl = raw["serverUrl"] as? String {
                raw["serverUrl"] = redactURLSecrets(serverUrl)
            }
            if let url = raw["url"] as? String {
                raw["url"] = redactURLSecrets(url)
            }

            projectServers[serverId] = raw
        }

        let payload: [String: Any] = ["mcpServers": projectServers]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "{\n  \"mcpServers\" : {\n\n  }\n}"
    }

    @discardableResult
    func updateManifest() -> String {
        let generated = Self.generateManifestJSON(project: project, servers: state.servers)
        manifestJSON = generated
        return generated
    }

    @discardableResult
    func updateManifestAsync() async -> String {
        await updateManifestAsync(project: project, servers: state.servers)
    }

    @discardableResult
    func updateManifestAsync(project: ProjectProfile, servers: [MCPServerDefinition]) async -> String {
        let generated = await Task.detached(priority: .userInitiated) {
            Self.generateManifestJSON(project: project, servers: servers)
        }.value
        guard !Task.isCancelled else { return manifestJSON }
        manifestJSON = generated
        return generated
    }

    @discardableResult
    func handleRegenerate() -> String {
        state.triggerProjectSync(project: project)
        return updateManifest()
    }

    private var manifestInputKey: ManifestInputKey {
        ManifestInputKey(project: project, servers: state.servers)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: "chevron.left.forwardslash.chevron.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .accessibilityHidden(true)
                    Text("Runtime Manifest Preview")
                        .font(DesignTokens.Typography.sectionHeader)
                        .foregroundStyle(Color.primary)
                    Text(".agents/plugins/agy-manager/mcp_config.json")
                        .font(DesignTokens.Typography.code)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, DesignTokens.Spacing.xxs)
                        .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }

                Spacer()

                HStack(spacing: DesignTokens.Spacing.xs) {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(manifestJSON, forType: .string)
                    } label: {
                        HStack(spacing: DesignTokens.Spacing.xxs) {
                            Image(systemName: "doc.on.doc")
                            Text("Copy")
                        }
                        .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(manifestJSON.isEmpty)
                    .help("Copy runtime manifest JSON to clipboard")
                    .accessibilityLabel("Copy runtime manifest JSON")

                    Button {
                        handleRegenerate()
                    } label: {
                        HStack(spacing: DesignTokens.Spacing.xxs) {
                            Image(systemName: "arrow.clockwise")
                            Text("Regenerate")
                        }
                        .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Regenerate .agents/plugins/agy-manager configuration")
                    .accessibilityLabel("Regenerate runtime manifest")
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                Text(manifestJSON.isEmpty ? "Generating manifest preview…" : manifestJSON)
                    .font(DesignTokens.Typography.code)
                    .foregroundStyle(manifestJSON.isEmpty ? Color.secondary : DesignTokens.Colors.codeText)
                    .padding(DesignTokens.Spacing.sm)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DesignTokens.Colors.codeBackground)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.codeBorder, lineWidth: DesignTokens.borderStandard)
            )
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
        .task(id: manifestInputKey) {
            await updateManifestAsync(project: project, servers: state.servers)
        }
    }
}
