import SwiftUI
import AppKit

public struct EditMCPServerSheet: View {
    @Bindable var state: AppState
    public let server: MCPServerDefinition?
    public var addToGlobal: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var serverId: String = ""
    @State private var displayName: String = ""
    @State private var selectedCategory: String = "Tools"
    @State private var transportMode: TransportMode = .stdio
    @State private var command: String = "npx"
    @State private var argsText: String = ""
    @State private var envPairs: [EnvPair] = []
    @State private var serverUrl: String = ""
    @State private var headerPairs: [EnvPair] = []
    @State private var activateGlobally: Bool = false
    @State private var isSaving: Bool = false

    // Collapsible Quick-Fill Snippet state
    @State private var isQuickFillExpanded: Bool = false
    @State private var quickFillSnippet: String = ""
    @State private var quickFillFeedback: String? = nil
    @State private var quickFillError: String? = nil
    @State private var quickFillWarnings: [ImportSecurityWarning] = []

    public enum TransportMode: String, CaseIterable, Identifiable {
        case stdio = "Command (Stdio)"
        case remote = "Remote (SSE / HTTP)"
        public var id: String { rawValue }
    }

    public struct EnvPair: Identifiable {
        public let id = UUID()
        public var key: String
        public var value: String
        public var isRevealed: Bool

        public init(key: String, value: String, isRevealed: Bool = false) {
            self.key = key
            self.value = value
            self.isRevealed = isRevealed
        }
    }

    private let categories = [
        "Tools", "Database", "Git", "Cloud", "Analytics", "Communication", "Payments", "Design"
    ]

    public init(state: AppState, server: MCPServerDefinition? = nil, addToGlobal: Bool = false) {
        self.state = state
        self.server = server
        self.addToGlobal = addToGlobal
    }

    private var isEditing: Bool { server != nil }

