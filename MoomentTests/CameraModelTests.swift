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
            store: Store(defaults: freshDefaults()), ads: ads, library: library, host: FakeHost(), authorize: { _ in true }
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

    @Test(arguments: [CaptureMode.photo, .video])
    func asksForLibraryAccessBeforeShooting(mode: CaptureMode) async {
        await library.set(.denied)
        await model.activate()
        await model.setMode(mode)
        model.pressShutter()
        #expect(await waitUntil { model.notice == .photosDenied })
        #expect(model.captureCount == 0)
        #expect(engine.lastRecording == nil)
        #expect(model.quota.remaining == AppConfig.freeShotsPerDay)
    }

    @Test func doublePressDuringPermissionCheckShootsOnce() async {
        await model.activate()
        model.pressShutter()
        model.pressShutter()
        #expect(await waitUntil { await library.saved.count == 1 })
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.captureCount == 1)
    }

    /// 권한 창에서 허용을 누르는 순간에 찍히면 안 된다.
    @Test(arguments: [CaptureMode.photo, .video])
    func allowingLibraryAccessDoesNotShoot(mode: CaptureMode) async {
        await library.set(.justGranted)
        await model.activate()
        await model.setMode(mode)
        model.pressShutter()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.captureCount == 0)
        #expect(engine.lastRecording == nil)
        #expect(model.notice == nil)

        await library.set(.granted)
        model.pressShutter()
        #expect(await waitUntil { model.items.count == 1 })
    }

    @Test func coveringTheCameraDropsAShotBeingPrepared() async {
        await model.activate()
        await library.hold()
        model.pressShutter()
        #expect(await waitUntil { await library.isWaiting })
        await model.setMode(.video)
        #expect(model.mode == .photo)
        model.cancelPendingShots()
        await library.release()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(model.captureCount == 0)
        #expect(model.quota.remaining == AppConfig.freeShotsPerDay)

        model.pressShutter()
        #expect(await waitUntil { model.captureCount == 1 })
    }

    /// 사진 앱에 저장하지 못했으면 앱에 있는 것이 전부다.
    @Test func keepsTheOnlyCopyWhenSavingFails() async throws {
        let model = CameraModel(
            engine: engine, settings: settings, quota: ShotQuota(defaults: freshDefaults()),
            store: Store(defaults: freshDefaults()), ads: ads, library: library, host: FakeHost(),
            reviewStorageLimit: 1, reviewFolder: .temporaryDirectory.appending(path: UUID().uuidString),
            authorize: { _ in true }
        )
        await library.fail(with: CocoaError(.fileWriteOutOfSpace))
        await model.capture()
        let unsaved = try #require(model.items.first)
        #expect(!unsaved.isSaved)
        #expect(model.notice == .keptUnsaved)
        #expect(model.quota.remaining == AppConfig.freeShotsPerDay)

        // 오래된 사본을 정리할 때도 남는다.
        await library.fail(with: nil)
        await model.capture()
        await model.capture()
        #expect(model.items.map(\.isSaved) == [true, false])
        #expect(FileManager.default.fileExists(atPath: unsaved.url.path))

        // 저장 공간을 비우고 앱으로 돌아온 경우.
        await model.activate()
        #expect(await waitUntil { model.items.allSatisfy(\.isSaved) })
        #expect(await library.saved.count == 3)
    }

    enum Cover: CaseIterable { case review, paywall, alert, interruption, failure }

    /// 다른 화면이 카메라를 가린 동안 찍히면 안 된다.
    @Test(arguments: Cover.allCases)
    func timerStopsWhenTheCameraIsCovered(by cover: Cover) async {
        settings.timer = .three
        await model.activate()
        model.pressShutter()
        #expect(await waitUntil { model.countdown == 3 })
        switch cover {
        case .review: model.pausePreview()
        case .paywall: model.presentPaywall(.quota)
        case .alert: model.notice = .keptUnsaved
        case .interruption: engine.sink.yield(.interrupted)
        case .failure: engine.sink.yield(.failed)
        }
        #expect(await waitUntil { model.countdown == nil })
        try? await Task.sleep(for: .milliseconds(1200))
        #expect(model.countdown == nil)
        #expect(model.captureCount == 0)
    }

    @Test func lightStaysOnUntilTheLastOfRapidShots() async {
        settings.flash = .on
        await model.activate()
        async let first: Void = model.capture()
        async let second: Void = model.capture()
        _ = await (first, second)
        #expect(engine.torchChanges == [true, true, false])
        #expect(model.captureCount == 2)
    }

    /// 조명이 막 꺼진 뒤에 잰 밝기는 조명을 켠 채 잰 값이다.
    @Test func autoFlashStaysOnRightAfterALitShot() async {
        settings.flash = .auto
        engine.isDark = true
        await model.activate()
        let first = Task { await model.capture() }
        #expect(await waitUntil { engine.torchChanges == [true, false] })
        engine.isDark = false
        await model.capture()
        await first.value
        #expect(engine.torchChanges == [true, false, true, false])
    }

    @Test func recoversLensAfterTheCameraFailedToStart() async {
        await model.activate()
        model.setZoom(5)
        engine.failsToStart = true
        await model.flipCamera()
        #expect(model.status == .unavailable)
        #expect(model.lens == nil)
        engine.failsToStart = false
        engine.sink.yield(.resumed)
        #expect(await waitUntil { model.status == .running })
        #expect(model.lens?.position == .front)
        #expect(model.zoom == 1)
    }

    @Test func cameraStaysOffBehindReview() async {
        await model.activate()
        model.pausePreview()
        model.deactivate()
        await model.activate()
        #expect(!engine.isRunning)
        await model.resumePreview()
        #expect(engine.isRunning)
    }

    @Test func cameraCanBeSwitchedWhileThePhotoIsStillSaving() async {
        await model.activate()
        await library.hold()
        let shot = Task { await model.capture() }
        #expect(await waitUntil { await library.isWaiting })
        await model.flipCamera()
        #expect(engine.configurations.last?.position == .front)
        await library.release()
        await shot.value
        #expect(model.items.first?.isSaved == true)
    }

    @Test func modeCanBeChangedWhileInterrupted() async {
        engine.isInterrupted = true
        await model.activate()
        #expect(model.status == .interrupted)
        await model.setMode(.video)
        #expect(engine.configurations.last?.mode == .video)
        engine.sink.yield(.resumed)
        #expect(await waitUntil { model.status == .running })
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
            store: Store(defaults: freshDefaults()), ads: ads, library: library, host: FakeHost(),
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
