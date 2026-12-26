import Foundation

func testNetwork() {
    var window = TrafficWindow()
    let start = Date(timeIntervalSince1970: 300)
    func fixture(_ time: Double, _ download: UInt64, _ upload: UInt64) -> Traffic {
        var result = Traffic()
        window.update(&result, counters: InterfaceCounter(received: download, sent: upload),
                      time: time, date: start.addingTimeInterval(time))
        return result
    }
    let initial = fixture(0, 4_294_967_290, 800)
    precondition(initial.down == nil && initial.up == nil)
    let next = fixture(0.5, 4_294_967_300, 850)
    precondition(next.down == 20 && next.up == 100 && next.received == 10 && next.sent == 50)
    let later = fixture(5.5, 4_294_968_300, 850)
    precondition(later.down == 200 && later.up == 0 && later.received == 1010 && later.since == start)
    let restart = fixture(6, 1, 2)
    precondition(restart.down == nil && restart.sent == 0 && restart.since == start.addingTimeInterval(6))
    precondition(fixture(26, 9000, 9000).down == nil)
    precondition(fixture(26, 9500, 9100).up == nil)

    let good = Data(#"{"dl_throughput":215000000,"ul_throughput":15400000,"base_rtt":22.1}"#.utf8)
    precondition(SpeedTest.summary(good) == "↓ 215.0  ↑ 15.4 Mbps · 22 ms")
    for malformed in ["", "{}", #"{"error_domain":"Offline","dl_throughput":12,"ul_throughput":2}"#,
                      #"{"dl_throughput":-1,"ul_throughput":42}"#] {
        precondition(SpeedTest.summary(Data(malformed.utf8)) == "Speed test incomplete")
    }

    // Observe only existing traffic. Skip the rate check when there is no physical route.
    let reader = NetworkReader()
    var baseline = reader.read(detail: false)
    for _ in 0..<40 where baseline.name == "Checking…" {
        Thread.sleep(forTimeInterval: 0.05)
        baseline = reader.read(detail: false)
    }
    precondition(baseline.name != "Checking…")
    if !baseline.interface.isEmpty {
        // A path update can reset counters even when the interface name
        // stays the same. Require a stable sample pair before checking rates.
        var live = baseline
        for _ in 0..<8 {
            baseline = live
            Thread.sleep(forTimeInterval: 0.25)
            live = reader.read(detail: false)
            if baseline.since == live.since || baseline.interface != live.interface { break }
        }
        if baseline.interface == live.interface {
            precondition(live.down?.isFinite == true && live.up?.isFinite == true)
            precondition(live.since == baseline.since)
            precondition(live.ssid == nil && live.security == nil)
        }
    }
    reader.reset()
    let reset = reader.read(detail: false)
    precondition(reset.down == nil && reset.received == 0)
}
