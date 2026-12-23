import SwiftUI
import UIKit

/// The fingers answer for the wake-up check: the front camera, how many fingers it sees and a
/// ring that fills while the count is held. A count held for a second is handed to `onAnswer`.
struct HandAnswerView: View {
    /// After a wrong answer the camera ignores the hand until this time.
    let cooldownUntil: Date?
    /// Wrong answers so far. After a few, the camera may be misreading the hand.
    let mistakes: Int
    /// The user's "Keypad if the camera fails" setting.
    let allowsFallback: Bool
    let onAnswer: (Int) -> Void
    let onUseKeypad: () -> Void

    /// Without a hand in view for this long, the keypad is offered (if allowed).
    static let noHandFallbackDelay: TimeInterval = 20
    /// Without a hand in view for this long, the camera turns off and the screen may dim and lock
    /// again, so a check left open doesn't run the battery down.
    static let standbyDelay: TimeInterval = 120
    /// After this many wrong answers, the keypad is offered (if allowed).
    static let mistakesBeforeFallback = 3

    @State private var camera = HandCamera()
    @State private var isOnStandby = false
    @State private var timer = HoldTimer()
    @State private var lastReading: HandReading?
    @State private var lastHandSeen = ProcessInfo.processInfo.systemUptime
    @State private var offersKeypad = false
    /// Who the screen light is on for: this check, even while another one replaces it.
    @State private var lightUser = UUID()
    @State private var fakeCount: Int?
    /// `cooldownUntil`, kept in state: the frame handlers can run from a task that captured an
    /// older copy of this view, and must still see the current cooldown.
    @State private var pausedUntil: Date?
    /// Whether the app is on screen, kept in state for the same reason.
    @State private var isOnScreen = true
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    private var light: ScreenLight { .shared }

