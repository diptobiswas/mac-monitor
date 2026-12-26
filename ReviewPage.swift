import AppKit

// A single layout feeds the glass panel, its native buttons and VoiceOver.
// A page is rebuilt on navigation or a new result, never by the 1 Hz sampler.
struct ReviewPage {
    typealias Hit = (action:Action, rect:R, name:String, tip:String?)
    let title: String
    var backLabel = "Back to Security"
    var allowsDrop = false
    var copyText = ""
    private(set) var summary = ""
    private(set) var hits: [Hit] = []
    private var layers: [() -> Void] = []
    private var y: CGFloat = 54
    var height: CGFloat { ceil(y + 10) }
    func draw() { layers.forEach { $0() } }

    private init(_ title:String) { self.title = title }
    static func make(_ view:GuardReview, _ state:GuardState, _ paused:Bool, _ held:Bool?) -> ReviewPage? {
        var page: ReviewPage
        switch view.screen {
        case .overview: return nil
        case .finding(let id):
            guard let row = state.rows.first(where:{ $0.id == id }) else { return nil }
            page = ReviewPage(row.title)
            if let held { page.pin(held) }
            page.finding(row,view,state,paused)
        case .picker:
            page = ReviewPage("Inspect app")
            page.picker(view,state,paused)
        case .history:
            page = ReviewPage("Recent checks")
            page.text("This session · \(state.moments.count) of 12 saved",13,sub,.medium)
            for item in state.moments.reversed() {
                page.rule()
                page.text(item.date.formatted(date:.omitted,time:.standard),12,sub)
                page.text(item.summary,13,ink,.medium,icon:(item.level.glyph,item.level.color))
            }
            if state.moments.isEmpty { page.text("No checks completed yet.") }
            page.refreshButton(state,paused)
        case .privacy:
            page = ReviewPage("App permissions")
            if let held { page.pin(held) }
            page.text("Review sensitive access",19,ink,.semibold)
            page.text("Mac Monitor can’t see these grants. Pin this guide while you compare apps in System Settings → Privacy & Security.")
            for (symbol,name,detail) in [
                ("display","Screen & System Audio Recording","Keep only the apps you use to capture or share your screen or audio."),
                ("hand.raised","Accessibility & Input Monitoring","Check which tools can control your Mac or observe input."),
                ("externaldrive","Full Disk Access","Confirm why each app needs broad access to your files."),
                ("mic","Camera & Microphone","Remove access for apps you no longer use for calls or recording.")
            ] {
                page.rule()
                page.text(name,13,ink,.semibold,icon:(symbol,ice))
                page.text(detail,13,sub)
            }
            page.button("Inspect an app",.guardInspect)
        case .coverage:
            page = ReviewPage("How checks work")
            page.text("One segment per result",18,ink,.semibold)
            page.text("Warnings appear first. Tap any check to see the evidence and what you can do.")
            for (level,meaning) in [(GuardLevel.pass,"Passed"),(.info,"Information"),(.unknown,"Couldn’t verify"),(.review,"Needs review"),(.alert,"Alert")] {
                page.text(meaning,13,ink,.medium,icon:(level.glyph,level.color))
            }
            page.rule()
            page.text("Checks run every 15 minutes and after wake, network changes, app launches or changes in startup folders. Nearby events are grouped.")
            page.text("The first complete lists of startup jobs and listening services set local comparisons. Only fingerprints are saved.")
            page.text("macOS handles blocking. Checks can miss threats or short-lived changes. They don’t cover live XProtect alerts, account activity or private permissions.")
            page.button("Recent checks",.guardHistory)
        }
        return page
    }

    private mutating func pin(_ held:Bool) {
        let name = held ? "Unpin guide" : "Keep open while I work"
        hits.append((.review(.hold),R(x:306,y:9,width:42,height:34),name,name))
        layers.append {
            box(R(x:312,y:11,width:30,height:30),held ? ice.withAlphaComponent(0.15) : reviewControl,15)
            sf(held ? "pin.fill" : "pin",319,18,16,held ? reviewAccent : ink)
        }
    }

