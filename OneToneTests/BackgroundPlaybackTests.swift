//
//  BackgroundPlaybackTests.swift
//  OneToneTests
//

import XCTest
@testable import OneTone

final class BackgroundPlaybackTests: XCTestCase {
    private let cMajor = Chord(root: .c, quality: .major)

    func testEngineKeepsRunningInForeground() {
        let manager = AudioManager(startsEngine: false)
        XCTAssertTrue(manager.shouldRunEngine, "前面では止めていても動かしておく（PLAY ですぐ鳴らすため）")
        manager.playTone(frequency: 440)
        manager.stopTone()
        XCTAssertTrue(manager.shouldRunEngine)
    }

    func testEngineRestsOnlyWhileStoppedInBackground() {
        let manager = AudioManager(startsEngine: false)
        manager.didEnterBackground()
        XCTAssertFalse(manager.shouldRunEngine, "止めたままバックグラウンドに移ったら休ませる")

        manager.playTone(frequency: 440)
        XCTAssertTrue(manager.shouldRunEngine, "バックグラウンドでも鳴らしている間は動かす")

        manager.stopTone()
        XCTAssertFalse(manager.shouldRunEngine, "バックグラウンドで止めたら休ませる")

        manager.willEnterForeground()
        XCTAssertTrue(manager.shouldRunEngine, "前面に戻ったら動かす")
    }

    func testPlayingInBackgroundKeepsPlayingAfterReturning() {
        let manager = AudioManager(startsEngine: false)
        manager.playTone(frequency: 440)
        manager.didEnterBackground()
        manager.willEnterForeground()
        XCTAssertTrue(manager.isPlaying, "前面・バックグラウンドの切り替えで再生状態は変えない")
    }

    func testResumeTonePlaysCurrentSound() {
        let manager = AudioManager(startsEngine: false)
        let chord = ToneFrequencies(cMajor.frequencies)
        manager.updateFrequencies(chord)
        manager.updateWaveform(.triangle)

        manager.resumeTone()

        XCTAssertTrue(manager.isPlaying)
        XCTAssertEqual(manager.currentFrequencies, chord, "ロック画面から鳴らすときは今の音（和音を含む）のまま鳴らす")
        XCTAssertEqual(manager.currentWaveform, .triangle)
    }

    func testNowPlayingTitleFollowsFrequencyMode() {
        XCTAssertEqual(NowPlaying.title(mode: .hertz, frequency: 440, chord: cMajor, waveform: .sine), "440 Hz · Sine")
        XCTAssertEqual(NowPlaying.title(mode: .hertz, frequency: 12345.6, chord: cMajor, waveform: .square), "12346 Hz · Square", "画面と同じく 1Hz 単位")
        XCTAssertEqual(NowPlaying.title(mode: .note, frequency: 440, chord: cMajor, waveform: .sine), "A4 · Sine")
        XCTAssertEqual(
            NowPlaying.title(mode: .chord, frequency: 440, chord: Chord(root: .a, quality: .minor), waveform: .sawtooth),
            "Am · Sawtooth",
            "和音モードでは周波数ではなくコード名を出す"
        )
    }

    func testNowPlayingAppNameIsNotTranslated() {
        XCTAssertEqual(NowPlaying.appName, "One Tone")
    }
}
