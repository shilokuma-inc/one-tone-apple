//
//  TipJar.swift
//  OneTone
//

import StoreKit
import SwiftUI

/// アプリを応援するチップ（消耗型のアプリ内課金。#356）。
///
/// 買っても何も解放されない。主な機能はすべて無料のまま、応援したい人だけが払える場所として置く。
/// 出すのは設定画面の SUPPORT のパネルだけで、起動時・再生中などに購入をすすめない
enum Tip: String, CaseIterable {
    case small
    case medium
    case large

    /// App Store Connect の商品 ID。変えると買えなくなるので変えない
    var productID: String {
        "ml.mrs1669.OneToneApp.tip.\(rawValue)"
    }

    /// 小・中・大の順
    static var productIDs: [String] {
        allCases.map(\.productID)
    }
}

/// チップの商品の読み込みと購入。名前と値段は App Store Connect の値（言語・地域ごと）をそのまま使う
@MainActor
final class TipJar: ObservableObject {
    enum LoadState: Equatable {
        case loading
        case loaded
        /// 商品を読めない（通信できない・App Store Connect に無い）
        case unavailable
    }

    /// 購入の結果のうち、画面で知らせるもの（キャンセル・失敗は App Store の表示に任せ、何も出さない）
    enum Outcome: Equatable {
        case thanked
        /// ファミリー共有の「承認と購入のリクエスト」などで、承認を待っている
        case pending
    }

    @Published private(set) var products: [Product] = []
    @Published private(set) var loadState: LoadState = .loading
    /// 購入の途中の商品 ID。購入していなければ nil
    @Published private(set) var purchasingID: String?
    @Published private(set) var outcome: Outcome?

    func load() async {
        loadState = .loading
        do {
            products = Self.sorted(try await Product.products(for: Tip.productIDs))
            loadState = products.isEmpty ? .unavailable : .loaded
        } catch {
            products = []
            loadState = .unavailable
        }
    }

    /// 小・中・大の順に並べる。値段で並べると、地域ごとの値段の付け方で並びが変わることがあるため商品 ID の順にする
    static func sorted(_ products: [Product]) -> [Product] {
        products.sorted { order(of: $0.id) < order(of: $1.id) }
    }

    static func order(of productID: String) -> Int {
        Tip.productIDs.firstIndex(of: productID) ?? Tip.productIDs.count
    }

    /// 購入する。購入の途中はほかのチップを押せない
    func purchase(_ product: Product) async {
        guard purchasingID == nil else { return }
        purchasingID = product.id
        defer { purchasingID = nil }
        do {
            if let newOutcome = await Self.handle(try await product.purchase()) {
                outcome = newOutcome
            }
        } catch {
            // 購入できなかった（通信エラーなど）。App Store が自分でエラーを出すので、ここでは何も出さない
        }
    }

    /// 購入の結果を処理する。検証できた取引は終わらせる（チップは何も渡さないので、終わらせるだけでよい）
    static func handle(_ result: Product.PurchaseResult) async -> Outcome? {
        switch result {
        case .success(let verification):
            guard case .verified(let transaction) = verification else { return nil }
            await transaction.finish()
            return .thanked
        case .pending:
            return .pending
        case .userCancelled:
            return nil
        @unknown default:
            return nil
        }
    }

    /// 終わっていない取引（購入の途中でアプリが終わった・承認待ちのあとで承認された）を終わらせ続ける。
    /// `Transaction.updates` は起動直後に、終わっていない取引も 1 回ずつ流す。起動時に 1 回呼び、アプリが動いている間ずっと動かす
    nonisolated static func observeTransactions() -> Task<Void, Never> {
        Task.detached(priority: .background) {
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                }
            }
        }
    }
}

/// 設定画面の SUPPORT のパネルの中身。説明・チップのボタン（名前と値段）・お礼を並べる
struct TipJarSection: View {
    @StateObject private var tipJar: TipJar
    @Environment(\.themeColor) private var themeColor

    /// - Parameter tipJar: 商品を読み込む `TipJar`。省略すると新しく作る。プレビューや画像の確認では、読み込み済みのものを渡せる
    @MainActor
    init(tipJar: TipJar? = nil) {
        _tipJar = StateObject(wrappedValue: tipJar ?? TipJar())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("One Tone is free with no ads. If you enjoy it, you can leave a tip to support its development. Tips don't unlock any features.")
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("tipJarDescription")
            tips
            if let outcome = tipJar.outcome {
                outcomeMessage(outcome)
            }
        }
        .padding(4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            // 読み込み済みのもの（プレビューなど）は読み直さない
            if tipJar.loadState == .loading {
                await tipJar.load()
            }
        }
    }

    @ViewBuilder
    private var tips: some View {
        switch tipJar.loadState {
        case .loading:
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        case .unavailable:
            Text("Tips aren't available right now.")
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("tipJarUnavailable")
        case .loaded:
            VStack(spacing: 8) {
                ForEach(tipJar.products, id: \.id) { product in
                    tipButton(product)
                }
            }
        }
    }

    private func tipButton(_ product: Product) -> some View {
        Button {
            Task { await tipJar.purchase(product) }
        } label: {
            HStack {
                Image(systemName: "heart.fill")
                    .foregroundStyle(themeColor.accent)
                    .accessibilityHidden(true)
                Text(product.displayName)
                    .foregroundStyle(Theme.textPrimary)
                Spacer()
                if tipJar.purchasingID == product.id {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text(product.displayPrice)
                        .monospacedDigit()
                        .foregroundStyle(Theme.textPrimary)
                }
            }
            .font(.system(.callout, design: .rounded).weight(.medium))
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
        }
        .buttonStyle(WaveformButtonStyle(isSelected: false))
        .disabled(tipJar.purchasingID != nil)
        .accessibilityIdentifier("tip.\(product.id)")
    }

    @ViewBuilder
    private func outcomeMessage(_ outcome: TipJar.Outcome) -> some View {
        switch outcome {
        case .thanked:
            Label("Thank you for your support!", systemImage: "heart.fill")
                .font(.system(.callout, design: .rounded).weight(.semibold))
                .foregroundStyle(themeColor.accent)
                .accessibilityIdentifier("tipJarThanks")
        case .pending:
            Text("Your tip is waiting for approval.")
                .font(.system(.caption, design: .rounded))
                .foregroundStyle(Theme.textSecondary)
                .accessibilityIdentifier("tipJarPending")
        }
    }
}
