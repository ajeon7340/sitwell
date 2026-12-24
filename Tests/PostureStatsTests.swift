import XCTest
@testable import Sitwell

final class PostureStatsTests: XCTestCase {

    private let cal = Calendar.current

    /// A fixed reference "today" so the tests never depend on the wall clock.
    private var today: Date {
        cal.date(from: DateComponents(year: 2026, month: 6, day: 21))!
    }

    private func day(_ offset: Int) -> Date {
        cal.date(byAdding: .day, value: offset, to: today)!
    }

    /// Build a log from (dayOffset, record) pairs, keyed exactly like the app does.
    private func makeLog(_ entries: [(Int, DayRecord)]) -> [String: DayRecord] {
        var log: [String: DayRecord] = [:]
        for (offset, rec) in entries { log[DayKey.key(for: day(offset))] = rec }
        return log
    }

    private let goodRec = DayRecord(good: 1800, bad: 100)   // mostly good
    private let badRec = DayRecord(good: 100, bad: 1800)    // mostly bad

    func testCurrentStreakCountsBackFromToday() {
        let log = makeLog([(0, goodRec), (-1, goodRec), (-2, goodRec)])
        XCTAssertEqual(PostureStats.currentStreak(in: log, asOf: today, calendar: cal), 3)
    }

    func testCurrentStreakBrokenByBadDay() {
        let log = makeLog([(0, goodRec), (-1, badRec), (-2, goodRec)])
        XCTAssertEqual(PostureStats.currentStreak(in: log, asOf: today, calendar: cal), 1)
    }

    func testCurrentStreakCountsFromYesterdayWhenTodayEmpty() {
        // Nothing logged today yet, but yesterday + the day before were good.
        let log = makeLog([(-1, goodRec), (-2, goodRec)])
        XCTAssertEqual(PostureStats.currentStreak(in: log, asOf: today, calendar: cal), 2)
    }

    func testCurrentStreakBrokenByGapDay() {
        // Good today, gap (untracked) yesterday, good before — gap breaks the streak.
        let log = makeLog([(0, goodRec), (-2, goodRec), (-3, goodRec)])
        XCTAssertEqual(PostureStats.currentStreak(in: log, asOf: today, calendar: cal), 1)
    }

    func testBestStreakFindsLongestRun() {
        // A 4-run earlier, then a gap, then a 2-run ending today.
        let log = makeLog([
            (-10, goodRec), (-9, goodRec), (-8, goodRec), (-7, goodRec),  // 4
            (-5, badRec),
            (-1, goodRec), (0, goodRec)                                    // 2
        ])
        XCTAssertEqual(PostureStats.bestStreak(in: log, calendar: cal), 4)
    }

    func testBestStreakZeroWhenNoGoodDays() {
        let log = makeLog([(0, badRec), (-1, badRec)])
        XCTAssertEqual(PostureStats.bestStreak(in: log, calendar: cal), 0)
    }

    func testSummaryTotals() {
        let log = makeLog([(0, goodRec), (-1, goodRec), (-2, badRec)])
        let s = PostureStats.summary(for: PostureStats.lastDays(7, asOf: today, calendar: cal),
                                     in: log, asOf: today, calendar: cal)
        XCTAssertEqual(s.goodDays, 2)
        XCTAssertEqual(s.slouchyDays, 1)
        XCTAssertEqual(s.trackedDays, 3)
        XCTAssertEqual(s.currentStreak, 2)
    }

    func testLastDaysIsOrderedAndSized() {
        let days = PostureStats.lastDays(7, asOf: today, calendar: cal)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.first, day(-6))
        XCTAssertEqual(days.last, day(0))
    }

    func testAdvancedSummaryComputesRunPatternMetrics() {
        let record = DayRecord(good: 900, bad: 180,
                               goodStreaks: [120, 300],
                               slouchStreaks: [30, 90],
                               nudgeCount: 2,
                               nudgeRecoverySeconds: [20, 150],
                               selfCorrections: 2)
        let log = makeLog([(0, record)])
        let summary = PostureStats.advancedSummary(for: [today], in: log)

        XCTAssertEqual(summary.averageGoodRun, 210)
        XCTAssertEqual(summary.averageSlouchRun, 60)
        XCTAssertEqual(summary.longestGoodRun, 300)
        XCTAssertEqual(summary.averageTimeBeforeSlouch, 210)
        XCTAssertEqual(summary.trackedSeconds, 1080)
        XCTAssertEqual(summary.slouchSeconds, 180)
        XCTAssertEqual(summary.slouchEvents, 2)
        XCTAssertEqual(summary.slouchShare, 1.0 / 6.0, accuracy: 0.0001)
        XCTAssertEqual(summary.averageRecoverySeconds, 85)
        XCTAssertEqual(summary.nudgeEffectiveness, 0.5)
        XCTAssertEqual(summary.selfCorrectionRate, 0.5)
        XCTAssertTrue(summary.hasEnoughRunData)
    }

    func testOlderDayRecordDecodesCoachingFieldsSafely() throws {
        let data = Data(#"{"good":120,"bad":30}"#.utf8)
        let record = try JSONDecoder().decode(DayRecord.self, from: data)
        XCTAssertEqual(record.nudgeCount, 0)
        XCTAssertEqual(record.nudgeRecoverySeconds, [])
        XCTAssertEqual(record.selfCorrections, 0)
        XCTAssertNil(record.uprightGoalMinutes)
    }

    func testDailyGoalCompletionUsesSavedGoal() {
        let record = DayRecord(good: 30 * 60, bad: 60, uprightGoalMinutes: 30)
        XCTAssertTrue(record.reachedUprightGoal(fallbackMinutes: 120))
        XCTAssertFalse(DayRecord(good: 29 * 60, uprightGoalMinutes: 30)
            .reachedUprightGoal(fallbackMinutes: 15))
    }

    func testFriendActivityNamesTheSenderAndRecipient() {
        let sent = FriendActivity(id: UUID(), date: Date(), direction: .sent,
                                  fromName: "You", toName: "Alex", kind: .nudge)
        let received = FriendActivity(id: UUID(), date: Date(), direction: .received,
                                      fromName: "Alex", toName: "You", kind: .nudge)

        XCTAssertEqual(sent.title, "You nudged Alex")
        XCTAssertEqual(received.title, "Alex nudged you")
    }
}

