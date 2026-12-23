import Foundation
import StoreKit
import StoreKitTest
import Testing
@testable import Mooment

@MainActor @Suite(.serialized)
struct StoreTests {
    let session: SKTestSession

    init() throws {
        let config = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Config/Mooment.storekit").standardized
        session = try SKTestSession(contentsOf: config)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
    }

    @Test func sellsAdRemovalForKoreanPrice() async throws {
        let store = Store(defaults: freshDefaults())
        await store.start()
        let product = try #require(store.product)
        #expect(product.price == 1100)
        #expect(product.type == .nonConsumable)
        #expect(!store.isAdFree)
    }

    @Test func purchaseRemovesAdsAndSurvivesRelaunch() async {
        let defaults = freshDefaults()
        let store = Store(defaults: defaults)
        #expect(await store.purchase() == .purchased)
        #expect(store.isAdFree)

        let relaunched = Store(defaults: defaults)
        #expect(relaunched.isAdFree)
        await relaunched.refreshEntitlement()
        #expect(relaunched.isAdFree)
    }

    /// 확인에 실패했는데 산 적이 없다고 하면 안 된다.
    @Test func restoreTellsFailureFromNoPurchase() async {
        let online = Store(defaults: freshDefaults(), sync: {})
        #expect(await online.restore() == .nothingFound)
        let offline = Store(defaults: freshDefaults(), sync: { throw URLError(.notConnectedToInternet) })
        #expect(await offline.restore() == .failed)
        let cancelled = Store(defaults: freshDefaults(), sync: { throw StoreKitError.userCancelled })
        #expect(await cancelled.restore() == .cancelled)

        // 확인에 실패해도 기기에 구입 기록이 있으면 복원된 것이다.
        #expect(await offline.purchase() == .purchased)
        #expect(await offline.restore() == .restored)
    }

    @Test func refundBringsLimitBack() async throws {
        let store = Store(defaults: freshDefaults())
        #expect(await store.purchase() == .purchased)
        let transaction = try #require(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        for _ in 0..<20 where store.isAdFree {
            try await Task.sleep(for: .milliseconds(100))
            await store.refreshEntitlement()
        }
        #expect(!store.isAdFree)
    }
}
