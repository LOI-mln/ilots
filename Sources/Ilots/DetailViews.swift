import AppKit
import SwiftUI

/// The menu that drops from a figure of the stats island: what Control Center would
/// show for it, instead of a trip to Activity Monitor.
struct DetailView: View {
    let kind: DetailKind
    @EnvironmentObject private var theme: ThemeStore
    @Environment(\.isSnapshot) private var isSnapshot

    static let width: CGFloat = 336
    static let radius: CGFloat = 22

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch kind {
            case .cpu: CPUDetailView()
            case .memory: MemoryDetailView()
            case .network: NetworkDetailView()
            case .calendar: CalendarDetailView()
            }
        }
        .padding(12)
        .frame(width: Self.width)
        .background {
            // The window itself blurs what is behind; this is the tint and the edge.
            let shape = RoundedRectangle(cornerRadius: Self.radius)
            ZStack {
                theme.palette.surface.opacity(isSnapshot ? 1 : 0.62)
                LinearGradient(colors: [.white.opacity(0.07), .clear], startPoint: .top, endPoint: .center)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.07)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1))
        }
        .foregroundStyle(theme.palette.fg)
        .font(.system(size: 12.5, weight: .medium))
    }
}

// MARK: - Formatting

enum Fmt {
    static func percent(_ fraction: Double) -> String {
        "\(Int((fraction * 100).rounded()))\u{00A0}%"
    }

    static func bytes(_ value: Double) -> String {
        let units = french ? ["o", "ko", "Mo", "Go", "To"] : ["B", "KB", "MB", "GB", "TB"]
        var v = max(0, value), i = 0
        while v >= 1000, i < units.count - 1 { v /= 1024; i += 1 }
        let digits = i >= 3 && v < 100 ? (v < 10 ? 2 : 1) : 0
        return v.formatted(.number.precision(.fractionLength(digits))) + "\u{00A0}" + units[i]
    }

    static func decimal(_ value: Double, _ digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }
}

// MARK: - Building blocks

private struct DetailHeader: View {
    let symbol: String
    let title: String
    let subtitle: String
    var value: String?
    var valueColor: Color?
    @EnvironmentObject private var theme: ThemeStore

    var body: some View {
        let p = theme.palette
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(p.accent)
                .frame(width: 32, height: 32)
                .background(Circle().fill(p.accent.opacity(0.20)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(subtitle).font(.system(size: 11, weight: .medium)).foregroundStyle(p.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            if let value {
                Text(value)
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(valueColor ?? p.fg)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 2)
    }
}

/// One module of the menu, like a Control Center tile.
private struct Tile<Content: View>: View {
    var title: String?
    var trailing: String?
    @ViewBuilder var content: () -> Content
    @EnvironmentObject private var theme: ThemeStore

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                HStack {
                    Text(title.uppercased())
                    Spacer()
                    if let trailing { Text(trailing).monospacedDigit() }
                }
                .font(.system(size: 9.5, weight: .semibold))
                .kerning(0.4)
                .foregroundStyle(theme.palette.muted)
            }
            content()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(.white.opacity(0.065)))
        .overlay(shape.strokeBorder(.white.opacity(0.05), lineWidth: 1))
    }
}

private struct KeyValue: View {
    let key: String
    let value: String
    var dot: Color?
    @EnvironmentObject private var theme: ThemeStore

    var body: some View {
        HStack(spacing: 6) {
            Text(key).foregroundStyle(theme.palette.muted)
            Spacer(minLength: 8)
            if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
            Text(value).monospacedDigit().lineLimit(1)
        }
        .font(.system(size: 12, weight: .medium))
        .frame(height: 18)
    }
}

/// History as a line, newest value on the right edge.
private struct Sparkline: View {
    let values: [Double]
    let ceiling: Double
    let color: Color
    var filled = true

