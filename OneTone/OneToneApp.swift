//
//  OneToneApp.swift
//  OneTone
//
//  Created by 村石 拓海 on 2024/05/28.
//

import SwiftUI

@main
struct OneToneApp: App {
    /// 終わっていないチップの取引を終わらせ続ける（`TipJar.observeTransactions()`）。撮影モードでは動かさない
    private let transactionObserver: Task<Void, Never>?

    init() {
        // ロゴの書体は Data Set から登録して使うので、最初の画面（macOS の撮影モードの画面外の描画を含む）を描く前に登録しておく
        LogoFont.registerIfNeeded()
        // 評価のお願い（`ReviewRequest`）を何回目の起動から出すかに使う。撮影モードの起動は数えない
        if !ScreenshotDemo.isEnabled {
            ReviewRequestStore().recordLaunch()
        }
        transactionObserver = ScreenshotDemo.isEnabled ? nil : TipJar.observeTransactions()
        #if os(macOS)
        // 撮影モードで保存先が指定されていれば、ウィンドウを出さずに画面を PNG に描いて終了する
        ScreenshotDemo.renderIfRequested()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                // スクリーンショットの撮影モードでは、止まらないアニメーションを止めて画面を静止させる（動画を録る `-screenshot-animate` を除く）
                .environment(\.freezesAnimations, ScreenshotDemo.freezesAnimations)
        }
        #if os(macOS)
        // アプリのメニューの「設定…」（⌘,）と、メイン画面の右上の歯車（macOS 14 以降）で開く設定ウィンドウ。iOS は歯車からシートで開く
        Settings {
            SettingsView()
        }
        #endif
    }
}
