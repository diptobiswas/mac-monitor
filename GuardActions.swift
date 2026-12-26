import AppKit
import UserNotifications

enum GuardIntent: Codable {
    case run(URL?), cancel, clear, accept(GuardDecision), undo(UUID)
}

enum ReviewAction: Equatable {
    case entry(String), ask(GuardDecision), confirm(GuardDecision), undo(UUID)
    case browse(Int), inspect(URL), verify(GuardEntry), cancel, clear, copy, hold
    case related(String,String)
}

struct GuardReview {
    enum Screen: Equatable {
        case overview, finding(String), history, coverage, privacy, picker
    }
    var screen: Screen = .overview
    var focus: String?
    var confirmation: GuardDecision?
    var notice: String?
    var index = 0
    var apps: [URL] = []
    var waitingForApp = false
    var inspectingProcess: UUID?
    var processResult: String?

    static func accepts(_ files: [URL]) -> Bool {
        guard files.count == 1, let file = files.first else { return false }
        return file.isFileURL && file.host?.isEmpty != false && file.pathExtension.lowercased() == "app"
    }

    mutating func receive(_ previous: GuardState, _ current: GuardState) {
        if screen == .picker, waitingForApp, !current.busy {
            waitingForApp = false
            if let first = current.selection.first, current.selectedAt != previous.selectedAt {
                self = GuardReview(screen:.finding(first.id))
            } else { notice = "Inspection canceled." }
        }
        guard case .finding(let id) = screen else { return }
        if previous.selection.contains(where:{ $0.id == id }) && !current.selection.contains(where:{ $0.id == id }) {
            self = GuardReview()
            return
        }
        if current.busy { notice = nil }
        let row = current.rows.first { $0.id == id }
        if confirmation != nil && (current.busy || current.stale || previous.checkedAt != current.checkedAt) {
            confirmation = nil
            notice = "Check updated. Review the result before deciding."
        }
        if previous.checkedAt != current.checkedAt, let row {
            inspectingProcess = nil
            processResult = nil
            if let focus, !row.entries.contains(where:{ $0.key == focus }) { self.focus = nil }
            index = 0
            let wasReview = previous.checks.first(where:{ $0.id == id })?.level.needsReview == true
            if row.level.needsReview { notice = "Checked again. Review still needed." }
            else if wasReview && row.level == .pass { notice = "This check no longer reports a warning." }
            else { notice = nil }
        }
    }
}

extension App {
    func securityUpdate(_ value: GuardState) {
        let previous = security
        security = value
        if let button = item?.button {
            if previous.level.needsReview != value.level.needsReview || previous.failed != value.failed {
                button.image = Self.menuImage(paused:paused, review:value.level.needsReview || value.failed)
            }
            button.toolTip = "Mac Monitor · Security · " + (paused ? "Paused" : value.headline)
        }
        if let remote { remote.send(.security(value)); return }
        if page == .security {
            let old = review.screen
            review.receive(previous,value)
            if old != .overview && review.screen == .overview, let origin = inspectionOrigin {
                review = origin
                inspectionOrigin = nil
            }
            if old != review.screen || previous.checkedAt != value.checkedAt || previous.busy != value.busy {
                primary?.makeFirstResponder(nil)
            }
            layout(reset:old != review.screen || previous.checkedAt != value.checkedAt && old != .overview)
        }
        if primary != nil { refresh() }
    }

    func securityIntent(_ intent: GuardIntent) {
        if let parentLink { parentLink.send(.guardJob(intent)); return }
        guard !paused && !sleeping else { return }
        switch intent {
        case .run(let url): watch?.check(url)
        case .cancel: watch?.cancel()
        case .clear: watch?.clearSelection()
        case .accept(let choice):
            if watch?.accept(choice) != true { reviewRejected() }
        case .undo(let token):
            if watch?.undo(token) != true { reviewRejected() }
        }
    }

    func reviewRejected() {
        if let remote { remote.send(.reviewRejected); return }
        review.confirmation = nil
        review.notice = "Nothing changed. Check again before deciding."
        renderReview()
    }

    private func renderReview() {
        guard page == .security else { return }
        primary?.makeFirstResponder(nil)
        layout(reset:true)
        refresh()
    }

