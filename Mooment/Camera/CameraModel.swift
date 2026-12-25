import AVFoundation
import Observation
import SwiftUI

struct CapturedItem: Identifiable, Equatable {
    let id = UUID()
    var url: URL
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
    /// 미리보기 안의 위치(0...1). 창의 크기가 바뀌어도 같은 곳을 가리킨다.
    let point: CGPoint
    let isLocked: Bool
    var bias: Float = 0
}

@MainActor @Observable
final class CameraModel {
    enum Status { case starting, running, unauthorized, interrupted, unavailable }

    enum Notice: Identifiable {
        case photosDenied, saveFailed, keptUnsaved, captureFailed, recordingFailed, microphoneDenied, lockScreenNeedsPhotos, videoLimitReached
        var id: Self { self }
    }

    enum ShutterInput { case touch, button }

    enum PaywallReason: Equatable { case overview, quota, videoLimit, feature(ProFeature) }

    private(set) var status = Status.starting
    private(set) var mode = CaptureMode.photo
    private(set) var lens: LensInfo?
    private(set) var zoom: CGFloat = 1
    private(set) var macro = MacroState.unavailable
    /// 직접 정한 노출, 초점 등. 타이머처럼 앱을 다시 켜면 자동으로 돌아간다.
    private(set) var controls = ManualControls()
    private(set) var focus: FocusMark?
    private(set) var countdown: Int?
    /// 셔터를 누르고 있는 동안 찍은 장수. 연속 촬영 중이 아니면 `nil`이다.
    private(set) var burstCount: Int?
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
    /// 화면에 보이는 장면이 가로로 긴지. 아이패드를 눕히면 가로가 된다.
    private(set) var isPreviewLandscape = false
    /// 다른 앱과 화면을 나눠 쓰는 동안에는 시스템이 카메라를 멈춘다. 전체 화면으로 열라고 알려야 한다.
    private(set) var needsFullScreen = false
    /// 이번에 앱을 켜고 찍은 것. 최신이 앞에 오고, 사본이 너무 커지면 오래된 것부터 빠진다.
    private(set) var items: [CapturedItem] = []
    private(set) var isShowingAd = false
    private(set) var paywallReason = PaywallReason.quota
    var isPaywallPresented = false
    var isSettingsPresented = false
    var isReviewPresented = false
    /// 알림창도 카메라를 가리므로 타이머를 멈춘다.
    var notice: Notice? { didSet { if notice != nil { cancelPendingShots() } } }
    /// 다른 창에 가려서 아직 보여 주지 못한 안내
    private var heldNotice: Notice?

    let settings: AppSettings
    let quota: ShotQuota
    let store: Store

    @ObservationIgnored private let engine: any CameraEngine
    @ObservationIgnored private let ads: any RewardedAds
    @ObservationIgnored private let library: any PhotoSaving
    @ObservationIgnored private let host: any HostActivity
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
    /// 사진 앱에 저장할 때까지 둘 곳. 잠금화면 카메라는 언제든 꺼지고 제 저장소도 지워져서, 앱이 이어받을 폴더에 먼저 둔다.
    /// 앱에서는 `nil`이고 처음부터 `reviewFolder`에 둔다.
    @ObservationIgnored private let unsavedFolder: URL?
    @ObservationIgnored private var countdownTask: Task<Void, Never>?
    @ObservationIgnored private var holdTask: Task<Void, Never>?
    @ObservationIgnored private var burstTask: Task<Void, Never>?
    /// 셔터를 누르고 있는 쪽. 화면의 셔터와 음량 버튼을 겹쳐 눌러도 먼저 누른 쪽만 따른다.
    @ObservationIgnored private var holder: ShutterInput?
    /// 겹쳐 눌러서 받지 않은 쪽. 손을 떼도 찍지 않고, 그다음에 누른 것부터 다시 받는다.
    @ObservationIgnored private var ignoredInput: ShutterInput?
    /// 이번에 누르고 있는 동안 찍힌 것이 있는지. 있으면 손을 뗄 때 한 장을 더 찍지 않는다.
    @ObservationIgnored private var hasShotWhileHeld = false
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    private static let maxInFlight = 4
    /// 이만큼 누르고 있으면 연속 촬영이다.
    private static let holdDelay = Duration.milliseconds(400)
    private static let burstInterval = Duration.milliseconds(200)
    /// 한 번에 이어 찍는 최대 장수. 사본이 저장 공간을 채우지 않게 한다.
    static let maxBurst = 100