final class AuditFixTests: XCTestCase {
    private let cal = Calendar.current

    private func key(daysAgo n: Int) -> String {
        DayKey.key(for: cal.date(byAdding: .day, value: -n, to: Date())!)
    }

    /// A rough first hour today doesn't zero a streak that's still alive.
    func testStreakCountsFromYesterdayWhileTodayIsntGoodYet() {
        var log: [String: DayRecord] = [:]
        log[key(daysAgo: 1)] = DayRecord(good: 1800, bad: 100)
        log[key(daysAgo: 2)] = DayRecord(good: 1800, bad: 100)
        log[key(daysAgo: 0)] = DayRecord(good: 10, bad: 300)    // slouchy so far today
        XCTAssertEqual(PostureStats.currentStreak(in: log), 2)
        log[key(daysAgo: 0)] = DayRecord(good: 1800, bad: 300)  // today turns good
        XCTAssertEqual(PostureStats.currentStreak(in: log), 3)
    }

    func testSecondsOfTrackingDontColorADay() {
        XCTAssertEqual(DayRecord(good: 10, bad: 0).kind, .neutral)
        XCTAssertEqual(DayRecord(good: 0, bad: 60).kind, .neutral)
        XCTAssertEqual(DayRecord(good: 200, bad: 0).kind, .good)
    }

