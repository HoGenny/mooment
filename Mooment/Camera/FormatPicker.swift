import Foundation

/// 카메라 포맷 중 고르는 데 필요한 정보만 담은 값.
struct FormatCandidate: Equatable {
    enum Pixel { case fullRange, videoRange, other }

    /// 센서가 세로로 놓인 카메라도 같은 기준으로 고르도록 긴 변을 `width`로 둔다.
    var width: Int
    var height: Int
    var maxFrameRate: Double
    var pixel: Pixel
    /// 화소를 묶어 읽어 속도를 얻는 대신 선명도가 낮은 포맷.
    var isBinned = false
}

/// 카메라가 뜨거워져 부담을 받는 정도.
enum CameraHeat {
    case normal, high, critical

    /// 이 정도일 때 넘기지 않을 프레임 수. 미리 낮춰야 카메라가 갑자기 꺼지지 않는다.
    var frameRateLimit: Int {
        switch self {
        case .normal: .max
        case .high: 24
        case .critical: 15
        }
    }
}

/// 사진 모드에서 흐르는 프레임 수의 범위. 밝으면 `fastest`까지 올라가고 어두우면 `slowest`까지 내려간다.
/// iPhone 18 Pro는 12MP 4:3에서 30이 한계다. 60은 약 3MP에서만 나와서, 해상도를 지키고 30을 유지한다.
struct PhotoFrameRates: Equatable {
    var fastest: Int
    var slowest: Int

    /// 움직일 때 끊겨 보이지 않게 30 아래로는 내려가지 않는다.
    /// 셔터 속도를 그보다 느리게 직접 정했거나 기기가 뜨거울 때만 늦춘다.
    init(maxFrameRate: Double, shutter: Double? = nil, heat: CameraHeat = .normal) {
        fastest = min(maxFrameRate >= 60 ? 60 : 30, heat.frameRateLimit)
        slowest = min(30, fastest, shutter.map { max(Int((1 / $0).rounded()), 1) } ?? 30)
    }
}

/// 기기마다 다른 포맷 목록에서 알맞은 것을 고른다. 결과는 목록의 번호.
enum FormatPicker {
    /// 30fps로 흐르는 가장 큰 4:3. 24MP를 넘는 연속 프레임은 메모리와 발열이 감당되지 않아 뺀다.
    static func photo(_ formats: [FormatCandidate]) -> Int? {
        formats.indices
            .filter { index in
                let format = formats[index]
                return format.pixel == .fullRange
                    && abs(Double(format.width) / Double(format.height) - 4.0 / 3.0) < 0.02
                    && format.maxFrameRate >= 30
                    && format.width * format.height <= 25_000_000
            }
            .max { formats[$0].width * formats[$0].height < formats[$1].width * formats[$1].height }
    }

    /// 원하는 크기와 속도를 만족하면서 화질을 가장 덜 희생하는 16:9.
    static func video(_ formats: [FormatCandidate], quality: VideoQuality) -> Int? {
        formats.indices
            .filter { index in
                let format = formats[index]
                return format.pixel != .other
                    && format.width == quality.width
                    && format.height == quality.width * 9 / 16
                    && format.maxFrameRate >= Double(quality.frameRate)
            }
            .min { rank(formats[$0]) < rank(formats[$1]) }
    }

    private static func rank(_ format: FormatCandidate) -> (Int, Double, Int) {
        (format.isBinned ? 1 : 0, format.maxFrameRate, format.pixel == .videoRange ? 0 : 1)
    }

    /// 원하는 화질을 못 쓰는 렌즈에서 대신 쓸 화질.
    static func fallback(for wanted: VideoQuality, supported: [VideoQuality]) -> VideoQuality? {
        ([wanted, .uhd30, .hd60, .hd30] as [VideoQuality]).first(where: supported.contains)
    }
}
