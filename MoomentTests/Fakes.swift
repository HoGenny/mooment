import Foundation
import UIKit
import UniformTypeIdentifiers
@testable import Mooment

func freshDefaults() -> UserDefaults {
    let name = "test-\(UUID().uuidString)"
    return UserDefaults(suiteName: name)!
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

    init() { (events, sink) = AsyncStream.makeStream() }

    @MainActor var preview: PreviewSource { .image(UIImage()) }

    func start(_ configuration: CameraConfiguration) async throws -> LensInfo {
        isRunning = true
        configurations.append(configuration)
        return LensInfo(
            position: configuration.position, mode: configuration.mode, zoomStops: [0.5, 1, 2], zoomRange: 0.5...10,
            hasTorch: configuration.position == .back, exposureRange: -2...2,
            lenses: [LensStep(kind: .ultraWide, zoom: 0.5), LensStep(kind: .wide, zoom: 1)],
            supportsManualFocus: configuration.position == .back, supportsWhiteBalance: true,
            shutterStops: ManualControls.shutterStops, apertureStops: apertureStops, photoMegapixels: 12,
            videoQualities: [.hd30, .uhd30], activeQuality: configuration.mode == .video ? configuration.quality : nil
        )
    }

    func stop() { isRunning = false }

    func grabFrame(_ options: FrameOptions) async throws -> StillFrame {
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
    func setTorch(_ on: Bool) async { torchChanges.append(on) }
    func isSceneDark() async -> Bool { false }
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
    private(set) var saved: [UTType] = []
    private(set) var savedVideos: [URL] = []
    func fail(with error: any Error) { self.error = error }
    func save(_ data: Data, type: UTType) async throws {
        if let error { throw error }
        saved.append(type)
    }
    func saveVideo(at url: URL) async throws {
        if let error { throw error }
        savedVideos.append(url)
    }
}
