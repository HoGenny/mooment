import Foundation
import Testing
@testable import Mooment

/// `Config/Features.xcconfig`의 스위치 하나로 구입과 관련된 것이 함께 켜지고 꺼지는지 본다.
@MainActor
struct PurchaseSwitchTests {
    /// 잠금화면에서 바로 찍기는 Pro 기능이라, 팔지 않을 때는 확장이 앱에 들어 있으면 안 된다.
    @Test func lockScreenExtensionFollowsTheSwitch() {
        let capture = Bundle.main.bundleURL.appending(path: "Extensions/MoomentCapture.appex")
        #expect(FileManager.default.fileExists(atPath: capture.path) == AppConfig.sellsPro)
        // "카메라 열기" 버튼은 언제나 있다.
        let widgets = Bundle.main.bundleURL.appending(path: "PlugIns/MoomentWidgets.appex")
        #expect(FileManager.default.fileExists(atPath: widgets.path))
    }

    @Test(.enabled(if: !AppConfig.sellsPro)) func nothingIsSoldWhenTurnedOff() async {
        let defaults = freshDefaults()
        defaults.set(true, forKey: "isAdFree")
        let store = Store(defaults: defaults, fetch: { Issue.record("App Store에 물어보면 안 된다"); return nil })
        #expect(!store.isPro)
        await store.start()
        await store.loadProduct()
        #expect(!store.isPro && store.product == nil)
        // 다시 켰을 때 산 사람을 알아볼 수 있게 남겨 둔다.
        #expect(defaults.bool(forKey: "isAdFree"))
        #expect(AppConfig.sellerInfoURL == nil)
    }
}
