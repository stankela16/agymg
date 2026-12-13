import Foundation

extension SyncEngine {
    /// Converts a canonical Vault / Antigravity MCP server definition into OpenCode's `opencode.json` `"mcp"` format.
    /// - Local stdio: `{ "type": "local", "command": [cmd, ...args], "environment": {...}, "enabled": true }`
    /// - Remote HTTP/SSE: `{ "type": "remote", "url": ..., "headers": {...}, "enabled": true }`
    public func convertToOpenCodeMCPConfig(_ rawDict: [String: Any], enabled: Bool = true) -> [String: Any]? {
        if let rawURL = (rawDict["url"] as? String) ?? (rawDict["serverUrl"] as? String),
           !rawURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var entry: [String: Any] = [
                "type": "remote",
                "url": rawURL.trimmingCharacters(in: .whitespacesAndNewlines),
                "enabled": enabled
            ]
            if let headers = rawDict["headers"] as? [String: String], !headers.isEmpty {
                entry["headers"] = headers
            } else if let rawHeaders = rawDict["headers"] as? [String: Any] {
                let stringHeaders = rawHeaders.compactMapValues { $0 as? String }.filter { !$0.value.isEmpty }
                if !stringHeaders.isEmpty {
                    entry["headers"] = stringHeaders
                }
            }
            return entry
        }

        if let command = rawDict["command"] as? String,
           !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var commandArray: [String] = [command]
            if let args = rawDict["args"] as? [String] {
                commandArray.append(contentsOf: args)
            } else if let rawArgs = rawDict["args"] as? [Any] {
                commandArray.append(contentsOf: rawArgs.compactMap { $0 as? String })
            }
            var entry: [String: Any] = [
                "type": "local",
                "command": commandArray,
                "enabled": enabled
            ]
            if let env = rawDict["env"] as? [String: String], !env.isEmpty {
                entry["environment"] = env
            } else if let rawEnv = rawDict["env"] as? [String: Any] {
                let stringEnv = rawEnv.compactMapValues { $0 as? String }
                if !stringEnv.isEmpty {
                    entry["environment"] = stringEnv
                }
            }
            return entry
        }

        return nil
    }

    /// Synchronizes global enabled MCP servers (standalone + plugin-bundled) into `~/.config/opencode/opencode.json`.
    /// Preserves all non-MCP top-level keys (`provider`, `model`, `theme`, `$schema`, etc.) and any unmanaged MCP entries.
    /// Does nothing unless `~/.config/opencode/` or `opencode.json` already exists on disk (or `force == true`).
    public func syncOpenCodeGlobalConfig(
        servers: [MCPServerDefinition],
        enabledIds: Set<String>,
        allPlugins: [PluginDefinition] = [],
        enabledPluginIds: Set<String> = [],
        force: Bool = false
    ) throws {
        let fm = FileManager.default
        let openCodeDir = PathConstants.openCodeConfigDirectory
        let openCodeFile = PathConstants.openCodeConfigFile.resolvingSymlinksInPath()

        let hasOpenCode = fm.fileExists(atPath: openCodeFile.path) || fm.fileExists(atPath: openCodeDir.path)
        guard force || hasOpenCode else { return }

        let serverMap = Dictionary(uniqueKeysWithValues: servers.map { ($0.id, $0) })
        let bundledIndex = PluginScannerService.bundledMCPIndex(
            for: allPlugins,
            enabledPluginIds: enabledPluginIds
        )
        let effectiveEnabledIds = enabledIds.filter { serverId in
            PathConstants.isSafeResourceId(serverId) &&
            bundledIndex.conflictingPluginId(for: serverId, server: serverMap[serverId]) == nil
        }

        var desiredManaged: [String: [String: Any]] = [:]
        var managedIdsToClean = Set(servers.map(\.id))

        for server in servers where PathConstants.isSafeResourceId(server.id) && effectiveEnabledIds.contains(server.id) {
            let raw = server.config.mapValues { $0.toAny() }
            if let converted = convertToOpenCodeMCPConfig(raw, enabled: true) {
                desiredManaged[server.id] = converted
            }
        }

        let vaultPluginsDir = PathConstants.vaultPluginsDirectory
        for plugin in allPlugins where PathConstants.isSafeResourceId(plugin.id) && plugin.id != "agy-manager" {
            let vaultPluginURL = vaultPluginsDir.appendingPathComponent(plugin.id)
            let sourcePluginURL = fm.fileExists(atPath: vaultPluginURL.path)
                ? vaultPluginURL
                : URL(fileURLWithPath: plugin.path)
            let pluginMCPFile = sourcePluginURL.appendingPathComponent("mcp_config.json")
            guard let data = try? Data(contentsOf: pluginMCPFile),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pluginServers = json["mcpServers"] as? [String: [String: Any]] else {
                continue
            }
            for (serverId, rawConfig) in pluginServers where PathConstants.isSafeResourceId(serverId) {
                managedIdsToClean.insert(serverId)
                if enabledPluginIds.contains(plugin.id),
                   let converted = convertToOpenCodeMCPConfig(rawConfig, enabled: true) {
                    desiredManaged[serverId] = converted
                }
            }
        }

        try FileLock.withFileLock(at: openCodeFile) {
            var rootDict: [String: Any] = [:]
            if fm.fileExists(atPath: openCodeFile.path) {
                let existingData = try Data(contentsOf: openCodeFile)
                if let existingJSON = try JSONSerialization.jsonObject(with: existingData) as? [String: Any] {
                    rootDict = existingJSON
                }
            }

            var mcpDict = (rootDict["mcp"] as? [String: Any]) ?? [:]
            for managedId in managedIdsToClean where desiredManaged[managedId] == nil {
                mcpDict.removeValue(forKey: managedId)
            }
            for (serverId, entry) in desiredManaged {
                mcpDict[serverId] = entry
            }

            // Skip write if unchanged (and file already exists or nothing to write)
            if fm.fileExists(atPath: openCodeFile.path),
               (rootDict["mcp"] as? NSDictionary) == (mcpDict as NSDictionary) {
                return
            }
            if !fm.fileExists(atPath: openCodeFile.path) && mcpDict.isEmpty && !force {
                return
            }

            rootDict["mcp"] = mcpDict
            let data = try JSONSerialization.data(withJSONObject: rootDict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try PathConstants.writeSecureData(data, to: openCodeFile, permissions: 0o600, preserveExistingPermissions: true)
        }
    }

    internal func removeFromOpenCodeConfig(serverIds: Set<String>) throws {
        guard !serverIds.isEmpty else { return }
        let fm = FileManager.default
        let openCodeFile = PathConstants.openCodeConfigFile.resolvingSymlinksInPath()
        guard fm.fileExists(atPath: openCodeFile.path) else { return }

        try FileLock.withFileLock(at: openCodeFile) {
            let existingData = try Data(contentsOf: openCodeFile)
            guard var rootDict = try JSONSerialization.jsonObject(with: existingData) as? [String: Any],
                  var mcpDict = rootDict["mcp"] as? [String: Any] else {
                return
            }
            var changed = false
            for id in serverIds where mcpDict.removeValue(forKey: id) != nil {
                changed = true
            }
            guard changed else { return }
            rootDict["mcp"] = mcpDict
            let updatedData = try JSONSerialization.data(withJSONObject: rootDict, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            try PathConstants.writeSecureData(updatedData, to: openCodeFile, permissions: 0o600, preserveExistingPermissions: true)
        }
    }
}
