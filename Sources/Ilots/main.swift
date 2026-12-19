import AppKit
import Combine
import SwiftUI
import notify

/// The three ways a bar window relates to spaces.
enum BarKind {
    /// Lives on one desktop and slides with it, like the menu bar macOS gives each desktop.
    case desktop
    /// On every desktop at once. macOS drags such a window along with the desktop being
    /// left and snaps it back afterwards, so this is only the fallback when a bar per
    /// desktop is not possible.
    case sticky
    /// Lives on one native fullscreen space. It covers the menu bar macOS would slide in
    /// there, and shows its own content while the pointer is at the top of the screen.
    case reveal
}

/// Borderless panel that covers the menu bar.
final class BarPanel: NSPanel {
    init(kind: BarKind) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Above the menu bar (24) and its items (25), and above the toolbar window (26)
        // a fullscreen app slides down from the top edge.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        switch kind {
        case .desktop: collectionBehavior = [.stationary, .ignoresCycle]
        case .sticky: collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        case .reveal: collectionBehavior = [.fullScreenAuxiliary, .ignoresCycle]
        }
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The menu that drops from the stats island.
final class DetailPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        // Just above the bars, and allowed in a fullscreen space.
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 3)
        collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    /// A stretchable rounded rectangle, the shape of the blur behind the menu.
    static func mask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

/// Content view of the panel. NSHostingView answers every hit test with itself and
/// never hands the event to the embedded MouseNSViews, so they are looked up here.
final class BarContainer: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let inWindow = superview?.convert(point, to: nil) ?? point
        return Self.mouseView(in: self, at: inWindow) ?? super.hitTest(point)
    }

    /// Front-most MouseNSView under the point (later subviews are drawn on top).
    private static func mouseView(in view: NSView, at point: NSPoint) -> MouseNSView? {
        if view.isHidden { return nil }
        for sub in view.subviews.reversed() {
            if let hit = mouseView(in: sub, at: point) { return hit }
        }
        if let m = view as? MouseNSView, m.convert(m.bounds, to: nil).contains(point) { return m }
        return nil
    }
}

extension NSScreen {
    var displayID: UInt32 {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// The name the window server uses for this display in its list of spaces.
    var displayUUID: String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return "" }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// Height the bar needs to fully cover the system menu bar on this screen.
    var menuBarHeight: CGFloat {
        var h = max(frame.maxY - visibleFrame.maxY, safeAreaInsets.top)
        // visibleFrame says 0 while a fullscreen space is active, so also ask the
        // window server for its menu bar window (layer 24), which is always there.
        let list = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list where (w[kCGWindowLayer as String] as? Int) == Int(CGWindowLevelForKey(.mainMenuWindow))
            && (w[kCGWindowOwnerName as String] as? String) == "Window Server" {
            guard let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict) else { continue }
            if abs(b.minX - frame.minX) < 1, abs(b.width - frame.width) < 1, (20...60).contains(b.height) {
                h = max(h, b.height)
            }
        }
        return max(h, 30)
    }

    func barGeometry(height: CGFloat) -> BarGeometry {
        var left = frame.width / 2, right = frame.width / 2
        if safeAreaInsets.top > 0, let l = auxiliaryTopLeftArea, let r = auxiliaryTopRightArea {
            left = l.width
            right = r.width
        }
        return BarGeometry(width: frame.width, height: height, leftWidth: left, rightWidth: right,
                           scale: backingScaleFactor, displayID: displayID)
    }
}

final class AppController: NSObject, ObservableObject, NSApplicationDelegate {
    let theme = ThemeStore()
    let spaces = SpacesStore()
    let stats = StatsStore()
    let front = FrontAppStore()
    let details = DetailStore()

    /// The detail menu that is open, if any.
    @Published private(set) var openDetail: DetailKind?
    private var detailPanel: DetailPanel?
    private var detailHost: NSView?
    private var detailMonitors: [Any] = []
    /// A click on a figure whose menu is open closes it on mouse down; the mouse up
    /// that follows must not open it again.
    /// The menu that the press of the click in progress has just closed.
    private var detailClosedByClick: DetailKind?
    private var clickEndMonitor: Any?

