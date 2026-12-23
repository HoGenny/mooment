import Foundation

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