    func testSessionNoticesDefaultOnAndDecodeFromOldSettings() throws {
        let s = try JSONDecoder().decode(PostureSettings.self, from: Data(#"{"thresholdDegrees":12}"#.utf8))
        XCTAssertTrue(s.sessionNotices)
        XCTAssertEqual(s.thresholdDegrees, 12)
        XCTAssertEqual(s.dailyUprightGoalMinutes, 60)
    }

    func testProductionReminderDefaultsAreFastAndPredictable() {
        let settings = PostureSettings()
        XCTAssertEqual(settings.sustainedSeconds, 5)
        XCTAssertEqual(settings.cooldownSeconds, 5)
        XCTAssertEqual(settings.thresholdDegrees, 15)
        XCTAssertEqual(settings.dailyUprightGoalMinutes, 60)
    }
}

@MainActor
final class StatusPrivacyTests: XCTestCase {
    func testRecalibrationClearsDebugTiltInputs() {
        let store = AppStore()
        store.setUsingSimulatedSource(true)
        store.simulatedSource.setPitch(-10)
        store.simulatedSource.setRoll(-30)

        store.recalibrate()

        XCTAssertEqual(store.simulatedSource.pitch, 0)
        XCTAssertEqual(store.simulatedSource.roll, 0)
        XCTAssertEqual(store.forwardDeviation, 0)
        XCTAssertEqual(store.slouchSide, .none)
        XCTAssertFalse(store.isBaselineCalibrated)
    }

    func testGuidedRecalibrationRefusesPausedOrDisconnectedSession() {
        let store = AppStore()
        store.motionAvailable = false
        store.isTrackingSession = false
        XCTAssertFalse(store.startBaselineRecalibration())

        store.motionAvailable = true
        store.isTrackingSession = false
        XCTAssertFalse(store.startBaselineRecalibration())
        XCTAssertFalse(store.isBaselineCalibrated)
    }

    func testGuidedRecalibrationConfirmsOnlyAfterRealBaselineCommit() {
        let store = AppStore()
        store.motionAvailable = true
        store.isTrackingSession = true

        let before = store.calibrationGeneration
        XCTAssertTrue(store.startBaselineRecalibration())
        XCTAssertEqual(store.status, .calibrating)
        XCTAssertFalse(store.isBaselineCalibrated)
        XCTAssertEqual(store.calibrationGeneration, before)

        // Feed steady samples across wear-settle (2s) + stable window (1s).
        var time = 0.0
        for _ in 0..<40 {
            store.handleSample(MotionSample(pitchDegrees: 0, rollDegrees: 0,
                                            absoluteTiltDegrees: 0, timestamp: time))
            time += 0.1
        }

        XCTAssertTrue(store.isBaselineCalibrated)
        XCTAssertEqual(store.calibrationGeneration, before + 1)
        XCTAssertEqual(store.status, .good)
        store.isTrackingSession = false
    }

    func testSideLeansDoNotMirrorTheCompanion() {
        let store = AppStore()
        store.isTrackingSession = true
        var time = 0.0
        func feed(pitch: Double, roll: Double, count: Int = 8) {
            for _ in 0..<count {
                store.handleSample(MotionSample(pitchDegrees: pitch, rollDegrees: roll,
                                                absoluteTiltDegrees: hypot(pitch, roll), timestamp: time))
                time += 0.1
            }
        }
        feed(pitch: 0, roll: 0, count: 60)
        XCTAssertEqual(store.status, .good)
        feed(pitch: 0, roll: -30)
        XCTAssertEqual(store.slouchSide, .left)
        XCTAssertEqual(store.otterPose, .upright)
        feed(pitch: 0, roll: 30)
        XCTAssertEqual(store.slouchSide, .right)
        XCTAssertEqual(store.otterPose, .upright)
        feed(pitch: 30, roll: 0)
        XCTAssertEqual(store.slouchSide, .forward)
        guard case .slouch = store.otterPose else {
            return XCTFail("Forward posture should keep the forward-slouch animation")
        }
        store.recalibrate()
        XCTAssertEqual(store.otterPose, .upright)
        store.isTrackingSession = false
    }

    /// Debug mode must not leave the simulated feed pretending that physical AirPods
    /// are still connected once the developer controls have been turned off.
    func testLeavingDebugRestoresRealMotionSource() {
        let store = AppStore()
        store.setUsingSimulatedSource(true)
        XCTAssertTrue(store.usingSimulatedSource)

        store.setDebugMode(false)

        XCTAssertFalse(store.usingSimulatedSource)
    }

    /// Hiding your status from friends must not change what *you* see.
    func testLiveStatusSharingOnlyAffectsWhatFriendsSee() {
        let store = AppStore()
        var s = store.settings
        s.shareLiveStatus = false
        store.updateSettings(s)
        store.isTrackingSession = true
        store.status = .slouching
        XCTAssertEqual(store.localStatus, .slouching)
        XCTAssertEqual(store.liveStatus, .away)
        XCTAssertEqual(store.myProfile.status, .away)
        s.shareLiveStatus = true
        store.updateSettings(s)
        XCTAssertEqual(store.liveStatus, .slouching)
        store.isTrackingSession = false
    }
}

@MainActor
final class AdAccessTests: XCTestCase {
    func testAdsWaitForEntitlements() {
        let premium = PremiumStore()
        XCTAssertFalse(premium.didCheckEntitlements)
        XCTAssertFalse(premium.allowsAds)
    }

    #if DEBUG
    func testPremiumBlocksRewardedRequestsAndUnlocksAnalytics() async {
        let premium = PremiumStore()
        premium.debugPremiumOverride = true
        let ads = SitwellAds()
        XCTAssertFalse(premium.allowsAds)
        XCTAssertTrue(ads.canViewAnalytics(with: premium))
        await ads.watchForAnalytics(with: premium)
        XCTAssertFalse(ads.isPreparing)
        XCTAssertFalse(ads.isLoadingReward)
        XCTAssertNil(ads.message)
    }

    func testDebugBuildContainsTestUnits() {
        XCTAssertTrue(SitwellAds.isBannerConfigured)
        XCTAssertEqual(SitwellAds().bannerID, "ca-app-pub-3940256099942544/2934735716")
        XCTAssertTrue(SitwellAds().isRewardConfigured)
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "SitwellRewardedAdUnitID") as? String,
                       "ca-app-pub-3940256099942544/1712485313")
    }
    #endif

    func testDayPassExpiryAndRelaunch() {
        let key = "analyticsAdPassExpiry"
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: key)
        defer { defaults.set(previous, forKey: key) }
        defaults.set(Date().addingTimeInterval(600), forKey: key)
        let valid = SitwellAds()
        valid.expirePassIfNeeded()
        XCTAssertTrue(valid.hasAnalyticsPass)
        XCTAssertTrue(valid.canViewAnalytics(with: PremiumStore()))
        defaults.set(Date().addingTimeInterval(-1), forKey: key)
        let expired = SitwellAds()
        XCTAssertFalse(expired.hasAnalyticsPass)
        expired.expirePassIfNeeded()
        XCTAssertNil(expired.expiresAt)
        XCTAssertNil(defaults.object(forKey: key))
        XCTAssertFalse(SitwellAds().canViewAnalytics(with: PremiumStore()))
    }
}
