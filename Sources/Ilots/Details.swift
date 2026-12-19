import AppKit
import CoreWLAN

/// What opens a detail menu: the three figures of the stats island, and the date.
enum DetailKind: String {
    case network, cpu, memory, calendar
}

/// One line of a process list. Helpers are counted with the app they belong to.
struct ProcessRow: Identifiable, Equatable {
    let id: String
    let name: String
    /// Set for an app: where its icon comes from.
    var bundlePath: String?
    /// CPU share in percent of one core, or bytes per second received.
    var value: Double
    /// Bytes per second sent, for the network list.
    var second: Double = 0
}

struct CPUDetail: Equatable {
    var user = 0.0, system = 0.0          // 0…1 of the whole machine
    var cores: [Double] = []              // 0…1 each, efficiency cores first
    var efficiencyCores = 0
    var load: [Double] = []
    var top: [ProcessRow] = []
    var ready = false
}

/// What one app holds in memory, all its processes together: the list RAM Cleaner shows.
struct MemoryGroup: Identifiable, Equatable {
    let id: String
    var name: String
    var detail = ""
    var bytes = 0.0
    var pids: [Int32] = []
    /// Set for an app: where its icon comes from.
    var bundlePath: String?
    /// Set for a regular app, which can be asked to quit properly.
    var appPID: Int32?
    var canQuit = true
    /// Belongs to another user (root, the window server…): shown, but not ours to quit.
    var isSystem = false
}

struct MemoryDetail: Equatable {
    var app = 0.0, wired = 0.0, compressed = 0.0, cached = 0.0, free = 0.0   // bytes
    var pressure = 1                      // 1 normal, 2 warning, 4 critical
    var swapUsed = 0.0
    /// The largest groups, then what the list leaves out: how many and how much.
    var groups: [MemoryGroup] = []
    var restCount = 0
    var restBytes = 0.0
    var processCount = 0
    var ready = false
}

struct NetworkDetail: Equatable {
    var interface = ""
    var address = ""
    var wifi = false
    var linkRate = 0.0                    // Mb/s
    var signal = 0                        // dBm
    var channel = ""
    var received = 0.0, sent = 0.0        // bytes since the Mac started
    var top: [ProcessRow] = []
    var topReady = false
    var ready = false
}

/// Everything the detail menus show beyond the bar's own figures. It only works while
/// a menu is open: the process lists come from `ps` and `nettop`, which are not free.
final class DetailStore: ObservableObject {
    @Published private(set) var cpu = CPUDetail()
    @Published private(set) var memory = MemoryDetail()
    @Published private(set) var network = NetworkDetail()
    /// The cache purge of the memory menu: running, then its outcome.
    @Published private(set) var purging = false
    @Published private(set) var purgeMessage: String?

    /// RAM Cleaner, the user's own app that the memory menu previews.
    static let cleanerBundleID = "local.ramcleaner"
    static var cleanerURL: URL? {
        Demo.active ? nil : NSWorkspace.shared.urlForApplication(withBundleIdentifier: cleanerBundleID)
    }

    static let rows = 5
    private static let interval = 2.0

    private let queue = DispatchQueue(label: "ilots.details", qos: .utility)
    private var timer: DispatchSourceTimer?
    /// Bytes each process had received and sent at the previous reading.
    private var lastTraffic: (at: Date, totals: [Int32: (received: Double, sent: Double)])?
    private var lastCores: [(busy: UInt64, total: UInt64)] = []
    private var lastSplit: (user: UInt64, system: UInt64, total: UInt64)?

