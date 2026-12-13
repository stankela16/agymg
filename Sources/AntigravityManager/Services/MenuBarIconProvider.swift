import SwiftUI
import AppKit

/// Visual status indicator state for the macOS menu bar icon.
public enum MenuBarStatusState: String, Equatable, Hashable, Sendable, CaseIterable {
    case healthy
    case running
    case attention
    case syncing
}

/// Provides the high-resolution branded menu bar icon for Antigravity Manager.
/// Follows Apple HIG standards with zero I/O on re-renders and per-state caching.
@MainActor
public enum MenuBarIconProvider {
    private static var cachedStatusIcons: [MenuBarStatusState: NSImage] = [:]

    /// Resolves bundled resources safely across packaged `.app` bundles, Homebrew `libexec/agymg.app`,
    /// unpackaged SwiftPM builds, and `swift test` without invoking SwiftPM's trapping resource accessor.
    public static func resourceURL(
        forResource name: String,
        withExtension ext: String,
        appBundleURL: URL? = nil
    ) -> URL? {
        let fm = FileManager.default
        let bundleName = "agymg_AntigravityManager.bundle"

        if let appBundleURL {
            if let appBundle = Bundle(url: appBundleURL),
               let url = appBundle.url(forResource: name, withExtension: ext) {
                return url
            }
            let directFile = appBundleURL.appendingPathComponent("Contents/Resources/\(name).\(ext)")
            if fm.fileExists(atPath: directFile.path) {
                return directFile
            }
            let nestedBundleURL = appBundleURL.appendingPathComponent("Contents/Resources/\(bundleName)")
            if let nestedBundle = Bundle(url: nestedBundleURL),
               let url = nestedBundle.url(forResource: name, withExtension: ext) {
                return url
            }
            return nil
        }

        // 1. Packaged .app main bundle resources
        if let url = Bundle.main.url(forResource: name, withExtension: ext) {
            return url
        }

        let directMainResource = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/\(name).\(ext)")
        if fm.fileExists(atPath: directMainResource.path) {
            return directMainResource
        }

        // 2. Embedded or sibling SwiftPM resource bundles (including symlinked CLI invocations)
        var candidateBundleURLs: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            candidateBundleURLs.append(resURL.appendingPathComponent(bundleName))
        }
        candidateBundleURLs.append(Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/\(bundleName)"))
        candidateBundleURLs.append(Bundle.main.bundleURL.appendingPathComponent(bundleName))

        if let execURL = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            let contentsDir = execURL.deletingLastPathComponent().deletingLastPathComponent()
            let execDirectResource = contentsDir.appendingPathComponent("Resources/\(name).\(ext)")
            if fm.fileExists(atPath: execDirectResource.path) {
                return execDirectResource
            }
            candidateBundleURLs.append(contentsDir.appendingPathComponent("Resources/\(bundleName)"))
            candidateBundleURLs.append(execURL.deletingLastPathComponent().appendingPathComponent(bundleName))
        }

        for bundleURL in candidateBundleURLs {
            if let bundle = Bundle(url: bundleURL),
               let url = bundle.url(forResource: name, withExtension: ext) {
                return url
            }
        }

        // 3. Loaded bundles fallback (e.g. XCTest runner where .xctest sits beside agymg_AntigravityManager.bundle)
        for loadedBundle in Bundle.allBundles {
            if let url = loadedBundle.url(forResource: name, withExtension: ext) {
                return url
            }
            if let resURL = loadedBundle.resourceURL,
               let nested = Bundle(url: resURL.appendingPathComponent(bundleName)),
               let url = nested.url(forResource: name, withExtension: ext) {
                return url
            }
            let siblingURL = loadedBundle.bundleURL
                .deletingLastPathComponent()
                .appendingPathComponent(bundleName)
            if let siblingBundle = Bundle(url: siblingURL),
               let url = siblingBundle.url(forResource: name, withExtension: ext) {
                return url
            }
        }

