import Foundation

/// 출시 전후로 바꿀 만한 값은 모두 여기에 모아 둔다.
enum AppConfig {
    /// 하루에 광고 없이 찍을 수 있는 장수.
    static let freeShotsPerDay = 20
    /// 무료로 녹화할 수 있는 영상 하나의 길이(초). 영상 하나는 한 장으로 센다.
    static let freeVideoSeconds: TimeInterval = 60
    /// 광고를 한 번 끝까지 보면 추가되는 장수.
    static let shotsPerAd = 20
    /// 광고를 불러오지 못할 때 하루 한 번 주는 장수. 급한 순간에 앱이 막히지 않게 한다.
    static let graceShots = 20
    /// 남은 장수가 이 값 이하가 되면 강조색으로 알린다.
    static let lowQuotaThreshold = 5
    /// 앱 안에서 다시 보려고 남겨 두는 사본의 최대 크기(바이트). 원본은 사진 앱에 있다.
    static let reviewStorageLimit = 300 * 1024 * 1024

    /// 구입 기능(무먼트 Pro)을 넣은 앱인지. `Config/Features.xcconfig`에서 켜고 끈다.
    static let sellsPro: Bool = {
        #if SELLS_PRO
        true
        #else
        false
        #endif
    }()

    /// App Store Connect에 비소모성 상품으로 등록할 ID.
    static let removeAdsProductID = "com.mooment.app.removeads"

    /// GitHub Pages로 공개하는 `docs` 폴더의 페이지. 주소가 바뀌면 App Store Connect에 적은 주소도 함께 바꾼다.
    static let supportURL = supportURL(language: Bundle.main.preferredLocalizations.first)

    /// 한국어 페이지는 맨 위에, 다른 언어는 언어 코드 폴더에 있다.
    static func supportURL(language: String?) -> URL {
        let root = URL(string: "https://hogenny.github.io/mooment/")!
        return language == "ja" ? root.appending(path: "ja/") : root
    }

    static let privacyURL = supportURL.appending(path: "privacy/")

    /// 일본 특정상거래법에 따른 판매자 표기. 일본어로 쓰거나 일본에서 쓰는 사람에게 보여 준다.
    /// 파는 것이 없으면 보여 주지 않는다.
    static let sellerInfoURL = sellsPro ? sellerInfoURL(
        language: Bundle.main.preferredLocalizations.first, region: Locale.current.region?.identifier
    ) : nil

    static func sellerInfoURL(language: String?, region: String?) -> URL? {
        language == "ja" || region == "JP" ? supportURL(language: "ja").appending(path: "tokushoho/") : nil
    }

    /// AdMob에 등록한 보상형 광고 단위. 앱 ID는 Config/Info.plist의 GADApplicationIdentifier에 있다.
    static let liveRewardedAdUnitID = "ca-app-pub-6095148725236243/8429984198"
    /// Google이 누구나 쓰도록 공개한 테스트 광고 단위.
    static let testRewardedAdUnitID = "ca-app-pub-3940256099942544/1712485313"

    /// 개발하면서 실제 광고를 보거나 누르면 계정이 정지될 수 있어서, 직접 설치한 앱에서는 테스트 광고만 쓴다.
    static let rewardedAdUnitID: String = {
        #if DEBUG
        return testRewardedAdUnitID
        #else
        return isInstalledFromXcode ? testRewardedAdUnitID : liveRewardedAdUnitID
        #endif
    }()

    /// 개발용으로 서명해 기기에 직접 넣은 앱에만 이 파일이 있다. App Store와 TestFlight에서 받은 앱에는 없다.
    private static var isInstalledFromXcode: Bool {
        Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") != nil
    }
}
