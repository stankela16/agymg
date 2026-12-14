import SwiftUI
import AppKit

/// Custom floating `NSPanel` configured like Spotlight / Raycast:
/// accepts keyboard input without activating or raising background app windows,
/// floats cleanly above fullscreen spaces, and dismisses on `Esc` or resigning key focus.
private final class FloatingQuickSwitcherPanel: NSPanel {
    var onCancel: (@MainActor () -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// Manages the Spotlight / Raycast-style global Quick-Switcher floating HUD (`⌥⌘Space` / `⌘K`).
@MainActor
public final class QuickSwitcherController: NSObject, NSWindowDelegate {
    public static let shared = QuickSwitcherController()

    public private(set) var isVisible: Bool = false

    private var panel: FloatingQuickSwitcherPanel?
    private var session = QuickSwitcherSession()
    private weak var activeState: AppState?
    private var localKeyMonitor: Any?

    private override init() {
        super.init()
    }

    public func toggle(state: AppState) {
        if isVisible {
            hide()
        } else {
            show(state: state)
        }
    }

    public func show(state: AppState) {
        WindowRouter.dismissPopover()
        activeState = state
        session.reset(for: state)

        if PathConstants.isRunningUnderTests {
            session.isPresented = true
            isVisible = true
            return
        }

        let targetPanel = ensurePanel(for: state)
        positionPanelInUpperThird(targetPanel)
        installKeyMonitorIfNeeded()

        isVisible = true
        targetPanel.orderFrontRegardless()
        targetPanel.makeKey()
        session.isPresented = true
        session.requestFocus()
    }

    public func hide() {
        removeKeyMonitor()
        session.isPresented = false
        panel?.orderOut(nil)
        isVisible = false
    }

    // MARK: - NSWindowDelegate

    public func windowDidResignKey(_ notification: Notification) {
        guard isVisible else { return }
        hide()
    }

    // MARK: - Panel Construction & Positioning

    private func ensurePanel(for state: AppState) -> FloatingQuickSwitcherPanel {
        let rootView = QuickSwitcherView(
            state: state,
            session: session,
            onDismiss: { [weak self] in
                self?.hide()
            }
        )

        if let existing = panel {
            if let hosting = existing.contentView as? NSHostingView<QuickSwitcherView> {
                hosting.rootView = rootView
            } else {
                existing.contentView = NSHostingView(rootView: rootView)
            }
            return existing
        }

        let width = DesignTokens.Dimensions.quickSwitcherWidth
        let height = DesignTokens.Dimensions.quickSwitcherMaxHeight
        let created = FloatingQuickSwitcherPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        created.identifier = NSUserInterfaceItemIdentifier("agymg-quick-switcher")
        created.title = ""
        created.titleVisibility = .hidden
        created.titlebarAppearsTransparent = true
        created.isFloatingPanel = true
        created.level = .floating
        created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        created.isMovableByWindowBackground = true
        created.isOpaque = false
        created.backgroundColor = .clear
        created.hasShadow = true
        created.hidesOnDeactivate = false
        created.animationBehavior = .utilityWindow
        created.standardWindowButton(.closeButton)?.isHidden = true
        created.standardWindowButton(.miniaturizeButton)?.isHidden = true
        created.standardWindowButton(.zoomButton)?.isHidden = true
        created.delegate = self
        created.onCancel = { [weak self] in
            self?.hide()
        }

        let hostingView = NSHostingView(rootView: rootView)
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        created.contentView = hostingView

        panel = created
        return created
    }

    private func positionPanelInUpperThird(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let activeScreen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let visibleFrame = activeScreen?.visibleFrame else {
            panel.center()
            return
        }

        let panelSize = NSSize(
            width: DesignTokens.Dimensions.quickSwitcherWidth,
            height: DesignTokens.Dimensions.quickSwitcherMaxHeight
        )
        let originX = visibleFrame.origin.x + floor((visibleFrame.width - panelSize.width) / 2.0)
        // Upper third positioning matching Spotlight / Raycast ergonomics
        let desiredTopY = visibleFrame.maxY - floor(visibleFrame.height * 0.18)
        let originY = max(visibleFrame.minY + 24, desiredTopY - panelSize.height)

        panel.setFrame(NSRect(origin: NSPoint(x: originX, y: originY), size: panelSize), display: true)
    }

    // MARK: - Local Keyboard Monitor (Active Only While Visible)

    private func installKeyMonitorIfNeeded() {
        guard localKeyMonitor == nil else { return }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let eventWindowNumber = event.windowNumber
            let consumed = MainActor.assumeIsolated {
                self?.handleKeyDown(
                    keyCode: keyCode,
                    modifiers: modifiers,
                    windowNumber: eventWindowNumber
                ) ?? false
            }
            return consumed ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
    }

    private func handleKeyDown(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        windowNumber: Int
    ) -> Bool {
        guard isVisible, let panel, windowNumber == panel.windowNumber, let state = activeState else {
            return false
        }

        switch keyCode {
        case 53: // Esc
            hide()
            return true

        case 126: // Up arrow
            let count = session.filteredItems(for: state).count
            session.moveSelection(delta: -1, itemCount: count)
            return true

        case 125: // Down arrow
            let count = session.filteredItems(for: state).count
            session.moveSelection(delta: 1, itemCount: count)
            return true

        case 48: // Tab / Shift-Tab
            session.cycleScope(state: state, reverse: modifiers.contains(.shift))
            return true

        case 36, 76: // Return / Numpad Enter
            let items = session.filteredItems(for: state)
            if modifiers.contains(.command) {
                session.demoteSelectedToProjectOnly(state: state, items: items)
            } else {
                session.activateSelected(state: state, items: items)
            }
            return true

        case 49: // Space
            // Only toggle via Space when the search query is completely empty;
            // never swallow whitespace while the user is typing/refining a search query.
            if session.shouldSpaceToggle {
                let items = session.filteredItems(for: state)
                session.activateSelected(state: state, items: items)
                return true
            }
            return false

        default:
            return false
        }
    }
}
