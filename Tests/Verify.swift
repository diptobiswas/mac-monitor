import AppKit

func save(_ v:Surface,_ name:String) {
    let b = v.bitmapImageRepForCachingDisplay(in:v.bounds)!
    // Offscreen AppKit captures omit the WindowServer backdrop. Check contrast
    // on both neutral system backgrounds, then inspect real glass on the Mac.
    v.cacheDisplay(in:v.bounds,to:b)
    let url=URL(fileURLWithPath:CommandLine.arguments[2]).appendingPathComponent(name+".png")
    try! b.representation(using:.png,properties:[:])!.write(to:url,options:.atomic)
}
private func testPlacement() {
    let display = R(x:0,y:52,width:1728,height:1024)
    let initial = Placement(usable:display,anchor:.zero,height:462).frame
    precondition(display.contains(initial) && initial.height==462 && initial.maxY==display.maxY-5)
    for width in [500.0,860,1440] {
        for x in [10.0,width/2,width-10] {
            let frame=R(x:0,y:0,width:width,height:560)
            let p=Placement(usable:frame,anchor:CGPoint(x:x,y:560),height:604)
            precondition(frame.contains(p.frame) && p.frame.width == Surface.width)
            precondition(p.frame.maxY <= 560)
        }
    }
}
func verify(_ a:App) {
    a.simulated=true
    testStorage()
    DispatchQueue.main.async {
        testGuard()
        testReview(a)
        testSurface()
        testPlacement()
        testHardware();testNetwork();testMetrics()
        testPanelStream()
        print("Reader and placement checks passed")
        var s=Snapshot()
        s.at=Date();s.h.thermal="Critical";s.m.pressure="Warning"
        precondition(s.status(lowSpace:10).page == .cpu)
        s.h.thermal="Nominal"
        precondition(s.status(lowSpace:10).page == .memory)
        s.m.pressure="Normal";s.d.free=7;s.d.total=100
        precondition(s.status(lowSpace:10).page == .disk && !s.status(lowSpace:5).warning)
        a.security = guardFixture()
        a.listen()
        a.show()
        func hit(_ action:Action,_ view:Surface) {
            guard let b=view.buttons.first(where:{$0.command==action}) else { fatalError("Missing action") }
            b.performClick(nil)
        }
        let all:[Page]=[.cpu,.memory,.battery,.disk,.network,.devices,.security]
        func visit(_ i:Int){
            let view=a.primary!.surface
            if i==0 {
                precondition(view.data.m.hasVM && view.data.d.total != nil)
                save(view,"overview")
            }
            if i==all.count {
                hit(.back,a.primary!.surface)
                save(view,"warmed")
                precondition(a.page==nil)
                hit(.pause,view);precondition(a.paused)
                hit(.pause,view);precondition(!a.paused)
                hit(.page(.cpu),view);hit(.back,view);precondition(a.page==nil)
                a.dismiss()
                for _ in 0..<100 {
                    autoreleasepool {a.show();a.select(.memory);a.dismiss()}
                }
                print("Passed seven panels, ranking freeze, pause, back navigation, 100 panel lifecycles")
                exit(0)
            }
            if i>0 {hit(.back,view)}
            precondition(view.buttons.allSatisfy { view.bounds.contains($0.frame) })
            for (j, b) in view.buttons.enumerated() {
                precondition(view.buttons.dropFirst(j+1).allSatisfy { !$0.frame.intersects(b.frame) })
            }
            let p=all[i]
            hit(.page(p),view)
            precondition(a.page==p && a.primary != nil)
            DispatchQueue.main.asyncAfter(deadline:.now()+3.2) {
                let detail=a.primary!.surface
                let data=detail.data
                precondition(view.data.at==data.at && data.age<2.0)
                precondition(detail.buttons.allSatisfy{detail.bounds.contains($0.frame)})
                if [.cpu,.battery,.memory].contains(p){
                    precondition(data.m.rows.count>0 && data.ranking==p)
                    detail.hover=CGPoint(x:50,y:405);detail.checkFreeze()
                    precondition(detail.frozen != nil)
                    detail.hover=CGPoint(x:-1,y:-1);detail.checkFreeze()
                    precondition(detail.frozen==nil)
                }
                save(detail,p.rawValue)

                print("Checked",p.rawValue,"age",data.age,"CPU",data.load ?? -1,"SSD",data.h.ssdTemp ?? -1,
                      "capacity",data.h.capacity ?? -1,"devices",data.d.devices.count)
                visit(i+1)
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+2.4){visit(0)}
    }
}
