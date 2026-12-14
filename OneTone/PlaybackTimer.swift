//
//  PlaybackTimer.swift
//  OneTone
//

import Combine
import SwiftUI

/// 決めた時間がたつと音を止めるタイマー（#355）。
///
/// PLAY（ロック画面からの再生を含む）で数え始め、止まったら（STOP・ロック画面・割り込み）数えるのをやめる。
/// 時間になったら `fadeOutDuration` 秒かけて小さくしてから止める（眠っている人を起こさないように）。
/// 選んだ時間は保存し、次の起動でも使う。音の設定ではないので、設定画面の RESET では戻さない
final class PlaybackTimer: ObservableObject {
    /// 選べる時間。RawValue は分（OFF は 0）で、そのまま保存する
    enum Duration: Int, CaseIterable, Identifiable {
        case off = 0
        case minutes15 = 15
        case minutes30 = 30
        case minutes60 = 60
        case minutes90 = 90

        var id: Self { self }

        /// 止めるまでの秒数。OFF は nil
        var interval: TimeInterval? {
            self == .off ? nil : TimeInterval(rawValue * 60)
        }
    }

    /// 選んだ時間（分）を保存する `UserDefaults` のキー
    static let storageKey = "playbackTimerMinutes"
    /// 時間になってから止めるまでのフェードアウトの秒数
    static let fadeOutDuration: TimeInterval = 10

    @Published private(set) var duration: Duration
    /// 時間になる時刻（ここからフェードアウトを始める）。数えていなければ nil
    @Published private(set) var deadline: Date?

    /// 保存先。撮影モードでは読み書きしないので nil
    private let defaults: UserDefaults?
    private let now: () -> Date
    private weak var audioManager: AudioManager?
    private var playingObservation: AnyCancellable?
    private var scheduledExpiry: DispatchWorkItem?

    /// - Parameters:
    ///   - defaults: 選んだ時間の保存先。nil なら OFF から始めて保存しない（撮影モード）
    ///   - now: 今の時刻。テストで差し替える
    init(defaults: UserDefaults?, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
        duration = Self.storedDuration(in: defaults)
    }

    deinit {
        scheduledExpiry?.cancel()
    }

    /// 保存値を読む。無い・読めない・選べない値なら OFF
    static func storedDuration(in defaults: UserDefaults?) -> Duration {
        guard let number = defaults?.object(forKey: storageKey) as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              let minutes = Int(exactly: number.doubleValue),
              let duration = Duration(rawValue: minutes) else { return .off }
        return duration
    }

    /// 鳴らす音を受け持つ `AudioManager` を見張る。メイン画面が表示されたときに呼ぶ（同じものなら何もしない）。
    /// 画面の更新に頼らず再生状態を直接見るので、バックグラウンドで鳴らし始めた・止まったときも数え始め・やめる
    func attach(to audioManager: AudioManager) {
        guard self.audioManager !== audioManager else { return }
        self.audioManager = audioManager
        playingObservation = audioManager.$isPlaying
            .removeDuplicates()
            .sink { [weak self] isPlaying in
                self?.playingDidChange(isPlaying)
            }
    }

    /// 時間を選ぶ。鳴らしている途中なら、フェードアウトをやめて新しい時間で数え直す（OFF なら数えるのをやめる）
    func select(_ newDuration: Duration) {
        guard newDuration != duration else { return }
        duration = newDuration
        defaults?.set(newDuration.rawValue, forKey: Self.storageKey)
        guard let audioManager, audioManager.isPlaying else { return }
        audioManager.cancelFadeOut()
        startCountdown()
    }

    /// 時間になるまでの秒数（0 以上）。数えていなければ nil
    func remaining(at date: Date) -> TimeInterval? {
        deadline.map { max($0.timeIntervalSince(date), 0) }
    }

    /// 時間になった。フェードアウトしてから止める（止まると数えるのをやめる）
    func expire() {
        scheduledExpiry = nil
        audioManager?.fadeOutAndStop(over: Self.fadeOutDuration)
    }

    private func playingDidChange(_ isPlaying: Bool) {
        if isPlaying {
            startCountdown()
        } else {
            cancelCountdown()
        }
    }

    private func startCountdown() {
        cancelCountdown()
        guard let interval = duration.interval else { return }
        deadline = now().addingTimeInterval(interval)
        let work = DispatchWorkItem { [weak self] in
            self?.expire()
        }
        scheduledExpiry = work
        // 実時間で数える（端末の時計に合わせ、残り時間の表示とずれないように）
        DispatchQueue.main.asyncAfter(wallDeadline: .now() + interval, execute: work)
    }

    private func cancelCountdown() {
        scheduledExpiry?.cancel()
        scheduledExpiry = nil
        deadline = nil
    }
}

extension PlaybackTimer.Duration {
    /// ボタンの文字。OFF は大文字のラベルとして訳さず、分は言語ごとの単位で出す
    var label: Text {
        self == .off ? Text(verbatim: "OFF") : Text("\(rawValue) min")
    }

    /// VoiceOver で読むボタンの名前
    var accessibilityLabel: Text {
        self == .off ? Text("Timer Off") : Text("Stop after \(rawValue) minutes")
    }
}

/// 残り時間の表記
enum TimerFormat {
    /// `29:41` のような分:秒。90 分でも時間の桁は使わない（`90:00`）
    static func clock(_ remaining: TimeInterval) -> String {
        let seconds = Int(remaining.rounded(.up))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// VoiceOver で読む残り時間（例: 29 minutes, 41 seconds）。言語ごとの書き方はシステムに任せる
    static func spoken(_ remaining: TimeInterval) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second]
        formatter.unitsStyle = .full
        return formatter.string(from: remaining.rounded(.up)) ?? clock(remaining)
    }
}

/// タイマーの選択（OFF / 15 / 30 / 60 / 90 分）と残り時間。OUTPUT パネルの波形の下に置く。
/// ボタンの見た目は波形の選択（`WaveformButtonStyle`）とそろえる
struct TimerPicker: View {
    @ObservedObject var timer: PlaybackTimer

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(verbatim: "TIMER")
                    .font(.caption.weight(.semibold))
                    .tracking(1.5)
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityHidden(true)
                Spacer()
                remainingLabel
            }
            HStack(spacing: 8) {
                ForEach(PlaybackTimer.Duration.allCases) { candidate in
                    let isSelected = candidate == timer.duration
                    Button {
                        timer.select(candidate)
                    } label: {
                        candidate.label
                            .font(.system(.caption, design: .rounded).weight(isSelected ? .bold : .medium))
                            .foregroundStyle(Theme.textPrimary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.vertical, 8)
                            .padding(.horizontal, 4)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(WaveformButtonStyle(isSelected: isSelected))
                    .accessibilityLabel(candidate.accessibilityLabel)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .frame(maxWidth: 440)
        .padding(.horizontal)
        .padding(.bottom)
    }

    /// 数えている間だけ、1 秒ごとに残り時間を出す
    @ViewBuilder
    private var remainingLabel: some View {
        if timer.deadline != nil {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = timer.remaining(at: context.date) ?? 0
                Text(verbatim: TimerFormat.clock(remaining))
                    .font(.system(.caption, design: .rounded).weight(.semibold).monospacedDigit())
                    .foregroundStyle(Theme.textPrimary)
                    .accessibilityLabel(Text("Time Remaining"))
                    .accessibilityValue(TimerFormat.spoken(remaining))
            }
        }
    }
}

#Preview {
    TimerPicker(timer: PlaybackTimer(defaults: nil))
        .themedScreen()
}
