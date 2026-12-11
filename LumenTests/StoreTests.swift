import StoreKit
import StoreKitTest
import XCTest
@testable import Lumen

@MainActor
final class StoreTests: XCTestCase {
    private var session: SKTestSession!

    override func setUp() async throws {
        session = try SKTestSession(configurationFileNamed: "Lumen")
        session.disableDialogs = true
        session.clearTransactions()
    }

    override func tearDown() async throws {
        session.clearTransactions()
        session = nil
    }

    func testFreeWithoutAPurchase() async {
        let store = Store(forcePro: false)
        await store.refreshEntitlements()
        XCTAssertFalse(store.isPro)
    }

    func testProductLoadsWithItsPrice() async throws {
        let store = Store(forcePro: false)
        await store.loadProduct()
        let product = try XCTUnwrap(store.product)
        XCTAssertEqual(product.id, Store.proID)
        XCTAssertEqual(product.type, .nonConsumable)
        XCTAssertEqual(product.price, Decimal(string: "4.99"))
    }

    func testPurchaseUnlocksPro() async throws {
        let store = Store(forcePro: false)
        await store.loadProduct()
        await store.purchase { try await $0.purchase() }
        XCTAssertTrue(store.isPro)
        XCTAssertNil(store.message)
    }

    func testPurchaseStaysUnlockedWhileTheEntitlementListLags() async throws {
        let store = Store(forcePro: false, listsPro: { false })
        await store.loadProduct()
        await store.purchase { try await $0.purchase() }
        XCTAssertTrue(store.isPro)
        await store.refreshEntitlements()
        XCTAssertTrue(store.isPro)
    }

    func testRefundTakesAwayAPurchaseTheListHasntCaughtUpWith() async throws {
        let store = Store(forcePro: false, listsPro: { false })
        await store.loadProduct()
        await store.purchase { try await $0.purchase() }
        XCTAssertTrue(store.isPro)
        let bought = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == Store.proID })
        try session.refundTransaction(identifier: bought.identifier)
        for _ in 0..<20 where store.isPro {
            try await Task.sleep(for: .milliseconds(100))
            await store.refreshEntitlements()
        }
        XCTAssertFalse(store.isPro)
    }

    private func buyOutsideTheStore() async throws -> Transaction {
        let products = try await Product.products(for: [Store.proID])
        let product = try XCTUnwrap(products.first)
        guard case .success(.verified(let transaction)) = try await product.purchase() else {
            throw XCTSkip("the test session didn't complete the purchase")
        }
        await transaction.finish()
        // The Mac lists a new purchase among the entitlements a moment after it completes.
        for _ in 0..<20 {
            if await Transaction.currentEntitlements.contains(where: Store.grantsPro) { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        return transaction
    }

    func testEarlierPurchaseIsPro() async throws {
        _ = try await buyOutsideTheStore()
        let store = Store(forcePro: false)
        await store.refreshEntitlements()
        XCTAssertTrue(store.isPro)
    }

    func testRefundTakesProAway() async throws {
        _ = try await buyOutsideTheStore()
        let store = Store(forcePro: false)
        await store.refreshEntitlements()
        XCTAssertTrue(store.isPro)
        let bought = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == Store.proID })
        try session.refundTransaction(identifier: bought.identifier)
        for _ in 0..<20 where store.isPro {
            try await Task.sleep(for: .milliseconds(100))
            await store.refreshEntitlements()
        }
        XCTAssertFalse(store.isPro)
    }

    func testPurchaseFromAnotherDeviceUnlocksBeforeTheListCatchesUp() async throws {
        _ = try await buyOutsideTheStore()
        let store = Store(forcePro: false, listsPro: { false })
        await store.refreshEntitlements()
        XCTAssertTrue(store.isPro)
    }

    func testUnlockingFromThePaywallSwitchesOnTheTappedFeature() {
        let store = Store(forcePro: true)
        var switchedOn = false
        store.afterUnlock = { switchedOn = true }
        store.paywallClosed()
        XCTAssertTrue(switchedOn)
        XCTAssertNil(store.afterUnlock)
    }

    func testClosingThePaywallWithoutBuyingSwitchesNothingOn() async {
        let store = Store(forcePro: false)
        await store.refreshEntitlements()
        var switchedOn = false
        store.afterUnlock = { switchedOn = true }
        store.paywallClosed()
        XCTAssertFalse(switchedOn)
        XCTAssertNil(store.afterUnlock)
    }

    func testForcedProNeedsNoPurchase() async {
        let store = Store(forcePro: true)
        XCTAssertTrue(store.isPro)
        await store.refreshEntitlements()
        XCTAssertTrue(store.isPro)
    }
}
