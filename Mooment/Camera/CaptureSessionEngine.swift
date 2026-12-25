import AVFoundation
import CoreImage
import UIKit

/// 셔터음이 나지 않는 카메라.
///
/// 한국·일본에서는 `AVCapturePhotoOutput`이 셔터음을 끌 수 없으므로
/// (`isShutterSoundSuppressionSupported == false`) 사진 출력을 아예 쓰지 않는다.
/// - 사진: 센서가 비디오로 낼 수 있는 가장 큰 4:3 프레임을 받아 한 장을 골라 쓴다.
/// - 비디오: `AVCaptureMovieFileOutput`으로 녹화한다. 시작음은 앱이 직접 내야 나므로 내지 않는다.
///
/// 여러 렌즈를 묶은 카메라는 초점·셔터 속도·화이트 밸런스를 직접 정할 수 없다. 사용자가 값을 정하는 동안에는
/// 그 배율을 맡은 렌즈 하나로 입력을 바꾸고, 모두 자동으로 돌아오면 원래 카메라로 되돌린다.
///
/// 상태는 두 직렬 큐로 나눠 보호한다: 세션·기기 설정은 `sessionQueue`, 프레임 처리는 `frameQueue`.
final class CaptureSessionEngine: NSObject, CameraEngine, @unchecked Sendable {
    private struct Request {
        let id: UUID
        let options: FrameOptions
        let rotation: CGFloat
        let continuation: CheckedContinuation<StillFrame, any Error>
    }

    let events: AsyncStream<CameraEvent>
    private let eventSink: AsyncStream<CameraEvent>.Continuation

    private let session = AVCaptureSession()
    private let frameOutput = AVCaptureVideoDataOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let sessionQueue = DispatchQueue(label: "mooment.session", qos: .userInitiated)
    private let frameQueue = DispatchQueue(label: "mooment.frames", qos: .userInitiated)

    // sessionQueue 전용
    /// 배율에 따라 렌즈를 알아서 바꾸는 카메라. `input`은 이 카메라이거나 그 안의 렌즈 하나다.
    private var camera: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?
    private var current: CameraConfiguration?
    private var activeQuality: VideoQuality?
    private var wantsRunning = false
    private var isMacroOff = false
    /// 화면에 보이는 배율. 렌즈가 바뀌어도 그대로다.
    private var displayZoom: CGFloat = 1
    private var controls = ManualControls()
    private var focusBias: Float = 0
    /// 노출을 직접 정하기 직전의 밝기. iOS 26까지는 이 값에 맞춰 ISO를 계산한다.
    private var meteredExposure: Double?
    private var recording: CheckedContinuation<RecordedClip, any Error>?
    private var wantsRecordingToStop = false
    /// 다시 켜기에 실패했으면 다음에 `start`를 부를 때까지 저절로 되풀이하지 않는다.
    private var hasFailedToRestart = false
    /// 지금 쓰는 카메라로 찍은 결과를 바로 세우는 각도.
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    /// 아이콘을 바로 세우는 각도는 언제나 뒤쪽 카메라로 잰다. 앞쪽 센서는 기종마다 놓인 방향이 다르다(iPhone Air는 세로).
    private lazy var backCamera = Self.device(at: .back)
    private var lensObservation: NSKeyValueObservation?
    private var heatObservation: NSKeyValueObservation?
    private var subjectObserver: (any NSObjectProtocol)?

    // frameQueue 전용
    private var requests: [Request] = []
    private var histogramRequests: [CheckedContinuation<[Float]?, Never>] = []
    private var sceneBrightness: Double?
    private var frameCount = 0
    private let imageContext = CIContext(options: [.cacheIntermediates: false])

    private let previewRotation: PreviewRotation

    override init() {
        let (events, sink) = AsyncStream<CameraEvent>.makeStream(bufferingPolicy: .bufferingNewest(16))
        self.events = events
        eventSink = sink
        previewRotation = PreviewRotation { sink.yield($0) }
        super.init()
        observeSession()
    }

    @MainActor var preview: PreviewSource { .session(session) }
    @MainActor func attach(_ preview: AVCaptureVideoPreviewLayer) { previewRotation.follow(preview) }

    // MARK: 세션

    func start(_ configuration: CameraConfiguration) async throws -> LensInfo {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [self] in
                do {
                    wantsRunning = true
                    hasFailedToRestart = false
                    let camera = try configure(configuration)
                    if !session.isRunning { session.startRunning() }
                    // 통화 중이거나 다른 앱이 카메라를 쓰고 있으면 켜지지 않는다. 풀리면 `.resumed`로 알린다.
                    guard session.isRunning || session.isInterrupted else { throw CameraError.notRunning }
                    var info = lensInfo(for: camera, configuration)
                    info.isInterrupted = !session.isRunning
                    continuation.resume(returning: info)
                } catch {
                    current = nil
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            wantsRunning = false
            finishRecording()
            // 통화로 멈춘 동안에도 부른다. 부르지 않으면 통화가 끝날 때 카메라가 저절로 다시 켜진다.
            session.stopRunning()
        }
        frameQueue.async { [self] in failAllRequests() }
    }

