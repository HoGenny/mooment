import AVFoundation
import CoreGraphics
import ImageIO
import UIKit

enum CameraPosition: Sendable { case back, front }

enum CaptureMode: CaseIterable, Sendable {
    case video, photo

    var label: String { self == .video ? String(localized: "비디오") : String(localized: "사진") }
}

enum VideoQuality: String, CaseIterable, Sendable {
    case hd30, hd60, uhd30, uhd60

    var width: Int { self == .hd30 || self == .hd60 ? 1920 : 3840 }
    var frameRate: Int { self == .hd30 || self == .uhd30 ? 30 : 60 }
    var label: String { "\(width == 1920 ? "HD" : "4K")·\(frameRate)" }
}

/// 세션을 어떻게 켤지. 값이 같으면 다시 켜도 아무 일도 일어나지 않는다.
struct CameraConfiguration: Sendable, Equatable {
    var position: CameraPosition
    var mode: CaptureMode
    var quality: VideoQuality
    var recordsAudio: Bool
}

/// 현재 렌즈가 할 수 있는 것. 배율은 모두 화면에 보이는 값(0.5×, 1×, 2×…)이다.
struct LensInfo: Sendable, Equatable {
    var position: CameraPosition
    var mode: CaptureMode
    var zoomStops: [CGFloat]
    var zoomRange: ClosedRange<CGFloat>
    var hasTorch: Bool
    var exposureRange: ClosedRange<Float>
    /// 넓은 렌즈부터. 렌즈가 하나면 비어 있다.
    var lenses: [LensStep]
    var supportsManualFocus: Bool
    var supportsWhiteBalance: Bool
    /// 고를 수 있는 셔터 속도(초). 비어 있으면 바꿀 수 없다.
    var shutterStops: [Double]
    /// 고를 수 있는 조리개 f값. 조리개가 고정된 기기에서는 비어 있다.
    var apertureStops: [Float]
    /// 사진 한 장의 화소 수(백만).
    var photoMegapixels: Int
    /// 이 렌즈로 녹화할 수 있는 화질과, 실제로 적용된 화질.
    var videoQualities: [VideoQuality]
    var activeQuality: VideoQuality?
    /// 통화나 다른 앱 때문에 아직 화면이 나오지 않는다.
    var isInterrupted = false
}

struct FrameOptions: Sendable {
    var aspect: PhotoAspect
    var mirrored: Bool
}

struct RecordingOptions: Sendable {
    var url: URL
    var mirrored: Bool
    /// `true`면 H.264, 아니면 HEVC.
    var prefersCompatibility: Bool
    /// 이 시간이 지나면 저절로 멈춘다. `nil`이면 제한이 없다.
    var maxDuration: TimeInterval?
}

struct RecordedClip: Sendable {
    let url: URL
    let reachedLimit: Bool
}

/// 센서 방향 그대로인 이미지와, 바로 세우는 데 필요한 EXIF 방향.
struct StillFrame: @unchecked Sendable {
    let image: CGImage
    let orientation: CGImagePropertyOrientation
    /// ImageIO 형식의 촬영 정보(EXIF 등).
    let metadata: [String: Any]
}

/// 가까운 물체를 찍을 때 초광각 렌즈로 바꿔 초점을 맞추는 기능.
enum MacroState: Sendable { case unavailable, on, off }

enum CameraEvent: Sendable {
    /// `needsFullScreen`이면 아이패드에서 다른 앱과 화면을 나눠 써서 멈춘 것이다.
    case interrupted(needsFullScreen: Bool = false)
    case resumed
    case failed
    case recordingStarted
    case macro(MacroState)
    /// Camera Control처럼 화면 밖에서 배율이 바뀐 경우.
    case zoomChanged(CGFloat)
    /// Camera Control로 노출 보정을 바꾼 경우.
    case exposureChanged(Float)
    case focusReset
    /// 아이콘을 바로 세우기 위한 시계 방향 각도.
    case rotated(degrees: Double)
    /// 화면에 보이는 장면이 가로로 긴지.
    case previewTurned(isLandscape: Bool)
}

enum CameraError: Error { case noCamera, notRunning, encodingFailed, recordingFailed }

enum PreviewSource {
    case session(AVCaptureSession)
    case image(UIImage)
}

protocol CameraEngine: AnyObject, Sendable {
    @MainActor var preview: PreviewSource { get }
    /// 미리보기가 화면에 붙었을 때 부른다. 화면이 돌거나 접히면 장면을 바로 세운다.
    @MainActor func attach(_ preview: AVCaptureVideoPreviewLayer)
    var events: AsyncStream<CameraEvent> { get }

    func start(_ configuration: CameraConfiguration) async throws -> LensInfo
    /// 녹화 중이면 그때까지의 영상을 마무리하고 끈다.
    func stop()
    /// 셔터음 없이 현재 화면의 한 프레임을 가져온다.
    func grabFrame(_ options: FrameOptions) async throws -> StillFrame
    /// 녹화가 끝날 때까지 기다렸다가 결과를 돌려준다.
    func record(_ options: RecordingOptions) async throws -> RecordedClip
    func stopRecording()
    func setZoom(_ factor: CGFloat, animated: Bool)
    func setMacro(_ enabled: Bool)
    /// `point`는 센서 좌표계(0...1).
    func focus(at point: CGPoint, locked: Bool)
    /// 초점을 짚은 뒤 해 아이콘으로 더한 노출. 전체 노출 보정에 더해진다.
    func setExposureBias(_ bias: Float)
    func setControls(_ controls: ManualControls)
    func readings() async -> CameraReadings?
    /// 다음 프레임의 밝기 분포. 비디오에서는 프레임을 받지 않아서 `nil`이다.
    func histogram() async -> [Float]?
    func setTorch(_ on: Bool) async
    /// 자동 플래시가 켜져야 할 만큼 어두운지.
    func isSceneDark() async -> Bool
}

@MainActor
func makeCameraEngine() -> any CameraEngine {
    #if targetEnvironment(simulator)
    SimulatedCameraEngine()
    #else
    CaptureSessionEngine()
    #endif
}
