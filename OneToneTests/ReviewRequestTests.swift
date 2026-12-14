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

    func testStopwatchIsZeroBeforeStart() {
        XCTAssertEqual(PlayStopwatch().elapsed(), 0)
    }

    func testStopwatchMeasuresFromStart() {
        let start = ContinuousClock.now
        var stopwatch = PlayStopwatch()
        stopwatch.start(at: start)
        XCTAssertEqual(stopwatch.elapsed(at: start.advanced(by: .milliseconds(12_500))), 12.5, accuracy: 0.000_001)
    }

    func testStopwatchKeepsFirstStart() {
        let start = ContinuousClock.now
        var stopwatch = PlayStopwatch()
        stopwatch.start(at: start)
        stopwatch.start(at: start.advanced(by: .seconds(8)))
        XCTAssertEqual(stopwatch.elapsed(at: start.advanced(by: .seconds(10))), 10, accuracy: 0.000_001)
    }

    /// 休んでいる間は数えず、測っていた時間だけを足す
    func testStopwatchExcludesPausedTime() {
        let start = ContinuousClock.now
        var stopwatch = PlayStopwatch()
        stopwatch.start(at: start)
        stopwatch.pause(at: start.advanced(by: .seconds(2)))
        stopwatch.pause(at: start.advanced(by: .seconds(5)))
        XCTAssertEqual(stopwatch.elapsed(at: start.advanced(by: .seconds(60))), 2, accuracy: 0.000_001)
        stopwatch.start(at: start.advanced(by: .seconds(11)))
        XCTAssertEqual(stopwatch.elapsed(at: start.advanced(by: .seconds(12))), 3, accuracy: 0.000_001)
    }

    func testStopwatchResetDiscardsEverything() {
        let start = ContinuousClock.now
        var stopwatch = PlayStopwatch()
        stopwatch.start(at: start)
        stopwatch.pause(at: start.advanced(by: .seconds(30)))
        stopwatch.start(at: start.advanced(by: .seconds(40)))
        stopwatch.reset()
        XCTAssertEqual(stopwatch.elapsed(at: start.advanced(by: .seconds(60))), 0)
    }

    // MARK: - 音が出ていた時間

    private func instant(_ start: ContinuousClock.Instant, _ seconds: Int) -> ContinuousClock.Instant {
        start.advanced(by: .seconds(seconds))
    }

    /// 2 秒鳴らす → エンジンが 9 秒止まる → 動かし直して 1 秒鳴らす。数えるのは 3 秒だけ
    func testSoundedTimeExcludesEngineStop() {
        let start = ContinuousClock.now
        var time = SoundedTime()
        time.update(isPlaying: true, isEngineRunning: true, at: start)
        XCTAssertTrue(time.isSounding)
        time.update(isPlaying: true, isEngineRunning: false, at: instant(start, 2))
        XCTAssertFalse(time.isSounding)
        // 動かし直しに失敗（状態は変わらない）
        time.update(isPlaying: true, isEngineRunning: false, at: instant(start, 2))
        time.update(isPlaying: true, isEngineRunning: true, at: instant(start, 11))
        XCTAssertTrue(time.isSounding)
        XCTAssertEqual(time.duration(at: instant(start, 12)), 3, accuracy: 0.000_001)
    }

    /// エンジンが止まった通知の中ですぐ動かし直せたとき（止まる → 動く が同じ時点）は、途切れずに測り続ける
    func testSoundedTimeContinuesAcrossImmediateRestart() {
        let start = ContinuousClock.now
        var time = SoundedTime()
        time.update(isPlaying: true, isEngineRunning: true, at: start)
        time.update(isPlaying: true, isEngineRunning: false, at: instant(start, 4))
        time.update(isPlaying: true, isEngineRunning: true, at: instant(start, 4))
        XCTAssertEqual(time.duration(at: instant(start, 12)), 12, accuracy: 0.000_001)
    }

    /// エンジンを動かせないまま再生中にしても数えず、あとから動いた時点から数える
    func testSoundedTimeStartsWhenEngineRecovers() {
        let start = ContinuousClock.now
        var time = SoundedTime()
        time.update(isPlaying: true, isEngineRunning: false, at: start)
        XCTAssertFalse(time.isSounding)
        XCTAssertEqual(time.duration(at: instant(start, 60)), 0)
        time.update(isPlaying: true, isEngineRunning: true, at: instant(start, 60))
        XCTAssertEqual(time.duration(at: instant(start, 72)), 12, accuracy: 0.000_001)
    }

    /// 止めたあとも直前の再生の長さを読め、次の再生は 0 から測る
    func testSoundedTimeKeepsLastPlayUntilNextPlay() {
        let start = ContinuousClock.now
        var time = SoundedTime()
        time.update(isPlaying: true, isEngineRunning: true, at: start)
        time.update(isPlaying: false, isEngineRunning: true, at: instant(start, 12))
        XCTAssertFalse(time.isSounding)
        XCTAssertEqual(time.duration(at: instant(start, 100)), 12, accuracy: 0.000_001)

        time.update(isPlaying: true, isEngineRunning: true, at: instant(start, 100))
        XCTAssertEqual(time.duration(at: instant(start, 103)), 3, accuracy: 0.000_001)
    }

    /// 10 秒ちょうどからお願いし、それより短ければお願いしない
    func testSoundedDurationDecidesRequestAtTenSeconds() {
        let store = ReviewRequestStore(defaults: defaults, currentVersion: "1.3.0")
        for _ in 0..<3 { store.recordLaunch() }
        let start = ContinuousClock.now
        var time = SoundedTime()
        time.update(isPlaying: true, isEngineRunning: true, at: start)
        XCTAssertFalse(store.shouldRequest(afterPlaying: time.duration(at: start.advanced(by: .milliseconds(9_999)))))
        XCTAssertTrue(store.shouldRequest(afterPlaying: time.duration(at: instant(start, 10))))
    }

    /// エンジンを動かしていない `AudioManager` は、再生中の表示でも音が出ている扱いにせず、時間も数えない
    func testManagerWithoutEngineIsNotSounding() {
        let manager = AudioManager(startsEngine: false)
        manager.playTone(frequency: 440)
        XCTAssertTrue(manager.isPlaying)
        XCTAssertFalse(manager.isSounding)
        manager.stopTone()
        XCTAssertEqual(manager.soundedDuration, 0)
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
