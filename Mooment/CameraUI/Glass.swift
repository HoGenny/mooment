import SwiftUI

extension Color {
    /// mooment의 민트색. 기본 카메라의 노란색과 헷갈리지 않게 고른 색으로, 에셋의 AccentColor와 같은 값이다.
    static let brand = Color("AccentColor")
}

extension View {
    /// iOS 26 이상은 Liquid Glass, 그 이전은 반투명 재질.
    @ViewBuilder
    func glass(in shape: some Shape, interactive: Bool = true) -> some View {
        if #available(iOS 26.0, *) {
            // 검은 바탕 위에서도 버튼 모양이 보이도록 살짝 밝힌다.
            glassEffect(.regular.tint(.white.opacity(0.09)).interactive(interactive), in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }
}

extension View {
    /// 미리보기 위에 크게 떠 있는 창. 뒤가 비치되 흰 글자가 읽힐 만큼 어둡다.
    @ViewBuilder
    func darkGlass(in shape: some Shape) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.tint(Color(white: 0.1).opacity(0.72)), in: shape)
        } else {
            background(Color(white: 0.1).opacity(0.7), in: shape).background(.ultraThinMaterial, in: shape)
        }
    }
}

/// 셔터 양옆과 맨 아래에 있는 동그란 버튼.
struct RoundControl: View {
    /// `nil`이면 옵션을 뜻하는 여섯 점을 그린다.
    let symbol: String?
    let label: LocalizedStringKey
    var isOn = false
    /// 매크로처럼 켜지면 강조색 테두리가 생기는 버튼.
    var showsRing = false
    var rotation: Double = 0
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let symbol { Image(systemName: symbol) } else { SixDots() }
            }
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(isOn ? Color.brand : .white)
            .rotationEffect(.degrees(rotation))
            .frame(width: CameraLayout.sideButton, height: CameraLayout.sideButton)
            .overlay { if showsRing { Circle().strokeBorder(Color.brand, lineWidth: 2).padding(1.5) } }
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glass(in: .circle)
        .animation(.snappy, value: rotation)
        .accessibilityLabel(Text(label))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

private struct SixDots: View {
    var body: some View {
        Grid(horizontalSpacing: 1.8, verticalSpacing: 2) {
            ForEach(0..<2, id: \.self) { _ in
                GridRow { ForEach(0..<3, id: \.self) { _ in Circle().frame(width: 4.8, height: 4.8) } }
            }
        }
    }
}
