import AppKit
import SwiftUI

/// Hover, click, right-click and scroll handling backed by a real NSView.
///
/// The bar lives in a panel that never becomes key, where SwiftUI's own
/// `onHover` and gestures are unreliable. A tracking area with `.activeAlways`
/// plus `acceptsFirstMouse` works regardless of which app is frontmost.
struct MouseArea: NSViewRepresentable {
    var onHover: (Bool) -> Void = { _ in }
    var onDown: (() -> Void)?
    var onClick: () -> Void = {}
    var onRightClick: ((NSEvent, NSView) -> Void)?
    var onScroll: ((CGFloat) -> Void)?
    var tooltip: String?

    func makeNSView(context: Context) -> MouseNSView { MouseNSView() }

    func updateNSView(_ view: MouseNSView, context: Context) {
        view.onHover = onHover
        view.onDown = onDown
        view.onClick = onClick
        view.onRightClick = onRightClick
        view.onScroll = onScroll
        view.toolTip = tooltip
    }
}

final class MouseNSView: NSView {
    var onHover: (Bool) -> Void = { _ in }
    var onDown: (() -> Void)?
    var onClick: () -> Void = {}
    var onRightClick: ((NSEvent, NSView) -> Void)?
    var onScroll: ((CGFloat) -> Void)?

    /// Screen frame of the view that took the last click, for a menu to drop from it.
    static var lastClickRect = NSRect.zero

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
    override func mouseDown(with event: NSEvent) { onDown?() }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        if let window { Self.lastClickRect = window.convertToScreen(convert(bounds, to: nil)) }
        onClick()
    }

    override func rightMouseDown(with event: NSEvent) {
        if let onRightClick { onRightClick(event, self) } else { super.rightMouseDown(with: event) }
    }

    override func scrollWheel(with event: NSEvent) {
        guard let onScroll else { return super.scrollWheel(with: event) }
        let d = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : event.scrollingDeltaX
        if d != 0 { onScroll(d) }
    }
}

private final class MenuAction: NSObject {
    let run: () -> Void
    init(_ run: @escaping () -> Void) { self.run = run }
    @objc func fire() { run() }
}

/// Pops up a context menu. A nil entry is a separator.
func popUpMenu(_ entries: [(title: String, action: () -> Void)?], event: NSEvent, view: NSView) {
    let menu = NSMenu()
    for entry in entries {
        guard let entry else { menu.addItem(.separator()); continue }
        let action = MenuAction(entry.action)
        let item = NSMenuItem(title: entry.title, action: #selector(MenuAction.fire), keyEquivalent: "")
        item.target = action
        item.representedObject = action  // keeps the target alive, `target` is weak
        menu.addItem(item)
    }
    NSMenu.popUpContextMenu(menu, with: event, for: view)
}
