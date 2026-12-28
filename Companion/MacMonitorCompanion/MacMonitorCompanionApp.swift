import SwiftUI

@main struct MacMonitorCompanionApp: App {
    @Environment(\.scenePhase) private var phase
    @State private var session = Session()

    var body: some Scene {
        WindowGroup {
            Dashboard(session: session)
                .preferredColorScheme(.dark)
                .task(id: phase == .active ? session.retry : -1) {
                    guard phase == .active else { return }
                    await session.observe()
                }
                .onChange(of: phase) { _, newPhase in
                    if newPhase != .active { session.pause() }
                }
        }
    }
}
