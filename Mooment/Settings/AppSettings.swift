import Foundation
import Observation

enum FlashMode: String, CaseIterable { case off, auto, on }

enum TimerMode: Int, CaseIterable {
    case off = 0, three = 3, five = 5, ten = 10
}

/// 사진 화면 비율. 값은 긴 변 / 짧은 변.
enum PhotoAspect: String, CaseIterable, Sendable {
    case fourThree, square, sixteenNine

    var ratio: CGFloat {
        switch self {
        case .fourThree: 4.0 / 3.0
        case .square: 1
        case .sixteenNine: 16.0 / 9.0
        }
    }

    var label: String {
        switch self {
        case .fourThree: "4:3"
        case .square: "1:1"
        case .sixteenNine: "16:9"
        }
    }
}

enum PhotoFormat: String, CaseIterable, Sendable { case heif, jpeg }

@MainActor @Observable
final class AppSettings {
    var hasAcceptedNotice: Bool { didSet { defaults.set(hasAcceptedNotice, forKey: "hasAcceptedNotice") } }
    var flash: FlashMode { didSet { defaults.set(flash.rawValue, forKey: "flash") } }
    var aspect: PhotoAspect { didSet { defaults.set(aspect.rawValue, forKey: "aspect") } }
    var format: PhotoFormat { didSet { defaults.set(format.rawValue, forKey: "format") } }
    var showsGrid: Bool { didSet { defaults.set(showsGrid, forKey: "showsGrid") } }
    var showsHistogram: Bool { didSet { defaults.set(showsHistogram, forKey: "showsHistogram") } }
    /// 화면 위쪽에 늘 놓아 둘 항목.
    var photoPins: [CameraOption] { didSet { defaults.set(photoPins.map(\.rawValue), forKey: "photoPins") } }
    var videoPins: [CameraOption] { didSet { defaults.set(videoPins.map(\.rawValue), forKey: "videoPins") } }
    var mirrorsFrontCamera: Bool { didSet { defaults.set(mirrorsFrontCamera, forKey: "mirrorsFrontCamera") } }
    var videoQuality: VideoQuality { didSet { defaults.set(videoQuality.rawValue, forKey: "videoQuality") } }
    var recordsAudio: Bool { didSet { defaults.set(recordsAudio, forKey: "recordsAudio") } }
    var usesHaptics: Bool { didSet { defaults.set(usesHaptics, forKey: "usesHaptics") } }

    /// 기본 카메라처럼 타이머는 앱을 다시 켜면 꺼진다.
    var timer: TimerMode = .off

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hasAcceptedNotice = defaults.bool(forKey: "hasAcceptedNotice")
        flash = defaults.string(forKey: "flash").flatMap(FlashMode.init) ?? .off
        aspect = defaults.string(forKey: "aspect").flatMap(PhotoAspect.init) ?? .fourThree
        format = defaults.string(forKey: "format").flatMap(PhotoFormat.init) ?? .heif
        showsGrid = defaults.bool(forKey: "showsGrid")
        showsHistogram = defaults.bool(forKey: "showsHistogram")
        photoPins = Self.pins(defaults, "photoPins") ?? [.flash, .timer]
        videoPins = Self.pins(defaults, "videoPins") ?? [.light, .audio, .quality]
        mirrorsFrontCamera = defaults.bool(forKey: "mirrorsFrontCamera")
        videoQuality = defaults.string(forKey: "videoQuality").flatMap(VideoQuality.init) ?? .hd30
        recordsAudio = defaults.object(forKey: "recordsAudio") as? Bool ?? true
        usesHaptics = defaults.object(forKey: "usesHaptics") as? Bool ?? true
    }

    private static func pins(_ defaults: UserDefaults, _ key: String) -> [CameraOption]? {
        defaults.stringArray(forKey: key)?.compactMap(CameraOption.init)
    }
}
