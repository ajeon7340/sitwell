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
    /// Minimum audible volume when Focus Sound is active (never silent audio).
    static let minFocusSoundVolume: Double = 0.10
    static let maxFocusSoundVolume: Double = 1.0
    static let defaultFocusSoundVolume: Double = 0.25

    /// Version of the shipped defaults a save has been brought up to.
    static let currentDefaultsVersion = 1

    /// Moves people still on an old shipped default to the new one. Runs once per save
    /// (`version` is nil before this existed), so a value chosen afterwards is kept.
    static func migratingDefaults(_ settings: PostureSettings, from version: Int?) -> PostureSettings {
        guard (version ?? 0) < currentDefaultsVersion else { return settings }
        var result = settings
        if result.sustainedSeconds == 20 && result.cooldownSeconds == 30 {
            result.sustainedSeconds = 5
            result.cooldownSeconds = 5
        }
        if abs(result.focusSoundVolume - 0.35) < 0.001 {
            result.focusSoundVolume = defaultFocusSoundVolume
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
        let decodedVolume = try c.decodeIfPresent(Double.self, forKey: .focusSoundVolume) ?? d.focusSoundVolume
        focusSoundVolume = Self.clampedFocusSoundVolume(decodedVolume)
        focusSoundMixWithOthers = try c.decodeIfPresent(Bool.self, forKey: .focusSoundMixWithOthers) ?? d.focusSoundMixWithOthers
        focusSoundPostureChime = try c.decodeIfPresent(Bool.self, forKey: .focusSoundPostureChime) ?? d.focusSoundPostureChime
        shareSlouchAlerts = try c.decodeIfPresent(Bool.self, forKey: .shareSlouchAlerts) ?? d.shareSlouchAlerts
        friendAlertMinutes = try c.decodeIfPresent(Double.self, forKey: .friendAlertMinutes) ?? d.friendAlertMinutes
        shareLiveStatus = try c.decodeIfPresent(Bool.self, forKey: .shareLiveStatus) ?? d.shareLiveStatus
        nudgeCooldownMinutes = try c.decodeIfPresent(Double.self, forKey: .nudgeCooldownMinutes) ?? d.nudgeCooldownMinutes
    }

    private static let defaults = PostureSettings()
}
