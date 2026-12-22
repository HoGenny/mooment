import SwiftUI

/// 미리보기 왼쪽 위의 밝기 분포.
struct HistogramView: View {
    @Environment(CameraModel.self) private var model
    @State private var bins: [Float] = []

    var body: some View {
        ZStack {
            HistogramCurve(bins: bins, isClosed: true).fill(.white.opacity(0.4))
            HistogramCurve(bins: bins, isClosed: false)
                .stroke(.white.opacity(0.9), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
        }
        .padding(.horizontal, 4).padding(.top, 8).padding(.bottom, 3)
        .frame(width: 111, height: 49)
        .background(.black.opacity(0.45), in: .rect(cornerRadius: 8))
        .accessibilityHidden(true)
        .task {
            while !Task.isCancelled {
                if let next = await model.histogram() {
                    // 앞 프레임과 섞어서 떨림을 줄인다.
                    bins = bins.count == next.count ? zip(bins, next).map { $0 * 0.5 + $1 * 0.5 } : next
                }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }
}

private struct HistogramCurve: Shape {
    let bins: [Float]
    let isClosed: Bool

    func path(in rect: CGRect) -> Path {
        guard bins.count > 1 else { return Path() }
        return Path { path in
            path.addLines(bins.enumerated().map { index, value in
                CGPoint(
                    x: rect.minX + rect.width * CGFloat(index) / CGFloat(bins.count - 1),
                    y: rect.maxY - rect.height * CGFloat(value)
                )
            })
            guard isClosed else { return }
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.closeSubpath()
        }
    }
}
