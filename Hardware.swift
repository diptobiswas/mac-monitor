import Foundation
import IOKit
import IOKit.ps

struct Hardware: Equatable, Codable {
    var charge: Int?
    var power = "Unavailable"
    var source = "Unknown"
    var remaining: String?
    var cycles: Int?
    var limit: Int?
    var capacity: Int?
    var rawCapacity: Double?
    var condition: String?
    var batteryTemp: Double?
    var cpuTemp: Double?
    var thermal = "Unknown"
    var ssdTemp: Double?
    var wear: Int?
    var spare: Int?
    var warning: Int?

    mutating func applyPower(_ info: [String: Any]) {
        if let current = info[kIOPSCurrentCapacityKey] as? Int,
           let maximum = info[kIOPSMaxCapacityKey] as? Int, maximum > 0, (0...maximum).contains(current) {
            charge = Int((100 * Double(current) / Double(maximum)).rounded())
        }
        let charging = info[kIOPSIsChargingKey] as? Bool == true
        let charged = info[kIOPSIsChargedKey] as? Bool == true
        let state = info[kIOPSPowerSourceStateKey] as? String
        if state == kIOPSACPowerValue {
            source = "Power adapter"
            power = charging ? "Charging" : charged ? "Fully charged" : "Not charging"
        } else if state == kIOPSBatteryPowerValue {
            source = "Battery"
            power = "On battery"
        }
        if charging || state == kIOPSBatteryPowerValue,
           let minutes = info[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int,
           minutes > 0 {
            let duration = minutes < 60 ? "\(minutes)m" : "\(minutes / 60)h \(minutes % 60)m"
            remaining = duration + (charging ? " to full" : " left")
        }
        if let temperature = info[kIOPSTemperatureKey] as? Double, (-20...80).contains(temperature) {
            batteryTemp = temperature
        }
        // IOPS DesignCycleCount reported 300 for a 1,000-cycle pack. Use DesignCycleCount9C only.
        condition = info[kIOPSBatteryHealthKey] as? String
    }

    mutating func applyBattery(_ pack: [String: Any]) {
        if let value = pack["CycleCount"] as? Int, value >= 0 { cycles = value }
        if let value = pack["DesignCycleCount9C"] as? Int, value > 0 { limit = value }
        if let full = pack["AppleRawMaxCapacity"] as? Double,
           let design = pack["DesignCapacity"] as? Double, design > 0, full > 0, full <= design * 1.25 {
            rawCapacity = 100 * full / design
        }
        // Registry pack units differ from the public power source's degrees Celsius.
        if let value = pack["Temperature"] as? Double, (100...8000).contains(value) {
            batteryTemp = value / 100
        }
    }
}

// System Information's estimate accounts for factors absent from the raw pack ratio.
// Fetch a minimal report off the sampling queue on first battery detail, then at most
// once every six hours on a subsequent visit. Keep only the two displayed fields.
final class HealthReport {
    private let lock = NSLock()
    private var value: (Int?, String?) = (nil, nil)
    private var nextRead = Date.distantPast
    private var loading = false

    func current(refresh: Bool) -> (Int?, String?) {
        lock.lock()
        defer { lock.unlock() }
        if refresh, !loading, Date() >= nextRead {
            loading = true
            DispatchQueue.global(qos: .utility).async { [self] in
                let result = Self.retrieve()
                lock.lock()
                value = result
                nextRead = Date(timeIntervalSinceNow: result.0 == nil ? 600 : 21600)
                loading = false
                lock.unlock()
            }
        }
        return value
    }

    private static func retrieve() -> (Int?, String?) {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/system_profiler")
        process.arguments = ["-detailLevel", "mini", "-json", "-timeout", "8", "SPPowerDataType"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return (nil, nil) }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return (nil, nil) }
        return parse(data)
    }

