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

    // MARK: - 再生時間

    func testStopwatchReturnsZeroWhenNotStarted() {
        var stopwatch = PlayStopwatch()
        XCTAssertEqual(stopwatch.stop(), 0)
    }

    func testStopwatchMeasuresFromStartToStop() {
        let start = ContinuousClock.now
        var stopwatch = PlayStopwatch()
        stopwatch.start(at: start)
        XCTAssertEqual(stopwatch.stop(at: start.advanced(by: .milliseconds(12_500))), 12.5, accuracy: 0.000_001)
        XCTAssertNil(stopwatch.startedAt, "止めたら測り終える")
        XCTAssertEqual(stopwatch.stop(at: start.advanced(by: .seconds(60))), 0, "止めたあとは 0")
    }

    func testStopwatchKeepsFirstStart() {
        let start = ContinuousClock.now
        var stopwatch = PlayStopwatch()
        stopwatch.start(at: start)
        stopwatch.start(at: start.advanced(by: .seconds(8)))
        XCTAssertEqual(stopwatch.stop(at: start.advanced(by: .seconds(10))), 10, accuracy: 0.000_001)
    }

    /// 音が途切れた間は数えず、鳴っていた時間だけを足す
    func testStopwatchExcludesPausedTime() {
        let start = ContinuousClock.now
        var stopwatch = PlayStopwatch()
        stopwatch.start(at: start)
        stopwatch.pause(at: start.advanced(by: .seconds(2)))
        stopwatch.pause(at: start.advanced(by: .seconds(5)))
        stopwatch.start(at: start.advanced(by: .seconds(11)))
        XCTAssertEqual(stopwatch.stop(at: start.advanced(by: .seconds(12))), 3, accuracy: 0.000_001)
        XCTAssertEqual(stopwatch.accumulated, 0, "止めたら合計も捨てる")
    }

    /// 休んだまま止めても、それまでの合計を返す
    func testStopwatchStopWhilePausedReturnsAccumulated() {
        let start = ContinuousClock.now
        var stopwatch = PlayStopwatch()
        stopwatch.start(at: start)
        stopwatch.pause(at: start.advanced(by: .seconds(4)))
        XCTAssertEqual(stopwatch.stop(at: start.advanced(by: .seconds(60))), 4, accuracy: 0.000_001)
    }

    func testStopwatchResetDiscardsPlay() {
        let start = ContinuousClock.now
        var stopwatch = PlayStopwatch()
        stopwatch.start(at: start)
        stopwatch.pause(at: start.advanced(by: .seconds(30)))
        stopwatch.reset()
        XCTAssertEqual(stopwatch.stop(at: start.advanced(by: .seconds(60))), 0)
    }

    /// 10 秒ちょうどからお願いし、それより短ければお願いしない
    func testStopwatchDurationDecidesRequestAtTenSeconds() {
        let store = ReviewRequestStore(defaults: defaults, currentVersion: "1.3.0")
        for _ in 0..<3 { store.recordLaunch() }
        let start = ContinuousClock.now

        var short = PlayStopwatch()
        short.start(at: start)
        XCTAssertFalse(store.shouldRequest(afterPlaying: short.stop(at: start.advanced(by: .milliseconds(9_999)))))

        var exact = PlayStopwatch()
        exact.start(at: start)
        XCTAssertTrue(store.shouldRequest(afterPlaying: exact.stop(at: start.advanced(by: .seconds(10)))))

        // 鳴り始めを記録していない（エンジンを動かせなかった）再生は、どれだけ長くてもお願いしない
        var silent = PlayStopwatch()
        XCTAssertFalse(store.shouldRequest(afterPlaying: silent.stop(at: start.advanced(by: .seconds(60)))))
    }

    /// エンジンを動かしていない `AudioManager` は、再生中の表示でも音が出ている扱いにしない
    func testManagerWithoutEngineIsNotSounding() {
        let manager = AudioManager(startsEngine: false)
        manager.playTone(frequency: 440)
        XCTAssertTrue(manager.isPlaying)
        XCTAssertFalse(manager.isSounding)
    }

    func testSoundingNeedsBothPlayingAndRunningEngine() {
        XCTAssertTrue(AudioManager.isSounding(isPlaying: true, isEngineRunning: true))
        XCTAssertFalse(AudioManager.isSounding(isPlaying: true, isEngineRunning: false))
        XCTAssertFalse(AudioManager.isSounding(isPlaying: false, isEngineRunning: true))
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