    private func points(in size: CGSize) -> [CGPoint] {
        let step = size.width / CGFloat(StatsStore.historyLength - 1)
        let n = values.count
        return values.enumerated().map { i, v in
            let fraction = ceiling > 0 ? min(1, max(0, v / ceiling)) : 0
            return CGPoint(x: size.width - CGFloat(n - 1 - i) * step,
                           y: 1 + (size.height - 2) * (1 - fraction))
        }
    }

    var body: some View {
        GeometryReader { g in
            let pts = points(in: g.size)
            if pts.count > 1 {
                if filled {
                    Path { path in
                        path.move(to: CGPoint(x: pts[0].x, y: g.size.height))
                        pts.forEach { path.addLine(to: $0) }
                        path.addLine(to: CGPoint(x: pts[pts.count - 1].x, y: g.size.height))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [color.opacity(0.38), color.opacity(0.03)], startPoint: .top, endPoint: .bottom))
                }
                Path { path in
                    path.move(to: pts[0])
                    pts.dropFirst().forEach { path.addLine(to: $0) }
                }
                .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct GraphGrid: View {
    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { i in
                if i > 0 { Spacer(minLength: 0) }
                Rectangle().fill(.white.opacity(0.06)).frame(height: 1)
            }
        }
    }
}

/// A bar cut into coloured shares.
private struct ShareBar: View {
    let shares: [(value: Double, color: Color)]
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { g in
            let total = max(shares.reduce(0) { $0 + $1.value }, .leastNonzeroMagnitude)
            HStack(spacing: 1.5) {
                ForEach(Array(shares.enumerated()), id: \.offset) { _, share in
                    let w = max(0, g.size.width * CGFloat(share.value / total) - 1.5)
                    if w > 0.5 { Rectangle().fill(share.color).frame(width: w) }
                }
            }
            .frame(width: g.size.width, alignment: .leading)
        }
        .frame(height: height)
        .clipShape(Capsule(style: .continuous))
    }
}

private struct Legend: View {
    let color: Color
    let label: String
    let value: String
    @EnvironmentObject private var theme: ThemeStore

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 8, height: 8)
            Text(label).foregroundStyle(theme.palette.muted).lineLimit(1).minimumScaleFactor(0.85)
            Spacer(minLength: 2)
            Text(value).monospacedDigit().fixedSize()
        }
        .font(.system(size: 11, weight: .medium))
    }
}

private struct ProcessList: View {
    let rows: [ProcessRow]
    let value: (ProcessRow) -> String
    var second: ((ProcessRow) -> String)?
    @EnvironmentObject private var theme: ThemeStore

    var body: some View {
        VStack(spacing: 3) {
            // Always the same number of lines, so the menu keeps its height.
            ForEach(0..<DetailStore.rows, id: \.self) { i in
                HStack(spacing: 7) {
                    if rows.indices.contains(i) {
                        let row = rows[i]
                        Group {
                            if let path = row.bundlePath {
                                Image(nsImage: BundleIcons.icon(path: path)).resizable().interpolation(.high)
                            } else {
                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 10))
                                    .foregroundStyle(theme.palette.muted.opacity(0.7))
                            }
                        }
                        .frame(width: 16, height: 16)
                        Text(row.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 6)
                        Text(value(row)).frame(minWidth: second == nil ? 0 : 66, alignment: .trailing)
                        if let second {
                            Text(second(row)).foregroundStyle(theme.palette.muted).frame(width: 66, alignment: .trailing)
                        }
                    } else {
                        Spacer()
                    }
                }
                .font(.system(size: second == nil ? 12 : 11.5, weight: .medium))
                .monospacedDigit()
                .frame(height: 19)
            }
        }
    }
}

private struct FooterButton: View {
    let title: String
    var symbol: String?
    /// False for an action whose result shows in the menu itself.
    var closes = true
    let action: () -> Void
    @State private var hover = false
    @EnvironmentObject private var app: AppController
    @EnvironmentObject private var theme: ThemeStore
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(theme.palette.accent)
            }
            Text(title).lineLimit(1).minimumScaleFactor(0.85)
        }
        .font(.system(size: 12.5, weight: .medium))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(hover ? 0.12 : 0)))
        .overlay {
            if !isSnapshot {
                MouseArea(onHover: { hover = $0 }, onClick: {
                    if closes { app.closeDetail() }
                    action()
                })
            }
        }
    }
}