    static func parse(_ data: Data) -> (Int?, String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let records = json["SPPowerDataType"] as? [[String: Any]],
              let health = records.compactMap({ $0["sppower_battery_health_info"] as? [String: Any] }).first
        else { return (nil, nil) }
        let condition = health["sppower_battery_health"] as? String
        let percent = health["sppower_battery_health_maximum_capacity"] as? String
        let value = percent.flatMap { Int($0.trimmingCharacters(in: CharacterSet(charactersIn: "% "))) }
        return (value.flatMap { (0...100).contains($0) ? $0 : nil }, condition == "Good" ? "Normal" : condition)
    }
}

/// Owned by the serial sampling queue. Power changes and wake invalidate its fast caches.
final class HardwareReader {
    private let report = HealthReport()
    private var power = Hardware()
    private var disk: MMStorageHealth?
    private var nextPower = 0.0
    private var nextSSD = 0.0
    private var nextCPU = 0.0
    private var smc: UInt32 = 0
    private var mean: Double?
    private var previous: String?

    func invalidatePower() { nextPower = 0 }

    deinit { MMCloseSMC(&smc) }

    func closeSensors() {
        MMCloseSMC(&smc)
        mean = nil
        nextCPU = 0
    }

    func invalidate() {
        nextPower = 0
        closeSensors()
        nextSSD = 0
        previous = nil
    }

    func read(detail: String?) -> Hardware {
        let now = ProcessInfo.processInfo.systemUptime
        let enteringBattery = detail == "battery" && previous != detail
        previous = detail
        if now >= nextPower || enteringBattery {
            power = Self.readPower(includePack: detail == "battery")
            nextPower = now + (detail == "battery" ? 5 : 15)
        }
        var snapshot = power
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: snapshot.thermal = "Nominal"
        case .fair: snapshot.thermal = "Fair"
        case .serious: snapshot.thermal = "Serious"
        case .critical: snapshot.thermal = "Critical"
        @unknown default: break
        }
        if detail != nil, (26...27).contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion),
           !UserDefaults.standard.bool(forKey: "disableSMC") {
            if now >= nextCPU {
                let result = MMReadM1ProMean(&smc)
                mean = result.isFinite ? result : nil
                nextCPU = now + (mean == nil ? 60 : 0.8)
            }
            snapshot.cpuTemp = mean
        } else if smc != 0 {
            closeSensors()
        }
        // Keep a confirmed warning visible when leaving the disk panel. Recheck only
        // while visible. Healthy disks cost nothing outside their detail panel.
        if detail == "disk" || (detail != nil && (disk?.warning ?? 0) != 0) {
            if now >= nextSSD {
                var values = MMStorageHealth()
                disk = MMReadInternalSSD(&values) ? values : nil
                nextSSD = now + 60
            }
            if let disk {
                snapshot.wear = Int(disk.wear)
                snapshot.spare = disk.spare <= 100 ? Int(disk.spare) : nil
                snapshot.warning = Int(disk.warning)
                if (230...450).contains(disk.kelvin) { snapshot.ssdTemp = Double(disk.kelvin) - 273.15 }
            }
        }
        if detail == "battery", snapshot.charge != nil {
            let (capacity, condition) = report.current(refresh: enteringBattery)
            snapshot.capacity = capacity
            snapshot.condition = condition ?? snapshot.condition
        }
        return snapshot
    }

    private static func readPower(includePack: Bool) -> Hardware {
        var result = Hardware()
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return result }
        for source in sources {
            guard let item = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  item[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  item[kIOPSIsPresentKey] as? Bool != false else { continue }
            result.applyPower(item)
            if includePack {
                // Recent systems moved temperature and detailed capacity into a child service.
                for name in ["AppleSmartBattery", "AppleSmartBatteryPack"] {
                    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(name))
                    guard service != 0 else { continue }
                    defer { IOObjectRelease(service) }
                    func property(_ key: String) -> Any? {
                        IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
                    }
                    if name == "AppleSmartBattery" {
                        var fields: [String: Any] = [:]
                        for key in ["CycleCount", "DesignCycleCount9C", "Temperature", "AppleRawMaxCapacity", "DesignCapacity"] {
                            fields[key] = property(key)
                        }
                        result.applyBattery(fields)
                    }
                    if let fields = property("BatteryData") as? [String: Any] { result.applyBattery(fields) }
                }
            }
            break
        }
        return result
    }
}