    private func configure(_ next: CameraConfiguration) throws -> AVCaptureDevice {
        if let camera, input != nil, current == next { return camera }
        session.beginConfiguration()
        defer { commitConfiguration() }

        let isNewCamera = camera == nil || current?.position != next.position
        if isNewCamera {
            guard let device = Self.device(at: next.position == .back ? .back : .front) else { throw CameraError.noCamera }
            camera = device
        }
        guard let camera else { throw CameraError.noCamera }
        // 마이크만 켜고 끌 때는 렌즈, 배율, 초점을 그대로 둔다.
        // 사진 모드에서는 비디오 화질이 바뀌어도 할 일이 없다.
        let needsFormat = isNewCamera || current?.mode != next.mode
            || (next.mode == .video && current?.quality != next.quality)
        if needsFormat { try attach(camera) }
        try useOutput(for: next.mode)
        useMicrophone(next.mode == .video && next.recordsAudio)
        current = next
        if needsFormat {
            isMacroOff = false
            displayZoom = 1
            try applyFormat(to: camera, for: next)
            try selectDevice(keepingLens: false)
        }
        return camera
    }

    /// 입력이 바뀌면 미리보기도 새로 이어진다. 새 카메라에 맞는 각도로 다시 세운다.
    private func commitConfiguration() {
        session.commitConfiguration()
        // 메인에서는 각도를 재는 데만 쓴다. 기기 설정은 늘 sessionQueue에서 바꾼다.
        nonisolated(unsafe) let device = input?.device
        nonisolated(unsafe) let reference = backCamera ?? device
        DispatchQueue.main.async { [previewRotation] in
            if let device, let reference { previewRotation.follow(device, reference: reference) }
        }
    }

    private var previewConnection: AVCaptureConnection? { session.connections.first { $0.videoPreviewLayer != nil } }

    private func attach(_ device: AVCaptureDevice) throws {
        guard input?.device != device else { return }
        let newInput = try AVCaptureDeviceInput(device: device)
        let previous = input
        // 같은 쪽 렌즈끼리는 놓인 방향이 같다. 각도를 이어받으면 렌즈를 바꾸는 순간에 화면이 돌아가 보이지 않는다.
        let angle = previous?.device.position == device.position ? previewConnection?.videoRotationAngle : nil
        if let previous { session.removeInput(previous) }
        guard session.canAddInput(newInput) else {
            if let previous, session.canAddInput(previous) { session.addInput(previous) }
            throw CameraError.noCamera
        }
        session.addInput(newInput)
        if let angle, let previewConnection, previewConnection.isVideoRotationAngleSupported(angle) {
            previewConnection.videoRotationAngle = angle
        }
        session.automaticallyConfiguresCaptureDeviceForWideColor = false
        input = newInput
        rotationCoordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        observeLens(of: device)
        observeHeat(of: device)
        observeSubjectArea(of: device)
    }

    /// 직접 정한 값이 있으면 그 값을 받을 수 있는 렌즈 하나로, 없으면 원래 카메라로 바꾼다. 바꿨으면 `true`.
    @discardableResult
    private func selectDevice(keepingLens: Bool) throws -> Bool {
        // 녹화 중에 입력을 바꾸면 녹화가 끊긴다.
        guard let camera, let current, let active = input?.device, recording == nil else { return false }
        var target = camera
        if controls.needsSingleLens, !camera.accepts(controls) {
            let lens = LensStep.lens(for: displayZoom, in: lensSteps(of: camera), keeping: keepingLens ? activeLens : nil)
            target = camera.constituentDevices.first { $0.lensKind == lens } ?? camera
            // 조리개를 바꿀 수 있는 렌즈가 이 배율을 맡을 수 있으면 그쪽을 쓴다.
            if controls.aperture != nil, !target.hasVariableAperture,
               let other = camera.constituentDevices.last(where: {
                   $0.hasVariableAperture && displayScale(of: $0) <= displayZoom + 0.01
               }) { target = other }
        }
        guard target != active else { return false }
        session.beginConfiguration()
        defer { commitConfiguration() }
        try attach(target)
        try applyFormat(to: target, for: current)
        // 새 렌즈는 초점과 노출을 처음부터 다시 맞춘다. 화면의 초점 표시도 지운다.
        eventSink.yield(.focusReset)
        return true
    }

    /// 지금 화면을 맡고 있는 렌즈.
    private var activeLens: LensKind? {
        guard let device = input?.device else { return nil }
        return device.isVirtualDevice ? device.activePrimaryConstituent?.lensKind : device.lensKind
    }

    private func lensSteps(of camera: AVCaptureDevice) -> [LensStep] {
        let kinds = camera.constituentDevices.compactMap(\.lensKind).sorted()
        let factors = [1] + switchOvers(of: camera)
        guard kinds.count > 1, kinds.count == factors.count else { return [] }
        return zip(kinds, factors).map { LensStep(kind: $0, zoom: $1 * camera.displayVideoZoomFactorMultiplier) }
    }

    /// 기기의 배율 1이 화면에서는 몇 배인지.
    private func displayScale(of device: AVCaptureDevice) -> CGFloat {
        if let camera, device != camera, let step = lensSteps(of: camera).first(where: { $0.kind == device.lensKind }) {
            return step.zoom
        }
        return device.displayVideoZoomFactorMultiplier
    }

