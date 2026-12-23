import Foundation

/// User-tunable detection and sharing parameters. Defaults: threshold 15°, hold 5s, quiet 5s.
struct PostureSettings: Codable, Equatable {
    /// X — tilt past baseline (degrees) that counts as slouching (forward OR sideways).
    var thresholdDegrees: Double = 15
    /// Y — how long the slouch must be held continuously before alerting (0–60s).
    var sustainedSeconds: TimeInterval = 5
    /// Z — quiet period after an alert before another can fire (0–120s).
    var cooldownSeconds: TimeInterval = 5
    /// Daily upright target. Retained in saved settings for compatibility.
    var dailyUprightGoalMinutes: Double = DayRecord.dailyGoalMinutes

    var alertHaptics: Bool = true
    var alertSound: Bool = true
    var alertBanner: Bool = true

    var notificationsEnabled: Bool = true
    /// "Session started" / "Session ended" notices when AirPods go in and out.
    var sessionNotices: Bool = true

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
        dailyUprightGoalMinutes = try c.decodeIfPresent(Double.self, forKey: .dailyUprightGoalMinutes) ?? d.dailyUprightGoalMinutes
        alertHaptics = try c.decodeIfPresent(Bool.self, forKey: .alertHaptics) ?? d.alertHaptics
        alertSound = try c.decodeIfPresent(Bool.self, forKey: .alertSound) ?? d.alertSound
        alertBanner = try c.decodeIfPresent(Bool.self, forKey: .alertBanner) ?? d.alertBanner
        notificationsEnabled = try c.decodeIfPresent(Bool.self, forKey: .notificationsEnabled) ?? d.notificationsEnabled
        sessionNotices = try c.decodeIfPresent(Bool.self, forKey: .sessionNotices) ?? d.sessionNotices
        shareSlouchAlerts = try c.decodeIfPresent(Bool.self, forKey: .shareSlouchAlerts) ?? d.shareSlouchAlerts
        friendAlertMinutes = try c.decodeIfPresent(Double.self, forKey: .friendAlertMinutes) ?? d.friendAlertMinutes
        shareLiveStatus = try c.decodeIfPresent(Bool.self, forKey: .shareLiveStatus) ?? d.shareLiveStatus
        nudgeCooldownMinutes = try c.decodeIfPresent(Double.self, forKey: .nudgeCooldownMinutes) ?? d.nudgeCooldownMinutes
    }

    private static let defaults = PostureSettings()
}
