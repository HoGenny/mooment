import SwiftUI

/// 항목의 아이콘. 지금 값에 따라 모양이 바뀐다. 색은 바깥에서 정한다.
struct OptionGlyph: View {
    @Environment(CameraModel.self) private var model
    let option: CameraOption
    /// 옵션 창은 20, 화면 위쪽은 19 정도.
    let size: CGFloat

    var body: some View {
        content
            .contentTransition(.symbolEffect(.replace))
            .rotationEffect(.degrees(model.iconRotation))
            .animation(.snappy, value: model.iconRotation)
    }

    @ViewBuilder private var content: some View {
        switch option {
        case .flash: symbol(model.settings.flash.symbol)
        case .light: symbol(model.isVideoLightOn ? "bolt.fill" : "bolt.slash.fill")
        case .audio: symbol(model.isRecordingAudio ? "mic.fill" : "mic.slash.fill")
        case .aspect:
            symbol("viewfinder").overlay {
                let label = model.settings.aspect.label
                Text(label).font(.system(size: size * (label.count > 3 ? 0.36 : 0.45), weight: .medium)).fixedSize()
            }
        case .timer: symbol("timer").modifier(Slashed(isOn: model.settings.timer == .off, size: size))
        case .quality:
            let quality = model.lens?.activeQuality
            stacked(quality.map { $0.width == 1920 ? "HD" : "4K" } ?? "", quality.map { "\($0.frameRate)" } ?? "")
        case .exposure:
            if model.controls.exposureBias == 0 {
                symbol("plusminus")
            } else {
                Text(OptionText.exposure(model.controls.exposureBias))
                    .font(.system(size: size * 0.72, weight: .medium).monospacedDigit()).fixedSize()
            }
        case .format: stacked(model.settings.format.label, "\(model.lens?.photoMegapixels ?? 12)")
        case .aperture: symbol("camera.aperture")
        case .focus: symbol("dot.viewfinder")
        case .shutterSpeed: ShutterDial().frame(width: size, height: size)
        case .whiteBalance: symbol("cloud.sun")
        case .histogram:
            HistogramMark()
                .stroke(style: StrokeStyle(lineWidth: size * 0.065, lineCap: .round, lineJoin: .round))
                .frame(width: size * 1.12, height: size * 0.78)
        case .grid: symbol("grid")
        case .level: symbol("level")
        case .dateStamp: symbol("calendar")
        case .settings: symbol("gearshape")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: size, weight: .regular))
    }

    private func stacked(_ top: String, _ bottom: String) -> some View {
        VStack(spacing: 0) {
            Text(top).font(.system(size: size * 0.62, weight: .medium))
            Text(bottom).font(.system(size: size * 0.46, weight: .medium))
        }
        .fixedSize()
    }
}

/// 꺼져 있음을 뜻하는 빗금. 빗금 둘레는 도려내서 아이콘과 붙지 않게 한다.
private struct Slashed: ViewModifier {
    let isOn: Bool
    let size: CGFloat

    func body(content: Content) -> some View {
        if isOn {
            let line = Path { path in
                path.move(to: CGPoint(x: size * 0.06, y: size * 0.06))
                path.addLine(to: CGPoint(x: size * 1.02, y: size * 1.02))
            }
            content
                .frame(width: size * 1.08, height: size * 1.08)
                .overlay { line.stroke(.black, lineWidth: size * 0.2).blendMode(.destinationOut) }
                .compositingGroup()
                .overlay { line.stroke(style: StrokeStyle(lineWidth: size * 0.075, lineCap: .round)) }
        } else {
            content
        }
    }
}

/// 왼쪽 절반은 점, 오른쪽 절반은 선으로 된 다이얼과 바늘.
private struct ShutterDial: View {
    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.width, line = side * 0.07
            Circle().trim(from: 0, to: 0.5)
                .stroke(style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle().trim(from: 0.02, to: 0.48)
                .stroke(style: StrokeStyle(lineWidth: line, lineCap: .round, dash: [0.01, side * 0.17]))
                .rotationEffect(.degrees(90))
            Path { path in
                path.move(to: CGPoint(x: side / 2, y: side * 0.16))
                path.addLine(to: CGPoint(x: side * 0.41, y: side * 0.52))
                path.addArc(center: CGPoint(x: side / 2, y: side * 0.54), radius: side * 0.09,
                            startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
                path.closeSubpath()
            }
            .fill()
        }
        .padding(1)
    }
}

private struct HistogramMark: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        return Path { path in
            path.move(to: point(0, 1))
            path.addLine(to: point(1, 1))
            path.move(to: point(0.02, 0.76))
            path.addCurve(to: point(0.36, 0.34), control1: point(0.12, 0.40), control2: point(0.18, 0.34))
            path.addCurve(to: point(0.64, 0), control1: point(0.50, 0.34), control2: point(0.50, 0))
            path.addCurve(to: point(0.98, 0.76), control1: point(0.80, 0), control2: point(0.82, 0.40))
        }
    }
}
