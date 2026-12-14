import SwiftUI
import AppKit

public enum SkillSheetMode: String, CaseIterable, Sendable {
    case create = "Create New"
    case folder = "Import Folder"
    case github = "Import GitHub"
}

public struct NewSkillSheet: View {
    @Bindable var state: AppState
    public var onCreated: ((SkillDefinition) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var mode: SkillSheetMode = .create
    @State private var skillId: String = ""
    @State private var displayName: String = ""
    @State private var description: String = ""
    @State private var selectedCategory: String = "Core & Tools"
    @State private var importFolderPath: String = ""
    @State private var githubURLString: String = ""
    @State private var overwriteExisting: Bool = false
    @State private var isCreating: Bool = false
    @State private var errorMessage: String? = nil

    private let availableCategories = [
        "Core & Tools",
        "Swift & Apple",
        "Multi-Agent & Review",
        "Web & Frontend",
        "Video & Remotion",
        "System & Engine"
    ]

    public init(state: AppState, onCreated: ((SkillDefinition) -> Void)? = nil) {
        self.state = state
        self.onCreated = onCreated
    }

    private var sanitizedId: String {
        SkillImportService.normalizeSkillId(skillId)
    }

    private var isIdAvailable: Bool {
        guard !sanitizedId.isEmpty else { return false }
        return !state.skills.contains { $0.id == sanitizedId }
    }

    private var canSubmit: Bool {
        guard !isCreating else { return false }
        switch mode {
        case .create:
            return isIdAvailable
        case .folder:
            return !importFolderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .github:
            return !githubURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.md) {
                    Picker("Skill Mode", selection: $mode) {
                        ForEach(SkillSheetMode.allCases, id: \.self) { m in
                            Text(m.rawValue).tag(m)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .help("Choose whether to create a new skill or import from a folder or GitHub")
                    .accessibilityLabel("Skill Creation Mode")

                    if let error = errorMessage {
                        HStack(spacing: DesignTokens.Spacing.xs) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 13))
                                .foregroundStyle(Color(nsColor: .systemRed))
                            Text(error)
                                .font(DesignTokens.Typography.metaMedium)
                                .foregroundStyle(Color(nsColor: .systemRed))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(DesignTokens.Spacing.xs)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(DesignTokens.Colors.statusErrorBg)
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
                    }

                    switch mode {
                    case .create:
                        createFieldsSection
                    case .folder:
                        importFolderSection
                    case .github:
                        importGitHubSection
                    }
                }
                .padding(DesignTokens.Spacing.md)
            }

            Divider()
            footerBar
        }
        .frame(width: 540, height: 480)
        .background(DesignTokens.windowBackground)
        .onChange(of: mode) { _, _ in
            skillId = ""
            errorMessage = nil
        }
    }

    @ViewBuilder
    private var createFieldsSection: some View {
        // Field 1: Name & ID
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            Text("Skill Name")
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(Color.primary)
            TextField("e.g., Code Review Swarm", text: $displayName)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Skill Name")
                .onChange(of: displayName) { oldVal, newVal in
                    skillId = Self.updatedAutoSlug(
                        currentSkillId: skillId,
                        oldDisplayName: oldVal,
                        newDisplayName: newVal
                    )
                }

            HStack(spacing: DesignTokens.Spacing.xs) {
                Text("Folder ID:")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                TextField("skill-id", text: $skillId)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.code)
                    .frame(width: 192)
                    .accessibilityLabel("Skill Folder ID")

                if !sanitizedId.isEmpty {
                    if isIdAvailable {
                        HStack(spacing: DesignTokens.Spacing.xxs) {
                            Image(systemName: "checkmark.circle.fill")
                            Text("Available")
                        }
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color(nsColor: .systemGreen))
                    } else {
                        HStack(spacing: DesignTokens.Spacing.xxs) {
                            Image(systemName: "xmark.circle.fill")
                            Text("Already exists")
                        }
                        .font(DesignTokens.Typography.metaMedium)
                        .foregroundStyle(Color(nsColor: .systemRed))
                    }
                }
            }
        }

        // Field 2: Category
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            Text("Category")
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(Color.primary)
            Picker("Category", selection: $selectedCategory) {
                ForEach(availableCategories, id: \.self) { cat in
                    Text(cat).tag(cat)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .help("Assign a category for grouping in Master Vault")
            .accessibilityLabel("Skill Category")
        }

        // Field 3: Description
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            Text("Skill Description (YAML frontmatter)")
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(Color.primary)
            TextField("Describe what this skill solves and when an agent should trigger it…", text: $description, axis: .vertical)
                .lineLimit(3...5)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Skill Description")
        }

        // SKILL.md Path Preview
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
            Text("Location on Mac:")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
            Text("~/.gemini/manager-vault/skills/\(sanitizedId.isEmpty ? "<id>" : sanitizedId)/SKILL.md")
                .font(DesignTokens.Typography.code)
                .foregroundStyle(Color.secondary)
                .padding(DesignTokens.Spacing.xs)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .underPageBackgroundColor))
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
        }
    }

    @ViewBuilder
    private var importFolderSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text("Source Skill Folder (containing SKILL.md)")
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(Color.primary)

            HStack(spacing: DesignTokens.Spacing.xs) {
                TextField("/path/to/skill-folder", text: $importFolderPath)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.code)
                    .accessibilityLabel("Source Skill Folder Path")

                Button("Browse…") {
                    chooseSkillFolder()
                }
                .buttonStyle(.bordered)
                .help("Choose a local folder containing SKILL.md")
                .accessibilityLabel("Browse for skill folder")
            }

            importCommonOptionsView(placeholderId: URL(fileURLWithPath: importFolderPath).lastPathComponent)
        }
    }

    @ViewBuilder
    private var importGitHubSection: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            Text("GitHub Repository or Subfolder URL")
                .font(DesignTokens.Typography.sectionHeader)
                .foregroundStyle(Color.primary)

            TextField("https://github.com/owner/repo/tree/main/skills/my-skill", text: $githubURLString)
                .textFieldStyle(.roundedBorder)
                .font(DesignTokens.Typography.code)
                .accessibilityLabel("GitHub Repository or Subfolder URL")

            Text("Clones shallowly over HTTPS via system git, validates SKILL.md, and copies files cleanly into ~/.gemini/manager-vault/skills/.")
                .font(DesignTokens.Typography.meta)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)

            importCommonOptionsView(placeholderId: "derived-from-url")
        }
    }

    @ViewBuilder
    private func importCommonOptionsView(placeholderId: String) -> some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
            HStack(spacing: DesignTokens.Spacing.xs) {
                Text("Custom Vault ID (optional):")
                    .font(DesignTokens.Typography.meta)
                    .foregroundStyle(Color.secondary)
                TextField(placeholderId.isEmpty ? "skill-id" : placeholderId, text: $skillId)
                    .textFieldStyle(.roundedBorder)
                    .font(DesignTokens.Typography.code)
                    .frame(width: 200)
                    .accessibilityLabel("Custom Vault ID")
            }

            Toggle("Overwrite if skill already exists in Master Vault", isOn: $overwriteExisting)
                .font(DesignTokens.Typography.meta)
                .help("Replace an existing Master Vault skill with the same folder ID")
                .accessibilityLabel("Overwrite existing skill in Master Vault")
        }
    }

    private var headerBar: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            Image(systemName: mode == .create ? "sparkles" : "square.and.arrow.down")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            Text(mode == .create ? "New Skill in Master Vault" : "Import Skill into Master Vault")
                .font(DesignTokens.Typography.sheetTitle)
                .foregroundStyle(Color.primary)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .help("Close dialog (Esc)")
            .accessibilityLabel("Close new skill dialog")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    private var footerBar: some View {
        HStack(spacing: DesignTokens.Spacing.sm) {
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .help("Cancel without creating skill (Esc)")

            Spacer()

            Button {
                submitAction()
            } label: {
                if isCreating {
                    ProgressView().controlSize(.small)
                } else {
                    Text(mode == .create ? "Create Skill" : "Import Skill")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canSubmit)
            .keyboardShortcut(.defaultAction)
            .help(mode == .create ? "Create skill in Master Vault (Return)" : "Import skill into Master Vault (Return)")
        }
        .padding(.horizontal, DesignTokens.Spacing.md)
        .padding(.vertical, DesignTokens.Spacing.sm)
    }

    private func chooseSkillFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Select Skill Folder"
        panel.prompt = "Select"
        if panel.runModal() == .OK, let url = panel.url {
            importFolderPath = url.path
        }
    }

    public nonisolated static func deriveSlug(from name: String) -> String {
        name.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" }
    }

    public nonisolated static func updatedAutoSlug(
        currentSkillId: String,
        oldDisplayName: String,
        newDisplayName: String
    ) -> String {
        if currentSkillId.isEmpty || currentSkillId == deriveSlug(from: oldDisplayName) {
            return deriveSlug(from: newDisplayName)
        }
        return currentSkillId
    }

    private func submitAction() {
        guard canSubmit else { return }
        isCreating = true
        errorMessage = nil
        let customIdValue = sanitizedId.isEmpty ? nil : sanitizedId

        Task {
            do {
                let skill: SkillDefinition
                switch mode {
                case .create:
                    skill = try await state.createVaultSkill(
                        id: sanitizedId,
                        name: displayName,
                        description: description,
                        category: selectedCategory
                    )
                case .folder:
                    let url = URL(fileURLWithPath: importFolderPath.trimmingCharacters(in: .whitespacesAndNewlines), isDirectory: true)
                    skill = try await state.importVaultSkill(
                        fromFolder: url,
                        customId: customIdValue,
                        overwrite: overwriteExisting
                    )
                case .github:
                    skill = try await state.importVaultSkill(
                        fromGitHubURL: githubURLString,
                        customId: customIdValue,
                        overwrite: overwriteExisting
                    )
                }
                await MainActor.run {
                    isCreating = false
                    onCreated?(skill)
                    dismiss()
                }
            } catch {
                await MainActor.run {
                    isCreating = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
