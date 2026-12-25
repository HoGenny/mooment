import AVFoundation
import Testing
@testable import Mooment

struct FormatPickerTests {
    private func format(
        _ width: Int, _ height: Int, _ fps: Double, _ pixel: FormatCandidate.Pixel = .fullRange, binned: Bool = false
    ) -> FormatCandidate {
        FormatCandidate(width: width, height: height, maxFrameRate: fps, pixel: pixel, isBinned: binned)
    }

    @Test func photoUsesLargestSmoothFourThree() {
        let formats = [
            format(1920, 1440, 60), format(4032, 3024, 30), format(4032, 3024, 30, .other),
            format(8064, 6048, 30), format(5712, 4284, 24), format(3840, 2160, 60),
        ]
        #expect(FormatPicker.photo(formats) == 1)
        #expect(FormatPicker.photo([format(1920, 1080, 30)]) == nil)
    }

    @Test func photoPreviewStaysSmooth() {
        let bright = PhotoFrameRates(maxFrameRate: 60)
        #expect(bright.fastest == 60 && bright.slowest == 30)
        let older = PhotoFrameRates(maxFrameRate: 30)
        #expect(older.fastest == 30 && older.slowest == 30)
        // 느린 셔터를 직접 골랐을 때만 그만큼 늦춘다.
        #expect(PhotoFrameRates(maxFrameRate: 60, shutter: 1.0 / 15).slowest == 15)
        #expect(PhotoFrameRates(maxFrameRate: 60, shutter: 1.0 / 500).slowest == 30)
    }

    @Test(arguments: [30.0, 60.0])
    func heatLowersPhotoFrameRate(maxFrameRate: Double) {
        let high = PhotoFrameRates(maxFrameRate: maxFrameRate, heat: .high)
        #expect(high.fastest == 24 && high.slowest == 24)
        let critical = PhotoFrameRates(maxFrameRate: maxFrameRate, heat: .critical)
        #expect(critical.fastest == 15 && critical.slowest == 15)
        // 느린 셔터를 고른 상태에서도 최소가 최대를 넘지 않는다.
        let slow = PhotoFrameRates(maxFrameRate: maxFrameRate, shutter: 1.0 / 15, heat: .high)
        #expect(slow.fastest == 24 && slow.slowest == 15)
    }

    @Test func videoAvoidsSlowMotionAndBinnedFormats() {
        let formats = [
            format(1920, 1080, 240, .videoRange, binned: true), format(1920, 1080, 60, .videoRange),
            format(1920, 1080, 30, .fullRange), format(1920, 1080, 30, .videoRange), format(3840, 2160, 30, .videoRange),
        ]
        #expect(FormatPicker.video(formats, quality: .hd30) == 3)
        #expect(FormatPicker.video(formats, quality: .hd60) == 1)
        #expect(FormatPicker.video(formats, quality: .uhd30) == 4)
        #expect(FormatPicker.video(formats, quality: .uhd60) == nil)
    }

    @Test func unsupportedQualityFallsBack() {
        #expect(FormatPicker.fallback(for: .uhd60, supported: VideoQuality.allCases) == .uhd60)
        #expect(FormatPicker.fallback(for: .uhd60, supported: [.hd30, .hd60, .uhd30]) == .uhd30)
        #expect(FormatPicker.fallback(for: .uhd30, supported: [.hd30]) == .hd30)
        #expect(FormatPicker.fallback(for: .uhd30, supported: []) == nil)
    }

    @Test @MainActor func recordingTimeText() {
        #expect(RecordingTime.text(0) == "00:00:00")
        #expect(RecordingTime.text(3_725) == "01:02:05")
    }
}

@MainActor
struct VideoModeTests {
    let engine = FakeEngine()
    let library = FakeLibrary()
    let settings = AppSettings(defaults: freshDefaults())

    private func makeModel(adFree: Bool = false, microphone: Bool = true) -> CameraModel {
        CameraModel(
            engine: engine, settings: settings, quota: ShotQuota(defaults: freshDefaults()),
            store: Store(isPro: adFree), ads: FakeAds(), library: library, host: FakeHost(),
            reviewFolder: freshFolder(), authorize: { $0 == .audio ? microphone : true }
        )
    }

    @Test func switchingToVideoTurnsOnMicrophoneOnlyThere() async {
        let model = makeModel()
        await model.activate()
        #expect(engine.configurations.last?.recordsAudio == false)
        await model.setMode(.video)
        #expect(engine.configurations.last?.mode == .video)
        #expect(engine.configurations.last?.recordsAudio == true)
        #expect(model.previewAspect == .sixteenNine)
    }

