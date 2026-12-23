import CoreImage
import Foundation

/// 필름 카메라처럼 사진 오른쪽 아래에 찍는 날짜. 뷰파인더와 저장하는 사진이 같은 모양을 쓴다.
enum DateStamp {
    static let color = CGColor(srgbRed: 1, green: 0.55, blue: 0.18, alpha: 1)
    /// 사진의 짧은 변에 견준 글자 높이와 가장자리 여백.
    static let heightRatio: CGFloat = 0.034
    static let marginRatio: CGFloat = 0.055

    /// 기기 시간대의 날짜. 어느 언어에서나 연·월·일 순서로 적는다.
    static func text(for date: Date, calendar: Calendar = .current) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let day = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "'%02d %02d %02d", (day.year ?? 0) % 100, day.month ?? 0, day.day ?? 0)
    }

    // MARK: 글자 모양

    /// 숫자마다 켜지는 선. 위에서부터 가로 셋(a, g, d)과 세로 넷(f, b, e, c)이다.
    private static let segments: [Character: String] = [
        "0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc",
        "5": "afgcd", "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg",
    ]

    /// 왼쪽 위가 원점이고 아래로 갈수록 y가 커진다. 높이는 `height`와 같다.
    static func path(for text: String, height: CGFloat) -> CGPath {
        let width = height * 0.52, line = height * 0.13
        let path = CGMutablePath()
        var x: CGFloat = 0
        for character in text {
            switch character {
            case "'":
                path.addRect(CGRect(x: x, y: 0, width: line, height: height * 0.28))
                x += line + height * 0.16
            case " ": x += height * 0.42
            default:
                for segment in segments[character] ?? "" {
                    path.addPath(bar(segment, width: width, height: height, line: line), transform: .init(translationX: x, y: 0))
                }
                x += width + height * 0.2
            }
        }
        // 살짝 오른쪽으로 기울인다.
        var slant = CGAffineTransform(a: 1, b: 0, c: -0.1, d: 1, tx: height * 0.1, ty: 0)
        return path.copy(using: &slant) ?? path
    }

    private static func bar(_ segment: Character, width: CGFloat, height: CGFloat, line: CGFloat) -> CGPath {
        let gap = line * 0.22, half = height / 2
        let isHorizontal = "agd".contains(segment)
        let start: CGPoint, end: CGPoint
        switch segment {
        case "a": (start, end) = (CGPoint(x: 0, y: 0), CGPoint(x: width, y: 0))
        case "g": (start, end) = (CGPoint(x: 0, y: half), CGPoint(x: width, y: half))
        case "d": (start, end) = (CGPoint(x: 0, y: height), CGPoint(x: width, y: height))
        case "f": (start, end) = (CGPoint(x: 0, y: 0), CGPoint(x: 0, y: half))
        case "b": (start, end) = (CGPoint(x: width, y: 0), CGPoint(x: width, y: half))
        case "e": (start, end) = (CGPoint(x: 0, y: half), CGPoint(x: 0, y: height))
        default: (start, end) = (CGPoint(x: width, y: half), CGPoint(x: width, y: height))
        }
        // 선의 가운데가 글자 테두리 안쪽에 오도록 들여놓는다.
        func inside(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min(max(point.x, line / 2), width - line / 2), y: min(max(point.y, line / 2), height - line / 2))
        }
        let a = inside(start), b = inside(end), r = line / 2
        let path = CGMutablePath()
        if isHorizontal {
            let l = a.x + gap, t = b.x - gap
            path.addLines(between: [
                CGPoint(x: l, y: a.y), CGPoint(x: l + r, y: a.y - r), CGPoint(x: t - r, y: a.y - r),
                CGPoint(x: t, y: a.y), CGPoint(x: t - r, y: a.y + r), CGPoint(x: l + r, y: a.y + r),
            ])
        } else {
            let u = a.y + gap, d = b.y - gap
            path.addLines(between: [
                CGPoint(x: a.x, y: u), CGPoint(x: a.x + r, y: u + r), CGPoint(x: a.x + r, y: d - r),
                CGPoint(x: a.x, y: d), CGPoint(x: a.x - r, y: d - r), CGPoint(x: a.x - r, y: u + r),
            ])
        }
        path.closeSubpath()
        return path
    }

    // MARK: 사진에 찍기

    /// `image`는 센서 방향 그대로다. 바로 세워 보았을 때 오른쪽 아래에 오도록 돌리고 뒤집어서 그린다.
    static func draw(_ text: String, on image: CGImage, orientation: CGImagePropertyOrientation) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: image.colorSpace.flatMap { $0.supportsOutput ? $0 : nil } ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.draw(image, in: bounds)

        let upright = CIImage(cgImage: image).orientationTransform(for: orientation)
        let size = bounds.applying(upright).size
        let short = min(size.width, size.height)
        let height = short * heightRatio, margin = short * marginRatio
        let path = path(for: text, height: height)
        context.concatenate(upright.inverted())
        // 글자는 아래로 갈수록 y가 커지게 만들었으므로 위아래를 뒤집는다.
        context.translateBy(x: size.width - margin - path.boundingBoxOfPath.maxX, y: margin + height)
        context.scaleBy(x: 1, y: -1)
        context.setShadow(offset: .zero, blur: height * 0.35, color: color.copy(alpha: 0.7))
        context.setFillColor(color)
        context.addPath(path)
        context.fillPath()
        return context.makeImage()
    }
}
