import Foundation

/// One reading of head orientation, normalized to degrees.
///
/// `pitchDegrees` is the raw device pitch (relative to the AirPods' own reference
/// frame at the time motion started). It is meaningful only *relative to a baseline*
/// — that is what calibration captures.
///
/// `absoluteTiltDegrees` is derived from the gravity vector and is calibration-free:
/// it answers "how far is the head tilted away from upright, relative to the ground?"
/// We use it as a sanity check so a slumped baseline can be rejected.
struct MotionSample: Equatable {
    /// Raw forward/back head pitch in degrees. Positive = nodding forward/down.
    let pitchDegrees: Double
    /// Signed lateral head tilt (roll) in degrees, baseline-relative like pitch.
    /// Positive = leaning toward the RIGHT shoulder, negative = toward the LEFT.
    let rollDegrees: Double
    /// Absolute tilt from upright, derived from gravity (0 = perfectly upright). Always >= 0.
    let absoluteTiltDegrees: Double
    let timestamp: TimeInterval
}
