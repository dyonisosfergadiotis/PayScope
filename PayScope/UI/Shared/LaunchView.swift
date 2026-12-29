import SwiftUI

/// Continues the system launch screen (`UILaunchScreen` in PayScope-Info.plist)
/// while the app loads. Mark, size, position and background must stay identical
/// to it so the handover is invisible.
struct PayScopeLaunchView: View {
    @State private var showsProgress = false

    var body: some View {
        Color("LaunchBackground")
            .overlay {
                Image("LaunchMark")
            }
            .overlay {
                ProgressView()
                    .opacity(showsProgress ? 1 : 0)
                    .offset(y: 96)
            }
            .ignoresSafeArea()
            .task {
                // Only slow launches need a progress indicator.
                do { try await Task.sleep(for: .milliseconds(800)) } catch { return }
                withAnimation(PayScopeMotion.fade) { showsProgress = true }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("PayScope wird vorbereitet")
    }
}

#Preview {
    PayScopeLaunchView()
}