    private static func device(at position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = position == .back
            ? [.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera, .builtInWideAngleCamera]
            : [.builtInTrueDepthCamera, .builtInWideAngleCamera]
        // 결과 순서는 요청한 종류의 순서를 따른다.
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: position).devices.first
    }

    /// 모드마다 필요한 출력만 붙인다. 4K 60fps에서 두 출력을 함께 돌리면 발열이 크다.
    private func useOutput(for mode: CaptureMode) throws {
        let wanted: AVCaptureOutput = mode == .photo ? frameOutput : movieOutput
        let other: AVCaptureOutput = mode == .photo ? movieOutput : frameOutput
        if session.outputs.contains(other) { session.removeOutput(other) }
        guard !session.outputs.contains(wanted) else { return }
        guard session.canAddOutput(wanted) else { throw CameraError.noCamera }
        session.addOutput(wanted)
        frameOutput.alwaysDiscardsLateVideoFrames = true
        frameOutput.setSampleBufferDelegate(self, queue: frameQueue)
    }

    /// 사진 모드에서는 마이크를 떼어 상태 막대에 마이크 표시가 뜨지 않게 한다.
    private func useMicrophone(_ isOn: Bool) {
        if !isOn {
            if let audioInput { session.removeInput(audioInput) }
            audioInput = nil
        } else if audioInput == nil {
            // 듣던 음악을 끊지 않는다.
            session.configuresApplicationAudioSessionToMixWithOthers = true
            guard let microphone = AVCaptureDevice.default(for: .audio),
                  let newInput = try? AVCaptureDeviceInput(device: microphone),
                  session.canAddInput(newInput) else { return }
            session.addInput(newInput)
            audioInput = newInput
        }
    }

    private func applyFormat(to device: AVCaptureDevice, for configuration: CameraConfiguration) throws {
        let candidates = device.formats.map(FormatCandidate.init)
        let index: Int?
        switch configuration.mode {
        case .photo:
            activeQuality = nil
            index = FormatPicker.photo(candidates)
        case .video:
            activeQuality = FormatPicker.fallback(for: configuration.quality, supported: supportedQualities(of: device))
            index = activeQuality.flatMap { FormatPicker.video(candidates, quality: $0) }
        }

        try device.lockForConfiguration()
        defer { device.unlockForConfiguration() }

        if let index {
            let format = device.formats[index]
            device.activeFormat = format
            switch configuration.mode {
            case .photo:
                device.activeColorSpace = format.supportedColorSpaces.contains(.P3_D65) ? .P3_D65 : .sRGB
                applyPhotoFrameRates(to: device)
            case .video:
                device.activeColorSpace = .sRGB
                let duration = CMTime(value: 1, timescale: CMTimeScale(activeQuality?.frameRate ?? 30))
                device.activeVideoMinFrameDuration = duration
                device.activeVideoMaxFrameDuration = duration
            }
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        if configuration.mode == .photo {
            let fullRange = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
            if frameOutput.availableVideoPixelFormatTypes.contains(fullRange) {
                frameOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: fullRange]
            }
            // 새 앞쪽 카메라(iPhone 17·Air, 최근 아이패드)는 예전 방향에 맞추려고 프레임을 돌려서 준다.
            // 방향은 저장할 때 적으므로 돌리지 않게 한다. 그대로 두면 셀카가 두 번 돌아간다.
            if let connection = frameOutput.connection(with: .video),
               connection.videoRotationAngle != 0, connection.isVideoRotationAngleSupported(0) {
                connection.videoRotationAngle = 0
            }
        } else if let connection = movieOutput.connection(with: .video), connection.isVideoStabilizationSupported {
            connection.preferredVideoStabilizationMode = .auto
        }

        if device.isLowLightBoostSupported { device.automaticallyEnablesLowLightBoostWhenAvailable = true }
        device.isSubjectAreaChangeMonitoringEnabled = true
        device.videoZoomFactor = deviceZoom(for: device)
        applyMacro(!isMacroOff, to: device)
        resetFocus(on: device)
        applyWhiteBalance(to: device)
        installHardwareControls(for: device)
    }

    /// 기기는 이미 잠겨 있어야 한다. 범위를 벗어난 값을 넣으면 앱이 종료된다.
    private func applyPhotoFrameRates(to device: AVCaptureDevice) {
        guard let range = device.activeFormat.videoSupportedFrameRateRanges.max(by: { $0.maxFrameRate < $1.maxFrameRate }) else { return }
        let rates = PhotoFrameRates(maxFrameRate: range.maxFrameRate, shutter: controls.shutter, heat: device.heat)
        guard range.minFrameRate <= Double(rates.slowest), Double(rates.fastest) <= range.maxFrameRate else { return }
        let shortest = CMTime(value: 1, timescale: CMTimeScale(rates.fastest))
        let longest = CMTime(value: 1, timescale: CMTimeScale(rates.slowest))
        // 최소가 최대보다 길어지는 순간이 없게, 늦출 때는 최대부터 바꾼다.
        // 같은 값을 다시 넣어도 화면이 잠깐 멈칫할 수 있어서 달라진 것만 넣는다.
        if longest > device.activeVideoMaxFrameDuration { device.activeVideoMaxFrameDuration = longest }
        if device.activeVideoMinFrameDuration != shortest { device.activeVideoMinFrameDuration = shortest }
        if device.activeVideoMaxFrameDuration != longest { device.activeVideoMaxFrameDuration = longest }
    }

    private func supportedQualities(of device: AVCaptureDevice) -> [VideoQuality] {
        let candidates = device.formats.map(FormatCandidate.init)
        return VideoQuality.allCases.filter { FormatPicker.video(candidates, quality: $0) != nil }
    }

    private func lensInfo(for camera: AVCaptureDevice, _ configuration: CameraConfiguration) -> LensInfo {
        let multiplier = camera.displayVideoZoomFactorMultiplier
        let single = camera.isVirtualDevice ? camera.constituentDevices : [camera]
        let longestShutter = configuration.mode == .photo ? 1.0 / 15 : 1 / Double(activeQuality?.frameRate ?? 30)
        let size = CMVideoFormatDescriptionGetDimensions(camera.activeFormat.formatDescription)
        return LensInfo(
            position: configuration.position,
            mode: configuration.mode,
            zoomStops: configuration.position == .front ? [] : FrameGeometry.zoomStops(
                minimum: camera.minAvailableVideoZoomFactor,
                switchOvers: switchOvers(of: camera),
                nativeCrops: nativeCrops(of: camera),
                maximum: maximumZoom(for: camera),
                multiplier: multiplier
            ),
            zoomRange: zoomRange(of: camera),
            hasTorch: camera.hasTorch,
            exposureRange: max(camera.minExposureTargetBias, -2)...min(camera.maxExposureTargetBias, 2),
            lenses: lensSteps(of: camera),
            supportsManualFocus: single.contains(where: \.isLockingFocusWithCustomLensPositionSupported),
            supportsWhiteBalance: single.contains(where: \.isLockingWhiteBalanceWithCustomDeviceGainsSupported),
            shutterStops: single.contains { $0.isExposureModeSupported(.custom) }
                ? ManualControls.shutterStops.filter { $0 <= longestShutter * 1.01 } : [],
            apertureStops: single.map(\.apertureStops).max { $0.count < $1.count } ?? [],
            photoMegapixels: Int((Double(size.width) * Double(size.height) / 1_000_000).rounded()),
            videoQualities: supportedQualities(of: camera),
            activeQuality: activeQuality
        )
    }

    private func switchOvers(of device: AVCaptureDevice) -> [CGFloat] {
        device.virtualDeviceSwitchOverVideoZoomFactors.map { CGFloat(truncating: $0) }
    }

    /// 센서 가운데만 읽어서 화질 손실 없이 확대하는 배율.
    private func nativeCrops(of camera: AVCaptureDevice) -> [CGFloat] {
        Set(camera.formats.flatMap(\.secondaryNativeResolutionZoomFactors)).sorted()
    }

    /// 마지막 렌즈의 다섯 배까지. 뒤쪽 렌즈가 하나뿐이면(iPhone Air 등) 손실 없이 확대하는 지점을 마지막 렌즈로 친다.
    private func maximumZoom(for camera: AVCaptureDevice) -> CGFloat {
        let last = switchOvers(of: camera).last ?? (camera.position == .back ? nativeCrops(of: camera).last : nil) ?? 1
        return max(camera.minAvailableVideoZoomFactor, min(camera.maxAvailableVideoZoomFactor, last * 5))
    }

    private func zoomRange(of camera: AVCaptureDevice) -> ClosedRange<CGFloat> {
        let multiplier = camera.displayVideoZoomFactorMultiplier
        return (camera.minAvailableVideoZoomFactor * multiplier)...(maximumZoom(for: camera) * multiplier)
    }

    /// 화면 배율을 이 기기의 배율로 바꾼 값.
    private func deviceZoom(for device: AVCaptureDevice) -> CGFloat {
        min(max(displayZoom / displayScale(of: device), device.minAvailableVideoZoomFactor), device.maxAvailableVideoZoomFactor)
    }

    // MARK: 기기 조작

    private func withDevice(_ body: @escaping @Sendable (AVCaptureDevice) -> Void) {
        sessionQueue.async { [self] in lockDevice(body) }
    }

    /// sessionQueue에서만 부른다.
    private func lockDevice(_ body: (AVCaptureDevice) -> Void) {
        guard let device = input?.device, (try? device.lockForConfiguration()) != nil else { return }
        body(device)
        device.unlockForConfiguration()
    }

    func setZoom(_ factor: CGFloat, animated: Bool) {
        sessionQueue.async { [self] in
            guard let camera else { return }
            let range = zoomRange(of: camera)
            displayZoom = min(max(factor, range.lowerBound), range.upperBound)
            // 렌즈를 바꾸면 새 렌즈에 배율까지 맞춰진다.
            if (try? selectDevice(keepingLens: !animated)) == true { return }
            lockDevice { device in
                let target = deviceZoom(for: device)
                // 녹화 중에는 렌즈를 바꿀 수 없어서 요청한 배율에 못 미칠 수 있다. 화면에는 실제 배율을 보여 준다.
                let actual = target * displayScale(of: device)
                if abs(actual - displayZoom) > 0.01 {
                    displayZoom = actual
                    eventSink.yield(.zoomChanged(actual))
                }
                if animated {
                    device.ramp(toVideoZoomFactor: target, withRate: 12)
                } else {
                    if device.isRampingVideoZoom { device.cancelVideoZoomRamp() }
                    device.videoZoomFactor = target
                }
                // 초광각까지 줄이면 매크로 설정은 의미가 없으니 처음으로 돌린다.
                if isMacroOff, let wide = switchOvers(of: device).first, target < wide { applyMacro(true, to: device) }
                reportMacro(for: device, zoom: target)
            }
        }
    }

    func setMacro(_ enabled: Bool) {
        withDevice { [self] device in
            applyMacro(enabled, to: device)
            reportMacro(for: device, zoom: device.videoZoomFactor)
        }
    }

    /// 기기는 이미 잠겨 있어야 한다.
    private func applyMacro(_ enabled: Bool, to device: AVCaptureDevice) {
        isMacroOff = !enabled
        guard device.primaryConstituentDeviceSwitchingBehavior != .unsupported else { return }
        device.setPrimaryConstituentDeviceSwitchingBehavior(
            enabled ? .auto : .restricted, restrictedSwitchingBehaviorConditions: []
        )
        if !enabled, let wide = switchOvers(of: device).first, device.videoZoomFactor >= wide {
            // 렌즈 선택은 배율이 전환점을 지날 때 다시 일어난다.
            let zoom = device.videoZoomFactor
            device.videoZoomFactor = max(wide - 0.01, device.minAvailableVideoZoomFactor)
            device.videoZoomFactor = zoom
        }
    }

    private func reportMacro(for device: AVCaptureDevice, zoom: CGFloat) {
        // 초점을 맞출 수 있는 초광각이 있어야 매크로가 된다.
        guard let wide = switchOvers(of: device).first, zoom >= wide,
              let ultraWide = device.constituentDevices.first(where: { $0.deviceType == .builtInUltraWideCamera }),
              ultraWide.isFocusModeSupported(.autoFocus)
        else { return _ = eventSink.yield(.macro(.unavailable)) }
        if isMacroOff {
            eventSink.yield(.macro(.off))
        } else {
            let usesUltraWide = device.activePrimaryConstituent?.deviceType == .builtInUltraWideCamera
            eventSink.yield(.macro(usesUltraWide ? .on : .unavailable))
        }
    }

    /// 직접 정한 값은 화면을 짚어도 바꾸지 않는다.
    func focus(at point: CGPoint, locked: Bool) {
        withDevice { [self] device in
            focusBias = 0
            if controls.lensPosition == nil {
                if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = point }
                if device.isFocusModeSupported(.autoFocus) { device.focusMode = .autoFocus }
            }
            if !controls.locksExposure {
                if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = point }
                let exposure: AVCaptureDevice.ExposureMode = locked ? .autoExpose : .continuousAutoExposure
                if device.isExposureModeSupported(exposure) { device.exposureMode = exposure }
            }
            if controls.locksExposure { applyExposure(to: device) } else { applyBias(to: device) }
            // 고정했을 때는 화면이 바뀌어도 초점을 풀지 않는다.
            device.isSubjectAreaChangeMonitoringEnabled = !locked
        }
    }

    private func resetFocus(on device: AVCaptureDevice) {
        focusBias = 0
        applyFocus(to: device)
        applyExposure(to: device)
    }

    func setExposureBias(_ bias: Float) {
        withDevice { [self] device in
            focusBias = bias
            if controls.locksExposure { applyExposure(to: device) } else { applyBias(to: device) }
        }
    }

    // MARK: 직접 정한 값. 아래의 apply 함수는 모두 기기를 잠근 뒤에 부른다.

    func setControls(_ next: ManualControls) {
        sessionQueue.async { [self] in
            let previous = controls
            guard next != previous else { return }
            if !next.locksExposure {
                meteredExposure = nil
            } else if meteredExposure == nil, let device = input?.device {
                meteredExposure = brightness(of: device)
            }
            controls = next
            // 렌즈를 바꾸면 새 렌즈에 모든 값이 다시 적용된다.
            if (try? selectDevice(keepingLens: true)) == true { return }
            lockDevice { device in
                // 초점을 직접 정하거나 자동으로 되돌리면 짚어 둔 초점과 고정이 풀린다. 화면의 표시도 함께 지운다.
                if (next.lensPosition == nil) != (previous.lensPosition == nil) || (previous.locksExposure && !next.locksExposure) {
                    device.isSubjectAreaChangeMonitoringEnabled = true
                    resetFocus(on: device)
                    eventSink.yield(.focusReset)
                }
                if next.lensPosition != previous.lensPosition { applyFocus(to: device) }
                if next.temperature != previous.temperature { applyWhiteBalance(to: device) }
                if next.shutter != previous.shutter, current?.mode == .photo { applyPhotoFrameRates(to: device) }
                if next.locksExposure || previous.locksExposure {
                    applyExposure(to: device)
                } else if next.exposureBias != previous.exposureBias {
                    applyBias(to: device)
                }
            }
        }
    }

    private func applyFocus(to device: AVCaptureDevice) {
        if let position = controls.lensPosition, device.isLockingFocusWithCustomLensPositionSupported {
            device.setFocusModeLocked(lensPosition: min(max(position, 0), 1))
        } else {
            if device.isFocusPointOfInterestSupported { device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5) }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
        }
    }

    private func applyWhiteBalance(to device: AVCaptureDevice) {
        if let temperature = controls.temperature, device.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
            let wanted = device.deviceWhiteBalanceGains(for: .init(temperature: temperature, tint: 0))
            // 기기가 받는 범위를 벗어난 값을 넣으면 앱이 종료된다.
            func clamped(_ gain: Float) -> Float { min(max(gain, 1), device.maxWhiteBalanceGain) }
            device.setWhiteBalanceModeLocked(with: .init(
                redGain: clamped(wanted.redGain), greenGain: clamped(wanted.greenGain), blueGain: clamped(wanted.blueGain)
            ))
        } else if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
            device.whiteBalanceMode = .continuousAutoWhiteBalance
        }
    }

    private var totalBias: Float { controls.exposureBias + focusBias }

    private func applyBias(to device: AVCaptureDevice) {
        device.setExposureTargetBias(min(max(totalBias, device.minExposureTargetBias), device.maxExposureTargetBias))
    }

    private func applyExposure(to device: AVCaptureDevice, setsBias: Bool = true) {
        if setsBias { applyBias(to: device) }
        guard controls.locksExposure, device.isExposureModeSupported(.custom) else {
            if device.isExposurePointOfInterestSupported { device.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5) }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            return
        }
        let format = device.activeFormat
        let duration = controls.shutter.map { seconds in
            let longest = min(format.maxExposureDuration, device.activeVideoMaxFrameDuration)
            return min(max(CMTime(seconds: seconds, preferredTimescale: 1_000_000), format.minExposureDuration), longest)
        }
        if #available(iOS 27.0, *) {
            // 정한 값만 고정하고 나머지는 카메라가 밝기에 맞춰 계속 바꾼다.
            let aperture = controls.aperture.map { min(max($0, format.minLensAperture), format.maxLensAperture) }
                ?? AVCaptureDevice.autoLensAperture
            let time = duration ?? AVCaptureDevice.autoExposureDuration
            if format.supportsExposureModeCustom(lensAperture: aperture, duration: time, iso: AVCaptureDevice.autoISO) {
                device.setExposureModeCustom(
                    lensAperture: aperture, duration: time, iso: AVCaptureDevice.autoISO, completionHandler: nil
                )
                return
            }
        }
        guard let duration, let metered = meteredExposure ?? brightness(of: device) else { return }
        let gain = metered * pow(2, Double(totalBias)) * pow(Double(device.lensAperture), 2) / duration.seconds
        let iso = min(max(Float(gain), format.minISO), format.maxISO)
        device.setExposureModeCustom(duration: duration, iso: iso, completionHandler: nil)
    }

    /// 센서가 모으는 빛의 양. 노출 보정을 뺀 값이라 렌즈나 셔터 속도가 달라도 비교할 수 있다.
    private func brightness(of device: AVCaptureDevice) -> Double? {
        let value = Double(device.iso) * device.exposureDuration.seconds
            / pow(Double(device.lensAperture), 2) / pow(2, Double(totalBias))
        return value.isFinite && value > 0 ? value : nil
    }

    func readings() async -> CameraReadings? {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [self] in
                continuation.resume(returning: input.map { input in
                    CameraReadings(
                        lens: activeLens, lensPosition: input.device.lensPosition,
                        shutter: input.device.exposureDuration.seconds, aperture: input.device.lensAperture
                    )
                })
            }
        }
    }

    func histogram() async -> [Float]? {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [self] in
                guard session.isRunning, current?.mode == .photo else { return continuation.resume(returning: nil) }
                frameQueue.async { [self] in histogramRequests.append(continuation) }
            }
        }
    }

    private func answerHistogramRequests(with bins: [Float]?) {
        let pending = histogramRequests
        histogramRequests = []
        pending.forEach { $0.resume(returning: bins) }
    }

    func setTorch(_ on: Bool) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            sessionQueue.async { [self] in
                applyTorch(on)
                continuation.resume()
            }
        }
    }

    private func applyTorch(_ on: Bool) {
        // 렌즈 하나만 쓰는 동안 그 렌즈에 조명이 없으면 원래 카메라의 조명을 켠다.
        guard let device = [input?.device, camera].compactMap(\.self).first(where: \.hasTorch),
              device.isTorchAvailable || !on,
              (try? device.lockForConfiguration()) != nil else { return }
        defer { device.unlockForConfiguration() }
        if on {
            try? device.setTorchModeOn(level: AVCaptureDevice.maxAvailableTorchLevel)
        } else {
            device.torchMode = .off
        }
    }

    func isSceneDark() async -> Bool {
        await withCheckedContinuation { continuation in
            frameQueue.async { [self] in continuation.resume(returning: (sceneBrightness ?? 5) < 0) }
        }
    }

    // MARK: 사진

    func grabFrame(_ options: FrameOptions) async throws -> StillFrame {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [self] in
                let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
                let request = Request(
                    id: UUID(),
                    options: options,
                    rotation: angle - (frameOutput.connection(with: .video)?.videoRotationAngle ?? 0),
                    continuation: continuation
                )
                frameQueue.async { [self] in requests.append(request) }
                // 전화 등으로 프레임이 끊기면 영원히 기다리지 않는다.
                frameQueue.asyncAfter(deadline: .now() + 2) { [self] in
                    guard let index = requests.firstIndex(where: { $0.id == request.id }) else { return }
                    requests.remove(at: index).continuation.resume(throwing: CameraError.notRunning)
                }
            }
        }
    }

    private func failAllRequests() {
        let pending = requests
        requests = []
        pending.forEach { $0.continuation.resume(throwing: CameraError.notRunning) }
        answerHistogramRequests(with: nil)
    }

    private func still(from buffer: CVPixelBuffer, metadata: [String: Any], request: Request) throws -> StillFrame {
        let crop = FrameGeometry.cropRect(
            width: CVPixelBufferGetWidth(buffer),
            height: CVPixelBufferGetHeight(buffer),
            aspect: request.options.aspect
        )
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        // 즉시 렌더링해서 카메라 버퍼를 붙잡아 두지 않는다. 붙잡으면 연속 촬영 때 프레임이 끊긴다.
        guard let image = imageContext.createCGImage(
            CIImage(cvPixelBuffer: buffer), from: crop, format: .RGBA8, colorSpace: colorSpace, deferred: false
        ) else { throw CameraError.encodingFailed }
        return StillFrame(
            image: image,
            orientation: FrameGeometry.orientation(rotation: request.rotation, mirrored: request.options.mirrored),
            metadata: metadata
        )
    }

    // MARK: 비디오

    func record(_ options: RecordingOptions) async throws -> RecordedClip {
        try await withCheckedThrowingContinuation { continuation in
            sessionQueue.async { [self] in
                guard session.isRunning, recording == nil,
                      let connection = movieOutput.connection(with: .video), connection.isActive
                else { return continuation.resume(throwing: CameraError.notRunning) }

                let angle = rotationCoordinator?.videoRotationAngleForHorizonLevelCapture ?? 90
                if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = options.mirrored
                }
                let codec: AVVideoCodecType = options.prefersCompatibility ? .h264 : .hevc
                if movieOutput.availableVideoCodecTypes.contains(codec) {
                    movieOutput.setOutputSettings([AVVideoCodecKey: codec], for: connection)
                }
                movieOutput.maxRecordedDuration = options.maxDuration.map { CMTime(seconds: $0, preferredTimescale: 600) } ?? .invalid
                // 저장 공간이 바닥나기 전에 멈춰서 찍던 영상을 지킨다.
                movieOutput.minFreeDiskSpaceLimit = 300 * 1024 * 1024

                recording = continuation
                wantsRecordingToStop = false
                movieOutput.startRecording(to: options.url, recordingDelegate: self)
            }
        }
    }

    func stopRecording() { sessionQueue.async { [self] in finishRecording() } }

    private func finishRecording() {
        guard recording != nil else { return }
        // 시작 직후에는 아직 녹화 중이 아니라서 멈추라는 요청이 무시된다. 시작을 알릴 때 다시 확인한다.
        wantsRecordingToStop = true
        if movieOutput.isRecording { movieOutput.stopRecording() }
    }

    // MARK: 관찰

    private func observeSession() {
        let center = NotificationCenter.default
        center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] note in
            let reason = (note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int)
                .flatMap(AVCaptureSession.InterruptionReason.init)
            self?.eventSink.yield(.interrupted(needsFullScreen: reason == .videoDeviceNotAvailableWithMultipleForegroundApps))
        }
        center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
            guard let self else { return }
            sessionQueue.async { [self] in
                hasFailedToRestart = false
                restart()
            }
        }
        center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] _ in
            guard let self else { return }
            sessionQueue.async { [self] in restart() }
        }
    }

    /// 꺼져 있으면 다시 켜고 결과를 알린다. 통화 중에는 켜기에 실패할 때마다 오류 알림이 와서, 한 번만 시도한다.
    private func restart() {
        guard wantsRunning else { return }
        if !session.isRunning, !hasFailedToRestart {
            session.startRunning()
            hasFailedToRestart = !session.isRunning
        }
        // 다시 끊겼으면 위의 알림이 까닭까지 전했다. 여기서 또 알리면 그 까닭을 덮어쓴다.
        if session.isRunning { eventSink.yield(.resumed) } else if !session.isInterrupted { eventSink.yield(.failed) }
    }

    private func observeSubjectArea(of device: AVCaptureDevice) {
        if let subjectObserver { NotificationCenter.default.removeObserver(subjectObserver) }
        subjectObserver = NotificationCenter.default.addObserver(
            forName: AVCaptureDevice.subjectAreaDidChangeNotification, object: device, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            withDevice { [self] device in resetFocus(on: device) }
            eventSink.yield(.focusReset)
        }
    }

    private func observeLens(of device: AVCaptureDevice) {
        lensObservation = device.observe(\.activePrimaryConstituent, options: [.new]) { [weak self] _, _ in
            guard let self else { return }
            sessionQueue.async { [self] in
                guard let device = input?.device else { return }
                reportMacro(for: device, zoom: device.videoZoomFactor)
            }
        }
    }

    /// 뜨거워지면 사진 모드의 프레임을 낮추고, 식으면 되돌린다. 비디오는 고른 프레임이 바뀌면 안 되므로 그대로 둔다.
    private func observeHeat(of device: AVCaptureDevice) {
        heatObservation = device.observe(\.systemPressureState, options: [.new]) { [weak self] _, _ in
            guard let self else { return }
            sessionQueue.async { [self] in
                guard current?.mode == .photo else { return }
                lockDevice { applyPhotoFrameRates(to: $0) }
            }
        }
    }

    /// 카메라 컨트롤이 있는 아이폰에서 배율과 노출을 조절한다.
    private func installHardwareControls(for device: AVCaptureDevice) {
        guard session.supportsControls else { return }
        session.controls.forEach { session.removeControl($0) }
        let scale = displayScale(of: device)
        let zoom = AVCaptureSystemZoomSlider(device: device) { [weak self] factor in
            guard let self else { return }
            sessionQueue.async { [self] in displayZoom = factor * scale }
            eventSink.yield(.zoomChanged(factor * scale))
        }
        let exposure = AVCaptureSystemExposureBiasSlider(device: device) { [weak self] bias in
            guard let self else { return }
            // 카메라에는 이미 적용된 값이다. 기억해 두지 않으면 초점이 풀릴 때 0으로 돌아간다.
            sessionQueue.async { [self] in
                controls.exposureBias = bias
                focusBias = 0
                // 셔터 속도를 직접 정했으면 ISO로 밝기를 맞춘다.
                if controls.locksExposure { lockDevice { applyExposure(to: $0, setsBias: false) } }
            }
            eventSink.yield(.exposureChanged(bias))
        }
        for control in [zoom, exposure] as [AVCaptureControl] where session.canAddControl(control) {
            session.addControl(control)
        }
        session.setControlsDelegate(self, queue: sessionQueue)
    }
}

