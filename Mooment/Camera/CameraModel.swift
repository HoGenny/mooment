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
        case photosDenied, saveFailed, captureFailed, recordingFailed, microphoneDenied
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
    var notice: Notice?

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
    @ObservationIgnored private var inFlight = 0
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
        // 광고에서 다른 앱에 다녀온 경우. 광고가 닫히면 watchAd()가 카메라를 켠다.
        guard !isShowingAd else { return }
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
            status = .running
        } catch {
            status = .unavailable
        }
    }

    private func reconfigure() async {
        withAnimation(.easeOut(duration: 0.12)) { isReconfiguring = true }
        await startEngine()
        withAnimation(.easeIn(duration: 0.25)) { isReconfiguring = false }
    }

    private var canReconfigure: Bool {
        status == .running && !isRecording && !isReconfiguring && countdown == nil && inFlight == 0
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
        case .resumed: if isActive { status = .running }
        case .failed: status = .unavailable
        case .recordingStarted: if isRecording { recordingStartedAt = .now }
        case .macro(let state): macro = state
        case .zoomChanged(let factor): zoom = factor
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
        guard status == .running, !isShowingAd, !isReconfiguring, inFlight < Self.maxInFlight else { return }
        quota.refresh()
        guard canShoot else { return presentPaywall(.quota) }
        if mode == .video {
            Task { await record() }
            return
        }
        countdownTask = Task {
            for second in stride(from: settings.timer.rawValue, to: 0, by: -1) {
                countdown = second
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
            }
            countdown = nil
            await capture()
        }
    }

    private func cancelCountdown() {
        guard countdown != nil else { return }
        countdownTask?.cancel()
        countdown = nil
    }

    func presentPaywall(_ reason: PaywallReason) {
        paywallReason = reason
        isPaywallPresented = true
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
            let frame = try await grabFrameWithLight()
            captureCount += 1
            let format = settings.format
            let encoded = try await Task.detached(priority: .userInitiated) {
                try PhotoEncoder.encode(frame, as: format)
            }.value
            let url = try newFile(extension: encoded.type.preferredFilenameExtension ?? "jpg")
            try encoded.data.write(to: url)
            let new = CapturedItem(url: url, thumbnail: encoded.thumbnail, bytes: encoded.data.count)
            item = new
            items.insert(new, at: 0)
            try await library.save(encoded.data, type: encoded.type)
        } catch {
            if isMetered { quota.refund() }
            if let item { discard(item) }
            notice = switch error {
            case SaveError.denied: .photosDenied
            case is CameraError: .captureFailed
            default: .saveFailed
            }
        }
        preloadAdIfNeeded()
    }

    /// 비디오 프레임에는 플래시를 쓸 수 없어서 뒤쪽은 조명, 앞쪽은 화면 밝기로 대신한다.
    private func grabFrameWithLight() async throws -> StillFrame {
        let options = FrameOptions(aspect: settings.aspect, mirrored: isMirrored)
        let needsLight = switch settings.flash {
        case .off: false
        case .on: true
        case .auto: await engine.isSceneDark()
        }
        guard needsLight else { return try await engine.grabFrame(options) }

        let usesTorch = lens?.hasTorch == true
        if usesTorch { await engine.setTorch(true) } else { isScreenFlashing = true }
        // 밝아진 화면에 노출과 화이트밸런스가 맞춰질 시간.
        try? await Task.sleep(for: .milliseconds(650))
        let result: Result<StillFrame, any Error>
        do { result = .success(try await engine.grabFrame(options)) } catch { result = .failure(error) }
        if usesTorch { await engine.setTorch(false) } else { isScreenFlashing = false }
        return try result.get()
    }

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
            if isMetered { quota.refund() }
            if let item { discard(item) }
            notice = switch error {
            case SaveError.denied: .photosDenied
            case is CameraError: .recordingFailed
            default: .saveFailed
            }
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
        let kept = Self.keptCount(items.map(\.bytes), limit: reviewStorageLimit)
        items.dropFirst(kept).forEach(discard)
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
