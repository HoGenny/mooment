import Foundation
import Observation
import StoreKit

@MainActor @Observable
final class Store {
    enum Outcome { case purchased, pending, cancelled, failed }

    private(set) var product: Product?
    private(set) var isAdFree: Bool
    private(set) var isWorking = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var updates: Task<Void, Never>?
    private static let key = "isAdFree"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // 오프라인으로 켜도 구매한 사람에게 광고가 보이지 않도록 마지막 상태로 시작한다.
        isAdFree = defaults.bool(forKey: Self.key)
    }

    func start() async {
        if updates == nil {
            updates = Task { [weak self] in
                for await update in Transaction.updates {
                    if case .verified(let transaction) = update { await transaction.finish() }
                    await self?.refreshEntitlement()
                }
            }
        }
        await refreshEntitlement()
        await loadProduct()
    }

    func loadProduct() async {
        guard product == nil else { return }
        product = try? await Product.products(for: [AppConfig.removeAdsProductID]).first
    }

    func purchase() async -> Outcome {
        guard !isWorking else { return .cancelled }
        isWorking = true
        defer { isWorking = false }
        await loadProduct()
        guard let product else { return .failed }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                setAdFree(true)
                return .purchased
            case .success(.unverified): return .failed
            case .pending: return .pending
            case .userCancelled: return .cancelled
            @unknown default: return .failed
            }
        } catch {
            return .failed
        }
    }

    /// 복원된 구매가 있으면 `true`.
    func restore() async -> Bool {
        isWorking = true
        defer { isWorking = false }
        try? await AppStore.sync()
        await refreshEntitlement()
        return isAdFree
    }

    func refreshEntitlement() async {
        var owned = false
        for await entitlement in Transaction.currentEntitlements {
            if case .verified(let transaction) = entitlement,
               transaction.productID == AppConfig.removeAdsProductID,
               transaction.revocationDate == nil {
                owned = true
            }
        }
        setAdFree(owned)
    }

    private func setAdFree(_ value: Bool) {
        isAdFree = value
        defaults.set(value, forKey: Self.key)
    }
}
