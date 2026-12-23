import AVFoundation
import Observation
import SwiftUI

struct CapturedItem: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let thumbnail: UIImage
    var isVideo = false
    /// 다시 보기용 사본의 크기.
    var bytes = 0
    /// 사진 앱에 저장하지 못한 것은 여기 있는 파일이 전부라서, 공유로 꺼낼 수 있게 지우지 않는다.
    var isSaved = true
}

/// 초점 표시. `point`는 뷰파인더 안의 위치.
struct FocusMark: Equatable {
    let id = UUID()
    let point: CGPoint
    let isLocked: Bool
    var bias: Float = 0
}

@MainActor @Observable
final class CameraModel {
    enum Status { case starting, running, unauthorized, interrupted, unavailable }

    enum Notice: Identifiable {
        case photosDenied, saveFailed, keptUnsaved, captureFailed, recordingFailed, microphoneDenied
        var id: Self { self }
    }

    enum PaywallReason { case quota, videoLimit }

    private(set) var status = Status.starting
    private(set) var mode = CaptureMode.photo
    private(set) var lens: LensInfo?
    private(set) var zoom: CGFloat = 1
    private(set) var macro = MacroState.unavailable
    /// 직접 정한 노출, 초점 등. 타이머처럼 앱을 다시 켜면 자동으로 돌아간다.
    private(set) var controls = ManualControls()
    private(set) var focus: FocusMark?
    private(set) var countdown: Int?
    private(set) var isRecording = false
    /// 녹화가 실제로 시작된 시각. 화면의 녹화 시간이 이 값을 따라간다.
    private(set) var recordingStartedAt: Date?
    private(set) var isVideoLightOn = false
    /// 모드나 렌즈를 바꾸는 동안 미리보기를 흐리게 덮는다.
    private(set) var isReconfiguring = false
    /// 사진을 한 장 찍을 때마다 늘어난다. 화면 깜빡임과 "촬영됨" 표시가 이 값을 따라간다.
    private(set) var captureCount = 0
    private(set) var isScreenFlashing = false
    private(set) var iconRotation = 0.0
    /// 이번에 앱을 켜고 찍은 것. 최신이 앞에 오고, 사본이 너무 커지면 오래된 것부터 빠진다.
    private(set) var items: [CapturedItem] = []
    private(set) var isShowingAd = false
    private(set) var paywallReason = PaywallReason.quota
    var isPaywallPresented = false
    /// 알림창도 카메라를 가리므로 타이머를 멈춘다.
    var notice: Notice? { didSet { if notice != nil { cancelCountdown() } } }

    let settings: AppSettings
    let quota: ShotQuota
    let store: Store

    @ObservationIgnored private let engine: any CameraEngine
    @ObservationIgnored private let ads: any RewardedAds
    @ObservationIgnored private let library: any PhotoSaving
    @ObservationIgnored private let authorize: @MainActor (AVMediaType) async -> Bool
    @ObservationIgnored private var position = CameraPosition.back
    @ObservationIgnored private var canUseMicrophone = false
    @ObservationIgnored private var isActive = false
    /// 찍어서 저장까지 끝나지 않은 것.
    @ObservationIgnored private var inFlight = 0
    /// 카메라에서 프레임을 기다리는 중인 것. 이때만 카메라를 바꿀 수 없다.
    @ObservationIgnored private var grabbing = 0
    /// 조명을 켜고 찍는 중인 것. 연달아 찍을 때 먼저 끝난 쪽이 조명을 끄지 않게 센다.
    @ObservationIgnored private var litCaptures = 0
    @ObservationIgnored private var lastLitAt: ContinuousClock.Instant?
    @ObservationIgnored private var isRetryingToSave = false
    /// 사진 앱 권한을 확인하는 중. 그동안 셔터를 또 눌러도 한 번만 찍는다.
    @ObservationIgnored private var isPreparing = false
    @ObservationIgnored private var isReviewing = false
    @ObservationIgnored private let reviewStorageLimit: Int
    @ObservationIgnored private let reviewFolder: URL
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private static let maxInFlight = 4

