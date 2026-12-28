import Foundation
import SwiftUI
import WidgetKit

@MainActor @Observable
final class Session {
    enum State { case connecting, waiting, live, offline, expired, storage }
    var state = State.connecting
    var reading: Reading?
    var retry = 0
    private var persisted: Date = .distantPast
    private var verified = false
    private var lastVerifiedDate: Date?
    var error: LinkError = .unavailable
    var macName = "MacBook Pro"
    private var reportedOffline: LinkError?
    var preview = false

    init() {
        #if targetEnvironment(simulator)
        preview = CommandLine.arguments.contains("-monitor-preview")
        if preview {
            reading = .example
            if CommandLine.arguments.contains("-stalled") { error = .handshake }
            if CommandLine.arguments.contains("-unverified") { error = .invalid }
            state = CommandLine.arguments.contains("-offline") ? .offline : .live
            return
        }
        #endif
        reading = Vault.latest
    }

    func observe() async {
        if preview { return }
        do {
            let link: Connection
            if let existing = try Vault.load("pair-v2", as: Connection.self), existing.mac.certificate != nil {
                link = existing
            } else {
                state = .waiting
                Pairing.receipt("waiting")
                link = try await Pairing.receive()
            }
            macName = link.mac.displayName
            reportedOffline = nil
            if !verified { Pairing.receipt("keychain-readback") }
            state = .connecting
            var misses = 0
            while !Task.isCancelled {
                let start = ContinuousClock.now
                do {
                    let value = try await link.read()
                    try Task.checkCancellation()
                    let recovered = state != .live
                    state = .live
                    reading = value
                    if recovered || Date.now.timeIntervalSince(persisted) >= 60 || !verified {
                        try Vault.remember(value)
                        persisted = .now
                        if recovered {
                            WidgetFetch.noteInteraction()
                            WidgetCenter.shared.reloadTimelines(ofKind: "MacMonitor")
                        }
                        if !verified, let cached = Vault.latest, cached.date.timeIntervalSince(value.date) > -0.001 {
                            if lastVerifiedDate == nil { Pairing.receipt("received") }
                            if let first = lastVerifiedDate, value.date > first {
                                Pairing.receipt("keychain-readback two-samples snapshot-readback")
                                verified = true
                            }
                            lastVerifiedDate = value.date
                        }
                    }
                    misses = 0
                    reportedOffline = nil
                } catch LinkError.storage { throw LinkError.storage }
                catch {
                    try Task.checkCancellation()
                    state = .offline
                    self.error = error as? LinkError ?? .unavailable
                    if reportedOffline != self.error && !verified { Pairing.receipt("offline-" + self.error.rawValue) }
                    reportedOffline = self.error
                    misses = min(misses + 1, 4)
                }
                let cadence = misses > 0 ? min(8, 1 << misses) : ProcessInfo.processInfo.isLowPowerModeEnabled ? 4 : 1
                try await Task.sleep(until: start.advanced(by: .seconds(cadence)), clock: .continuous)
            }
        } catch is CancellationError { return }
        catch LinkError.pairing { state = .expired }
        catch { state = .storage; Pairing.receipt("storage-error") }
    }

    func pause() {
        guard !preview, state == .live, let reading else { return }
        state = .connecting
        try? Vault.remember(reading)
        WidgetFetch.noteInteraction()
        WidgetCenter.shared.reloadTimelines(ofKind: "MacMonitor")
    }

    func reconnect() {
        if preview { state = .live }
        retry += 1
    }
}