        return nil
    }

    public static let icon: NSImage? = {
        let size = NSSize(width: 18, height: 18)

        @MainActor
        func bitmapRep(fromResource name: String) -> NSBitmapImageRep? {
            guard let url = resourceURL(forResource: name, withExtension: "png"),
                  let data = try? Data(contentsOf: url),
                  let rep = NSBitmapImageRep(data: data) else {
                return nil
            }
            rep.size = size
            return rep
        }

        // Compose a crisp multi-resolution template image (Retina @2x + 1x) so macOS never upscales 18x18 on HiDPI displays.
        let pairedCandidates: [(hiDPI: String, standard: String)] = [
            ("MenuBarIconTemplate@2x", "MenuBarIconTemplate"),
            ("MenuBarLogo@2x", "MenuBarLogo")
        ]
        for pair in pairedCandidates {
            let hiRep = bitmapRep(fromResource: pair.hiDPI)
            let stdRep = bitmapRep(fromResource: pair.standard)
            if hiRep != nil || stdRep != nil {
                let composed = NSImage(size: size)
                if let hiRep { composed.addRepresentation(hiRep) }
                if let stdRep { composed.addRepresentation(stdRep) }
                composed.isTemplate = true
                return composed
            }
        }

        if let url = resourceURL(forResource: "AppLogo", withExtension: "png"),
           let img = NSImage(contentsOf: url) {
            img.size = size
            img.isTemplate = true
            return img
        }

        // Fallback to system symbol
        if let sfImg = NSImage(systemSymbolName: "bolt.shield", accessibilityDescription: "Antigravity Manager") {
            sfImg.size = size
            sfImg.isTemplate = true
            return sfImg
        }

        return nil
    }()

    /// Always returns the clean Retina template icon without a recommendation dot.
    public static func icon(hasRecommendations: Bool) -> NSImage? {
        icon
    }

    /// Returns a cached menu bar icon for the given status state.
    /// - `.healthy`: Clean monochrome macOS template icon (`isTemplate = true`).
    /// - `.running`: Subtle green status dot in bottom-right corner.
    /// - `.attention`: Subtle orange status dot in bottom-right corner.
    /// - `.syncing`: Subtle system accent status dot in bottom-right corner.
    public static func icon(for status: MenuBarStatusState) -> NSImage? {
        if status == .healthy {
            return icon
        }
        if let cached = cachedStatusIcons[status] {
            return cached
        }
        guard let base = icon else { return nil }

        let dotColor: NSColor
        switch status {
        case .healthy:
            return base
        case .running:
            dotColor = .systemGreen
        case .attention:
            dotColor = .systemOrange
        case .syncing:
            dotColor = .controlAccentColor
        }

        let composed = makeBadgedIcon(base: base, dotColor: dotColor)
        cachedStatusIcons[status] = composed
        return composed
    }

    private static func makeBadgedIcon(base: NSImage, dotColor: NSColor) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let cgContext = NSGraphicsContext.current?.cgContext else {
                return false
            }

            // Render the monochrome template glyph in native menu bar ink (adapts to light/dark menu bars).
            cgContext.saveGState()
            cgContext.beginTransparencyLayer(auxiliaryInfo: nil)

            base.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            NSColor.labelColor.setFill()
            rect.fill(using: .sourceAtop)

            // Punch a crisp halo cutout in the bottom-right corner so the status dot stays legible.
            let cutoutRect = NSRect(x: rect.maxX - 6.5, y: 0.0, width: 6.5, height: 6.5)
            cgContext.setBlendMode(.clear)
            cgContext.fillEllipse(in: cutoutRect)
            cgContext.setBlendMode(.normal)

            cgContext.endTransparencyLayer()
            cgContext.restoreGState()

            // Draw the semantic status dot in the bottom-right corner.
            let dotRect = NSRect(x: rect.maxX - 5.5, y: 0.75, width: 4.75, height: 4.75)
            dotColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()

            return true
        }
        image.isTemplate = false
        return image
    }
}
