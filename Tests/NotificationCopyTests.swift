import XCTest
@testable import Sitwell

final class NotificationCopyTests: XCTestCase {

    func testSessionEndedSummarizesGoodMinutes() {
        let body = NotificationManager.sessionEndedBody(goodMinutes: 23)
        XCTAssertTrue(body.contains("23 min"), "Summary should include the good-posture minutes")
    }

    func testSessionEndedHandlesAShortSession() {
        let body = NotificationManager.sessionEndedBody(goodMinutes: 0)
        XCTAssertFalse(body.contains("0 min"), "A <1 min session shouldn't brag about 0 minutes")
        XCTAssertTrue(body.localizedCaseInsensitiveContains("disconnected"))
    }
}
