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
    /// 남은 장수가 이 값 이하가 되면 광고를 미리 불러온다.
    static let adPreloadThreshold = 5
    /// 앱 안에서 다시 보려고 남겨 두는 사본의 최대 크기(바이트). 원본은 사진 앱에 있다.
    static let reviewStorageLimit = 300 * 1024 * 1024

    /// App Store Connect에 비소모성 상품으로 등록할 ID.
    static let removeAdsProductID = "com.mooment.app.removeads"

    /// GitHub Pages로 공개하는 `docs` 폴더의 페이지. 주소가 바뀌면 App Store Connect에 적은 주소도 함께 바꾼다.
    static let supportURL = URL(string: "https://hogenny.github.io/mooment/")!
    static let privacyURL = supportURL.appending(path: "privacy/")

    static let rewardedAdUnitID: String = {
        #if DEBUG
        // Google이 제공하는 테스트 광고 단위. 개발 중 실제 광고를 누르면 계정이 정지될 수 있다.
        return "ca-app-pub-3940256099942544/1712485313"
        #else
        #warning("출시 전에 실제 AdMob 보상형 광고 단위 ID로 바꾸세요 (Config/Info.plist의 GADApplicationIdentifier도 함께).")
        return "ca-app-pub-3940256099942544/1712485313"
        #endif
    }()
}
