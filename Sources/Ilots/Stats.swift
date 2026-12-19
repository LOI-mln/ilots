import Foundation
import IOKit.ps
import Network
import notify

struct BatteryInfo: Equatable {
    var level: Int
    var charging: Bool
    var plugged: Bool
    var minutesLeft: Int?  // to empty on battery, to full when charging
}

enum Link: Equatable { case offline, wifi, wired, other }

/// CPU, memory, network throughput, battery and connectivity.
final class StatsStore: ObservableObject {
    @Published private(set) var cpu: Double = 0            // 0…1
    @Published private(set) var memUsed: Double = 0        // bytes
    @Published private(set) var down: Double = 0           // bytes/s
    @Published private(set) var up: Double = 0             // bytes/s
    @Published private(set) var battery: BatteryInfo?
    @Published private(set) var link: Link = .offline

    let memTotal = Double(ProcessInfo.processInfo.physicalMemory)

    /// The last two minutes, one value per sample, for the graphs of the detail menus.
    private(set) var cpuHistory: [Double] = []
    private(set) var downHistory: [Double] = []
    private(set) var upHistory: [Double] = []
    static let historyLength = 60

    private var lastCPU: (busy: UInt64, total: UInt64)?
    private var lastNet: (rx: UInt64, tx: UInt64, at: Date)?
    private let monitor = NWPathMonitor()
    private var token: Int32 = 0

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            let l: Link
            if path.status != .satisfied { l = .offline }
            else if path.usesInterfaceType(.wifi) { l = .wifi }
            else if path.usesInterfaceType(.wiredEthernet) { l = .wired }
            else { l = .other }
            DispatchQueue.main.async { if self?.link != l { self?.link = l } }
        }
        monitor.start(queue: DispatchQueue(label: "ilots.net"))
        notify_register_dispatch("com.apple.system.powersources.source", &token, .main) { [weak self] _ in
            self?.readBattery()
        }
        readBattery()
        sample()
    }

    /// Takes over the values of the live store. Each desktop's bar reads its own copy,
    /// refreshed only while that desktop is on screen: redrawing a bar nobody can see
    /// every two seconds is wasted work, and a window that is off screen is slow to draw.
    func copy(from other: StatsStore) {
        if cpu != other.cpu { cpu = other.cpu }
        if memUsed != other.memUsed { memUsed = other.memUsed }
        if down != other.down { down = other.down }
        if up != other.up { up = other.up }
        if battery != other.battery { battery = other.battery }
        if link != other.link { link = other.link }
    }

    /// Sample figures for the README images.
    func loadDemo() {
        cpu = 0.23
        memUsed = memTotal * 0.59
        down = 1_240_000
        up = 86_000
        battery = BatteryInfo(level: 82, charging: false, plugged: false, minutesLeft: 312)
        link = .wifi
        let n = Self.historyLength
        cpuHistory = (0..<n).map { 0.10 + 0.30 * Demo.wave($0, speed: 0.21) }
        downHistory = (0..<n).map { 1_900_000 * Demo.wave($0, speed: 0.17, phase: 2) }
        upHistory = (0..<n).map { 320_000 * Demo.wave($0, speed: 0.29, phase: 4) }
        cpuHistory[n - 1] = cpu
        downHistory[n - 1] = down
        upHistory[n - 1] = up
    }

    func sample() {
        if let now = Self.cpuTicks() {
            if let last = lastCPU, now.total > last.total {
                let v = Double(now.busy - last.busy) / Double(now.total - last.total)
                if abs(v - cpu) > 0.004 { cpu = v }
            }
            lastCPU = now
        }
        if let m = Self.memoryUsed(), abs(m - memUsed) > 20_000_000 { memUsed = m }

        let net = Self.netBytes()
        let t = Date()
        if let last = lastNet {
            let dt = t.timeIntervalSince(last.at)
            if dt > 0.2 {
                // Counters are 32-bit and wrap: skip the tick where they do.
                let d = net.rx >= last.rx ? Double(net.rx - last.rx) / dt : down
                let u = net.tx >= last.tx ? Double(net.tx - last.tx) / dt : up
                if d != down { down = d }
                if u != up { up = u }
            }
        }
        lastNet = (net.rx, net.tx, t)

        cpuHistory.append(cpu)
        downHistory.append(down)
        upHistory.append(up)
        if cpuHistory.count > Self.historyLength {
            cpuHistory.removeFirst()
            downHistory.removeFirst()
            upHistory.removeFirst()
        }
    }

    func readBattery() {
        let next = Self.batteryInfo()
        if next != battery { battery = next }
    }

    // MARK: Readers

    private static func cpuTicks() -> (busy: UInt64, total: UInt64)? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let (user, sys, idle, nice) = (UInt64(info.cpu_ticks.0), UInt64(info.cpu_ticks.1),
                                       UInt64(info.cpu_ticks.2), UInt64(info.cpu_ticks.3))
        return (user + sys + nice, user + sys + idle + nice)
    }

    /// Same definition as Activity Monitor's "Memory Used":
    /// app memory + wired + compressed.
    private static func memoryUsed() -> Double? {
        var s = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &s) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let app = UInt64(s.internal_page_count) - min(UInt64(s.purgeable_count), UInt64(s.internal_page_count))
        let pages = app + UInt64(s.wire_count) + UInt64(s.compressor_page_count)
        return Double(pages) * Double(vm_kernel_page_size)
    }

    private static func netBytes() -> (rx: UInt64, tx: UInt64) {
        var rx: UInt64 = 0, tx: UInt64 = 0
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return (0, 0) }
        defer { freeifaddrs(head) }
        var p = head
        while let a = p {
            let ifa = a.pointee
            if let addr = ifa.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
               String(cString: ifa.ifa_name).hasPrefix("en"), let raw = ifa.ifa_data {
                let d = raw.assumingMemoryBound(to: if_data.self).pointee
                rx += UInt64(d.ifi_ibytes)
                tx += UInt64(d.ifi_obytes)
            }
            p = ifa.ifa_next
        }
        return (rx, tx)
    }

    private static func batteryInfo() -> BatteryInfo? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let cur = d[kIOPSCurrentCapacityKey] as? Int,
                  let max = d[kIOPSMaxCapacityKey] as? Int, max > 0
            else { continue }
            let charging = d[kIOPSIsChargingKey] as? Bool ?? false
            let plugged = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let mins = (charging ? d[kIOPSTimeToFullChargeKey] : d[kIOPSTimeToEmptyKey]) as? Int
            return BatteryInfo(level: Int((Double(cur) / Double(max) * 100).rounded()),
                               charging: charging, plugged: plugged,
                               minutesLeft: (mins ?? -1) > 0 ? mins : nil)
        }
        return nil
    }
}
