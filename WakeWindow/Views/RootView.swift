import SwiftUI

/// The app's four screens behind an iOS 15-style tab bar. A system `TabView` would draw the
/// floating Liquid Glass bar on iOS 26 and later, so the bar is drawn here instead.
struct RootView: View {
    @Environment(WakeModel.self) private var model
    @State private var selection = DebugLaunch.initialTab
    /// How often each tab was tapped while already open. Each tap scrolls that page to the top.
    @State private var reselections: [AppTab: Int] = [:]

    var body: some View {
        @Bindable var model = model

        // Every page stays alive underneath, so each keeps its scroll position.
        ZStack {
            ForEach(AppTab.allCases) { tab in
                page(for: tab)
                    .environment(\.scrollToTopSignal, reselections[tab, default: 0])
                    .opacity(selection == tab ? 1 : 0)
                    .allowsHitTesting(selection == tab)
                    .accessibilityHidden(selection != tab)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TabBar(selection: selection) { tab in
                if tab == selection {
                    reselections[tab, default: 0] += 1
                } else {
                    selection = tab
                }
            }
        }
        .tint(Theme.accent)
        .fullScreenCover(item: $model.activeChallenge) { morning in
            WakeChallengeView(morning: morning, settings: DebugLaunch.wakeCheck(model.wakeCheck))
                .id(morning.id)   // a different morning gets a fresh check, not the last one's "done" screen
                .environment(model)
        }
        .task {
            if DebugLaunch.showsChallenge, model.activeChallenge == nil {
                model.activeChallenge = Morning.testRun()
            }
        }
    }

    @ViewBuilder
    private func page(for tab: AppTab) -> some View {
        switch tab {
        case .today: TodayView(showHistory: { selection = .history })
        case .alarm: AlarmView()
        case .sleep: SleepView()
        case .history: HistoryView()
        }
    }
}

// MARK: - Tabs

enum AppTab: String, CaseIterable, Identifiable {
    case today, alarm, sleep, history

    var id: Self { self }

    var title: String {
        switch self {
        case .today: "Today"
        case .alarm: "Alarm"
        case .sleep: "Sleep"
        case .history: "History"
        }
    }

    /// The outline symbol; the selected tab shows its filled variant.
    var symbol: String {
        switch self {
        case .today: "sun.max"
        case .alarm: "alarm"
        case .sleep: "bed.double"
        case .history: "chart.bar"
        }
    }
}

/// The bar along the bottom: a blurred material with a hairline on top, like iOS 15's.
private struct TabBar: View {
    let selection: AppTab
    let select: (AppTab) -> Void
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                TabBarItem(tab: tab, isSelected: tab == selection) { select(tab) }
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 49)
        .background(.regularMaterial, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color(.separator))
                .frame(height: 1 / displayScale)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }
}

private struct TabBarItem: View {
    let tab: AppTab
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: tab.symbol)
                    .symbolVariant(isSelected ? .fill : .none)
                    .font(.system(size: 21, weight: .regular))
                    .frame(height: 26)
                Text(tab.title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.systemGray)))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(TabItemButtonStyle())
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Tab items don't dim when pressed in iOS 15; they just switch.
private struct TabItemButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

// MARK: - Launch arguments for screenshots

/// Launch arguments for Simulator screenshots, for example `-initialTab sleep`. Like
/// `-skipNotificationPrompt`, they only work in debug builds.
enum DebugLaunch {
    /// `-initialTab today|alarm|sleep|history`: the tab the app opens on.
    static var initialTab: AppTab {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "initialTab"), let tab = AppTab(rawValue: name) {
            return tab
        }
        #endif
        return .today
    }

    /// `-scrollToBottom YES`: every page opens scrolled to its end, to see what's below the fold.
    static var startsScrolledToBottom: Bool { flag("scrollToBottom") }

    /// `-showMoveSheet YES`: Today opens the "move just this morning" sheet.
    static var opensMoveSheet: Bool { flag("showMoveSheet") }

    /// `-showChallenge YES`: shows the wake-up check for a test morning. Solving it logs a test
    /// check-in, which history and the streak ignore.
    static var showsChallenge: Bool { flag("showChallenge") }

    /// `-wakeCheckMethod keypad|fingers`: the wake-up check uses this method, whatever the setting
    /// says. (Not `-wakeCheck`: launch arguments shadow the user defaults key of the same name,
    /// which is where the setting itself is saved.)
    static func wakeCheck(_ settings: WakeCheckSettings) -> WakeCheckSettings {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "wakeCheckMethod"),
           let method = WakeCheckMethod(rawValue: name) {
            var settings = settings
            settings.method = method
            return settings
        }
        #endif
        return settings
    }

    /// `-fakeFingers YES`: the fingers check shows count buttons instead of the camera, which the
    /// Simulator doesn't have.
    static var fakesFingers: Bool { flag("fakeFingers") }

    private static func flag(_ key: String) -> Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: key)
        #else
        false
        #endif
    }
}
