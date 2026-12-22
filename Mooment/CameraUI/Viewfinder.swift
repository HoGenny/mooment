import SwiftUI

struct Viewfinder: View {
    @Environment(CameraModel.self) private var model
    let onSwipe: (Edge) -> Void
    @State private var pinchStart: CGFloat = 1
    @State private var biasStart: Float?
    @State private var blink = 0.0

    var body: some View {
        PreviewView(
            source: model.preview,
            onTap: { model.focus(at: $0, devicePoint: $1, locked: false) },
            onLongPress: { model.focus(at: $0, devicePoint: $1, locked: true) },
            onPinch: { scale, began in
                if began { pinchStart = model.zoom }
                model.setZoom(pinchStart * scale)
            },
            onVerticalDrag: { distance, began in
                if began || biasStart == nil { biasStart = model.focus?.bias ?? 0 }
                model.setExposureBias((biasStart ?? 0) + Float(distance / 120))
            },
            onSwipe: { edge in
                biasStart = nil
                // 초점이 잡혀 있으면 위아래로 미는 동작은 노출 조절이다.
                if model.focus != nil, edge == .top || edge == .bottom { return }
                onSwipe(edge)
            }
        )
        // 위에 겹친 셔터를 VoiceOver로 짚을 때 미리보기가 대신 잡히지 않게 한다.
        .accessibilityHidden(true)
        .overlay { if model.settings.showsGrid { GridLines().allowsHitTesting(false) } }
        .overlay(alignment: .topLeading) {
            if model.settings.showsHistogram, model.mode == .photo {
                HistogramView()
                    .padding(.leading, 8.5)
                    .padding(.top, model.previewAspect == .sixteenNine ? 56 : 8.5)
                    .allowsHitTesting(false)
            }
        }
        .overlay { focusMark }
        .overlay { Color.black.opacity(blink).allowsHitTesting(false) }
        .overlay { countdown }
        .overlay { if model.isReconfiguring { Rectangle().fill(.ultraThinMaterial).allowsHitTesting(false) } }
        .overlay { if model.status == .interrupted { interruption } }
        .clipped()
        .onChange(of: model.captureCount) {
            blink = 1
            withAnimation(.easeOut(duration: 0.28)) { blink = 0 }
        }
    }

    @ViewBuilder private var focusMark: some View {
        if let mark = model.focus {
            FocusIndicator(mark: mark).id(mark.id).allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    @ViewBuilder private var countdown: some View {
        if let seconds = model.countdown {
            Text(seconds, format: .number)
                .font(.system(size: 130, weight: .thin))
                .foregroundStyle(.white)
                .shadow(radius: 8)
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: seconds)
                .rotationEffect(.degrees(model.iconRotation))
                .allowsHitTesting(false)
        }
    }

    private var interruption: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Label("다른 앱이 카메라를 쓰고 있어요", systemImage: "video.slash")
                .font(.subheadline.weight(.medium))
        }
    }
}

private struct GridLines: View {
    var body: some View {
        GeometryReader { proxy in
            Path { path in
                for step in 1...2 {
                    let x = proxy.size.width * CGFloat(step) / 3, y = proxy.size.height * CGFloat(step) / 3
                    path.move(to: CGPoint(x: x, y: 0)); path.addLine(to: CGPoint(x: x, y: proxy.size.height))
                    path.move(to: CGPoint(x: 0, y: y)); path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                }
            }
            .stroke(.white.opacity(0.45), lineWidth: 0.5)
        }
    }
}

/// 초점 사각형과 노출 조절 해 아이콘.
private struct FocusIndicator: View {
    let mark: FocusMark
    @State private var isSettled = false
    @State private var isDimmed = false
    private let side: CGFloat = 76

    var body: some View {
        GeometryReader { proxy in
            let sunOnLeft = mark.point.x > proxy.size.width - 90
            ZStack {
                RoundedRectangle(cornerRadius: 2).strokeBorder(Color.brand, lineWidth: 1).frame(width: side, height: side)
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.brand)
                    .offset(x: sunOnLeft ? -58 : 58, y: CGFloat(-mark.bias) * 26)
            }
            .scaleEffect(isSettled ? 1 : 1.45)
            .opacity(isDimmed ? 0.5 : 1)
            .position(mark.point)

            if mark.isLocked {
                Text("AE/AF 고정")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.brand, in: .rect(cornerRadius: 4))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 14)
            }
        }
        .onAppear { withAnimation(.snappy(duration: 0.25)) { isSettled = true } }
        .task(id: mark.bias) {
            isDimmed = false
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { withAnimation { isDimmed = true } }
        }
    }
}
