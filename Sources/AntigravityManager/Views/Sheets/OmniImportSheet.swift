import SwiftUI
import AppKit

public enum OmniImportTargetScope: Hashable, Sendable {
    case vaultOnly
    case globalCore
    case project(String)
}

/// Unified `+` / `⌘I` Omni-Import dialog supporting raw MCP JSON, `claude mcp add` commands,
/// `skills.sh` slugs / CLI commands, and GitHub skill URLs (including `/blob/<branch>/.../SKILL.md`).
public struct OmniImportSheet: View {
    @Bindable var state: AppState
    public let initialTargetProjectId: String?
    public let onImported: (@MainActor () -> Void)?
    @Environment(\.dismiss) private var dismiss

    @State private var rawInput: String = ""
    @State private var parsedCandidate: OmniImportCandidate? = nil
    @State private var parseError: String? = nil
    @State private var targetScope: OmniImportTargetScope = .globalCore
    @State private var customSkillId: String = ""
    @State private var overwriteExistingSkill: Bool = false
    @State private var acknowledgedCriticalWarnings: Bool = false
    @State private var isImporting: Bool = false
    @State private var importError: String? = nil

    @FocusState private var isInputFocused: Bool

    public init(
        state: AppState,
        initialTargetProjectId: String? = nil,
        onImported: (@MainActor () -> Void)? = nil
    ) {
        self.state = state
        self.initialTargetProjectId = initialTargetProjectId
        self.onImported = onImported
    }

    private var canImport: Bool {
        guard let candidate = parsedCandidate, !isImporting else { return false }
        if candidate.hasCriticalWarnings && !acknowledgedCriticalWarnings {
            return false
        }
        return true
    }