    public static func isSensitiveKey(_ key: String) -> Bool {
        let upper = key.uppercased()
        let markers = ["KEY", "TOKEN", "SECRET", "AUTH", "PASSWORD", "PASS", "CREDENTIAL", "PRIVATE", "COOKIE", "BEARER"]
        return markers.contains { upper.contains($0) }
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                    quickFillDisclosureSection

                    // ID & Name
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                            Text("Server ID")
                                .font(DesignTokens.Typography.sectionHeader)
                                .foregroundStyle(Color.primary)
                            TextField("e.g., supabase", text: $serverId)
                                .textFieldStyle(.roundedBorder)
                                .disabled(isEditing)
                                .accessibilityLabel("Server ID")
                        }

                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                            Text("Display Name")
                                .font(DesignTokens.Typography.sectionHeader)
                                .foregroundStyle(Color.primary)
                            TextField("e.g., Supabase DB", text: $displayName)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityLabel("Display Name")
                        }
                    }

                    // Category & Transport
                    HStack(spacing: DesignTokens.Spacing.sm) {
                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                            Text("Category")
                                .font(DesignTokens.Typography.sectionHeader)
                                .foregroundStyle(Color.primary)
                            Picker("Category", selection: $selectedCategory) {
                                ForEach(categories, id: \.self) { cat in
                                    Text(cat).tag(cat)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .accessibilityLabel("Server Category")
                        }

                        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                            Text("Transport Type")
                                .font(DesignTokens.Typography.sectionHeader)
                                .foregroundStyle(Color.primary)
                            Picker("Transport Type", selection: $transportMode) {
                                ForEach(TransportMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .accessibilityLabel("Transport Type")
                        }
                    }

                    Divider()

                    if transportMode == .stdio {
                        stdioConfigSection
                    } else {
                        remoteConfigSection
                    }

                    Divider()

                    Toggle("Enable immediately in Global Core (all projects)", isOn: $activateGlobally)
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.primary)
                        .accessibilityLabel("Enable immediately in Global Core")
                }
                .padding(DesignTokens.Spacing.md)
            }

            Divider()
            footerBar
        }
        .frame(width: 600, height: 640)
        .background(DesignTokens.windowBackground)
        .onAppear { loadInitialData() }
    }

    // MARK: - Collapsible Quick-Fill Snippet

    private var quickFillDisclosureSection: some View {
        DisclosureGroup(isExpanded: $isQuickFillExpanded) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                Text("Paste MCP JSON (`{\"mcpServers\": {...}}`) or a `claude mcp add` command to populate fields automatically.")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                TextEditor(text: $quickFillSnippet)
                    .font(DesignTokens.Typography.code)
                    .frame(height: 80)
                    .padding(DesignTokens.Spacing.xxs)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderStandard)
                    )
                    .accessibilityLabel("JSON or CLI snippet input")

                HStack(spacing: DesignTokens.Spacing.xs) {
                    Button {
                        if let text = NSPasteboard.general.string(forType: .string) {
                            quickFillSnippet = text
                            quickFillError = nil
                            quickFillFeedback = nil
                        }
                    } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Paste JSON or CLI snippet from clipboard")
                    .accessibilityLabel("Paste snippet from clipboard")

                    Button {
                        applyQuickFillSnippet()
                    } label: {
                        Label("Populate Fields", systemImage: "wand.and.stars")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(quickFillSnippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Parse snippet and fill MCP server fields")
                    .accessibilityLabel("Populate fields from snippet")

                    if let quickFillFeedback {
                        Text(quickFillFeedback)
                            .font(DesignTokens.Typography.metaMedium)
                            .foregroundStyle(Color(nsColor: .systemGreen))
                            .lineLimit(1)
                    }

                    Spacer()
                }

                if let quickFillError {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(Color(nsColor: .systemRed))
                        Text(quickFillError)
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color(nsColor: .systemRed))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                if !quickFillWarnings.isEmpty {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        ForEach(quickFillWarnings) { warning in
                            HStack(alignment: .top, spacing: DesignTokens.Spacing.xs) {
                                Image(systemName: warning.severity == .critical ? "exclamationmark.shield.fill" : "exclamationmark.triangle.fill")
                                    .font(.system(size: 11))
                                    .foregroundStyle(
                                        warning.severity == .critical
                                            ? Color(nsColor: .systemRed)
                                            : Color(nsColor: .systemOrange)
                                    )
                                Text("\(warning.title): \(warning.detail)")
                                    .font(DesignTokens.Typography.meta)
                                    .foregroundStyle(Color.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(DesignTokens.Spacing.xs)
                    .background(Color(nsColor: .systemOrange).opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                }
            }
            .padding(.top, DesignTokens.Spacing.xs)
        } label: {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                Text("Paste JSON / CLI snippet")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
            }
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    // MARK: - Stdio Configuration

    private var stdioConfigSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text("Executable Command")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                TextField("e.g., npx, uvx, or /opt/homebrew/bin/node", text: $command)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.code)
                    .accessibilityLabel("Executable Command")
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                HStack {
                    Text("Command Arguments")
                        .font(DesignTokens.Typography.sectionHeader)
                        .foregroundStyle(Color.primary)
                    Spacer()
                    Text("One argument per line")
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.secondary)
                }
                TextEditor(text: $argsText)
                    .font(DesignTokens.Typography.code)
                    .frame(height: 72)
                    .padding(DesignTokens.Spacing.xxs)
                    .background(Color(nsColor: .textBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderStandard)
                    )
                    .accessibilityLabel("Command Arguments")
            }

            // Environment Variables
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                HStack {
                    Text("Environment Variables (env)")
                        .font(DesignTokens.Typography.sectionHeader)
                        .foregroundStyle(Color.primary)
                    Spacer()
                    Button("+ Add Variable") {
                        envPairs.append(EnvPair(key: "", value: "", isRevealed: false))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Add a new environment variable")
                    .accessibilityLabel("Add Environment Variable")
                }

                if envPairs.isEmpty {
                    Text("No environment variables defined.")
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.secondary)
                } else {
                    ForEach($envPairs) { $pair in
                        secretKeyValueRow(
                            pair: $pair,
                            keyPlaceholder: "KEY",
                            separator: "=",
                            valuePlaceholder: "Secret / Value",
                            keyWidth: 180,
                            removeTooltip: "Remove environment variable",
                            onRemove: {
                                envPairs.removeAll { $0.id == pair.id }
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Remote Configuration

    private var remoteConfigSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text("Server URL")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                TextField("https://api.example.com/mcp/sse", text: $serverUrl)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.code)
                    .accessibilityLabel("Server URL")
            }

            // HTTP Headers
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                HStack {
                    Text("HTTP Headers")
                        .font(DesignTokens.Typography.sectionHeader)
                        .foregroundStyle(Color.primary)
                    Spacer()
                    Button("+ Add Header") {
                        headerPairs.append(EnvPair(key: "", value: "", isRevealed: false))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Add a new HTTP header")
                    .accessibilityLabel("Add HTTP Header")
                }

                if headerPairs.isEmpty {
                    Text("No HTTP headers defined.")
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.secondary)
                } else {
                    ForEach($headerPairs) { $pair in
                        secretKeyValueRow(
                            pair: $pair,
                            keyPlaceholder: "Header-Name",
                            separator: ":",
                            valuePlaceholder: "Header Value",
                            keyWidth: 160,
                            removeTooltip: "Remove HTTP header",
                            onRemove: {
                                headerPairs.removeAll { $0.id == pair.id }
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Masked Key-Value Row (SecureField + Eye Toggle)

    @ViewBuilder
    private func secretKeyValueRow(
        pair: Binding<EnvPair>,
        keyPlaceholder: String,
        separator: String,
        valuePlaceholder: String,
        keyWidth: CGFloat,
        removeTooltip: String,
        onRemove: @escaping () -> Void
    ) -> some View {
        let keyName = pair.wrappedValue.key
        let isRevealed = pair.wrappedValue.isRevealed

        HStack(spacing: DesignTokens.Spacing.xs) {
            TextField(keyPlaceholder, text: pair.key)
                .textFieldStyle(.roundedBorder)
                .font(DesignTokens.Typography.code)
                .frame(width: keyWidth)
                .accessibilityLabel(keyPlaceholder)

            Text(separator)
                .font(DesignTokens.Typography.code)
                .foregroundStyle(Color.secondary)

            Group {
                if isRevealed {
                    TextField(valuePlaceholder, text: pair.value)
                } else {
                    SecureField(valuePlaceholder, text: pair.value)
                }
            }
            .textFieldStyle(.roundedBorder)
            .font(DesignTokens.Typography.code)
            .accessibilityLabel(keyName.isEmpty ? valuePlaceholder : "\(keyName) value")

            Button {
                pair.isRevealed.wrappedValue.toggle()
            } label: {
                Image(systemName: isRevealed ? "eye.slash" : "eye")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(isRevealed ? "Hide value" : "Reveal value")
            .accessibilityLabel(isRevealed ? "Hide \(keyName.isEmpty ? "value" : keyName)" : "Reveal \(keyName.isEmpty ? "value" : keyName)")

            Button(role: .destructive) {
                onRemove()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: .systemRed))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .help(removeTooltip)
            .accessibilityLabel("\(removeTooltip)\(keyName.isEmpty ? "" : " \(keyName)")")
        }
    }

    // MARK: - Header & Footer

    private var headerBar: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "server.rack")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text(isEditing ? "Edit MCP Server (\(server?.id ?? ""))" : "New MCP Server")
                .font(DesignTokens.Typography.sheetTitle)
                .foregroundStyle(Color.primary)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Close editor (Esc)")
            .accessibilityLabel("Close MCP server editor")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    private var footerBar: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Cancel without saving (Esc)")

            Spacer()

            Button {
                saveAction()
            } label: {
                if isSaving {
                    ProgressView().controlSize(.small)
                } else {
                    Text(isEditing ? "Save Changes" : "Add Server")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(serverId.trimmingCharacters(in: .whitespaces).isEmpty || isSaving)
            .keyboardShortcut(.defaultAction)
            .help(isEditing ? "Save MCP server changes (Return)" : "Add MCP server to Master Vault (Return)")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    // MARK: - Data Loading, Quick-Fill & Saving

    private func loadInitialData() {
        if let s = server {
            serverId = s.id
            displayName = s.name
            selectedCategory = categories.contains(s.category) ? s.category : "Tools"
            activateGlobally = state.globalServerIds.contains(s.id)

            if let url = s.serverUrl {
                transportMode = .remote
                serverUrl = url
                if let headersObj = s.config["headers"]?.objectValue {
                    headerPairs = headersObj.keys.sorted().map { key in
                        EnvPair(key: key, value: headersObj[key]?.stringValue ?? "", isRevealed: false)
                    }
                }
            } else {
                transportMode = .stdio
                command = s.command ?? "npx"
                if let args = s.config["args"]?.arrayValue {
                    argsText = args.compactMap { $0.stringValue }.joined(separator: "\n")
                }
                if let envObj = s.config["env"]?.objectValue {
                    envPairs = envObj.keys.sorted().map { key in
                        EnvPair(key: key, value: envObj[key]?.stringValue ?? "", isRevealed: false)
                    }
                }
            }
        } else {
            activateGlobally = addToGlobal
        }
    }

    private func applyQuickFillSnippet() {
        let trimmed = quickFillSnippet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        quickFillError = nil
        quickFillFeedback = nil
        quickFillWarnings = []

        do {
            let candidate = try SkillImportService.parseOmniImport(trimmed)
            quickFillWarnings = candidate.warnings

            switch candidate.payload {
            case .mcpServers(let servers):
                guard let first = servers.first else {
                    quickFillError = "No MCP server definition found in snippet."
                    return
                }
                if !isEditing {
                    serverId = first.id
                    if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        displayName = first.name
                    }
                }
                if categories.contains(first.category) {
                    selectedCategory = first.category
                }
                if let url = first.serverUrl {
                    transportMode = .remote
                    serverUrl = url
                    if let headersObj = first.config["headers"]?.objectValue {
                        headerPairs = headersObj.keys.sorted().map { key in
                            EnvPair(key: key, value: headersObj[key]?.stringValue ?? "", isRevealed: false)
                        }
                    } else {
                        headerPairs = []
                    }
                } else {
                    transportMode = .stdio
                    command = first.command ?? "npx"
                    if let args = first.config["args"]?.arrayValue {
                        argsText = args.compactMap(\.stringValue).joined(separator: "\n")
                    } else {
                        argsText = ""
                    }
                    if let envObj = first.config["env"]?.objectValue {
                        envPairs = envObj.keys.sorted().map { key in
                            EnvPair(key: key, value: envObj[key]?.stringValue ?? "", isRevealed: false)
                        }
                    } else {
                        envPairs = []
                    }
                }

                if servers.count > 1 {
                    quickFillFeedback = "Populated '\(first.id)' (1 of \(servers.count) — use ⌘I Omni-Import for bundles)"
                } else {
                    quickFillFeedback = "Populated fields for '\(first.id)'"
                }

            case .githubSkill, .skillsRegistry:
                quickFillError = "Detected a Skill source instead of an MCP server. Use Omni-Import (⌘I) to import skills."
            }
        } catch {
            quickFillError = error.localizedDescription
        }
    }

    private func saveAction() {
        let cleanId = serverId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !cleanId.isEmpty else { return }

        isSaving = true

        var newConfig: [String: JSONValue] = server?.config ?? [:]

        if transportMode == .stdio {
            newConfig["command"] = .string(command.trimmingCharacters(in: .whitespaces))
            newConfig.removeValue(forKey: "serverUrl")
            newConfig.removeValue(forKey: "url")
            newConfig.removeValue(forKey: "headers")

            let args = argsText.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if !args.isEmpty {
                newConfig["args"] = .array(args.map { .string($0) })
            } else {
                newConfig.removeValue(forKey: "args")
            }

            var envDict: [String: JSONValue] = [:]
            for pair in envPairs where !pair.key.trimmingCharacters(in: .whitespaces).isEmpty {
                envDict[pair.key.trimmingCharacters(in: .whitespaces)] = .string(pair.value)
            }
            if !envDict.isEmpty {
                newConfig["env"] = .object(envDict)
            } else {
                newConfig.removeValue(forKey: "env")
            }
        } else {
            newConfig["serverUrl"] = .string(serverUrl.trimmingCharacters(in: .whitespaces))
            newConfig.removeValue(forKey: "url")
            newConfig.removeValue(forKey: "command")
            newConfig.removeValue(forKey: "args")
            newConfig.removeValue(forKey: "env")

            var hDict: [String: JSONValue] = [:]
            for pair in headerPairs where !pair.key.trimmingCharacters(in: .whitespaces).isEmpty {
                hDict[pair.key.trimmingCharacters(in: .whitespaces)] = .string(pair.value)
            }
            if !hDict.isEmpty {
                newConfig["headers"] = .object(hDict)
            } else {
                newConfig.removeValue(forKey: "headers")
            }
        }

        let name = displayName.trimmingCharacters(in: .whitespaces).isEmpty ? cleanId : displayName
        let updatedDef = MCPServerDefinition(id: cleanId, name: name, category: selectedCategory, config: newConfig)

        Task {
            await state.saveServer(updatedDef, enableGlobally: activateGlobally)
            await MainActor.run {
                isSaving = false
                dismiss()
            }
        }
    }
}
