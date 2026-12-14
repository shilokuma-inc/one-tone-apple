//
//  TipJarTests.swift
//  OneToneTests
//

import StoreKit
import StoreKitTest
import XCTest
@testable import OneTone

/// `Tips.storekit`（App Store Connect と同じ商品 ID の 3 つのチップ）で、商品の読み込みを確かめる。
/// 購入は、コマンドラインのテスト実行では StoreKit のテスト環境が購入を処理できず確認待ちのまま止まるので、ここでは確かめない
/// （TestFlight の Sandbox で確かめる）
@MainActor
final class TipJarTests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
        session = try SKTestSession(configurationFileNamed: "Tips")
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
    }

    override func tearDown() async throws {
        session.clearTransactions()
        session = nil
    }

    func testProductIDsDoNotChange() {
        // App Store Connect の商品 ID と同じであること。変えると買えなくなる
        XCTAssertEqual(Tip.productIDs, [
            "ml.mrs1669.OneToneApp.tip.small",
            "ml.mrs1669.OneToneApp.tip.medium",
            "ml.mrs1669.OneToneApp.tip.large",
        ])
    }

    func testLoadsTipsSmallToLarge() async {
        let tipJar = TipJar()
        XCTAssertEqual(tipJar.loadState, .loading)

        await tipJar.load()

        XCTAssertEqual(tipJar.loadState, .loaded)
        XCTAssertEqual(tipJar.products.map(\.id), Tip.productIDs)
        XCTAssertTrue(tipJar.products.allSatisfy { $0.type == .consumable }, "何も解放しないので消耗型")
    }

    func testSortsByTipSizeNotByPrice() {
        XCTAssertLessThan(TipJar.order(of: Tip.small.productID), TipJar.order(of: Tip.medium.productID))
        XCTAssertLessThan(TipJar.order(of: Tip.medium.productID), TipJar.order(of: Tip.large.productID))
        XCTAssertEqual(TipJar.order(of: "unknown"), Tip.allCases.count, "知らない商品は最後")
    }
}
