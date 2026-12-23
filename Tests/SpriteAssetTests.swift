import UIKit
import XCTest
@testable import Sitwell

/// Every sprite name the app can request must exist in the bundled asset catalog.
/// Guards the removal of unused art: a missing frame shows as a blank companion.
final class SpriteAssetTests: XCTestCase {
    func testEveryRequestedCompanionFrameExists() {
        var missing: [String] = []
        for species in Species.allCases {
            let avatar = Avatar(species: species)
            var names = [avatar.headImage]
            names += (0..<OtterSprite.postureFrames).map { OtterSprite.name(avatar, "Posture", $0) }
            let samples = OtterSprite.samplesPerKey(species)
            names += (0..<OtterSprite.idleCount(species)).map { OtterSprite.name(avatar, "Idle", $0) }
            names += (0..<OtterSprite.sleepFrames).map { OtterSprite.name(avatar, "Sleep", $0) }
            names += (0..<OtterSprite.walkFrames * samples).map { OtterSprite.name(avatar, "Walk", $0) }
            names += (0..<OtterSprite.stretchCount(species)).map { OtterSprite.name(avatar, "Stretch", $0) }
            for action in [OtterAction.wake, .sleep] {
                names += (0..<action.frames).map { OtterSprite.name(avatar, action.state, $0) }
            }
            for name in Set(names) where UIImage(named: name) == nil {
                missing.append(name)
            }
        }
        XCTAssertEqual(missing.sorted(), [], "Sprite frames missing from the asset catalog")
    }
}
