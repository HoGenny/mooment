#if targetEnvironment(simulator)
import AVFoundation
import Synchronization
import UIKit

/// 시뮬레이터에는 카메라가 없어서, 그려 둔 풍경을 카메라처럼 쓴다. 실제 기기 빌드에는 들어가지 않는다.
final class SimulatedCameraEngine: CameraEngine, @unchecked Sendable {
    let events: AsyncStream<CameraEvent>
    private let sink: AsyncStream<CameraEvent>.Continuation
    private let scenes: (portrait: UIImage, landscape: UIImage)
    private let sceneHistogram: [Float]
    private let isLandscape = Mutex(false)
    @MainActor private var windowObservation: NSKeyValueObservation?
    /// 뒤쪽 렌즈가 하나인 기종. 실제처럼 1×와 2×만 있고 매크로와 렌즈 선택이 없다.
    private let hasSingleLens: Bool

    /// iPhone Air, 17e, 16e와 아이패드. 나머지 시뮬레이터는 모든 기능을 볼 수 있게 렌즈가 셋인 기종처럼 동작한다.
    private static let singleLensModels = ["iPhone18,4", "iPhone18,5", "iPhone17,5"]
    static let isSingleLensDevice: Bool = {
        let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? ""
        return singleLensModels.contains(model) || model.hasPrefix("iPad")
    }()
    private var scene: UIImage { isLandscape.withLock { $0 } ? scenes.landscape : scenes.portrait }

    @MainActor init(hasSingleLens: Bool = SimulatedCameraEngine.isSingleLensDevice) {
        self.hasSingleLens = hasSingleLens
        (events, sink) = AsyncStream.makeStream()
        scenes = (Self.drawScene(CGSize(width: 1512, height: 2016)), Self.drawScene(CGSize(width: 2016, height: 1512)))
        sceneHistogram = Self.histogram(of: scenes.portrait)
    }

    @MainActor var preview: PreviewSource { .image(scene) }

    /// 실제 카메라처럼 기기를 돌리면 장면도 가로나 세로가 된다.
    @MainActor func attach(_ preview: AVCaptureVideoPreviewLayer) {
        guard let window = (preview.delegate as? UIView)?.window?.windowScene else { return }
        windowObservation = window.observe(\.effectiveGeometry, options: [.initial, .new]) { [weak self] window, _ in
            MainActor.assumeIsolated { self?.follow(window) }
        }
    }

    @MainActor private func follow(_ window: UIWindowScene) {
        let isWide = window.effectiveGeometry.interfaceOrientation.isLandscape
        // 아이폰 Duo는 카메라가 있는 반쪽이 접었을 때 바로 선다. 펼치면 창은 가로여도 장면은 세로다.
        let isUnfolded = window.traitCollection.userInterfaceIdiom == .phone
            && min(window.coordinateSpace.bounds.width, window.coordinateSpace.bounds.height) > 600
        let next = isUnfolded ? !isWide : isWide && window.traitCollection.userInterfaceIdiom == .pad
        isLandscape.withLock { $0 = next }
        sink.yield(.previewTurned(isLandscape: next))
    }

    private let wantsRecordingToStop = Mutex(false)
    private let state = Mutex((controls: ManualControls(), zoom: CGFloat(1), isMacro: false))
    private let lenses = [
        LensStep(kind: .ultraWide, zoom: 0.5), LensStep(kind: .wide, zoom: 1), LensStep(kind: .telephoto, zoom: 4),
    ]

    func start(_ configuration: CameraConfiguration) async throws -> LensInfo {
        let isBack = configuration.position == .back
        return LensInfo(
            position: configuration.position,
            mode: configuration.mode,
            zoomStops: !isBack ? [] : hasSingleLens ? [1, 2] : [0.5, 1, 2, 4, 8],
            zoomRange: !isBack ? 1...5 : hasSingleLens ? 1...10 : 0.5...20,
            hasTorch: isBack,
            exposureRange: -2...2,
            lenses: isBack && !hasSingleLens ? lenses : [],
            supportsManualFocus: isBack,
            supportsWhiteBalance: true,
            shutterStops: ManualControls.shutterStops.filter { configuration.mode == .photo || $0 < 0.04 },
            apertureStops: isBack && !hasSingleLens ? [1.5, 1.8, 2, 2.4, 2.8, 3.4, 4] : [],
            photoMegapixels: 12,
            videoQualities: VideoQuality.allCases,
            activeQuality: configuration.mode == .video ? configuration.quality : nil
        )
    }

    func stop() { stopRecording() }
    func stopRecording() { wantsRecordingToStop.withLock { $0 = true } }

    func record(_ options: RecordingOptions) async throws -> RecordedClip {
        wantsRecordingToStop.withLock { $0 = false }
        sink.yield(.recordingStarted)
        let start = Date.now
        let limit = options.maxDuration ?? .infinity
        while !wantsRecordingToStop.withLock({ $0 }), Date.now.timeIntervalSince(start) < limit {
            try await Task.sleep(for: .milliseconds(50))
        }
        let length = Date.now.timeIntervalSince(start)
        try await writeMovie(to: options.url, length: max(length, 0.2))
        return RecordedClip(url: options.url, reachedLimit: length >= limit)
    }

