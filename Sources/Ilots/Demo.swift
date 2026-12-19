import SwiftUI

/// Sample data for the images of the README. With it, the offline renders show a
/// made-up Mac instead of the one they are generated on: no real app list, network
/// address or calendar ends up in a public picture.
enum Demo {
    /// True while the README images are being rendered.
    static var active = false

    struct App {
        let pid: Int32
        let name: String
        let bundleID: String

        var path: String? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)?.path }
    }

    // Apps every Mac has. The process ids are made up, and negative so they match nothing real.
    static let safari = App(pid: -1, name: "Safari", bundleID: "com.apple.Safari")
    static let mail = App(pid: -2, name: "Mail", bundleID: "com.apple.mail")
    static let calendar = App(pid: -3, name: french ? "Calendrier" : "Calendar", bundleID: "com.apple.iCal")
    static let terminal = App(pid: -4, name: "Terminal", bundleID: "com.apple.Terminal")
    static let notes = App(pid: -5, name: "Notes", bundleID: "com.apple.Notes")
    static let music = App(pid: -6, name: french ? "Musique" : "Music", bundleID: "com.apple.Music")
    static let photos = App(pid: -7, name: "Photos", bundleID: "com.apple.Photos")
    static let maps = App(pid: -8, name: french ? "Plans" : "Maps", bundleID: "com.apple.Maps")

    /// Desktops and the apps open on each; the second one is on screen.
    static let desktops: [[App]] = [[safari, mail, calendar], [terminal, notes], [music, photos], [maps]]
    static let currentDesktop = 2
    static let frontApp = notes

    /// A smooth, repeatable curve between 0 and 1 for the graphs.
    static func wave(_ i: Int, speed: Double, phase: Double = 0) -> Double {
        let x = Double(i) * speed + phase
        return min(1, max(0, 0.5 + 0.32 * sin(x) + 0.18 * sin(x * 2.7 + 1.3)))
    }
}

/// A made-up wallpaper for the scene of the README: dusk colours, close to the default palette.
struct DemoWallpaper: View {
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            // Plain gradients, no blur: a blurred shape comes out in visible bands.
            ZStack {
                LinearGradient(colors: [Color(argb: 0xff18203a), Color(argb: 0xff34264f)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                glow(0xff4f78d8, x: 0.14, y: 0.10, radius: w * 0.55)
                glow(0xffa56fc4, x: 0.82, y: 0.30, radius: w * 0.48)
                glow(0xffef9d8f, x: 0.50, y: 1.10, radius: w * 0.44)
            }
            .frame(width: w, height: h)
        }
    }

    /// A soft disc of colour that fades out, centred at a fraction of the picture.
    private func glow(_ argb: UInt32, x: CGFloat, y: CGFloat, radius: CGFloat) -> some View {
        let color = Color(argb: argb)
        return RadialGradient(colors: [color.opacity(0.85), color.opacity(0.45), color.opacity(0.12), color.opacity(0)],
                              center: UnitPoint(x: x, y: y), startRadius: 0, endRadius: radius)
    }
}
