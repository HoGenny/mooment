import SwiftUI

/// 손에 익은 자리에 요소를 놓는다. 배치만 기본 카메라를 따르고(iPhone 17 Pro 화면에서 잰 값), 색·셔터·옵션 창은 mooment의 모양을 쓴다.
struct CameraLayout {
    static let sideInset: CGFloat = 58
    static let sideButton: CGFloat = 48
    /// 옵션 창이 화면 가장자리에서 떨어진 거리.
    static let floatingMargin: CGFloat = 8.5

    let size: CGSize
    let preview: CGRect
    let topRow: CGFloat
    let zoomRow: CGFloat
    let shutterRow: CGFloat
    let modeRow: CGFloat
    /// 떠 있는 창의 모서리. 화면 모서리와 나란하게 둔다.
    let floatingRadius: CGFloat

    /// `panelHeight`는 열려 있는 옵션 창의 높이. 셔터와 배율이 그 위로 올라간다.
    init(size safeSize: CGSize, insets: EdgeInsets, aspect: PhotoAspect, panelHeight: CGFloat? = nil) {
        size = CGSize(
            width: safeSize.width + insets.leading + insets.trailing,
            height: safeSize.height + insets.top + insets.bottom
        )
        // 홈 버튼이 있는 작은 화면에서는 간격을 줄이고, 조작 버튼이 미리보기 위로 겹친다.
        let isCompact = size.height < 750
        topRow = insets.top + 25
        modeRow = size.height - max(insets.bottom, 12) - Self.sideButton / 2
        floatingRadius = insets.bottom > 0 ? 52 : 34
        let restingShutter = modeRow - (isCompact ? 82 : 96)
        shutterRow = panelHeight.map { [size] in size.height - Self.floatingMargin - $0 - 64 } ?? restingShutter

        let standardTop = insets.top + (isCompact ? 50 : 66)
        let standardHeight = size.width * PhotoAspect.fourThree.ratio
        zoomRow = panelHeight == nil
            ? min(standardTop + standardHeight, restingShutter - 40) - 35
            : shutterRow - 92

        let height = min(size.width * aspect.ratio, size.height)
        let top: CGFloat = switch aspect {
        case .fourThree: standardTop
        case .square: standardTop + (standardHeight - height) / 2
        case .sixteenNine: min(insets.top, size.height - height)
        }
        preview = CGRect(x: 0, y: top, width: size.width, height: height)
    }
}
