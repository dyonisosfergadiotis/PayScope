import XCTest
@testable import PayScope

@MainActor
final class PendingPreferencesTests: XCTestCase {
    private let key = "payscope.pendingTipsPreferences.v1"
    private var original: Any?

    override func setUp() async throws {
        original = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(original, forKey: key)
    }

    /// A cloud record without the field reads as nil, which the UI shows as "on".
    func testDisabledTogglesSurviveOutdatedCloudSettings() {
        let keyPaths: [ReferenceWritableKeyPath<Settings, Bool?>] = [
            \.showLiveActivity, \.liveActivityShowsUpcomingShift, \.liveActivityPauseModeEnabled,
            \.widgetShowsNextShift, \.widgetShowsAllDayStatus, \.showTipsButton, \.showTipsButtonAmount
        ]
        let service = CloudKitService.shared
        for keyPath in keyPaths {
            let local = Settings()
            service.selectPreference(false, for: keyPath, settings: local)
            XCTAssertEqual(local[keyPath: keyPath], false)

            let remote = Settings()
            remote[keyPath: keyPath] = nil
            local.applyValues(from: remote)
            XCTAssertNil(local[keyPath: keyPath])

            service.applyPendingPreferences(to: local)
            XCTAssertEqual(local[keyPath: keyPath], false)
        }
        XCTAssertTrue(service.hasPendingPreferences)
    }
}
