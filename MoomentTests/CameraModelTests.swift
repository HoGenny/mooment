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

    @Test func keepsNewestCopiesWithinLimit() {
        #expect(CameraModel.keptCount([], limit: 10) == 0)
        #expect(CameraModel.keptCount([4, 4, 2], limit: 10) == 3)
        #expect(CameraModel.keptCount([4, 4, 4, 1], limit: 10) == 2)
        // 하나가 한도보다 커도 방금 찍은 것은 볼 수 있어야 한다.
        #expect(CameraModel.keptCount([50, 1], limit: 10) == 1)
    }

    @Test func deletesOldCopiesButNotWhileReviewing() async throws {
        let model = CameraModel(
            engine: engine, settings: settings, quota: ShotQuota(defaults: freshDefaults()),
            store: Store(defaults: freshDefaults()), ads: ads, library: library,
            reviewStorageLimit: 1, reviewFolder: .temporaryDirectory.appending(path: UUID().uuidString),
            authorize: { _ in true }
        )
        await model.capture()
        let first = try #require(model.items.first)
        model.pausePreview()
        await model.capture()
        #expect(model.items.count == 2)
        #expect(FileManager.default.fileExists(atPath: first.url.path))

        await model.resumePreview()
        #expect(model.items.count == 1)
        #expect(model.items.first != first)
        #expect(!FileManager.default.fileExists(atPath: first.url.path))
        // 사진 앱에 저장한 원본은 그대로다.
        #expect(await library.saved.count == 2)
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
