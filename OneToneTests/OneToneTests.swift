//
//  OneToneTests.swift
//  OneToneTests
//
//  Created by 村石 拓海 on 2024/05/28.
//

import CoreText
import XCTest
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif
@testable import OneTone

final class OneToneTests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    func testStopToneWithoutPlayingKeepsIsPlayingFalse() {
        let manager = AudioManager()
        manager.stopTone()
        XCTAssertFalse(manager.isPlaying)
    }

    func testStopToneResetsIsPlaying() {
        let manager = AudioManager()
        manager.playTone(frequency: 440)
        XCTAssertTrue(manager.isPlaying)
        manager.stopTone()
        XCTAssertFalse(manager.isPlaying)
    }

    func testUpdateFrequencyAfterStopDoesNotRestartPlayback() {
        let manager = AudioManager()
        manager.playTone(frequency: 440)
        manager.stopTone()
        manager.updateFrequency(1000)
        XCTAssertFalse(manager.isPlaying)
        XCTAssertEqual(manager.currentFrequency, 1000)
    }

    func testToneGeneratorSamplesStayInRange() {
        var generator = ToneGenerator(sampleRate: 48000, frequency: 440)
        for _ in 0..<48000 {
            let sample = generator.nextSample()
            XCTAssertLessThanOrEqual(abs(sample), 1)
            XCTAssertTrue((0..<1).contains(generator.phase))
        }
    }

    func testToneGeneratorCompletesOneCyclePerPeriod() {
        // 48000 / 480 = 100 サンプルでちょうど 1 周期
        var generator = ToneGenerator(sampleRate: 48000, frequency: 480)
        let first = generator.nextSample()
        for _ in 0..<99 {
            _ = generator.nextSample()
        }
        XCTAssertEqual(generator.nextSample(), first, accuracy: 1e-6)
    }

    func testToneGeneratorOutputsSineWave() {
        // 1 周期 4 サンプルなら 0, 1, 0, -1 になる
        var generator = ToneGenerator(sampleRate: 4, frequency: 1)
        let samples = (0..<4).map { _ in generator.nextSample() }
        XCTAssertEqual(samples[0], 0, accuracy: 1e-6)
        XCTAssertEqual(samples[1], 1, accuracy: 1e-6)
        XCTAssertEqual(samples[2], 0, accuracy: 1e-6)
        XCTAssertEqual(samples[3], -1, accuracy: 1e-6)
    }

    func testToneGeneratorKeepsPhaseWhenFrequencyChanges() {
        let sampleRate = 48000.0
        var generator = ToneGenerator(sampleRate: sampleRate, frequency: 440)
        for _ in 0..<1234 {
            _ = generator.nextSample()
        }
        let phaseBeforeChange = generator.phase
        generator.frequency = 1000

        // 周波数を変えても位相はリセットされず、そこから新しい周波数ぶんだけ進む
        XCTAssertEqual(generator.phase, phaseBeforeChange)
        let sample = generator.nextSample()
        XCTAssertEqual(sample, Float(sin(2 * Double.pi * phaseBeforeChange)), accuracy: 1e-6)
        let expectedPhase = phaseBeforeChange + 1000 / sampleRate
        XCTAssertEqual(generator.phase, expectedPhase - floor(expectedPhase), accuracy: 1e-12)
    }

    func testToneGeneratorAdjacentSamplesAreContinuousAcrossFrequencyChange() {
        // 1 サンプルあたりの変化量は、使った周波数のうち高い方で 2π × f / fs 以下に収まる（位相が飛ぶとこれを超える）
        let sampleRate = 48000.0
        let maxStep = Float(2 * Double.pi * 2000 / sampleRate) + 1e-4
        var generator = ToneGenerator(sampleRate: sampleRate, frequency: 200)
        var previous = generator.nextSample()
        for index in 1..<4800 {
            if index % 480 == 0 {
                generator.frequency = generator.frequency == 200 ? 2000 : 200
            }
            let sample = generator.nextSample()
            XCTAssertLessThanOrEqual(abs(sample - previous), maxStep)
            previous = sample
        }
    }
    // MARK: - ParameterSmoother

    func testSmootherConvergesToTargetWithoutOvershoot() {
        var smoother = ParameterSmoother(value: 0, sampleRate: 48000, timeConstant: 0.005)
        smoother.target = 1
        var previous = smoother.current
        // 時定数の 10 倍（50ms）で差分は e^-10 ≒ 0.005% 未満になる
        for _ in 0..<2400 {
            let value = smoother.next()
            XCTAssertGreaterThanOrEqual(value, previous)
            XCTAssertLessThanOrEqual(value, 1)
            previous = value
        }
        XCTAssertEqual(smoother.current, 1, accuracy: 1e-4)
    }

    func testSmootherReachesAbout63PercentAfterTimeConstant() {
        var smoother = ParameterSmoother(value: 100, sampleRate: 48000, timeConstant: 0.005)
        smoother.target = 200
        for _ in 0..<240 {
            _ = smoother.next()
        }
        XCTAssertEqual(smoother.current, 100 + 100 * (1 - exp(-1)), accuracy: 1e-6)
    }

    func testSmootherSnapSkipsInterpolation() {
        var smoother = ParameterSmoother(value: 0, sampleRate: 48000, timeConstant: 0.005)
        smoother.snap(to: 440)
        XCTAssertEqual(smoother.current, 440)
        XCTAssertEqual(smoother.next(), 440)
    }

    // MARK: - ToneSynthesizer

    func testSynthesizerIsSilentBeforePlaying() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: false)
        XCTAssertTrue(synthesizer.isSilent)
    }

    func testSynthesizerFadesInFromSilence() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: true)
        XCTAssertFalse(synthesizer.isSilent)
        // 立ち上がりの 1 周期目は最大振幅に届かない（いきなり ±1 にならない）
        let firstCycle = (0..<109).map { _ in abs(synthesizer.nextSample()) }
        XCTAssertLessThan(firstCycle.max()!, 0.5)
        // 十分な時間が経てば最大振幅まで上がる
        for _ in 0..<4800 {
            _ = synthesizer.nextSample()
        }
        let settled = (0..<109).map { _ in abs(synthesizer.nextSample()) }
        XCTAssertEqual(settled.max()!, 1, accuracy: 0.01)
    }

    func testSynthesizerFadesOutAndBecomesSilentAfterStop() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: true)
        for _ in 0..<4800 {
            _ = synthesizer.nextSample()
        }
        synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: false)
        // 停止直後はまだフェードアウト中で、すぐには無音にならない
        XCTAssertFalse(synthesizer.isSilent)
        var previousPeak = Float.greatestFiniteMagnitude
        // 約 -80dB まで下がるのは時定数の約 9.2 倍（46ms）。余裕を見て 1 周期 × 30（68ms）回す
        for _ in 0..<30 {
            let peak = (0..<109).map { _ in abs(synthesizer.nextSample()) }.max()!
            XCTAssertLessThanOrEqual(peak, previousPeak + 1e-6)
            previousPeak = peak
        }
        synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: false)
        XCTAssertTrue(synthesizer.isSilent)
    }

    func testSynthesizerGlidesFrequencyWhilePlaying() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: true)
        for _ in 0..<4800 {
            _ = synthesizer.nextSample()
        }
        synthesizer.update(frequency: 880, volume: 1, waveform: .sine, isPlaying: true)
        _ = synthesizer.nextSample()
        // 1 サンプル目では目標に届かず、中間の周波数になっている
        XCTAssertGreaterThan(synthesizer.generator.frequency, 440)
        XCTAssertLessThan(synthesizer.generator.frequency, 880)
        for _ in 0..<2400 {
            _ = synthesizer.nextSample()
        }
        XCTAssertEqual(synthesizer.generator.frequency, 880, accuracy: 0.1)
    }

    func testSynthesizerStartsAtTargetFrequencyFromSilence() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        // 停止中に周波数を変えてから鳴らしたときは、前の周波数から滑らせない
        synthesizer.update(frequency: 1000, volume: 1, waveform: .sine, isPlaying: true)
        _ = synthesizer.nextSample()
        XCTAssertEqual(synthesizer.generator.frequency, 1000)
    }

    func testSynthesizerOutputHasNoLargeJumpOnStartAndStop() {
        // 開始・停止をまたいでも、隣り合うサンプルの差は正弦波の 1 サンプル分の変化量を超えない
        let sampleRate = 48000.0
        let maxStep = Float(2 * Double.pi * 440 / sampleRate) + 1e-3
        var synthesizer = ToneSynthesizer(sampleRate: sampleRate, frequency: 440, volume: 1, waveform: .sine)
        var previous: Float = 0
        for index in 0..<9600 {
            if index % 1024 == 0 {
                synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: (index / 1024) % 2 == 0)
            }
            let sample = synthesizer.nextSample()
            XCTAssertLessThanOrEqual(abs(sample - previous), maxStep)
            previous = sample
        }
    }
    func testSynthesizerScalesOutputByVolume() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 0.25, waveform: .sine)
        synthesizer.update(frequency: 440, volume: 0.25, waveform: .sine, isPlaying: true)
        for _ in 0..<4800 {
            _ = synthesizer.nextSample()
        }
        let peak = (0..<109).map { _ in abs(synthesizer.nextSample()) }.max()!
        XCTAssertEqual(peak, 0.25, accuracy: 0.005)
    }

    func testSynthesizerAppliesVolumeChangeWhilePlayingSmoothly() {
        let sampleRate = 48000.0
        var synthesizer = ToneSynthesizer(sampleRate: sampleRate, frequency: 440, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: true)
        for _ in 0..<4800 {
            _ = synthesizer.nextSample()
        }
        // 再生中に音量を下げると、段差を出さずに新しい音量へ移る
        synthesizer.update(frequency: 440, volume: 0.1, waveform: .sine, isPlaying: true)
        let maxStep = Float(2 * Double.pi * 440 / sampleRate) + 1e-3
        var previous = synthesizer.nextSample()
        for _ in 0..<4800 {
            let sample = synthesizer.nextSample()
            XCTAssertLessThanOrEqual(abs(sample - previous), maxStep)
            previous = sample
        }
        let peak = (0..<109).map { _ in abs(synthesizer.nextSample()) }.max()!
        XCTAssertEqual(peak, 0.1, accuracy: 0.005)
    }

    func testSynthesizerClampsVolumeToValidRange() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 440, volume: 3, waveform: .sine, isPlaying: true)
        for _ in 0..<4800 {
            XCTAssertLessThanOrEqual(abs(synthesizer.nextSample()), 1)
        }

        var muted = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        muted.update(frequency: 440, volume: -1, waveform: .sine, isPlaying: true)
        for _ in 0..<480 {
            XCTAssertEqual(muted.nextSample(), 0)
        }
    }

    func testUpdateVolumeKeepsCurrentVolume() {
        let manager = AudioManager()
        XCTAssertEqual(manager.currentVolume, 0.5)
        manager.updateVolume(0.8)
        XCTAssertEqual(manager.currentVolume, 0.8)
    }
    // MARK: - Waveform

    func testWaveformValuesAtKeyPhases() {
        let phases = [0, 0.25, 0.5, 0.75]
        let expected: [Waveform: [Double]] = [
            .sine: [0, 1, 0, -1],
            .square: [1, 1, -1, -1],
            .triangle: [0, 1, 0, -1],
            .sawtooth: [0, 0.5, -1, -0.5],
        ]
        for (waveform, values) in expected {
            for (phase, value) in zip(phases, values) {
                XCTAssertEqual(waveform.value(at: phase), value, accuracy: 1e-9, "\(waveform) @ \(phase)")
            }
        }
    }

    func testWaveformValuesStayInRange() {
        for waveform in Waveform.allCases {
            for step in 0..<1000 {
                let value = waveform.value(at: Double(step) / 1000)
                XCTAssertLessThanOrEqual(abs(value), 1, "\(waveform)")
            }
        }
    }

    func testTriangleWaveIsContinuous() {
        // 三角波は周期の境目（1 → 0）も含めて段差が無い
        var previous = Waveform.triangle.value(at: 0.999)
        for step in 0..<1000 {
            let value = Waveform.triangle.value(at: Double(step) / 1000)
            XCTAssertLessThanOrEqual(abs(value - previous), 0.004 + 1e-9)
            previous = value
        }
    }

    // MARK: - ToneSynthesizer（和音）

    private static let cMajor = ToneFrequencies([261.6256, 329.6276, 391.9954])

    /// 鳴らし始めてから振幅が落ち着くまで回す
    private func settle(_ synthesizer: inout ToneSynthesizer, samples: Int = 4800) {
        for _ in 0..<samples {
            _ = synthesizer.nextSample()
        }
    }

    func testToneFrequenciesKeepsUpToThreeValues() {
        XCTAssertEqual(ToneFrequencies(440).all, [440])
        XCTAssertEqual(ToneFrequencies(440).count, 1)
        XCTAssertEqual(ToneFrequencies([220, 330]).all, [220, 330])
        XCTAssertEqual(Self.cMajor.count, 3)
        XCTAssertEqual(Self.cMajor[2], 391.9954)
        XCTAssertEqual(ToneFrequencies(440), ToneFrequencies([440]))
        XCTAssertNotEqual(ToneFrequencies([440, 550]), ToneFrequencies(440))
        XCTAssertEqual(ToneFrequencies.maxCount, 3)
    }

    /// 単音は複数ボイスにしても今までと同じ出力（1 ボイスだけをそのまま鳴らす）
    func testSingleToneOutputMatchesPlainSineWave() {
        let sampleRate = 48000.0
        var synthesizer = ToneSynthesizer(sampleRate: sampleRate, frequency: 440, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: true)
        var generator = ToneGenerator(sampleRate: sampleRate, frequency: 440)
        var gain = ParameterSmoother(value: 0, sampleRate: sampleRate, timeConstant: ToneSynthesizer.smoothingTime)
        gain.target = 1
        for _ in 0..<4800 {
            let expected = Float(Waveform.sine.value(at: generator.advance()) * gain.next())
            XCTAssertEqual(synthesizer.nextSample(), expected, accuracy: 1e-6)
        }
    }

    func testChordNeverClips() {
        for waveform in Waveform.allCases {
            var synthesizer = ToneSynthesizer(sampleRate: 48000, frequencies: Self.cMajor, volume: 1, waveform: waveform)
            synthesizer.update(frequencies: Self.cMajor, volume: 1, waveform: waveform, isPlaying: true)
            for _ in 0..<48000 {
                XCTAssertLessThanOrEqual(abs(synthesizer.nextSample()), 1 + 1e-6, "\(waveform)")
            }
        }
    }

    /// 構成音が同じ位相で重なる（同じ周波数 3 つ）と、単音と同じ振幅 1 になる。3 倍にはならない
    func testChordIsNormalizedToSingleToneAmplitude() {
        let unison = ToneFrequencies([440, 440, 440])
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequencies: unison, volume: 1, waveform: .sine)
        synthesizer.update(frequencies: unison, volume: 1, waveform: .sine, isPlaying: true)
        settle(&synthesizer)
        let peak = (0..<109).map { _ in abs(synthesizer.nextSample()) }.max()!
        XCTAssertEqual(peak, 1, accuracy: 0.01)
    }

    func testChordScalesByVolume() {
        let unison = ToneFrequencies([440, 440, 440])
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequencies: unison, volume: 0.25, waveform: .sine)
        synthesizer.update(frequencies: unison, volume: 0.25, waveform: .sine, isPlaying: true)
        settle(&synthesizer)
        let peak = (0..<109).map { _ in abs(synthesizer.nextSample()) }.max()!
        XCTAssertEqual(peak, 0.25, accuracy: 0.005)
    }

    func testChordVoicesPlayTheirOwnFrequencies() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequencies: Self.cMajor, volume: 1, waveform: .sine)
        synthesizer.update(frequencies: Self.cMajor, volume: 1, waveform: .sine, isPlaying: true)
        settle(&synthesizer)
        XCTAssertEqual(synthesizer.voices.0.generator.frequency, Self.cMajor[0], accuracy: 1e-6)
        XCTAssertEqual(synthesizer.voices.1.generator.frequency, Self.cMajor[1], accuracy: 1e-6)
        XCTAssertEqual(synthesizer.voices.2.generator.frequency, Self.cMajor[2], accuracy: 1e-6)
        XCTAssertEqual(synthesizer.voices.2.level.current, 1, accuracy: 1e-6)
    }

    func testUnusedVoicesAreSilentForSingleTone() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: true)
        settle(&synthesizer)
        XCTAssertEqual(synthesizer.voices.1.level.current, 0)
        XCTAssertEqual(synthesizer.voices.2.level.current, 0)
    }

    /// 単音 → 和音 → 単音と切り替えても、隣り合うサンプルの差は小さいまま（ボイスの増減で段差を出さない）
    func testSwitchingBetweenSingleToneAndChordHasNoLargeJump() {
        let sampleRate = 48000.0
        // 鳴っている最も高い音（G4、392Hz）より高い 440Hz の正弦波の 1 サンプルの変化量に、レベルの補間の分の余裕を足す
        let maxStep = Float(2 * Double.pi * 440 / sampleRate) + 0.02
        var synthesizer = ToneSynthesizer(sampleRate: sampleRate, frequency: 261.6256, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 261.6256, volume: 1, waveform: .sine, isPlaying: true)
        settle(&synthesizer)
        var previous = synthesizer.nextSample()
        for index in 0..<19200 {
            if index % 4800 == 0 {
                if (index / 4800) % 2 == 0 {
                    synthesizer.update(frequencies: Self.cMajor, volume: 1, waveform: .sine, isPlaying: true)
                } else {
                    synthesizer.update(frequency: 261.6256, volume: 1, waveform: .sine, isPlaying: true)
                }
            }
            let sample = synthesizer.nextSample()
            XCTAssertLessThanOrEqual(abs(sample - previous), maxStep, "\(index)")
            previous = sample
        }
    }

    /// 和音のまま別の和音へ移ると、各ボイスが位相を保ったまま滑らかに移る
    func testChordGlidesEachVoiceToNewFrequencies() {
        let aMinor = ToneFrequencies([220, 261.6256, 329.6276])
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequencies: Self.cMajor, volume: 1, waveform: .sine)
        synthesizer.update(frequencies: Self.cMajor, volume: 1, waveform: .sine, isPlaying: true)
        settle(&synthesizer)
        synthesizer.update(frequencies: aMinor, volume: 1, waveform: .sine, isPlaying: true)
        _ = synthesizer.nextSample()
        XCTAssertLessThan(synthesizer.voices.0.generator.frequency, Self.cMajor[0])
        XCTAssertGreaterThan(synthesizer.voices.0.generator.frequency, aMinor[0])
        settle(&synthesizer, samples: 2400)
        XCTAssertEqual(synthesizer.voices.0.generator.frequency, aMinor[0], accuracy: 0.1)
        XCTAssertEqual(synthesizer.voices.1.generator.frequency, aMinor[1], accuracy: 0.1)
        XCTAssertEqual(synthesizer.voices.2.generator.frequency, aMinor[2], accuracy: 0.1)
    }

    /// 単音から和音にしたとき、増えたボイスは前の周波数から滑らせず、目標の周波数でフェードインする
    func testAddedVoiceStartsAtItsTargetFrequency() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 261.6256, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 261.6256, volume: 1, waveform: .sine, isPlaying: true)
        settle(&synthesizer)
        synthesizer.update(frequencies: Self.cMajor, volume: 1, waveform: .sine, isPlaying: true)
        _ = synthesizer.nextSample()
        XCTAssertEqual(synthesizer.voices.2.generator.frequency, Self.cMajor[2])
        XCTAssertLessThan(synthesizer.voices.2.level.current, 0.5)
    }

    func testChordStartsFromSilenceWithAllVoices() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        // 停止中に和音にしてから鳴らすと、全部のボイスが目標の周波数・レベルで始まる
        synthesizer.update(frequencies: Self.cMajor, volume: 1, waveform: .sine, isPlaying: true)
        _ = synthesizer.nextSample()
        XCTAssertEqual(synthesizer.voices.0.generator.frequency, Self.cMajor[0])
        XCTAssertEqual(synthesizer.voices.2.generator.frequency, Self.cMajor[2])
        XCTAssertEqual(synthesizer.voices.2.level.current, 1)
    }

    func testChordFadesOutAndBecomesSilentAfterStop() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequencies: Self.cMajor, volume: 1, waveform: .square)
        synthesizer.update(frequencies: Self.cMajor, volume: 1, waveform: .square, isPlaying: true)
        settle(&synthesizer)
        synthesizer.update(frequencies: Self.cMajor, volume: 1, waveform: .square, isPlaying: false)
        XCTAssertFalse(synthesizer.isSilent)
        settle(&synthesizer, samples: 3300)
        synthesizer.update(frequencies: Self.cMajor, volume: 1, waveform: .square, isPlaying: false)
        XCTAssertTrue(synthesizer.isSilent)
    }

    func testAudioManagerKeepsChordFrequencies() {
        let manager = AudioManager(startsEngine: false)
        manager.updateFrequencies(Self.cMajor)
        XCTAssertEqual(manager.currentFrequencies, Self.cMajor)
        XCTAssertEqual(manager.currentFrequency, Self.cMajor[0])
        manager.updateFrequency(1000)
        XCTAssertEqual(manager.currentFrequencies, ToneFrequencies(1000))
    }

    // MARK: - ToneSynthesizer（波形）

    func testSynthesizerCrossfadesWaveformWithoutJump() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        synthesizer.update(frequency: 440, volume: 1, waveform: .sine, isPlaying: true)
        for _ in 0..<4800 {
            _ = synthesizer.nextSample()
        }
        // サイン波が 0 付近を通る位置で矩形波（±1）へ切り替えても、いきなり ±1 に飛ばない
        var previous = synthesizer.nextSample()
        while abs(previous) > 0.05 {
            previous = synthesizer.nextSample()
        }
        synthesizer.update(frequency: 440, volume: 1, waveform: .square, isPlaying: true)
        XCTAssertEqual(synthesizer.waveform, .square)
        let next = synthesizer.nextSample()
        XCTAssertLessThan(abs(next - previous), 0.1)

        // クロスフェードが終われば矩形波そのものになる
        for _ in 0..<4800 {
            _ = synthesizer.nextSample()
        }
        for _ in 0..<109 {
            XCTAssertEqual(abs(synthesizer.nextSample()), 1, accuracy: 0.001)
        }
    }

    func testSynthesizerStartsWithSelectedWaveformFromSilence() {
        var synthesizer = ToneSynthesizer(sampleRate: 48000, frequency: 440, volume: 1, waveform: .sine)
        // 停止中に選び直した波形は、クロスフェードせずにそのまま鳴り始める
        synthesizer.update(frequency: 440, volume: 1, waveform: .square, isPlaying: true)
        for _ in 0..<4800 {
            _ = synthesizer.nextSample()
        }
        for _ in 0..<109 {
            XCTAssertEqual(abs(synthesizer.nextSample()), 1, accuracy: 0.001)
        }
    }

    func testUpdateWaveformKeepsCurrentWaveform() {
        let manager = AudioManager()
        XCTAssertEqual(manager.currentWaveform, .sine)
        manager.updateWaveform(.triangle)
        XCTAssertEqual(manager.currentWaveform, .triangle)
    }
    // MARK: - FrequencyInput

    func testDefaultFrequencyIs440AndInRange() {
        XCTAssertEqual(FrequencyInput.defaultFrequency, 440)
        XCTAssertTrue(FrequencyInput.range.contains(FrequencyInput.defaultFrequency))
    }

    func testAudioManagerStartsAtDefaultFrequency() {
        let manager = AudioManager(startsEngine: false)
        XCTAssertEqual(manager.currentFrequency, FrequencyInput.defaultFrequency)
    }

    func testFrequencyInputAcceptsValuesInRange() {
        XCTAssertEqual(FrequencyInput.parse("440"), 440)
        XCTAssertEqual(FrequencyInput.parse("20"), 20)
        XCTAssertEqual(FrequencyInput.parse("20000"), 20000)
        XCTAssertEqual(FrequencyInput.parse("1234.5"), 1234.5)
        XCTAssertEqual(FrequencyInput.parse(" 1000 "), 1000)
    }

    func testFrequencyInputRejectsOutOfRangeOrInvalidValues() {
        for text in ["19.9", "20001", "0", "-440", "", "abc", "440Hz", "nan", "inf"] {
            XCTAssertNil(FrequencyInput.parse(text), text)
        }
    }

    func testFrequencyInputFormatRoundsToInteger() {
        XCTAssertEqual(FrequencyInput.format(439.6), "440")
        XCTAssertEqual(FrequencyInput.format(20), "20")
        XCTAssertEqual(FrequencyInput.format(19999.4), "19999")
    }

    func testPresetIsSelectedWhenDisplayedFrequencyMatches() {
        XCTAssertTrue(FrequencyInput.isPresetSelected(440, frequency: 440))
        // 表示（1Hz 単位）が一致すれば選択中とみなす
        XCTAssertTrue(FrequencyInput.isPresetSelected(440, frequency: 439.6))
        XCTAssertTrue(FrequencyInput.isPresetSelected(1000, frequency: 1000.4))
        XCTAssertFalse(FrequencyInput.isPresetSelected(440, frequency: 439.4))
        XCTAssertFalse(FrequencyInput.isPresetSelected(440, frequency: 1000))
        // 選択中になるプリセットは高々 1 つ
        for frequency in [20.0, 100, 440, 1000, 10000, 20000] {
            let selected = FrequencyInput.presets.filter { FrequencyInput.isPresetSelected($0, frequency: frequency) }
            XCTAssertLessThanOrEqual(selected.count, 1)
        }
    }

    func testFaderMovesUpWhenDraggedUp() {
        // iPad・macOS の溝（160pt）でも iPhone の短い溝（100pt）でも、溝の長さだけ上へドラッグすると 0% から 100% になる
        for trackHeight in [FaderMetrics.standard.trackHeight, FaderMetrics.compactPhone.trackHeight] {
            let length = Double(trackHeight)
            XCTAssertEqual(FaderMapping.volume(from: 0, dragHeight: -length, trackHeight: trackHeight), 1, accuracy: 1e-9)
            XCTAssertEqual(FaderMapping.volume(from: 1, dragHeight: length, trackHeight: trackHeight), 0, accuracy: 1e-9)
            XCTAssertEqual(FaderMapping.volume(from: 0.5, dragHeight: -length / 4, trackHeight: trackHeight), 0.75, accuracy: 1e-9)
            XCTAssertEqual(FaderMapping.volume(from: 0.5, dragHeight: length / 4, trackHeight: trackHeight), 0.25, accuracy: 1e-9)
            // 動かさなければ始点のまま（掴んだ位置へ飛ばない）
            XCTAssertEqual(FaderMapping.volume(from: 0.3, dragHeight: 0, trackHeight: trackHeight), 0.3, accuracy: 1e-9)
        }
    }

    func testFaderDragAmountDependsOnTrackHeight() {
        // 同じ 40pt のドラッグでも、160pt の溝では 25%、100pt の溝では 40% 動く
        XCTAssertEqual(FaderMapping.volume(from: 0.5, dragHeight: -40, trackHeight: 160), 0.75, accuracy: 1e-9)
        XCTAssertEqual(FaderMapping.volume(from: 0.5, dragHeight: -40, trackHeight: 100), 0.9, accuracy: 1e-9)
    }

    func testFaderMetricsKeepStandardSizeAndShortenOnPhone() {
        // iPad と macOS は Discussion #253 より前と同じ寸法（`.padding()` の既定の余白）のまま
        XCTAssertEqual(FaderMetrics.standard, FaderMetrics(trackHeight: 160, labelSpacing: 8, verticalPadding: nil))
        // iPhone は PLAY ボタン（120pt）に近づけるため溝を短くし、余白を詰める
        XCTAssertEqual(FaderMetrics.compactPhone.trackHeight, 100)
        XCTAssertLessThan(FaderMetrics.compactPhone.labelSpacing, FaderMetrics.standard.labelSpacing)
        XCTAssertEqual(FaderMetrics.compactPhone.verticalPadding, 0)
    }

    @MainActor
    func testFaderMetricsFollowDeviceIdiom() {
        #if os(iOS)
        let expected: FaderMetrics = UIDevice.current.userInterfaceIdiom == .phone ? .compactPhone : .standard
        XCTAssertEqual(FaderMetrics.current, expected)
        #else
        XCTAssertEqual(FaderMetrics.current, .standard)
        #endif
    }

    func testFaderStopsAtEnds() {
        for trackHeight in [FaderMetrics.standard.trackHeight, FaderMetrics.compactPhone.trackHeight] {
            XCTAssertEqual(FaderMapping.volume(from: 0.9, dragHeight: -1000, trackHeight: trackHeight), 1)
            XCTAssertEqual(FaderMapping.volume(from: 0.1, dragHeight: 1000, trackHeight: trackHeight), 0)
        }
        XCTAssertEqual(FaderMapping.clamped(1.2), 1)
        XCTAssertEqual(FaderMapping.clamped(-0.2), 0)
    }

    func testFaderPercentMatchesPreviousVolumeLabel() {
        // 以前の「Volume: 50%」表示と同じ四捨五入
        XCTAssertEqual(FaderMapping.percent(for: 0.5), 50)
        XCTAssertEqual(FaderMapping.percent(for: 0.004), 0)
        XCTAssertEqual(FaderMapping.percent(for: 0.005), 1)
        XCTAssertEqual(FaderMapping.percent(for: 1), 100)
    }

    func testWaveformIconFollowsWaveformDefinition() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 40)
        for waveform in Waveform.allCases {
            let points = WaveformIcon.points(for: waveform, in: rect)
            XCTAssertEqual(points.count, WaveformIcon.sampleCount + 1)
            // 左端から右端まで、上下は枠に収まる
            XCTAssertEqual(points.first?.x ?? -1, 0, accuracy: 1e-9)
            XCTAssertEqual(points.last?.x ?? -1, 100, accuracy: 1e-9)
            XCTAssertTrue(points.allSatisfy { $0.y >= -1e-9 && $0.y <= 40 + 1e-9 })
            // 各点の高さは音の定義と同じ値（上が 1、下が -1）
            for (index, point) in points.enumerated().dropLast() {
                let phase = Double(index) / Double(WaveformIcon.sampleCount)
                XCTAssertEqual(point.y, 20 - 20 * waveform.value(at: phase), accuracy: 1e-9)
            }
        }
    }

    func testWaveformIconsDiffer() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 40)
        let shapes = Waveform.allCases.map { WaveformIcon.points(for: $0, in: rect).map(\.y) }
        for i in shapes.indices {
            for j in shapes.indices where i < j {
                XCTAssertNotEqual(shapes[i], shapes[j])
            }
        }
    }

    func testDeckLayoutSwitchesByWidth() {
        // iPhone（縦）は縦積み、iPad の縦向き・広げた macOS は横並び
        XCTAssertFalse(DeckLayout.isSideBySide(width: 390))
        XCTAssertFalse(DeckLayout.isSideBySide(width: 430))
        XCTAssertTrue(DeckLayout.isSideBySide(width: 768))
        XCTAssertTrue(DeckLayout.isSideBySide(width: 1024))
        // 横並びにする幅には、パネル 2 枚の幅に近い余裕がある
        XCTAssertGreaterThanOrEqual(DeckLayout.sideBySideMinWidth, DeckLayout.panelMaxWidth * 1.5)
        // macOS の最小ウィンドウは横並びにならない幅
        XCTAssertFalse(DeckLayout.isSideBySide(width: DeckLayout.minimumWindowSize.width))
    }

    func testFrequencyPresets() {
        XCTAssertEqual(FrequencyInput.presets, [100, 440, 1000, 10000])
        XCTAssertEqual(FrequencyInput.presets.map(FrequencyInput.presetLabel), ["100 Hz", "440 Hz", "1 kHz", "10 kHz"])
        for preset in FrequencyInput.presets {
            XCTAssertNotNil(FrequencyInput.parse(FrequencyInput.format(preset)))
        }
    }

    func testFormattedFrequencyRoundTripsThroughParse() {
        // 入力欄に表示した値をそのまま確定しても、範囲内の値として受け付けられる
        for frequency in [20.0, 20.4, 440, 999.5, 19999.6, 20000] {
            let parsed = FrequencyInput.parse(FrequencyInput.format(frequency))
            XCTAssertNotNil(parsed, "\(frequency)")
            XCTAssertEqual(parsed!, frequency, accuracy: 0.5)
        }
    }

    // MARK: - ロゴの書体（LogoFont）

    func testLogoFontDataAssetContainsTheFont() throws {
        let asset = try XCTUnwrap(NSDataAsset(name: LogoFont.dataAssetName, bundle: .main))
        let descriptors = try XCTUnwrap(CTFontManagerCreateFontDescriptorsFromData(asset.data as CFData) as? [CTFontDescriptor])
        let names = descriptors.compactMap { CTFontDescriptorCopyAttribute($0, kCTFontNameAttribute) as? String }
        XCTAssertEqual(names, [LogoFont.postScriptName])
    }

    func testLogoFontRegistersAndIsUsableByPostScriptName() {
        XCTAssertTrue(LogoFont.registerIfNeeded())
        // 代わりの書体（システムの書体）になっていない
        let font = CTFontCreateWithName(LogoFont.postScriptName as CFString, 20, nil)
        XCTAssertEqual(CTFontCopyPostScriptName(font) as String, LogoFont.postScriptName)
        XCTAssertEqual(CTFontCopyFamilyName(font) as String, LogoFont.familyName)
    }

    func testLogoFontRegistrationCanBeCalledTwice() {
        XCTAssertTrue(LogoFont.registerIfNeeded())
        XCTAssertTrue(LogoFont.registerIfNeeded())
        XCTAssertTrue(LogoFont.isAvailable(postScriptName: LogoFont.postScriptName))
    }

    func testUnknownFontIsNotAvailable() {
        // 登録していない名前は代わりの書体になるので、使えないと判定する（フォールバックの判定が効いている）
        XCTAssertFalse(LogoFont.isAvailable(postScriptName: "OneTone-NoSuchFont"))
    }

    func testLogoFontLicenseTextIsBundled() throws {
        let text = try XCTUnwrap(LogoFont.licenseText)
        XCTAssertFalse(text.isEmpty)
        XCTAssertTrue(text.contains("SIL OPEN FONT LICENSE Version 1.1"))
        // 設定画面に出す著作権表示は、全文の 1 行目と同じ
        XCTAssertEqual(text.components(separatedBy: .newlines).first, LogoFont.copyright)
    }

    func testAppCopyrightNoticeIsBuiltFromHolder() {
        // 画面に出す著作権表示は、年と名義の定数から作る（別の場所に同じ文字を持たない）
        XCTAssertEqual(AppCopyright.holder, "© 2024 Takumi Muraishi")
        XCTAssertEqual(AppCopyright.notice, "© 2024 Takumi Muraishi. All rights reserved.")
    }

    func testAppCopyrightMatchesRepositoryLicense() throws {
        // リポジトリの LICENSE の 1 行目（Copyright (c) <年> <名義>. All rights reserved.）と年・名義が同じこと。
        // テストを動かす環境からソースのあるディレクトリを読めないときは飛ばす
        let license = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("LICENSE")
        guard let text = try? String(contentsOf: license, encoding: .utf8) else {
            throw XCTSkip("LICENSE を読めない環境です")
        }
        let firstLine = text.components(separatedBy: .newlines).first
        XCTAssertEqual(firstLine, AppCopyright.notice.replacingOccurrences(of: "©", with: "Copyright (c)"))
    }

    func testLargeLogoSizesAreTriedFromLargest() {
        // ViewThatFits は先に並べたものから試すので、大きい順に並べる
        let sizes = Theme.Logo.largeTextSizes
        XCTAssertEqual(sizes, sizes.sorted(by: >))
        XCTAssertEqual(Set(sizes).count, sizes.count)
        XCTAssertGreaterThan(sizes.last ?? 0, 0)
    }

    func testLogoMarkIsSlightlyTallerThanCapitals() throws {
        // マークは大文字より高く、文字の大きさ（em）を超えない
        XCTAssertTrue(LogoFont.registerIfNeeded())
        let font = CTFontCreateWithName(LogoFont.postScriptName as CFString, 100, nil)
        let markHeight = 100 * Theme.Logo.markHeightRatio
        XCTAssertGreaterThan(markHeight, CTFontGetCapHeight(font))
        XCTAssertLessThanOrEqual(markHeight, 100)
    }

    func testBarLogoAppearsWhenLargeLogoIsUnderTheBar() {
        // 大きいロゴの下端がバーの下端に届いたら（隠れたら）出す
        XCTAssertFalse(BarLogoVisibility.isShown(largeLogoBottom: 120, barBottom: 100, wasShown: false))
        XCTAssertTrue(BarLogoVisibility.isShown(largeLogoBottom: 100, barBottom: 100, wasShown: false))
        XCTAssertTrue(BarLogoVisibility.isShown(largeLogoBottom: -300, barBottom: 100, wasShown: false))
        // 見えるところまで戻ったら消す
        XCTAssertFalse(BarLogoVisibility.isShown(largeLogoBottom: 100 + Theme.Logo.barLogoHysteresis + 1, barBottom: 100, wasShown: true))
    }

    func testBarLogoDoesNotFlickerAroundTheEdge() {
        // 境目の少し下（ゆとりの中）では今の状態を保つので、1pt ずつ行き来しても切り替わらない
        let edge: CGFloat = 100
        var shown = false
        for bottom in [101, 102, 101, 103, 102] as [CGFloat] {
            shown = BarLogoVisibility.isShown(largeLogoBottom: bottom, barBottom: edge, wasShown: shown)
            XCTAssertFalse(shown)
        }
        shown = BarLogoVisibility.isShown(largeLogoBottom: edge, barBottom: edge, wasShown: shown)
        XCTAssertTrue(shown)
        for bottom in [101, 103, 102, edge + Theme.Logo.barLogoHysteresis, 101] as [CGFloat] {
            shown = BarLogoVisibility.isShown(largeLogoBottom: bottom, barBottom: edge, wasShown: shown)
            XCTAssertTrue(shown, "\(bottom)")
        }
        XCTAssertGreaterThan(Theme.Logo.barLogoHysteresis, 0)
    }

    func testLicenseReflowKeepsTextAndParagraphs() throws {
        let text = try XCTUnwrap(LogoFont.licenseText)
        let reflowed = LicenseText.reflowed(text)
        // 改行を空白に変えるだけで、文字は変えない
        XCTAssertEqual(reflowed.filter { !$0.isWhitespace }, text.filter { !$0.isWhitespace })
        XCTAssertLessThan(reflowed.components(separatedBy: "\n").count, text.components(separatedBy: "\n").count)
        // 見出し・番号付きの項目・区切りの線は行頭に残る
        let lines = reflowed.components(separatedBy: "\n")
        XCTAssertTrue(lines.contains("PREAMBLE"))
        XCTAssertTrue(lines.contains { $0.hasPrefix("1) Neither the Font Software") })
        XCTAssertTrue(lines.contains { $0.hasPrefix("SIL OPEN FONT LICENSE Version 1.1") })
        // 全部大文字の段落（DISCLAIMER の本文）も 1 行につながる
        XCTAssertTrue(lines.contains("DISCLAIMER"))
        XCTAssertTrue(lines.contains { $0.hasPrefix("THE FONT SOFTWARE IS PROVIDED") && $0.hasSuffix("OTHER DEALINGS IN THE FONT SOFTWARE.") })
    }

    func testLicenseReflowJoinsOnlyInsideParagraphs() {
        let text = "TITLE\nfirst line\ncontinues here\n\n1) item one\nwraps\n2) item two\n-----\nend\n\nHEADING\nALL CAPS\nBODY\n\nEND"
        XCTAssertEqual(
            LicenseText.reflowed(text),
            "TITLE\nfirst line continues here\n\n1) item one wraps\n2) item two\n-----\nend\n\nHEADING\nALL CAPS BODY\n\nEND"
        )
    }
}
