import AppKit
import SwiftUI

struct BarGeometry: Equatable {
    var width: CGFloat
    var height: CGFloat
    var leftWidth: CGFloat   // usable width left of the notch
    var rightWidth: CGFloat  // usable width right of the notch
    var scale: CGFloat
    var displayID: UInt32

    var islandHeight: CGFloat { min(28, height - 6) }
    var innerHeight: CGFloat { islandHeight - 6 }

    static let margin: CGFloat = 10   // matches yabai's window padding
    static let gap: CGFloat = 6
    static let notchGap: CGFloat = 8
}

private struct GeometryKey: EnvironmentKey {
    static let defaultValue = BarGeometry(width: 1470, height: 37, leftWidth: 640, rightWidth: 640, scale: 2, displayID: 0)
}
private struct SnapshotKey: EnvironmentKey { static let defaultValue = false }
private struct HomeSpaceKey: EnvironmentKey { static let defaultValue: UInt64? = nil }

extension EnvironmentValues {
    var bar: BarGeometry {
        get { self[GeometryKey.self] }
        set { self[GeometryKey.self] = newValue }
    }
    /// The space this bar is attached to. Such a bar is only ever seen on that space,
    /// so it marks it as the current one: nothing has to change while spaces slide.
    var homeSpace: UInt64? {
        get { self[HomeSpaceKey.self] }
        set { self[HomeSpaceKey.self] = newValue }
    }
    /// True when rendering to a PNG: AppKit-backed views cannot be drawn there.
    var isSnapshot: Bool {
        get { self[SnapshotKey.self] }
        set { self[SnapshotKey.self] = newValue }
    }
}

let french = Locale.current.language.languageCode?.identifier == "fr"

// MARK: - Bar

struct BarView: View {
    let geo: BarGeometry
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var backdrop: Backdrop

    var body: some View {
        ZStack {
            if backdrop.blackout {
                Color.black
            } else if let img = backdrop.sharp {
                Image(decorative: img, scale: geo.scale).resizable()
            } else {
                theme.palette.bg
            }
            if theme.style == .single {
                IslandBackground()
                    .frame(height: geo.islandHeight)
                    .padding(.horizontal, BarGeometry.margin)
            }
            HStack(spacing: 0) {
                HStack(spacing: BarGeometry.gap) {
                    AppleIsland()
                    SpacesIsland()
                    FrontAppIsland()
                }
                .frame(width: max(0, geo.leftWidth - BarGeometry.margin - BarGeometry.notchGap), alignment: .leading)
                Spacer(minLength: 0)
                HStack(spacing: BarGeometry.gap) {
                    StatsIsland()
                    StatusIsland()
                    ClockIsland()
                }
                .frame(width: max(0, geo.rightWidth - BarGeometry.margin - BarGeometry.notchGap), alignment: .trailing)
            }
            .padding(.horizontal, BarGeometry.margin)
        }
        .frame(width: geo.width, height: geo.height)
        .coordinateSpace(name: "bar")
        .environment(\.bar, geo)
        .foregroundStyle(theme.palette.fg)
        .font(.system(size: 12.5, weight: .medium))
    }
}

// MARK: - Building blocks

/// Frosted capsule: blurred wallpaper, a tint of the theme surface, a hairline edge.
/// Over a fullscreen app the bar is plain black and the capsules are left out: the
/// content sits directly on the black.
struct IslandBackground: View {
    @EnvironmentObject private var backdrop: Backdrop

    var body: some View {
        if !backdrop.blackout { FrostedCapsule() }
    }
}

private struct FrostedCapsule: View {
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var backdrop: Backdrop
    @Environment(\.bar) private var geo

    var body: some View {
        let shape = Capsule(style: .continuous)
        let frosted = backdrop.blurred != nil
        ZStack {
            GeometryReader { g in
                if frosted, let img = backdrop.blurred {
                    let f = g.frame(in: .named("bar"))
                    Image(decorative: img, scale: geo.scale)
                        .resizable()
                        .frame(width: geo.width, height: geo.height)
                        .offset(x: -f.minX, y: -f.minY)
                }
            }
            theme.palette.surface.opacity(frosted ? 0.58 : 1)
            LinearGradient(colors: [.white.opacity(0.07), .clear], startPoint: .top, endPoint: .bottom)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(
            LinearGradient(colors: [.white.opacity(0.20), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom),
            lineWidth: 1))
        .shadow(color: .black.opacity(0.30), radius: 4, y: 1.5)
    }
}

struct Island<Content: View>: View {
    var padding: CGFloat = 3
    @ViewBuilder var content: () -> Content
    @EnvironmentObject private var theme: ThemeStore
    @Environment(\.bar) private var geo

