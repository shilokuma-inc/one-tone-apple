//
//  PlaybackTimerTests.swift
//  OneToneTests
//

import XCTest
@testable import OneTone

final class PlaybackTimerTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suiteName: String!
    private let start = Date(timeIntervalSince1970: 1_000_000)

    override func setUpWithError() throws {
        suiteName = "PlaybackTimerTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    /// 音を出さない AudioManager につないだタイマー
    private func makeTimer() -> (PlaybackTimer, AudioManager) {
        let manager = AudioManager(startsEngine: false)
        let timer = PlaybackTimer(defaults: defaults, now: { [start] in start })
        timer.attach(to: manager)
        return (timer, manager)
    }

    func testDurationsMatchSpec() {
        XCTAssertEqual(PlaybackTimer.Duration.allCases.map(\.rawValue), [0, 15, 30, 60, 90])
        XCTAssertNil(PlaybackTimer.Duration.off.interval)
        XCTAssertEqual(PlaybackTimer.Duration.minutes15.interval, 15 * 60)
        XCTAssertEqual(PlaybackTimer.Duration.minutes90.interval, 90 * 60)
        XCTAssertEqual(PlaybackTimer.fadeOutDuration, 10)
    }

    func testStartsOffWithoutStoredValue() {
        let (timer, _) = makeTimer()
        XCTAssertEqual(timer.duration, .off)
    }

    func testOffDoesNotCountDown() {
        let (timer, manager) = makeTimer()
        manager.playTone(frequency: 440)
        XCTAssertNil(timer.deadline)
    }

    func testCountsDownWhilePlayingAndStopsCountingOnStop() {
        let (timer, manager) = makeTimer()
        timer.select(.minutes30)
        XCTAssertNil(timer.deadline, "止めている間は数えない")

        manager.playTone(frequency: 440)
        XCTAssertEqual(timer.deadline, start.addingTimeInterval(30 * 60))
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(60)), 29 * 60)

        manager.stopTone()
        XCTAssertNil(timer.deadline)
        XCTAssertEqual(timer.duration, .minutes30, "止めても選んだ時間は残す")
    }

    func testCountsDownWhenPlayedFromOutsideTheScreen() {
        let (timer, manager) = makeTimer()
        timer.select(.minutes15)
        manager.resumeTone()
        XCTAssertEqual(timer.deadline, start.addingTimeInterval(15 * 60), "ロック画面から鳴らしたときも数え始める")
    }

    func testSelectingWhilePlayingRestartsCountdown() {
        let (timer, manager) = makeTimer()
        manager.playTone(frequency: 440)
        timer.select(.minutes60)
        XCTAssertEqual(timer.deadline, start.addingTimeInterval(60 * 60), "鳴らしている途中に選んだら、その時間で数え始める")

        timer.select(.off)
        XCTAssertNil(timer.deadline, "OFF にしたら数えるのをやめる")
        XCTAssertTrue(manager.isPlaying, "OFF にしても止めない")
    }

    func testExpiryFadesOutThenStops() {
        let (timer, manager) = makeTimer()
        timer.select(.minutes15)
        manager.playTone(frequency: 440)

        timer.expire()
        XCTAssertTrue(manager.isFadingOut)
        XCTAssertTrue(manager.isPlaying, "フェードアウトの間は鳴らし続ける")

        manager.advanceFadeOut(progress: 0.5)
        XCTAssertEqual(manager.fadeOutGain, FadeOut.gain(progress: 0.5), accuracy: 1e-9)
        XCTAssertEqual(manager.currentVolume, 0.5, "音量の設定は変えない")

        manager.advanceFadeOut(progress: 1)
        XCTAssertFalse(manager.isPlaying)
        XCTAssertFalse(manager.isFadingOut)
        XCTAssertNil(timer.deadline)
    }

    func testFadeOutRunsOnItsOwnAndStops() {
        let (_, manager) = makeTimer()
        manager.playTone(frequency: 440)
        manager.fadeOutAndStop(over: 0.2)

        // フェードは単調に進む時計で測り、メインの RunLoop で進む
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(manager.isPlaying, "フェードの途中は鳴らし続ける")
        XCTAssertLessThan(manager.fadeOutGain, 1)
        XCTAssertGreaterThan(manager.fadeOutGain, FadeOut.gain(progress: 1))

        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        XCTAssertFalse(manager.isPlaying, "時間がたったら止める")
        XCTAssertFalse(manager.isFadingOut)
    }

    func testSelectingDuringFadeOutRestoresVolume() {
        let (timer, manager) = makeTimer()
        timer.select(.minutes15)
        manager.playTone(frequency: 440)
        timer.expire()
        manager.advanceFadeOut(progress: 0.5)

        timer.select(.minutes30)

        XCTAssertFalse(manager.isFadingOut)
        XCTAssertEqual(manager.fadeOutGain, 1, "選び直したら元の音量に戻す")
        XCTAssertTrue(manager.isPlaying)
        XCTAssertEqual(timer.deadline, start.addingTimeInterval(30 * 60))
    }

    func testPlayAfterFadeOutUsesFullVolume() {
        let (timer, manager) = makeTimer()
        timer.select(.minutes15)
        manager.playTone(frequency: 440)
        timer.expire()
        manager.advanceFadeOut(progress: 1)

        manager.playTone(frequency: 440)
        XCTAssertEqual(manager.fadeOutGain, 1, "次の PLAY では設定どおりの音量で鳴らす")
    }

    func testSelectionIsSavedAndRestored() {
        let (timer, _) = makeTimer()
        timer.select(.minutes90)
        XCTAssertEqual(PlaybackTimer(defaults: defaults).duration, .minutes90)
    }

    func testInvalidStoredValuesFallBackToOff() {
        for value: Any in [7, "30", true, -15] {
            defaults.set(value, forKey: PlaybackTimer.storageKey)
            XCTAssertEqual(PlaybackTimer.storedDuration(in: defaults), .off, "\(value)")
        }
        XCTAssertEqual(PlaybackTimer.storedDuration(in: nil), .off, "撮影モードは OFF")
    }

    func testFadeOutCurveIsSmoothAndEndsQuiet() {
        XCTAssertEqual(FadeOut.gain(progress: 0), 1)
        XCTAssertEqual(FadeOut.gain(progress: 1), 0.001, accuracy: 1e-12, "-60dB まで下げる")
        XCTAssertEqual(FadeOut.gain(progress: 0.5), 0.0316, accuracy: 0.0001, "半分で -30dB")
        XCTAssertEqual(FadeOut.gain(progress: -1), 1, "範囲外は丸める")
        XCTAssertEqual(FadeOut.gain(progress: 2), 0.001, accuracy: 1e-12)
        let steps = (0...100).map { FadeOut.gain(progress: Double($0) / 100) }
        XCTAssertEqual(steps, steps.sorted(by: >), "ずっと小さくなる")
    }

    func testClockFormat() {
        XCTAssertEqual(TimerFormat.clock(90 * 60), "90:00")
        XCTAssertEqual(TimerFormat.clock(29 * 60 + 41), "29:41")
        XCTAssertEqual(TimerFormat.clock(0.2), "0:01", "端数は切り上げ（0:00 は時間になったときだけ）")
        XCTAssertEqual(TimerFormat.clock(0), "0:00")
    }
}
