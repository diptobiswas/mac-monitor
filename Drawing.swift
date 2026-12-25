import AppKit

typealias R = NSRect
typealias Color = NSColor
extension NSColor {
    convenience init(_ hex:Int, _ a:CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex>>16)&255)/255, green: CGFloat((hex>>8)&255)/255, blue: CGFloat(hex&255)/255, alpha:a)
    }
}
let ink = Color.labelColor, sub = Color.secondaryLabelColor, muted = Color.secondaryLabelColor
let mint = Color.systemGreen, ice = Color.systemBlue, iris = Color.systemIndigo, sky = Color.systemTeal
let rose = Color.systemOrange, gold = Color.systemOrange, edge = Color.separatorColor
let tint = Color.labelColor.withAlphaComponent(0.055)
func line(_ y:CGFloat,_ x:CGFloat=18,_ w:CGFloat=324) {
    box(R(x:x,y:y,width:w,height:0.5),edge,0)
}
func bytes(_ amount:UInt64?, ram:Bool = false) -> String {
    guard let amount else { return "—" }
    let base = ram ? 1024.0 : 1000.0
    let units = ram ? ["B","KiB","MiB","GiB","TiB"] : ["B","KB","MB","GB","TB"]
    var n = Double(amount), i = 0
    while n >= base && i < 4 { n /= base; i += 1 }
    return String(format: i == 0 || n >= 100 ? "%.0f" : i >= 3 ? "%.2f" : "%.1f",n) + " " + units[i]
}
func rate(_ v:Double?) -> String { v.map{bytes(UInt64(max(0,$0)))+"/s"} ?? "—" }
func percent(_ v:Double?, precise:Bool = false) -> String {
    v.map{String(format:precise ? "%.1f%%" : "%.0f%%",$0)} ?? "—"
}
func temp(_ v:Double?) -> String { v.map{String(format:"%.0f°C",$0)} ?? "—" }
func clockText(_ date:Date) -> String { date.formatted(date:.omitted,time:.shortened) }