    /// 멈춘 풍경으로 된 영상을 녹화한 시간만큼 만든다.
    private func writeMovie(to url: URL, length: TimeInterval) async throws {
        let scene = scene
        let isWide = scene.size.width > scene.size.height
        let width = isWide ? 1280 : 720, height = isWide ? 720 : 1280
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)

        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        guard let buffer, let image = scene.cgImage, writer.startWriting() else { throw CameraError.recordingFailed }
        CVPixelBufferLockBaseAddress(buffer, [])
        CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        )?.draw(image, in: isWide ? CGRect(x: 0, y: -120, width: 1280, height: 960) : CGRect(x: -120, y: 0, width: 960, height: 1280))
        CVPixelBufferUnlockBaseAddress(buffer, [])

        writer.startSession(atSourceTime: .zero)
        for time in [0, length - 0.1] {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer, withPresentationTime: CMTime(seconds: time, preferredTimescale: 600))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: length, preferredTimescale: 600))
        await writer.finishWriting()
        guard writer.status == .completed else { throw CameraError.recordingFailed }
    }

    func grabFrame(_ options: FrameOptions) async throws -> StillFrame {
        try await Task.sleep(for: .milliseconds(33))
        guard let source = scene.cgImage,
              let image = source.cropping(to: FrameGeometry.cropRect(
                  width: source.width, height: source.height, aspect: options.aspect
              ))
        else { throw CameraError.encodingFailed }
        return StillFrame(image: image, orientation: options.mirrored ? .upMirrored : .up, metadata: [:])
    }

    func setZoom(_ factor: CGFloat, animated: Bool) { state.withLock { $0.zoom = factor } }
    func setMacro(_ enabled: Bool) {
        state.withLock { $0.isMacro = enabled }
        sink.yield(.macro(enabled ? .on : .off))
    }
    /// 화면 아래쪽을 누르면 가까운 물체로 치고 매크로 버튼을 보여 준다.
    func focus(at point: CGPoint, locked: Bool) {
        let isMacro = !hasSingleLens && point.y > 0.6
        state.withLock { $0.isMacro = isMacro }
        sink.yield(.macro(isMacro ? .on : .unavailable))
    }
    func setControls(_ controls: ManualControls) { state.withLock { $0.controls = controls } }

    func readings() async -> CameraReadings? {
        let (controls, zoom, isMacro) = state.withLock { $0 }
        return CameraReadings(
            lens: hasSingleLens ? .wide : isMacro && zoom >= 1 ? .ultraWide : LensStep.lens(for: zoom, in: lenses, keeping: nil),
            lensPosition: controls.lensPosition ?? 0.79,
            shutter: controls.shutter ?? 1 / 125,
            aperture: controls.aperture ?? 1.8
        )
    }

    /// 풍경의 밝기 분포를 노출 보정만큼 옆으로 민다.
    func histogram() async -> [Float]? {
        try? await Task.sleep(for: .milliseconds(33))
        let shift = Int(state.withLock { $0.controls.exposureBias } * 8)
        return sceneHistogram.indices.map { index in
            let source = index - shift
            return sceneHistogram.indices.contains(source) ? sceneHistogram[source] : 0
        }
    }
    func setExposureBias(_ bias: Float) {}
    func setTorch(_ on: Bool) async {}
    func isSceneDark() async -> Bool { false }

    private static func histogram(of image: UIImage) -> [Float] {
        let width = 378, height = 504
        guard let image = image.cgImage, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return [] }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return [] }
        return Histogram.luma(
            UnsafeRawBufferPointer(start: data, count: width * height),
            width: width, height: height, bytesPerRow: width, step: 1
        )
    }

    @MainActor private static func drawScene(_ size: CGSize) -> UIImage {
        let y = size.height / 2016
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            func gradient(_ colors: [UIColor], in rect: CGRect) {
                let gradient = CGGradient(colorsSpace: nil, colors: colors.map(\.cgColor) as CFArray, locations: nil)!
                cg.saveGState()
                cg.clip(to: rect)
                cg.drawLinearGradient(gradient, start: rect.origin, end: CGPoint(x: rect.minX, y: rect.maxY), options: [])
                cg.restoreGState()
            }
            gradient([UIColor(red: 0.18, green: 0.30, blue: 0.52, alpha: 1), UIColor(red: 0.98, green: 0.72, blue: 0.52, alpha: 1)],
                     in: CGRect(x: 0, y: 0, width: size.width, height: 1300 * y))
            UIColor(red: 1, green: 0.93, blue: 0.78, alpha: 1).setFill()
            cg.fillEllipse(in: CGRect(x: size.width * 0.62, y: 820 * y, width: 220, height: 220))
            let ridges: [(CGFloat, UIColor)] = [
                (1060, UIColor(red: 0.42, green: 0.42, blue: 0.58, alpha: 1)),
                (1180, UIColor(red: 0.25, green: 0.29, blue: 0.44, alpha: 1)),
            ]
            for (index, ridge) in ridges.enumerated() {
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: 1400 * y))
                for x in stride(from: CGFloat(0), through: size.width, by: 12) {
                    let top = ridge.0 + sin(x / 170 + CGFloat(index) * 2) * 70 + sin(x / 61) * 18
                    path.addLine(to: CGPoint(x: x, y: top * y))
                }
                path.addLine(to: CGPoint(x: size.width, y: 1400 * y))
                ridge.1.setFill()
                path.fill()
            }
            gradient([UIColor(red: 0.55, green: 0.47, blue: 0.52, alpha: 1), UIColor(red: 0.10, green: 0.16, blue: 0.27, alpha: 1)],
                     in: CGRect(x: 0, y: 1300 * y, width: size.width, height: 716 * y))
        }
    }
}
#endif
