import SwiftUI
import AppKit

extension Color {
    public init(hex: UInt, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    public static func dynamic(light: UInt, dark: UInt, alpha: Double = 1.0) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = isDark ? dark : light
            let r = CGFloat((hex >> 16) & 0xFF) / 255.0
            let g = CGFloat((hex >> 8) & 0xFF) / 255.0
            let b = CGFloat(hex & 0xFF) / 255.0
            return NSColor(srgbRed: r, green: g, blue: b, alpha: CGFloat(alpha))
        })
    }
}

public enum DesignTokens: Sendable {
    // MARK: - Native macOS Semantic Surfaces & Backgrounds
    public static let windowBackground = Color(nsColor: .windowBackgroundColor)
    public static let controlBackground = Color(nsColor: .controlBackgroundColor)
    public static let underPageBackground = Color(nsColor: .underPageBackgroundColor)
    public static let textBackground = Color(nsColor: .textBackgroundColor)
    public static let separator = Color(nsColor: .separatorColor)

    // Backward-compatible neutral surface tokens mapped to native macOS NSColor semantics
    public static let background = windowBackground
    public static let surface = windowBackground
    public static let surfaceContainerLowest = controlBackground
    public static let surfaceContainerLow = underPageBackground
    public static let surfaceContainer = Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
    public static let surfaceContainerHigh = Color(nsColor: .quaternaryLabelColor)
    public static let panel = underPageBackground
    public static let fog = Color(nsColor: .unemphasizedSelectedContentBackgroundColor)

    // MARK: - Native macOS Accent & Semantic Brand Tokens
    public static let primary = Color.primary
    public static let primaryContainer = Color.accentColor
    public static let onPrimary = Color.white
    public static let onPrimaryContainer = Color.white

    public static let secondary = Color.accentColor
    public static let secondaryContainer = Color.accentColor.opacity(0.16)
    public static let onSecondaryContainer = Color.accentColor
    public static let secondaryFixed = Color.accentColor.opacity(0.20)
    public static let secondaryFixedDim = Color.accentColor.opacity(0.12)

    public static let brandTint = Color.accentColor.opacity(0.12)
    public static let storeBlueTint = brandTint
    public static let onSecondaryFixedVariant = Color.accentColor
    public static let tierOrange = Color(nsColor: .systemOrange)
    public static let badgeOrange = Color(nsColor: .systemOrange)

    // MARK: - Semantic Text Inks
    public static let ink = Color.primary
    public static let inkSecondary = Color.secondary
    public static let inkTertiary = Color(nsColor: .tertiaryLabelColor)
    public static let slate = Color.secondary
    public static let steel = Color(nsColor: .tertiaryLabelColor)

    // MARK: - Dividers & Borders
    public static let hairline = Color(nsColor: .separatorColor).opacity(0.6)
    public static let divider = Color(nsColor: .separatorColor)
    public static let cardBorder = Color(nsColor: .separatorColor)
    public static let cardHoverBorder = Color.accentColor.opacity(0.55)
    public static let borderHairline: CGFloat = 0.5
    public static let borderStandard: CGFloat = 1.0
    public static let borderActiveRing: CGFloat = 2.0

    // MARK: - Backward-Compatible Legacy Aliases (Remapped to Semantic macOS Tokens)
    public static let canvas = controlBackground
    public static let canvasSoft = windowBackground
    public static let djiBlue = Color.accentColor
    public static let storeBlue = Color.accentColor
    public static let obsidianBase = windowBackground
    public static let obsidianSurface = controlBackground
    public static let obsidianSurfaceHover = underPageBackground
    public static let obsidianElevated = underPageBackground
    public static let obsidianWell = underPageBackground
    public static let studioPrimary = Color.primary
    public static let studioMuted = Color.secondary
    public static let studioSubtle = Color(nsColor: .tertiaryLabelColor)
    public static let neonEmerald = Color.accentColor
    public static let electricIndigo = Color.accentColor
    public static let electricViolet = Color.accentColor
    public static let studioAmber = Color(nsColor: .systemOrange)

    public static let cardGradient = LinearGradient(
        colors: [controlBackground, controlBackground],
        startPoint: .top,
        endPoint: .bottom
    )
    public static let cardHoverGradient = LinearGradient(
        colors: [controlBackground, underPageBackground],
        startPoint: .top,
        endPoint: .bottom
    )
    public static let specularIdle = LinearGradient(
        colors: [divider, hairline],
        startPoint: .top,
        endPoint: .bottom
    )
    public static let specularHover = LinearGradient(
        colors: [Color.accentColor.opacity(0.30), Color.accentColor.opacity(0.10)],
        startPoint: .top,
        endPoint: .bottom
    )
    public static let snappySpring = Animation.spring(response: 0.22, dampingFraction: 0.8)
    public static let smoothSpring = Animation.spring(response: 0.32, dampingFraction: 0.85)

