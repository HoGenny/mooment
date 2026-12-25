import SwiftUI

/// 창의 크기와 모양에 맞춰 미리보기와 버튼의 자리를 정한다. 기기 종류나 화면 방향은 보지 않는다.
///
/// - 좁고 긴 창(아이폰): 버튼이 아래쪽 두 줄에 있다.
/// - 넓은 창(아이패드, 펼친 아이폰 Duo)과 옆면에 시계가 있는 화면(접은 아이폰 Duo): 버튼이 옆의 한 줄에 있다.
/// - 반쯤 접은 화면: 미리보기와 버튼이 접히는 선을 사이에 두고 나뉜다.
struct CameraLayout: Equatable {
    static let sideInset: CGFloat = 58
    static let sideButton: CGFloat = 48
    /// 옵션 창이 화면 가장자리에서 떨어진 거리.
    static let floatingMargin: CGFloat = 8.5
    private static let shutterRadius: CGFloat = 40
    private static let modePickerHeight: CGFloat = 88

    /// 버튼이 옆에 있을 때의 세로 줄. 값은 모두 가운데 위치다.
    struct Column: Equatable {
        let x: CGFloat
        let macro, flip, options, mode, thumbnail: CGFloat
        /// 창이 아주 낮으면 버튼을 줄여서 모두 넣는다.
        let scale: CGFloat
    }

    let size: CGSize
    let preview: CGRect
    let topRow: CGFloat
    /// 위쪽 아이콘과 글자가 놓이는 가로 범위.
    let topRowSpan: ClosedRange<CGFloat>
    let zoom: CGPoint
    let shutter: CGPoint
    /// 버튼이 아래에 있을 때 모드 줄의 위치와 두 줄의 너비.
    let modeRow: CGFloat
    let rowWidth: CGFloat
    /// `nil`이면 버튼이 아래에 있다.
    let column: Column?
    /// 옵션 창이 열렸을 때의 자리.
    let tray: CGRect
    /// 미리보기 대신 안내를 보여 줄 때 쓰는 자리. 버튼과 접히는 선을 피한다.
    let message: CGRect
    /// 떠 있는 창의 모서리. 화면 모서리와 나란하게 둔다.
    let floatingRadius: CGFloat