    init(
        engine: any CameraEngine, settings: AppSettings, quota: ShotQuota,
        store: Store, ads: any RewardedAds, library: any PhotoSaving,
        reviewStorageLimit: Int = AppConfig.reviewStorageLimit,
        reviewFolder: URL = .temporaryDirectory.appending(path: "Captures"),
        authorize: @escaping @MainActor (AVMediaType) async -> Bool = CameraModel.systemAuthorization
    ) {
        self.engine = engine
        self.settings = settings
        self.quota = quota
        self.store = store
        self.ads = ads
        self.library = library
        self.reviewStorageLimit = reviewStorageLimit
        self.reviewFolder = reviewFolder
        self.authorize = authorize
        try? FileManager.default.removeItem(at: reviewFolder)
        eventTask = Task { [weak self, events = engine.events] in
            for await event in events { self?.handle(event) }
        }
    }

    deinit { eventTask?.cancel() }

    static func systemAuthorization(for media: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: media) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: media)
        default: false
        }
    }

    var preview: PreviewSource { engine.preview }
    var canShoot: Bool { store.isAdFree || quota.remaining > 0 }
    var isRecordingAudio: Bool { settings.recordsAudio && canUseMicrophone }
    /// 비디오는 언제나 16:9로 보여 준다.
    var previewAspect: PhotoAspect { mode == .video ? .sixteenNine : settings.aspect }

    // MARK: 세션

    func activate() async {
        isActive = true
        quota.refresh()
        guard await authorize(.video) else {
            status = .unauthorized
            return
        }
        Task { await retryUnsaved() }
        // 광고나 찍은 사진을 보다가 다른 앱에 다녀온 경우. 그 화면이 닫히면 resumePreview()가 카메라를 켠다.
        guard !isShowingAd, !isReviewing else { return }
        await startEngine()
        preloadAdIfNeeded()
    }

    func deactivate() {
        isActive = false
        cancelCountdown()
        extendBackgroundTimeIfBusy()
        engine.stop()
    }

    /// 찍은 사진을 보는 동안에는 카메라를 끈다.
    func pausePreview() {
        isReviewing = true
        cancelCountdown()
        engine.stop()
    }

    func resumePreview() async {
        isReviewing = false
        trimItems()
        if isActive, status != .unauthorized { await startEngine() }
    }

    private func startEngine() async {
        let wanted = CameraConfiguration(
            position: position, mode: mode, quality: settings.videoQuality, recordsAudio: isRecordingAudio
        )
        do {
            let info = try await engine.start(wanted)
            // 켜지는 사이에 앱이 뒤로 갔으면 다시 끄고, 다른 모드로 바뀌었으면 나중 결과를 따른다.
            guard isActive else { return engine.stop() }
            guard wanted.position == position, wanted.mode == mode else { return }
            if lens?.position != info.position || lens?.mode != info.mode || lens?.activeQuality != info.activeQuality {
                zoom = min(max(1, info.zoomRange.lowerBound), info.zoomRange.upperBound)
                focus = nil
                macro = .unavailable
            }
            lens = info
            status = info.isInterrupted ? .interrupted : .running
        } catch {
            // 다음에 켜질 때 카메라는 1배율부터 시작한다. 배율과 초점도 처음부터 맞추게 렌즈 정보를 버린다.
            lens = nil
            status = .unavailable
        }
    }

    private func reconfigure() async {
        withAnimation(.easeOut(duration: 0.12)) { isReconfiguring = true }
        await startEngine()
        withAnimation(.easeIn(duration: 0.25)) { isReconfiguring = false }
    }

    /// 통화 중에 사진 모드로 돌아가거나, 켜지지 않는 카메라에서 반대쪽으로 바꿀 수 있어야 하므로 멈춘 상태도 받는다.
    private var canReconfigure: Bool {
        [.running, .interrupted, .unavailable].contains(status)
            && !isRecording && !isReconfiguring && !isPreparing && countdown == nil && grabbing == 0
    }

    func flipCamera() async {
        guard canReconfigure else { return }
        position = position == .back ? .front : .back
        setControls { $0 = ManualControls() }
        await reconfigure()
    }

    func setMode(_ next: CaptureMode) async {
        guard next != mode, canReconfigure else { return }
        mode = next
        focus = nil
        setControls { $0 = ManualControls() }
        isVideoLightOn = false
        if next == .video, settings.recordsAudio { canUseMicrophone = await authorize(.audio) }
        await reconfigure()
    }

    func setVideoQuality(_ quality: VideoQuality) async {
        guard canReconfigure else { return }
        settings.videoQuality = quality
        await reconfigure()
    }

    func toggleAudio() async {
        guard canReconfigure else { return }
        if isRecordingAudio {
            settings.recordsAudio = false
        } else {
            canUseMicrophone = await authorize(.audio)
            guard canUseMicrophone else { return notice = .microphoneDenied }
            settings.recordsAudio = true
        }
        await startEngine()
    }

    private func handle(_ event: CameraEvent) {
        switch event {
        case .interrupted:
            cancelCountdown()
            status = .interrupted
        case .resumed:
            guard isActive, !isReviewing, !isShowingAd else { return }
            // 켜기에 실패했다가 카메라가 스스로 살아났으면 렌즈 정보부터 다시 받는다.
            if lens == nil { Task { await startEngine() } } else { status = .running }
        case .failed:
            cancelCountdown()
            status = .unavailable
        case .recordingStarted: if isRecording { recordingStartedAt = .now }
        case .macro(let state): macro = state
        case .zoomChanged(let factor): zoom = factor
        case .exposureChanged(let bias):
            // 카메라에는 이미 적용됐으므로 다시 보내지 않는다.
            controls.exposureBias = bias
            focus?.bias = 0
        case .focusReset: focus = nil
        case .rotated(let degrees): iconRotation = degrees
        }
    }

    // MARK: 조작

    func setZoom(_ factor: CGFloat, animated: Bool = false) {
        guard let range = lens?.zoomRange else { return }
        zoom = min(max(factor, range.lowerBound), range.upperBound)
        engine.setZoom(zoom, animated: animated)
    }

    func toggleMacro() { engine.setMacro(macro != .on) }

    func setControls(_ change: (inout ManualControls) -> Void) {
        var next = controls
        change(&next)
        guard next != controls else { return }
        controls = next
        engine.setControls(next)
    }

    func readings() async -> CameraReadings? { await engine.readings() }
    func histogram() async -> [Float]? { await engine.histogram() }

    func focus(at viewPoint: CGPoint, devicePoint: CGPoint, locked: Bool) {
        // 초점과 노출을 모두 직접 정했으면 짚어도 바뀔 것이 없다.
        guard controls.lensPosition == nil || !controls.locksExposure else { return }
        focus = FocusMark(point: viewPoint, isLocked: locked)
        engine.focus(at: devicePoint, locked: locked)
    }

    func setExposureBias(_ bias: Float) {
        guard let range = lens?.exposureRange, focus != nil else { return }
        let clamped = min(max(bias, range.lowerBound), range.upperBound)
        focus?.bias = clamped
        engine.setExposureBias(clamped)
    }

    /// 비디오 조명은 녹화하는 동안에만 켜진다.
    func toggleVideoLight() {
        guard lens?.hasTorch == true else { return }
        isVideoLightOn.toggle()
        if isRecording { Task { [isVideoLightOn] in await engine.setTorch(isVideoLightOn) } }
    }

    // MARK: 셔터

    func pressShutter() {
        if countdown != nil { return cancelCountdown() }
        if isRecording { return engine.stopRecording() }
        // 화면 전체가 하얗게 빛나는 동안에는 "촬영됨"이 보이지 않으므로 새로 찍지 않는다.
        guard status == .running, !isShowingAd, !isReconfiguring, !isPreparing, !isScreenFlashing,
              inFlight < Self.maxInFlight else { return }
        quota.refresh()
        guard canShoot else { return presentPaywall(.quota) }
        isPreparing = true
        countdownTask = Task {
            // 찍고 나서 물으면, 허용하지 않았을 때 방금 찍은 것을 잃는다.
            let access = await library.requestAccess()
            isPreparing = false
            guard access != .denied else { return notice = .photosDenied }
            // 권한 창이 떴으면 여기서 멈춘다. 허용을 누르는 순간에 찍히지 않고, 셔터를 다시 눌러야 찍힌다.
            guard access == .granted, !Task.isCancelled, status == .running else { return }
            if mode == .video { return await record() }
            for second in stride(from: settings.timer.rawValue, to: 0, by: -1) {
                countdown = second
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            await capture()
        }
    }

    /// 다른 화면이 카메라를 가릴 때도 부른다. 안 보이는 곳에서 찍히면 안 된다.
    func cancelCountdown() {
        guard countdown != nil || isPreparing else { return }
        countdownTask?.cancel()
        countdown = nil
    }

    func presentPaywall(_ reason: PaywallReason) {
        cancelCountdown()
        paywallReason = reason
        isPaywallPresented = true
        if reason == .quota, !store.isAdFree { ads.preload() }
    }

    // MARK: 사진

    func capture() async {
        let isMetered = !store.isAdFree
        if isMetered, !quota.consume() { return presentPaywall(.quota) }
        inFlight += 1
        defer {
            inFlight -= 1
            trimItems()
            endBackgroundTimeIfIdle()
        }

        var item: CapturedItem?
        do {
            let frame = try await grabFrame()
            captureCount += 1
            let encoded = try await PhotoEncoder.encodeInBackground(frame, as: settings.format)
            let url = try newFile(extension: encoded.type.preferredFilenameExtension ?? "jpg")
            try encoded.data.write(to: url)
            let new = CapturedItem(url: url, thumbnail: encoded.thumbnail, bytes: encoded.data.count)
            item = new
            items.insert(new, at: 0)
            try await library.save(encoded.data, type: encoded.type)
        } catch {
            handleFailure(error, item: item, isMetered: isMetered, cameraNotice: .captureFailed)
        }
        preloadAdIfNeeded()
    }

    private func handleFailure(_ error: any Error, item: CapturedItem?, isMetered: Bool, cameraNotice: Notice) {
        if isMetered { quota.refund() }
        switch error {
        case SaveError.denied:
            if let item { discard(item) }
            notice = .photosDenied
        case is CameraError: notice = cameraNotice
        default:
            guard let index = items.firstIndex(where: { $0.id == item?.id }) else { return notice = .saveFailed }
            items[index].isSaved = false
            notice = .keptUnsaved
        }
    }

    /// 저장 공간을 비우고 돌아오면 저장하지 못한 것을 다시 저장한다.
    private func retryUnsaved() async {
        guard !isRetryingToSave else { return }
        isRetryingToSave = true
        defer { isRetryingToSave = false }
        for item in items where !item.isSaved {
            do {
                if item.isVideo {
                    try await library.saveVideo(at: item.url)
                } else {
                    let type = UTType(filenameExtension: item.url.pathExtension) ?? .jpeg
                    try await library.save(Data(contentsOf: item.url), type: type)
                }
                if let index = items.firstIndex(where: { $0.id == item.id }) { items[index].isSaved = true }
            } catch {
                return
            }
        }
    }

    private func grabFrame() async throws -> StillFrame {
        grabbing += 1
        defer { grabbing -= 1 }
        return try await grabFrameWithLight()
    }

    /// 비디오 프레임에는 플래시를 쓸 수 없어서 뒤쪽은 조명, 앞쪽은 화면 밝기로 대신한다.
    private func grabFrameWithLight() async throws -> StillFrame {
        let options = FrameOptions(aspect: settings.aspect, mirrored: isMirrored)
        let needsLight = switch settings.flash {
        case .off: false
        case .on: true
        // 앞서 찍은 사진의 조명이 켜져 있거나 막 꺼졌으면 어두운 곳인지 잴 수 없다.
        case .auto: if wasJustLit { true } else { await engine.isSceneDark() }
        }
        guard needsLight else { return try await engine.grabFrame(options) }

        litCaptures += 1
        let usesTorch = lens?.hasTorch == true
        if usesTorch { await engine.setTorch(true) } else { isScreenFlashing = true }
        // 밝아진 화면에 노출과 화이트밸런스가 맞춰질 시간.
        try? await Task.sleep(for: .milliseconds(650))
        let result: Result<StillFrame, any Error>
        do { result = .success(try await engine.grabFrame(options)) } catch { result = .failure(error) }
        litCaptures -= 1
        lastLitAt = .now
        if litCaptures == 0 {
            if usesTorch { await engine.setTorch(false) } else { isScreenFlashing = false }
        }
        return try result.get()
    }

    private var wasJustLit: Bool { litCaptures > 0 || lastLitAt.map { .now - $0 < .seconds(1) } == true }
    private var isMirrored: Bool { position == .front && settings.mirrorsFrontCamera }

    // MARK: 비디오

    func record() async {
        guard !isRecording else { return }
        let isMetered = !store.isAdFree
        if isMetered, !quota.consume() { return presentPaywall(.quota) }
        isRecording = true
        UIApplication.shared.isIdleTimerDisabled = true
        if isVideoLightOn { await engine.setTorch(true) }

        let result: Result<RecordedClip, any Error>
        do {
            result = .success(try await engine.record(RecordingOptions(
                url: try newFile(extension: "mov"),
                mirrored: isMirrored,
                prefersCompatibility: settings.format == .jpeg,
                maxDuration: isMetered ? AppConfig.freeVideoSeconds : nil
            )))
        } catch {
            result = .failure(error)
        }

        if isVideoLightOn { await engine.setTorch(false) }
        UIApplication.shared.isIdleTimerDisabled = false
        isRecording = false
        recordingStartedAt = nil
        inFlight += 1
        await keep(result, isMetered: isMetered)
        inFlight -= 1
        trimItems()
        endBackgroundTimeIfIdle()
        preloadAdIfNeeded()
    }

    private func keep(_ result: Result<RecordedClip, any Error>, isMetered: Bool) async {
        var item: CapturedItem?
        do {
            let clip = try result.get()
            let new = CapturedItem(
                url: clip.url, thumbnail: await VideoThumbnail.make(for: clip.url), isVideo: true,
                bytes: (try? clip.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            )
            item = new
            items.insert(new, at: 0)
            try await library.saveVideo(at: clip.url)
            if clip.reachedLimit, isMetered { presentPaywall(.videoLimit) }
        } catch {
            handleFailure(error, item: item, isMetered: isMetered, cameraNotice: .recordingFailed)
        }
    }

    // MARK: 파일

    private func newFile(extension fileExtension: String) throws -> URL {
        try FileManager.default.createDirectory(at: reviewFolder, withIntermediateDirectories: true)
        return reviewFolder.appending(path: "mooment-\(UUID().uuidString.prefix(8)).\(fileExtension)")
    }

    /// 사본을 정해진 크기 안으로 줄인다. 저장하는 중이거나 보고 있는 파일을 지우지 않게 그동안은 미룬다.
    private func trimItems() {
        guard inFlight == 0, !isReviewing else { return }
        let saved = items.filter(\.isSaved)
        saved.dropFirst(Self.keptCount(saved.map(\.bytes), limit: reviewStorageLimit)).forEach(discard)
    }

    /// 최신부터 더해서 `limit` 안에 드는 개수. 가장 최근 것은 크기와 상관없이 남긴다.
    nonisolated static func keptCount(_ sizes: [Int], limit: Int) -> Int {
        var total = 0
        let fitting = sizes.prefix { size in
            total += size
            return total <= limit
        }.count
        return max(fitting, min(sizes.count, 1))
    }

    private func discard(_ item: CapturedItem) {
        items.removeAll { $0.id == item.id }
        try? FileManager.default.removeItem(at: item.url)
    }

    /// 녹화하다가 앱을 나가도 영상을 저장할 시간을 번다.
    private func extendBackgroundTimeIfBusy() {
        guard isRecording || inFlight > 0, backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTimeIfIdle() { if !isRecording, inFlight == 0 { endBackgroundTime() } }

    private func endBackgroundTime() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: 광고

    private func preloadAdIfNeeded() {
        if !store.isAdFree, quota.remaining <= AppConfig.adPreloadThreshold { ads.preload() }
    }

    enum AdOutcome { case rewarded, closedEarly, grace, unavailable }

    func watchAd() async -> AdOutcome {
        guard !isShowingAd else { return .unavailable }
        isShowingAd = true
        engine.stop()
        let result = await ads.show()
        isShowingAd = false
        await resumePreview()

        switch result {
        case .earned:
            quota.addAdReward()
            return .rewarded
        case .dismissed: return .closedEarly
        case .unavailable: return quota.addGrace() ? .grace : .unavailable
        }
    }
}

private enum VideoThumbnail {
    static func make(for url: URL) async -> UIImage {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        guard let image = try? await generator.image(at: .zero).image else { return UIImage() }
        return UIImage(cgImage: image)
    }
}