    private struct Bar {
        let panel: BarPanel
        /// The SwiftUI content, apart from the window's own background.
        let content: NSView
        let displayID: UInt32
        /// A desktop's bar has its own copy of the figures, see `StatsStore.copy(from:)`.
        var stats: StatsStore?
    }

    /// The bar of a fullscreen space. Its window is what keeps the macOS menu bar out of
    /// sight there, its content only shows while the pointer is at the top.
    private final class Reveal {
        let bar: Bar
        /// Beside a notch macOS leaves a black strip where the menu bar goes. There the
        /// window is a permanent black cover: nothing of the system bar can ever show.
        /// Without a notch the strip is part of the app, so the cover only comes up with
        /// the pointer, and stays until the system menu bar underneath has gone again.
        let permanent: Bool
        var shown = false
        var covering = false
        var leftAt: Date?
        /// Bumped on every show and hide, so a late completion handler knows it is stale.
        var generation = 0
        init(bar: Bar, permanent: Bool) { self.bar = bar; self.permanent = permanent }
    }

    private var desktopBars: [UInt64: Bar] = [:]    // by space
    private var stickyBars: [UInt32: Bar] = [:]     // by display
    private var fullscreenBars: [UInt64: Reveal] = [:]   // by space
    private var currentByDisplay: [UInt32: UInt64] = [:]
    private var backdrops: [UInt32: Backdrop] = [:]
    private var heights: [UInt32: CGFloat] = [:]
    private var fullscreenDisplays: Set<UInt32> = []
    /// The spaces on screen right now, one per display.
    @Published private(set) var currentSpaces: Set<UInt64> = []
    /// The app that was in front the last time each space was on screen, so the bar of a
    /// desktop that slides in already names the right app.
    @Published private(set) var frontBySpace: [UInt64: String] = [:]
    private var frontMemo: DispatchWorkItem?
    /// Set when the window server refused to put a bar on its desktop.
    private var bindingBroken = false

    private var tick = 0
    private var peeking = false
    private var peekTimer: Timer?
    private var pointerTimer: Timer?
    private var sinks: Set<AnyCancellable> = []
    private var askedAccess = false

    func rootView(geo: BarGeometry, backdrop: Backdrop, home: UInt64? = nil, stats: StatsStore? = nil,
                  snapshot: Bool = false) -> some View {
        BarView(geo: geo)
            .environmentObject(theme)
            .environmentObject(spaces)
            .environmentObject(stats ?? self.stats)
            .environmentObject(front)
            .environmentObject(backdrop)
            .environmentObject(self)
            .environment(\.isSnapshot, snapshot)
            .environment(\.homeSpace, home)
            .ignoresSafeArea()
    }

    // MARK: Lifecycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        theme.reloadIfNeeded(force: true)
        spaces.start()
        stats.start()
        front.start()
        log("démarrage (pid \(getpid())), accessibilité: \(SystemMenus.trusted)")
        reconcile()

