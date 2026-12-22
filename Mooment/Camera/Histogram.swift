import CoreVideo

/// 밝기 분포. 값은 0...1이고 왼쪽이 어두운 쪽이다.
enum Histogram {
    static let binCount = 64

    static func luma(of buffer: CVPixelBuffer) -> [Float]? {
        guard CVPixelBufferIsPlanar(buffer) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, 0) else { return nil }
        let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
        let bytesPerRow = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        return luma(
            UnsafeRawBufferPointer(start: base, count: bytesPerRow * height),
            width: CVPixelBufferGetWidthOfPlane(buffer, 0), height: height, bytesPerRow: bytesPerRow
        )
    }

    /// `step` 픽셀마다 하나씩만 세어도 모양은 거의 같다.
    static func luma(_ bytes: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int, step: Int = 12) -> [Float] {
        var counts = [Int](repeating: 0, count: binCount)
        for y in stride(from: 0, to: height, by: step) {
            for x in stride(from: 0, to: width, by: step) {
                counts[Int(bytes[y * bytesPerRow + x]) * binCount / 256] += 1
            }
        }
        return normalized(counts)
    }

    /// 한 칸만 유난히 높아도 나머지가 바닥에 붙지 않게 제곱근으로 누른다.
    static func normalized(_ counts: [Int]) -> [Float] {
        guard let peak = counts.max(), peak > 0 else { return counts.map { _ in 0 } }
        return counts.map { (Float($0) / Float(peak)).squareRoot() }
    }
}