    var body: some View {
        HStack(spacing: 0, content: content)
            .padding(.horizontal, padding)
            .frame(height: geo.islandHeight)
            .background { if theme.style == .islands { IslandBackground() } }
            .fixedSize()
    }
}

/// A clickable region inside an island, with a hover highlight.
struct Segment<Content: View>: View {
    var tooltip: String?
    /// Stays highlighted, like a menu bar item whose menu is open.
    var active = false
    var onDown: (() -> Void)?
    var action: () -> Void
    @ViewBuilder var content: () -> Content
    @State private var hover = false
    @Environment(\.bar) private var geo
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        HStack(spacing: 5, content: content)
            .padding(.horizontal, 8)
            .frame(height: geo.innerHeight)
            .background(Capsule(style: .continuous).fill(.white.opacity(active ? 0.16 : hover ? 0.11 : 0)))
            .overlay {
                if !isSnapshot { MouseArea(onHover: { hover = $0 }, onDown: onDown, onClick: action, tooltip: tooltip) }
            }
            .animation(.easeOut(duration: 0.12), value: hover)
            .animation(.easeOut(duration: 0.12), value: active)
    }
}

/// Text that keeps the width of `template`, so changing digits never shift the layout.
/// The digits change without a rolling transition on purpose: animating them every two
/// seconds made SwiftUI redraw the bar in software and cost about 8 % of a core.
struct SteadyText: View {
    let text: String
    let template: String
    var alignment: Alignment = .trailing

    var body: some View {
        Text(template).hidden().overlay(alignment: alignment) {
            Text(text).fixedSize()
        }
        .monospacedDigit()
    }
}

// MARK: - Left

struct AppleIsland: View {
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var app: AppController
    @Environment(\.bar) private var geo
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hover = false

    var body: some View {
        Island(padding: 0) {
            Image(systemName: "apple.logo")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(theme.palette.accent)
                .offset(y: -0.5)
                .frame(width: geo.islandHeight + 4, height: geo.islandHeight)
                .background(Capsule(style: .continuous).fill(.white.opacity(hover ? 0.11 : 0)).padding(3))
                .overlay {
                    if !isSnapshot {
                        MouseArea(onHover: { hover = $0 },
                                  onClick: { app.peekMenuBar() },
                                  onRightClick: { event, view in
                                      popUpMenu([
                                          (french ? "Afficher la barre des menus macOS" : "Show macOS menu bar", { app.peekMenuBar() }),
                                          (french ? "Recharger le thème" : "Reload theme", { app.reload() }),
                                          nil,
                                          (french ? "Quitter Îlots" : "Quit Îlots", { NSApp.terminate(nil) }),
                                      ], event: event, view: view)
                                  },
                                  tooltip: french ? "Afficher la barre des menus macOS" : "Show macOS menu bar")
                    }
                }
                .animation(.easeOut(duration: 0.12), value: hover)
        }
    }
}

struct SpacesIsland: View {
    @EnvironmentObject private var store: SpacesStore
    @Environment(\.bar) private var geo
    @Environment(\.homeSpace) private var home
    @Namespace private var ns

    var body: some View {
        let spaces = store.spaces(for: geo.displayID)
        // A space that has just been created is not in yabai's list yet.
        let known = home.map { h in spaces.contains { $0.sid == h } } ?? false
        if !spaces.isEmpty {
            Island {
                HStack(spacing: 2) {
                    ForEach(spaces) { space in
                        SpaceCell(space: space, current: known ? space.sid == home : space.visible, ns: ns)
                    }
                }
            }
            .animation(.snappy(duration: 0.28), value: spaces)
        }
    }
}

struct SpaceCell: View {
    let space: SpaceInfo
    let current: Bool
    let ns: Namespace.ID
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var store: SpacesStore
    @Environment(\.bar) private var geo
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hover = false

    private static let maxIcons = 5