private let activityMonitor = { Launch.app("com.apple.ActivityMonitor") }

// MARK: - Processor

struct CPUDetailView: View {
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var details: DetailStore
    @EnvironmentObject private var theme: ThemeStore

    private static let chip: String = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buffer = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buffer, &size, nil, 0)
        return String(cString: buffer)
    }()

    private func loadColor(_ v: Double) -> Color {
        let p = theme.palette
        return v > 0.85 ? p.crit : v > 0.6 ? p.warn : p.accent
    }

    var body: some View {
        let p = theme.palette
        let d = details.cpu
        let cores = ProcessInfo.processInfo.processorCount
        DetailHeader(symbol: "cpu", title: french ? "Processeur" : "Processor",
                     subtitle: "\(Self.chip) · \(cores) " + (french ? "cœurs" : "cores"),
                     value: Fmt.percent(stats.cpu),
                     valueColor: stats.cpu > 0.85 ? p.crit : stats.cpu > 0.6 ? p.warn : nil)

        Tile(title: french ? "Deux dernières minutes" : "Last two minutes") {
            Sparkline(values: stats.cpuHistory, ceiling: 1, color: p.accent)
                .background(GraphGrid())
                .frame(height: 46)
        }

        Tile(title: french ? "Répartition" : "Breakdown") {
            let idle = max(0, 1 - d.user - d.system)
            ShareBar(shares: [(d.user, p.accent), (d.system, p.tertiary), (idle, .white.opacity(0.10))])
            HStack(spacing: 12) {
                Legend(color: p.accent, label: french ? "Utilisateur" : "User", value: Fmt.percent(d.user))
                Legend(color: p.tertiary, label: french ? "Système" : "System", value: Fmt.percent(d.system))
            }
            CoreBars(cores: d.cores, efficiency: d.efficiencyCores, color: loadColor)
                .padding(.top, 3)
        }

        Tile(title: french ? "Processus" : "Processes",
             trailing: d.load.first.map { (french ? "charge " : "load ") + Fmt.decimal($0, 2) }) {
            ProcessList(rows: d.top, value: { Fmt.decimal($0.value, 1) + "\u{00A0}%" })
        }

        FooterButton(title: french ? "Ouvrir Moniteur d’activité" : "Open Activity Monitor", action: activityMonitor)
    }

}

/// One bar per core, efficiency cores first, all the same width.
private struct CoreBars: View {
    let cores: [Double]
    let efficiency: Int
    let color: (Double) -> Color
    @EnvironmentObject private var theme: ThemeStore

    var body: some View {
        GeometryReader { g in
            let split = min(max(efficiency, 0), cores.count)
            let groups = [Array(cores[..<split]), Array(cores[split...])].filter { !$0.isEmpty }
            let gap: CGFloat = 3, between: CGFloat = 12
            let spacing = between * CGFloat(max(groups.count - 1, 0)) + gap * CGFloat(max(cores.count - groups.count, 0))
            let width = max(2, (g.size.width - spacing) / CGFloat(max(cores.count, 1)))
            HStack(alignment: .top, spacing: between) {
                ForEach(Array(groups.enumerated()), id: \.offset) { index, values in
                    VStack(spacing: 4) {
                        HStack(spacing: gap) {
                            ForEach(Array(values.enumerated()), id: \.offset) { _, v in
                                ZStack(alignment: .bottom) {
                                    Rectangle().fill(.white.opacity(0.09))
                                    Rectangle().fill(color(v)).frame(height: max(2, 30 * CGFloat(min(1, max(0, v)))))
                                }
                                .frame(width: width, height: 30)
                                .clipShape(RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                            }
                        }
                        Text(label(index, of: groups.count))
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(theme.palette.muted)
                            .fixedSize()
                    }
                }
            }
        }
        .frame(height: 47)
    }

    private func label(_ index: Int, of count: Int) -> String {
        if count < 2 || efficiency <= 0 { return french ? "Cœurs" : "Cores" }
        return index == 0 ? (french ? "Efficacité" : "Efficiency") : "Performance"
    }
}

// MARK: - Memory

/// The memory menu is a small RAM Cleaner: the same figures, the same list of what
/// takes the most, with its two actions (quit an app, purge the cache) one click away.
struct MemoryDetailView: View {
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var details: DetailStore
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var app: AppController

