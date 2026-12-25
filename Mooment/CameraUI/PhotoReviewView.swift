import AVKit
import SwiftUI

/// 이번에 찍은 사진과 비디오를 넘겨 보고 공유한다.
struct PhotoReviewView: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.isLockedCamera) private var isLockedCamera
    @State private var selection: CapturedItem.ID?

    var body: some View {
        NavigationStack {
            TabView(selection: $selection) {
                ForEach(model.items) { item in
                    Group {
                        if item.isVideo { VideoPage(item: item) } else { PhotoPage(item: item) }
                    }
                    .tag(Optional(item.id))
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(.black)
            .ignoresSafeArea()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("닫기", systemImage: "chevron.left") { dismiss() }
                }
                ToolbarItem(placement: .principal) {
                    Text(current?.isSaved == false ? "사진 앱에 저장하지 못했어요" : "사진 앱에 저장됨")
                        .font(.footnote)
                        .foregroundStyle(current?.isSaved == false ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.secondary))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if let current, !isLockedCamera { ShareLink(item: current.url) }
                }
            }
        }
        .onAppear { selection = model.items.first?.id }
    }

    private var current: CapturedItem? {
        model.items.first { $0.id == selection } ?? model.items.first
    }
}

private struct VideoPage: View {
    let item: CapturedItem
    @State private var player: AVPlayer?

    var body: some View {
        VideoPlayer(player: player)
            .onAppear {
                // 녹화 뒤에 소리가 수화부로 나오지 않게 하고, 듣던 음악을 끊지 않는다.
                try? AVAudioSession.sharedInstance().setCategory(.playback, options: .mixWithOthers)
                let player = AVPlayer(url: item.url)
                // 사진 앱처럼 소리를 끈 채 바로 재생한다. 재생 화면에서 소리를 켜면 아이폰이 무음 모드여도 들린다.
                player.isMuted = true
                player.play()
                self.player = player
            }
            .onDisappear { player?.pause() }
            .accessibilityLabel("찍은 비디오")
    }
}

private struct PhotoPage: View {
    let item: CapturedItem
    @State private var image: UIImage?

    var body: some View {
        ZoomableImage(image: image ?? item.thumbnail)
            .task {
                let url = item.url
                image = await Task.detached(priority: .userInitiated) {
                    (try? Data(contentsOf: url)).flatMap { PhotoEncoder.thumbnail(from: $0, maxPixels: 3000) }
                }.value
            }
            .accessibilityLabel("찍은 사진")
    }
}

private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomingScrollView { ZoomingScrollView() }
    func updateUIView(_ view: ZoomingScrollView, context: Context) { view.imageView.image = image }

    final class ZoomingScrollView: UIScrollView, UIScrollViewDelegate {
        let imageView = UIImageView()
        private var fittedSize = CGSize.zero

        init() {
            super.init(frame: .zero)
            delegate = self
            maximumZoomScale = 5
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            imageView.contentMode = .scaleAspectFit
            addSubview(imageView)
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
            doubleTap.numberOfTapsRequired = 2
            addGestureRecognizer(doubleTap)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

        override func layoutSubviews() {
            super.layoutSubviews()
            // 화면을 돌리거나 접으면 확대를 풀고 새 크기에 맞춘다. 그대로 두면 사진이 옛 크기로 남는다.
            if fittedSize != bounds.size {
                fittedSize = bounds.size
                zoomScale = 1
            }
            if zoomScale == 1 { imageView.frame = bounds; contentSize = bounds.size }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
            guard zoomScale == 1 else { return setZoomScale(1, animated: true) }
            let point = gesture.location(in: imageView)
            let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
        }
    }
}
