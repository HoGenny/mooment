import Foundation

/// 렌즈 하나. 순서는 화각이 넓은 것부터.
enum LensKind: Int, CaseIterable, Comparable, Sendable {
    case ultraWide, wide, telephoto

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .ultraWide: String(localized: "울트라 와이드")
        case .wide: String(localized: "메인")
        case .telephoto: String(localized: "망원")
        }
    }
}

/// 렌즈와, 그 렌즈가 맡기 시작하는 화면 배율.
struct LensStep: Hashable, Sendable {
    var kind: LensKind
    var zoom: CGFloat

    /// 배율에 맞는 렌즈. 이미 고정된 렌즈가 있으면 손가락으로 배율을 바꾸는 동안에는 되도록 그대로 쓴다.
    static func lens(for zoom: CGFloat, in steps: [LensStep], keeping current: LensKind?) -> LensKind? {
        if let current, let step = steps.first(where: { $0.kind == current }), zoom >= step.zoom - 0.01 { return current }
        return (steps.last { $0.zoom <= zoom + 0.01 } ?? steps.first)?.kind
    }
}

/// 사용자가 직접 맞춘 값. `nil`이면 카메라가 알아서 맞춘다.
struct ManualControls: Equatable, Sendable {
    /// 전체 노출 보정(EV).
    var exposureBias: Float = 0
    /// 0은 가장 가까운 곳, 1은 가장 먼 곳.
    var lensPosition: Float?
    /// 셔터가 열려 있는 시간(초).
    var shutter: Double?
    /// 조리개 f값.
    var aperture: Float?
    /// 색온도(K).
    var temperature: Float?

    var locksExposure: Bool { shutter != nil || aperture != nil }
    /// 여러 렌즈를 묶은 카메라는 수동 값을 받지 않아서, 렌즈 하나를 골라 써야 한다.
    var needsSingleLens: Bool { lensPosition != nil || temperature != nil || locksExposure }

    static let exposureStops: [Float] = (-6...6).map { Float($0) / 3 }
    static let shutterStops: [Double] = [8000, 4000, 2000, 1000, 500, 250, 125, 60, 30, 15].map { 1 / $0 }
}

/// 카메라가 지금 쓰고 있는 값. 조절 창이 자동일 때도 현재 위치를 보여 준다.
struct CameraReadings: Equatable, Sendable {
    var lens: LensKind?
    var lensPosition: Float
    var shutter: Double
    var aperture: Float
}
