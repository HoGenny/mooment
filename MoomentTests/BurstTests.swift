import Foundation
import Testing
@testable import Mooment

@MainActor
struct BurstTests {
    let engine = FakeEngine()
    let library = FakeLibrary()
    let settings = AppSettings(defaults: freshDefaults())

    private func makeModel(isPro: Bool = true) -> CameraModel {
        CameraModel(
            engine: engine, settings: settings, quota: ShotQuota(defaults: freshDefaults()),
            store: Store(isPro: isPro), ads: FakeAds(), library: library, host: FakeHost(),
            reviewFolder: .temporaryDirectory.appending(path: UUID().uuidString), authorize: { _ in true }
        )
    }

    @Test func holdingShootsUntilReleased() async {
        let model = makeModel()
        await model.activate()
        model.holdShutter()
        #expect(await waitUntil { model.burstCount == 3 })
        model.releaseShutter()
        #expect(model.burstCount == nil)
        #expect(await waitUntil { await library.saved.count == model.captureCount })
        let count = model.captureCount
        try? await Task.sleep(for: .milliseconds(500))
        #expect(model.captureCount == count, "손을 뗀 뒤에는 더 찍히지 않아야 한다")
        #expect(count < 6)
    }

    @Test func shortPressTakesOnePhoto() async {
        let model = makeModel()
        await model.activate()
        model.holdShutter()
        model.releaseShutter()
        #expect(await waitUntil { await library.saved.count == 1 })
        try? await Task.sleep(for: .milliseconds(500))
        #expect(model.captureCount == 1)
        #expect(model.burstCount == nil)
    }

    /// 누르다가 손가락이 셔터를 벗어나면 찍지 않는다.
    @Test func slidingOffTheShutterTakesNothing() async {
        let model = makeModel()
        await model.activate()
        model.holdShutter()
        model.endHold()
        try? await Task.sleep(for: .milliseconds(500))
        #expect(model.captureCount == 0)
    }

    /// 카메라를 바꾸자마자 셔터를 누르고 있어도 준비되는 대로 찍힌다.
    @Test func waitsForTheCameraToBeReady() async {
        let model = makeModel()
        await model.activate()
        engine.startDelay = .milliseconds(900)
        let flip = Task { await model.flipCamera() }
        #expect(await waitUntil { model.isReconfiguring })
        model.holdShutter()
        try? await Task.sleep(for: .milliseconds(550))
        #expect(model.captureCount == 0)
        await flip.value
        #expect(await waitUntil { model.burstCount == 1 })
        model.releaseShutter()
    }

    /// 한 장도 찍히기 전에 손을 떼면 보통 때처럼 한 장을 찍는다.
    @Test func releasingBeforeTheFirstShotTakesOne() async {
        let model = makeModel()
        await model.activate()
        engine.startDelay = .milliseconds(600)
        let flip = Task { await model.flipCamera() }
        #expect(await waitUntil { model.isReconfiguring })
        model.holdShutter()
        await flip.value
        model.releaseShutter()
        #expect(await waitUntil { await library.saved.count == 1 })
        #expect(model.captureCount == 1)
    }

    /// 화면의 셔터를 누르고 있는 동안 음량 버튼이 눌려도 먼저 누른 쪽만 따른다.
    @Test func otherButtonDoesNotInterruptABurst() async {
        let model = makeModel()
        await model.activate()
        model.holdShutter(with: .touch)
        #expect(await waitUntil { model.burstCount == 1 })
        model.holdShutter(with: .button)
        model.releaseShutter(with: .button)
        #expect(await waitUntil { model.burstCount ?? 0 >= 2 })
        model.releaseShutter(with: .touch)
        #expect(model.burstCount == nil)
        #expect(await waitUntil { await library.saved.count == model.captureCount })
        let count = model.captureCount
        try? await Task.sleep(for: .milliseconds(400))
        #expect(model.captureCount == count)
    }

    /// 겹쳐 누른 버튼을 연속 촬영이 끝난 뒤에 떼도 한 장이 더 찍히지 않는다.
    @Test(arguments: [CameraModel.ShutterInput.touch, .button])
    func otherButtonReleasedLaterTakesNothing(first: CameraModel.ShutterInput) async {
        let second: CameraModel.ShutterInput = first == .touch ? .button : .touch
        let model = makeModel()
        await model.activate()
        model.holdShutter(with: first)
        #expect(await waitUntil { model.burstCount == 1 })
        model.holdShutter(with: second)
        model.releaseShutter(with: first)
        #expect(await waitUntil { await library.saved.count == model.captureCount })
        let count = model.captureCount
        // 화면의 셔터는 떼었다는 신호와 눌렀다는 신호가 함께 온다.
        model.endHold(with: second)
        model.releaseShutter(with: second)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(model.captureCount == count)

        // 다시 누르면 평소처럼 찍힌다. 아주 빠르게 누르면 누르기 시작했다는 신호 없이 온다.
        model.releaseShutter(with: second)
        #expect(await waitUntil { model.captureCount == count + 1 })
    }

