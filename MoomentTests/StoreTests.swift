import Foundation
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
