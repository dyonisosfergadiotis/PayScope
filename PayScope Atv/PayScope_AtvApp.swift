import SwiftUI
import UIKit

@main
struct PayScope_AtvApp: App {
    @UIApplicationDelegateAdaptor(TVPushDelegate.self) private var pushDelegate
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

final class TVPushDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        application.registerForRemoteNotifications()
        Task { try? await PayScopeChangeSync.shared.ensureSubscriptions() }
        return true
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        guard PayScopeChangeSync.recognizes(userInfo) else { completionHandler(.noData); return }
        Task { @MainActor in
            let success = await PayScopeChangeSync.shared.requestReload()
            completionHandler(success ? .newData : .failed)
        }
    }
}
