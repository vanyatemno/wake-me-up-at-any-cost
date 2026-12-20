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
        /// No front camera (the Simulator), or the session couldn't be set up.
        case unavailable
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
        if state == .running { state = .idle }
        reading = nil
    }

    private func receive(_ reading: HandReading) {
        guard wantsRunning else { return }
        self.reading = reading
    }
}

/// The capture session and the Vision work. Runs on its own queues: `sessionQueue` for starting
/// and stopping (both block), `videoQueue` for the frames.
nonisolated final class HandFramePipeline: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate,
                                           @unchecked Sendable {
    let session = AVCaptureSession()
    /// Called on the video queue with each processed frame's result. Set once, before `start`.
    var onReading: (@Sendable (HandReading) -> Void)?

    /// Frames are processed at most this often: plenty for a held pose, and easy on the battery.
    static let framesPerSecond: Double = 15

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
    /// Only touched on `videoQueue`.
    private var lastProcessed: TimeInterval = 0

    /// Sets the session up on first use and starts it. False if the camera couldn't be used.
    func start(with device: AVCaptureDevice) async -> Bool {
        // AVCaptureDevice isn't Sendable, but it's only used on the session queue from here on.
        nonisolated(unsafe) let device = device
        return await withCheckedContinuation { continuation in
            sessionQueue.async {
                guard self.isConfigured || self.configure(device) else {
                    continuation.resume(returning: false)
                    return
                }
                if !self.session.isRunning { self.session.startRunning() }
                continuation.resume(returning: true)
            }
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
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
