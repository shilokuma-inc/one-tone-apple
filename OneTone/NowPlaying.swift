//
//  NowPlaying.swift
//  OneTone
//

import Foundation
#if os(iOS)
import MediaPlayer
#endif

/// ロック画面・コントロールセンターの「再生中」に出す文言（iOS）。
/// アプリ名・音名・コード名・波形名・Hz は訳さないので、言語によらず同じ表記になる
enum NowPlaying {
    /// 「アーティスト」の欄に出すアプリ名
    static let appName = "One Tone"

    /// 「曲名」の欄に出す今の音（例: `440 Hz · Sine` / `A4 · Sine` / `Am · Square`）。
    /// 表示モードに合わせて、FREQUENCY パネルと同じもの（Hz・音名・コード名）を出す
    static func title(mode: FrequencyMode, frequency: Double, chord: Chord, waveform: Waveform) -> String {
        let pitch: String
        switch mode {
        case .hertz:
            pitch = String(localized: "\(FrequencyInput.format(frequency)) Hz")
        case .note:
            pitch = NoteInput.note(for: frequency).name
        case .chord:
            pitch = chord.name
        }
        return "\(pitch) · \(waveform.displayName)"
    }
}

#if os(iOS)
/// ロック画面・コントロールセンター・イヤホンのボタンからの再生・停止を、メイン画面の `AudioManager` に渡す。
/// `MPRemoteCommandCenter` はアプリで 1 つなので、最後に `AudioManager.enableRemoteControl()` を呼んだものだけが受け取る
final class RemoteControl {
    static let shared = RemoteControl()

    /// 操作を受け取る `AudioManager`
    private(set) weak var owner: AudioManager?
    private var isRegistered = false

    private init() {}

    func take(_ manager: AudioManager) {
        owner = manager
        registerIfNeeded()
    }

    /// 「再生中」の表示。一定の音を鳴らし続けるだけなので、長さ・再生位置は持たない（ライブ配信と同じ扱い）
    func showNowPlaying(title: String, isPlaying: Bool) {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: NowPlaying.appName,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
    }

    private func registerIfNeeded() {
        guard !isRegistered else { return }
        isRegistered = true
        let commands = MPRemoteCommandCenter.shared()
        commands.playCommand.addTarget { [weak self] _ in
            self?.perform { $0.resumeTone() } ?? .noActionableNowPlayingItem
        }
        commands.pauseCommand.addTarget { [weak self] _ in
            self?.perform { $0.stopTone() } ?? .noActionableNowPlayingItem
        }
        commands.stopCommand.addTarget { [weak self] _ in
            self?.perform { $0.stopTone() } ?? .noActionableNowPlayingItem
        }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in
            self?.perform { $0.isPlaying ? $0.stopTone() : $0.resumeTone() } ?? .noActionableNowPlayingItem
        }
        // 曲送り・早送り・再生位置の変更は使わない
        for command in [
            commands.nextTrackCommand,
            commands.previousTrackCommand,
            commands.skipForwardCommand,
            commands.skipBackwardCommand,
            commands.seekForwardCommand,
            commands.seekBackwardCommand,
            commands.changePlaybackPositionCommand,
        ] {
            command.isEnabled = false
        }
    }

    private func perform(_ action: (AudioManager) -> Void) -> MPRemoteCommandHandlerStatus {
        guard let owner else { return .noActionableNowPlayingItem }
        action(owner)
        return .success
    }
}
#endif
