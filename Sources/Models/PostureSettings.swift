import Foundation

/// Calm, real-time synthesized ambient soundscapes that also allow iOS to keep
/// AirPods posture tracking active in the background when enabled by the user.
enum FocusSoundKind: String, Codable, CaseIterable, Identifiable {
    case brownNoise
    case softRain
    case meadowBreeze

    var id: String { rawValue }

    var title: String {
        switch self {
        case .brownNoise: return "Brown Noise"
        case .softRain: return "Soft Rain"
        case .meadowBreeze: return "Meadow Breeze"
        }
    }

    var subtitle: String {
        switch self {
        case .brownNoise: return "Warm, low hum"
        case .softRain: return "Gentle rainfall"
        case .meadowBreeze: return "Soft swaying air"
        }
    }

    var symbol: String {
        switch self {
        case .brownNoise: return "waveform"
        case .softRain: return "cloud.rain.fill"
        case .meadowBreeze: return "wind"
        }
    }
}

/// User-tunable detection and sharing parameters. Defaults: threshold 15°, hold 5s, quiet 5s.
struct PostureSettings: Codable, Equatable {
    /// Focus Sound slider range. The bottom is quiet but never silent (see `focusSoundGain`),
    /// and the middle is the normal level.
    static let minFocusSoundVolume: Double = 0.0
    static let maxFocusSoundVolume: Double = 1.0
    static let defaultFocusSoundVolume: Double = 0.5

    /// Output gain at the middle: what the slider's minimum (0.10) gave up to 1.0.7 (47).
    static let normalFocusSoundGain = legacyFocusSoundGain(0.10)
    static let maxFocusSoundGain = legacyFocusSoundGain(1.0)
    /// How far the bottom of the slider sits below the normal level.
    static let focusSoundQuietRangeDB: Double = 12

    /// Gain for a slider value: even steps in decibels, down from the normal level in the
    /// lower half and up to the old maximum in the upper half.
    static func focusSoundGain(_ volume: Double) -> Double {
        let offset = (clampedFocusSoundVolume(volume) - 0.5) * 2
        let rangeDB = offset < 0 ? focusSoundQuietRangeDB
            : 20 * log10(maxFocusSoundGain / normalFocusSoundGain)
        return normalFocusSoundGain * pow(10, offset * rangeDB / 20)
    }

    /// The curve before the slider was re-centred. Only for converting old saves.
    static func legacyFocusSoundGain(_ volume: Double) -> Double {
        0.035 + pow(volume, 1.55) * 0.24
    }

    /// The slider value that sounds exactly as loud as `volume` did on the old scale.
    static func focusSoundVolume(fromLegacy volume: Double) -> Double {
        let decibels = 20 * log10(legacyFocusSoundGain(max(0.10, volume)) / normalFocusSoundGain)
        let maxDecibels = 20 * log10(maxFocusSoundGain / normalFocusSoundGain)
        return clampedFocusSoundVolume(0.5 + 0.5 * decibels / maxDecibels)
    }

    /// Version of the shipped defaults a save has been brought up to.
    static let currentDefaultsVersion = 2

    /// Moves people still on an old shipped default to the new one. Runs once per save
    /// (`version` is nil before this existed), so a value chosen afterwards is kept.
    static func migratingDefaults(_ settings: PostureSettings, from version: Int?) -> PostureSettings {
        let version = version ?? 0
        var result = settings
        if version < 1 && result.sustainedSeconds == 20 && result.cooldownSeconds == 30 {
            result.sustainedSeconds = 5
            result.cooldownSeconds = 5
        }
        if version < 2 {
            // The volume scale changed. A pre-Focus-Sound save that had no saved volume
            // already fell back to the new middle on decode; otherwise an old default
            // (0.35 only if it never moved to 0.25) goes to the new middle and a chosen
            // level keeps its loudness.
            if result.hasSavedFocusSoundVolume.value {
                let volume = result.focusSoundVolume
                let onOldDefault = abs(volume - 0.25) < 0.001 || (version < 1 && abs(volume - 0.35) < 0.001)
                result.focusSoundVolume = onOldDefault ? defaultFocusSoundVolume
                    : focusSoundVolume(fromLegacy: volume)
            }
            result.hasSavedFocusSoundVolume.value = true
        }
        return result
    }

    static func clampedFocusSoundVolume(_ value: Double) -> Double {
        min(maxFocusSoundVolume, max(minFocusSoundVolume, value))
    }

    /// X — tilt past baseline (degrees) that counts as slouching (forward OR sideways).
    var thresholdDegrees: Double = 15
    /// Y — how long the slouch must be held continuously before alerting (0–60s).
    var sustainedSeconds: TimeInterval = 5
    /// Z — quiet period after an alert before another can fire (0–120s).
    var cooldownSeconds: TimeInterval = 5
    /// Daily upright target (15–240 minutes). Applies to today and later days.
    var dailyUprightGoalMinutes: Double = DayRecord.defaultGoalMinutes

    var alertHaptics: Bool = true
    var alertSound: Bool = true
    var alertBanner: Bool = true

    var notificationsEnabled: Bool = true
    /// "Session started" / "Session ended" notices when AirPods go in and out.
    var sessionNotices: Bool = true

    // MARK: Focus Sound (optional ambient audio enabling background tracking)