        spaces.$spaces.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile() }.store(in: &sinks)
        theme.$fullscreenBar.dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile() }.store(in: &sinks)
        stats.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.feedLiveBars() }.store(in: &sinks)
        details.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.fitDetail() }.store(in: &sinks)
        front.$name.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.rememberFrontApp() }.store(in: &sinks)

        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.onTick() }
        RunLoop.main.add(timer, forMode: .common)

        let nc = NotificationCenter.default, ws = NSWorkspace.shared.notificationCenter
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.rebuild()
        }
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.spaceDidChange()
        }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        spaces.removeSignals()
    }

    private func onTick() {
        tick += 1
        stats.sample()
        theme.reloadIfNeeded()
        syncBars()
        // Safety net for window moves yabai has no signal for.
        if tick % 3 == 0 { spaces.refresh() }
        if tick % 30 == 0 { spaces.registerSignals(); stats.readBattery() }
    }

    func reload() {
        theme.reloadIfNeeded(force: true)
        spaces.registerSignals()
        spaces.refresh()
        stats.readBattery()
        rebuild()
    }

    // MARK: Windows

    private func screen(_ displayID: UInt32) -> NSScreen? {
        NSScreen.screens.first { $0.displayID == displayID }
    }

    private func makeBar(_ kind: BarKind, on screen: NSScreen, home: UInt64? = nil) -> Bar {
        let id = screen.displayID
        let height = heights[id] ?? screen.menuBarHeight
        heights[id] = height
        let backdrop: Backdrop
        if kind == .reveal {
            // A fullscreen space has no wallpaper behind the bar.
            backdrop = Backdrop()
            backdrop.blackout = true
        } else if let shared = backdrops[id] {
            backdrop = shared
        } else {
            // Loaded up front: a bar parked on another desktop must already have its picture.
            backdrop = Backdrop()
            backdrop.update(screen: screen, barHeight: height, sync: true)
            backdrops[id] = backdrop
        }
        var mirror: StatsStore?
        if kind == .desktop {
            mirror = StatsStore()
            mirror?.copy(from: stats)
        }
        let panel = BarPanel(kind: kind)
        let host = NSHostingView(rootView: rootView(geo: screen.barGeometry(height: height), backdrop: backdrop,
                                                    home: home, stats: mirror))
        host.safeAreaRegions = []   // the notch must not push the content down
        host.sizingOptions = []
        let container = BarContainer()
        if kind == .reveal {
            // The cover itself: it stays when the content fades out.
            container.wantsLayer = true
            container.layer?.backgroundColor = .black
        }
        host.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
        panel.setFrame(NSRect(x: screen.frame.minX, y: screen.frame.maxY - height,
                              width: screen.frame.width, height: height), display: true)
        return Bar(panel: panel, content: host, displayID: id, stats: mirror)
    }

    /// Passes the current figures on to the bars of the desktops on screen.
    private func feedLiveBars() {
        for (space, bar) in desktopBars where currentSpaces.contains(space) { bar.stats?.copy(from: stats) }
    }

    /// Makes the set of bar windows match the spaces that exist: one bar on each desktop,
    /// or one bar on all of them for a display whose spaces cannot be told apart.
    private func reconcile() {
        let screens = NSScreen.screens
        var wanted: [UInt64: NSScreen] = [:]
        var unbound = Set(screens.map(\.displayID))
        var fullscreen: Set<UInt32> = []
        var wantedCovers: [UInt64: NSScreen] = [:]
        var currents: [UInt32: UInt64] = [:]
        let displays = WindowServer.displays() ?? []
        for d in displays {
            guard let screen = screens.first(where: { $0.displayUUID == d.uuid }) else { continue }
            currents[screen.displayID] = d.current
            if d.fullscreen { fullscreen.insert(screen.displayID) }
            if theme.fullscreenBar { for space in d.fullscreens { wantedCovers[space] = screen } }
            guard !bindingBroken, !d.desktops.isEmpty else { continue }
            unbound.remove(screen.displayID)
            for space in d.desktops { wanted[space] = screen }
        }
        fullscreenDisplays = fullscreen
        currentByDisplay = currents
        let current = Set(displays.map(\.current))
        if current != currentSpaces { currentSpaces = current }
        defer { feedLiveBars() }

        for (space, bar) in desktopBars where wanted[space]?.displayID != bar.displayID {
            bar.panel.close()
            desktopBars[space] = nil
        }
        for (space, screen) in wanted {
            let bar: Bar
            if let existing = desktopBars[space] {
                bar = existing
            } else {
                bar = makeBar(.desktop, on: screen, home: space)
                bar.panel.alphaValue = 0
                bar.panel.orderFrontRegardless()
                desktopBars[space] = bar
            }
            // Also catches a bar that macOS moved, e.g. when its desktop was removed.
            guard WindowServer.move(bar.panel, to: space) else {
                log("bureau \(space): impossible d'y attacher la barre, retour à une barre commune")
                bindingBroken = true
                desktopBars.values.forEach { $0.panel.close() }
                desktopBars = [:]
                return reconcile()
            }
            if bar.panel.alphaValue == 0, !peeking { bar.panel.alphaValue = 1 }
        }

        for (id, bar) in stickyBars where !unbound.contains(id) {
            bar.panel.close()
            stickyBars[id] = nil
        }
        for screen in screens where unbound.contains(screen.displayID) && stickyBars[screen.displayID] == nil {
            let bar = makeBar(.sticky, on: screen)
            bar.panel.alphaValue = peeking ? 0 : 1
            bar.panel.orderFrontRegardless()
            stickyBars[screen.displayID] = bar
        }

        for (space, reveal) in fullscreenBars where wantedCovers[space]?.displayID != reveal.bar.displayID {
            reveal.bar.panel.close()
            fullscreenBars[space] = nil
        }
        for (space, screen) in wantedCovers {
            let reveal: Reveal
            if let existing = fullscreenBars[space] {
                reveal = existing
            } else {
                reveal = Reveal(bar: makeBar(.reveal, on: screen, home: space), permanent: screen.safeAreaInsets.top > 0)
                reveal.bar.content.alphaValue = 0
                reveal.bar.panel.ignoresMouseEvents = true
                reveal.bar.panel.alphaValue = 0
                reveal.bar.panel.orderFrontRegardless()
                fullscreenBars[space] = reveal
            }
            let panel = reveal.bar.panel
            if !WindowServer.move(panel, to: space), current.contains(space) {
                // Ordering it in again brings it to the space on screen, which is this one.
                panel.orderOut(nil)
                panel.orderFrontRegardless()
                log("plein écran \(space): barre replacée sur l'espace affiché, espaces \(WindowServer.spaces(of: panel))")
            }
            if panel.alphaValue == 0, !peeking, reveal.permanent || reveal.covering { panel.alphaValue = 1 }
        }
        updatePointerWatch()
    }

    /// Starts over, after a change of screens or of menu bar height.
    private func rebuild() {
        (Array(desktopBars.values) + Array(stickyBars.values) + fullscreenBars.values.map(\.bar)).forEach { $0.panel.close() }
        desktopBars = [:]
        stickyBars = [:]
        fullscreenBars = [:]
        backdrops = [:]
        heights = [:]
        reconcile()
    }

    /// Picks up wallpaper changes, and menu bar height changes after a space switch.
    private func syncBars() {
        for screen in NSScreen.screens {
            guard let height = heights[screen.displayID] else { continue }
            if screen.menuBarHeight > height + 0.5 { return rebuild() }
            backdrops[screen.displayID]?.update(screen: screen, barHeight: height)
        }
        reconcile()
    }

    private func spaceDidChange() {
        closeDetail("changement de bureau")
        // A revealed bar slides away with the fullscreen space being left, content and all.
        fullscreenBars.values.filter(\.shown).forEach { hide($0, after: 0.45) }
        spaces.refresh()
        reconcile()
        rememberFrontApp()
    }

    /// Notes which app is in front on the current space, once a space switch has settled:
    /// in the middle of one, the new app and the old space would be paired up.
    private func rememberFrontApp() {
        frontMemo?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.front.name.isEmpty else { return }
            for space in self.currentSpaces where self.frontBySpace[space] != self.front.name {
                self.frontBySpace[space] = self.front.name
            }
        }
        frontMemo = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    // MARK: Fullscreen

    /// In a native fullscreen space the bar behaves like the menu bar it replaces: out of
    /// the way, and back as soon as the pointer reaches the top edge of the screen. The
    /// macOS menu bar comes down at that same moment, underneath, and must never be seen.
    private func updatePointerWatch() {
        let needed = theme.fullscreenBar && !fullscreenDisplays.isEmpty
        if needed, pointerTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.pollPointer() }
            RunLoop.main.add(timer, forMode: .common)
            pointerTimer = timer
        } else if !needed, pointerTimer != nil {
            pointerTimer?.invalidate()
            pointerTimer = nil
        }
    }

    private func pollPointer() {
        let mouse = NSEvent.mouseLocation
        for screen in NSScreen.screens where fullscreenDisplays.contains(screen.displayID) {
            let id = screen.displayID, f = screen.frame
            guard let space = currentByDisplay[id], let reveal = fullscreenBars[space] else { continue }
            let inColumn = mouse.x >= f.minX && mouse.x <= f.maxX
            if !reveal.shown {
                if !peeking, inColumn, mouse.y >= f.maxY - 2, mouse.y <= f.maxY + 1 {
                    show(reveal)
                } else if reveal.covering, !reveal.permanent, let left = reveal.leftAt,
                          Date().timeIntervalSince(left) > 0.25 {
                    // No notch: the cover goes once the menu bar it hides has slid away.
                    if Self.systemMenuBarIsDown(on: screen) {
                        reveal.leftAt = Date()
                    } else {
                        reveal.covering = false
                        reveal.bar.panel.alphaValue = 0
                    }
                }
                continue
            }
            if inColumn, mouse.y >= f.maxY - (heights[id] ?? 33) - 4 {
                reveal.leftAt = nil
                continue
            }
            let now = Date()
            guard let left = reveal.leftAt else { reveal.leftAt = now; continue }
            guard now.timeIntervalSince(left) > 0.25 else { continue }
            // It stays while one of its menus is open, as the menu bar does.
            if openDetail != nil || Self.menuIsOpen() || SystemMenus.popupIsOpen() {
                reveal.leftAt = now
            } else {
                hide(reveal)
            }
        }
    }

    private func show(_ reveal: Reveal) {
        let bar = reveal.bar
        reveal.generation += 1
        reveal.shown = true
        reveal.covering = true
        reveal.leftAt = nil
        log("plein écran: barre affichée (contenu alpha \(bar.content.alphaValue), calque \(bar.content.layer != nil))")
        // The cover is opaque at once, only the content fades in.
        bar.panel.alphaValue = 1
        bar.panel.ignoresMouseEvents = false
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            bar.content.animator().alphaValue = 1
        }
    }

    /// Fades the content out, or with `after` leaves it alone for that long first.
    /// The cover stays: for good beside a notch, otherwise until `pollPointer` lifts it.
    private func hide(_ reveal: Reveal, after delay: TimeInterval? = nil) {
        let bar = reveal.bar
        reveal.generation += 1
        reveal.shown = false
        reveal.leftAt = Date()
        let generation = reveal.generation
        bar.panel.ignoresMouseEvents = true
        if let delay {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if reveal.generation == generation { bar.content.alphaValue = 0 }
            }
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                bar.content.animator().alphaValue = 0
            }
        }
    }

    /// Whether macOS currently shows its menu bar on this screen: its items are windows
    /// of Control Center that are only on screen while the bar is down.
    private static func systemMenuBarIsDown(on screen: NSScreen) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let itemLevel = Int(CGWindowLevelForKey(.statusWindow))
        let top = NSScreen.screens.first.map { $0.frame.maxY - screen.frame.maxY } ?? 0
        return list.contains { w in
            guard (w[kCGWindowLayer as String] as? Int) == itemLevel,
                  let dict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: dict) else { return false }
            return b.height <= 60 && b.minY >= top - 1 && b.minY < top + 60
                && b.midX >= screen.frame.minX && b.midX <= screen.frame.maxX
        }
    }

    // MARK: System menus

    /// Opens the real Control Center or Wi-Fi menu. That takes the Accessibility
    /// permission: it is asked for once, and `fallback` (a settings pane) is used without it.
    func openSystemMenu(_ menu: SystemMenu, fallback: String) {
        guard SystemMenus.trusted else {
            if askedAccess {
                Launch.url(fallback)
            } else {
                askedAccess = true
                log("\(menu.rawValue): accessibilité non accordée, demande affichée")
                SystemMenus.requestAccess()
                Launch.url("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
            }
            return
        }
        SystemMenus.open(menu) { ok in
            if !ok { Launch.url(fallback) }
        }
    }

    // MARK: Detail menus

    func toggleDetail(_ kind: DetailKind) {
        // A click on the figure whose menu is open closes it: the press already did,
        // so its release must not open it again, however long the button was held.
        if detailClosedByClick == kind {
            detailClosedByClick = nil
            return
        }
        if openDetail == kind { return closeDetail("second clic") }
        showDetail(kind, under: MouseNSView.lastClickRect)
    }

    private func detailContent(_ kind: DetailKind, snapshot: Bool = false) -> some View {
        DetailView(kind: kind)
            .environmentObject(theme)
            .environmentObject(stats)
            .environmentObject(details)
            .environmentObject(self)
            .environment(\.isSnapshot, snapshot)
    }

    private func showDetail(_ kind: DetailKind, under anchor: NSRect) {
        closeDetail("autre menu")
        let screen = NSScreen.screens.first { $0.frame.insetBy(dx: 0, dy: -2).intersects(anchor) } ?? NSScreen.screens.first
        guard let screen else { return }

        // The view keeps reporting its own size (unlike the bars, whose size is the screen's):
        // that is what the window is fitted to, now and when the content grows.
        let host = NSHostingView(rootView: detailContent(kind))
        let size = host.fittingSize
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = DetailPanel.mask(radius: DetailView.radius)
        let container = BarContainer(frame: NSRect(origin: .zero, size: size))
        for view in [effect, host] as [NSView] {
            view.frame = container.bounds
            view.autoresizingMask = [.width, .height]
            container.addSubview(view)
        }
        let panel = DetailPanel()
        panel.contentView = container

        // Centred under the figure that was clicked, kept inside the screen.
        let barBottom = screen.frame.maxY - (heights[screen.displayID] ?? screen.menuBarHeight)
        let x = min(max(anchor.midX - size.width / 2, screen.frame.minX + 8), screen.frame.maxX - size.width - 8)
        panel.setFrame(NSRect(x: x, y: barBottom - 6 - size.height, width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 1
        }

        detailPanel = panel
        detailHost = host
        openDetail = kind
        details.start(kind)
        log("menu \(kind.rawValue): ouvert, \(Int(size.width))x\(Int(size.height))")

        // Like a menu, it goes at the next click anywhere else, or with Escape.
        let down: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        detailMonitors = [
            NSEvent.addGlobalMonitorForEvents(matching: down) { [weak self] _ in
                // The password dialog of a cache purge and the permission dialog of the
                // calendar are "elsewhere" too: the menu waits for them.
                if self?.details.purging != true, !CalendarStore.shared.requesting { self?.closeDetail("clic ailleurs") }
            },
            NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 { self?.closeDetail("échap") }
            },
            NSEvent.addLocalMonitorForEvents(matching: down) { [weak self] event in
                if let self, let kind = self.openDetail, event.window !== self.detailPanel {
                    self.detailClosedByClick = kind
                    self.closeDetail("clic sur la barre")
                    self.forgetClosedMenuAfterClick()
                }
                return event
            },
        ].compactMap { $0 }
    }

    /// Forgets which menu a click closed once that click is over (after its release has
    /// been handled by the bar).
    private func forgetClosedMenuAfterClick() {
        guard clickEndMonitor == nil else { return }
        let up: NSEvent.EventTypeMask = [.leftMouseUp, .rightMouseUp, .otherMouseUp]
        clickEndMonitor = NSEvent.addLocalMonitorForEvents(matching: up) { [weak self] event in
            DispatchQueue.main.async {
                guard let self else { return }
                self.detailClosedByClick = nil
                if let monitor = self.clickEndMonitor { NSEvent.removeMonitor(monitor) }
                self.clickEndMonitor = nil
            }
            return event
        }
    }

    /// The content can grow once its figures are in (more lines of detail): the window
    /// follows, hanging from its top edge.
    private func fitDetail() {
        guard let panel = detailPanel, let host = detailHost else { return }
        let size = host.fittingSize
        guard abs(size.height - panel.frame.height) > 0.5 else { return }
        panel.setFrame(NSRect(x: panel.frame.minX, y: panel.frame.maxY - size.height,
                              width: panel.frame.width, height: size.height), display: true)
        panel.invalidateShadow()
    }

    func closeDetail(_ reason: String = "demande") {
        guard let panel = detailPanel else { return }
        log("menu \(openDetail?.rawValue ?? "?"): fermé (\(reason))")
        detailMonitors.forEach(NSEvent.removeMonitor)
        detailMonitors = []
        detailPanel = nil
        detailHost = nil
        openDetail = nil
        details.stop()
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            panel.animator().alphaValue = 0
        }, completionHandler: { panel.close() })
    }

    // MARK: Peek

    /// Fades the bar out so the real macOS menu bar underneath can be used,
    /// and brings it back once the pointer has left and no menu is open.
    func peekMenuBar() {
        guard peekTimer == nil else { return }
        let started = Date()
        setPeeking(true)
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self, Date().timeIntervalSince(started) > 1.2 else { return }
            let mouse = NSEvent.mouseLocation
            let nearTop = NSScreen.screens.contains {
                $0.frame.insetBy(dx: 0, dy: -2).contains(mouse)
                    && mouse.y > $0.frame.maxY - (self.heights[$0.displayID] ?? 33) - 6
            }
            if !nearTop && !Self.menuIsOpen() {
                self.peekTimer?.invalidate()
                self.peekTimer = nil
                self.setPeeking(false)
            }
        }
        peekTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func setPeeking(_ on: Bool) {
        peeking = on
        if on { closeDetail("barre macOS") }
        let panels = (Array(desktopBars.values) + Array(stickyBars.values)).map(\.panel)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            panels.forEach { $0.animator().alphaValue = on ? 0 : 1 }
        }
        panels.forEach { $0.ignoresMouseEvents = on }
        // In a fullscreen space this is the one case where the cover lifts.
        for reveal in fullscreenBars.values {
            if on {
                if reveal.shown { hide(reveal) }
                reveal.bar.panel.ignoresMouseEvents = true
            }
            if reveal.permanent || reveal.covering { reveal.bar.panel.animator().alphaValue = on ? 0 : 1 }
        }
    }

    private static func menuIsOpen() -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let menuLevel = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return list.contains { ($0[kCGWindowLayer as String] as? Int) == menuLevel }
    }

    // MARK: Snapshot

    /// Renders a detail menu to a PNG with live figures (without the blur of the real window).
    @MainActor
    func snapshot(detail kind: DetailKind, to path: String) -> Bool {
        theme.reloadIfNeeded(force: true)
        stats.start()
        for _ in 0..<10 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            stats.sample()
        }
        details.sampleSync(kind)
        let renderer = ImageRenderer(content: detailContent(kind, snapshot: true).padding(14).background(theme.palette.bg))
        renderer.scale = 2
        guard let cg = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }

    /// Writes the images of the README into a folder, all from sample data (see `Demo`).
    @MainActor
    func writeReadmeImages(to directory: String) -> Bool {
        Demo.active = true
        let dir = URL(fileURLWithPath: directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        theme.loadDemo()
        stats.loadDemo()
        spaces.loadDemo(displayID: 1)
        front.loadDemo()
        details.loadDemo(memoryTotal: stats.memTotal)
        CalendarStore.shared.loadDemo()

        func write(_ view: some View, scale: CGFloat = 2, as name: String) -> Bool {
            let renderer = ImageRenderer(content: view)
            renderer.scale = scale
            // Redrawn in plain 8-bit sRGB: app icons make the renderer answer in deep
            // colour, and such a PNG weighs five times more for the same picture.
            guard let deep = renderer.cgImage,
                  let ctx = CGContext(data: nil, width: deep.width, height: deep.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(deep, in: CGRect(x: 0, y: 0, width: deep.width, height: deep.height))
            guard let cg = ctx.makeImage() else { return false }
            // A full scene is a photograph-like picture: JPEG keeps it five times lighter.
            let jpeg = name.hasSuffix(".jpg")
            let data = NSBitmapImageRep(cgImage: cg).representation(
                using: jpeg ? .jpeg : .png, properties: jpeg ? [.compressionFactor: 0.9] : [:])
            guard let data else { return false }
            return (try? data.write(to: dir.appendingPathComponent(name))) != nil
        }

        // A screen without a notch, narrow enough to stay readable in a web page.
        let geo = BarGeometry(width: 1120, height: 33, leftWidth: 560, rightWidth: 560, scale: 2, displayID: 1)
        let sceneHeight: CGFloat = 570
        let wallpaperRenderer = ImageRenderer(content: DemoWallpaper().frame(width: geo.width, height: sceneHeight))
        wallpaperRenderer.scale = geo.scale
        guard let wallpaper = wallpaperRenderer.cgImage else { return false }
        let backdrop = Backdrop()
        backdrop.loadDemo(wallpaper: wallpaper, barHeight: geo.height, scale: geo.scale)

        // The bar over a desktop, with the processor menu open under its figure.
        openDetail = .cpu
        let scene = ZStack(alignment: .topLeading) {
            Image(decorative: wallpaper, scale: geo.scale)
            rootView(geo: geo, backdrop: backdrop, snapshot: true)
            detailContent(.cpu, snapshot: true)
                .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
                .offset(x: Self.demoMenuX, y: geo.height + 6)
        }
        .frame(width: geo.width, height: sceneHeight, alignment: .topLeading)
        var ok = write(scene, as: "apercu.jpg")
        openDetail = nil

        // The bar over a fullscreen app: plain black, no capsules.
        let black = Backdrop()
        black.blackout = true
        ok = write(rootView(geo: geo, backdrop: black, snapshot: true), as: "plein-ecran.png") && ok

        // Each menu on its own, on a transparent background.
        for (kind, name) in [(DetailKind.network, "menu-reseau"), (.cpu, "menu-processeur"),
                             (.memory, "menu-memoire"), (.calendar, "menu-calendrier")] {
            let menu = detailContent(kind, snapshot: true)
                .shadow(color: .black.opacity(0.30), radius: 14, y: 8)
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, 32)
            ok = write(menu, as: name + ".png") && ok
        }
        return ok
    }

    /// Where the menu of the README scene hangs: under the processor figure of the sample bar.
    private static let demoMenuX: CGFloat = 592

    /// Renders the bar to a PNG with live data, to check the design without a screen capture.
    @MainActor
    func snapshot(to path: String, fullscreen: Bool = false) -> Bool {
        guard let screen = NSScreen.main else { return false }
        theme.reloadIfNeeded(force: true)
        spaces.refreshSync()
        stats.start()
        RunLoop.main.run(until: Date().addingTimeInterval(1.0))
        stats.sample()
        let height = screen.menuBarHeight
        let backdrop = Backdrop()
        backdrop.update(screen: screen, barHeight: height, sync: true)
        backdrop.blackout = fullscreen
        let renderer = ImageRenderer(content: rootView(geo: screen.barGeometry(height: height), backdrop: backdrop, snapshot: true))
        renderer.scale = screen.backingScaleFactor
        guard let cg = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return false }
        return (try? png.write(to: URL(fileURLWithPath: path))) != nil
    }
}

