import AppKit

// Exercise the real foreground layer updates with deterministic, private fixtures.
func testSurface() {
    let v=Surface()
    v.data.at=Date()
    v.data.m=Metrics(user:24,system:10,total:16<<30,active:6<<30,wired:1<<30,
                     pressure:"Normal",chip:"Apple M1 Pro",hasVM:true)
    v.data.d.total=500_000_000_000
    v.data.d.free=200_000_000_000
    v.data.h.charge=92
    v.data.h.thermal="Nominal"
    v.data.h.power="On battery"
    v.data.n.name="Wi-Fi"
    v.data.n.down=200
    v.data.n.up=300
    func sample(_ time:Double) {
        v.data.history.append(PointSample(time:time,user:v.data.m.user,system:v.data.m.system,
                                         down:v.data.n.down,up:v.data.n.up,route:v.data.n.since))
        v.rebuild()
        v.updateLayer()
    }
    func tile(_ r:R) -> CALayer {
        guard let part=v.layer?.sublayers?.first(where:{$0.frame==v.convertToLayer(r) && !$0.isHidden})
        else { fatalError("Missing dashboard layer") }
        return part
    }
    func image(_ part:CALayer) -> AnyObject {
        guard let contents=part.contents else { fatalError("Missing dashboard image") }
        return contents as AnyObject
    }
    func plot(_ part:CALayer) -> CGPath {
        guard let line=part.sublayers?.compactMap({$0 as? CAShapeLayer}).first,
              let path=line.path else { fatalError("Missing line in plot") }
        return path
    }
    sample(1)
    let background=v.layer!
    let screen=tile(Overview.display), network=tile(Overview.duplex)
    let arc=tile(R(x:28,y:174,width:76,height:76))
    let ram=tile(R(x:28,y:196,width:76,height:39))
    let first=image(background), cpu1=plot(screen), net1=plot(network)
    let mask=arc.mask as! CAShapeLayer
    let ram1=image(ram), arc1=mask.strokeEnd
    sample(2)
    precondition(image(background) === first)
    precondition(plot(screen) !== cpu1 && plot(network) !== net1)
    precondition(plot(screen).boundingBoxOfPath.width > 0)
    precondition(plot(network).boundingBoxOfPath.width > 0)
    precondition(mask.strokeEnd == arc1 && image(ram) === ram1)

    // One page does not change the rounded label. The arc still uses the exact ratio.
    v.data.m.active+=16384
    sample(3)
    precondition(mask.strokeEnd > arc1 && image(ram) === ram1)
    v.data.m.active+=1<<30
    sample(4)
    precondition(image(ram) !== ram1)
    let ram2=image(ram)
    v.hover=CGPoint(x:60,y:220)
    v.updateLayer()
    let highlighted=image(background)
    precondition(highlighted !== first && image(ram) === ram2)
    v.hover.x+=5
    sample(5)
    precondition(image(background) === highlighted)
    v.paused=true
    v.rebuild()
    v.updateLayer()
    precondition(image(background) !== highlighted && v.accessibilityLabel()=="Paused")

    v.viewDidChangeBackingProperties()
    v.updateLayer()
    precondition(image(ram) !== ram2)
    let ram3=image(ram)
    v.viewDidChangeEffectiveAppearance()
    v.updateLayer()
    precondition(image(ram) !== ram3)
    v.page = .memory
    v.rebuild()
    v.updateLayer()
    precondition(screen.isHidden && network.isHidden && ram.contents == nil)
    v.page=nil
    v.paused=false
    v.data.n.since=v.data.n.since.addingTimeInterval(1)
    sample(6)
    precondition(!screen.isHidden && !network.isHidden && ram.contents != nil)
    // A changed route resets the visible traffic trace, preserving CPU history.
    precondition(plot(network).boundingBoxOfPath.width == 0 && plot(screen).boundingBoxOfPath.width > 0)
    v.data.history.removeAll()
    v.rebuild()
    v.updateLayer()
    precondition(screen.isHidden && network.isHidden)
    sample(7)
    precondition(!screen.isHidden && !network.isHidden)
    print("Dashboard plots, precise gauge changes, hover, pause, display and navigation checks passed")
}
