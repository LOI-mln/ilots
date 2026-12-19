import AppKit
import ApplicationServices
import notify

/// One line per click in the agent's log (/tmp/ilots.err.log), to see what a click did.
func log(_ message: String) {
    FileHandle.standardError.write(Data("\(Date().formatted(date: .omitted, time: .standard)) \(message)\n".utf8))
}

enum Shell {
    static func find(_ name: String) -> String? {
        for dir in ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"] {
            let p = dir + "/" + name
            if FileManager.default.isExecutableFile(atPath: p) { return p }
        }
        return nil
    }

    @discardableResult
    static func run(_ path: String, _ args: [String]) -> (status: Int32, out: Data) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return (-1, Data()) }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, data)
    }
}

struct SpaceApp: Identifiable, Equatable {
    let pid: Int32
    let name: String
    let windowID: Int
    var id: Int32 { pid }
}

struct SpaceInfo: Identifiable, Equatable {
    let index: Int
    /// The window server's id of the space, stable when macOS reorders spaces.
    let sid: UInt64
    let displayID: UInt32
    let visible: Bool
    let fullscreen: Bool
    let apps: [SpaceApp]
    var id: Int { index }
}

private struct YSpace: Decodable {
    let id: UInt64
    let index: Int
    let display: Int
    let visible: Bool
    let fullscreen: Bool
    enum CodingKeys: String, CodingKey {
        case id, index, display
        case visible = "is-visible"
        case fullscreen = "is-native-fullscreen"
    }
}

private struct YWindow: Decodable {
    let id: Int
    let pid: Int32
    let app: String
    let space: Int
    let minimized: Bool
    let hidden: Bool
    let sticky: Bool
    enum CodingKeys: String, CodingKey {
        case id, pid, app, space
        case minimized = "is-minimized"
        case hidden = "is-hidden"
        case sticky = "is-sticky"
    }
}

private struct YDisplay: Decodable {
    let id: UInt32
    let index: Int
}

/// Spaces and their windows, read from yabai.
final class SpacesStore: ObservableObject {
    @Published private(set) var spaces: [SpaceInfo] = []

    static let notifyName = "local.ilots.refresh"
    private static let events = [
        "space_changed", "space_created", "space_destroyed", "display_changed",
        "window_created", "window_destroyed", "window_minimized", "window_deminimized",
        "application_launched", "application_terminated", "application_hidden", "application_visible",
    ]

    private let yabai = Shell.find("yabai")
    private let queue = DispatchQueue(label: "ilots.yabai")
    private var busy = false
    private var again = false
    private var token: Int32 = 0
    private var lastScroll = Date.distantPast

    func start() {
        notify_register_dispatch(Self.notifyName, &token, .main) { [weak self] _ in self?.refresh() }
        registerSignals()
        refresh()
    }

    /// yabai forgets signals when it restarts, so this is re-run periodically.
    /// Labels make it idempotent.
    func registerSignals() {
        guard let yabai else { return }
        queue.async {
            for e in Self.events {
                Shell.run(yabai, ["-m", "signal", "--add", "event=\(e)", "label=ilots_\(e)",
                                  "action=/usr/bin/notifyutil -p \(Self.notifyName)"])
            }
        }
    }

    func removeSignals() {
        guard let yabai else { return }
        for e in Self.events { Shell.run(yabai, ["-m", "signal", "--remove", "ilots_\(e)"]) }
    }

    func refresh() {
        if busy { again = true; return }
        busy = true
        queue.async {
            let result = self.query()
            DispatchQueue.main.async {
                self.busy = false
                if let result, result != self.spaces { self.spaces = result }
                if self.again { self.again = false; self.refresh() }
            }
        }
    }

    func refreshSync() {
        if let r = query() { spaces = r }
    }

    private func query() -> [SpaceInfo]? {
        guard let yabai else { return nil }
        let dec = JSONDecoder()
        guard let ys = try? dec.decode([YSpace].self, from: Shell.run(yabai, ["-m", "query", "--spaces"]).out),
              let yw = try? dec.decode([YWindow].self, from: Shell.run(yabai, ["-m", "query", "--windows"]).out)
        else { return nil }
        let yd = (try? dec.decode([YDisplay].self, from: Shell.run(yabai, ["-m", "query", "--displays"]).out)) ?? []
        let displayIDs = Dictionary(yd.map { ($0.index, $0.id) }, uniquingKeysWith: { a, _ in a })
        let me = ProcessInfo.processInfo.processIdentifier

        var bySpace: [Int: [YWindow]] = [:]
        for w in yw where !w.sticky && !w.minimized && !w.hidden && w.pid != me {
            bySpace[w.space, default: []].append(w)
        }
        return ys.sorted { $0.index < $1.index }.map { s in
            var seen = Set<Int32>()
            let apps = (bySpace[s.index] ?? []).sorted { $0.id < $1.id }.compactMap { w -> SpaceApp? in
                seen.insert(w.pid).inserted ? SpaceApp(pid: w.pid, name: w.app, windowID: w.id) : nil
            }
            return SpaceInfo(index: s.index, sid: s.id, displayID: displayIDs[s.display] ?? 0,
                             visible: s.visible, fullscreen: s.fullscreen, apps: apps)
        }
    }

