import XCTest
import UIKit
@testable import Sitwell

final class CompanionTests: XCTestCase {
    func testLegacyRoomLookKeepsSelectedSpecies() throws {
        let legacy = Data(#"{"species":"fox","room":"RoomSage","items":{"wall":"Window"}}"#.utf8)
        let look = try JSONDecoder().decode(OtterLook.self, from: legacy)
        XCTAssertEqual(look.species, .fox)
        let encoded = try JSONEncoder().encode(look)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: String])
        XCTAssertEqual(fields, ["species": "fox"])
    }

    func testPoseForwardAmountIsOrdered() {
        XCTAssertEqual(OtterPose.upright.forward, 0)
        XCTAssertLessThan(OtterPose.slouch(0).forward, OtterPose.slouch(1).forward)
        XCTAssertEqual(OtterPose.slouch(5).forward, OtterPose.slouch(1).forward, "Clamped")
        XCTAssertTrue(OtterPose.slouch(0.2).isSlouching)
        XCTAssertFalse(OtterPose.resting.isSlouching)
    }

    func testIdleLoopUsesTheCompleteTwentyFrameSheet() {
        XCTAssertEqual(OtterSprite.idleDurations.count, 20)
        XCTAssertEqual(OtterSprite.idleCycle, 3, accuracy: 1e-9)
        XCTAssertEqual(OtterSprite.idleFrame(at: 0), 0, "Starts on the master")
        XCTAssertEqual(OtterSprite.idleFrame(at: 1.7), 11, "Maps time to a stable frame")
        XCTAssertEqual(OtterSprite.idleFrame(at: 2.9), 19)
        XCTAssertEqual(OtterSprite.idleFrame(at: OtterSprite.idleCycle + 0.1), 0, "Loops")
    }

    /// The three companions share the outfit-free frame contract: every state the view
    /// asks for, at the same counts, plus a head crop.
    func testEverySpeciesHasEveryFrame() {
        let bundle = Bundle(for: AppStore.self)
        for species in Species.allCases {
            let avatar = Avatar(species: species)
            for (state, count) in [("Idle", OtterSprite.idleDurations.count), ("Walk", OtterSprite.walkFrames),
                                   ("Posture", OtterSprite.postureFrames),
                                   ("Sleep", OtterSprite.sleepFrames),
                                   ("Wake", OtterAction.wake.frames),
                                   ("Stretch", OtterAction.stretch.frames)] {
                for n in 0..<count {
                    XCTAssertNotNil(UIImage(named: OtterSprite.name(avatar, state, n), in: bundle, with: nil),
                                    "\(species) \(state) \(n)")
                }
            }
            XCTAssertNotNil(UIImage(named: avatar.headImage, in: bundle, with: nil), avatar.headImage)
        }
    }

    func testTurtleIsTheDefaultAndOldLooksBecomeTurtles() throws {
        XCTAssertEqual(OtterLook().species, .turtle)
        let old = try JSONDecoder().decode(OtterLook.self, from: Data(#"{"fur":2,"room":"RoomSage"}"#.utf8))
        XCTAssertEqual(old.species, .turtle)
        let future = try JSONDecoder().decode(OtterLook.self, from: Data(#"{"species":"dragon"}"#.utf8))
        XCTAssertEqual(future.species, .turtle, "Unknown species fall back")
        let fox = OtterLook(species: .fox)
        XCTAssertEqual(try JSONDecoder().decode(OtterLook.self, from: JSONEncoder().encode(fox)).species, .fox)
    }

    func testSlouchKeepsContinuousPostureProgress() {
        XCTAssertEqual(OtterPose.upright.postureProgress, 0)
        XCTAssertEqual(OtterPose.slouch(0).postureProgress, 0)
        XCTAssertEqual(OtterPose.slouch(0.5).postureProgress, 0.5)
        XCTAssertEqual(OtterPose.slouch(5).postureProgress, 1, "Clamped")
        XCTAssertEqual(OtterPose.lean(1).postureProgress, 0.24)
    }

    func testSleepSequencePingPongsWithoutSnapping() {
        XCTAssertEqual(OtterSprite.sleepSequence.first, 0)
        XCTAssertEqual(OtterSprite.sleepSequence.last, 1)
        XCTAssertEqual(OtterSprite.sleepSequence.count, 30)
        XCTAssertEqual(OtterSprite.sleepFrame(at: 0), 0)
        XCTAssertEqual(OtterSprite.sleepFrame(at: 16 * OtterSprite.sleepFrameDuration), 14)
    }

    func testSleepActionPlaysWakeSheetInReverse() {
        XCTAssertEqual(OtterAction.sleep.state, "Wake")
        XCTAssertTrue(OtterAction.sleep.playsInReverse)
        XCTAssertFalse(OtterAction.wake.playsInReverse)
    }

    func testTurtleUsesItsAuthoredPostureAndReturnsFromTheCurrentLean() {
        let turtle = Avatar(species: .turtle)
        XCTAssertEqual(OtterSprite.name(turtle, "Posture", 9), "TurtlePosture9")
        XCTAssertEqual(OtterSprite.name(turtle, "Posture", 47), "TurtlePosture47")
        XCTAssertEqual(OtterSprite.name(turtle, "Wake", 47), "TurtleWake15")
        let start = OtterAction.wakeFrame(forPostureFrame: 24)
        let elapsed = Double(OtterAction.sleep.frames - 1 - start) * OtterAction.sleep.frameDuration
        let visible = OtterAction.sleep.frameIndex(at: elapsed)
        XCTAssertEqual(OtterSprite.name(turtle, "Wake", visible), "TurtlePosture24")
    }
}
