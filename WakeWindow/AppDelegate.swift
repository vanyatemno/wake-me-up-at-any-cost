import UIKit
import UserNotifications

/// Handles the below-minimum notification. Its two buttons move the alarm without opening the
/// app, and iOS may launch the app in the background just to deliver a tap, so the delegate is
/// set at launch, before any view exists.
///
/// The delegate methods stay on the main actor: when an `async` one returns, UIKit's completion
/// handler runs on whatever thread it ended on, and UIKit crashes unless that's the main thread.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        SleepBanner.registerNotificationCategory(minimumMinutes: WakeModel.shared.sleepGoal.minimumMinutes)
        return true
    }

    /// Shown even with the app open: at 1 a.m. the user may well be looking at it.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        guard let move = SleepBannerIDs.move(forAction: response.actionIdentifier),
              let morningID = response.notification.request.content.userInfo[SleepBannerIDs.morningIDKey] as? String
        else { return }
        await WakeModel.shared.handleBannerMove(move, morningID: morningID)
    }
}
