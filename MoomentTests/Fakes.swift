import AVFoundation
import UIKit
import UniformTypeIdentifiers
@testable import Mooment

/// 버튼을 눌러 시작한 일은 끝을 기다릴 수 없어서, 결과가 나타날 때까지 잠깐씩 기다린다.
@MainActor
func waitUntil(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<200 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}

func freshDefaults() -> UserDefaults { MemoryDefaults() }

/// 모델은 시작할 때 사본 폴더를 비운다. 동시에 도는 테스트가 서로의 파일을 지우지 않게 폴더를 따로 쓴다.
func freshFolder() -> URL { .temporaryDirectory.appending(path: UUID().uuidString) }

/// 파일로 남기지 않는 저장소. 테스트마다 파일을 만들면 여러 번 돌린 시뮬레이터가 어느 앱의 설정도 저장하지 못하게 된다.
private final class MemoryDefaults: UserDefaults, @unchecked Sendable {
    private var values: [String: Any] = [:]

    init() { super.init(suiteName: nil)! }

    override func object(forKey key: String) -> Any? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func set(_ value: Int, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

func makeFrame(width: Int = 400, height: Int = 300, orientation: CGImagePropertyOrientation = .right) -> StillFrame {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
    )!
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return StillFrame(image: context.makeImage()!, orientation: orientation, metadata: [:])
}

/// 테스트에서는 한 번에 한 곳에서만 만지므로 잠그지 않는다.
final class FakeEngine: CameraEngine, @unchecked Sendable {
    let events: AsyncStream<CameraEvent>
    let sink: AsyncStream<CameraEvent>.Continuation
    var failsToGrab = false
    var failsToStart = false
    var isInterrupted = false
    var isDark = false
    var recordingResult: Result<Bool, any Error> = .success(false)
    private(set) var isRunning = false
    private(set) var configurations: [CameraConfiguration] = []
    private(set) var torchChanges: [Bool] = []
    private(set) var lastOptions: FrameOptions?
    private(set) var lastRecording: RecordingOptions?
    private(set) var stopRequests = 0
    private(set) var controls: [ManualControls] = []
    private(set) var focusRequests = 0
    var apertureStops: [Float] = []

    /// 카메라를 바꾸는 데 걸리는 시간.
    var startDelay: Duration?

    init() { (events, sink) = AsyncStream.makeStream() }

    @MainActor var preview: PreviewSource { .image(UIImage()) }
    @MainActor func attach(_ preview: AVCaptureVideoPreviewLayer) {}

    func start(_ configuration: CameraConfiguration) async throws -> LensInfo {
        if let startDelay { try? await Task.sleep(for: startDelay) }
        if failsToStart { throw CameraError.notRunning }
        isRunning = true
        configurations.append(configuration)
        return LensInfo(
            position: configuration.position, mode: configuration.mode, zoomStops: [0.5, 1, 2], zoomRange: 0.5...10,
            hasTorch: configuration.position == .back, exposureRange: -2...2,
            lenses: [LensStep(kind: .ultraWide, zoom: 0.5), LensStep(kind: .wide, zoom: 1)],
            supportsManualFocus: configuration.position == .back, supportsWhiteBalance: true,
            shutterStops: ManualControls.shutterStops, apertureStops: apertureStops, photoMegapixels: 12,
            videoQualities: [.hd30, .uhd30], activeQuality: configuration.mode == .video ? configuration.quality : nil,
            isInterrupted: isInterrupted
        )
    }

    func stop() { isRunning = false }

    /// 여러 장을 한꺼번에 찍는 테스트가 있어서, 기록하는 일은 한곳에서만 한다.
    @MainActor func grabFrame(_ options: FrameOptions) async throws -> StillFrame {
        lastOptions = options
        if failsToGrab { throw CameraError.notRunning }
        return makeFrame()
    }

    func record(_ options: RecordingOptions) async throws -> RecordedClip {
        lastRecording = options
        let reachedLimit = try recordingResult.get()
        try Data([0]).write(to: options.url)
        return RecordedClip(url: options.url, reachedLimit: reachedLimit)
    }

    func stopRecording() { stopRequests += 1 }
    func setZoom(_ factor: CGFloat, animated: Bool) {}
    func setMacro(_ enabled: Bool) {}
    func focus(at point: CGPoint, locked: Bool) { focusRequests += 1 }
    func setExposureBias(_ bias: Float) {}
    func setControls(_ controls: ManualControls) { self.controls.append(controls) }
    func readings() async -> CameraReadings? { nil }
    func histogram() async -> [Float]? { nil }
    @MainActor func setTorch(_ on: Bool) async { torchChanges.append(on) }
    func isSceneDark() async -> Bool { isDark }
}

@MainActor
final class FakeAds: RewardedAds {
    var result = AdResult.earned
    private(set) var preloads = 0
    func preload() { preloads += 1 }
    func show() async -> AdResult { result }
}

actor FakeLibrary: PhotoSaving {
    private var error: (any Error)?
    private var access = LibraryAccess.granted
    private var isHeld = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private(set) var saved: [UTType] = []
    private(set) var savedVideos: [URL] = []
    private(set) var accessRequests = 0
    func fail(with error: (any Error)?) { self.error = error }
    func set(_ access: LibraryAccess) { self.access = access }
    /// `release()`를 부를 때까지 권한 확인과 저장이 끝나지 않는다.
    func hold() { isHeld = true }
    func release() {
        isHeld = false
        held.forEach { $0.resume() }
        held = []
    }
    var isWaiting: Bool { !held.isEmpty }

    func requestAccess() async -> LibraryAccess {
        accessRequests += 1
        if isHeld { await withCheckedContinuation { held.append($0) } }
        return access
    }
    func save(_ data: Data, type: UTType) async throws {
        if isHeld { await withCheckedContinuation { held.append($0) } }
        if let error { throw error }
        saved.append(type)
    }
    func saveVideo(at url: URL) async throws {
        if let error { throw error }
        savedVideos.append(url)
    }
}

@MainActor
final class FakeHost: HostActivity {
    private(set) var isSaving = false
    func keepScreenOn(_ isOn: Bool) {}
    func beginSaving() { isSaving = true }
    func endSaving() { isSaving = false }
}
