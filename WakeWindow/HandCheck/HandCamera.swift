import Foundation
import SwiftUI
import UIKit
import AVFoundation
import Vision

/// The front camera for the fingers check: runs the capture session, finds the hand in each
/// frame with Vision and publishes how many fingers are raised. Frames never leave this object
/// and are never stored.
@MainActor
@Observable
final class HandCamera {
    enum State: Equatable {
        case idle
        /// Camera access was refused or is restricted.
        case denied
        /// No front camera (the Simulator), or the session couldn't be set up or restarted.
        case unavailable
        /// Paused by the system or another app (not for going to the background). It comes
        /// back on its own.
        case interrupted
        case running
    }

    private(set) var state: State = .idle
    /// The latest frame's result, about 15 times a second while running.
    private(set) var reading: HandReading?
    /// The camera in use, for the preview's rotation.
    private(set) var device: AVCaptureDevice?

    var session: AVCaptureSession { pipeline.session }

    @ObservationIgnored private let pipeline = HandFramePipeline()
    /// False after `stop()`, so a start that was still waiting for permission doesn't run the camera.
    @ObservationIgnored private var wantsRunning = false

    init() {
        pipeline.onReading = { [weak self] reading in
            let camera = self
            Task { @MainActor in camera?.receive(reading) }
        }
        pipeline.onSessionEvent = { [weak self] event in
            let camera = self
            Task { @MainActor in camera?.handle(event) }
        }
    }

    func start() async {
        wantsRunning = true
        switch CameraAccess.status {
        case .allowed:
            break
        case .undetermined:
            guard await CameraAccess.request() else {
                state = .denied
                return
            }
        case .blocked:
            state = .denied
            return
        }
        guard wantsRunning else { return }
        guard let device = CameraAccess.frontCamera else {
            state = .unavailable
            return
        }
        self.device = device
        let started = await pipeline.start(with: device)
        guard wantsRunning else {
            pipeline.stop()
            return
        }
        state = started ? .running : .unavailable
    }

    func stop() {
        wantsRunning = false
        pipeline.stop()
        if state == .running || state == .interrupted { state = .idle }
        reading = nil
    }

    private func receive(_ reading: HandReading) {
        guard wantsRunning else { return }
        self.reading = reading
    }

    /// The session stopped or started again by itself.
    private func handle(_ event: HandFramePipeline.SessionEvent) {
        guard wantsRunning else { return }
        switch event {
        case .interrupted:
            guard state == .running else { return }
            state = .interrupted
            reading = nil
        case .resumed:
            if state == .interrupted || state == .unavailable { state = .running }
        case .failed:
            state = .unavailable
            reading = nil
        }
    }
}

