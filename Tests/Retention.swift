import AppKit

func verifyRetention(_ app: App) {
    app.checkingPanel = true
    app.security = guardFixture()
    app.listen()
    app.configure()
    let target: [Page?] = [nil,.cpu,.memory,.battery,.disk,.network,.devices,.security,nil]
    var index = 0, round = 1, samples = 0
    let limit = Int(CommandLine.arguments.last ?? "") ?? 2
    func measure(_ label: String, budget: Bool=false) {
        var info = rusage_info_v6()
        let ok = withUnsafeMutablePointer(to:&info) {
            $0.withMemoryRebound(to:rusage_info_t?.self,capacity:1) {
                proc_pid_rusage(getpid(),RUSAGE_INFO_V6,$0)
            }
        }
        precondition(ok == 0)
        print(label, info.ri_phys_footprint, "bytes")
        fflush(stdout)
        if budget { precondition(info.ri_phys_footprint < 25_000_000) }
    }
    app.checkFrame = { page, age, history, rows in
        guard index<target.count, target[index] == page, history>0 else {return}
        precondition(age < 1.25)
        if [.cpu,.memory,.battery].contains(page), rows == 0 { return }
        samples+=1
        print("frame",round,page?.rawValue ?? "overview",age,history,rows)
        fflush(stdout)
        if samples<2 {return}
        samples=0
        index+=1
        if index<target.count {
            app.remote?.send(.visit(target[index]))
        } else {
            guard let child=app.renderer else { fatalError("Missing renderer") }
            if round.isMultiple(of:2) { app.closePanel() }
            else { app.remote?.send(.closeFromPanel) }
            DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                precondition(!child.isRunning && !app.opened)
                measure("closed round \(round)", budget:true)
                if round>=limit {exit(0)}
                round+=1
                index=0
                app.presentPanel()
            }
        }
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+1) {
        measure("cold")
        app.presentPanel()
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+Double(limit*40+5)) {fatalError("Panel test timed out")}
}