private extension FormatCandidate {
    init(_ format: AVCaptureDevice.Format) {
        let size = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        let pixel: Pixel = switch CMFormatDescriptionGetMediaSubType(format.formatDescription) {
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: .fullRange
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange: .videoRange
        default: .other
        }
        self.init(
            width: Int(max(size.width, size.height)), height: Int(min(size.width, size.height)),
            maxFrameRate: format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0,
            pixel: pixel, isBinned: format.isVideoBinned
        )
    }
}

private extension AVCaptureDevice {
    var lensKind: LensKind? {
        switch deviceType {
        case .builtInUltraWideCamera: .ultraWide
        case .builtInWideAngleCamera: .wide
        case .builtInTelephotoCamera: .telephoto
        default: nil
        }
    }

    var heat: CameraHeat {
        switch systemPressureState.level {
        case .serious: .high
        case .critical, .shutdown: .critical
        default: .normal
        }
    }

    func accepts(_ controls: ManualControls) -> Bool {
        (controls.lensPosition == nil || isLockingFocusWithCustomLensPositionSupported)
            && (controls.temperature == nil || isLockingWhiteBalanceWithCustomDeviceGainsSupported)
            && (!controls.locksExposure || isExposureModeSupported(.custom))
    }

    var apertureStops: [Float] {
        guard #available(iOS 27.0, *), isExposureModeSupported(.custom),
              activeFormat.minLensAperture < activeFormat.maxLensAperture else { return [] }
        return activeFormat.recommendedLensApertureStops
    }