    // Measure with the same font and line-breaking options used for drawing.
    // Long unbroken file names must wrap, even on a one-item confirmation.
    private mutating func text(_ value:String, _ size:CGFloat = 14, _ color:Color = ink,
                               _ weight:NSFont.Weight = .regular, icon:(String,Color)? = nil,
                               inset:CGFloat = 20) {
        guard !value.isEmpty else { return }
        let x = inset + (icon == nil ? 0 : 24)
        let width = 360 - x - inset
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2.5
        let attrs:[NSAttributedString.Key:Any] = [.font:NSFont.systemFont(ofSize:max(13,size),weight:weight),
                                                .foregroundColor:color == sub ? reviewSecondary : color,.paragraphStyle:style]
        let options:NSString.DrawingOptions = [.usesLineFragmentOrigin,.usesFontLeading]
        let content = value as NSString
        let extent = content.boundingRect(with:NSSize(width:width,height:10000),options:options,attributes:attrs)
        let rect = R(x:x,y:y,width:width,height:ceil(extent.height)+1)
        summary += value + "\n"
        layers.append {
            if let icon { sf(icon.0,inset,rect.minY+1,15,icon.1) }
            content.draw(with:rect,options:options,attributes:attrs)
        }
        y = rect.maxY + 7
    }
    private mutating func rule() {
        let pos = y + 4
        layers.append { line(pos) }
        y += 16
    }
    private mutating func hero(_ title:String,_ caption:String,_ level:GuardLevel) {
        let top = y
        summary += "\(title). \(caption).\n"
        layers.append {
            box(R(x:19,y:top,width:44,height:44),level.color.withAlphaComponent(0.13),22)
            sf(level.glyph,29,top+10,24,level.color)
            label(title,75,top,268,18,ink,.semibold)
            label(caption,75,top+25,268,13,reviewSecondary,.medium)
        }
        y += 58
    }
    private mutating func button(_ name:String,_ action:Action,_ primary:Bool = false) {
        let r = R(x:16,y:y+2,width:328,height:35)
        pill(name,action,r,primary)
        y += 44
    }
    private mutating func pair(_ first:String,_ a:Action,_ second:String,_ b:Action) {
        pill(first,a,R(x:16,y:y+2,width:160,height:35),true)
        pill(second,b,R(x:184,y:y+2,width:160,height:35),false)
        y += 44
    }
    private mutating func pill(_ name:String,_ action:Action,_ r:R,_ primary:Bool) {
        hits.append((action,r,name,nil))
        layers.append {
            let accent = primary && action != .guardInspect
            box(r,accent ? ice.withAlphaComponent(0.14) : reviewControl,17.5)
            label(name,r.minX+6,r.minY+9,r.width-12,13,accent ? reviewAccent : ink,.semibold,.center)
        }
    }
    private mutating func pager(_ count:Int,_ index:Int,_ back:Action,_ next:Action) {
        let top = y
        for (x,dir,action,name,enabled) in [(16.0,"left",back,"Previous item",index > 0),
                                             (298.0,"right",next,"Next item",index+1 < count)] {
            let rect = R(x:x,y:top,width:46,height:30)
            if enabled { hits.append((action,rect,name,nil)) }
            layers.append {
                if enabled { box(rect,reviewControl,15) }
                sf("chevron."+dir,x+17,top+9,12,enabled ? ink : ink.withAlphaComponent(0.38))
            }
        }
        layers.append {
            label("\(index+1) of \(count)",70,top+7,220,13,reviewSecondary,.medium,.center,numeric:true)
        }
        y += 40
    }
    private mutating func refreshButton(_ state:GuardState,_ paused:Bool) {
        if paused { button("Resume monitoring",.pause,true) }
        else if state.busy { button("Cancel check",.review(.cancel)) }
        else { button("Check again",.guardRefresh,true) }
    }

    private mutating func picker(_ view:GuardReview,_ state:GuardState,_ paused:Bool) {
        if paused || state.busy || view.waitingForApp {
            text(paused ? "Monitoring is paused." : state.inspecting || view.waitingForApp ? "Checking this app’s signature…" : "A Mac check is in progress.")
            if paused || state.busy { refreshButton(state,paused) }
            return
        }
        allowsDrop = true
        layers.append {
            box(R(x:16,y:54,width:328,height:80),ice.withAlphaComponent(0.08),16,stroke:ice.withAlphaComponent(0.25))
            sf("square.and.arrow.down",168,65,24,ice)
            label("Drop one .app here",20,100,320,14,ink,.semibold,.center)
        }
        summary = "Drop one local .app here.\n"
        y += 94
        text("Pick a running app or drag one from Finder. This panel stays open. Only the signature and sealed files are checked, without launching the app.",13,sub)
        if let notice = view.notice { text(notice,13,ink,.medium) }
        if !view.apps.isEmpty {
            rule()
            text("Running apps",13,ink,.semibold)
            let pages = (view.apps.count+7)/8
            let i = min(view.index,pages-1)
            if pages > 1 { pager(pages,i,.review(.browse(i-1)),.review(.browse(i+1))) }
            for url in view.apps.dropFirst(i*8).prefix(8) {
                let clean = url.deletingPathExtension().lastPathComponent.unicodeScalars.filter {
                    CharacterSet.alphanumerics.contains($0) || " ._-".unicodeScalars.contains($0)
                }
                let name = String(clean.prefix(64))
                let top = y
                hits.append((.review(.inspect(url)),R(x:14,y:top,width:332,height:34),"Inspect "+name,"Check this app locally"))
                layers.append {
                    sf("app",21,top+9,16,sub)
                    label(name,46,top+8,261,13,ink,.medium)
                    sf("chevron.right",326,top+11,11,sub)
                }
                y += 34
            }
        }
    }
}

