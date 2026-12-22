import CoreGraphics
import ImageIO

/// 카메라 없이 검증할 수 있는 순수 계산.
enum FrameGeometry {
    /// 프레임 가운데에서 원하는 비율을 잘라낸다. 가로·세로 프레임 모두 긴 변 기준으로 계산한다.
    static func cropRect(width: Int, height: Int, aspect: PhotoAspect) -> CGRect {
        let long = CGFloat(max(width, height)), short = CGFloat(min(width, height))
        var cropLong = long, cropShort = short
        if long / short > aspect.ratio {
            cropLong = (short * aspect.ratio).rounded(.down)
        } else {
            cropShort = (long / aspect.ratio).rounded(.down)
        }
        let size = width >= height
            ? CGSize(width: cropLong, height: cropShort)
            : CGSize(width: cropShort, height: cropLong)
        return CGRect(
            x: ((CGFloat(width) - size.width) / 2).rounded(.down),
            y: ((CGFloat(height) - size.height) / 2).rounded(.down),
            width: size.width, height: size.height
        )
    }

    /// 수평을 맞추는 회전 각도(시계 방향)를 EXIF 방향으로 바꾼다. 픽셀을 돌리지 않아 화질 손실이 없다.
    static func orientation(rotation degrees: CGFloat, mirrored: Bool) -> CGImagePropertyOrientation {
        let quarter = ((Int((degrees / 90).rounded()) % 4) + 4) % 4
        return switch (quarter, mirrored) {
        case (0, false): .up
        case (1, false): .right
        case (2, false): .down
        case (_, false): .left
        case (0, true): .upMirrored
        case (1, true): .leftMirrored
        case (2, true): .downMirrored
        case (_, true): .rightMirrored
        }
    }

    /// 배율 버튼 목록. 렌즈가 바뀌는 지점에, 센서가 화질 손실 없이 확대하는 지점과 2×를 더한다.
    static func zoomStops(
        minimum: CGFloat, switchOvers: [CGFloat], nativeCrops: [CGFloat] = [], maximum: CGFloat, multiplier: CGFloat
    ) -> [CGFloat] {
        func display(_ factor: CGFloat) -> CGFloat { (factor * multiplier * 10).rounded() / 10 }
        var stops = ([minimum] + switchOvers).map(display)
        for crop in nativeCrops where crop <= maximum {
            let factor = display(crop)
            if !stops.contains(where: { abs($0 - factor) < 0.6 }) { stops.append(factor) }
        }
        if !stops.contains(where: { abs($0 - 2) < 0.6 }), maximum * multiplier >= 2 { stops.append(2) }
        return stops.sorted()
    }
}
