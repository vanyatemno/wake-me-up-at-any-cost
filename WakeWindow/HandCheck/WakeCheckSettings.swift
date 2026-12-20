import Foundation
import AVFoundation

/// How the user answers the wake-up check's math problems.
nonisolated enum WakeCheckMethod: String, Codable, CaseIterable {
    /// Type each answer with the number pad.
    case keypad
    /// Every answer is 1 to 5: hold up that many fingers to the front camera.
    case fingers

    var title: String {
        switch self {
        case .keypad: "Keypad"
        case .fingers: "Fingers"
        }
    }
}

/// The wake-up check's settings. Saved under its own key, like the banner's settings, so plans
/// saved before it existed still load.
nonisolated struct WakeCheckSettings: Codable, Equatable {
    var method: WakeCheckMethod
    /// With the fingers method: switch to the keypad when the camera can't be used (no access,
    /// no camera) or hasn't seen a hand for a while. Off means the camera is the only way.
    var allowsKeypadFallback: Bool

    init(method: WakeCheckMethod = .keypad, allowsKeypadFallback: Bool = true) {
        self.method = method
        self.allowsKeypadFallback = allowsKeypadFallback
    }

    // Decoded by hand so a missing or unknown value falls back to its default instead of failing.
    private enum CodingKeys: String, CodingKey { case method, allowsKeypadFallback }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawMethod = try? container.decodeIfPresent(String.self, forKey: .method)
        self.init(method: rawMethod.flatMap(WakeCheckMethod.init(rawValue:)) ?? .keypad,
                  allowsKeypadFallback: (try? container.decodeIfPresent(Bool.self, forKey: .allowsKeypadFallback)) ?? true)
    }
}

/// Whether the app may use the camera, in the terms the screens care about.
nonisolated enum CameraPermission: Equatable {
    /// Not asked yet.
    case undetermined
    case allowed
    /// Refused by the user, or restricted (Screen Time, a profile).
    case blocked
}

/// Camera permission for the fingers check.
nonisolated enum CameraAccess {
    static var status: CameraPermission {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined: .undetermined
        case .authorized: .allowed
        default: .blocked
        }
    }

    /// Asks once; later calls just return the stored answer.
    static func request() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .video)
    }

    /// False in the Simulator and on devices without a front camera.
    static var hasFrontCamera: Bool {
        frontCamera != nil
    }

    static var frontCamera: AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front)
    }
}
