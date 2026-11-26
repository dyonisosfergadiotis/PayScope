import SwiftUI
import WatchKit

@main
struct PayScope_AW_Watch_AppApp: App {
    @WKApplicationDelegateAdaptor(WatchPushDelegate.self) private var pushDelegate
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

final class WatchPushDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() {
        WKApplication.shared().registerForRemoteNotifications()
        Task { try? await PayScopeChangeSync.shared.ensureSubscriptions() }
    }

    func didReceiveRemoteNotification(_ userInfo: [AnyHashable: Any], fetchCompletionHandler completionHandler: @escaping (WKBackgroundFetchResult) -> Void) {
        Task { @MainActor in
            guard PayScopeChangeSync.recognizes(userInfo) else { completionHandler(.noData); return }
            let success = await PayScopeChangeSync.shared.requestReload()
            completionHandler(success ? .newData : .noData)
        }
    }
}
