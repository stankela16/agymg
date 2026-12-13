import SwiftUI

public struct FilterChipsView: View {
    public let categories: [String]
    public let counts: [String: Int]
    @Binding public var selectedCategory: String
    @Binding public var searchText: String
    public var placeholder: String

    @FocusState private var isSearchFocused: Bool

    public init(
        categories: [String],
        counts: [String: Int] = [:],
        selectedCategory: Binding<String>,
        searchText: Binding<String> = .constant(""),
        placeholder: String = "Filter resources…"
    ) {
        self.categories = categories
        self.counts = counts
        self._selectedCategory = selectedCategory
        self._searchText = searchText
        self.placeholder = placeholder
    }

    public var body: some View {
        HStack(spacing: DesignTokens.Spacing.xs) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DesignTokens.Spacing.xxs) {
                    ForEach(categories, id: \.self) { cat in
                        ChipButton(
                            name: cat,
                            count: counts[cat],
                            isSelected: selectedCategory == cat
                        ) {
                            withAnimation(DesignTokens.snappySpring) {
                                selectedCategory = cat
                            }
                        }
                    }
                }
            }

            Spacer(minLength: DesignTokens.Spacing.xxs)

            searchBox
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .nativeCardSurface(cornerRadius: DesignTokens.CornerRadius.cardRadius)
        .onChange(of: WindowRouter.shared.focusSearchToken) { _, _ in
            isSearchFocused = true
        }
    }

    private var searchBox: some View {
        HStack(spacing: DesignTokens.Spacing.xxs) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(Color.secondary)
                .accessibilityHidden(true)

            TextField(placeholder, text: $searchText)
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.body)
                .foregroundStyle(Color.primary)
                .frame(width: 156)
                .focused($isSearchFocused)
                .accessibilityLabel(placeholder)

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
                .accessibilityLabel("Clear filter")
            } else {
                Button {
                    isSearchFocused = true
                } label: {
                    Text("⌘F")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, DesignTokens.Spacing.xxs)
                        .padding(.vertical, 1)
                        .background(Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.xs, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Focus search field (⌘F)")
                .accessibilityLabel("Focus search field")
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.xs)
        .padding(.vertical, DesignTokens.Spacing.xxs)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                .strokeBorder(
                    isSearchFocused ? Color.accentColor.opacity(0.65) : Color(nsColor: .separatorColor),
                    lineWidth: isSearchFocused ? DesignTokens.borderStandard : DesignTokens.borderHairline
                )
        )
    }
}

private struct ChipButton: View {
    let name: String
    let count: Int?
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DesignTokens.Spacing.xxs) {
                Text(name)
                    .font(DesignTokens.Typography.rowTitleCompact)
                    .foregroundStyle(isSelected ? Color.white : (isHovered ? Color.primary : Color.secondary))

                if let count {
                    Text("\(count)")
                        .font(DesignTokens.Typography.metaMonospaced)
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .padding(.horizontal, DesignTokens.Spacing.xxs)
                        .padding(.vertical, 1)
                        .background(isSelected ? Color.white : Color(nsColor: .unemphasizedSelectedContentBackgroundColor))
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, DesignTokens.Spacing.xs)
            .padding(.vertical, DesignTokens.Spacing.xxs)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.CornerRadius.pillRadius, style: .continuous)
                    .fill(isSelected ? Color.accentColor : (isHovered ? DesignTokens.Colors.hoverBackground : Color.clear))
            )
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help("Filter by \(name)")
        .accessibilityLabel("Filter by \(name)\(count.map { ", \($0) items" } ?? "")")
    }
}
