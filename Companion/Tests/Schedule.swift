import Foundation

@main enum ScheduleTests {
    static func main() {
        let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func minutes(_ age: TimeInterval?, low: Bool = false, mac: Bool = false, misses: Int = 0) -> Int {
            let since = age.map { now.addingTimeInterval(-$0) }
            return Int(WidgetSchedule.delay(now: now, interaction: since, lowPower: low,
                                            macOnLowBattery: mac, misses: misses) / 60)
        }
        precondition(minutes(nil) == 15 && minutes(-30) == 15)
        precondition(minutes(0) == 5 && minutes(1199) == 5 && minutes(1200) == 15)
        precondition(minutes(0, low: true) == 30 && minutes(0, mac: true) == 30)
        precondition(minutes(nil, low: true) == 30)
        precondition([1,2,3,4,10].map { minutes(5, misses: $0) } == [15,30,60,60,60])
        precondition(minutes(10, low: true, misses: 1) == 30)
        precondition(WidgetSchedule.recent(now.addingTimeInterval(-14), within: WidgetSchedule.reuse, now: now))
        precondition(!WidgetSchedule.recent(now.addingTimeInterval(-15), within: WidgetSchedule.reuse, now: now))
        // A widget fetch must not extend its own accelerated window.
        var elapsed = 0
        var runs = [Int]()
        while elapsed < 60 {
            elapsed += minutes(Double(elapsed) * 60)
            if elapsed < 60 { runs.append(elapsed) }
        }
        precondition(runs == [5,10,15,20,35,50])
        print("Verified active and idle cadence, duplicate window, power saving and offline backoff.")
    }
}
