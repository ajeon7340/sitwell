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

    func testOtterAndFoxUseEveryDrawingWithoutSpeedingUpTheActions() {
        for species in [Species.otter, .fox] {
            let avatar = Avatar(species: species)
            XCTAssertEqual(OtterSprite.idleCount(species), 60)
            for tick in 0...120 {
                let time = Double(tick) / 20
                XCTAssertEqual(OtterSprite.idleFrame(at: time, species: species), tick % 60)
            }
            XCTAssertEqual(OtterSprite.stretchCount(species), 46)
            XCTAssertEqual(OtterSprite.stretchFrame(at: 0, species: species), 0)
            XCTAssertEqual(OtterSprite.stretchFrame(at: OtterAction.stretch.duration, species: species), 45)
            let names = (0..<48).map { OtterSprite.name(avatar, "Wake", $0) }
            XCTAssertEqual(Set(names).count, 48)
            for i in 0..<48 {
                let elapsed = Double(i) * OtterAction.sleep.frameDuration
                XCTAssertEqual(OtterAction.sleep.frameIndex(at: elapsed), 47 - i)
            }
        }
    }

    func testEverySpeciesHasEveryFrame() {
        let bundle = Bundle(for: AppStore.self)
        for species in Species.allCases {
            let avatar = Avatar(species: species)
            for (state, count) in [("Idle", OtterSprite.idleCount(species)),
                                   ("Walk", OtterSprite.walkFrames * OtterSprite.samplesPerKey(species)),
                                   ("Posture", OtterSprite.postureFrames),
                                   ("Sleep", OtterSprite.sleepFrames),
                                   ("Wake", OtterAction.wake.frames),
                                   ("Stretch", OtterSprite.stretchCount(species))] {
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

    func testWakeOffsetsMatchBothEndsOfTheTransition() {
        for species in Species.allCases {
            let last = OtterAction.wake.frames - 1
            XCTAssertEqual(OtterSprite.wakeOffset(species, frame: last), 0)
            XCTAssertEqual(OtterSprite.wakeOffset(species, frame: last + 1), 0)
            for frame in 0...last {
                let offset = OtterSprite.wakeOffset(species, frame: frame)
                XCTAssertEqual(offset, OtterSprite.wakeOffset(species, frame: frame - frame % 3))
                XCTAssertLessThan(abs(offset), 0.05)
            }
        }
        XCTAssertEqual(OtterSprite.wakeOffset(.turtle, frame: 0), 16.0 / 360)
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

/// Today's status and name labels sit above and below the companion.
@MainActor
final class CompanionPlacementTests: XCTestCase {
    func testTurtleKeepsAdFreeLayoutThroughoutBannerTransitions() {
        for height: CGFloat in [598, 714] {
            let premium = HomeHeroLayout(species: .turtle, bannerVisible: false,
                                         fullHeight: height, remainingHeight: height)
            XCTAssertEqual(premium.availableHeight, height)
            XCTAssertEqual(premium.widthFraction, 0.87)
            XCTAssertEqual(premium.heightFraction, 0.91)
            for visible in [true, false] {
                for inset: CGFloat in [0, 45, 91, 110] {
                    XCTAssertEqual(HomeHeroLayout(species: .turtle, bannerVisible: visible,
                                                  fullHeight: height, remainingHeight: height - inset), premium)
                }
            }
        }
    }

    func testOtherSpeciesStillCompactForAds() {
        for species in [Species.fox, .otter] {
            let layout = HomeHeroLayout(species: species, bannerVisible: true,
                                        fullHeight: 714, remainingHeight: 623)
            XCTAssertEqual(layout.availableHeight, 623)
            XCTAssertEqual(layout.widthFraction, 0.68)
            XCTAssertEqual(layout.heightFraction, 0.70)
        }
    }

    func testCompanionStaysBetweenTheLabelStrips() {
        for container in [168.0, 224, 240, 420] as [CGFloat] {
            for preferred in [90.0, container * 0.70, container * 0.91] as [CGFloat] {
                let p = CompanionScene.placement(containerHeight: container, preferredHeight: preferred,
                                                 topClearance: 34, bottomClearance: 34)
                let top = container / 2 + p.offset - p.height / 2
                XCTAssertGreaterThanOrEqual(top, 34 - 0.001)
                XCTAssertLessThanOrEqual(top + p.height, container - 34 + 0.001)
                XCTAssertLessThanOrEqual(p.height, preferred)
            }
        }
    }

    func testRoomyCardKeepsTheCompanionOnTheClearing() {
        let p = CompanionScene.placement(containerHeight: 400, preferredHeight: 200,
                                         topClearance: 34, bottomClearance: 34)
        XCTAssertEqual(p.height, 200)
        let top = 400 / 2 + p.offset - p.height / 2
        XCTAssertEqual(top + p.height * 0.93, 400 * 0.84, accuracy: 0.001)
    }
}
