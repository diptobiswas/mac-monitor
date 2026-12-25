import Foundation

func testMetrics() {
    let baseline = HostTicks(user: .max - 4, system: 6, idle: 10, nice: 2)
    let next = HostTicks(user: 5, system: 11, idle: 30, nice: 7)
    precondition(baseline.load(since: baseline) == nil)
    let load = next.load(since: baseline)!
    precondition(load.0 == 37.5 && load.1 == 12.5)

    let uuid = UUID()
    func sample(_ path: String, _ pid: Int32, _ start: UInt64, _ cpu: UInt64) -> ProcessSample {
        ProcessSample(identity: .init(pid: pid, start: start, executable: uuid), cpu: cpu,
                      energy: 0, memory: 0, sampledAt: cpu, label: .init(path: path, pid: pid))
    }
    let app = sample("/Apps/App.app/Contents/MacOS/App", 11, 40, 71)
    let helper = sample("/Apps/App.app/Contents/Frameworks/Help.app/Contents/MacOS/Help", 12, 55, 0)
    let worker = sample("/usr/bin/Help", 13, 80, 0)
    precondition(app.share(since: sample("", 11, 40, 51), cores: 10) == 10)
    precondition(app.share(since: sample("", 11, 30, 51), cores: 10) == nil)
    precondition(app.share(since: sample("", 11, 40, 72), cores: 10) == nil)
    var ranking = ConsumerRanking()
    ranking.insert(helper, value: 10)
    ranking.insert(worker, value: 15)
    ranking.insert(app, value: 12)
    ranking.insert(sample("/Else/App.app/Contents/MacOS/App", 14, 55, 0), value: 2)
    let rows = ranking.rows("cpu")
    precondition(rows.count == 3 && rows[0].value == 22 && rows[0].name == "App")
    precondition(rows[0].breakdown.count == 2 && rows[1].appPath == nil)
    // Late helpers can move their owner from below the cutoff to first place.
    // Equal individual values retain the deterministic PID tie-break.
    var crowded = ConsumerRanking()
    crowded.insert(app, value: 1)
    for pid: Int32 in [35, 34, 31, 33, 32, 30] {
        crowded.insert(sample("/usr/bin/job\(pid)", pid, 1, 0), value: 10)
    }
    crowded.insert(worker, value: .nan)
    crowded.insert(helper, value: 10)
    let leaders = crowded.rows("memory")
    precondition(leaders.map(\.name) == ["App", "job30", "job31", "job32", "job33"])
    precondition(leaders[0].value == 11 && leaders[0].breakdown[0].hasPrefix("Help · 12"))

    let python = "/Library/Frameworks/Python.framework/Resources/Python.app/Contents/MacOS/Python"
    let firstJob = ProcessLabel(path:python,pid:71,workingDirectory:"/Users/test/Library/Application Support/Example/runtime")
    let secondJob = ProcessLabel(path:python,pid:72,workingDirectory:"/Users/test/Library/Application Support/Utility")
    let standalone = ProcessLabel(path:python,pid:73,workingDirectory:"/Users/test/Documents/private")
    precondition(firstJob.executable == "Example · Python" && secondJob.executable == "Utility · Python")
    precondition(firstJob.appPath == nil && secondJob.appPath == nil && standalone.executable == "Python · PID 73")
    let nested = "/Users/test/Library/Application Support/Projects/Demo/private/subfolder"
    precondition(ProcessLabel.supportName(nested, projectFolder: nil) == "Projects")
    precondition(ProcessLabel.supportName(nested, projectFolder: "Projects") == "Demo")
    precondition(ProcessLabel.supportName("/Library/Application Support/Projects", projectFolder: "Projects") == nil)
    let tool = ProcessLabel(path:"/tools/Converter/bin/python",pid:75,workingDirectory:nested)
    precondition(tool.executable == "Converter · Python")
    let embedded = ProcessLabel(path:"/Apps/Editor.app/Contents/MacOS/python",pid:74,workingDirectory:"/")
    precondition(embedded.appPath == "/Apps/Editor.app")
    var split = ConsumerRanking()
    for (i,label) in [firstJob,secondJob].enumerated() {
        let id = ProcessIdentity(pid:Int32(71+i),start:1,executable:uuid)
        split.insert(ProcessSample(identity:id,cpu:1,energy:0,memory:1,sampledAt:0,label:label),value:Double(100-i))
    }
    precondition(split.rows("memory").map(\.name) == [firstJob.executable,secondJob.executable])

    var energy = EnergyWindow()
    energy.append([app.identity: 5], duration: 5)
    energy.append([app.identity: 14], duration: 7)
    precondition(energy.seconds == 10 && energy.watts(app.identity) == 1.7)
    energy.append([:], duration: 11)
    precondition(energy.seconds == 0 && energy.watts(app.identity) == nil)

    let reader = MetricsReader()
    let first = reader.read(rank: nil)
    precondition(first.user == nil && first.swapRate == nil && first.scanned == 0)
    precondition(first.total > 0 && first.uptime > 0 && first.hasVM && first.hasSwap)
    precondition(first.wired > 0 && first.active > 0 && !first.chip.isEmpty)
    let memory = reader.read(rank: "memory")
    precondition(memory.readable > 0 && memory.scanned >= memory.readable && !memory.rows.isEmpty)
    precondition(memory.rows.count <= 5)
    // Two rapid Mach reads may return the very same host counters. Exercise
    // the actual open-panel cadence and keep the zero-delta fixture above.
    Thread.sleep(forTimeInterval: 1)
    let cpu = reader.read(rank: "cpu")
    precondition(cpu.user != nil && cpu.system != nil && cpu.swapRate != nil)
    precondition(cpu.user! + cpu.system! <= 100.0001)
    precondition(!cpu.rows.isEmpty && cpu.rows.allSatisfy { $0.value > 0 && $0.value <= 101 })
    let battery = reader.read(rank: "battery")
    precondition(battery.rows.isEmpty && battery.energyInterval == 0)
    Thread.sleep(forTimeInterval: 0.25)
    let warmed = reader.read(rank: "battery")
    precondition(warmed.energyInterval > 0 && warmed.rows.allSatisfy { $0.value > 0 })
    reader.clearRanking()
    precondition(reader.read(rank: "battery").energyInterval == 0)
    reader.reset()
    let resumed = reader.read(rank: "cpu")
    precondition(resumed.rows.isEmpty && resumed.user == nil && resumed.swapRate == nil)
    precondition(reader.read(rank: nil).scanned == 0)
    precondition(reader.read(rank: "cpu").rows.isEmpty)
}