    @Test func recordsSilentlyWhenMicrophoneIsDenied() async {
        let model = makeModel(microphone: false)
        await model.activate()
        await model.setMode(.video)
        #expect(engine.configurations.last?.recordsAudio == false)
        #expect(!model.isRecordingAudio)
        await model.toggleAudio()
        #expect(model.notice == .microphoneDenied)
    }

    @Test func freeVideoCountsAsOneShotAndIsLimited() async {
        let model = makeModel()
        await model.activate()
        await model.setMode(.video)
        await model.record()
        #expect(engine.lastRecording?.maxDuration == AppConfig.freeVideoSeconds)
        #expect(await library.savedVideos.count == 1)
        #expect(model.items.first?.isVideo == true)
        #expect(model.quota.remaining == AppConfig.freeShotsPerDay - 1)
        #expect(!model.isRecording)
        #expect(!model.isPaywallPresented)
    }

    @Test func reachingLimitSavesVideoThenExplainsWhy() async {
        engine.recordingResult = .success(true)
        let model = makeModel()
        await model.activate()
        await model.setMode(.video)
        await model.record()
        #expect(await library.savedVideos.count == 1)
        if AppConfig.sellsPro {
            #expect(model.isPaywallPresented && model.paywallReason == .videoLimit)
        } else {
            #expect(!model.isPaywallPresented && model.notice == .videoLimitReached)
        }
    }

    /// 다른 창 위에 띄운 알림창은 iOS가 버린다. 버려진 채로 남으면 음량 버튼으로도 찍을 수 없다.
    @Test func noticeWaitsUntilTheScreenOverTheCameraCloses() async {
        engine.recordingResult = .failure(CameraError.recordingFailed)
        let screens: [ReferenceWritableKeyPath<CameraModel, Bool>] = [\.isReviewPresented, \.isSettingsPresented, \.isPaywallPresented]
        for screen in screens {
            let model = makeModel()
            await model.activate()
            await model.setMode(.video)
            model[keyPath: screen] = true
            await model.record()
            #expect(model.notice == nil)
            model[keyPath: screen] = false
            model.showHeldNotice()
            #expect(model.notice == .recordingFailed)
            // 한 번만 보여 준다.
            model.notice = nil
            model.showHeldNotice()
            #expect(model.notice == nil)
        }
    }

    @Test func adFreeVideoHasNoLimit() async {
        let model = makeModel(adFree: true)
        await model.activate()
        await model.setMode(.video)
        await model.record()
        #expect(engine.lastRecording != nil)
        #expect(engine.lastRecording?.maxDuration == nil)
        #expect(model.quota.remaining == AppConfig.freeShotsPerDay)
    }

    @Test func failedRecordingIsRefundedAndLightTurnsOff() async {
        engine.recordingResult = .failure(CameraError.recordingFailed)
        let model = makeModel()
        await model.activate()
        await model.setMode(.video)
        model.toggleVideoLight()
        await model.record()
        #expect(engine.torchChanges == [true, false])
        #expect(model.notice == .recordingFailed)
        #expect(model.items.isEmpty)
        #expect(model.quota.remaining == AppConfig.freeShotsPerDay)
    }

    @Test func appliesTheChosenQuality() async {
        let model = makeModel()
        await model.activate()
        await model.setMode(.video)
        #expect(model.lens?.activeQuality == .hd30)
        await model.setVideoQuality(.uhd30)
        #expect(model.lens?.activeQuality == .uhd30)
        await model.setVideoQuality(.hd30)
        #expect(model.lens?.activeQuality == .hd30)
    }
}

#if targetEnvironment(simulator)
@MainActor
struct SimulatedLensTests {
    @Test(arguments: [true, false])
    func matchesTheNumberOfRearLenses(hasSingleLens: Bool) async throws {
        let engine = SimulatedCameraEngine(hasSingleLens: hasSingleLens)
        let info = try await engine.start(
            CameraConfiguration(position: .back, mode: .photo, quality: .hd30, recordsAudio: false)
        )
        #expect(info.zoomStops == (hasSingleLens ? [1, 2] : [0.5, 1, 2, 4, 8]))
        #expect(info.lenses.isEmpty == hasSingleLens)
        #expect(info.apertureStops.isEmpty == hasSingleLens)
        engine.stop()
    }
}

@MainActor
struct SimulatedRecordingTests {
    @Test func stopsOnRequestAndWritesPlayableMovie() async throws {
        let engine = SimulatedCameraEngine()
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).mov")
        Task { try? await Task.sleep(for: .milliseconds(400)); engine.stopRecording() }
        let clip = try await engine.record(RecordingOptions(url: url, mirrored: false, prefersCompatibility: false, maxDuration: 5))
        #expect(!clip.reachedLimit)
        let duration = try await AVURLAsset(url: url).load(.duration).seconds
        #expect(duration > 0.2 && duration < 2)
    }
}
#endif
