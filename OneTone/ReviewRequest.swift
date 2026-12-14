//
//  ReviewRequest.swift
//  OneTone
//

import Foundation

/// App Store の評価をお願いするタイミング。
///
/// 気に入って使ってもらえていると考えられるとき（何度か起動していて、しばらく鳴らしてから自分で止めたとき）にだけお願いする。
/// ここで決めるのは「お願いしてよいか」まで。実際に出すかは OS が決める（1 年に 3 回まで。TestFlight では出ない）
enum ReviewRequest {
    /// 何回目の起動からお願いするか
    static let minimumLaunchCount = 3
    /// 1 回の再生で、これ以上鳴らしてから止めたときにお願いする（秒）
    static let minimumPlayDuration: TimeInterval = 10

    /// 起動回数を保存する `UserDefaults` のキー。端末ごとに保存し、iCloud では同期しない
    static let launchCountKey = "reviewRequestLaunchCount"
    /// 最後にお願いしたアプリのバージョンを保存する `UserDefaults` のキー。1 つのバージョンでお願いするのは 1 回まで
    static let lastRequestedVersionKey = "reviewRequestLastRequestedVersion"

    /// - Parameters:
    ///   - launchCount: 今回を含めた起動回数
    ///   - playDuration: PLAY から STOP までの秒数
    ///   - lastRequestedVersion: 最後にお願いしたバージョン。まだ一度もお願いしていなければ nil
    ///   - currentVersion: 今のアプリのバージョン（`CFBundleShortVersionString`）
    static func shouldRequest(
        launchCount: Int,
        playDuration: TimeInterval,
        lastRequestedVersion: String?,
        currentVersion: String
    ) -> Bool {
        guard launchCount >= minimumLaunchCount else { return false }
        guard playDuration >= minimumPlayDuration else { return false }
        return lastRequestedVersion != currentVersion
    }
}

/// 音が出ていた時間を、止めるまで足し合わせて測る。音が途切れた間は `pause` で外す。
///
/// `Date` の差で測ると、鳴らしている間に端末の時刻が変わった（手で直した・自動で合わせ直された）ときに長さがずれる。
/// 時刻の変更に左右されず、スリープの間も進む `ContinuousClock` で測る
struct PlayStopwatch {
    /// 測り始めた時点。測っていなければ nil
    private(set) var startedAt: ContinuousClock.Instant?
    /// `pause` までに測り終えた秒数の合計
    private(set) var accumulated: TimeInterval = 0

    /// 測り始める（`pause` のあとは続きから）。すでに測っていれば、始めた時点はそのままにする
    mutating func start(at now: ContinuousClock.Instant = .now) {
        guard startedAt == nil else { return }
        startedAt = now
    }

    /// 測るのを休む。ここまでの長さは残し、次の `start` で続きから測る
    mutating func pause(at now: ContinuousClock.Instant = .now) {
        guard let startedAt else { return }
        accumulated += Self.seconds(from: startedAt, to: now)
        self.startedAt = nil
    }

    /// 測るのをやめて、ここまでの長さを捨てる
    mutating func reset() {
        startedAt = nil
        accumulated = 0
    }

    /// 測るのをやめて、測っていた秒数の合計を返す。測っていなければ 0
    mutating func stop(at now: ContinuousClock.Instant = .now) -> TimeInterval {
        pause(at: now)
        defer { reset() }
        return accumulated
    }

    private static func seconds(from start: ContinuousClock.Instant, to end: ContinuousClock.Instant) -> TimeInterval {
        let elapsed = start.duration(to: end)
        return max(0, Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18)
    }
}

/// 起動回数と、最後にお願いしたバージョンの読み書き。テストでは専用の suite の `UserDefaults` を渡す
struct ReviewRequestStore {
    let defaults: UserDefaults
    let currentVersion: String

    init(defaults: UserDefaults = .standard, currentVersion: String = ReviewRequestStore.bundleVersion) {
        self.defaults = defaults
        self.currentVersion = currentVersion
    }

    /// アプリのバージョン（`CFBundleShortVersionString`）。読めないときは空文字
    static var bundleVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    var launchCount: Int { defaults.integer(forKey: ReviewRequest.launchCountKey) }

    var lastRequestedVersion: String? { defaults.string(forKey: ReviewRequest.lastRequestedVersionKey) }

    /// 起動ごとに 1 回呼ぶ
    func recordLaunch() {
        defaults.set(launchCount + 1, forKey: ReviewRequest.launchCountKey)
    }

    /// `duration` 秒鳴らして止めたときに、評価をお願いしてよいか
    func shouldRequest(afterPlaying duration: TimeInterval) -> Bool {
        ReviewRequest.shouldRequest(
            launchCount: launchCount,
            playDuration: duration,
            lastRequestedVersion: lastRequestedVersion,
            currentVersion: currentVersion
        )
    }

    /// お願いしたことを記録する（同じバージョンでは 2 回目をお願いしない）
    func recordRequest() {
        defaults.set(currentVersion, forKey: ReviewRequest.lastRequestedVersionKey)
    }
}
