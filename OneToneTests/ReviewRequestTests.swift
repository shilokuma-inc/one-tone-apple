//
//  ReviewRequestTests.swift
//  OneToneTests
//

import XCTest
@testable import OneTone

final class ReviewRequestTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "ReviewRequestTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        suiteName = nil
    }

    // MARK: - 判定

    func testDoesNotRequestBeforeThirdLaunch() {
        XCTAssertFalse(ReviewRequest.shouldRequest(launchCount: 2, playDuration: 60, lastRequestedVersion: nil, currentVersion: "1.3.0"))
    }

    func testDoesNotRequestAfterShortPlay() {
        XCTAssertFalse(ReviewRequest.shouldRequest(launchCount: 3, playDuration: 9.9, lastRequestedVersion: nil, currentVersion: "1.3.0"))
    }

    func testRequestsOnThirdLaunchAfterPlayingTenSeconds() {
        XCTAssertTrue(ReviewRequest.shouldRequest(launchCount: 3, playDuration: 10, lastRequestedVersion: nil, currentVersion: "1.3.0"))
    }

    func testDoesNotRequestTwiceInSameVersion() {
        XCTAssertFalse(ReviewRequest.shouldRequest(launchCount: 5, playDuration: 60, lastRequestedVersion: "1.3.0", currentVersion: "1.3.0"))
    }

    func testRequestsAgainAfterUpdate() {
        XCTAssertTrue(ReviewRequest.shouldRequest(launchCount: 5, playDuration: 60, lastRequestedVersion: "1.3.0", currentVersion: "1.4.0"))
    }

    // MARK: - 保存

    func testRecordLaunchCountsUpFromZero() {
        let store = ReviewRequestStore(defaults: defaults, currentVersion: "1.3.0")
        XCTAssertEqual(store.launchCount, 0)
        store.recordLaunch()
        store.recordLaunch()
        XCTAssertEqual(store.launchCount, 2)
    }

    func testStoreRequestsOnlyOncePerVersion() {
        let store = ReviewRequestStore(defaults: defaults, currentVersion: "1.3.0")
        for _ in 0..<3 { store.recordLaunch() }
        XCTAssertTrue(store.shouldRequest(afterPlaying: 12))

        store.recordRequest()
        XCTAssertEqual(store.lastRequestedVersion, "1.3.0")
        XCTAssertFalse(store.shouldRequest(afterPlaying: 12))

        let updated = ReviewRequestStore(defaults: defaults, currentVersion: "1.4.0")
        XCTAssertTrue(updated.shouldRequest(afterPlaying: 12))
    }
}