    // MARK: - Strict 8pt Grid Spacing (4 / 8 / 12 / 16 / 24 / 32)
    public enum Spacing: Sendable {
        public static let xxs: CGFloat = 4
        public static let xs: CGFloat = 8
        public static let sm: CGFloat = 12
        public static let md: CGFloat = 16
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let xxl: CGFloat = 32
        public static let hero: CGFloat = 32
    }

    // MARK: - Corner Radii
    public enum CornerRadius: Sendable {
        public static let xs: CGFloat = 4
        public static let pillRadius: CGFloat = 6
        public static let cardRadius: CGFloat = 8
        public static let sm: CGFloat = 8
        public static let md: CGFloat = 12
        public static let `default`: CGFloat = 12
        public static let lg: CGFloat = 16
        public static let xl: CGFloat = 24
        public static let pill: CGFloat = 9999
    }

    // MARK: - Layout & High-Density Dimensions
    public enum Dimensions: Sendable {
        public static let popoverWidth: CGFloat = 360
        public static let popoverMaxHeight: CGFloat = 480
        public static let sidebarMinWidth: CGFloat = 220
        public static let sidebarIdealWidth: CGFloat = 240
        public static let sidebarMaxWidth: CGFloat = 290
        public static let windowMinWidth: CGFloat = 960
        public static let windowMinHeight: CGFloat = 660
        public static let statusDotSize: CGFloat = 7
        public static let statusDotLargeSize: CGFloat = 9
        public static let iconFrameWidth: CGFloat = 18

        // OrbStack / Linear high-density list & HUD geometry
        public static let rowHeight: CGFloat = 36
        public static let compactRowHeight: CGFloat = 32
        public static let quickSwitcherWidth: CGFloat = 560
        public static let quickSwitcherMaxHeight: CGFloat = 460
    }

    // MARK: - Semantic Typography (Minimum 11pt per macOS HIG)
    public enum Typography: Sendable {
        public static let sheetTitle = Font.system(size: 14, weight: .semibold)
        public static let sectionTitle = Font.system(size: 13, weight: .semibold)
        public static let rowTitle = Font.system(size: 13, weight: .medium)
        public static let rowTitleCompact = Font.system(size: 12, weight: .medium)
        public static let body = Font.system(size: 12, weight: .regular)
        public static let rowSubtitle = Font.system(size: 11, weight: .regular)
        public static let meta = Font.system(size: 11, weight: .regular)
        public static let metaMedium = Font.system(size: 11, weight: .medium)
        public static let metaMonospaced = Font.system(size: 11, weight: .medium, design: .monospaced)
        public static let badge = Font.system(size: 11, weight: .semibold)
        public static let sectionHeader = Font.system(size: 11, weight: .semibold)
        public static let code = Font.system(size: 11, weight: .regular, design: .monospaced)
    }

    // MARK: - Semantic Color Palette
    public enum Colors: Sendable {
        public static var windowBackground: Color { Color(nsColor: .windowBackgroundColor) }
        public static var controlBackground: Color { Color(nsColor: .controlBackgroundColor) }
        public static var underPageBackground: Color { Color(nsColor: .underPageBackgroundColor) }
        public static var textBackground: Color { Color(nsColor: .textBackgroundColor) }
        public static var separator: Color { Color(nsColor: .separatorColor) }
        public static var cardBackground: Color { Color(nsColor: .controlBackgroundColor) }
        public static var hoverBackground: Color { Color.primary.opacity(0.05) }
        public static var selectedBackground: Color { Color.accentColor.opacity(0.14) }
        public static var cardBorder: Color { Color(nsColor: .separatorColor) }
        public static var cardHoverBorder: Color { Color.accentColor.opacity(0.55) }
        public static var cardShadow: Color { Color.black.opacity(0.06) }
        public static var cardHoverShadow: Color { Color.black.opacity(0.12) }

        public static let statusActive = Color.accentColor
        public static let statusInactive = Color(nsColor: .tertiaryLabelColor)
        public static let statusSuccess = Color(nsColor: .systemGreen)
        public static let statusSuccessBg = Color(nsColor: .systemGreen).opacity(0.12)
        public static let statusSyncing = Color(nsColor: .systemOrange)
        public static let statusProject = Color.accentColor
        public static let statusError = Color(nsColor: .systemRed)
        public static let statusWarning = Color(nsColor: .systemOrange)
        public static let statusActiveBg = Color.accentColor.opacity(0.12)
        public static let statusInactiveBg = Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
        public static let statusSyncingBg = Color(nsColor: .systemOrange).opacity(0.12)
        public static let statusProjectBg = Color.accentColor.opacity(0.12)
        public static let statusErrorBg = Color(nsColor: .systemRed).opacity(0.12)
        public static let statusWarningBg = Color(nsColor: .systemOrange).opacity(0.12)

