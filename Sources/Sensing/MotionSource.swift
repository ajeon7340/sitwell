import Foundation
import Combine

/// Abstracts where head-motion comes from so the posture engine never cares whether
/// the samples originate from real AirPods or a debug simulator. The real device path
/// and the simulator path are interchangeable — no logic downstream changes.
protocol MotionSource: AnyObject {
    /// True when the platform can deliver head motion at all (AirPods worn & supported).
    var isAvailable: AnyPublisher<Bool, Never> { get }
    /// Stream of normalized samples while running.
    var samples: AnyPublisher<MotionSample, Never> { get }
    func start()
    func stop()

    /// Temporarily halt sample delivery WITHOUT tearing the session down or dropping
    /// `isAvailable`. Used to duty-cycle the sensor while posture has been good for a
    /// while: streaming head motion 25–60 Hz over Bluetooth nonstop is the dominant
    /// power cost of a tracking session, and most of that time the user is sitting fine.
    /// Unlike `stop()`, a paused source still reports available — downstream must not
    /// interpret the silence as "AirPods removed" (which would end the session).
    func pause()
    /// Resume sample delivery after `pause()`. No-op when not paused.
    func resume()
    /// Off screen, samples can arrive later and in bunches, so silence is judged more patiently.
    func setBackground(_ background: Bool)
}