    var body: some View {
        VStack(spacing: 12) {
            if isOnStandby {
                messagePanel(systemImage: "moon.zzz.fill",
                             text: "The camera turned off after 2 minutes without seeing a hand.",
                             actionTitle: "Turn the camera on", action: resumeCamera)
            } else if DebugLaunch.fakesFingers {
                fakeCameraPanel
            } else {
                switch camera.state {
                case .running:
                    cameraPanel
                case .idle:
                    ProgressView()
                        .tint(.white)
                        .frame(maxWidth: .infinity, minHeight: 160)
                case .denied:
                    messagePanel(systemImage: "video.slash.fill",
                                 text: "Camera access is off for Wake Window. Allow it in Settings to answer with your fingers.",
                                 actionTitle: "Open Settings", action: openSettings)
                case .unavailable:
                    messagePanel(systemImage: "video.slash.fill", text: "The front camera isn't available right now.",
                                 actionTitle: "Try again", action: retryCamera)
                case .interrupted:
                    messagePanel(systemImage: "video.slash.fill",
                                 text: "The camera is busy elsewhere right now. It comes back on its own.")
                }
            }

            if !isBlocked, !isOnStandby {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    Text(status(at: context.date))
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .contentTransition(.opacity)
                }
                #if DEBUG
                debugFingerRow
                #endif
            }

            if allowsFallback, offersKeypad || isBlocked || mistakes >= Self.mistakesBeforeFallback {
                Button("Type the answers instead", action: onUseKeypad)
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: Theme.minTapSize)
                    .buttonStyle(PressableButtonStyle())
            }
        }
        .sensoryFeedback(.selection, trigger: timer.candidate) { _, count in
            count.map(HoldTimer.answers.contains) ?? false
        }
        .task {
            guard !DebugLaunch.fakesFingers else { return }
            await camera.start()
        }
        .task {
            // Once no hand has shown up for a while: the keypad link, then standby.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                // Locked, or another app in front: nobody could show a hand, so that time doesn't count.
                guard isOnScreen else {
                    lastHandSeen = ProcessInfo.processInfo.systemUptime
                    continue
                }
                let quiet = ProcessInfo.processInfo.systemUptime - lastHandSeen
                if quiet > Self.noHandFallbackDelay {
                    offersKeypad = true
                }
                if quiet > Self.standbyDelay, !isOnStandby, cameraIsOn {
                    goOnStandby()
                }
            }
        }
        .task {
            // Debug input: feed the fake count as if the camera saw it, 15 times a second.
            guard DebugLaunch.fakesFingers else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1 / HandFramePipeline.framesPerSecond))
                guard !isOnStandby else { continue }
                handle(HandReading(count: fakeCount, fingers: nil, time: ProcessInfo.processInfo.systemUptime))
            }
        }
        .onChange(of: camera.reading) { _, reading in
            if let reading { handle(reading) }
        }
        .onChange(of: cooldownUntil, initial: true) { _, until in
            pausedUntil = until
            // The wrong count's ring and number go right away, not on the next frame.
            if until != nil { timer.clearProgress() }
        }
        .onChange(of: camera.state, initial: true) { _, state in
            switch state {
            case .running:
                light.turnUp(for: lightUser)
            case .denied, .unavailable:
                // The camera may have failed while running: no hand to light up any more.
                light.turnOff(for: lightUser)
                // The user allows the keypad: don't make them read why the camera failed.
                if allowsFallback { onUseKeypad() }
            case .idle, .interrupted:
                break   // an interruption ends by itself, or in standby
            }
        }
        .onChange(of: scenePhase) { _, phase in
            isOnScreen = phase == .active
            if phase == .active {
                // Back in front of the phone: the two minutes start over, and the camera with them.
                lastHandSeen = ProcessInfo.processInfo.systemUptime
                if isOnStandby {
                    resumeCamera()
                } else if camera.state == .running {
                    light.turnUp(for: lightUser)
                }
            } else {
                light.turnOff(for: lightUser)
                // The hold in progress ends here: back in the app, the ring starts empty and the
                // count is held again from the first frame.
                timer.clearProgress()
            }
        }
        .onDisappear {
            camera.stop()
            light.turnOff(for: lightUser)
        }
    }

    // MARK: - Panels

    private var cameraPanel: some View {
        CameraPreview(session: camera.session, device: camera.device)
            .frame(maxWidth: .infinity, minHeight: 160, maxHeight: 300)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: .bottom) { countBadge.padding(12) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Camera")
            .accessibilityValue(countDescription)
    }

    /// The fake camera for the Simulator (`-fakeFingers YES`): tap a count to "hold it up".
    private var fakeCameraPanel: some View {
        VStack(spacing: 12) {
            Text("Fake camera (debug)")
                .font(.footnote.weight(.semibold))
                .opacity(0.85)
            countBadge
            HStack(spacing: 6) {
                ChipButton(title: "None", isSelected: fakeCount == nil) { fakeCount = nil }
                ForEach(0...5, id: \.self) { count in
                    ChipButton(title: "\(count)", isSelected: fakeCount == count) { fakeCount = count }
                }
            }
            .tint(.white.opacity(0.35))
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 160)
        .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// A message in place of the camera, with an optional button.
    private func messagePanel(systemImage: String, text: String,
                              actionTitle: LocalizedStringKey? = nil,
                              action: @escaping () -> Void = {}) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 32))
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(FilledButtonStyle(fill: .white, foreground: Theme.alarm))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 160)
        .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    /// The count being held, in a ring that fills over the hold.
    private var countBadge: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !timer.isHolding)) { context in
            let progress = timer.progress(at: uptime(at: context.date))
            ZStack {
                Circle()
                    .fill(.black.opacity(0.35))
                Circle()
                    .stroke(.white.opacity(0.3), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(.white, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(countText)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()
            }
            .frame(width: 76, height: 76)
        }
        .accessibilityHidden(true)
    }

    #if DEBUG
    /// Which fingers the rule counts as raised, to tune `FingerCounter`'s thresholds on a device.
    private var debugFingerRow: some View {
        let fingers = lastReading?.fingers
        return Text(Finger.allCases.map { "\($0.letter)\(fingers?[$0] == true ? "↑" : "·")" }.joined(separator: " "))
            .font(.caption.monospaced())
            .opacity(0.7)
    }
    #endif

    // MARK: - State

    /// No frames are coming: the panel explains why, and the keypad link shows (if allowed).
    private var isBlocked: Bool {
        guard !DebugLaunch.fakesFingers else { return false }
        return camera.state == .denied || camera.state == .unavailable || camera.state == .interrupted
    }

    /// The camera (or the debug input) is watching for a hand, or paused and coming back.
    private var cameraIsOn: Bool {
        DebugLaunch.fakesFingers || camera.state == .running || camera.state == .interrupted
    }

    private var countText: String {
        guard let count = timer.candidate else { return "–" }
        return "\(count)"
    }

    private var countDescription: String {
        guard let count = timer.candidate else { return "No hand" }
        return count == 1 ? "1 finger" : "\(count) fingers"
    }

    private func isCoolingDown(at date: Date) -> Bool {
        guard let pausedUntil else { return false }
        return date < pausedUntil
    }

    private func status(at date: Date) -> String {
        if let pausedUntil, date < pausedUntil {
            let seconds = Int(pausedUntil.timeIntervalSince(date).rounded(.up))
            return "New problem. Camera back in \(seconds) s"
        }
        guard let count = timer.candidate else { return "Show your hand to the camera" }
        if count == 0 { return "Hold up 1 to 5 fingers" }
        if count == timer.blocked { return "Lower your hand, then show the next answer" }
        if timer.isHolding { return "Hold it…" }
        return "Hold up 1 to 5 fingers"
    }

    private func handle(_ reading: HandReading) {
        lastReading = reading
        if reading.count != nil {
            lastHandSeen = reading.time
        }
        if isCoolingDown(at: .now) {
            timer.clearProgress()
            return
        }
        if let answer = timer.feed(reading.count, at: reading.time) {
            onAnswer(answer)
        }
    }

    /// `ProcessInfo.systemUptime` for a date near now, the clock the readings use.
    private func uptime(at date: Date) -> TimeInterval {
        ProcessInfo.processInfo.systemUptime + date.timeIntervalSinceNow
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
    }

    // MARK: - Standby

    /// No hand for `standbyDelay`: the camera stops and the screen can dim and lock again.
    private func goOnStandby() {
        isOnStandby = true
        camera.stop()
        timer.clearProgress()
        light.turnOff(for: lightUser)
    }

    private func resumeCamera() {
        isOnStandby = false
        lastHandSeen = ProcessInfo.processInfo.systemUptime
        guard !DebugLaunch.fakesFingers else { return }
        // `.running` turns the screen back up (see `onChange(of: camera.state)`).
        Task { await camera.start() }
    }

    /// The camera failed: try once more (with the keypad fallback off, the only way on).
    private func retryCamera() {
        lastHandSeen = ProcessInfo.processInfo.systemUptime
        Task { await camera.start() }
    }
}