        public static let accentViolet = Color(nsColor: .systemPurple)
        public static let accentVioletBg = Color(nsColor: .systemPurple).opacity(0.12)

        public static let codeBackground = Color(nsColor: .textBackgroundColor)
        public static let codeBorder = Color(nsColor: .separatorColor)
        public static let codeText = Color.primary
    }

    // MARK: - Vibrancy Materials
    public enum Materials: Sendable {
        public static let popoverBackground = Material.regularMaterial
        public static let cardMaterial = Material.regularMaterial
        public static let hudBackground = Material.ultraThinMaterial
        public static let panelBackground = Material.thinMaterial
        public static let sidebarBackground = Material.ultraThinMaterial
    }

    // MARK: - Semantic Gradients & Category Visuals
    public enum Gradients: Sendable {
        public static let brandAccent = LinearGradient(
            colors: [Color.accentColor, Color.accentColor.opacity(0.75)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        public static let irisGlow = LinearGradient(
            colors: [Color(nsColor: .systemIndigo), Color.accentColor],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        public static let obsidianDark = LinearGradient(
            colors: [Color(nsColor: .controlBackgroundColor), Color(nsColor: .underPageBackgroundColor)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        public static let emeraldAccent = brandAccent
        public static let mintGlow = irisGlow
        public static let forestDark = obsidianDark
        public static let vault = LinearGradient(
            colors: [Color(nsColor: .systemIndigo).opacity(0.9), Color(nsColor: .systemPurple).opacity(0.8)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        public static let coreTools = brandAccent
        public static let djiEngineering = brandAccent
        public static let appleSwift = brandAccent
        public static let videoRemotion = brandAccent
        public static let multiAgent = brandAccent
        public static let webFrontend = brandAccent

        public static func forCategory(_ category: String) -> LinearGradient {
            let c = category.lowercased()
            if c.contains("vault") || c.contains("security") { return vault }
            if c.contains("plugin") { return obsidianDark }
            return brandAccent
        }

        public static func iconForCategory(_ category: String) -> String {
            let c = category.lowercased()
            if c.contains("database") || c.contains("sql") { return "cylinder.split.1x2" }
            if c.contains("git") || c.contains("source") { return "arrow.triangle.branch" }
            if c.contains("swift") || c.contains("apple") || c.contains("ios") { return "apple.terminal" }
            if c.contains("video") || c.contains("remotion") { return "film" }
            if c.contains("agent") || c.contains("swarm") { return "person.3.sequence" }
            if c.contains("web") || c.contains("ui") { return "safari" }
            if c.contains("cloud") || c.contains("deploy") { return "cloud.fill" }
            return "puzzlepiece.extension"
        }

        public static func projectVisual(for name: String) -> (icon: String, gradient: LinearGradient) {
            let lower = name.lowercased()
            if lower.contains("ios") || lower.contains("mobile") || lower.contains("iphone") { return ("iphone", brandAccent) }
            if lower.contains("video") || lower.contains("remotion") || lower.contains("studio") { return ("film", brandAccent) }
            if lower.contains("portal") || lower.contains("admin") || lower.contains("auth") { return ("shield.checkered", brandAccent) }
            if lower.contains("health") || lower.contains("fitness") { return ("figure.run", brandAccent) }
            if lower.contains("api") || lower.contains("server") || lower.contains("backend") { return ("server.rack", brandAccent) }
            if lower.contains("cli") || lower.contains("tool") { return ("terminal", brandAccent) }
            return ("folder.fill", brandAccent)
        }
    }
}

// MARK: - Semantic Surface Helpers

public extension View {
    /// Applies a crisp native macOS card container using `controlBackgroundColor` and a hairline `separatorColor` border.
    func nativeCardSurface(cornerRadius: CGFloat = DesignTokens.CornerRadius.cardRadius) -> some View {
        self
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color(nsColor: .separatorColor), lineWidth: DesignTokens.borderHairline)
            )
    }

    /// Applies an OrbStack/Linear-style high-density list row hover/selection highlight.
    func highDensityRowSurface(
        isHovered: Bool,
        isSelected: Bool = false,
        cornerRadius: CGFloat = DesignTokens.CornerRadius.pillRadius
    ) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.14)
                            : (isHovered ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? Color.accentColor.opacity(0.40)
                            : (isHovered ? Color(nsColor: .separatorColor).opacity(0.6) : Color.clear),
                        lineWidth: DesignTokens.borderHairline
                    )
            )
    }
}
