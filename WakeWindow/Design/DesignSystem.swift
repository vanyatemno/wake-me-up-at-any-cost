import SwiftUI
import UIKit

// The iOS 15 look, built by hand. On iOS 26 and later the system tab bar, navigation bar,
// toolbars, forms, the default switch and segmented control, and the prominent button styles
// all pick up Liquid Glass. Everything here is drawn from plain shapes and system colors
// instead, so the app keeps the flat iOS 15 look whatever the SDK does, in light and dark mode.

// MARK: - Theme

/// Colors and measurements shared by every screen. System colors only, so light and dark mode
/// come for free and no asset catalog is needed.
enum Theme {
    /// The grouped gray behind the cards.
    static let background = Color(.systemGroupedBackground)
    /// The cards on top of it: white in light mode, dark gray in dark mode.
    static let card = Color(.secondarySystemGroupedBackground)

    static let alarm = Color.orange
    static let sleep = Color.indigo
    static let history = Color.green
    static let warning = Color.red
    /// The app's accent (tab bar, chips, main buttons). Alarms are what the app is about.
    static let accent = alarm

    static let cornerRadius: CGFloat = 12
    static let cardPadding: CGFloat = 16
    static let spacing: CGFloat = 16
    static let sideMargin: CGFloat = 16
    /// Apple's minimum comfortable touch target.
    static let minTapSize: CGFloat = 44

    static let cardShape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

    /// The selected segment's raised pill: white in light mode, an elevated gray in dark mode,
    /// as `UISegmentedControl` drew it in iOS 13 to 15.
    static let segmentPill = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.39, alpha: 1) : .white
    })

    /// Big numbers: rounded, bold, and with fixed-width digits so countdowns don't jitter.
    static func number(size: CGFloat) -> Font {
        .system(size: size, weight: .bold, design: .rounded)
    }
}

// MARK: - Page layout

/// One tab's page: a date and large title that scroll with the content, over the grouped
/// background. Once the title scrolls away, a small title bar fades in at the top, as iOS 15's
/// navigation bar did. A real navigation bar would pick up Liquid Glass.
struct TabPage<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    @State private var showsTitleBar = false
    /// Bumped by the tab bar when the user taps the tab that's already open.
    @Environment(\.scrollToTopSignal) private var scrollToTopSignal

    private static var topID: String { "top" }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacing) {
                    LargeTitleHeader(title: title)
                        .id(Self.topID)
                    content
                }
                .padding(.horizontal, Theme.sideMargin)
                .padding(.bottom, 28)
            }
            .scrollEdgeEffectHidden(true, for: .all)
            .defaultScrollAnchor(DebugLaunch.startsScrolledToBottom ? .bottom : nil)
            .background(Theme.background)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 56
            } action: { _, isScrolled in
                withAnimation(.easeInOut(duration: 0.2)) { showsTitleBar = isScrolled }
            }
            .overlay(alignment: .top) {
                InlineTitleBar(title: title)
                    .opacity(showsTitleBar ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .onChange(of: scrollToTopSignal) {
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(Self.topID, anchor: .top) }
            }
        }
    }
}

extension EnvironmentValues {
    /// Changes when the user taps the open tab again, which scrolls its page back to the top.
    @Entry var scrollToTopSignal = 0
}

/// The compact title shown over a scrolled page, with a hairline under it.
private struct InlineTitleBar: View {
    let title: String
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Text(title)
            .font(.headline)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(.regularMaterial, ignoresSafeAreaEdges: .top)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(Color(.separator))
                    .frame(height: 1 / displayScale)
            }
    }
}

/// Today's date in small capitals over a bold large title, as iOS 15's summary screens had it.
struct LargeTitleHeader: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Redrawn every minute, so the date is right after midnight.
            TimelineView(.everyMinute) { context in
                Text(context.date.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            Text(title)
                .font(.largeTitle.bold())
                .accessibilityAddTraits(.isHeader)
        }
        .padding(.top, 12)
        .padding(.bottom, 2)
    }
}

// MARK: - Cards

/// A rounded panel on the grouped background, like a Health summary card.
struct Card<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: spacing) {
            content
        }
        .padding(Theme.cardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: Theme.cardShape)
    }
}

/// A card's title row: a colored symbol and title, like Health's category headers, with an
/// optional accessory (a switch, a short value) and a chevron on the right.
struct CardHeader<Accessory: View>: View {
    let title: String
    let systemImage: String
    let tint: Color
    var showsChevron = false
    @ViewBuilder var accessory: Accessory