    var body: some View {
        let p = theme.palette
        let d = details.memory
        let load = stats.memUsed / stats.memTotal
        let cleaner = DetailStore.cleanerURL
        let pressure: (label: String, color: Color) = d.pressure >= 4
            ? (french ? "Pression critique" : "Critical pressure", p.crit)
            : d.pressure >= 2 ? (french ? "Pression élevée" : "High pressure", p.warn)
            : (french ? "Pression normale" : "Normal pressure", p.ok)

        HStack(spacing: 10) {
            if let cleaner {
                Image(nsImage: BundleIcons.icon(path: cleaner.path))
                    .resizable().interpolation(.high)
                    .frame(width: 34, height: 34)
            } else {
                Image(systemName: "memorychip")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(p.accent)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(p.accent.opacity(0.20)))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(cleaner == nil ? (french ? "Mémoire" : "Memory") : "RAM Cleaner")
                    .font(.system(size: 14, weight: .semibold))
                HStack(spacing: 4) {
                    Circle().fill(pressure.color).frame(width: 6, height: 6)
                    Text(pressure.label)
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(p.muted)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: -1) {
                Text(Fmt.bytes(stats.memUsed))
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(load > 0.9 ? p.crit : load > 0.75 ? p.warn : p.fg)
                Text((french ? "sur " : "of ") + Fmt.bytes(stats.memTotal))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(p.muted)
            }
            .fixedSize()
        }
        .padding(.horizontal, 2)
        .padding(.bottom, 2)

        Tile {
            ShareBar(shares: [(d.app, p.accent), (d.wired, p.tertiary), (d.compressed, p.secondary),
                              (d.cached, p.muted.opacity(0.55)), (d.free, .white.opacity(0.10))], height: 10)
            VStack(spacing: 5) {
                HStack(spacing: 10) {
                    Legend(color: p.accent, label: "Apps", value: Fmt.bytes(d.app))
                    Legend(color: p.tertiary, label: french ? "Système" : "Wired", value: Fmt.bytes(d.wired))
                }
                HStack(spacing: 10) {
                    Legend(color: p.secondary, label: french ? "Compressée" : "Compressed", value: Fmt.bytes(d.compressed))
                    Legend(color: p.muted.opacity(0.55), label: "Cache", value: Fmt.bytes(d.cached))
                }
                HStack(spacing: 10) {
                    Legend(color: .clear, label: "Swap", value: Fmt.bytes(d.swapUsed))
                    Legend(color: .white.opacity(0.10), label: french ? "Libre" : "Free", value: Fmt.bytes(d.free))
                }
            }
            .padding(.top, 2)
        }

        Tile(title: french ? "Ce qui consomme le plus" : "What uses the most",
             trailing: d.processCount > 0 ? "\(d.processCount) " + (french ? "processus" : "processes") : nil) {
            VStack(spacing: 2) {
                // Always the same number of lines, so the menu keeps its height.
                ForEach(0..<DetailStore.rows, id: \.self) { i in
                    if d.groups.indices.contains(i) {
                        MemoryGroupRow(group: d.groups[i]).id(d.groups[i].id)
                    } else {
                        Color.clear.frame(height: MemoryGroupRow.height)
                    }
                }
                // The top of the list is only part of the memory: the rest is summed up
                // here, and the whole list is in the app.
                RestRow(count: d.restCount, bytes: d.restBytes, opensCleaner: cleaner != nil)
            }
        }

        HStack(spacing: 4) {
            FooterButton(title: details.purging ? (french ? "Purge en cours…" : "Purging…")
                            : details.purgeMessage ?? (french ? "Purger le cache" : "Purge cache"),
                         symbol: "sparkles", closes: false) { details.purge() }
            if cleaner != nil {
                FooterButton(title: french ? "Ouvrir RAM Cleaner" : "Open RAM Cleaner", symbol: "arrow.up.forward.app") {
                    Launch.app(DetailStore.cleanerBundleID)
                }
            } else {
                FooterButton(title: french ? "Moniteur d’activité" : "Activity Monitor", symbol: "arrow.up.forward.app",
                             action: activityMonitor)
            }
        }
    }
}

private struct RestRow: View {
    let count: Int
    let bytes: Double
    let opensCleaner: Bool
    @State private var hover = false
    @EnvironmentObject private var app: AppController
    @EnvironmentObject private var theme: ThemeStore
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        HStack(spacing: 6) {
            if count > 0 {
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold))
                Text("\(count) " + (french ? "autres" : "more") + " · " + Fmt.bytes(bytes)).monospacedDigit()
                Spacer(minLength: 4)
                if opensCleaner { Text(french ? "Tout afficher" : "Show all") }
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(theme.palette.muted.opacity(hover ? 1 : 0.8))
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .frame(height: 24)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(hover ? 0.10 : 0)))
        .overlay {
            if !isSnapshot, opensCleaner, count > 0 {
                MouseArea(onHover: { hover = $0 }, onClick: {
                    app.closeDetail()
                    Launch.app(DetailStore.cleanerBundleID)
                })
            }
        }
    }
}

