import Foundation
import Testing
@testable import Mooment

struct AdConfigTests {
    /// 앱 ID와 광고 단위가 다른 계정의 것이면 광고가 나오지 않는다.
    @Test func appAndAdUnitBelongToSameAccount() throws {
        let appID = try #require(Bundle.main.object(forInfoDictionaryKey: "GADApplicationIdentifier") as? String)
        let account = try #require(appID.split(separator: "~").first)
        #expect(AppConfig.liveRewardedAdUnitID.hasPrefix(account + "/"))
        #expect(!AppConfig.testRewardedAdUnitID.hasPrefix(account + "/"))
    }

    @Test func developmentBuildUsesTestAds() {
        #expect(AppConfig.rewardedAdUnitID == AppConfig.testRewardedAdUnitID)
    }
}