    init(_ title: String, systemImage: String, tint: Color, showsChevron: Bool = false,
         @ViewBuilder accessory: () -> Accessory) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.showsChevron = showsChevron
        self.accessory = accessory()
    }

    var body: some View {
        HStack(spacing: 6) {
            Label(title, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            accessory
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
        // The same height with or without a switch, so cards line up.
        .frame(minHeight: 31)
    }
}

extension CardHeader where Accessory == EmptyView {
    init(_ title: String, systemImage: String, tint: Color, showsChevron: Bool = false) {
        self.init(title, systemImage: systemImage, tint: tint, showsChevron: showsChevron) { EmptyView() }
    }
}

/// An uppercase gray caption over a card, like a grouped list's section header.
struct SectionHeader: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title.uppercased())
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.cardPadding)
            .padding(.top, 4)
            .padding(.bottom, -8)   // sits close to its card, not halfway to the one above
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A gray note under a card, like a grouped list's section footer.
struct CardFooter: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, Theme.cardPadding)
            .padding(.top, -8)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A small label and a big rounded value, side by side in a card: "Go to bed by 23:00".
struct StatValue: View {
    let title: String
    let value: String
    var tint: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Text(value)
                .font(Theme.number(size: 24))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A short colored message with an icon: a warning, a notice, the result of a move.
/// With `onDismiss`, it gets a close button.
struct NoticeRow: View {
    let text: String
    var systemImage = "exclamationmark.triangle.fill"
    var tint: Color = .orange
    var onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: systemImage)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .frame(width: Theme.minTapSize, height: Theme.minTapSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableButtonStyle())
                .padding(.vertical, -12)
                .padding(.trailing, -12)
                .accessibilityLabel("Dismiss")
            }
        }
        .font(.subheadline)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// A small tinted capsule: "Moved +30 min, just this morning".
struct Pill: View {
    let text: String
    let systemImage: String
    var tint: Color = Theme.alarm

    var body: some View {
        Label(text, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(tint.opacity(0.15), in: Capsule())
    }
}

/// A friendly placeholder: a big tinted symbol, a title and a hint.
struct EmptyStateView: View {
    let title: String
    let message: String
    let systemImage: String
    var tint: Color = Theme.accent

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 64, height: 64)
                .background(tint.opacity(0.15), in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Buttons

/// The big rounded action button of iOS 15: 50 pt tall, filled with the tint (or `fill`),
/// white semibold text, dimmed while pressed. `.borderedProminent` would be glass on iOS 26+.
struct FilledButtonStyle: ButtonStyle {
    /// Nil fills with the current tint, or red for a destructive button.
    var fill: Color?
    var foreground: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, kind: .filled(fill, foreground))
    }
}

/// The quieter iOS 15 button: the tint at 15% behind tinted text. Red for a destructive button.
struct TintedButtonStyle: ButtonStyle {
    /// Nil uses the current tint, or red for a destructive button.
    var color: Color?
    var height: CGFloat = 50

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, kind: .tinted(color), height: height)
    }
}

private struct StyledButton: View {
    enum Kind {
        case filled(Color?, Color)
        case tinted(Color?)
    }

    let configuration: ButtonStyleConfiguration
    let kind: Kind
    var height: CGFloat = 50
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.8)
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    /// An explicit color, else red for destructive buttons, else the tint.
    private func base(_ color: Color?) -> AnyShapeStyle {
        if let color { return AnyShapeStyle(color) }
        if configuration.role == .destructive { return AnyShapeStyle(Theme.warning) }
        return AnyShapeStyle(.tint)
    }

    private var foreground: AnyShapeStyle {
        guard isEnabled else { return AnyShapeStyle(Color(.tertiaryLabel)) }
        switch kind {
        case .filled(_, let text): return AnyShapeStyle(text)
        case .tinted(let color): return base(color)
        }
    }

    private var background: AnyShapeStyle {
        guard isEnabled else { return AnyShapeStyle(Color(.tertiarySystemFill)) }
        switch kind {
        case .filled(let fill, _): return base(fill)
        case .tinted(let color):
            if let color { return AnyShapeStyle(color.opacity(0.15)) }
            if configuration.role == .destructive { return AnyShapeStyle(Theme.warning.opacity(0.15)) }
            return AnyShapeStyle(TintShapeStyle.tint.opacity(0.15))
        }
    }
}

/// For buttons that draw their own look: only dims while pressed, like iOS 15's highlight.
struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// A capsule choice, filled with the tint when selected: "30 min", "Weekdays".
struct ChipButton: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.tertiarySystemFill)),
                            in: Capsule())
                .frame(minHeight: Theme.minTapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .animation(.easeInOut(duration: 0.15), value: isSelected)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Switch

/// The iOS 15 switch: a 51×31 capsule, green when on, gray when off, with a white knob that
/// springs across. Only the switch reacts to taps, as in iOS 15. `.labelsHidden()` shows the
/// switch alone; VoiceOver still reads the label.
struct ClassicToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        ClassicToggle(configuration: configuration)
    }
}