    func start(_ kind: DetailKind) {
        stop()
        purgeMessage = nil
        // The date menu has nothing to measure.
        guard kind != .calendar else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: Self.interval)
        timer.setEventHandler { [weak self] in self?.sample(kind) }
        self.timer = timer
        timer.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
        queue.async {
            self.lastCores = []
            self.lastSplit = nil
            self.lastTraffic = nil
        }
    }

    /// Sample figures for the README images.
    func loadDemo(memoryTotal total: Double) {
        func row(_ app: Demo.App, _ value: Double, _ second: Double = 0) -> ProcessRow {
            ProcessRow(id: app.bundleID, name: app.name, bundlePath: app.path, value: value, second: second)
        }
        func group(_ app: Demo.App, _ megabytes: Double, _ detail: String) -> MemoryGroup {
            var group = MemoryGroup(id: app.bundleID, name: app.name)
            group.detail = detail
            group.bytes = megabytes * 1_048_576
            group.bundlePath = app.path
            return group
        }
        let processes = french ? "processus" : "processes"

        cpu = CPUDetail(user: 0.16, system: 0.07,
                        cores: [0.46, 0.38, 0.33, 0.27, 0.21, 0.18, 0.22, 0.12, 0.08, 0.05], efficiencyCores: 6,
                        load: [1.84, 1.62, 1.47],
                        top: [row(Demo.safari, 12.4), ProcessRow(id: "ws", name: "WindowServer", value: 8.1),
                              row(Demo.music, 3.6), row(Demo.mail, 2.2), row(Demo.terminal, 1.1)],
                        ready: true)

        var windowServer = MemoryGroup(id: "sys:WindowServer", name: "WindowServer")
        windowServer.detail = french ? "service système" : "system service"
        windowServer.bytes = 512 * 1_048_576
        windowServer.canQuit = false
        windowServer.isSystem = true
        memory = MemoryDetail(app: total * 0.35, wired: total * 0.12, compressed: total * 0.12, cached: total * 0.26,
                              free: total * 0.15, pressure: 1, swapUsed: 390 * 1_048_576,
                              groups: [group(Demo.safari, 1660, "9 \(processes)"), group(Demo.mail, 640, "3 \(processes)"),
                                       windowServer, group(Demo.music, 388, ""), group(Demo.notes, 214, "2 \(processes)")],
                              restCount: 84, restBytes: 2.9 * 1_073_741_824, processCount: 412, ready: true)

        network = NetworkDetail(interface: "en0", address: "192.168.1.24", wifi: true, linkRate: 1200, signal: -52,
                                channel: "44 · 5 GHz", received: 18.4 * 1_073_741_824, sent: 2.1 * 1_073_741_824,
                                top: [row(Demo.safari, 1_100_000, 42_000), row(Demo.music, 96_000, 4_000),
                                      row(Demo.mail, 12_000, 38_000)],
                                topReady: true, ready: true)
    }

    /// One blocking pass, for the PNG rendering of a menu.
    func sampleSync(_ kind: DetailKind) {
        var result: (CPUDetail, MemoryDetail, NetworkDetail)?
        queue.sync {
            if kind == .cpu {
                _ = self.readCPU()
                usleep(400_000)
            }
            var net = Self.readNetwork()
            if kind == .network {
                _ = self.readTraffic()
                usleep(1_000_000)
                net.top = self.readTraffic() ?? []
                net.topReady = true
            }
            result = (self.readCPU(), Self.readMemory(), net)
        }
        if let result { (cpu, memory, network) = result }
    }

    private func sample(_ kind: DetailKind) {
        switch kind {
        case .cpu:
            if lastCores.isEmpty {
                // Usage is a difference between two readings: take a first one right away.
                _ = readCPU()
                usleep(300_000)
            }
            let next = readCPU()
            DispatchQueue.main.async { if self.timer != nil, next != self.cpu { self.cpu = next } }
        case .memory:
            let next = Self.readMemory()
            DispatchQueue.main.async { if self.timer != nil, next != self.memory { self.memory = next } }
        case .calendar:
            break
        case .network:
            if lastTraffic == nil {
                // Rates are a difference between two readings: take a first one right away.
                _ = readTraffic()
                usleep(600_000)
            }
            var next = Self.readNetwork()
            if let top = readTraffic() {
                next.top = top
                next.topReady = true
            }
            DispatchQueue.main.async { if self.timer != nil, next != self.network { self.network = next } }
        }
    }

    // MARK: CPU

    private func readCPU() -> CPUDetail {
        var detail = CPUDetail()

        var count = natural_t(0)
        var info: processor_info_array_t?
        var infoCount = mach_msg_type_number_t(0)
        if host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &infoCount) == KERN_SUCCESS, let info {
            var now: [(busy: UInt64, total: UInt64)] = []
            for i in 0..<Int(count) {
                let base = i * Int(CPU_STATE_MAX)
                let user = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
                let system = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
                let idle = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
                let nice = UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
                now.append((user + system + nice, user + system + nice + idle))
            }
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(Int(infoCount) * MemoryLayout<integer_t>.stride))
            if lastCores.count == now.count {
                detail.cores = zip(now, lastCores).map { n, l in
                    n.total > l.total ? Double(n.busy &- l.busy) / Double(n.total - l.total) : 0
                }
            }
            lastCores = now
        }
        detail.efficiencyCores = Self.sysctlInt("hw.perflevel1.logicalcpu")

        var load = host_cpu_load_info()
        var size = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        if kr == KERN_SUCCESS {
            let user = UInt64(load.cpu_ticks.0) + UInt64(load.cpu_ticks.3)
            let system = UInt64(load.cpu_ticks.1)
            let total = user + system + UInt64(load.cpu_ticks.2)
            if let last = lastSplit, total > last.total {
                let span = Double(total - last.total)
                detail.user = Double(user &- last.user) / span
                detail.system = Double(system &- last.system) / span
            }
            lastSplit = (user, system, total)
        }

        var avg = [Double](repeating: 0, count: 3)
        if getloadavg(&avg, 3) == 3 { detail.load = avg }

        detail.top = Self.topCPU()
        detail.ready = !detail.cores.isEmpty
        return detail
    }

    // MARK: Memory

    private static func readMemory() -> MemoryDetail {
        var detail = MemoryDetail()
        var s = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &s) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        if kr == KERN_SUCCESS {
            let page = Double(vm_kernel_page_size)
            let purgeable = min(UInt64(s.purgeable_count), UInt64(s.internal_page_count))
            detail.app = Double(UInt64(s.internal_page_count) - purgeable) * page
            detail.wired = Double(s.wire_count) * page
            detail.compressed = Double(s.compressor_page_count) * page
            detail.cached = Double(UInt64(s.external_page_count) + purgeable) * page
            let total = Double(ProcessInfo.processInfo.physicalMemory)
            detail.free = max(0, total - detail.app - detail.wired - detail.compressed - detail.cached)
        }
        detail.pressure = max(1, sysctlInt("kern.memorystatus_vm_pressure_level"))
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        if sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 { detail.swapUsed = Double(swap.xsu_used) }
        let all = memoryGroups()
        detail.groups = Array(all.prefix(rows))
        detail.restCount = max(0, all.count - rows)
        detail.restBytes = all.dropFirst(rows).reduce(0) { $0 + $1.bytes }
        detail.processCount = all.reduce(0) { $0 + $1.pids.count }
        detail.ready = true
        return detail
    }

    /// Every process of the machine grouped by app, the largest first. Same list as
    /// RAM Cleaner: `ps` is the only way to see the processes of other users (root, the
    /// window server…) without administrator rights; the exact path and the memory
    /// footprint (the figure Activity Monitor shows) can only be read for our own.
    private static func memoryGroups() -> [MemoryGroup] {
        let me = getpid(), uid = getuid()
        var bundleByPID: [Int32: String] = [:]
        var regular: [String: Int32] = [:]
        for app in NSWorkspace.shared.runningApplications {
            guard let path = app.bundleURL?.path else { continue }
            if path.hasSuffix(".app") { bundleByPID[app.processIdentifier] = path }
            if app.activationPolicy == .regular { regular[path] = app.processIdentifier }
        }

        let out = Shell.run("/bin/ps", ["-axo", "pid=,uid=,rss=,comm="]).out
        var groups: [String: MemoryGroup] = [:]
        for line in String(decoding: out, as: UTF8.self).split(separator: "\n") {
            // The path comes last and may hold spaces.
            let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count == 4, let pid = Int32(fields[0]), let owner = uid_t(fields[1]),
                  let resident = Double(fields[2]), pid != me, pid != 0 else { continue }
            let mine = owner == uid

            var path = String(fields[3])
            var bytes = resident * 1024
            if mine {
                var buffer = [CChar](repeating: 0, count: 4096)
                if proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 { path = String(cString: buffer) }
                var usage = rusage_info_v4()
                let status = withUnsafeMutablePointer(to: &usage) {
                    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
                }
                if status == 0 { bytes = Double(usage.ri_phys_footprint) }
            }
            guard bytes > 0 else { continue }
            let exe = (path as NSString).lastPathComponent
            if exe == "loginwindow" { continue }

            // The path of the binary can lie (Chromium browsers run from a temporary
            // copy): what macOS knows about the app comes first.
            var bundle = bundleByPID[pid]
            if bundle == nil, let r = path.range(of: ".app/") { bundle = String(path[..<r.upperBound].dropLast()) }

            var group: MemoryGroup
            if mine, path.contains("/claude/versions/"), exe.first?.isNumber == true {
                // Claude Code in a terminal: the binary is named after its version.
                group = MemoryGroup(id: "pid:\(pid)", name: "Claude Code \(exe)")
                group.detail = "terminal" + (age(of: pid).map { (french ? " · ouverte depuis " : " · open for ") + $0 } ?? "")
            } else if let bundle {
                let key = (mine ? "" : "sys:") + bundle
                if let existing = groups[key] {
                    group = existing
                } else {
                    var name = ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
                    if bundle.contains("/Claude/claude-code") { name = "Claude Code (app Claude)" }
                    group = MemoryGroup(id: key, name: name)
                    group.bundlePath = bundle
                    if mine { group.appPID = regular[bundle] }
                }
            } else if mine {
                group = MemoryGroup(id: "pid:\(pid)", name: exe)
            } else {
                group = groups["sys:\(exe)"] ?? MemoryGroup(id: "sys:\(exe)", name: exe)
            }

            if !mine {
                group.isSystem = true
                group.canQuit = false
            } else if path.hasPrefix("/System/") || path.hasPrefix("/usr/libexec/") || path.hasPrefix("/usr/sbin/") {
                group.canQuit = false
            }
            group.bytes += bytes
            group.pids.append(pid)
            groups[group.id] = group
        }

        return groups.values
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.id < $1.id }
            .map { group in
                var group = group
                if group.detail.isEmpty {
                    var parts: [String] = []
                    if group.isSystem { parts.append(french ? "service système" : "system service") }
                    if group.pids.count > 1 { parts.append("\(group.pids.count) " + (french ? "processus" : "processes")) }
                    group.detail = parts.joined(separator: " · ")
                }
                return group
            }
    }

    /// How long a process has been running, in the largest unit that fits.
    private static func age(of pid: Int32) -> String? {
        var bsd = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, size) == size else { return nil }
        let seconds = max(0, Int(Date().timeIntervalSince1970) - Int(bsd.pbi_start_tvsec))
        if seconds >= 86_400 { return "\(seconds / 86_400) " + (french ? "j" : "d") }
        if seconds >= 3_600 { return "\(seconds / 3_600) h" }
        return "\(max(1, seconds / 60)) min"
    }

    // MARK: Memory actions

    /// Asks an app to quit (it may offer to save), or ends the processes of anything else.
    func quit(_ group: MemoryGroup) {
        log("mémoire: quitter \(group.name) (\(group.pids.count) processus)")
        if let pid = group.appPID, let app = NSRunningApplication(processIdentifier: pid) {
            app.terminate()
        } else {
            for pid in group.pids { kill(pid, SIGTERM) }
        }
        queue.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.timer != nil else { return }
            let next = Self.readMemory()
            DispatchQueue.main.async { if self.timer != nil { self.memory = next } }
        }
    }

    /// Empties the file cache with `/usr/sbin/purge`, which needs an administrator:
    /// macOS asks for the password itself.
    func purge() {
        guard !purging else { return }
        purging = true
        purgeMessage = nil
        let before = memory.cached
        queue.async {
            let script = "do shell script \"/usr/sbin/purge\" with prompt \"" + (french
                ? "RAM Cleaner veut purger le cache mémoire."
                : "RAM Cleaner wants to purge the memory cache.") + "\" with administrator privileges"
            let ok = Shell.run("/usr/bin/osascript", ["-e", script]).status == 0
            let after = Self.readMemory()
            DispatchQueue.main.async {
                self.purging = false
                self.memory = after
                if ok {
                    self.purgeMessage = (french ? "Cache libéré : " : "Cache freed: ") + Fmt.bytes(max(0, before - after.cached))
                } else {
                    self.purgeMessage = french ? "Purge annulée" : "Purge cancelled"
                }
                log("mémoire: purge \(ok ? "faite" : "annulée")")
                // The cache fills up again by itself: the figure does not stay true for long.
                let shown = self.purgeMessage
                DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                    if self.purgeMessage == shown { self.purgeMessage = nil }
                }
            }
        }
    }

    // MARK: Network

    private static func readNetwork() -> NetworkDetail {
        var detail = NetworkDetail()
        let wifi = CWWiFiClient.shared().interface()
        let wifiName = wifi?.interfaceName

        // The interface that carries an IPv4 address; Wi-Fi wins when several do.
        var candidates: [(name: String, address: String)] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&head) == 0 {
            var p = head
            while let a = p {
                let ifa = a.pointee
                let flags = Int32(ifa.ifa_flags)
                if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                   flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 {
                    let name = String(cString: ifa.ifa_name)
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if name.hasPrefix("en"),
                       getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        candidates.append((name, String(cString: host)))
                    }
                }
                p = ifa.ifa_next
            }
            freeifaddrs(head)
        }
        if let pick = candidates.first(where: { $0.name == wifiName }) ?? candidates.first {
            detail.interface = pick.name
            detail.address = pick.address
            (detail.received, detail.sent) = totals(of: pick.name)
        }
        if let wifi, detail.interface == wifiName {
            detail.wifi = true
            detail.linkRate = wifi.transmitRate()
            detail.signal = wifi.rssiValue()
            if let ch = wifi.wlanChannel() {
                let band: String
                switch ch.channelBand {
                case .band2GHz: band = "2,4 GHz"
                case .band5GHz: band = "5 GHz"
                case .band6GHz: band = "6 GHz"
                default: band = ""
                }
                detail.channel = band.isEmpty ? "\(ch.channelNumber)" : "\(ch.channelNumber) · \(band)"
            }
        }
        detail.ready = true
        return detail
    }

    /// Bytes an interface has carried since the Mac started, as `netstat` reports them
    /// (the counters `getifaddrs` gives are 32-bit and wrap every 4 GB).
    private static func totals(of interface: String) -> (received: Double, sent: Double) {
        let out = Shell.run("/usr/sbin/netstat", ["-ib", "-I", interface]).out
        for line in String(decoding: out, as: UTF8.self).split(separator: "\n") where line.contains("<Link#") {
            // Name Mtu Network [Address] Ipkts Ierrs Ibytes Opkts Oerrs Obytes Coll
            let f = line.split(separator: " ")
            if f.count >= 10, let received = Double(f[f.count - 5]), let sent = Double(f[f.count - 2]) {
                return (received, sent)
            }
        }
        return (0, 0)
    }

    /// What each process received and sent per second since the previous call.
    /// One `nettop` reading lists the bytes of every process and returns at once; left
    /// running, it spins a whole core when it has no terminal, so it is run each time.
    private func readTraffic() -> [ProcessRow]? {
        let out = Shell.run("/usr/bin/nettop", ["-P", "-L", "1", "-n", "-x", "-J", "bytes_in,bytes_out"]).out
        let now = Date()
        var totals: [Int32: (received: Double, sent: Double)] = [:]
        var names: [Int32: String] = [:]
        for line in String(decoding: out, as: UTF8.self).split(separator: "\n") {
            // "Brave Browser N.61999,2310,412,"
            let fields = line.split(separator: ",", omittingEmptySubsequences: false)
            guard fields.count >= 3, let dot = fields[0].lastIndex(of: "."),
                  let pid = Int32(fields[0][fields[0].index(after: dot)...]),
                  let received = Double(fields[1]), let sent = Double(fields[2]) else { continue }
            totals[pid] = (received, sent)
            names[pid] = String(fields[0][..<dot])
        }
        defer { lastTraffic = (now, totals) }
        guard let last = lastTraffic else { return nil }
        let seconds = max(now.timeIntervalSince(last.at), 0.1)
        var rows: [String: ProcessRow] = [:]
        for (pid, total) in totals {
            guard let before = last.totals[pid] else { continue }
            // A total goes down when one of the process's connections closes.
            let received = max(0, total.received - before.received) / seconds
            let sent = max(0, total.sent - before.sent) / seconds
            guard received + sent > 0 else { continue }
            let who = Self.identity(of: pid, fallback: names[pid] ?? "?")
            var row = rows[who.key] ?? ProcessRow(id: who.key, name: who.name, bundlePath: who.bundle, value: 0)
            row.value += received
            row.second += sent
            rows[who.key] = row
        }
        return Array(rows.values.filter { $0.value + $0.second >= 500 }
            .sorted { $0.value + $0.second > $1.value + $1.second }
            .prefix(Self.rows))
    }

    // MARK: Helpers

    /// CPU share of every process, summed by app, the five largest.
    private static func topCPU() -> [ProcessRow] {
        let out = Shell.run("/bin/ps", ["-Aceo", "pcpu=,pid=,comm="]).out
        var rows: [String: ProcessRow] = [:]
        for line in String(decoding: out, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3, let value = Double(parts[0].replacingOccurrences(of: ",", with: ".")), value > 0,
                  let pid = Int32(parts[1]) else { continue }
            let command = String(parts[2]).trimmingCharacters(in: .whitespaces)
            if command == "ps" { continue }
            let who = identity(of: pid, fallback: command)
            var row = rows[who.key] ?? ProcessRow(id: who.key, name: who.name, bundlePath: who.bundle, value: 0)
            row.value += value
            rows[who.key] = row
        }
        return Array(rows.values.sorted { $0.value > $1.value }.prefix(Self.rows))
    }

    /// The app a process belongs to (a helper lives inside its app's bundle), or the
    /// process itself when it is not part of one.
    private static func identity(of pid: Int32, fallback: String) -> (key: String, name: String, bundle: String?) {
        var buffer = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return ("pid:\(pid)", fallback, nil) }
        let path = String(cString: buffer)
        if let r = path.range(of: ".app/") {
            let bundle = String(path[..<r.upperBound].dropLast())
            var name = ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension
            if bundle.contains("/Claude/claude-code") { name = "Claude Code (app Claude)" }
            return (bundle, name, bundle)
        }
        let exe = (path as NSString).lastPathComponent
        if path.contains("/claude/versions/"), exe.first?.isNumber == true { return ("pid:\(pid)", "Claude Code \(exe)", nil) }
        return ("pid:\(pid)", exe.isEmpty ? fallback : exe, nil)
    }

    private static func sysctlInt(_ name: String) -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : 0
    }
}

enum BundleIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(path: String) -> NSImage {
        if let hit = cache[path] { return hit }
        let image = NSWorkspace.shared.icon(forFile: path)
        if cache.count > 200 { cache.removeAll() }
        cache[path] = image
        return image
    }
}