func box(_ r:R, _ fill:Color, _ radius:CGFloat=14, stroke:Color?=nil, width:CGFloat=1) {
    let path = NSBezierPath(roundedRect:r,xRadius:radius,yRadius:radius)
    fill.setFill(); path.fill()
    if let stroke { stroke.setStroke(); path.lineWidth=width; path.stroke() }
}
private func paragraph(_ alignment:NSTextAlignment) -> NSParagraphStyle {
    let style=NSMutableParagraphStyle()
    style.alignment=alignment
    style.lineBreakMode = .byTruncatingTail
    return style.copy() as! NSParagraphStyle
}
private let paragraphs:[NSTextAlignment:NSParagraphStyle] = [
    .left:paragraph(.left), .center:paragraph(.center), .right:paragraph(.right)
]
func label(_ s:String,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ size:CGFloat = 13,
           _ color:Color = ink,_ weight:NSFont.Weight = .regular,_ align:NSTextAlignment = .left,
           numeric:Bool=false) {
    let font = numeric ? NSFont.monospacedDigitSystemFont(ofSize:size,weight:weight) : NSFont.systemFont(ofSize:size,weight:weight)
    let style=paragraphs[align] ?? paragraph(align)
    (s as NSString).draw(in:R(x:x,y:y,width:w,height:ceil(size*1.45)),withAttributes:[.font:font,.foregroundColor:color,.paragraphStyle:style])
}
private var glyphs = [String:NSImage]()
func sf(_ name:String,_ x:CGFloat,_ y:CGFloat,_ size:CGFloat,_ color:Color) {
    let key = name + String(Int(size)) + String(color.hash) + NSAppearance.currentDrawing().name.rawValue
    let frame=R(x:x,y:y,width:size,height:size)
    if let cached=glyphs[key] {
        cached.draw(in:frame,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        return
    }
    let config = NSImage.SymbolConfiguration(pointSize:size,weight:.medium).applying(.init(paletteColors:[color]))
    guard let image=NSImage(systemSymbolName:name,accessibilityDescription:nil)?.withSymbolConfiguration(config) else {return}
    let ratio=min(size/image.size.width,size/image.size.height)
    let w=image.size.width*ratio,h=image.size.height*ratio
    let result=NSImage(size:frame.size)
    result.lockFocus()
    image.draw(in:R(x:(size-w)/2,y:(size-h)/2,width:w,height:h))
    result.unlockFocus()
    glyphs[key] = result
    result.draw(in:frame,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
}
func bar(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ progress: Double,_ color:Color) {
    box(R(x:x,y:y,width:w,height:5),edge,2.5)
    if progress>0 { box(R(x:x,y:y,width:w*min(progress,1),height:5),color,2.5) }
}
func ring(_ x:CGFloat,_ y:CGFloat,_ segments:[(Double,Color)],_ center:String,_ note:String, segmented:Bool=false) {
    let ctx=NSGraphicsContext.current!.cgContext
    ctx.saveGState()
    ctx.setLineWidth(12)
    func arc(_ a:Double,_ b:Double,_ color:Color) {
        guard a<b else{return}
        ctx.setStrokeColor(color.cgColor)
        ctx.addArc(center:CGPoint(x:x,y:y),radius:57,startAngle:(a*2-0.5) * .pi,endAngle:(b*2-0.5) * .pi,clockwise:false)
        ctx.strokePath()
    }
    if segmented {
        for i in 0..<50 {
            let a = Double(i)/50
            arc(a+0.0016,a+0.0184,edge)
            if let (f,c) = segments.first { arc(a+0.0016,min(f,a+0.0184),c) }
        }
    } else {
        arc(0,1,edge)
        var start=0.0
        for (value,c) in segments {
            let end=min(1,start+value)
            arc(start,end-0.003,c)
            start=end
        }
    }
    ctx.restoreGState()
    label(center,x-65,y-19,130,center.count>8 ? 16 : 19,ink,.medium,.center,numeric:true)
    label(note,x-62,y+5,124,11,sub,.regular,.center)
}
// Each trace has the same geometry in the live charts and the software
// drawing path used by detail panels and foreground snapshots.
private struct Trace {
    let line=CGMutablePath(), area=CGMutablePath(), dots=CGMutablePath()
    func add(_ points:[CGPoint],_ y:CGFloat) {
        guard let first=points.first, let end=points.last else {return}
        line.addLines(between:points)
        area.addLines(between:points)
        area.addLine(to:CGPoint(x:end.x,y:y))
        area.addLine(to:CGPoint(x:first.x,y:y))
        area.closeSubpath()
        dots.addEllipse(in:R(x:end.x-2.5,y:end.y-2.5,width:5,height:5))
    }
    func draw(_ ctx:CGContext,_ color:Color,_ rect:R) {
        ctx.saveGState()
        ctx.addPath(area)
        ctx.clip()
        let colors=[color.withAlphaComponent(0.52).cgColor,color.withAlphaComponent(0.05).cgColor] as CFArray
        if let g=CGGradient(colorsSpace:nil,colors:colors,locations:nil) {
            ctx.drawLinearGradient(g,start:CGPoint(x:0,y:rect.minY),end:CGPoint(x:0,y:rect.maxY),options:[])
        }
        ctx.restoreGState()
        ctx.setLineWidth(1.6);ctx.setStrokeColor(color.cgColor);ctx.addPath(line);ctx.strokePath()
        ctx.setFillColor(color.cgColor);ctx.addPath(dots);ctx.fillPath()
    }
}
private final class TraceLayers {
    let fill=CAGradientLayer(), cutout=CAShapeLayer(), stroke=CAShapeLayer(), dots=CAShapeLayer()
    init(_ container:CALayer) {
        fill.mask=cutout
        stroke.fillColor=nil
        stroke.lineWidth=1.6
        for part in [fill,stroke,dots] as [CALayer] {container.addSublayer(part)}
    }
    func set(_ trace:Trace,_ color:Color,_ rect:R,_ scale:CGFloat) {
        for part in [fill,cutout,stroke,dots] as [CALayer] {
            if part.contentsScale != scale {part.contentsScale=scale}
            if part.frame != rect {part.frame=rect}
        }
        if stroke.strokeColor != color.cgColor {
            fill.colors=[color.withAlphaComponent(0.52).cgColor,color.withAlphaComponent(0.05).cgColor]
            stroke.strokeColor=color.cgColor
            dots.fillColor=color.cgColor
        }
        cutout.path=trace.area
        stroke.path=trace.line
        dots.path=trace.dots
    }
}

final class PlotLayers {
    let host=CALayer()
    private let upper:TraceLayers,lower:TraceLayers
    init(_ radius:CGFloat=0) {
        host.masksToBounds=true
        host.cornerRadius=radius
        upper=TraceLayers(host)
        lower=TraceLayers(host)
    }
    fileprivate func set(_ trace:Trace,_ color:Color,_ bottom:Bool) {
        (bottom ? lower:upper).set(trace,color,host.bounds,host.contentsScale)
    }
    func update(_ history:[PointSample],_ key:String,_ scale:CGFloat) {
        if host.isHidden != history.isEmpty {host.isHidden=history.isEmpty}
        if host.contentsScale != scale {host.contentsScale=scale}
        plot(host.bounds,history:history,key:key,layers:self)
    }
}
func plot(_ rect:R, history:[PointSample], key:String, hover:CGFloat?=nil,layers:PlotLayers?=nil) {
    guard let last = history.last else{return}
    let cpu=key=="cpu" || key=="mini"
    func val(_ p:PointSample,_ bottom:Bool) -> Double? {
        if cpu { guard let u=p.user,let s=p.system else{return nil};return bottom ? s : u+s }
        guard p.route == last.route else{return nil}
        return key=="up" || (key=="duplex" && bottom) ? p.up : p.down
    }
    let peak = cpu ? 100.0 : max(1024,history.reduce(0.0){max($0,val($1,false) ?? 0,val($1,true) ?? 0)}*1.15)
    let ctx = layers == nil ? NSGraphicsContext.current?.cgContext:nil
    ctx?.saveGState()
    ctx?.clip(to:rect)
    if key != "mini" && key != "duplex" {
    for i in 0...12 {
        let x=rect.minX+rect.width*Double(i)/12
        box(R(x:x,y:rect.minY,width:0.5,height:rect.height),tint,0)
    }
    for i in 0...4 {
        box(R(x:rect.minX,y:rect.minY+Double(i)*rect.height/4,width:rect.width,height:0.5),edge,0)
    }
    }
    let duration = key=="mini" || key=="duplex" ? max(5,last.time-(history.first?.time ?? last.time)) : 60
    func xpos(_ p:PointSample)->Double {rect.maxX-(last.time-p.time)*rect.width/duration}
    for bottom in (cpu || key=="duplex" ? [false,true] : [false]) {
        let color = key=="mini" ? (bottom ? Color(0xa18dff):Color(0x52ffe1)) : (bottom || key=="up" ? rose : sky)
        var points = [CGPoint]()
        points.reserveCapacity(history.count)
        let trace=Trace()
        func finish() {
            trace.add(points,rect.maxY)
            points.removeAll(keepingCapacity:true)
        }
        for p in history {
            guard let v=val(p,bottom) else { finish(); continue }
            let x=xpos(p)
            if let prev=points.last, x-prev.x>rect.width*7/duration { finish() }
            points.append(CGPoint(x:x,y:rect.maxY-2-(rect.height-4)*min(1,v/peak)))
        }
        finish()
        if let layers {layers.set(trace,color,bottom)}
        else if let ctx {trace.draw(ctx,color,rect)}
    }
    if let hover, let p=history.min(by:{abs(xpos($0)-hover)<abs(xpos($1)-hover)}),
       abs(xpos(p)-hover)<rect.width*0.06, let v=val(p,false) {
        let t="−\(Int((last.time-p.time).rounded()))s  "+(cpu ? percent(v) : rate(v))
        let x=min(rect.maxX-120,max(rect.minX,xpos(p)-60))
        box(R(x:xpos(p),y:rect.minY,width:1,height:rect.height),ink,0)
        box(R(x:x,y:rect.minY+4,width:120,height:23),Color.windowBackgroundColor,7)
        label(t,x,rect.minY+8,120,11,ink,.semibold,.center)
    }
    ctx?.restoreGState()
}

private let laptopImage = Bundle.main.url(forResource:"Laptop",withExtension:"png").flatMap(NSImage.init(contentsOf:))
private let displayGradient=NSGradient(colors:[Color(0x0b1525),Color(0x14314c),Color(0x382d6a)])
// This fixed halo has no appearance or data dependencies. Rasterize just its
// footprint at Retina resolution once. Keep the live screen and bezel separate.
let haloBounds=R(x:-10,y:50,width:228,height:144)
private func drawHalo(_ ctx:CGContext) {
    ctx.saveGState()
    ctx.clip(to:haloBounds)
    if let glow=CGGradient(colorsSpace:nil,colors:[Color(0x36d6ec,0.22).cgColor,Color(0x7366fb,0).cgColor] as CFArray,locations:nil){
        ctx.translateBy(x:104,y:122);ctx.scaleBy(x:1,y:0.63)
        ctx.drawRadialGradient(glow,startCenter:.zero,startRadius:16,endCenter:.zero,endRadius:113,options:[.drawsBeforeStartLocation])
    }
    ctx.restoreGState()
}
private let halo:CGImage? = {
    guard let space=CGColorSpace(name:CGColorSpace.sRGB),
          let bitmap=CGContext(data:nil,width:Int(haloBounds.width)*2,height:Int(haloBounds.height)*2,
            bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)
    else {return nil}
    bitmap.scaleBy(x:2,y:2)
    bitmap.translateBy(x:-haloBounds.minX,y:-haloBounds.minY)
    drawHalo(bitmap)
    return bitmap.makeImage()
}()
func laptop() {
    let ctx=NSGraphicsContext.current!.cgContext
    if let halo {ctx.draw(halo,in:haloBounds)} else {drawHalo(ctx)}
    laptopImage?.draw(in:R(x:16,y:67,width:176,height:90),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)

    let display=Overview.display
    ctx.saveGState()
    NSBezierPath(roundedRect:display,xRadius:4,yRadius:4).addClip()
    displayGradient?.draw(in:display,angle:72)
    ctx.restoreGState()
}
func screen(_ history:[PointSample]) {
    let ctx=NSGraphicsContext.current!.cgContext
    ctx.saveGState()
    NSBezierPath(roundedRect:Overview.display,xRadius:4,yRadius:4).addClip()
    plot(Overview.display,history:history,key:"mini")
    ctx.restoreGState()
}

func dialTrack(_ x:CGFloat) {
    let ctx=NSGraphicsContext.current!.cgContext
    ctx.saveGState()
    ctx.setLineWidth(5)
    ctx.setLineCap(.round)
    ctx.addArc(center:CGPoint(x:x,y:212),radius:35,startAngle:.pi*0.76,endAngle:.pi*2.24,clockwise:false)
    ctx.setStrokeColor(ink.withAlphaComponent(0.11).cgColor);ctx.strokePath()
    ctx.restoreGState()
}
func dialValue(_ x:CGFloat,_ fraction:Double?,_ start:Color,_ end:Color) {
    let ctx=NSGraphicsContext.current!.cgContext
    let center=CGPoint(x:x,y:212)
    ctx.saveGState()
    ctx.setLineWidth(5)
    ctx.setLineCap(.round)
    let a = CGFloat.pi*0.76
    let span = CGFloat.pi*1.48
    if let fraction, fraction>0 {
        ctx.addArc(center:center,radius:35,startAngle:a,endAngle:a+span*min(1,fraction),clockwise:false)
        ctx.replacePathWithStrokedPath();ctx.clip()
        if let g=CGGradient(colorsSpace:nil,colors:[start.cgColor,end.cgColor] as CFArray,locations:nil) {
            ctx.drawLinearGradient(g,start:CGPoint(x:x-38,y:212),end:CGPoint(x:x+38,y:212),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
        }
    }
    ctx.restoreGState()
}
func dialLabel(_ x:CGFloat,_ value:String) {
    let parts=value.split(separator:" ")
    label(parts.first.map(String.init) ?? "—",x-38,value.contains(" ") ? 196:201,76,value.count>7 ? 16:18,ink,.medium,.center,numeric:true)
    if parts.count>1 {label(String(parts[1]),x-29,217,58,10,sub,.medium,.center)}
}
func dial(_ x:CGFloat,_ fraction:Double?,_ start:Color,_ end:Color,_ title:String,_ value:String,_ caption:String) {
    dialTrack(x)
    dialValue(x,fraction,start,end)
    dialLabel(x,value)
    label(title,x-54,249,108,13,ink,.medium,.center)

    label(caption,x-54,268,108,12,sub,.regular,.center)
}
