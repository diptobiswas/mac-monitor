// Record the open panel and the sampler as a single product. No window contents,
// private paths, command lines or unrelated process names are captured in the log.
import CoreGraphics
import Darwin
import Foundation

struct Usage {
    let start, memory, processor, wakes: UInt64
    init?(_ pid: pid_t) {
        var x = rusage_info_v6()
        let status = withUnsafeMutablePointer(to:&x) {
            $0.withMemoryRebound(to:rusage_info_t?.self,capacity:1) {
                proc_pid_rusage(pid,RUSAGE_INFO_V6,$0)
            }
        }
        guard status == 0 else {return nil}
        start=x.ri_proc_start_abstime
        memory=x.ri_phys_footprint
        processor=x.ri_user_time+x.ri_system_time
        wakes=x.ri_interrupt_wkups
    }
}

func executable(_ pid:pid_t) -> String? {
    var bytes=[CChar](repeating:0,count:4096)
    guard proc_pidpath(pid,&bytes,UInt32(bytes.count))>0 else {return nil}
    return String(cString:bytes)
}
func children(_ pid:pid_t) -> [pid_t]? {
    var list=[pid_t](repeating:0,count:128)
    let n=proc_listchildpids(pid,&list,Int32(list.count*4))
    guard n>=0, n<list.count else {return nil}
    return Array(list.prefix(Int(n))).sorted()
}

struct Row {
    let time: Double
    let values: [Usage]
    let pids: [pid_t]
}

func report(_ name:String,_ indices:[Int],_ rows:[Row]) {
    let start=rows.first!, end=rows.last!, seconds=end.time-start.time
    let values = rows.map { r in indices.reduce(UInt64(0)){$0+r.values[$1].memory} }.sorted()
    let median=Double(values[(values.count-1)/2]+values[values.count/2])/2
    let p95=values[(95*values.count-1)/100]
    var scale=mach_timebase_info_data_t()
    mach_timebase_info(&scale)
    let ticks=indices.reduce(UInt64(0)){$0+end.values[$1].processor-start.values[$1].processor}
    let wakes=indices.reduce(UInt64(0)){$0+end.values[$1].wakes-start.values[$1].wakes}
    let cpu=Double(ticks)*Double(scale.numer)/Double(scale.denom)/1e9/seconds
    print(name, "samples",rows.count, "elapsed",seconds,"median_bytes",Int(median),
          "p95_bytes",p95, "max_bytes",values.last!, "cpu_pct",cpu*100,"wakes_s",Double(wakes)/seconds)
}

let args=CommandLine.arguments
guard args.count==5, ["open","closed","solo","visible"].contains(args[1]),
      let owner=pid_t(args[2]), owner>0, let reference=pid_t(args[3]),
      let length=Int(args[4]),(1...3600).contains(length),
      let path=executable(owner), path.hasSuffix("/MacMonitor") else {
    print("Usage: dashboards open|closed|visible|solo STATUS_PID MENU_PID_OR_0 SECONDS")
    exit(2)
}
let paired=args[1]=="open" || args[1]=="closed"
let visible=args[1]=="open" || args[1]=="visible"
guard !paired || executable(reference)?.hasSuffix("/CleanMyMac_5_Menu")==true else {exit(2)}
let t0=ProcessInfo.processInfo.systemUptime
var rows=[Row]()
var step=0
while step <= length+240 {
    let next=t0+Double(step)
    Thread.sleep(forTimeInterval:max(0,next-ProcessInfo.processInfo.systemUptime))
    step+=1
    let now=ProcessInfo.processInfo.systemUptime
    guard let ids=children(owner),let all=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else {exit(3)}
    func bounds(_ id:pid_t) -> [CGRect] {
        all.compactMap { item -> CGRect? in
            guard (item[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value==id,
                  let info=item[kCGWindowBounds as String] as? [String:CGFloat],
                  let w=info["Width"], let h=info["Height"], w>100, h>100 else {return nil}
            return CGRect(x:info["X"] ?? 0,y:info["Y"] ?? 0,width:w,height:h)
        }
    }
    let our=([owner]+ids).flatMap{bounds($0)}
    let other=paired ? bounds(reference):[]
    let status=([owner]+ids)+(paired ? [reference]:[])
    let stats=status.compactMap(Usage.init)
    let oursReady=visible ? ids.count==1 && executable(ids[0])==path && our.count==1 &&
        our[0].width==360 && our[0].height==462 : ids.isEmpty && our.isEmpty
    let otherReady = !paired || (visible ? other.count==1 && (390...475).contains(other[0].width)
        && other[0].height>=380 && !(our.first?.intersects(other[0]) ?? false) : other.isEmpty)
    let same=rows.last.map{$0.pids==status && $0.values.map(\.start)==stats.map(\.start) && now-$0.time<1.5} ?? true
    if !same || now-next>0.45 || !oursReady || !otherReady || stats.count != status.count {
        rows.removeAll()
    } else {
        rows.append(Row(time:now,values:stats,pids:status))
    }
    print(Int(Date().timeIntervalSince1970),rows.count,status,stats.map(\.memory),our,other)
    fflush(stdout)
    if rows.count>=length+1 {
        report("MacMonitor",visible ? [0,1] : [0],rows)
        if paired {report("CleanMyMac_Menu",[status.count-1],rows)}
        exit(0)
    }
}
exit(4)
