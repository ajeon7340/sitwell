import XCTest
@testable import Sitwell

final class SocialSafetyTests: XCTestCase {
    func testDemoOwnerStartsLinkedToPreviewFriend() async throws {
        let backend = DemoBackend(ownerCode: "USER22")

        let linked = try await backend.linkedCodes(for: "USER22", among: DemoBackend.demoCodes)

        XCTAssertEqual(linked, Set(["MINA42"]))
    }

    func testDemoBlockIsEnforcedInBothDirections() async throws {
        let backend = DemoBackend()
        try await backend.link(from: "USER22", myName: "User", to: "MINA42")

        let linkedBeforeBlock = try await backend.linkedCodes(for: "USER22", among: ["MINA42"])
        XCTAssertEqual(linkedBeforeBlock, Set(["MINA42"]))

        try await backend.block("USER22", "MINA42")

        let blockedByUser = try await backend.blockedCodes(for: "USER22", among: ["MINA42"])
        let blockedForFriend = try await backend.blockedCodes(for: "MINA42", among: ["USER22"])
        let linkedAfterBlock = try await backend.linkedCodes(for: "USER22", among: ["MINA42"])
        XCTAssertEqual(blockedByUser, Set(["MINA42"]))
        XCTAssertEqual(blockedForFriend, Set(["USER22"]))
        XCTAssertTrue(linkedAfterBlock.isEmpty)
    }

    func testDeleteFriendsDataRemovesProfileAndOwnedRelationships() async throws {
        let backend = DemoBackend()
        let profile = FriendProfile(
            id: "USER22", name: "User", look: OtterLook(), status: .good,
            statusAt: Date(), goodMinutesToday: 10, streak: 2, sharesSlouchAlerts: true)
        try await backend.publish(profile)
        try await backend.link(from: "USER22", myName: "User", to: "MINA42")
        try await backend.block("USER22", "JAYPK7")

        await backend.deleteFriendsData(for: "USER22", relatedCodes: ["MINA42", "JAYPK7"])

        let profilesAfterDeletion = try await backend.profiles(codes: ["USER22"])
        let linksAfterDeletion = try await backend.linkedCodes(for: "USER22", among: ["MINA42"])
        let blocksAfterDeletion = try await backend.blockedCodes(for: "USER22", among: ["JAYPK7"])
        XCTAssertTrue(profilesAfterDeletion.isEmpty)
        XCTAssertTrue(linksAfterDeletion.isEmpty)
        XCTAssertTrue(blocksAfterDeletion.isEmpty)
    }

    func testReportReasonsAreStableAndUserReadable() {
        XCTAssertEqual(Set(FriendReportReason.allCases.map(\.rawValue)).count,
                       FriendReportReason.allCases.count)
        XCTAssertTrue(FriendReportReason.allCases.allSatisfy { !$0.label.isEmpty })
    }
}