private extension ReviewPage {
    mutating func evidence(_ entry:GuardEntry,_ level:GuardLevel) {
        let top = y, at = layers.count
        y += 13
        text(entry.title,16,ink,.semibold,inset:30)
        text(entry.note,13,sub,.medium,inset:30)
        let rect = R(x:16,y:top,width:328,height:y+5-top)
        layers.insert({ box(rect,level.color.withAlphaComponent(0.09),15) },at:at)
        y += 18
    }

    mutating func finding(_ row:GuardCheck,_ view:GuardReview,_ state:GuardState,_ paused:Bool) {
        let selected = state.selection.contains { $0.id == row.id }
        let date = selected ? state.selectedAt : state.checkedAt
        let stamp = date.map { $0.formatted(date:Calendar.current.isDateInToday($0) ? .omitted : .abbreviated,time:.standard) } ?? "No reading"
        let subtitle = paused ? "Paused · Last reading " + stamp :
            !selected && state.stale ? "Previous reading · " + stamp : row.level.caption + " · " + stamp
        hero(row.value,subtitle,row.level)
        if state.busy { text(state.inspecting ? "Inspecting an app…" : "Checking this Mac…",13,sub,.medium) }
        else if !selected && state.stale { text("These results are out of date. Check again before deciding.",13,ink,.medium) }
        else if let notice = view.notice { text(notice,13,ink,.medium) }
        let receipt = state.receipt.flatMap { $0.id == row.id ? $0 : nil }
        let entries = row.entries
        let index = entries.firstIndex(where:{ $0.key == view.focus }) ?? 0
        let entry = entries.isEmpty ? nil : entries[index]
        let deciding = view.confirmation != nil
        if let receipt, !deciding {
            text("Marked expected · " + receipt.title,13,ink,.medium,icon:("checkmark.circle",mint))
            if !paused && !state.busy { button("Undo last decision",.review(.undo(receipt.token))) }
        }
        if let entry {
            if entries.count > 1 && !deciding {
                pager(entries.count,index,.review(.entry(entries[max(0,index-1)].key)),
                      .review(.entry(entries[min(entries.count-1,index+1)].key)))
            }
            evidence(entry,row.level)
        }
        let identified = entry.map { $0.title + "\n" + $0.note }
        copyText = [row.title + " · " + row.value,stamp,identified ?? row.detail].joined(separator:"\n")
        let allow = !paused && !state.busy && !state.stale && row.level == .review && state.availableBaselines.contains(row.id)
        if allow, let entry, let date {
            let decision = GuardDecision(id:row.id,key:entry.key,date:date)
            if view.confirmation == decision {
                backLabel = "Cancel decision"
                text("Remember this change?",16,ink,.semibold)
                if row.id == "listeners" {
                    text("This executable and port will count as expected next time. A different port or executable path still gets flagged.")
                } else if entry.key == "removed" {
                    text("Forget the missing startup entries shown above. If they reappear, Mac Monitor will flag them again.")
                } else {
                    text("Remember this version of the startup file. Changes to its fingerprint will be flagged again.")
                }
                text("This only changes Mac Monitor’s comparison. It grants no access and leaves other warnings in place.",13,sub)
                pair("Mark expected",.review(.confirm(decision)),"Keep flagged",.back)
                return
            }
        }
        if entry == nil {
            let sections = row.detail.components(separatedBy:"\n\n")
            let lines = row.detail.components(separatedBy:"\n")
            if lines.count > 9 {
                let pages = (lines.count+7)/8, i = min(view.index,pages-1)
                pager(pages,i,.review(.browse(i-1)),.review(.browse(i+1)))
                text(lines.dropFirst(i*8).prefix(8).joined(separator:"\n"))
            } else {
                for section in sections { text(section) }
            }
        }
        if row.level.needsReview || entry != nil || row.level == .unknown {
            let advice = row.id == "startup" && entry?.relatedKey != nil ?
                "Check the related service below. If you set up this job to start automatically, you can mark the file as expected. Otherwise, leave it flagged." :
                row.advice(removed:entry?.key == "removed")
            if !advice.isEmpty {
                text(row.level.needsReview ? "What to do" : "What this means",14,ink,.semibold)
                text(advice)
            }
        }
        if row.level.needsReview && (row.id == "startup" || row.id == "listeners") && !state.availableBaselines.contains(row.id) {
            text("The list is incomplete. Check again to review changes.",13,sub,.medium)
        }
        y += 4
        if selected {
            if paused || state.busy { refreshButton(state,paused) }
            else { pair("Inspect another",.guardInspect,"Clear result",.review(.clear)) }
        } else if allow, let entry, let date {
            let choice = GuardDecision(id:row.id,key:entry.key,date:date)
            pair("I recognize this",.review(.ask(choice)),"Check again",.guardRefresh)
        } else { refreshButton(state,paused) }
        if let entry, entry.process != nil, !paused, !state.stale, !state.busy {
            if view.inspectingProcess != nil { text("Checking the running process…",13,sub) }
            else if let result = view.processResult {
                text(result,13,ink,.regular,icon:("signature",ice))
                button("Copy details",.review(.copy))
            } else {
                pair("Check signature",.review(.verify(entry)),"Copy details",.review(.copy))
            }
        } else if ["listeners","startup","active","sharing"].contains(row.id) && !paused && !state.busy {
            pair("Inspect an app",.guardInspect,"Copy details",.review(.copy))
        } else { button("Copy details",.review(.copy)) }
        if let link = entry?.relatedKey {
            rule()
            let job = row.id == "listeners"
            button(job ? "Review related startup job" : "Review related service",.review(.related(job ? "startup" : "listeners",link)))
        } else if let next = state.ordered.first(where:{ $0.level.needsReview && $0.id != row.id }) {
            rule()
            button("Review next · " + next.title,.guardRow(next.id))
        }
    }
}

