import AVFoundation
import SwiftUI

/// 카메라 미리보기와 그 위의 터치. 화면 좌표를 센서 좌표로 바꾸는 일은 미리보기 레이어만 할 수 있다.
struct PreviewView: UIViewRepresentable {
    let source: PreviewSource
    /// 화면에 붙었을 때. 그 뒤에야 미리보기를 바로 세우는 각도를 잴 수 있다.
    let onAttach: (AVCaptureVideoPreviewLayer) -> Void
    /// `view`는 미리보기 안의 위치(0...1).
    let onTap: (_ view: CGPoint, _ device: CGPoint) -> Void
    let onLongPress: (_ view: CGPoint, _ device: CGPoint) -> Void
    let onPinch: (_ scale: CGFloat, _ began: Bool) -> Void
    /// 위로 끌면 양수.
    let onVerticalDrag: (_ distance: CGFloat, _ began: Bool) -> Void
    /// 손가락이 향한 쪽.
    let onSwipe: (Edge) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PreviewUIView {
        let view = PreviewUIView()
        view.onAttach = { [coordinator = context.coordinator] in coordinator.parent.onAttach($0) }
        if case .session(let session) = source { view.previewLayer.session = session }
        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: PreviewUIView, context: Context) {
        context.coordinator.parent = self
        if case .image(let image) = source { view.show(image) }
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: PreviewView
        init(_ parent: PreviewView) { self.parent = parent }

        func attach(to view: PreviewUIView) {
            let press = UILongPressGestureRecognizer(target: self, action: #selector(press(_:)))
            press.minimumPressDuration = 0.7
            view.addGestureRecognizer(press)
            view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
            view.addGestureRecognizer(UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:))))
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.maximumNumberOfTouches = 1
            view.addGestureRecognizer(pan)
        }

        @objc private func tap(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? PreviewUIView else { return }
            let point = gesture.location(in: view)
            parent.onTap(view.unitPoint(for: point), view.devicePoint(for: point))
        }

        @objc private func press(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let view = gesture.view as? PreviewUIView else { return }
            let point = gesture.location(in: view)
            parent.onLongPress(view.unitPoint(for: point), view.devicePoint(for: point))
        }

        @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
            guard gesture.state == .began || gesture.state == .changed else { return }
            parent.onPinch(gesture.scale, gesture.state == .began)
        }

        @objc private func pan(_ gesture: UIPanGestureRecognizer) {
            let moved = gesture.translation(in: gesture.view)
            switch gesture.state {
            case .began, .changed:
                if abs(moved.y) > abs(moved.x) { parent.onVerticalDrag(-moved.y, gesture.state == .began) }
            case .ended:
                guard max(abs(moved.x), abs(moved.y)) > 50 else { return }
                if abs(moved.x) > abs(moved.y) {
                    parent.onSwipe(moved.x < 0 ? .leading : .trailing)
                } else {
                    parent.onSwipe(moved.y < 0 ? .top : .bottom)
                }
            default: break
            }
        }
    }
}

final class PreviewUIView: UIView {
    override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    var onAttach: ((AVCaptureVideoPreviewLayer) -> Void)?
    private var imageView: UIImageView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        previewLayer.videoGravity = .resizeAspectFill
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onAttach?(previewLayer) }
    }

    func show(_ image: UIImage) {
        guard imageView == nil else {
            if imageView?.image !== image { imageView?.image = image }
            return
        }
        let view = UIImageView(image: image)
        view.contentMode = .scaleAspectFill
        view.frame = bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(view)
        imageView = view
    }

    func unitPoint(for point: CGPoint) -> CGPoint {
        CGPoint(x: point.x / max(bounds.width, 1), y: point.y / max(bounds.height, 1))
    }

    func devicePoint(for point: CGPoint) -> CGPoint {
        guard imageView == nil else { return unitPoint(for: point) }
        return previewLayer.captureDevicePointConverted(fromLayerPoint: point)
    }
}
