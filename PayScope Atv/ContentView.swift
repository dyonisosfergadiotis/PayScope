import SwiftUI
import CloudKit

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var viewModel = TVWeeklyScheduleViewModel()

    var body: some View {
        TVWeeklyScheduleView(viewModel: viewModel)
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task {
                    try? await PayScopeChangeSync.shared.ensureSubscriptions()
                    await PayScopeChangeSync.shared.requestReload()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
                Task {
                    try? await PayScopeChangeSync.shared.ensureSubscriptions()
                    await PayScopeChangeSync.shared.requestReload()
                }
            }
            .task {
                PayScopeChangeSync.shared.installReload { await viewModel.reload(force: true) }
                await viewModel.reload(force: true)
            }
    }
}

#Preview {
    ContentView()
}