private extension GuardCheck {
    func advice(removed:Bool) -> String {
        if level == .unknown && entries.isEmpty {
            switch id {
            case "listeners","sharing": return "Check again to retry the service list. This reading can’t tell you which services are reachable."
            case "wifi": return "If you’re using Wi-Fi, check again after the connection settles."
            case "startup","startup.permissions": return "Wait for any installs or updates to finish, then check again. The last comparison stays in place."
            default: return "Check again. If this stays unverified, copy the details for follow-up."
            }
        }
        if id == "listeners" {
            let scope = "Other devices may be able to connect to this process. Your firewall can still block them."
            return level.needsReview ? scope + " If you didn’t expect it, leave it flagged. Quit the app if you no longer need it, then check again." : scope
        }
        if id == "sharing" {
            return "A port alone can’t identify a service. Match the process above in System Settings → General → Sharing. Turn off sharing you don’t need, then check again."
        }
        switch id {
        case "startup":
            return removed ? "Did you recently remove or update an app? Only accept the removal if it matches what you did." :
                "Match this file to an app you installed or updated. If it’s unfamiliar, check General → Login Items & Extensions in System Settings. Leave it flagged until you know what added it."
        case "startup.permissions": return "Keep this flagged until the app owner or administrator confirms the file permissions. Recheck after a repair."
        case "firewall": return "In System Settings → Network → Firewall, turn on Firewall. Come back here and check again."
        case "gatekeeper": return "In System Settings → Privacy & Security, check which sources can install apps. Confirm any managed policy with your administrator."
        case "filevault": return "In System Settings → Privacy & Security → FileVault, review the recovery options before turning it on."
        case "systemVolume","sip": return "Check with the person who configured this Mac before changing its startup protections. Recovery may be required."
        case "xprotect","remediator": return "Check General → Software Update in System Settings and confirm any managed restrictions with your administrator."
        case "active": return "Match the app and PID above. Inspect the app’s installed copy below. If it’s unfamiliar, avoid relaunching it until you’ve verified its source."
        case "selection.signature": return "If you don’t recognize this build, leave it closed. Get a fresh copy from its publisher and inspect that copy."
        case "wifi": return "Use the Wi-Fi menu to switch networks, then check again here."
        case "proxy": return "Confirm the enabled types with your network administrator before changing them. Check again after any change."
        default: return ""
        }
    }
}