// MARK: - Entry point

let app = NSApplication.shared
let controller = AppController()
let args = CommandLine.arguments

// The images of the README, from sample data: --readme-images <folder>
if let i = args.firstIndex(of: "--readme-images"), args.indices.contains(i + 1) {
    let ok = MainActor.assumeIsolated { controller.writeReadmeImages(to: args[i + 1]) }
    exit(ok ? 0 : 1)
}

// The logo, for the app icon and the README: --icon <png> [pixels]
if let i = args.firstIndex(of: "--icon"), args.indices.contains(i + 1) {
    let size = args.indices.contains(i + 2) ? CGFloat(Double(args[i + 2]) ?? 1024) : 1024
    let ok = MainActor.assumeIsolated { IconView.write(to: args[i + 1], size: size) }
    exit(ok ? 0 : 1)
}

if let i = args.firstIndex(of: "--snapshot-detail"), args.indices.contains(i + 2), let kind = DetailKind(rawValue: args[i + 1]) {
    let ok = MainActor.assumeIsolated { controller.snapshot(detail: kind, to: args[i + 2]) }
    exit(ok ? 0 : 1)
}

if let i = args.firstIndex(of: "--snapshot"), args.indices.contains(i + 1) {
    let ok = MainActor.assumeIsolated { controller.snapshot(to: args[i + 1], fullscreen: args.contains("--fullscreen")) }
    exit(ok ? 0 : 1)
}

if args.contains("--info") {
    for s in NSScreen.screens {
        print("screen \(s.displayID) frame=\(s.frame) visible=\(s.visibleFrame) safeTop=\(s.safeAreaInsets.top)",
              "menuBar=\(s.menuBarHeight) geo=\(s.barGeometry(height: s.menuBarHeight))")
    }
    for d in WindowServer.displays() ?? [] {
        print("display \(d.uuid) current=\(d.current) fullscreen=\(d.fullscreen) desktops=\(d.desktops)")
    }
    exit(0)
}

// One instance only: a second launch (login item + manual run) exits quietly.
let lock = open(NSTemporaryDirectory() + "ilots.lock", O_CREAT | O_RDWR, 0o600)
if lock < 0 || flock(lock, LOCK_EX | LOCK_NB) != 0 { exit(0) }

app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()