    var hasVariableAperture: Bool { apertureStops.count > 1 }
}

extension CaptureSessionEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        frameCount &+= 1
        let isSampling = frameCount.isMultiple(of: 15)
        guard isSampling || !requests.isEmpty || !histogramRequests.isEmpty else { return }
        if !histogramRequests.isEmpty {
            answerHistogramRequests(with: CMSampleBufferGetImageBuffer(sampleBuffer).flatMap(Histogram.luma))
        }
        guard isSampling || !requests.isEmpty else { return }

        let metadata = CMCopyDictionaryOfAttachments(
            allocator: nil, target: sampleBuffer, attachmentMode: kCMAttachmentMode_ShouldPropagate
        ) as? [String: Any] ?? [:]
        if isSampling, let exif = metadata[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            sceneBrightness = exif[kCGImagePropertyExifBrightnessValue as String] as? Double
        }

        guard !requests.isEmpty, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let request = requests.removeFirst()
        request.continuation.resume(with: Result { try still(from: buffer, metadata: metadata, request: request) })
    }
}

extension CaptureSessionEngine: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        eventSink.yield(.recordingStarted)
        sessionQueue.async { [self] in if wantsRecordingToStop { movieOutput.stopRecording() } }
    }

    func fileOutput(
        _ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection], error: (any Error)?
    ) {
        // 시간 제한이나 전화로 멈춰도 오류로 오지만, 그때까지의 영상은 온전하다.
        let failure = error as NSError?
        let isUsable = failure == nil || failure?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool == true
        let reachedLimit = failure?.domain == AVFoundationErrorDomain
            && failure?.code == AVError.Code.maximumDurationReached.rawValue
        sessionQueue.async { [self] in
            recording?.resume(with: isUsable
                ? .success(RecordedClip(url: outputFileURL, reachedLimit: reachedLimit))
                : .failure(CameraError.recordingFailed))
            recording = nil
        }
    }
}

extension CaptureSessionEngine: AVCaptureSessionControlsDelegate {
    func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}
    func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {}
    func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {}
}
