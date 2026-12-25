import AVFoundation

/// 화면이 돌거나 접혀도 미리보기와 아이콘이 바로 서 있게 한다.
///
/// 아이패드와 아이폰 Duo는 창의 방향이 바뀌고, 카메라 센서가 놓인 방향도 기종마다 다르다. 각도를 직접 계산하지 않고
/// `RotationCoordinator`에 묻는다. 미리보기 각도는 레이어가 화면에 붙은 뒤에만 잴 수 있다.
@MainActor
final class PreviewRotation {
    private typealias Coordinator = AVCaptureDevice.RotationCoordinator

    private let report: @Sendable (CameraEvent) -> Void
    private weak var layer: AVCaptureVideoPreviewLayer?
    private var device: AVCaptureDevice?
    /// 아이콘의 각도를 재는 카메라.
    private var reference: AVCaptureDevice?
    private var preview: Coordinator?
    private var icons: Coordinator?
    private var observations: [NSKeyValueObservation] = []

    nonisolated init(report: @escaping @Sendable (CameraEvent) -> Void) { self.report = report }

    func follow(_ layer: AVCaptureVideoPreviewLayer) {
        self.layer = layer
        restart()
    }

    func follow(_ device: AVCaptureDevice, reference: AVCaptureDevice) {
        // 같은 카메라여도 연결은 새것일 수 있다.
        guard device != self.device || reference != self.reference else { return update() }
        self.device = device
        self.reference = reference
        restart()
    }

    private func restart() {
        observations = []
        guard let layer, let device, let reference else { return }
        let preview = Coordinator(device: device, previewLayer: layer)
        let icons = Coordinator(device: reference, previewLayer: layer)
        self.preview = preview
        self.icons = icons
        // 값이 바뀐 것은 메인 큐로 알려 온다.
        let onChange: @Sendable (Coordinator, NSKeyValueObservedChange<CGFloat>) -> Void = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.update() }
        }
        observations = [
            preview.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new], changeHandler: onChange),
            icons.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new], changeHandler: onChange),
            icons.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new], changeHandler: onChange),
        ]
        update()
    }

    private func update() {
        guard let layer, let device, let preview, let icons else { return }
        let angle = preview.videoRotationAngleForHorizonLevelPreview
        if let connection = layer.connection, connection.videoRotationAngle != angle,
           connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
        let size = CMVideoFormatDescriptionGetDimensions(device.activeFormat.formatDescription)
        report(.previewTurned(isLandscape: Self.isLandscape(width: size.width, height: size.height, angle: angle)))
        report(.rotated(degrees: Self.iconRotation(
            preview: icons.videoRotationAngleForHorizonLevelPreview, capture: icons.videoRotationAngleForHorizonLevelCapture
        )))
    }

    /// 센서가 내보내는 프레임을 `angle`만큼 돌렸을 때 가로로 긴지.
    nonisolated static func isLandscape(width: Int32, height: Int32, angle: CGFloat) -> Bool {
        let isTurned = Int((angle / 90).rounded()) % 2 != 0
        return isTurned ? height > width : width > height
    }

    /// 화면에 붙은 아이콘을 실제 위쪽으로 세우는 각도. 창이 기기를 따라 돌면 0이다.
    nonisolated static func iconRotation(preview: CGFloat, capture: CGFloat) -> Double {
        let difference = (Double(preview - capture) + 540).truncatingRemainder(dividingBy: 360) - 180
        return difference
    }
}
