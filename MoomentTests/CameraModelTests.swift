import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Mooment

@MainActor
struct CameraModelTests {
    let engine = FakeEngine()
    let ads = FakeAds()
    let library = FakeLibrary()
    let settings = AppSettings(defaults: freshDefaults())
    let model: CameraModel

    init() {
        model = CameraModel(
            engine: engine, settings: settings, quota: ShotQuota(defaults: freshDefaults()),
            store: Store(defaults: freshDefaults()), ads: ads, library: library, authorize: { _ in true }
        )
    }

    private func useUpQuota() { while model.quota.consume() {} }

    @Test func savesPhotoAndCountsIt() async {
        await model.capture()
        #expect(await library.saved == [.heic])
        #expect(model.items.count == 1)
        #expect(model.captureCount == 1)
        #expect(model.quota.remaining == AppConfig.freeShotsPerDay - 1)
    }

    @Test func showsPaywallInsteadOfShootingWhenUsedUp() async {
        useUpQuota()
        await model.capture()
        #expect(model.isPaywallPresented)
        #expect(await library.saved.isEmpty)
        #expect(model.captureCount == 0)
    }

    @Test func refundsShotWhenLibraryAccessIsDenied() async {
        await library.fail(with: SaveError.denied)
        await model.capture()
        #expect(model.notice == .photosDenied)
        #expect(model.items.isEmpty)
        #expect(model.quota.remaining == AppConfig.freeShotsPerDay)
    }

    @Test func refundsShotAndTurnsTorchOffWhenCaptureFails() async {
        settings.flash = .on
        engine.failsToGrab = true
        await model.activate()
        await model.capture()
        #expect(engine.torchChanges == [true, false])
        #expect(model.notice == .captureFailed)
        #expect(model.quota.remaining == AppConfig.freeShotsPerDay)
    }

    @Test func rewardsOnlyFinishedAds() async {
        useUpQuota()
        ads.result = .dismissed
        #expect(await model.watchAd() == .closedEarly)
        #expect(model.quota.remaining == 0)

        ads.result = .earned
        #expect(await model.watchAd() == .rewarded)
        #expect(model.quota.remaining == AppConfig.shotsPerAd)
    }

    @Test func missingAdGivesGraceOnlyOnce() async {
        useUpQuota()
        ads.result = .unavailable
        #expect(await model.watchAd() == .grace)
        #expect(model.quota.remaining == AppConfig.graceShots)
        #expect(await model.watchAd() == .unavailable)
    }

    @Test func preloadsAdOnlyNearTheLimit() async {
        await model.capture()
        #expect(ads.preloads == 0)
        while model.quota.remaining > AppConfig.adPreloadThreshold { _ = model.quota.consume() }
        await model.capture()
        #expect(ads.preloads == 1)
    }

    @Test func mirrorsOnlyFrontCameraWhenAsked() async {
        settings.mirrorsFrontCamera = true
        await model.activate()
        await model.capture()
        #expect(engine.lastOptions?.mirrored == false)
        await model.flipCamera()
        await model.capture()
        #expect(engine.lastOptions?.mirrored == true)
    }
}