    /// 연속 촬영이 되기 전에 다른 버튼을 눌러도 하던 것을 이어 간다.
    @Test func otherButtonBeforeTheBurstIsIgnored() async {
        let model = makeModel()
        await model.activate()
        model.holdShutter(with: .touch)
        model.holdShutter(with: .button)
        model.releaseShutter(with: .button)
        #expect(await waitUntil { model.burstCount == 1 })
        model.releaseShutter(with: .touch)
        #expect(model.burstCount == nil)
    }

    /// 누르고 있는 동안 타이머를 켜면 연속으로 찍지 않는다.
    @Test func turningOnTheTimerWhileHoldingPreventsTheBurst() async {
        let model = makeModel()
        await model.activate()
        model.holdShutter()
        settings.timer = .three
        try? await Task.sleep(for: .milliseconds(650))
        #expect(model.burstCount == nil)
        #expect(model.captureCount == 0)
        model.endHold()
    }

    /// 카메라가 가려져 손을 뗐다는 신호가 오지 않아도 다음 촬영을 막지 않는다.
    @Test func lostReleaseDoesNotBlockTheOtherButton() async {
        let model = makeModel()
        await model.activate()
        model.holdShutter(with: .button)
        model.cancelPendingShots()
        model.holdShutter(with: .touch)
        model.releaseShutter(with: .touch)
        #expect(await waitUntil { await library.saved.count == 1 })
    }

    /// 연속 촬영 뒤에 VoiceOver로 누르면 `holdShutter()` 없이 바로 온다.
    @Test func nextPressWorksAfterABurst() async {
        let model = makeModel()
        await model.activate()
        model.holdShutter()
        #expect(await waitUntil { model.burstCount == 1 })
        model.releaseShutter()
        #expect(await waitUntil { await library.saved.count == model.captureCount })
        let count = model.captureCount
        model.releaseShutter()
        #expect(await waitUntil { model.captureCount == count + 1 })
    }

    /// 셔터를 천천히 누르는 사람도 있다. 찍으려던 순간에 구입 창이 뜨면 안 된다.
    @Test func holdingWithoutProTakesOnePhotoOnRelease() async {
        let model = makeModel(isPro: false)
        await model.activate()
        model.holdShutter()
        try? await Task.sleep(for: .milliseconds(600))
        #expect(model.captureCount == 0)
        #expect(!model.isPaywallPresented)
        model.releaseShutter()
        #expect(await waitUntil { await library.saved.count == 1 })
        #expect(model.captureCount == 1)
    }

    @Test func holdingWithTheTimerStartsTheTimer() async {
        settings.timer = .three
        let model = makeModel()
        await model.activate()
        model.holdShutter()
        try? await Task.sleep(for: .milliseconds(600))
        #expect(model.burstCount == nil)
        model.releaseShutter()
        #expect(await waitUntil { model.countdown == 3 })
        model.pressShutter()
        #expect(model.countdown == nil)
    }

    enum Cover: CaseIterable { case review, alert, interruption, background }

    @Test(arguments: Cover.allCases)
    func stopsWhenTheCameraIsCovered(by cover: Cover) async {
        let model = makeModel()
        await model.activate()
        model.holdShutter()
        #expect(await waitUntil { model.burstCount == 1 })
        switch cover {
        case .review: model.pausePreview()
        case .alert: model.notice = .keptUnsaved
        case .interruption: engine.sink.yield(.interrupted)
        case .background: model.deactivate()
        }
        #expect(await waitUntil { model.burstCount == nil })
        let count = model.captureCount
        try? await Task.sleep(for: .milliseconds(500))
        #expect(model.captureCount == count)
    }

    /// 사진 앱이 느리면 기다린다. 큰 사진이 메모리에 쌓이면 앱이 종료된다.
    @Test func waitsWhenSavingFallsBehind() async {
        let model = makeModel()
        await model.activate()
        model.holdShutter()
        #expect(await waitUntil { model.burstCount == 1 })
        await library.hold()
        try? await Task.sleep(for: .milliseconds(1800))
        #expect(model.captureCount <= 6)
        await library.release()
        model.releaseShutter()
        #expect(await waitUntil { await library.saved.count == model.captureCount })
    }

    @Test func doesNotUseTheLight() async {
        settings.flash = .on
        let model = makeModel()
        await model.activate()
        model.holdShutter()
        #expect(await waitUntil { model.burstCount == 2 })
        model.releaseShutter()
        #expect(engine.torchChanges.isEmpty)
    }

    /// 셔터를 누르고 있어도 비디오에서는 녹화 버튼일 뿐이다.
    @Test func holdingInVideoModeRecordsOnRelease() async {
        let model = makeModel()
        await model.activate()
        await model.setMode(.video)
        model.holdShutter()
        try? await Task.sleep(for: .milliseconds(500))
        #expect(model.burstCount == nil)
        model.releaseShutter()
        #expect(await waitUntil { await library.savedVideos.count == 1 })
    }
}
