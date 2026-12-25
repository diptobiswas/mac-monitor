import AppKit

private let iconCache:NSCache<NSString,NSImage> = {
    let c=NSCache<NSString,NSImage>();c.countLimit=16;return c
}()
func releaseIcons() {iconCache.removeAllObjects()}
private func appIcon(_ path:String) -> NSImage {
    let key=path as NSString
    if let cached=iconCache.object(forKey:key){return cached}
    let image=NSWorkspace.shared.icon(forFile:path)
    let small=NSImage(size:NSSize(width:24,height:24),flipped:false){ r in image.draw(in:r);return true }
    // Rasterize once, so the cache doesn't retain every size of an app icon.
    var rect=R(x:0,y:0,width:24,height:24)
    if let cg=small.cgImage(forProposedRect:&rect,context:NSGraphicsContext.current,hints:nil) {
        let result=NSImage(cgImage:cg,size:rect.size);iconCache.setObject(result,forKey:key);return result
    }
    return small
}
extension Surface {
    func pair(_ x:CGFloat,_ name:String,_ value:String,_ note:String,_ color:Color = ink) {
        label(name,x,207,153,12,sub)
        label(value,x,223,153,16,color,.medium,numeric:true)
        label(note,x,245,153,11,sub)
    }
    func legend(_ y:CGFloat,_ title:String,_ value:String,_ color:Color) {
        box(R(x:169,y:y+5,width:7,height:7),color,3.5)
        label(title,183,y,105,12,sub)
        label(value,258,y,84,12,ink,.medium,.right,numeric:true)
    }
    func drawStats(_ page:Page) {
        let m=data.m,h=data.h
        let column:String
        switch page {
        case .cpu:
            let chart=R(x:19,y:64,width:207,height:102)
            plot(chart,history:data.history,key:"cpu",hover:chart.contains(hover) ? hover.x:nil)
            label("60s ago",19,173,78,11,muted);label("Now",165,173,60,11,muted,.regular,.right)
            for (i,row) in [("Idle",data.load.map{100-$0},muted),("User",m.user,sky),("System",m.system,rose)].enumerated(){
                let y=60+CGFloat(i)*45
                box(R(x:248,y:y+5,width:7,height:7),row.2,3.5)
                label(row.0,262,y,80,12,sub)
                label(percent(row.1,precise:true),262,y+15,80,15,ink,.medium,numeric:true)
            }
            let sec=Int(m.uptime)
            let time=sec>86400 ? "\(sec/86400)d \(sec/3600%24)h" : "\(sec/3600)h \(sec/60%60)m"
            pair(19,"Uptime",sec>0 ? time:"—","Since last restart")
            pair(190,"Core sensor mean",temp(h.cpuTemp),"Thermal  ·  "+h.thermal)
            column="Total CPU share"
        case .memory:
            let total=Double(max(1,m.total)), used=m.active+m.wired+m.compressed
            let values=[("Active",m.active,ice),("Wired",m.wired,sky),("Compressed",m.compressed,iris),("Other",m.total-min(m.total,used),muted)]
            ring(84,122,values.prefix(3).map{(Double($0.1)/total,$0.2)},m.hasVM ? bytes(used,ram:true):"—","of \(m.total/1073741824) GiB")
            for (i,row) in values.enumerated(){legend(69+30*CGFloat(i),row.0,m.hasVM ? bytes(row.1,ram:true):"—",row.2)}
            pair(19,"Memory pressure",m.pressure,"Reported by macOS",m.pressure=="Normal" ? ink:gold)
            pair(190,"Swap used",m.hasSwap ? bytes(m.swap,ram:true):"—","Swap out  ·  "+rate(m.swapRate))
            column="Footprint"
        default:
            let charge=h.charge.map(Double.init)
            ring(84,122,[((charge ?? 0)/100,mint)],percent(charge),"Charge",segmented:true)
            label(h.power,173,71,172,15,ink,.medium)
            label(h.source,173,92,172,12,sub)
            if let time=h.remaining {label(time,173,109,172,12,sub)}
            let count=h.cycles.map(String.init) ?? "—"
            label(count+(h.limit.map{" / \($0)"} ?? ""),173,134,172,15,ink,.medium)
            label("Charge cycles",173,155,172,12,sub)
            pair(19,"Maximum capacity",percent(h.capacity.map(Double.init)),(h.condition ?? "—")+"  ·  Raw "+percent(h.rawCapacity,precise:true))
            pair(190,"Temperature",temp(h.batteryTemp),"Battery pack")
            column="Est. power  ·  \(Int(m.energyInterval.rounded()))s"
        }
        line(198);line(267)
        label("Top consumers",19,275,167,13,ink,.semibold)
        label(frozen != nil ? "List paused":column,172,276,168,12,sub,.regular,.right)
        if rows.isEmpty {label(paused ? "Paused" : m.scanned>0 && m.readable==0 ? "No readable processes":"Collecting samples…",19,321,320,13,sub)}
        for (i,row) in rows.enumerated(){
            let y=295+33*CGFloat(i)
            if let path=row.appPath {
                appIcon(path).draw(in:R(x:18,y:y+6,width:21,height:21),from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
            } else {sf("gearshape.fill",20,y+8,17,muted)}
            label(row.name,46,y+8,186,13)
            label(usage(row.value),231,y+8,93,13,ink,.regular,.right,numeric:true)
            sf("chevron.right",331,y+12,10,muted)
        }
        label("\(m.readable) of \(m.scanned) readable   ·   Select a row for details",19,465,324,11,muted)
    }
    func drawDisk() {
        let d=data.d,h=data.h
        let fraction=1-min(1,Double(d.free ?? 0)/Double(max(1,d.total ?? 1)))
        ring(84,122,d.free == nil ? []:[(fraction,iris)],bytes(d.free),"free")
        for (i,r) in [("Capacity",d.total),("Free",d.free),("With reclaimable",d.important)].enumerated(){
            let y=69+CGFloat(i)*39
            label(r.0,167,y,172,12,sub)
            label(bytes(r.1),167,y+15,172,14,ink,.medium)
        }
        line(198);line(267)
        pair(19,"SSD endurance used",percent(h.wear.map(Double.init)),"Spare  ·  "+percent(h.spare.map(Double.init)))
        pair(190,"SSD temperature",temp(h.ssdTemp),h.warning.map{$0==0 ? "No SMART warnings":"SMART warning"} ?? "SMART unavailable")
        label("Folder sizes",19,283,176,13,ink,.semibold)
        pill(201,276,141,32,scanning ? "Cancel":"Choose folders…")
        if scanning || analysis == nil {
            sf("folder",165,333,30,muted)
            label(scanning ? "Calculating sizes…":"Select folders to see their sizes",14,376,332,14,ink,.medium,.center)
            label("Nothing is uploaded or deleted.",14,399,332,12,sub,.regular,.center)
        } else if let a=analysis {
            for (i,item) in a.categories.prefix(6).enumerated() {
                let y=315+CGFloat(i)*21
                box(R(x:21,y:y+5,width:7,height:7),[sky,rose,mint,iris,gold,muted][i],3.5)
                label(item.0,37,y,175,12,sub);label(bytes(item.1),203,y,137,12,ink,.medium,.right)
            }
            label("\(a.incomplete ? "Partial" : "Estimated")  ·  \(a.files) files  ·  \(clockText(a.date))",19,444,320,11,muted)
        }
    }
    func pill(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ height:CGFloat,_ title:String) {
        box(R(x:x,y:y,width:w,height:height),tint,height/2)
        label(title,x,y+(height-17)/2,w,13,ink,.medium,.center)
    }
    func drawNetwork() {
        let n=data.n
        sf(n.name=="Wi-Fi" ? "wifi":"network",19,59,23,ice)
        label(n.ssid ?? n.name,50,55,179,14,ink,.medium)
        label([n.interface,n.security,n.vpn ? "Tunnel":nil].compactMap{$0}.joined(separator:"  ·  "),50,75,270,12,sub)
        if n.name=="Wi-Fi" && n.ssid==nil {pill(234,54,108,32,"Wi-Fi name…")}
        let info=[n.link.map{String(format:"%.0f Mbps",$0)},n.rssi.map{"Signal \($0) dBm"},n.noise.map{"Noise \($0) dBm"}].compactMap{$0}
        label(info.isEmpty ? "Interface counters":info.joined(separator:"  ·  "),19,102,325,12,sub)
        line(128)
        for (i,key) in ["down","up"].enumerated(){
            let x=19+CGFloat(i)*171
            label(i==0 ? "Download":"Upload",x,140,150,12,sub)
            label(rate(i==0 ? n.down:n.up),x,157,150,16,ink,.medium,numeric:true)
            label(bytes(i==0 ? n.received:n.sent)+" total",x,179,150,12,sub)
            let chart=R(x:x,y:204,width:151,height:50)
            plot(chart,history:data.history,key:key,hover:chart.contains(hover) ? hover.x:nil)
        }
        label("Last 60 seconds   ·   Totals since "+clockText(n.since),15,263,330,11,muted,.regular,.center)
        line(286)
        label("Connection test",19,296,315,13,ink,.semibold)
        label(testing ? "Testing upload and download…" : speedResult ?? "Measure speed and latency under load.",19,316,324,12,sub)
        pill(18,343,324,34,testing ? "Cancel test":"Test speed…")
        label("Apple networkQuality uses the default route",14,387,332,11,muted,.regular,.center)
    }
    func drawDevices() {
        let devices=data.d.devices
        if devices.isEmpty {
            sf("externaldrive",164,61,32,muted)
            label("No drives or supported accessories",15,108,330,13,sub,.regular,.center)
        }
        for (i,d) in devices.enumerated(){
            let y=55+75*CGFloat(i)
            sf(d.url == nil ? "battery.75percent":"externaldrive.fill",19,y+20,25,sub)
            label(d.name,55,y+7,178,14,ink,.medium)
            label(d.url == nil ? percent(d.charge.map(Double.init)):bytes(d.total),237,y+8,101,13,sub,.regular,.right)
            var fraction=Double(d.charge ?? 0)/100
            if let free=d.free,let total=d.total,total>0 {fraction=1-Double(free)/Double(total)}
            bar(55,y+33,282,fraction,d.url == nil ? mint:iris)
            label(d.kind+(d.url == nil ? "":"   ·   "+bytes(d.free)+" free"),55,y+44,280,12,sub)
        }
        line(bounds.height-43)
        label("External volumes and accessory batteries",19,bounds.height-31,324,12,muted)
    }
}