    /// User-controlled Focus Sound playback during active posture sessions.
    /// Off by default so Sitwell remains foreground-only until the user opts in.
    var focusSoundEnabled: Bool = false
    var focusSoundManuallyDisabled = false
    var focusSoundKind: FocusSoundKind = .brownNoise
    var focusSoundVolume: Double = PostureSettings.defaultFocusSoundVolume
    /// Allows Focus Sound to play quietly alongside music, podcasts, or calls.
    var focusSoundMixWithOthers: Bool = true
    /// Plays a gentle synthesized audio chime through the active session when slouching.
    var focusSoundPostureChime: Bool = true

    // MARK: Friends

    /// Tell friends when I've been slouching for `friendAlertMinutes` straight. The whole
    /// point of sitting with friends is that they can nudge you back up — but it's still
    /// the owner's posture, so it's one tap to turn off.
    var shareSlouchAlerts: Bool = true
    /// Continuous slouching (minutes) before friends hear about it.
    var friendAlertMinutes: Double = 5
    /// Show my live status (sitting tall / slouching / away) in friends' rooms.
    var shareLiveStatus: Bool = true
    /// How often you can nudge the same friend (minutes).
    var nudgeCooldownMinutes: Double = 5

    /// Tracks whether `focusSoundVolume` came from a decoded save or fell back to the
    /// current default because the key predates Focus Sound. Excluded from persistence
    /// and equality.
    private struct IgnoredInEquality<Value>: Equatable {
        var value: Value
        static func == (lhs: Self, rhs: Self) -> Bool { true }
    }
    private var hasSavedFocusSoundVolume = IgnoredInEquality(value: true)

    private enum CodingKeys: String, CodingKey {
        case thresholdDegrees, sustainedSeconds, cooldownSeconds, dailyUprightGoalMinutes
        case alertHaptics, alertSound, alertBanner
        case notificationsEnabled, sessionNotices
        case focusSoundEnabled, focusSoundManuallyDisabled, focusSoundKind, focusSoundVolume
        case focusSoundMixWithOthers, focusSoundPostureChime
        case shareSlouchAlerts, friendAlertMinutes, shareLiveStatus, nudgeCooldownMinutes
    }

    init() {}

    // Every key is optional on decode, so adding a setting never resets a saved one.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = PostureSettings.defaults
        thresholdDegrees = try c.decodeIfPresent(Double.self, forKey: .thresholdDegrees) ?? d.thresholdDegrees
        sustainedSeconds = try c.decodeIfPresent(Double.self, forKey: .sustainedSeconds) ?? d.sustainedSeconds
        cooldownSeconds = try c.decodeIfPresent(Double.self, forKey: .cooldownSeconds) ?? d.cooldownSeconds
        dailyUprightGoalMinutes = DayRecord.clampedGoal(
            try c.decodeIfPresent(Double.self, forKey: .dailyUprightGoalMinutes) ?? d.dailyUprightGoalMinutes)
        alertHaptics = try c.decodeIfPresent(Bool.self, forKey: .alertHaptics) ?? d.alertHaptics
        alertSound = try c.decodeIfPresent(Bool.self, forKey: .alertSound) ?? d.alertSound
        alertBanner = try c.decodeIfPresent(Bool.self, forKey: .alertBanner) ?? d.alertBanner
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? d.notificationsEnabled
        sessionNotices = try c.decodeIfPresent(Bool.self, forKey: .sessionNotices) ?? d.sessionNotices
        focusSoundManuallyDisabled = try c.decodeIfPresent(Bool.self, forKey: .focusSoundManuallyDisabled) ?? false
        focusSoundEnabled = try c.decodeIfPresent(Bool.self, forKey: .focusSoundEnabled) ?? d.focusSoundEnabled
        focusSoundKind = try c.decodeIfPresent(FocusSoundKind.self, forKey: .focusSoundKind) ?? d.focusSoundKind
        if let decodedVolume = try c.decodeIfPresent(Double.self, forKey: .focusSoundVolume) {
            focusSoundVolume = Self.clampedFocusSoundVolume(decodedVolume)
            hasSavedFocusSoundVolume = IgnoredInEquality(value: true)
        } else {
            focusSoundVolume = d.focusSoundVolume
            hasSavedFocusSoundVolume = IgnoredInEquality(value: false)
        }
        focusSoundMixWithOthers = try c.decodeIfPresent(Bool.self, forKey: .focusSoundMixWithOthers) ?? d.focusSoundMixWithOthers
        focusSoundPostureChime = try c.decodeIfPresent(Bool.self, forKey: .focusSoundPostureChime) ?? d.focusSoundPostureChime
        shareSlouchAlerts = try c.decodeIfPresent(Bool.self, forKey: .shareSlouchAlerts) ?? d.shareSlouchAlerts
        friendAlertMinutes = try c.decodeIfPresent(Double.self, forKey: .friendAlertMinutes) ?? d.friendAlertMinutes
        shareLiveStatus = try c.decodeIfPresent(Bool.self, forKey: .shareLiveStatus) ?? d.shareLiveStatus
        nudgeCooldownMinutes = try c.decodeIfPresent(Double.self, forKey: .nudgeCooldownMinutes) ?? d.nudgeCooldownMinutes
    }

    private static let defaults = PostureSettings()
}