    var body: some View {
        let p = theme.palette
        let onScroll: (CGFloat) -> Void = { store.cycle(by: $0 > 0 ? -1 : 1, displayID: geo.displayID) }
        HStack(spacing: 4) {
            if space.apps.isEmpty {
                Circle()
                    .fill(current ? p.accent : p.muted.opacity(hover ? 0.9 : 0.45))
                    .frame(width: 5, height: 5)
                    .frame(width: 12)
            } else {
                ForEach(space.apps.prefix(Self.maxIcons)) { app in
                    AppIcon(app: app, lit: current || hover, onScroll: onScroll)
                }
                if space.apps.count > Self.maxIcons {
                    Text("+\(space.apps.count - Self.maxIcons)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(p.muted)
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: geo.innerHeight)
        .background {
            let pill = Capsule(style: .continuous)
            if current {
                pill.fill(p.accent.opacity(0.26))
                    .overlay(pill.strokeBorder(p.accent.opacity(0.60), lineWidth: 1))
                    .matchedGeometryEffect(id: "active", in: ns)
            } else {
                pill.fill(.white.opacity(hover ? 0.11 : 0))
            }
        }
        // Behind the icons, so each icon keeps its own click target.
        .background {
            if !isSnapshot {
                MouseArea(onHover: { hover = $0 }, onClick: { store.focus(space) }, onScroll: onScroll,
                          tooltip: (french ? "Bureau " : "Desktop ") + "\(space.index)")
            }
        }
        .animation(.easeOut(duration: 0.12), value: hover)
    }
}

struct AppIcon: View {
    let app: SpaceApp
    let lit: Bool
    let onScroll: (CGFloat) -> Void
    @EnvironmentObject private var store: SpacesStore
    @Environment(\.isSnapshot) private var isSnapshot
    @State private var hover = false

    var body: some View {
        Image(nsImage: AppIcons.icon(pid: app.pid))
            .resizable()
            .interpolation(.high)
            .frame(width: 18, height: 18)
            .saturation(lit ? 1 : 0.7)
            .opacity(lit ? 1 : 0.7)
            .scaleEffect(hover ? 1.18 : 1)
            .overlay {
                if !isSnapshot {
                    MouseArea(onHover: { hover = $0 }, onClick: { store.focus(app) }, onScroll: onScroll, tooltip: app.name)
                }
            }
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: hover)
    }
}

struct FrontAppIsland: View {
    @EnvironmentObject private var front: FrontAppStore
    @EnvironmentObject private var app: AppController
    @EnvironmentObject private var store: SpacesStore
    @Environment(\.homeSpace) private var home

    /// On the bar of a desktop that is not on screen: the app that will be in front
    /// there, so the name is already right while that desktop slides in.
    private var name: String {
        guard let home, !app.currentSpaces.contains(home) else { return front.name }
        return app.frontBySpace[home]
            ?? store.spaces.first { $0.sid == home }?.apps.first?.name
            ?? "Finder"
    }

    var body: some View {
        let name = name
        if !name.isEmpty {
            Island {
                Segment(tooltip: french ? "Afficher les menus de l’app" : "Show app menus", action: { app.peekMenuBar() }) {
                    Text(name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .animation(.snappy(duration: 0.2), value: name)
        }
    }
}

// MARK: - Right

struct StatsIsland: View {
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var app: AppController

    var body: some View {
        let p = theme.palette
        Island {
            Segment(tooltip: french ? "Débit réseau" : "Network throughput", active: app.openDetail == .network,
                    action: { app.toggleDetail(.network) }) {
                VStack(alignment: .leading, spacing: 0.5) {
                    rate("arrow.up", stats.up, p.tertiary)
                    rate("arrow.down", stats.down, p.accent)
                }
            }
            Segment(tooltip: french ? "Processeur" : "CPU", active: app.openDetail == .cpu,
                    action: { app.toggleDetail(.cpu) }) {
                Image(systemName: "cpu")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.muted)
                let percent = Int((stats.cpu * 100).rounded())
                // Room for two digits; the third only when it is there.
                SteadyText(text: "\(percent)%", template: percent >= 100 ? "100%" : "00%")
                    .fontWeight(.semibold)
                    .foregroundStyle(stats.cpu > 0.85 ? p.crit : stats.cpu > 0.6 ? p.warn : p.fg)
            }
            Segment(tooltip: french ? "Mémoire utilisée" : "Memory used", active: app.openDetail == .memory,
                    action: { app.toggleDetail(.memory) }) {
                let load = stats.memUsed / stats.memTotal
                Image(systemName: "memorychip")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.muted)
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    SteadyText(text: (stats.memUsed / 1_073_741_824).formatted(.number.precision(.fractionLength(1))),
                               template: stats.memTotal > 100 * 1_073_741_824 ? "000,0" : "00,0")
                        .fontWeight(.semibold)
                        .foregroundStyle(load > 0.9 ? p.crit : load > 0.75 ? p.warn : p.fg)
                    Text(french ? "Go" : "GB")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(p.muted)
                }
            }
        }
    }

    private func rate(_ symbol: String, _ bps: Double, _ color: Color) -> some View {
        let active = bps >= 1000
        return HStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.system(size: 7, weight: .black))
                .foregroundStyle(active ? color : theme.palette.muted.opacity(0.45))
            SteadyText(text: Self.format(bps), template: french ? "999 ko/s" : "999 KB/s")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(active ? theme.palette.fg : theme.palette.muted.opacity(0.6))
        }
        .frame(height: 10)
    }

