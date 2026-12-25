import Foundation
import Observation
import StoreKit
import os

@MainActor @Observable
final class Store {
    enum Outcome {
        case purchased, pending, cancelled, failed
        /// 상품 정보를 받지 못해서 결제 창을 띄우지 못했다.
        case unavailable
    }
    enum RestoreOutcome { case restored, nothingFound, cancelled, failed }

    private(set) var product: Product?
    private(set) var isPro: Bool
    private(set) var isWorking = false

    @ObservationIgnored private let defaults: UserDefaults
    /// 로그인 창이 뜰 수 있어서 테스트에서는 바꿔 끼운다.
    @ObservationIgnored private let sync: @Sendable () async throws -> Void
    /// 연결이 끊긴 상황을 테스트할 때 바꿔 끼운다.
    @ObservationIgnored private let fetch: @Sendable () async throws -> Product?
    @ObservationIgnored private var updates: Task<Void, Never>?
    private static let key = "isAdFree"
    private static let log = Logger(subsystem: "com.mooment.app", category: "store")

    init(
        defaults: UserDefaults = .standard,
        sync: @escaping @Sendable () async throws -> Void = { try await AppStore.sync() },
        fetch: @escaping @Sendable () async throws -> Product? = Store.fetchProduct
    ) {
        self.defaults = defaults
        self.sync = sync
        self.fetch = fetch
        // 오프라인으로 켜도 구매한 사람에게 광고가 보이지 않도록 마지막 상태로 시작한다.
        isPro = AppConfig.sellsPro && defaults.bool(forKey: Self.key)
    }

    /// 잠금화면 카메라에서 쓴다. App Store에 물어볼 수 없어서 앱이 넘겨준 값을 그대로 믿는다.
    init(isPro: Bool) {
        defaults = .standard
        sync = {}
        fetch = { nil }
        self.isPro = isPro
    }

    nonisolated static func fetchProduct() async throws -> Product? {
        try await Product.products(for: [AppConfig.removeAdsProductID]).first
    }

    func start() async {
        guard AppConfig.sellsPro else { return }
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
        guard AppConfig.sellsPro, product == nil else { return }
        do {
            product = try await fetch()
            if product == nil { Self.log.error("App Store에 등록된 상품이 없음") }
        } catch {
            Self.log.error("상품 정보를 불러오지 못함: \(error.localizedDescription, privacy: .public)")
        }
    }

    func purchase() async -> Outcome {
        guard !isWorking else { return .cancelled }
        isWorking = true
        defer { isWorking = false }
        await loadProduct()
        guard let product else { return .unavailable }
        do {
            switch try await product.purchase() {
            case .success(.verified(let transaction)):
                await transaction.finish()
                setPro(true)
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

    /// 확인하지 못한 것과 구입 내역이 없는 것을 구분한다. 산 사람에게 내역이 없다고 하면 안 된다.
    func restore() async -> RestoreOutcome {
        guard !isWorking else { return .cancelled }
        isWorking = true
        defer { isWorking = false }
        var outcome = RestoreOutcome.nothingFound
        do {
            try await sync()
        } catch StoreKitError.userCancelled {
            outcome = .cancelled
        } catch {
            outcome = .failed
        }
        await refreshEntitlement()
        return isPro ? .restored : outcome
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
        setPro(owned)
    }

    private func setPro(_ value: Bool) {
        isPro = value
        defaults.set(value, forKey: Self.key)
    }
}
