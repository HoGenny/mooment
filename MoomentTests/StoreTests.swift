import Foundation
import StoreKit
import StoreKitTest
import Testing
@testable import Mooment

@MainActor @Suite(.serialized, .enabled(if: AppConfig.sellsPro))
struct StoreTests {
    let session: SKTestSession

    init() throws {
        let config = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Config/Mooment.storekit").standardized
        session = try SKTestSession(contentsOf: config)
        session.resetToDefaultState()
        session.clearTransactions()
        session.disableDialogs = true
    }

    @Test func sellsProForKoreanPrice() async throws {
        let store = Store(defaults: freshDefaults())
        await store.start()
        let product = try #require(store.product)
        #expect(product.price == 1100)
        #expect(product.type == .nonConsumable)
        #expect(!store.isPro)
    }

    @Test func purchaseUnlocksProAndSurvivesRelaunch() async {
        let defaults = freshDefaults()
        let store = Store(defaults: defaults)
        #expect(await store.purchase() == .purchased)
        #expect(store.isPro)

        let relaunched = Store(defaults: defaults)
        #expect(relaunched.isPro)
        await relaunched.refreshEntitlement()
        #expect(relaunched.isPro)
    }

    /// 상품 정보를 받지 못한 것을 결제 실패라고 하면, 돈이 나갔는지 걱정하게 된다.
    @Test func tellsMissingProductFromFailedPayment() async {
        let offline = Store(defaults: freshDefaults(), fetch: { throw URLError(.notConnectedToInternet) })
        #expect(await offline.purchase() == .unavailable)
        let unregistered = Store(defaults: freshDefaults(), fetch: { nil })
        #expect(await unregistered.purchase() == .unavailable)
        #expect(!offline.isPro && !unregistered.isPro)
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
        for _ in 0..<20 where store.isPro {
            try await Task.sleep(for: .milliseconds(100))
            await store.refreshEntitlement()
        }
        #expect(!store.isPro)
    }
}