    static func format(_ bps: Double) -> String {
        let k = bps / 1000
        if k < 1 { return french ? "0 ko/s" : "0 KB/s" }
        if k < 999.5 { return "\(Int(k.rounded())) " + (french ? "ko/s" : "KB/s") }
        let m = k / 1000
        let n = m < 10 ? m.formatted(.number.precision(.fractionLength(1))) : "\(Int(m.rounded()))"
        return n + " " + (french ? "Mo/s" : "MB/s")
    }
}

struct StatusIsland: View {
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var app: AppController
    /// Whether a system popup was open when the mouse went down: that same click
    /// already closes it, so it must not be opened again on mouse up.
    @State private var wasOpen = false

    private func open(_ menu: SystemMenu, fallback: String) {
        if wasOpen { wasOpen = false } else { app.openSystemMenu(menu, fallback: fallback) }
    }

    var body: some View {
        let p = theme.palette
        let noteDown = { wasOpen = SystemMenus.popupIsOpen() }
        Island {
            Segment(tooltip: linkLabel, onDown: noteDown,
                    action: { open(.wifi, fallback: "x-apple.systempreferences:com.apple.wifi-settings-extension") }) {
                Image(systemName: linkSymbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(stats.link == .offline ? p.crit : p.fg)
                    .frame(width: 18)
            }
            if let b = stats.battery {
                Segment(tooltip: batteryLabel(b), onDown: noteDown,
                        action: { open(.controlCenter, fallback: "x-apple.systempreferences:com.apple.Battery-Settings.extension") }) {
                    BatteryGlyph(info: b)
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: stats.battery)
    }

    private var linkSymbol: String {
        switch stats.link {
        case .offline: return "wifi.slash"
        case .wired: return "cable.connector"
        default: return "wifi"
        }
    }

    private var linkLabel: String {
        switch stats.link {
        case .offline: return french ? "Hors ligne" : "Offline"
        case .wired: return "Ethernet"
        case .wifi: return "Wi-Fi"
        case .other: return french ? "Connecté" : "Connected"
        }
    }

    private func batteryLabel(_ b: BatteryInfo) -> String {
        var s = (french ? "Batterie " : "Battery ") + "\(b.level) %"
        if let m = b.minutesLeft {
            let t = "\(m / 60) h " + String(format: "%02d", m % 60)
            if b.charging { s += french ? ", pleine dans \(t)" : ", full in \(t)" }
            else { s += french ? ", \(t) restantes" : ", \(t) left" }
        } else if b.plugged {
            s += french ? ", sur secteur" : ", on power"
        }
        return s
    }
}

/// Battery with the percentage inside the body instead of beside it.
struct BatteryGlyph: View {
    let info: BatteryInfo
    @EnvironmentObject private var theme: ThemeStore

    var body: some View {
        let p = theme.palette
        let fill: Color = info.plugged ? p.ok : info.level <= 10 ? p.crit : info.level <= 20 ? p.warn : p.fg
        let shell = RoundedRectangle(cornerRadius: 4.5, style: .continuous)
        let width: CGFloat = info.charging ? 34 : 28
        let label = HStack(spacing: 0.5) {
            if info.charging {
                Image(systemName: "bolt.fill").font(.system(size: 7.5, weight: .bold))
            }
            Text("\(info.level)").font(.system(size: 10.5, weight: .heavy, design: .rounded)).monospacedDigit()
        }
        .frame(width: width, height: 15)

        HStack(spacing: 1.5) {
            ZStack(alignment: .leading) {
                shell.fill(p.fg.opacity(0.20))
                // Digits are drawn twice: light over the empty part, dark over the filled part.
                label.foregroundStyle(p.fg)
                ZStack(alignment: .leading) {
                    fill
                    label.foregroundStyle(p.bg)
                }
                .frame(width: width, height: 15)
                .mask(alignment: .leading) {
                    Rectangle().frame(width: width * CGFloat(max(0, min(100, info.level))) / 100)
                }
            }
            .frame(width: width, height: 15)
            .clipShape(shell)
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(p.fg.opacity(info.level >= 100 ? 0.9 : 0.35))
                .frame(width: 2, height: 5.5)
        }
    }
}

struct ClockIsland: View {
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var app: AppController

    var body: some View {
        Island {
            TimelineView(.everyMinute) { ctx in
                Segment(tooltip: ctx.date.formatted(date: .complete, time: .omitted), active: app.openDetail == .calendar,
                        action: { app.toggleDetail(.calendar) }) {
                    Text(ctx.date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                        .foregroundStyle(theme.palette.muted)
                    Text(ctx.date.formatted(.dateTime.hour().minute()))
                        .fontWeight(.bold)
                        .monospacedDigit()
                }
            }
        }
    }
}

enum Launch {
    static func app(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    static func url(_ string: String) {
        if let url = URL(string: string) { NSWorkspace.shared.open(url) }
    }
}
