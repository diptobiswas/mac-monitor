import Foundation

func testHardware() {
    var charging = Hardware()
    charging.applyPower(["Power Source State": "AC Power", "Current Capacity": 400,
                         "Max Capacity": 500, "Is Charging": true, "Time to Full Charge": 74,
                         "DesignCycleCount": 300])
    precondition(charging.charge == 80 && charging.power == "Charging")
    precondition(charging.remaining == "1h 14m to full" && charging.limit == nil)
    charging.applyBattery(["CycleCount": 351, "DesignCycleCount9C": 1000,
                           "Temperature": 3412.0, "AppleRawMaxCapacity": 6723.0, "DesignCapacity": 8694.0])
    precondition(charging.cycles == 351 && charging.limit == 1000 && charging.batteryTemp == 34.12)
    precondition(charging.rawCapacity.map { abs($0 - 77.3292) < 0.001 } == true && charging.capacity == nil)

    var battery = Hardware()
    battery.applyPower(["Power Source State": "Battery Power", "Time to Empty": 27, "Temperature": 32.0])
    precondition(battery.remaining == "27m left" && battery.batteryTemp == 32)
    var paused = Hardware()
    paused.applyPower(["Power Source State": "AC Power", "Is Charging": false, "Is Charged": false,
                       "Time to Full Charge": 24, "Current Capacity": 80, "Max Capacity": 100])
    precondition(paused.power == "Not charging" && paused.remaining == nil && paused.charge == 80)
    var unknown = Hardware()
    unknown.applyPower(["Current Capacity": 1, "Max Capacity": 0, "Time to Empty": -1])
    unknown.applyBattery(["CycleCount": -1, "DesignCapacity": 0.0, "Temperature": 9999.0])
    precondition(unknown == Hardware())

    let good = #"{"SPPowerDataType":[{},{"sppower_battery_health_info":{"sppower_battery_health_maximum_capacity":"81%","sppower_battery_health":"Good"}}]}"#
    precondition(HealthReport.parse(Data(good.utf8)) == (81, "Normal"))
    for invalid in ["", "{}", good.replacingOccurrences(of: "81%", with: "255%")] {
        precondition(HealthReport.parse(Data(invalid.utf8)).0 == nil)
    }
    let reader = HardwareReader()
    let hidden = reader.read(detail: nil)
    precondition(hidden.cpuTemp == nil && hidden.ssdTemp == nil && hidden.capacity == nil)
    let disk = reader.read(detail: "disk")
    precondition(disk.ssdTemp == reader.read(detail: "disk").ssdTemp)
    precondition(disk.cpuTemp.map { (0...130).contains($0) } ?? true)
    reader.invalidatePower()
    precondition(reader.read(detail: "overview").wear == ((disk.warning ?? 0) == 0 ? nil : disk.wear))
    reader.invalidate()
    precondition(reader.read(detail: nil).cpuTemp == nil)

    // Reuse a validated connection only for the current visible session. These
    // checks also exercise the unsupported-device path without assuming M1 Pro.
    if (26...27).contains(ProcessInfo.processInfo.operatingSystemVersion.majorVersion),
       !UserDefaults.standard.bool(forKey: "disableSMC") {
        var connection: UInt32 = 0
        let initial = MMReadM1ProMean(&connection)
        if initial.isFinite {
            precondition(connection != 0 && (0...130).contains(initial))
            let current = MMReadM1ProMean(&connection)
            precondition(current.isFinite ? (connection != 0 && (0...130).contains(current)) : connection == 0)
        } else {
            precondition(connection == 0)
        }
        MMCloseSMC(&connection)
        MMCloseSMC(&connection)
        precondition(connection == 0)
    }
    reader.closeSensors()
    precondition(reader.read(detail: nil).cpuTemp == nil)
}