private struct MemoryGroupRow: View {
    let group: MemoryGroup
    @State private var confirming = false
    @State private var hover = false
    @EnvironmentObject private var details: DetailStore
    @EnvironmentObject private var theme: ThemeStore
    @Environment(\.isSnapshot) private var isSnapshot

    static let height: CGFloat = 30

    var body: some View {
        let p = theme.palette
        HStack(spacing: 8) {
            Group {
                if let path = group.bundlePath {
                    Image(nsImage: BundleIcons.icon(path: path)).resizable().interpolation(.high)
                } else {
                    Image(systemName: "terminal.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(p.muted.opacity(0.8))
                }
            }
            .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(group.name).font(.system(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                if !group.detail.isEmpty {
                    Text(group.detail).font(.system(size: 9.5, weight: .medium)).foregroundStyle(p.muted).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            Text(Fmt.bytes(group.bytes))
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(p.muted)
                .fixedSize()
            // Two clicks to quit, as in the app: the first one asks.
            Text(confirming ? (french ? "Sûr ?" : "Sure?") : (french ? "Quitter" : "Quit"))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(confirming ? p.crit : p.fg)
                .frame(width: 50, height: 20)
                .background(Capsule(style: .continuous)
                    .fill(confirming ? p.crit.opacity(0.22) : .white.opacity(hover ? 0.18 : 0.10)))
                .overlay {
                    if !isSnapshot, group.canQuit {
                        MouseArea(onHover: { hover = $0 }, onClick: {
                            if confirming {
                                confirming = false
                                details.quit(group)
                            } else {
                                confirming = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { confirming = false }
                            }
                        })
                    }
                }
                .opacity(group.canQuit ? 1 : 0)
        }
        .frame(height: Self.height)
    }
}

// MARK: - Network

struct NetworkDetailView: View {
    @EnvironmentObject private var stats: StatsStore
    @EnvironmentObject private var details: DetailStore
    @EnvironmentObject private var theme: ThemeStore

    private var subtitle: String {
        let d = details.network
        if stats.link == .offline { return french ? "Hors ligne" : "Offline" }
        let type = d.wifi ? "Wi-Fi" : stats.link == .wired ? "Ethernet" : (french ? "Connecté" : "Connected")
        return d.interface.isEmpty ? type : "\(type) · \(d.interface)"
    }

    var body: some View {
        let p = theme.palette
        let d = details.network
        DetailHeader(symbol: stats.link == .offline ? "wifi.slash" : d.wifi || stats.link == .wifi ? "wifi" : "network",
                     title: french ? "Réseau" : "Network", subtitle: subtitle)

        HStack(spacing: 8) {
            rateTile("arrow.down", french ? "Réception" : "Download", stats.down, p.accent)
            rateTile("arrow.up", french ? "Envoi" : "Upload", stats.up, p.tertiary)
        }

        let peak = max((stats.downHistory + stats.upHistory).max() ?? 0, 10_000)
        Tile(title: french ? "Deux dernières minutes" : "Last two minutes",
             trailing: "max " + StatsIsland.format(peak)) {
            ZStack {
                Sparkline(values: stats.downHistory, ceiling: peak, color: p.accent)
                Sparkline(values: stats.upHistory, ceiling: peak, color: p.tertiary, filled: false)
            }
            .background(GraphGrid())
            .frame(height: 46)
        }

        Tile {
            KeyValue(key: french ? "Adresse IP" : "IP address", value: d.address.isEmpty ? "—" : d.address)
            if d.wifi {
                KeyValue(key: french ? "Débit de liaison" : "Link rate",
                         value: d.linkRate > 0 ? "\(Int(d.linkRate.rounded()))\u{00A0}Mb/s" : "—")
                KeyValue(key: "Signal", value: d.signal != 0 ? "\(d.signal)\u{00A0}dBm" : "—",
                         dot: d.signal == 0 ? nil : d.signal > -60 ? p.ok : d.signal > -75 ? p.warn : p.crit)
                KeyValue(key: french ? "Canal" : "Channel", value: d.channel.isEmpty ? "—" : d.channel)
            }
            KeyValue(key: french ? "Depuis le démarrage" : "Since startup",
                     value: "↓ " + Fmt.bytes(d.received) + "   ↑ " + Fmt.bytes(d.sent))
        }

        Tile(title: french ? "Processus" : "Processes") {
            ProcessList(rows: d.top, value: { "↓ " + StatsIsland.format($0.value) },
                        second: { "↑ " + StatsIsland.format($0.second) })
                .overlay {
                    if d.topReady && d.top.isEmpty {
                        Text(french ? "Aucun trafic" : "No traffic").foregroundStyle(p.muted)
                    }
                }
        }

        FooterButton(title: french ? "Réglages réseau…" : "Network Settings…") {
            Launch.url("x-apple.systempreferences:com.apple.Network-Settings.extension")
        }
    }

    private func rateTile(_ symbol: String, _ label: String, _ bps: Double, _ color: Color) -> some View {
        Tile {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(color)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(color.opacity(0.18)))
                VStack(alignment: .leading, spacing: 0) {
                    Text(label).font(.system(size: 10.5, weight: .medium)).foregroundStyle(theme.palette.muted)
                    Text(StatsIsland.format(bps))
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }
}

// MARK: - Calendar

/// The date menu: the month, the day picked in it and that day's events.
struct CalendarDetailView: View {
    @ObservedObject private var store = CalendarStore.shared
    @EnvironmentObject private var theme: ThemeStore
    @EnvironmentObject private var app: AppController
    /// Months away from the current one.
    @State private var monthOffset = 0
    /// The day picked in the grid; today when none is.
    @State private var picked: Date?
    @State private var lastScroll = Date.distantPast

    private static let eventRows = 3
    private static let eventRowHeight: CGFloat = 32

    private var calendar: Calendar { Calendar.current }

    var body: some View {
        // The time and "today" follow the clock while the menu stays open.
        TimelineView(.everyMinute) { ctx in
            VStack(alignment: .leading, spacing: 8) { content(now: ctx.date) }
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let p = theme.palette
        let today = calendar.startOfDay(for: now)
        let selected = picked ?? today
        let month = monthStart(now)
        let grid = gridStart(month)
        let range = DateInterval(start: grid, end: calendar.date(byAdding: .day, value: 42, to: grid) ?? grid)
        let scroll: (CGFloat) -> Void = { delta in
            // One month per gesture, not one per event of it.
            guard abs(delta) >= 2, Date().timeIntervalSince(lastScroll) > 0.35 else { return }
            lastScroll = Date()
            monthOffset += delta < 0 ? 1 : -1
        }

        DetailHeader(symbol: "calendar",
                     title: Self.capitalized(now.formatted(.dateTime.weekday(.wide).day().month(.wide))),
                     subtitle: (french ? "Semaine " : "Week ") + "\(calendar.component(.weekOfYear, from: now))"
                        + " · " + now.formatted(.dateTime.year()),
                     value: now.formatted(.dateTime.hour().minute()))

        Tile {
            HStack(spacing: 5) {
                Text(Self.capitalized(month.formatted(.dateTime.month(.wide).year())))
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                if monthOffset != 0 || selected != today {
                    PillButton(title: french ? "Aujourd’hui" : "Today") {
                        monthOffset = 0
                        picked = nil
                    }
                }
                RoundButton(symbol: "chevron.left") { monthOffset -= 1 }
                RoundButton(symbol: "chevron.right") { monthOffset += 1 }
            }
            .frame(height: 24)

            VStack(spacing: 1) {
                HStack(spacing: 0) {
                    Color.clear.frame(width: Self.weekColumn, height: 1)
                    ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                        Text(symbol).frame(maxWidth: .infinity)
                    }
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(p.muted.opacity(0.75))
                .padding(.bottom, 2)

                ForEach(0..<6, id: \.self) { row in
                    let rowStart = calendar.date(byAdding: .day, value: row * 7, to: grid) ?? grid
                    HStack(spacing: 0) {
                        Text("\(calendar.component(.weekOfYear, from: rowStart))")
                            .font(.system(size: 9, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(p.muted.opacity(0.5))
                            .frame(width: Self.weekColumn, alignment: .leading)
                        ForEach(0..<7, id: \.self) { column in
                            let day = calendar.date(byAdding: .day, value: column, to: rowStart) ?? rowStart
                            DayCell(number: calendar.component(.day, from: day),
                                    inMonth: calendar.isDate(day, equalTo: month, toGranularity: .month),
                                    isToday: day == today,
                                    isSelected: day == selected,
                                    hasEvents: !(store.byDay[day] ?? []).isEmpty,
                                    onPick: { picked = day == today ? nil : day },
                                    onScroll: scroll)
                        }
                    }
                }
            }
        }
        .onChange(of: grid, initial: true) { store.load(range) }

        let events = store.byDay[selected] ?? []
        Tile(title: dayLabel(selected, today: today),
             trailing: store.access == .granted && events.count > Self.eventRows
                ? "\(events.count) " + (french ? "événements" : "events") : nil) {
            Group {
                switch store.access {
                case .granted:
                    if events.isEmpty {
                        Text(french ? "Aucun événement" : "No events")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(p.muted.opacity(0.7))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(events.prefix(Self.eventRows)) { event in
                                EventRow(event: event).frame(height: Self.eventRowHeight)
                            }
                        }
                    }
                case .undetermined:
                    VStack(spacing: 8) {
                        Text(french ? "Tes événements du jour peuvent s’afficher ici." : "Your events of the day can show here.")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(p.muted)
                        PillButton(title: french ? "Autoriser l’accès au calendrier" : "Allow calendar access") {
                            store.requestAccess()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .denied:
                    VStack(spacing: 8) {
                        Text(french ? "L’accès au calendrier est refusé." : "Calendar access is denied.")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(p.muted)
                        PillButton(title: french ? "Ouvrir les réglages" : "Open Settings") {
                            app.closeDetail()
                            Launch.url("x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            // Always the same height, so the menu does not jump from one day to the next.
            .frame(height: CGFloat(Self.eventRows) * Self.eventRowHeight, alignment: .top)
        }

        FooterButton(title: french ? "Ouvrir Calendrier" : "Open Calendar", symbol: "arrow.up.forward.app") {
            Launch.app("com.apple.iCal")
        }
    }

    private static let weekColumn: CGFloat = 20

    private static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    /// First day of the month shown.
    private func monthStart(_ now: Date) -> Date {
        let first = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
        return calendar.date(byAdding: .month, value: monthOffset, to: first) ?? first
    }

    /// First day of the grid: the start of the week the month begins in.
    private func gridStart(_ month: Date) -> Date {
        let lead = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        return calendar.date(byAdding: .day, value: -lead, to: month) ?? month
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        return (0..<7).map { symbols[($0 + calendar.firstWeekday - 1) % 7] }
    }

    private func dayLabel(_ day: Date, today: Date) -> String {
        switch calendar.dateComponents([.day], from: today, to: day).day {
        case 0: return french ? "Aujourd’hui" : "Today"
        case 1: return french ? "Demain" : "Tomorrow"
        case -1: return french ? "Hier" : "Yesterday"
        default: return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
    }
}

private struct DayCell: View {
    let number: Int
    let inMonth: Bool
    let isToday: Bool
    let isSelected: Bool
    let hasEvents: Bool
    let onPick: () -> Void
    let onScroll: (CGFloat) -> Void
    @State private var hover = false
    @EnvironmentObject private var theme: ThemeStore
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        let p = theme.palette
        VStack(spacing: 1) {
            Text("\(number)")
                .font(.system(size: 12, weight: isToday ? .bold : .medium))
                .monospacedDigit()
                .foregroundStyle(isToday ? p.bg : p.fg.opacity(inMonth ? 1 : 0.32))
                .frame(width: 25, height: 25)
                .background(Circle().fill(isToday ? p.accent : .white.opacity(isSelected ? 0.16 : hover ? 0.10 : 0)))
                .overlay(Circle().strokeBorder(p.accent.opacity(isSelected && !isToday ? 0.75 : 0), lineWidth: 1))
            Circle()
                .fill(hasEvents ? p.tertiary.opacity(inMonth ? 1 : 0.4) : .clear)
                .frame(width: 3.5, height: 3.5)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 31)
        .overlay {
            if !isSnapshot { MouseArea(onHover: { hover = $0 }, onClick: onPick, onScroll: onScroll) }
        }
    }
}

private struct EventRow: View {
    let event: DayEvent
    @EnvironmentObject private var theme: ThemeStore

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(event.color)
                .frame(width: 3, height: 24)
            VStack(alignment: .leading, spacing: 0) {
                Text(event.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Text(event.allDay ? (french ? "Toute la journée" : "All day")
                        : event.start.formatted(.dateTime.hour().minute()) + " – " + event.end.formatted(.dateTime.hour().minute()))
                    .font(.system(size: 10, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(theme.palette.muted)
            }
            Spacer(minLength: 0)
        }
    }
}

/// A small text button inside a menu, which stays open.
private struct PillButton: View {
    let title: String
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(Capsule(style: .continuous).fill(.white.opacity(hover ? 0.20 : 0.11)))
            .fixedSize()
            .overlay {
                if !isSnapshot { MouseArea(onHover: { hover = $0 }, onClick: action) }
            }
    }
}

private struct RoundButton: View {
    let symbol: String
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isSnapshot) private var isSnapshot

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 10, weight: .bold))
            .frame(width: 22, height: 22)
            .background(Circle().fill(.white.opacity(hover ? 0.20 : 0.11)))
            .overlay {
                if !isSnapshot { MouseArea(onHover: { hover = $0 }, onClick: action) }
            }
    }
}
