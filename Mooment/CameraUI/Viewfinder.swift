import SwiftUI

struct Viewfinder: View {
    @Environment(CameraModel.self) private var model
    /// 아래쪽에서 버튼이 미리보기를 덮는 높이. 날짜가 버튼에 가리지 않게 그 위에 보여 준다.
    var controlsInset: CGFloat = 0
    /// 위쪽 아이콘과 글자가 미리보기를 덮는 높이. 덮지 않으면 0이다.
    var topInset: CGFloat = 0
    let onSwipe: (Edge) -> Void
    @State private var pinchStart: CGFloat = 1
    @State private var biasStart: Float?
    @State private var blink = 0.0

    var body: some View {
        PreviewView(
            source: model.preview,
            onAttach: { model.attachPreview($0) },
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
        .overlay { if model.settings.showsLevel, model.status == .running { LevelView().rotationEffect(.degrees(model.iconRotation)).allowsHitTesting(false) } }
        .overlay { if model.stampsDate, model.mode == .photo { DateStampGuide(rotation: model.iconRotation, bottomInset: controlsInset).allowsHitTesting(false) } }
        .overlay(alignment: .top) { if topInset > 0 { topShade } }
        .overlay(alignment: .topLeading) {
            if model.settings.showsHistogram, model.mode == .photo {
                HistogramView()
                    .padding(.leading, 8.5)
                    .padding(.top, max(topInset, 8.5))
                    .allowsHitTesting(false)
            }
        }
        .overlay { focusMark }
        .overlay { Color.black.opacity(blink).allowsHitTesting(false) }
        .overlay { countdown }
        .overlay { if model.isReconfiguring { Rectangle().fill(.ultraThinMaterial).allowsHitTesting(false) } }
        .overlay {
            switch model.status {
            case .interrupted:
                stopped(model.needsFullScreen ? "전체 화면으로 열면 다시 찍을 수 있어요" : "카메라가 잠시 멈췄어요", canRetry: false)
            case .unavailable: stopped("카메라를 켜지 못했어요", canRetry: true)
            default: EmptyView()
            }
        }
        .clipped()
        .onChange(of: model.captureCount) {
            // 연속 촬영에서 장마다 깜빡이면 눈에 부담이 된다. 첫 장만 깜빡이고, 그다음부터는 "촬영됨"과 셔터의 숫자로 알린다.
            guard model.burstCount ?? 1 <= 1 else { return }
            blink = 1
            withAnimation(.easeOut(duration: 0.28)) { blink = 0 }
        }
    }

    /// 위쪽 아이콘과 글자가 미리보기 위에 놓일 때, 하늘이나 흰 벽을 찍을 때도 읽히게 맨 위만 어둡게 한다.
    private var topShade: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.55), location: 0), .init(color: .black.opacity(0.48), location: 0.38),
                .init(color: .black.opacity(0.18), location: 0.72), .init(color: .clear, location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .frame(height: topInset + 60)
        .allowsHitTesting(false)
    }

    @ViewBuilder private var focusMark: some View {
        if let mark = model.focus {
            FocusIndicator(mark: mark, labelTop: max(topInset, 14))
                .id(mark.id).allowsHitTesting(false).accessibilityHidden(true)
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

    /// 카메라가 멈춘 까닭은 통화, 다른 앱, 발열 등 여러 가지라서 하나로 단정하지 않는다.
    private func stopped(_ message: LocalizedStringKey, canRetry: Bool) -> some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 14) {
                Label(message, systemImage: "video.slash").font(.subheadline.weight(.medium)).padding(.horizontal, 20)
                if canRetry {
                    Button("다시 시도") { Task { await model.activate() } }
                        .buttonStyle(.bordered)
                        .tint(.brand)
                }
            }
        }
    }
}

/// 사진에 찍힐 날짜를 미리 보여 준다. 폰을 눕히면 사진에서처럼 바로 선 방향의 오른쪽 아래로 옮겨 간다.
private struct DateStampGuide: View {
    let rotation: Double
    let bottomInset: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: proxy.size.width, height: proxy.size.height - bottomInset)
            let isSideways = abs(sin(rotation * .pi / 180)) > 0.5
            let short = min(proxy.size.width, proxy.size.height)
            TimelineView(.everyMinute) { context in
                let path = DateStamp.path(for: DateStamp.text(for: context.date), height: short * DateStamp.heightRatio)
                Path(path)
                    .fill(Color(cgColor: DateStamp.color))
                    .frame(width: path.boundingBoxOfPath.maxX, height: short * DateStamp.heightRatio)
                    .shadow(color: Color(cgColor: DateStamp.color).opacity(0.6), radius: 2)
                    .padding(short * DateStamp.marginRatio)
                    .frame(
                        width: isSideways ? size.height : size.width, height: isSideways ? size.width : size.height,
                        alignment: .bottomTrailing
                    )
                    .rotationEffect(.degrees(rotation))
                    .position(x: size.width / 2, y: size.height / 2)
            }
        }
        .accessibilityHidden(true)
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
    let labelTop: CGFloat
    @State private var isSettled = false
    @State private var isDimmed = false
    private let side: CGFloat = 76

    var body: some View {
        GeometryReader { proxy in
            let point = CGPoint(x: mark.point.x * proxy.size.width, y: mark.point.y * proxy.size.height)
            let sunOnLeft = point.x > proxy.size.width - 90
            ZStack {
                RoundedRectangle(cornerRadius: 2).strokeBorder(Color.brand, lineWidth: 1).frame(width: side, height: side)
                Image(systemName: "sun.max.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.brand)
                    .offset(x: sunOnLeft ? -58 : 58, y: CGFloat(-mark.bias) * 26)
            }
            .scaleEffect(isSettled ? 1 : 1.45)
            .opacity(isDimmed ? 0.5 : 1)
            .position(point)

            if mark.isLocked {
                Text("AE/AF 고정")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.brand, in: .rect(cornerRadius: 4))
                    .frame(maxWidth: .infinity)
                    .padding(.top, labelTop)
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
