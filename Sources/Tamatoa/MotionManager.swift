//
//  MotionManager.swift
//
//
//  Created by Henrik Storch on 17/07/2025
//

import SwiftUI
import CoreMotion
import simd

@MainActor
public class MotionManager: ObservableObject {
    @Published public private(set) var yaw: CGFloat = 0
    @Published public private(set) var pitch: CGFloat = 0
    @Published public private(set) var roll: CGFloat = 0
    
    var totalRotation: CGFloat {
        roll + yaw + pitch
    }
    
    public var userDevicePitch: CGFloat {
        pitch + defaultUserDeviceAngle.radians
    }
    
    public var isTrackingMotion: Bool {
        motionInput.isDeviceMotionActive
    }
    
    /// The default angle for the user's device orientation, used to calibrate or offset the device's pitch measurement.
    ///
    /// This value represents the typical ergonomic angle for the device, improving pitch accuracy.
    /// A negative value assumes the device is slightly tilted toward the user, such as when held upright.
    ///
    /// Adjust this value if your application assumes a different neutral device orientation.
    public var defaultUserDeviceAngle: Angle = Angle.degrees(-25)
    
    var motionInput = CMMotionManager()
    
    static public let main = MotionManager()

    /// Sets the interval at which device motion updates are delivered to the motion manager.
    ///
    /// - Parameter interval: The time interval between each device motion update. A lower value results in more frequent motion data readings
    ///  but potentially higher power consumption.
    ///
    /// The default interval is set to 0.1 seconds (10 Hz).
    ///
    /// - Note: The actual delivery rate may be affected by system conditions, such as device performance limitations or power-saving modes.
    public func setMotionUpdateInterval(_ interval: TimeInterval) {
        motionInput.deviceMotionUpdateInterval = interval
    }
    
    public func startDeviceMotionUpdates() throws {
        guard !isTrackingMotion else {
            return
        }
        
        guard motionInput.isDeviceMotionAvailable else {
            throw NSError(domain: "MotionManagerError", code: 0, userInfo: [NSLocalizedDescriptionKey: "Device motion is not available."])
        }
        
        // Let Core Motion report attitude in the window's frame. On iPhone Duo the inner display is mounted a quarter
        // turn from the chassis the sensors are fixed to, so the interface orientation alone can't map the axes;
        // the motion body also tracks which display the app is on.
        var hasMotionBody = false
        if #available(iOS 27.0, *) {
            let window = Self.activeWindowScene()?.keyWindow
            motionInput.deviceMotionBody = window
            hasMotionBody = window != nil
        }

        // Main queue: the handler publishes to SwiftUI and reads the window scene's orientation.
        motionInput.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let attitude = hasMotionBody
                ? (pitch: CGFloat(motion.attitude.pitch), roll: CGFloat(motion.attitude.roll), yaw: CGFloat(motion.attitude.yaw))
                : Self.attitude(motion.attitude.quaternion, in: Self.currentInterfaceOrientation())
            self.yaw = attitude.yaw
            self.pitch = attitude.pitch
            self.roll = attitude.roll
        }
    }
    
    public func stopDeviceMotionUpdates() {
        if isTrackingMotion {
            motionInput.stopDeviceMotionUpdates()
            yaw = 0
            pitch = 0
            roll = 0
        }
    }
    
    private init() {
        motionInput.deviceMotionUpdateInterval = 0.1;
    }
}

extension MotionManager {
    /// Expresses the device attitude in the interface's frame instead of the device body's, for systems without
    /// `CMMotionManager.deviceMotionBody`.
    ///
    /// Core Motion measures pitch and roll against the device's portrait axes. When the interface is rotated
    /// (e.g. iPad in landscape), those axes no longer match the screen, so tilting the
    /// top edge towards the user would move the effect sideways. Rotating the attitude about the screen normal by
    /// the interface rotation fixes that. Conjugating (rather than only rotating the body frame) also rotates the
    /// reference frame, so yaw keeps starting near zero.
    nonisolated static func attitude(_ quaternion: CMQuaternion,
                         in orientation: UIInterfaceOrientation) -> (pitch: CGFloat, roll: CGFloat, yaw: CGFloat) {
        let device = simd_quatd(ix: quaternion.x, iy: quaternion.y, iz: quaternion.z, r: quaternion.w)
        let interfaceRotation = simd_quatd(angle: orientation.rotationFromDevice, axis: simd_double3(0, 0, 1))
        let attitude = interfaceRotation.inverse * device * interfaceRotation

        // Same Z-X'-Y'' Euler decomposition Core Motion uses for `CMAttitude`. Matrix is column-major: m[column][row].
        let m = simd_matrix3x3(attitude)
        let pitch = asin(min(max(m[1][2], -1), 1))
        let roll = atan2(-m[0][2], m[2][2])
        let yaw = atan2(-m[1][0], m[1][1])
        return (CGFloat(pitch), CGFloat(roll), CGFloat(yaw))
    }

    static func activeWindowScene() -> UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
    }

    static func currentInterfaceOrientation() -> UIInterfaceOrientation {
        guard let scene = activeWindowScene() else {
            return .portrait
        }
        if #available(iOS 16.0, *) {
            return scene.effectiveGeometry.interfaceOrientation
        } else {
            return scene.interfaceOrientation
        }
    }
}

private extension UIInterfaceOrientation {
    /// Rotation of the interface's axes relative to the device body's, about the screen normal, counter-clockwise.
    var rotationFromDevice: Double {
        switch self {
        // Device top points left, so the interface's x-axis is the device's -y.
        case .landscapeRight: -.pi / 2
        case .landscapeLeft: .pi / 2
        case .portraitUpsideDown: .pi
        default: 0
        }
    }
}
