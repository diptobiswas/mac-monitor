import AppKit

func testPanelStream() {
    let encoder = JSONEncoder(), decoder = JSONDecoder()
    var current = Snapshot(), replica = Snapshot()
    var last: Double?
    func transmit(_ points: Int) {
        let wire = PanelSample(current, previous:last)
        precondition(wire.snapshot.history.count == points)
        let bytes = try! encoder.encode(wire)
        let update = try! decoder.decode(PanelSample.self, from:bytes)
        replica = update.resolved(after:replica)
        last = current.history.last?.time
        precondition(replica.history.count == current.history.count)
        for (a,b) in zip(replica.history,current.history) {
            precondition(a.time == b.time && a.user == b.user && a.system == b.system &&
                         a.down == b.down && a.up == b.up && a.route == b.route)
        }
        precondition(replica.busy == current.busy)
    }
    func append(_ stamp: Int) {
        current.busy = stamp
        current.history.append(PointSample(time:Double(stamp), user:Double(stamp%21), system:3,
            down:stamp % 5 == 0 ? nil : 145.2, up:Double(stamp*800),
            route:Date(timeIntervalSinceReferenceDate:stamp > 60 ? 102 : 5)))
        current.history.removeAll { Double(stamp)-$0.time > 60 }
    }
    for t in stride(from:0,to:61,by:5) { append(t) }
    transmit(13)
    for t in 61...150 { append(t); transmit(1) }
    transmit(0)  // Settings, pause, or a job update without another sample.
    append(151); append(152); transmit(61)  // Coalesced update.
    current.history.removeAll()
    transmit(0)
    append(200); transmit(1)
    append(201); last=nil; transmit(2)  // New panel.

    // Settings and job progress can replay a frame. Preserve the process
    // sample on replay, but don't keep it on the next overview tick.
    let details = PanelDetails()
    func prepare(_ data:Snapshot, paused:Bool = false) -> Snapshot {
        let prefs = PanelPreferences(low:10,quiet:false)
        let frame = PanelFrame.update(PanelSample(data,previous:nil),prefs,paused,false,false,nil,nil)
        guard case .update(let output, _, _, _, _, _, _) = details.prepare(frame)
        else { fatalError("Missing prepared snapshot") }
        return output.snapshot
    }
    current.at = Date()
    current.detailPage = .memory
    current.ranking = .memory
    let ranked = prepare(current)
    precondition(!ranked.m.rows.isEmpty && current.m.rows.isEmpty)
    let replay = prepare(current, paused:true)
    precondition(replay.m.rows.map(\.value) == ranked.m.rows.map(\.value))
    current.at.addTimeInterval(1)
    current.volumeRevision += 1
    current.detailPage = nil
    current.ranking = nil
    precondition(prepare(current).m.rows.isEmpty)

    // Never run an actual network test here.
    let app=App()
    app.runSpeedTest(start:false)
    precondition(!app.testing)
    app.paused=true
    app.runSpeedTest(start:true)
    precondition(!app.testing)
    precondition(App.menuImage(paused:true).isTemplate && App.menuImage(paused:false).isTemplate)
    print("Passed panel history, reset, replay, menu images and delayed speed cancellation")
}