private struct ClassicToggle: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.labelsVisibility) private var labelsVisibility
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        HStack(spacing: 12) {
            if labelsVisibility != .hidden {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ClassicSwitch(isOn: configuration.isOn)
                .frame(minWidth: Theme.minTapSize, minHeight: Theme.minTapSize)
                .contentShape(Rectangle())
                .onTapGesture {
                    configuration.isOn.toggle()
                }
                .opacity(isEnabled ? 1 : 0.5)
        }
        .sensoryFeedback(.selection, trigger: configuration.isOn)
        // VoiceOver sees a standard switch: label, "on"/"off", and double-tap to toggle. The
        // stand-in is never drawn. It needs its own style: inheriting this one would nest a
        // classic toggle inside itself.
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
        }
    }
}

/// Just the switch graphic.
private struct ClassicSwitch: View {
    let isOn: Bool

    var body: some View {
        Capsule()
            .fill(isOn ? Color(.systemGreen) : Color(.systemFill))
            .frame(width: 51, height: 31)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(.white)
                    .frame(width: 27, height: 27)
                    .shadow(color: .black.opacity(0.15), radius: 4, y: 3)
                    .shadow(color: .black.opacity(0.08), radius: 0.5, y: 0.5)
                    .padding(2)
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.72), value: isOn)
    }
}

// MARK: - Segmented control

/// The iOS 13 to 15 segmented control: a gray track with a raised white pill (elevated gray in
/// dark mode) that slides to the selected segment. `.pickerStyle(.segmented)` would be glass.
/// The track is 32 pt tall; each segment takes taps over a full 44 pt.
struct ClassicSegmentedControl<Value: Hashable>: View {
    /// What VoiceOver calls the whole control: "Ring every".
    let title: String
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(options.enumerated()), id: \.offset) { index, option in
                if index > 0 {
                    // iOS hides the divider next to the selected segment.
                    let nextToSelection = option == selection || options[index - 1] == selection
                    Rectangle()
                        .fill(Color(.separator))
                        .frame(width: 1, height: 16)
                        .opacity(nextToSelection ? 0 : 1)
                }
                segment(option)
            }
        }
        .padding(.horizontal, 2)
        .frame(height: Theme.minTapSize)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .frame(height: 32)
        }
        .sensoryFeedback(.selection, trigger: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func segment(_ option: Value) -> some View {
        let isSelected = option == selection
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selection = option }
        } label: {
            Text(label(option))
                .font(.footnote.weight(isSelected ? .semibold : .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Theme.segmentPill)
                            .shadow(color: .black.opacity(0.12), radius: 4, y: 3)
                            .shadow(color: .black.opacity(0.04), radius: 0.5, y: 0.5)
                            .matchedGeometryEffect(id: "pill", in: namespace)
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Stepper

/// The iOS 15 stepper: a gray 94×32 pill split into − and +, each side taking taps over 44 pt.
/// Hold a side to repeat. VoiceOver reads the value and adjusts it with a swipe up or down.
struct StepperControl: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1
    /// What VoiceOver reads as the value: "8 h".
    var valueText: (Int) -> String = { "\($0)" }

    var body: some View {
        HStack(spacing: 0) {
            side(systemImage: "minus", isEnabled: value > range.lowerBound, corners: .leading) {
                set(value - step)
            }
            Rectangle()
                .fill(Color(.separator))
                .frame(width: 1, height: 18)
            side(systemImage: "plus", isEnabled: value < range.upperBound, corners: .trailing) {
                set(value + step)
            }
        }
        .frame(width: 94)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(.tertiarySystemFill))
                .frame(height: 32)
        }
        .frame(height: Theme.minTapSize)
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(valueText(value))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: set(value + step)
            case .decrement: set(value - step)
            @unknown default: break
            }
        }
    }

    private func side(systemImage: String, isEnabled: Bool, corners: HorizontalEdge,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .medium))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(StepperSideStyle(corners: corners))
        .buttonRepeatBehavior(.enabled)
        .disabled(!isEnabled)
    }

    private func set(_ newValue: Int) {
        value = min(max(newValue, range.lowerBound), range.upperBound)
    }
}

/// One half of the stepper: darkens while pressed, grays out at the end of the range.
private struct StepperSideStyle: ButtonStyle {
    let corners: HorizontalEdge
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? Color.primary : Color(.tertiaryLabel))
            .background {
                if configuration.isPressed {
                    UnevenRoundedRectangle(
                        topLeadingRadius: corners == .leading ? 8 : 0,
                        bottomLeadingRadius: corners == .leading ? 8 : 0,
                        bottomTrailingRadius: corners == .trailing ? 8 : 0,
                        topTrailingRadius: corners == .trailing ? 8 : 0,
                        style: .continuous)
                        .fill(Color(.systemFill))
                        .frame(height: 32)
                }
            }
    }
}
