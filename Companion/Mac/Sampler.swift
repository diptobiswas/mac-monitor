import Foundation
import Darwin
import IOKit.ps

struct Ticks {
    var busy: UInt32
    var idle: UInt32

    static func read() -> [Ticks] {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var cores: natural_t = 0, count: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count) == KERN_SUCCESS,
              let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info),
                              vm_size_t(Int(count) * MemoryLayout<integer_t>.stride)) }
        guard count == cores * UInt32(CPU_STATE_MAX) else { return [] }
        return (0..<Int(cores)).map { i in
            func ticks(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[i * Int(CPU_STATE_MAX) + Int(state)]) }
            return Ticks(busy: ticks(CPU_STATE_USER) &+ ticks(CPU_STATE_SYSTEM) &+ ticks(CPU_STATE_NICE),
                         idle: ticks(CPU_STATE_IDLE))
        }
    }

    func load(since old: Self) -> Int {
        let used = Double(busy &- old.busy)
        let total = used + Double(idle &- old.idle)
        return total > 0 ? Int((100 * used / total).rounded()) : 0
    }
}

final class Sampler {
    private var ticks: [Ticks] = []
    private var previous = -100.0
    private let process = ProcessInfo.processInfo
    private let chip: String = {
        var name = [CChar](repeating: 0, count: 128)
        var size = name.count
        guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 else { return "Mac" }
        return String(cString: name).replacingOccurrences(of: "Apple ", with: "")
    }()

    func sample() -> Reading {
        let elapsed = process.systemUptime - previous
        if ticks.isEmpty || elapsed > 5 || elapsed < 0.15 {
            ticks = Ticks.read()
            usleep(260_000)
        }
        let next = Ticks.read()
        let cores = next.count == ticks.count ? zip(next, ticks).map { $0.load(since: $1) } : []
        ticks = next
        previous = process.systemUptime
        var swap = xsw_usage()
        var size = MemoryLayout.size(ofValue: swap)
        let swapped = sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 ? swap.xsu_used : nil
        var fs = statfs()
        let disk = statfs(NSHomeDirectory(), &fs) == 0
        let power = batteryInfo()
        let thermal: String
        switch process.thermalState {
        case .nominal: thermal = "Normal"
        case .fair: thermal = "Warm"
        case .serious: thermal = "Hot"
        case .critical: thermal = "Critical"
        @unknown default: thermal = "Unknown"
        }
        return Reading(date: .now, chip: chip, cores: cores, usedRAM: memory(), totalRAM: process.physicalMemory,
            swap: swapped, diskFree: disk ? fs.f_bavail * UInt64(fs.f_bsize) : nil,
            diskTotal: disk ? fs.f_blocks * UInt64(fs.f_bsize) : nil,
            battery: power.0, plugged: power.1, charging: power.2, thermal: thermal, uptime: Int(previous))
    }

    // Same physical page categories as Mac Monitor's memory ring.
    private func memory() -> UInt64? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return nil }
        return (UInt64(vm.active_count) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)) * UInt64(getpagesize())
    }

    private func batteryInfo() -> (Int?, Bool, Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return (nil, false, false) }
        for source in sources {
            guard let p = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  p[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let max = p[kIOPSMaxCapacityKey] as? Int, max > 0,
                  let val = p[kIOPSCurrentCapacityKey] as? Int, (0...max).contains(val) else { continue }
            return (Int((Double(val) * 100 / Double(max)).rounded()),
                    p[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue, p[kIOPSIsChargingKey] as? Bool == true)
        }
        return (nil, false, false)
    }
}
