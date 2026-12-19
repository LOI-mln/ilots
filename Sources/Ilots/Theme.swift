import SwiftUI

extension Color {
    /// 0xAARRGGBB, the format theme.sh writes into colors.lua.
    init(argb: UInt32, opaque: Bool = false) {
        let a = opaque ? 1.0 : Double((argb >> 24) & 0xff) / 255.0
        self.init(
            .sRGB,
            red: Double((argb >> 16) & 0xff) / 255.0,
            green: Double((argb >> 8) & 0xff) / 255.0,
            blue: Double(argb & 0xff) / 255.0,
            opacity: a
        )
    }
}

enum BarStyle: String {
    case islands  // one capsule per group
    case single   // one long floating capsule
}

struct Palette: Equatable {
    var bg = Color(argb: 0xff111318)
    var fg = Color(argb: 0xffe1e2e9)
    var accent = Color(argb: 0xffa8c8ff)
    var secondary = Color(argb: 0xffbdc7dc)
    var tertiary = Color(argb: 0xffdbbce1)
    var muted = Color(argb: 0xffc4c6cf)
    var surface = Color(argb: 0xff1d2024)

    // Status colours stay fixed: the generated palette has no reliable
    // green / amber / red, and these must mean the same thing on any wallpaper.
    let ok = Color(argb: 0xff8fd9a0)
    let warn = Color(argb: 0xffffc66d)
    let crit = Color(argb: 0xffff7b86)

    init() {}

    init(values v: [String: UInt32]) {
        func c(_ keys: String...) -> Color? {
            for k in keys { if let x = v[k] { return Color(argb: x, opaque: true) } }
            return nil
        }
        let d = Palette()
        bg = c("black", "bar.bg") ?? d.bg
        fg = c("white") ?? d.fg
        accent = c("text", "magenta", "blue") ?? d.accent
        secondary = c("cyan", "orange") ?? d.secondary
        tertiary = c("yellow") ?? d.tertiary
        muted = c("grey") ?? d.muted
        surface = c("popup.bg", "bg1") ?? d.surface
    }

    /// Reads `name = 0xAARRGGBB` pairs out of a sketchybar colors.lua,
    /// flattening one level of nesting (`bar = { bg = ... }` → "bar.bg").
    static func parse(lua text: String) -> [String: UInt32] {
        var out: [String: UInt32] = [:]
        var prefix = ""
        let value = try! NSRegularExpression(pattern: #"^\s*([A-Za-z_]\w*)\s*=\s*0x([0-9A-Fa-f]{8})\b"#)
        let table = try! NSRegularExpression(pattern: #"^\s*([A-Za-z_]\w*)\s*=\s*\{"#)
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = String(raw)
            let range = NSRange(line.startIndex..., in: line)
            if let m = value.firstMatch(in: line, range: range),
               let k = Range(m.range(at: 1), in: line), let h = Range(m.range(at: 2), in: line),
               let n = UInt32(line[h], radix: 16) {
                out[prefix + line[k]] = n
            } else if let m = table.firstMatch(in: line, range: range), let k = Range(m.range(at: 1), in: line) {
                prefix = line[k] + "."
            } else if line.trimmingCharacters(in: .whitespaces).hasPrefix("}") {
                prefix = ""
            }
        }
        return out
    }
}

final class ThemeStore: ObservableObject {
    @Published private(set) var palette = Palette()
    @Published private(set) var style: BarStyle = .islands
    /// Whether the bar follows into native fullscreen spaces ("fullscreen": false turns it off).
    @Published private(set) var fullscreenBar = true

    private let configURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/ilots/config.json")
    private var colorsURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/sketchybar/colors.lua")
    private var stamp = ""

    /// The default palette and style, whatever this Mac is set to, for the README images.
    func loadDemo() {
        palette = Palette()
        style = .islands
        fullscreenBar = true
    }

    private func mtime(_ url: URL) -> String {
        let d = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return d.map { String($0.timeIntervalSince1970) } ?? "-"
    }

    /// Returns true when something changed on disk and was reloaded.
    @discardableResult
    func reloadIfNeeded(force: Bool = false) -> Bool {
        let now = mtime(configURL) + "|" + mtime(colorsURL)
        guard force || now != stamp else { return false }

        var newStyle = BarStyle.islands
        var newFullscreen = true
        if let data = try? Data(contentsOf: configURL),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let s = json["style"] as? String, let parsed = BarStyle(rawValue: s) { newStyle = parsed }
            if let f = json["fullscreen"] as? Bool { newFullscreen = f }
            if let p = json["colors"] as? String {
                colorsURL = URL(fileURLWithPath: (p as NSString).expandingTildeInPath)
            }
        }
        var newPalette = Palette()
        if let text = try? String(contentsOf: colorsURL, encoding: .utf8) {
            newPalette = Palette(values: Palette.parse(lua: text))
        }
        stamp = mtime(configURL) + "|" + mtime(colorsURL)
        if newStyle != style { style = newStyle }
        if newFullscreen != fullscreenBar { fullscreenBar = newFullscreen }
        if newPalette != palette { palette = newPalette }
        return true
    }
}
