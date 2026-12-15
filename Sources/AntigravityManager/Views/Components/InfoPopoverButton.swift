import SwiftUI

/// Structured bullet item rendered inside an `InfoPopoverButton` popover.
public struct InfoPopoverPoint: Identifiable, Equatable, Sendable {
    public let id: String
    public let icon: String
    public let heading: String
    public let detail: String

    public init(
        id: String? = nil,
        icon: String,
        heading: String,
        detail: String
    ) {
        self.id = id ?? "\(icon):\(heading)"
        self.icon = icon
        self.heading = heading
        self.detail = detail
    }
}

/// Subtle native macOS `(?)` button that opens a 300pt contextual explanation popover.
/// Keeps dashboards clean until the user asks for details.
public struct InfoPopoverButton: View {
    public let title: String
    public let summary: String
    public let points: [InfoPopoverPoint]
    public let reassuranceNote: String?
    public let guideTab: FeatureGuideTab?
    public let helpText: String
    public let accessibilityLabelText: String

    @State private var isPresented: Bool = false
    @State private var isHovered: Bool = false

    public init(
        title: String,
        summary: String,
        points: [InfoPopoverPoint] = [],
        reassuranceNote: String? = nil,
        guideTab: FeatureGuideTab? = nil,
        helpText: String? = nil,
        accessibilityLabel: String? = nil
    ) {
        self.title = title
        self.summary = summary
        self.points = points
        self.reassuranceNote = reassuranceNote
        self.guideTab = guideTab
        self.helpText = helpText ?? "About \(title)"
        self.accessibilityLabelText = accessibilityLabel ?? "More information about \(title)"
    }

    public var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            Image(systemName: "questionmark.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isHovered || isPresented ? Color.accentColor : Color.secondary)
                .frame(width: 20, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous)
                        .fill(isHovered || isPresented ? DesignTokens.Colors.hoverBackground : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
        .accessibilityLabel(accessibilityLabelText)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            popoverContent
        }
    }

    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sm) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                Text(title)
                    .font(DesignTokens.Typography.sectionTitle)
                    .foregroundStyle(Color.primary)

                Text(summary)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !points.isEmpty {
                Divider()

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.xs) {
                    ForEach(points) { point in
                        HStack(alignment: .top, spacing: DesignTokens.Spacing.xs) {
                            Image(systemName: point.icon)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: DesignTokens.Spacing.md, alignment: .center)
                                .accessibilityHidden(true)

                            VStack(alignment: .leading, spacing: DesignTokens.Spacing.xxs) {
                                Text(point.heading)
                                    .font(DesignTokens.Typography.rowTitleCompact)
                                    .foregroundStyle(Color.primary)

                                Text(point.detail)
                                    .font(DesignTokens.Typography.meta)
                                    .foregroundStyle(Color.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
            }

            if let reassuranceNote, !reassuranceNote.isEmpty {
                Divider()

                HStack(alignment: .top, spacing: DesignTokens.Spacing.xs) {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(DesignTokens.Colors.statusSuccess)
                        .frame(width: DesignTokens.Spacing.md, alignment: .center)
                        .accessibilityHidden(true)

                    Text(reassuranceNote)
                        .font(DesignTokens.Typography.meta)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let guideTab {
                Divider()

                HStack {
                    Spacer(minLength: 0)

                    Button {
                        let targetTab = guideTab
                        isPresented = false
                        Task { @MainActor in
                            await Task.yield()
                            WindowRouter.shared.requestFeatureGuide(tab: targetTab, openControlCenterIfNeeded: false)
                        }
                    } label: {
                        Text("Open Full Guide →")
                            .font(DesignTokens.Typography.metaMedium)
                            .foregroundStyle(Color.accentColor)
                    }
                    .buttonStyle(.plain)
                    .help("Open Feature Guide to \(guideTab.title)")
                    .accessibilityLabel("Open Full Guide to \(guideTab.title)")
                }
            }
        }
        .padding(DesignTokens.Spacing.md)
        .frame(width: 300, alignment: .leading)
    }
}