/// The capture session and the Vision work. Runs on its own queues: `sessionQueue` for starting
/// and stopping (both block), `videoQueue` for the frames.
nonisolated final class HandFramePipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                           @unchecked Sendable {
    /// What the session did by itself after it was started.
    nonisolated enum SessionEvent: Sendable {
        /// Paused by the system or another app. Not sent for going to the background, which
        /// ends by itself when the app comes back.
        case interrupted
        /// Running again, after an interruption or a restart.
        case resumed
        /// Stopped by an error and couldn't be restarted.
        case failed
    }

    let session = AVCaptureSession()
    /// Called on the video queue with each processed frame's result. Set once, before `start`.
    var onReading: (@Sendable (HandReading) -> Void)?
    /// Called on the session queue, or the thread a notification arrives on, when the session
    /// stops or starts again by itself. Set once, before `start`.
    var onSessionEvent: (@Sendable (SessionEvent) -> Void)?

    /// Frames are processed at most this often: plenty for a held pose, and easy on the battery.
    static let framesPerSecond: Double = 15
    /// A runtime error this soon after the last restart is final, so a camera that keeps failing
    /// isn't restarted in a loop.
    static let recoveryInterval: TimeInterval = 10

    private let sessionQueue = DispatchQueue(label: "com.ivan.WakeWindow.camera.session")
    private let videoQueue = DispatchQueue(label: "com.ivan.WakeWindow.camera.video", qos: .userInitiated)
    private let request: VNDetectHumanHandPoseRequest = {
        let request = VNDetectHumanHandPoseRequest()
        // Two, so a second hand at the edge of the frame doesn't hide the one showing the answer.
        request.maximumHandCount = 2
        return request
    }()
    /// Only touched on `sessionQueue`.
    private var isConfigured = false
    /// Started and not stopped since. Only touched on `sessionQueue`.
    private var wantsRunning = false
    /// When a runtime error last restarted the session. Only touched on `sessionQueue`.
    private var lastRecovery: TimeInterval?
    /// Only touched on `videoQueue`.
    private var lastProcessed: TimeInterval = 0
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session,
                               queue: nil) { [weak self] _ in
                guard let self else { return }
                self.sessionQueue.async { self.recover() }
            },
            center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session,
                               queue: nil) { [weak self] notification in
                let reason = (notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int)
                    .flatMap(AVCaptureSession.InterruptionReason.init(rawValue:))
                // In the background the session pauses, and starts again when the app comes back.
                guard reason != .videoDeviceNotAvailableInBackground else { return }
                self?.onSessionEvent?(.interrupted)
            },
            center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session,
                               queue: nil) { [weak self] _ in
                self?.onSessionEvent?(.resumed)
            },
        ]
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Sets the session up on first use and starts it. False if the camera couldn't be used.
    func start(with device: AVCaptureDevice) async -> Bool {
        // AVCaptureDevice isn't Sendable, but it's only used on the session queue from here on.
        nonisolated(unsafe) let device = device
        return await withCheckedContinuation { continuation in
            sessionQueue.async {
                self.wantsRunning = true
                guard self.isConfigured || self.configure(device) else {
                    continuation.resume(returning: false)
                    return
                }
                if !self.session.isRunning { self.session.startRunning() }
                // A start that fails is only reported by a runtime error, so check. Interrupted
                // (in the background, say) still counts: the session starts when that ends.
                continuation.resume(returning: self.session.isRunning || self.session.isInterrupted)
            }
        }
    }

    func stop() {
        sessionQueue.async {
            self.wantsRunning = false
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    /// After a runtime error (media services were reset, say): start the session again, once.
    /// Runs on `sessionQueue`.
    private func recover() {
        guard wantsRunning else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let lastRecovery, now - lastRecovery < Self.recoveryInterval {
            onSessionEvent?(.failed)
            return
        }
        lastRecovery = now
        session.startRunning()
        onSessionEvent?(session.isRunning ? .resumed : .failed)
    }

    private func configure(_ device: AVCaptureDevice) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return false }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: videoQueue)
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        // Frames stay in the sensor's orientation: the finger count only uses distances and
        // angles, and rotating every frame would cost energy.
        isConfigured = true
        return true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastProcessed >= 1 / Self.framesPerSecond,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer)
        else { return }
        lastProcessed = now

        let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
        var hand: HandSkeleton?
        if (try? handler.perform([request])) != nil {
            // The biggest hand is the one held up to the camera.
            hand = (request.results ?? [])
                .compactMap { Self.skeleton(from: $0, imageSize: size) }
                .max { ($0.palmSize ?? 0) < ($1.palmSize ?? 0) }
        }
        let fingers = hand.flatMap(FingerCounter.extendedFingers)
        let count = fingers.map { $0.values.filter { $0 }.count }
        onReading?(HandReading(count: count, fingers: fingers, time: now))
    }

    private static func skeleton(from observation: VNHumanHandPoseObservation, imageSize: CGSize) -> HandSkeleton? {
        guard let points = try? observation.recognizedPoints(.all) else { return nil }
        var joints: [HandJoint: JointPoint] = [:]
        for (name, point) in points {
            if let joint = jointNames[name] {
                joints[joint] = JointPoint(point: point.location, confidence: point.confidence)
            }
        }
        return HandSkeleton(normalized: joints, imageSize: imageSize)
    }

    private static let jointNames: [VNHumanHandPoseObservation.JointName: HandJoint] = [
        .wrist: .wrist,
        .thumbCMC: .thumbCMC, .thumbMP: .thumbMP, .thumbIP: .thumbIP, .thumbTip: .thumbTip,
        .indexMCP: .indexMCP, .indexPIP: .indexPIP, .indexDIP: .indexDIP, .indexTip: .indexTip,
        .middleMCP: .middleMCP, .middlePIP: .middlePIP, .middleDIP: .middleDIP, .middleTip: .middleTip,
        .ringMCP: .ringMCP, .ringPIP: .ringPIP, .ringDIP: .ringDIP, .ringTip: .ringTip,
        .littleMCP: .littleMCP, .littlePIP: .littlePIP, .littleDIP: .littleDIP, .littleTip: .littleTip,
    ]
}

// MARK: - Preview

/// The live camera picture. A rotation coordinator keeps it level when the phone turns.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?

    func makeUIView(context: Context) -> CameraPreviewView {
        let view = CameraPreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.device = device
        return view
    }

    func updateUIView(_ view: CameraPreviewView, context: Context) {
        view.device = device
    }
}

final class CameraPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    // Always an AVCaptureVideoPreviewLayer: `layerClass` says so.
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

    var device: AVCaptureDevice? {
        didSet {
            if device !== oldValue { observeRotation() }
        }
    }

    private var coordinator: AVCaptureDevice.RotationCoordinator?
    private var observation: NSKeyValueObservation?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // The coordinator reports 0° for a layer that isn't on screen yet.
        if window != nil { observeRotation() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if let coordinator { apply(coordinator.videoRotationAngleForHorizonLevelPreview) }
    }

    private func observeRotation() {
        observation?.invalidate()
        observation = nil
        coordinator = nil
        guard let device, window != nil else { return }
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        self.coordinator = coordinator
        apply(coordinator.videoRotationAngleForHorizonLevelPreview)
        // KVO on the coordinator is delivered on the main queue.
        observation = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] coordinator, _ in
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            MainActor.assumeIsolated { self?.apply(angle) }
        }
    }

    private func apply(_ angle: CGFloat) {
        guard let connection = previewLayer.connection, connection.isVideoRotationAngleSupported(angle) else { return }
        connection.videoRotationAngle = angle
    }
}
