import Foundation
import GoogleMobileAds
import os

enum AdResult: Sendable {
    /// 끝까지 봤다.
    case earned
    /// 중간에 닫았다.
    case dismissed
    /// 불러오거나 띄우지 못했다.
    case unavailable
}

@MainActor
protocol RewardedAds: AnyObject {
    func preload()
    func show() async -> AdResult
}

@MainActor
final class GoogleRewardedAds: NSObject, RewardedAds {
    private static let log = Logger(subsystem: "com.mooment.app", category: "ads")

    private var ad: RewardedAd?
    private var loadedAt = Date.distantPast
    private var loading: Task<Void, Never>?
    private var hasStarted = false
    private var hasEarned = false
    private var completion: CheckedContinuation<AdResult, Never>?

    func preload() {
        guard !hasFreshAd, loading == nil else { return }
        startSDK()
        loading = Task {
            do {
                ad = try await RewardedAd.load(with: AppConfig.rewardedAdUnitID, request: Request())
                ad?.fullScreenContentDelegate = self
            } catch {
                ad = nil
                Self.log.error("광고를 불러오지 못함: \(error.localizedDescription, privacy: .public)")
            }
            loadedAt = .now
            loading = nil
        }
    }

    func show() async -> AdResult {
        guard completion == nil else { return .unavailable }
        if !hasFreshAd {
            ad = nil
            preload()
            // 느린 통신에서 화면이 묶이지 않게 10초까지만 기다린다. 늦게 온 광고는 다음에 쓴다.
            for _ in 0..<100 where loading != nil { try? await Task.sleep(for: .milliseconds(100)) }
        }
        guard let ad else { return .unavailable }
        hasEarned = false
        return await withCheckedContinuation { continuation in
            completion = continuation
            ad.present(from: nil) { [weak self] in self?.hasEarned = true }
        }
    }

    /// AdMob 광고는 한 시간이 지나면 만료된다.
    private var hasFreshAd: Bool { ad != nil && Date.now.timeIntervalSince(loadedAt) < 55 * 60 }

    private func startSDK() {
        guard !hasStarted else { return }
        hasStarted = true
        // 조용한 곳에서 쓰는 앱이라 광고도 소리 없이 재생한다.
        MobileAds.shared.isApplicationMuted = true
        // 추적 권한을 묻지 않으므로 맞춤 광고도 요청하지 않는다. 켜려면 권한 요청과 개인정보 처리방침을 함께 바꾼다.
        MobileAds.shared.requestConfiguration.publisherPrivacyPersonalizationState = .disabled
        MobileAds.shared.start()
    }

    private func finish(_ result: AdResult) {
        ad = nil
        completion?.resume(returning: result)
        completion = nil
    }
}

extension GoogleRewardedAds: FullScreenContentDelegate {
    func adDidDismissFullScreenContent(_ ad: any FullScreenPresentingAd) {
        finish(hasEarned ? .earned : .dismissed)
    }

    func ad(_ ad: any FullScreenPresentingAd, didFailToPresentFullScreenContentWithError error: any Error) {
        finish(.unavailable)
    }
}