    init(
        engine: any CameraEngine, settings: AppSettings, quota: ShotQuota,
        store: Store, ads: any RewardedAds, library: any PhotoSaving, host: any HostActivity,
        reviewStorageLimit: Int = AppConfig.reviewStorageLimit,
        reviewFolder: URL = .temporaryDirectory.appending(path: "Captures"),
        unsavedFolder: URL? = nil,
        authorize: @escaping @MainActor (AVMediaType) async -> Bool = CameraModel.systemAuthorization
    ) {
        self.engine = engine
        self.settings = settings
        self.quota = quota
        self.store = store
        self.ads = ads
        self.library = library
        self.host = host
        self.reviewStorageLimit = reviewStorageLimit
        self.reviewFolder = reviewFolder
        self.unsavedFolder = unsavedFolder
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
    func attachPreview(_ layer: AVCaptureVideoPreviewLayer) { engine.attach(layer) }
    var canShoot: Bool { store.isPro || quota.remaining > 0 }
    var stampsDate: Bool { settings.stampsDate && store.isPro }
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
    }

    func deactivate() {
        isActive = false
        cancelPendingShots()
        extendBackgroundTimeIfBusy()
        engine.stop()
    }

    /// 찍은 사진을 보는 동안에는 카메라를 끈다.
    func pausePreview() {
        isReviewing = true
        cancelPendingShots()
        engine.stop()
    }