    private func openReview(_ screen:GuardReview.Screen) {
        if screen == .picker {
            if case .finding(let id) = review.screen, security.checks.contains(where:{ $0.id == id }) {
                inspectionOrigin = GuardReview(screen:review.screen,focus:review.focus)
            } else if review.screen == .privacy {
                inspectionOrigin = GuardReview(screen:.privacy)
            }
        } else { inspectionOrigin = nil }
        review = GuardReview(screen:screen)
        if screen == .picker {
            let urls = NSWorkspace.shared.runningApplications.compactMap { app -> URL? in
                guard app.activationPolicy == .regular, !app.isTerminated, let url = app.bundleURL,
                      GuardReview.accepts([url]) else { return nil }
                return url
            }
            review.apps = Set(urls).sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        renderReview()
    }

    func goBack() {
        guard page == .security, review.screen != .overview else { select(nil); return }
        if review.confirmation != nil {
            review.confirmation = nil
            renderReview()
        } else if let origin = inspectionOrigin {
            review = origin
            inspectionOrigin = nil
            renderReview()
        } else { holdReview = false; openReview(.overview) }
    }

    func guardAction(_ action: Action) {
        guard page == .security else { return }
        switch action {
        case .guardRefresh:
            if !paused && !security.busy { securityIntent(.run(nil)) }
        case .guardInspect: openReview(.picker)
        case .guardPrivacy: openReview(.privacy)
        case .guardHistory: openReview(.history)
        case .info: openReview(.coverage)
        case .guardRow(let id):
            guard security.rows.contains(where:{ $0.id == id }) else { return }
            openReview(.finding(id))
        case .review(let command):
            switch command {
            case .hold: holdReview.toggle()
            case .related(let id,let key):
                guard security.checks.contains(where:{ $0.id == id && $0.entries.contains(where:{ $0.key == key }) }) else { return }
                inspectionOrigin = nil
                review = GuardReview(screen:.finding(id),focus:key)
            case .verify(let entry):
                guard case .finding(let id) = review.screen, !paused, !security.stale, !security.busy,
                      review.inspectingProcess == nil, entry.process != nil,
                      security.checks.first(where:{ $0.id == id })?.entries.contains(entry) == true else { return }
                let token = UUID()
                review.inspectingProcess = token
                review.processResult = nil
                DispatchQueue.global(qos:.userInitiated).async { [weak self] in
                    let result = ServiceChecks.inspect(entry)
                    DispatchQueue.main.async { [weak self] in
                        guard let self, self.review.inspectingProcess == token else { return }
                        self.review.inspectingProcess = nil
                        self.review.processResult = result
                        self.renderReview()
                    }
                }
            case .cancel:
                if security.busy { securityIntent(.cancel) }
                return
            case .clear:
                if !paused && !security.busy { securityIntent(.clear) }
                return
            case .inspect(let url):
                guard review.screen == .picker, !paused, !security.busy, !review.waitingForApp,
                      GuardReview.accepts([url]) else { return }
                review.waitingForApp = true
                review.notice = nil
                securityIntent(.run(url))
            case .entry(let key):
                review.inspectingProcess = nil
                review.processResult = nil
                review.focus = key
                review.confirmation = nil
                review.notice = nil
            case .browse(let index): review.index = max(0,index)
            case .ask(let choice), .confirm(let choice):
                guard case .finding(choice.id) = review.screen, !paused, !security.busy,
                      !security.stale, choice.date == security.checkedAt,
                      security.availableBaselines.contains(choice.id),
                      let row = security.checks.first(where:{ $0.id == choice.id && $0.level == .review }),
                      row.entries.contains(where:{ $0.key == choice.key }) else { reviewRejected(); return }
                if command == .confirm(choice) {
                    guard review.confirmation == choice else { reviewRejected(); return }
                    review.confirmation = nil
                    securityIntent(.accept(choice))
                } else {
                    review.focus = choice.key
                    review.confirmation = choice
                }
                review.notice = nil
            case .undo(let token):
                guard !paused && !security.busy, security.receipt?.token == token else { return }
                securityIntent(.undo(token))
                return
            case .copy:
                guard let text = primary?.surface.reviewPage?.copyText, !text.isEmpty else { return }
                let board = NSPasteboard.general
                board.clearContents()
                review.notice = board.setString(text,forType:.string) ? "Details copied." : "Couldn’t copy details."
            }
            renderReview()
        default: break
        }
    }
}

extension App: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in
            defer { completionHandler() }
            guard let self, response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
            if !self.opened { self.presentPanel() }
            if response.notification.request.identifier == "warning.security" {
                if let remote = self.remote {
                    self.sendFrame()
                    remote.send(.showSecurity)
                } else if self.primary != nil { self.select(.security) }
            }
        }
    }
}
