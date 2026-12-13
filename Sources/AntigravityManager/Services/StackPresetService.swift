import Foundation
import Darwin

public struct StackPresetService: Sendable {
    public init() {}

    public static let builtInPresets: [StackPreset] = [
        StackPreset(
            id: "swift-macos",
            name: "Swift / macOS",
            summary: "Apple HIG, SwiftUI/AppKit, Xcode & SwiftPM tooling",
            iconName: "swift",
            isBuiltIn: true,
            mcpKeywords: ["xcode", "apple", "swift", "ios", "macos"],
            skillKeywords: ["swift", "swiftui", "macos", "appkit", "xcode", "ios", "apple", "spm", "menubar"],
            pluginKeywords: ["macos", "swift", "apple", "xcode"]
        ),
        StackPreset(
            id: "web-fullstack",
            name: "Web / Fullstack",
            summary: "Frontend UI, React/Next.js, browser DevTools & database tooling",
            iconName: "globe",
            isBuiltIn: true,
            mcpKeywords: ["supabase", "vercel", "shadcn", "posthog", "figma", "playwright", "chrome", "postgres", "stripe"],
            skillKeywords: ["web", "react", "nextjs", "frontend", "tailwind", "ui", "ux", "a11y", "design", "css"],
            pluginKeywords: ["web", "chrome", "devtools", "figma", "frontend"]
        ),
        StackPreset(
            id: "backend-devops",
            name: "Backend / DevOps",
            summary: "Containers, cloud infrastructure, databases & security workflows",
            iconName: "server.rack",
            isBuiltIn: true,
            mcpKeywords: ["postgres", "sql", "supabase", "cloudflare", "aws", "gcloud", "digitalocean", "docker", "github"],
            skillKeywords: ["docker", "devops", "vps", "cloud", "aws", "cloudflare", "security", "backend", "api", "python", "rust", "golang"],
            pluginKeywords: ["cloudflare", "aws", "devops", "cloud"]
        ),
        StackPreset(
            id: "minimal-clean",
            name: "Minimal / Clean",
            summary: "Lean workspace with zero extra project-scoped MCPs, skills, or plugins",
            iconName: "sparkles",
            isBuiltIn: true
        )
    ]

    private static let excludedMetaSkills: Set<String> = [
        "ask", "vault", "handoff", "grill-plan", "boost-mode",
        "skill-creator", "consult-claude", "consult-antigravity",
        "automation", "plugin", "run-workflow", "find-skills"
    ]