    /// Sample desktops for the README images.
    func loadDemo(displayID: UInt32) {
        spaces = Demo.desktops.enumerated().map { i, apps in
            for app in apps { AppIcons.preload(pid: app.pid, path: app.path) }
            return SpaceInfo(index: i + 1, sid: UInt64(i + 1), displayID: displayID,
                             visible: i + 1 == Demo.currentDesktop, fullscreen: false,
                             apps: apps.map { SpaceApp(pid: $0.pid, name: $0.name, windowID: Int($0.pid)) })
        }
    }

    func spaces(for displayID: UInt32) -> [SpaceInfo] {
        let mine = spaces.filter { $0.displayID == displayID }
        return mine.isEmpty ? spaces : mine
    }

    // MARK: Actions

    func focus(_ space: SpaceInfo) {
        guard !space.visible, let yabai else { return }
        let all = spaces
        queue.async {
            // Works when yabai's scripting addition is loaded (SIP off).
            if Shell.run(yabai, ["-m", "space", "--focus", "\(space.index)"]).status == 0 {
                return log("bureau \(space.index): yabai space --focus")
            }
            // Otherwise focusing a window makes macOS switch to its space.
            for app in space.apps where Shell.run(yabai, ["-m", "window", "--focus", "\(app.windowID)"]).status == 0 {
                return log("bureau \(space.index): via la fenêtre de \(app.name)")
            }
            DispatchQueue.main.async {
                if let app = space.apps.first, Self.activate(app) {
                    log("bureau \(space.index): via l'activation de \(app.name)")
                    self.ensureOnScreen(space)
                } else {
                    // Empty space: only the Mission Control shortcut can reach it.
                    log("bureau \(space.index): raccourci Mission Control (accessibilité: \(AXIsProcessTrusted()))")
                    Keys.switchTo(space, among: all)
                }
            }
        }
    }

    func focus(_ app: SpaceApp) {
        guard let yabai else { return }
        queue.async {
            if Shell.run(yabai, ["-m", "window", "--focus", "\(app.windowID)"]).status == 0 {
                return log("\(app.name): fenêtre \(app.windowID)")
            }
            // yabai has no handle on some windows (native fullscreen ones in particular).
            DispatchQueue.main.async {
                log("\(app.name): activation de l'app (\(Self.activate(app)))")
                if let space = self.spaces.first(where: { $0.apps.contains { $0.windowID == app.windowID } }) {
                    self.ensureOnScreen(space)
                }
            }
        }
    }

    /// Activating an app does not change space when one of its windows is already here,
    /// which is always the case while it plays a picture-in-picture video (that window
    /// floats on every space). The Mission Control shortcut then does the switch.
    private func ensureOnScreen(_ space: SpaceInfo) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            let current = Set((WindowServer.displays() ?? []).map(\.current))
            guard !current.isEmpty, !current.contains(space.sid) else { return }
            log("bureau \(space.index): l'activation n'a pas changé de bureau, raccourci Mission Control")
            Keys.switchTo(space, among: self.spaces)
        }
    }

    /// Same as clicking the app in the Dock: macOS switches to the space holding its windows.
    private static func activate(_ app: SpaceApp) -> Bool {
        guard let url = NSRunningApplication(processIdentifier: app.pid)?.bundleURL else { return false }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    /// Scroll over the spaces island: step to the neighbouring space.
    func cycle(by step: Int, displayID: UInt32) {
        guard Date().timeIntervalSince(lastScroll) > 0.4 else { return }
        let list = spaces(for: displayID)
        guard let i = list.firstIndex(where: \.visible), list.indices.contains(i + step) else { return }
        lastScroll = Date()
        focus(list[i + step])
    }
}

/// Synthetic Mission Control shortcuts, only used for spaces yabai cannot reach.
enum Keys {
    // Physical top-row digit keys 1…9, layout independent (works on AZERTY).
    private static let digits: [CGKeyCode] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    static func switchTo(_ target: SpaceInfo, among all: [SpaceInfo]) {
        guard AXIsProcessTrusted() else {
            let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(opts)
            return
        }
        // "Switch to Desktop N" skips fullscreen spaces, yabai's index does not.
        let desktop = all.filter { !$0.fullscreen && $0.index <= target.index }.count
        if !target.fullscreen, (1...9).contains(desktop) {
            press(digits[desktop - 1])
            return
        }
        let onDisplay = all.filter { $0.displayID == target.displayID }
        guard let current = onDisplay.first(where: \.visible) else { return }
        let steps = target.index - current.index
        for i in 0..<abs(steps) {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.25) {
                press(steps < 0 ? 123 : 124)
            }
        }
    }

    private static func press(_ key: CGKeyCode) {
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: key, keyDown: down)
            e?.flags = .maskControl
            e?.post(tap: .cghidEventTap)
        }
    }
}

enum AppIcons {
    private static var cache: [Int32: NSImage] = [:]

    /// Gives a made-up process the icon of an app on disk, for the README images.
    static func preload(pid: Int32, path: String?) {
        if let path { cache[pid] = NSWorkspace.shared.icon(forFile: path) }
    }

    static func icon(pid: Int32) -> NSImage {
        if let hit = cache[pid] { return hit }
        let img = NSRunningApplication(processIdentifier: pid)?.icon
            ?? NSWorkspace.shared.icon(for: .application)
        if cache.count > 200 { cache.removeAll() }
        cache[pid] = img
        return img
    }
}

final class FrontAppStore: ObservableObject {
    @Published private(set) var name = NSWorkspace.shared.frontmostApplication?.localizedName ?? ""

    func loadDemo() { name = Demo.frontApp.name }

    func start() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            self?.name = app?.localizedName ?? ""
        }
    }
}
