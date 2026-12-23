import CoreGraphics
import CoreImage
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Mooment

struct FrameGeometryTests {
    @Test func cropsLandscapeSensorFrame() {
        #expect(FrameGeometry.cropRect(width: 4032, height: 3024, aspect: .fourThree) == CGRect(x: 0, y: 0, width: 4032, height: 3024))
        #expect(FrameGeometry.cropRect(width: 4032, height: 3024, aspect: .square) == CGRect(x: 504, y: 0, width: 3024, height: 3024))
        #expect(FrameGeometry.cropRect(width: 4032, height: 3024, aspect: .sixteenNine) == CGRect(x: 0, y: 378, width: 4032, height: 2268))
    }

    @Test func cropsPortraitAndWideFrames() {
        #expect(FrameGeometry.cropRect(width: 3024, height: 4032, aspect: .square) == CGRect(x: 0, y: 504, width: 3024, height: 3024))
        #expect(FrameGeometry.cropRect(width: 1920, height: 1080, aspect: .fourThree) == CGRect(x: 240, y: 0, width: 1440, height: 1080))
    }

    /// 왼쪽 위 픽셀을 표시해 두고, 디코더가 실제로 그린 결과와 기대한 회전·반전을 비교한다.
    @Test(arguments: [0, 90, 180, 270], [false, true])
    func orientationMatchesRotationThenMirror(degrees: Int, mirrored: Bool) throws {
        let width = 8, height = 6
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for i in 0..<2 { for j in 0..<2 { pixels[(j * width + i) * 4] = 255 } } // 왼쪽 위만 빨강
        let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        let orientation = FrameGeometry.orientation(rotation: CGFloat(degrees), mirrored: mirrored)
        let upright = CIImage(cgImage: context.makeImage()!).oriented(orientation)

        // 시계 방향으로 돌리면 왼쪽 위 모서리는 오른쪽 위 → 오른쪽 아래 → 왼쪽 아래로 간다.
        let corners: [Int: (right: Bool, bottom: Bool)] = [0: (false, false), 90: (true, false), 180: (true, true), 270: (false, true)]
        var corner = try #require(corners[degrees])
        if mirrored { corner.right.toggle() }
        let rotated = degrees % 180 != 0
        #expect(upright.extent.size == CGSize(width: rotated ? height : width, height: rotated ? width : height))

        let rendered = CIContext().createCGImage(upright, from: upright.extent)!
        let w = rendered.width, h = rendered.height
        var out = [UInt8](repeating: 0, count: w * h * 4)
        CGContext(data: &out, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            .draw(rendered, in: CGRect(x: 0, y: 0, width: w, height: h))
        let x = corner.right ? w - 1 : 0, y = corner.bottom ? h - 1 : 0
        #expect(out[(y * w + x) * 4] > 200)
    }

    @Test func zoomStopsMatchNativeButtons() {
        // 트리플 카메라: 초광각 0.5, 광각 1, 망원 4 + 2×
        #expect(FrameGeometry.zoomStops(minimum: 1, switchOvers: [2, 8], maximum: 40, multiplier: 0.5) == [0.5, 1, 2, 4])
        // iPhone 17 Pro: 망원 센서가 손실 없이 8×까지 확대한다.
        #expect(FrameGeometry.zoomStops(minimum: 1, switchOvers: [2, 8], nativeCrops: [4, 16], maximum: 40, multiplier: 0.5) == [0.5, 1, 2, 4, 8])
        // 단일 카메라
        #expect(FrameGeometry.zoomStops(minimum: 1, switchOvers: [], maximum: 5, multiplier: 1) == [1, 2])
        // 망원이 이미 2×인 기기에는 겹쳐 넣지 않는다.
        #expect(FrameGeometry.zoomStops(minimum: 1, switchOvers: [2, 4], maximum: 20, multiplier: 0.5) == [0.5, 1, 2])
    }

    @Test @MainActor func zoomLabels() {
        #expect(ZoomPicker.label(0.5) == ".5")
        #expect(ZoomPicker.label(1) == "1")
        #expect(ZoomPicker.label(2.34) == "2.3")
        #expect(ZoomPicker.label(10) == "10")
    }
}

struct PhotoEncoderTests {
    /// 한꺼번에 많이 압축해도 서로 기다리다 멈추지 않아야 한다.
    @Test(.timeLimit(.minutes(1))) func encodesManyPhotosAtOnce() async throws {
        let count = try await withThrowingTaskGroup(of: Int.self) { group in
            for _ in 0..<24 { group.addTask { try await PhotoEncoder.encodeInBackground(makeFrame(), as: .heif).data.count } }
            return try await group.reduce(0) { $0 + ($1 > 0 ? 1 : 0) }
        }
        #expect(count == 24)
    }

    @Test(arguments: [(PhotoFormat.heif, UTType.heic), (.jpeg, .jpeg)])
    func writesFormatOrientationAndDate(format: PhotoFormat, type: UTType) throws {
        let encoded = try PhotoEncoder.encode(makeFrame(orientation: .right), as: format)
        #expect(encoded.type == type)
        let source = try #require(CGImageSourceCreateWithData(encoded.data as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == type.identifier)
        let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        #expect(properties[kCGImagePropertyOrientation as String] as? UInt32 == CGImagePropertyOrientation.right.rawValue)
        #expect(properties[kCGImagePropertyPixelWidth as String] as? Int == 400)
        let exif = try #require(properties[kCGImagePropertyExifDictionary as String] as? [String: Any])
        #expect(exif[kCGImagePropertyExifDateTimeOriginal as String] != nil)
        // 썸네일은 세워서 나온다.
        #expect(encoded.thumbnail.size.height > encoded.thumbnail.size.width)
    }
}