    public func loadCustomPresets(from fileURL: URL = PathConstants.vaultPresetsFile) -> [StackPreset] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return [] }
        do {
            return try FileLock.withFileLock(at: fileURL, shared: true) {
                let data = try Data(contentsOf: fileURL)
                let decoded = try JSONDecoder().decode([StackPreset].self, from: data)
                return decoded.map { preset in
                    var copy = preset
                    copy.isBuiltIn = false
                    return copy
                }.sorted { $0.name.lowercased() < $1.name.lowercased() }
            }
        } catch {
            PersistentLogger.shared.error("Failed to load custom presets from \(fileURL.path): \(error.localizedDescription)", category: "presets")
            return []
        }
    }

    public func saveCustomPresets(_ presets: [StackPreset], to fileURL: URL = PathConstants.vaultPresetsFile) throws {
        let customOnly = presets
            .filter { !$0.isBuiltIn }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(customOnly)

        try FileLock.withFileLock(at: fileURL) {
            try PathConstants.writeSecureData(data, to: fileURL, permissions: 0o600)
        }
    }

    public func allPresets(customFileURL: URL = PathConstants.vaultPresetsFile) -> [StackPreset] {
        Self.builtInPresets + loadCustomPresets(from: customFileURL)
    }

    public func upsertCustomPreset(_ preset: StackPreset, fileURL: URL = PathConstants.vaultPresetsFile) throws {
        var existing = loadCustomPresets(from: fileURL)
        var sanitized = preset
        sanitized.isBuiltIn = false
        existing.removeAll { $0.id == sanitized.id }
        existing.append(sanitized)
        try saveCustomPresets(existing, to: fileURL)
    }

    public func deleteCustomPreset(id: String, fileURL: URL = PathConstants.vaultPresetsFile) throws {
        var existing = loadCustomPresets(from: fileURL)
        existing.removeAll { $0.id == id }
        try saveCustomPresets(existing, to: fileURL)
    }

    /// Dynamically resolves a preset's explicit IDs and keyword tags to the resources actually present in the Vault.
    public func resolve(
        _ preset: StackPreset,
        availableServers: [MCPServerDefinition],
        availableSkills: [SkillDefinition],
        availablePlugins: [PluginDefinition]
    ) -> ResolvedStackPreset {
        let availableServerIds = Set(availableServers.map(\.id))
        let availableSkillIds = Set(availableSkills.map(\.id))
        let availablePluginIds = Set(availablePlugins.map(\.id))

        var matchedMCPs = Set(preset.mcpServerIds).intersection(availableServerIds)
        var matchedSkills = Set(preset.skillIds).intersection(availableSkillIds)
        var matchedPlugins = Set(preset.pluginIds).intersection(availablePluginIds)

        let mcpKeywords = Set(preset.mcpKeywords.map { $0.lowercased() })
        if !mcpKeywords.isEmpty {
            for server in availableServers {
                let tokens = Self.tokenize("\(server.id) \(server.name) \(server.category)")
                if !tokens.isDisjoint(with: mcpKeywords) {
                    matchedMCPs.insert(server.id)
                }
            }
        }

        let skillKeywords = Set(preset.skillKeywords.map { $0.lowercased() })
        if !skillKeywords.isEmpty {
            for skill in availableSkills {
                if Self.excludedMetaSkills.contains(skill.id.lowercased()) { continue }
                let tokens = Self.tokenize("\(skill.id) \(skill.name) \(skill.description) \(skill.category)")
                if !tokens.isDisjoint(with: skillKeywords) {
                    matchedSkills.insert(skill.id)
                }
            }
        }

        let pluginKeywords = Set(preset.pluginKeywords.map { $0.lowercased() })
        if !pluginKeywords.isEmpty {
            for plugin in availablePlugins where plugin.id != "agy-manager" {
                let tokens = Self.tokenize("\(plugin.id) \(plugin.name) \(plugin.description)")
                if !tokens.isDisjoint(with: pluginKeywords) {
                    matchedPlugins.insert(plugin.id)
                }
            }
        }

        // Deduplicate standalone MCPs already provided by matched plugins
        let bundledIndex = PluginScannerService.bundledMCPIndex(
            for: availablePlugins,
            enabledPluginIds: matchedPlugins
        )
        let serverMap = Dictionary(uniqueKeysWithValues: availableServers.map { ($0.id, $0) })
        matchedMCPs = matchedMCPs.filter { serverId in
            bundledIndex.conflictingPluginId(for: serverId, server: serverMap[serverId]) == nil
        }

        return ResolvedStackPreset(
            preset: preset,
            matchedMCPServerIds: matchedMCPs,
            matchedSkillIds: matchedSkills,
            matchedPluginIds: matchedPlugins
        )
    }

    /// Applies a preset to a `ProjectProfile`. Applying `minimal-clean` or setting `replaceExisting: true`
    /// replaces the project's selections; otherwise matched resources are merged into the project.
    public func apply(
        _ preset: StackPreset,
        to project: ProjectProfile,
        availableServers: [MCPServerDefinition],
        availableSkills: [SkillDefinition],
        availablePlugins: [PluginDefinition],
        replaceExisting: Bool = false
    ) -> ProjectProfile {
        let resolved = resolve(
            preset,
            availableServers: availableServers,
            availableSkills: availableSkills,
            availablePlugins: availablePlugins
        )
        var updated = project
        if replaceExisting || preset.id == "minimal-clean" {
            updated.enabledMCPServerIds = resolved.matchedMCPServerIds
            updated.enabledSkillIds = resolved.matchedSkillIds
            updated.enabledPluginIds = resolved.matchedPluginIds
        } else {
            updated.enabledMCPServerIds.formUnion(resolved.matchedMCPServerIds)
            updated.enabledSkillIds.formUnion(resolved.matchedSkillIds)
            updated.enabledPluginIds.formUnion(resolved.matchedPluginIds)
        }
        return updated
    }

    /// Suggests the best-matching built-in preset for an inspected repository stack.
    public func suggestPreset(for stack: ProjectStackInspection) -> StackPreset? {
        if stack.hasSwiftPackage || stack.hasXcodeProject {
            return Self.builtInPresets.first { $0.id == "swift-macos" }
        }
        if stack.hasWebFrontendMarker || stack.hasShadcnMarker || stack.hasVercelMarker {
            return Self.builtInPresets.first { $0.id == "web-fullstack" }
        }
        if stack.hasDockerOrVPSMarker || stack.hasCloudflareMarker || stack.hasAWSMarker
            || stack.hasPythonMarker || stack.hasGoMarker || stack.hasRustMarker {
            return Self.builtInPresets.first { $0.id == "backend-devops" }
        }
        return nil
    }

    private static func tokenize(_ text: String) -> Set<String> {
        let parts = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
        return Set(parts.filter { $0.count >= 2 })
    }
}
