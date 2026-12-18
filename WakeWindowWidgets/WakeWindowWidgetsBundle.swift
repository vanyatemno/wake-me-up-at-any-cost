import SwiftUI
import WidgetKit

/// The widget extension only exists for the lock-screen sleep banner.
@main
struct WakeWindowWidgetsBundle: WidgetBundle {
    var body: some Widget {
        SleepLiveActivity()
    }
}