    /// - Parameters:
    ///   - isLandscape: 카메라에 담기는 장면이 가로로 긴지. 펼친 아이폰 Duo처럼 창은 가로인데 장면은 세로일 수 있다.
    ///   - fold: 반쯤 접었을 때 화면을 나누는 띠. 여기에는 버튼을 두지 않는다.
    ///   - panelHeight: 열려 있는 옵션 창의 높이. 셔터와 배율이 창에 가리지 않게 비킨다.
    init(
        size safeSize: CGSize, insets: EdgeInsets, aspect: PhotoAspect, isLandscape: Bool = false,
        fold: CGRect? = nil, panelHeight: CGFloat? = nil
    ) {
        let size = CGSize(
            width: safeSize.width + insets.leading + insets.trailing,
            height: safeSize.height + insets.top + insets.bottom
        )
        self.size = size
        func ratio(_ aspect: PhotoAspect) -> CGFloat { isLandscape ? 1 / aspect.ratio : aspect.ratio }

        let strip = max(insets.leading, insets.trailing)
        let isSide = size.width > size.height || min(size.width, size.height) >= 700 || strip >= 60
        if isSide {
            let isLeading = insets.leading > insets.trailing && strip >= 60
            let columnWidth = max(strip, size.width >= 700 ? 116 : 92)
            let columnX = isLeading ? columnWidth / 2 : size.width - columnWidth / 2

            var minX = isLeading ? columnWidth : insets.leading
            var maxX = isLeading ? size.width - insets.trailing : size.width - columnWidth
            let sideOfColumn = minX...max(minX, maxX)
            if let fold {
                if isLeading { minX = max(minX, fold.maxX) } else { maxX = min(maxX, fold.minX) }
            }
            let area = CGRect(x: minX, y: 0, width: max(maxX - minX, 1), height: size.height)
            message = area

            // 위쪽 아이콘이 들어갈 자리가 남으면 미리보기를 그만큼 내리고, 아니면 아이콘이 미리보기 위에 놓인다.
            let floor = size.height - insets.bottom
            var standard = Self.fit(ratio(.fourThree), in: area)
            let hasRoomAbove = standard.height + insets.top + 50 <= floor
            if hasRoomAbove { standard.origin.y = (insets.top + 50 + floor - standard.height) / 2 }
            topRow = hasRoomAbove ? standard.minY - 26 : max(insets.top, standard.minY) + 25
            // 비율을 바꿔도 가운데와 위쪽 아이콘은 제자리에 있다.
            let fitted = Self.fit(ratio(aspect), in: area)
            preview = fitted.offsetBy(
                dx: 0, dy: min(max(standard.midY - fitted.midY, -fitted.minY), size.height - fitted.maxY)
            )
            let rowWidth = min(max(standard.width, 340), area.width)
            // 미리보기 위에 놓일 때는 글자가 미리보기의 가장자리에 걸치지 않게 한다.
            let topWidth = hasRoomAbove || preview.width < 300 ? rowWidth : min(rowWidth, preview.width)
            topRowSpan = (area.midX - topWidth / 2)...(area.midX + topWidth / 2)
            self.rowWidth = rowWidth

            // 반쯤 접었으면 옵션 창도 버튼이 있는 쪽에 둔다.
            let trayArea: ClosedRange<CGFloat> = if let fold {
                isLeading ? sideOfColumn.lowerBound...max(sideOfColumn.lowerBound, fold.minX)
                    : min(fold.maxX, sideOfColumn.upperBound)...sideOfColumn.upperBound
            } else { minX...maxX }
            let trayHeight = panelHeight ?? 0
            let trayWidth = min(trayArea.upperBound - trayArea.lowerBound - Self.floatingMargin * 2, 420)
            tray = CGRect(
                x: (trayArea.lowerBound + trayArea.upperBound - trayWidth) / 2,
                y: floor - Self.floatingMargin - trayHeight, width: max(trayWidth, 0), height: trayHeight
            )
            floatingRadius = 34
            let restingZoom = min(standard.maxY - 35, size.height - max(insets.bottom, 12) - 24)
            let isTrayOverPreview = panelHeight != nil && fold == nil
            zoom = CGPoint(x: area.midX, y: isTrayOverPreview ? min(restingZoom, tray.minY - 30) : restingZoom)

            // 시계가 있는 옆면의 맨 위에는 앞쪽 카메라 구멍이 있다.
            let top = strip >= 60 ? max(insets.top, 80) : insets.top + 12
            let bottom = size.height - max(insets.bottom, 12)
            let middle = (top + bottom) / 2
            let room = middle - top - Self.shutterRadius
            let needed = Self.sideButton * 3
            let spacing = min(max((room - needed) / 3, 8), 22)
            let scale = min(1, max((bottom - top) / 2 / (Self.shutterRadius + needed + spacing * 3), 0.1))
            let options = Self.shutterRadius + spacing + Self.sideButton / 2
            let mode = Self.shutterRadius + spacing + Self.modePickerHeight / 2
            shutter = CGPoint(x: columnX, y: middle)
            column = Column(
                x: columnX,
                macro: middle - (options + (Self.sideButton + spacing) * 2) * scale,
                flip: middle - (options + Self.sideButton + spacing) * scale,
                options: middle - options * scale,
                mode: middle + mode * scale,
                thumbnail: middle + (mode + Self.modePickerHeight / 2 + spacing + Self.sideButton / 2) * scale,
                scale: scale
            )
            modeRow = column?.mode ?? middle
            return
        }

        // 홈 버튼이 있는 작은 화면에서는 간격을 줄이고, 조작 버튼이 미리보기 위로 겹친다.
        let isCompact = size.height < 750
        column = nil
        topRow = insets.top + 25
        let rowWidth = min(size.width, 480)
        self.rowWidth = rowWidth
        let topWidth = min(size.width, 560)
        topRowSpan = ((size.width - topWidth) / 2)...((size.width + topWidth) / 2)
        let modeRow = size.height - max(insets.bottom, 12) - Self.sideButton / 2
        self.modeRow = modeRow
        let restingShutter = modeRow - (isCompact ? 82 : 96)
        let shutterRow = panelHeight.map { size.height - Self.floatingMargin - $0 - 64 } ?? restingShutter
        shutter = CGPoint(x: size.width / 2, y: shutterRow)
        let trayWidth = min(size.width - Self.floatingMargin * 2, 440)
        tray = CGRect(
            x: (size.width - trayWidth) / 2, y: size.height - Self.floatingMargin - (panelHeight ?? 0),
            width: trayWidth, height: panelHeight ?? 0
        )
        floatingRadius = insets.bottom > 0 ? 52 : 34

        let standardTop = insets.top + (isCompact ? 50 : 66)
        let restingZoom: CGFloat
        message = CGRect(
            x: 0, y: standardTop, width: size.width, height: max((fold?.minY ?? restingShutter - 50) - standardTop, 1)
        )
        if size.width <= 500, !isLandscape {
            // 아이폰에서는 늘 창의 너비를 다 쓴다. 아이패드에서 창을 낮게 줄였을 때만 모드 줄에 가리지 않게 작아진다.
            let room = modeRow - Self.sideButton / 2 - standardTop
            let standardHeight = min(size.width * PhotoAspect.fourThree.ratio, room)
            restingZoom = min(standardTop + standardHeight, restingShutter - 40) - 35
            let height = min(size.width * aspect.ratio, aspect == .sixteenNine ? size.height : room)
            let top: CGFloat = switch aspect {
            case .fourThree: standardTop
            case .square: standardTop + (standardHeight - height) / 2
            case .sixteenNine: min(insets.top, size.height - height)
            }
            let width = height / aspect.ratio
            preview = CGRect(x: (size.width - width) / 2, y: top, width: width, height: height)
        } else {
            // 버튼과 겹치지 않는 자리에 장면 전체가 들어가게 한다.
            let top = fold == nil ? standardTop : insets.top
            let bottom = fold?.minY ?? (restingShutter - 50)
            let area = CGRect(x: 0, y: top, width: size.width, height: max(bottom - top, 1))
            preview = Self.fit(ratio(aspect), in: area)
            restingZoom = fold.map { max($0.maxY + 30, restingShutter - 92) }
                ?? (Self.fit(ratio(.fourThree), in: area).maxY - 35)
        }
        zoom = CGPoint(x: size.width / 2, y: panelHeight == nil ? restingZoom : shutterRow - 92)
    }

    /// 위쪽 아이콘이 미리보기를 덮는 높이. 덮지 않으면 0이다.
    var previewTopInset: CGFloat { topRow + 22 > preview.minY ? topRow + 31 - preview.minY : 0 }

    /// 아래쪽 버튼이 미리보기를 덮는 높이.
    var previewBottomInset: CGFloat {
        if column == nil { return max(0, preview.maxY - shutter.y + 44) }
        return tray.height > 0 && tray.intersects(preview) ? preview.maxY - tray.minY : 0
    }

    /// 가로 1에 대한 세로의 길이가 `ratio`인 가장 큰 사각형을 가운데에 놓는다.
    private static func fit(_ ratio: CGFloat, in area: CGRect) -> CGRect {
        let width = min(area.width, area.height / ratio)
        let height = width * ratio
        return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }
}