    private var primaryButtonTitle: String {
        guard let candidate = parsedCandidate else { return "Import" }
        switch candidate.payload {
        case .mcpServers(let servers):
            return servers.count == 1 ? "Import MCP Server" : "Import \(servers.count) MCP Servers"
        case .githubSkill, .skillsRegistry:
            return "Import Skill"
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                    inputSection

                    if let importError {
                        errorBanner(importError)
                    }

                    if let candidate = parsedCandidate {
                        previewSection(for: candidate)

                        if !candidate.warnings.isEmpty {
                            securityWarningsSection(candidate.warnings, hasCritical: candidate.hasCriticalWarnings)
                        }

                        targetScopeSection
                    } else if let parseError, !rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        parseHintBanner(parseError)
                    } else {
                        supportedFormatsCard
                    }
                }
                .padding(DesignTokens.Spacing.md)
            }

            Divider()
            footerBar
        }
        .frame(width: 600, height: 560)
        .background(DesignTokens.windowBackground)
        .onAppear {
            configureInitialScope()
            isInputFocused = true
        }
        .task(id: rawInput) {
            await evaluateInput(rawInput)
        }
    }

    // MARK: - Header & Footer

    private var headerBar: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "plus.square.on.square")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)

            Text("Omni-Import")
                .font(DesignTokens.Typography.sheetTitle)
                .foregroundStyle(Color.primary)

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Close Omni-Import (Esc)")
            .accessibilityLabel("Close Omni-Import")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    private var footerBar: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Button("Cancel") {
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            .help("Cancel import (Esc)")

            Spacer()

            Button {
                executeImport()
            } label: {
                if isImporting {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Importing…")
                    }
                } else {
                    Text(primaryButtonTitle)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canImport)
            .keyboardShortcut(.defaultAction)
            .help("Import detected resource into Master Vault")
            .accessibilityLabel(primaryButtonTitle)
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    // MARK: - Input Section

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Text("Paste MCP JSON, CLI command, GitHub URL, or skills.sh slug")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)

                Spacer()

                if !rawInput.isEmpty {
                    Button {
                        rawInput = ""
                        importError = nil
                    } label: {
                        Label("Clear", systemImage: "xmark")
                            .font(DesignTokens.Typography.metaMedium)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Clear pasted input")
                    .accessibilityLabel("Clear pasted input")
                }

                Button {
                    pasteFromClipboard()
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                        .font(DesignTokens.Typography.metaMedium)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Paste text from clipboard")
                .accessibilityLabel("Paste from clipboard")
            }

            TextEditor(text: $rawInput)
                .font(DesignTokens.Typography.code)
                .focused($isInputFocused)
                .frame(height: 112)
                .padding(DesignTokens.Spacing.xs)
                .background(Color(nsColor: .textBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous)
                        .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderStandard)
                )
                .accessibilityLabel("Omni-Import input field")
        }
    }

    // MARK: - Preview Section

    @ViewBuilder
    private func previewSection(for candidate: OmniImportCandidate) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Color(nsColor: .systemGreen))
                Text(candidate.sourceDescription)
                    .font(DesignTokens.Typography.sectionTitle)
                    .foregroundStyle(Color.primary)
                Spacer()
            }

            switch candidate.payload {
            case .mcpServers(let servers):
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    ForEach(servers) { server in
                        mcpPreviewRow(server)
                    }
                }

            case .githubSkill(let parsed):
                skillPreviewCard(
                    title: parsed.suggestedSkillId,
                    repoURL: parsed.repoCloneURL,
                    branch: parsed.branch,
                    subpath: parsed.subpath,
                    registryLabel: "GitHub Repository"
                )

            case .skillsRegistry(let owner, let repo, let skillName, let githubURL):
                skillPreviewCard(
                    title: skillName ?? githubURL.suggestedSkillId,
                    repoURL: githubURL.repoCloneURL,
                    branch: githubURL.branch,
                    subpath: githubURL.subpath,
                    registryLabel: "skills.sh · \(owner)/\(repo)"
                )
            }
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    private func mcpPreviewRow(_ server: MCPServerDefinition) -> some View {
        let alreadyExists = state.servers.contains { $0.id == server.id }
        let envCount = server.config["env"]?.objectValue?.count ?? 0
        let headerCount = server.config["headers"]?.objectValue?.count ?? 0

        return HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "server.rack")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: DesignTokens.Dimensions.iconFrameWidth)

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                HStack(spacing: DesignTokens.Spacing.xs) {
                    Text(server.id)
                        .font(DesignTokens.Typography.rowTitle)
                        .foregroundStyle(Color.primary)

                    Text(server.transportLabel)
                        .font(DesignTokens.Typography.metaMonospaced)
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, DesignTokens.Spacing.xxs)
                        .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))

                    if alreadyExists {
                        Text("Updates existing")
                            .font(DesignTokens.Typography.metaMedium)
                            .foregroundStyle(Color(nsColor: .systemOrange))
                            .padding(.horizontal, DesignTokens.Spacing.xs)
                            .padding(.vertical, DesignTokens.Spacing.xxs)
                            .background(Color(nsColor: .systemOrange).opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                    }
                }

                HStack(spacing: DesignTokens.Spacing.xs) {
                    Text(server.displayEndpoint)
                        .font(DesignTokens.Typography.code)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if envCount > 0 {
                        Text("· \(envCount) env")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color.secondary)
                    }
                    if headerCount > 0 {
                        Text("· \(headerCount) headers")
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color.secondary)
                    }
                }
            }

            Spacer()
        }
        .padding(DesignTokens.Spacing.xs)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
    }

    private func skillPreviewCard(
        title: String,
        repoURL: String,
        branch: String?,
        subpath: String?,
        registryLabel: String
    ) -> some View {
        let effectiveId = SkillImportService.normalizeSkillId(customSkillId.isEmpty ? title : customSkillId)
        let alreadyExists = !effectiveId.isEmpty && state.skills.contains { $0.id == effectiveId }

        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                    HStack(spacing: DesignTokens.Spacing.xs) {
                        Text(effectiveId.isEmpty ? title : effectiveId)
                            .font(DesignTokens.Typography.rowTitle)
                            .foregroundStyle(Color.primary)

                        Text(registryLabel)
                            .font(DesignTokens.Typography.metaMedium)
                            .foregroundStyle(Color.secondary)
                            .padding(.horizontal, DesignTokens.Spacing.xs)
                            .padding(.vertical, DesignTokens.Spacing.xxs)
                            .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))

                        if alreadyExists {
                            Text("Already in Vault")
                                .font(DesignTokens.Typography.metaMedium)
                                .foregroundStyle(Color(nsColor: .systemOrange))
                                .padding(.horizontal, DesignTokens.Spacing.xs)
                                .padding(.vertical, DesignTokens.Spacing.xxs)
                                .background(Color(nsColor: .systemOrange).opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                        }
                    }

                    Text(repoURL)
                        .font(DesignTokens.Typography.code)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    if branch != nil || subpath != nil {
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            if let branch {
                                Text("Branch: \(branch)")
                                    .font(DesignTokens.Typography.meta)
                                    .foregroundStyle(Color.secondary)
                            }
                            if let subpath {
                                Text("Path: \(subpath)")
                                    .font(DesignTokens.Typography.code)
                                    .foregroundStyle(Color.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
                Spacer()
            }

            HStack(spacing: DesignTokens.Spacing.xs) {
                Text("Custom Vault ID (optional):")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)

                TextField(title, text: $customSkillId)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.code)
                    .frame(width: 200)
                    .accessibilityLabel("Custom Vault ID")
            }

            Toggle("Overwrite if skill already exists in Master Vault", isOn: $overwriteExistingSkill)
                .font(DesignTokens.Typography.meta)
                .accessibilityLabel("Overwrite existing skill in Master Vault")
        }
        .padding(DesignTokens.Spacing.xs)
        .background(Color(nsColor: .underPageBackgroundColor).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
    }

    // MARK: - Security Warnings Section

    private func securityWarningsSection(_ warnings: [ImportSecurityWarning], hasCritical: Bool) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Image(systemName: hasCritical ? "exclamationmark.shield.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(hasCritical ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange))
                Text(hasCritical ? "Security Review Recommended" : "Import Notices")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
            }

            ForEach(warnings) { warning in
                let isCritical = warning.severity == .critical
                HStack(alignment: .top, spacing: DesignTokens.Spacing.xs) {
                    Text(isCritical ? "Review" : "Notice")
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(isCritical ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange))
                        .padding(.horizontal, DesignTokens.Spacing.xs)
                        .padding(.vertical, DesignTokens.Spacing.xxs)
                        .background(
                            (isCritical ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange)).opacity(0.12)
                        )
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))

                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                        Text(warning.title)
                            .font(DesignTokens.Typography.metaMedium)
                            .foregroundStyle(Color.primary)
                        Text(warning.detail)
                            .font(DesignTokens.Typography.meta)
                            .foregroundStyle(Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if hasCritical {
                Toggle("I reviewed these security findings and trust this source", isOn: $acknowledgedCriticalWarnings)
                    .font(DesignTokens.Typography.metaMedium)
                    .padding(.top, DesignTokens.Spacing.xxs)
                    .accessibilityLabel("Acknowledge security findings")
            }
        }
        .padding(DesignTokens.Spacing.sm)
        .background(
            (hasCritical ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange)).opacity(0.08)
        )
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous)
                .strokeBorder(
                    (hasCritical ? Color(nsColor: .systemRed) : Color(nsColor: .systemOrange)).opacity(0.35),
                    lineWidth: DesignTokens.borderStandard
                )
        )
    }

    // MARK: - Target Scope Section

    private var targetScopeSection: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text("Target Scope")
                    .font(DesignTokens.Typography.sectionHeader)
                    .foregroundStyle(Color.primary)
                Text("Always saved to Master Vault; optionally enable immediately.")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
            }

            Spacer()

            Picker("Target Scope", selection: $targetScope) {
                Text("Master Vault only").tag(OmniImportTargetScope.vaultOnly)
                Text("Global Core (All projects)").tag(OmniImportTargetScope.globalCore)
                if !state.projects.isEmpty {
                    Divider()
                    ForEach(state.projects) { project in
                        Text("Project: \(project.name)").tag(OmniImportTargetScope.project(project.id))
                    }
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(minWidth: 200)
            .help("Choose where to enable the imported resource after saving to Master Vault")
            .accessibilityLabel("Target Scope")
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    // MARK: - Empty & Error Banners

    private var supportedFormatsCard: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            Text("Supported Formats")
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(Color.primary)

            formatRow(icon: "curlybraces", title: "MCP JSON", example: "{\"mcpServers\": {\"supabase\": {...}}} or single server object")
            formatRow(icon: "terminal", title: "Claude CLI", example: "claude mcp add --transport http linear https://mcp.linear.app/mcp")
            formatRow(icon: "sparkles", title: "skills.sh", example: "owner/repo@skill  or  npx skills add owner/repo --skill my-skill")
            formatRow(icon: "link", title: "GitHub URL", example: "https://github.com/owner/repo/blob/main/skills/my-skill/SKILL.md")
        }
        .padding(DesignTokens.Spacing.sm)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
    }

    private func formatRow(icon: String, title: String, example: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: DesignTokens.Dimensions.iconFrameWidth)
            Text(title)
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(Color.primary)
                .frame(width: 80, alignment: .leading)
            Text(example)
                .font(DesignTokens.Typography.code)
                .foregroundStyle(Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
        }
    }

    private func parseHintBanner(_ message: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "info.circle")
                .font(.system(size: 13))
                .foregroundStyle(Color.secondary)
            Text(message)
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(DesignTokens.Spacing.sm)
        .background(Color(nsColor: .underPageBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 13))
                .foregroundStyle(Color(nsColor: .systemRed))
            Text(message)
                .font(DesignTokens.Typography.metaMedium)
                .foregroundStyle(Color(nsColor: .systemRed))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(DesignTokens.Spacing.sm)
        .background(DesignTokens.Colors.statusErrorBg)
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.cardRadius, style: .continuous))
    }

    // MARK: - Actions & Parsing

    private func configureInitialScope() {
        if let explicitProjectId = initialTargetProjectId,
           state.projects.contains(where: { $0.id == explicitProjectId }) {
            targetScope = .project(explicitProjectId)
        } else if let selectedProjectId = state.selectedProjectId,
                  state.projects.contains(where: { $0.id == selectedProjectId }) {
            targetScope = .project(selectedProjectId)
        } else {
            targetScope = .globalCore
        }
    }

    private func pasteFromClipboard() {
        if let pasted = NSPasteboard.general.string(forType: .string) {
            rawInput = pasted
            importError = nil
        }
    }

    private func evaluateInput(_ text: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            parsedCandidate = nil
            parseError = nil
            acknowledgedCriticalWarnings = false
            return
        }

        // Light debounce while typing so body/UI stays completely fluid
        try? await Task.sleep(nanoseconds: 80_000_000)
        guard !Task.isCancelled else { return }

        let result: Result<OmniImportCandidate, Error> = await Task.detached(priority: .userInitiated) {
            do {
                return .success(try SkillImportService.parseOmniImport(trimmed))
            } catch {
                return .failure(error)
            }
        }.value

        guard !Task.isCancelled else { return }
        switch result {
        case .success(let candidate):
            if parsedCandidate != candidate {
                acknowledgedCriticalWarnings = false
            }
            parsedCandidate = candidate
            parseError = nil
        case .failure(let error):
            parsedCandidate = nil
            parseError = error.localizedDescription
            acknowledgedCriticalWarnings = false
        }
    }

    private func executeImport() {
        guard let candidate = parsedCandidate, canImport else { return }
        isImporting = true
        importError = nil

        let chosenScope = targetScope
        let customIdClean = SkillImportService.normalizeSkillId(customSkillId)
        let explicitCustomId: String? = customIdClean.isEmpty ? nil : customIdClean
        let overwrite = overwriteExistingSkill
        let trimmedInput = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)

        Task {
            do {
                switch candidate.payload {
                case .mcpServers(let servers):
                    for server in servers {
                        await state.saveServer(server, enableGlobally: chosenScope == .globalCore)
                        if case .project(let projectId) = chosenScope {
                            let alreadyEnabled = state.projects
                                .first(where: { $0.id == projectId })?
                                .enabledMCPServerIds
                                .contains(server.id) ?? false
                            if !alreadyEnabled {
                                state.toggleProjectServer(projectId: projectId, serverId: server.id)
                            }
                        }
                    }

                case .githubSkill:
                    let imported = try await state.importVaultSkill(
                        fromGitHubURL: trimmedInput,
                        customId: explicitCustomId,
                        overwrite: overwrite
                    )
                    applySkillScope(imported.id, scope: chosenScope)

                case .skillsRegistry(let owner, let repo, let skillName, let githubURL):
                    let cloneSourceURL: String
                    if let branch = githubURL.branch, let subpath = githubURL.subpath {
                        cloneSourceURL = "https://github.com/\(owner)/\(repo)/tree/\(branch)/\(subpath)"
                    } else if let branch = githubURL.branch {
                        cloneSourceURL = "https://github.com/\(owner)/\(repo)/tree/\(branch)"
                    } else {
                        cloneSourceURL = "https://github.com/\(owner)/\(repo)"
                    }
                    let effectiveCustomId = explicitCustomId ?? skillName ?? githubURL.suggestedSkillId
                    let imported = try await state.importVaultSkill(
                        fromGitHubURL: cloneSourceURL,
                        customId: effectiveCustomId,
                        overwrite: overwrite
                    )
                    applySkillScope(imported.id, scope: chosenScope)
                }

                isImporting = false
                onImported?()
                dismiss()
            } catch {
                isImporting = false
                importError = error.localizedDescription
            }
        }
    }

    private func applySkillScope(_ skillId: String, scope: OmniImportTargetScope) {
        switch scope {
        case .vaultOnly:
            break
        case .globalCore:
            if !state.globalSkillIds.contains(skillId) {
                state.toggleGlobalSkill(id: skillId)
            }
        case .project(let projectId):
            let alreadyEnabled = state.projects
                .first(where: { $0.id == projectId })?
                .enabledSkillIds
                .contains(skillId) ?? false
            if !alreadyEnabled {
                state.toggleProjectSkill(projectId: projectId, skillId: skillId)
            }
        }
    }
}