    func resumePreview() async {
        showHeldNotice()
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
            && !isRecording && !isReconfiguring && !isPreparing && countdown == nil && burstTask == nil && grabbing == 0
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
            guard canUseMicrophone else { return notify(.microphoneDenied) }
            settings.recordsAudio = true
        }
        await startEngine()
    }

    private func handle(_ event: CameraEvent) {
        switch event {
        case .interrupted(let needsFullScreen):
            cancelPendingShots()
            self.needsFullScreen = needsFullScreen
            status = .interrupted
        case .resumed:
            needsFullScreen = false
            guard isActive, !isReviewing, !isShowingAd else { return }
            // 켜기에 실패했다가 카메라가 스스로 살아났으면 렌즈 정보부터 다시 받는다.
            if lens == nil { Task { await startEngine() } } else { status = .running }
        case .failed:
            cancelPendingShots()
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
        case .previewTurned(let isLandscape):
            // 거꾸로 돌렸을 때는 짚은 물체가 화면의 같은 자리에 있어서 그대로 둔다.
            guard isPreviewLandscape != isLandscape else { return }
            isPreviewLandscape = isLandscape
            // 장면의 모양이 바뀌면 짚어 둔 자리가 달라진다. 처음 상태로 되돌린다.
            if focus != nil {
                focus = nil
                engine.focus(at: CGPoint(x: 0.5, y: 0.5), locked: false)
            }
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

    /// 화면의 셔터나 음량 버튼을 누르기 시작했을 때. 사진 모드에서 계속 누르고 있으면 연속 촬영이 된다.
    func holdShutter(with input: ShutterInput = .touch) {
        if let holder, holder != input { return ignoredInput = input }
        holder = input
        if ignoredInput == input { ignoredInput = nil }
        hasShotWhileHeld = false
        holdTask?.cancel()
        guard canBurst else { return }
        holdTask = Task {
            try? await Task.sleep(for: Self.holdDelay)
            // 카메라를 바꾸는 중이거나 저장이 밀렸으면 준비될 때까지 기다린다.
            while !Task.isCancelled, canBurst, !isReadyToShoot { try? await Task.sleep(for: .milliseconds(50)) }
            if !Task.isCancelled, canBurst { startBurst() }
        }
    }

    /// 손을 떼었거나 누르다가 벗어났을 때.
    func endHold(with input: ShutterInput = .touch) {
        guard accepts(input) else { return }
        holder = nil
        holdTask?.cancel()
        stopBurst()
    }

    /// 손을 떼어 촬영할 때.
    func releaseShutter(with input: ShutterInput = .touch) {
        if ignoredInput == input { return ignoredInput = nil }
        guard accepts(input) else { return }
        endHold(with: input)
        if hasShotWhileHeld { hasShotWhileHeld = false } else { pressShutter() }
    }

    private func accepts(_ input: ShutterInput) -> Bool { ignoredInput != input && (holder == nil || holder == input) }

    /// Pro가 아니거나 타이머를 켰으면 오래 눌러도 손을 뗄 때 한 장을 찍는다. 찍으려던 순간에 구입 창을 띄우지 않는다.
    private var canBurst: Bool { store.isPro && mode == .photo && settings.timer == .off && countdown == nil }

    /// 화면 전체가 하얗게 빛나는 동안에는 "촬영됨"이 보이지 않으므로 새로 찍지 않는다.
    private var isReadyToShoot: Bool {
        status == .running && !isShowingAd && !isReconfiguring && !isPreparing && !isScreenFlashing
            && burstTask == nil && inFlight < Self.maxInFlight
    }

    func pressShutter() {
        if countdown != nil { return cancelPendingShots() }
        if isRecording { return engine.stopRecording() }
        guard isReadyToShoot else { return }
        quota.refresh()
        guard canShoot else { return presentPaywall(.quota) }
        isPreparing = true
        countdownTask = Task {
            // 찍고 나서 물으면, 허용하지 않았을 때 방금 찍은 것을 잃는다.
            let access = await library.requestAccess()
            isPreparing = false
            guard access != .denied else { return notify(.photosDenied) }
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

    /// 플래시는 쓰지 않는다. 저장이 밀리면 그만큼 천천히 찍는다.
    private func startBurst() {
        burstTask = Task {
            let access = await library.requestAccess()
            guard !Task.isCancelled else { return }
            if access == .denied { notify(.photosDenied) }
            guard access == .granted else { return stopBurst() }
            burstCount = 0
            while !Task.isCancelled, status == .running, burstCount ?? 0 < Self.maxBurst {
                // 한 자리는 비워 둔다. 연속 촬영이 끝나자마자 누른 한 장이 밀리지 않는다.
                if inFlight < Self.maxInFlight - 1 {
                    Task {
                        // 차례가 오기 전에 손을 떼거나 카메라가 가려졌으면 찍지 않는다.
                        guard burstCount != nil else { return }
                        hasShotWhileHeld = true
                        await capture(usesLight: false)
                    }
                }
                try? await Task.sleep(for: Self.burstInterval)
            }
            if !Task.isCancelled { stopBurst() }
        }
    }

    private func stopBurst() {
        burstTask?.cancel()
        burstTask = nil
        burstCount = nil
    }

    /// 다른 화면이 카메라를 가릴 때도 부른다. 안 보이는 곳에서 찍히면 안 된다.
    func cancelPendingShots() {
        holder = nil
        holdTask?.cancel()
        stopBurst()
        guard countdown != nil || isPreparing else { return }
        countdownTask?.cancel()
        countdown = nil
    }

    /// 잠금화면이나 제어 센터의 버튼으로 앱을 열었을 때. 시스템은 이렇게 열린 앱이 카메라를 바로 켜지 않으면 종료한다.
    func showCamera() {
        guard !isShowingAd else { return }
        isPaywallPresented = false
        isSettingsPresented = false
        isReviewPresented = false
        notice = nil
        heldNotice = nil
    }

    /// 다른 창이 떠 있을 때 알림창을 띄우면 iOS가 버린다. 그때는 들고 있다가 창이 닫힌 뒤에 보여 준다.
    private func notify(_ new: Notice) {
        if isPaywallPresented || isSettingsPresented || isReviewPresented { heldNotice = new } else { notice = new }
    }

    /// 카메라를 가리던 창이 완전히 닫힌 뒤에 부른다.
    func showHeldNotice() {
        guard let held = heldNotice else { return }
        heldNotice = nil
        notify(held)
    }

    /// 잠긴 화면에서는 권한을 새로 물을 수 없다. 잠금화면에서 찍을 수 있는 사람에게는 앱에서 미리 묻는다.
    /// - Returns: 이미 거절해서 설정 앱에서만 바꿀 수 있으면 `false`.
    @discardableResult
    func prepareForLockScreen() async -> Bool {
        guard store.isPro else { return true }
        return await library.requestAccess() != .denied
    }

    /// 사진 권한이 없어서 잠금화면에서 넘어온 사람에게, 다음에는 잠긴 채로 찍을 수 있게 여기서 묻는다.
    func openedFromLockScreen() async {
        if await !prepareForLockScreen() { notify(.lockScreenNeedsPhotos) }
    }

    func presentPaywall(_ reason: PaywallReason) {
        cancelPendingShots()
        paywallReason = reason
        isPaywallPresented = true
        // 광고를 볼 수 있는 화면을 열었을 때만 광고 서비스에 연결한다.
        if reason == .quota, !store.isPro { ads.preload() }
    }

    // MARK: 사진

    func capture(usesLight: Bool = true) async {
        let isMetered = !store.isPro
        if isMetered, !quota.consume() { return presentPaywall(.quota) }
        inFlight += 1
        defer {
            inFlight -= 1
            trimItems()
            endBackgroundTimeIfIdle()
        }

        var item: CapturedItem?
        do {
            let frame = try await grabFrame(usesLight: usesLight)
            captureCount += 1
            burstCount = burstCount.map { $0 + 1 }
            let encoded = try await PhotoEncoder.encodeInBackground(frame, as: settings.format, stampsDate: stampsDate)
            let url = try newFile(extension: encoded.type.preferredFilenameExtension ?? "jpg")
            try encoded.data.write(to: url)
            let new = CapturedItem(url: url, thumbnail: encoded.thumbnail, bytes: encoded.data.count)
            item = new
            items.insert(new, at: 0)
            try await library.save(encoded.data, type: encoded.type)
            markSaved(new)
        } catch {
            handleFailure(error, item: item, isMetered: isMetered, cameraNotice: .captureFailed)
        }
    }

    private func handleFailure(_ error: any Error, item: CapturedItem?, isMetered: Bool, cameraNotice: Notice) {
        if isMetered { quota.refund() }
        switch error {
        case SaveError.denied:
            // 잠금화면에서는 다시 찍을 기회가 없다. 남겨 두면 앱이 권한을 받은 뒤에 저장한다.
            if let index = items.firstIndex(where: { $0.id == item?.id }), unsavedFolder != nil {
                items[index].isSaved = false
            } else if let item {
                discard(item)
            }
            notify(.photosDenied)
        case is CameraError: notify(cameraNotice)
        default:
            guard let index = items.firstIndex(where: { $0.id == item?.id }) else { return notify(.saveFailed) }
            items[index].isSaved = false
            notify(.keptUnsaved)
        }
    }

    /// 저장 공간을 비우고 돌아오면 저장하지 못한 것을 다시 저장한다.
    private func retryUnsaved() async {
        guard !isRetryingToSave, items.contains(where: { !$0.isSaved }) else { return }
        isRetryingToSave = true
        // 저장하는 중에 화면을 나가도 끝까지 마치게 한다. 도중에 멈추면 같은 사진이 두 번 저장될 수 있다.
        inFlight += 1
        defer {
            isRetryingToSave = false
            inFlight -= 1
            endBackgroundTimeIfIdle()
        }
        for item in items where !item.isSaved {
            do {
                if item.isVideo {
                    try await library.saveVideo(at: item.url)
                } else {
                    let type = UTType(filenameExtension: item.url.pathExtension) ?? .jpeg
                    try await library.save(Data(contentsOf: item.url), type: type)
                }
                markSaved(item)
            } catch {
                return
            }
        }
    }

    private var frameOptions: FrameOptions { FrameOptions(aspect: settings.aspect, mirrored: isMirrored) }

    /// 사진 앱에 저장한 것은 앱이 한 번 더 저장하지 않도록 다시 보기용 폴더로 옮긴다.
    private func markSaved(_ item: CapturedItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isSaved = true
        guard unsavedFolder != nil else { return }
        let kept = reviewFolder.appending(path: item.url.lastPathComponent)
        try? FileManager.default.createDirectory(at: reviewFolder, withIntermediateDirectories: true)
        if (try? FileManager.default.moveItem(at: item.url, to: kept)) != nil { items[index].url = kept }
    }

    private func grabFrame(usesLight: Bool) async throws -> StillFrame {
        grabbing += 1
        defer { grabbing -= 1 }
        return usesLight ? try await grabFrameWithLight() : try await engine.grabFrame(frameOptions)
    }

    /// 비디오 프레임에는 플래시를 쓸 수 없어서 뒤쪽은 조명, 앞쪽은 화면 밝기로 대신한다.
    private func grabFrameWithLight() async throws -> StillFrame {
        let options = frameOptions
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
        let isMetered = !store.isPro
        if isMetered, !quota.consume() { return presentPaywall(.quota) }
        isRecording = true
        host.keepScreenOn(true)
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
        host.keepScreenOn(false)
        isRecording = false
        recordingStartedAt = nil
        inFlight += 1
        await keep(result, isMetered: isMetered)
        inFlight -= 1
        trimItems()
        endBackgroundTimeIfIdle()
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
            markSaved(new)
            if clip.reachedLimit, isMetered {
                // 살 수 있는 것이 없으면 왜 멈췄는지만 알린다.
                if AppConfig.sellsPro { presentPaywall(.videoLimit) } else { notify(.videoLimitReached) }
            }
        } catch {
            handleFailure(error, item: item, isMetered: isMetered, cameraNotice: .recordingFailed)
        }
    }

    // MARK: 파일

    private func newFile(extension fileExtension: String) throws -> URL {
        let folder = unsavedFolder ?? reviewFolder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: "mooment-\(UUID().uuidString.prefix(8)).\(fileExtension)")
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
        if isRecording || inFlight > 0 { host.beginSaving() }
    }

    private func endBackgroundTimeIfIdle() { if !isRecording, inFlight == 0 { host.endSaving() } }

    // MARK: 광고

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
