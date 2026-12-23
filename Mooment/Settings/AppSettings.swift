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
    var aspect: PhotoAspect { didSet { defaults.set(aspect.rawValue, forKey: "aspect") } }
    var format: PhotoFormat { didSet { defaults.set(format.rawValue, forKey: "format") } }
    var showsGrid: Bool { didSet { defaults.set(showsGrid, forKey: "showsGrid") } }
    var showsLevel: Bool { didSet { defaults.set(showsLevel, forKey: "showsLevel") } }
    var showsHistogram: Bool { didSet { defaults.set(showsHistogram, forKey: "showsHistogram") } }
    /// 사진에 날짜를 찍을지. Pro일 때만 적용된다(`CameraModel.stampsDate`).
    var stampsDate: Bool { didSet { defaults.set(stampsDate, forKey: "stampsDate") } }
    /// 화면 위쪽에 늘 놓아 둘 항목.
    var photoPins: [CameraOption] { didSet { defaults.set(photoPins.map(\.rawValue), forKey: "photoPins") } }
    var videoPins: [CameraOption] { didSet { defaults.set(videoPins.map(\.rawValue), forKey: "videoPins") } }
    var mirrorsFrontCamera: Bool { didSet { defaults.set(mirrorsFrontCamera, forKey: "mirrorsFrontCamera") } }
    var videoQuality: VideoQuality { didSet { defaults.set(videoQuality.rawValue, forKey: "videoQuality") } }
    var recordsAudio: Bool { didSet { defaults.set(recordsAudio, forKey: "recordsAudio") } }
    var usesHaptics: Bool { didSet { defaults.set(usesHaptics, forKey: "usesHaptics") } }

    /// 플래시와 타이머는 앱을 다시 켜면 꺼진다. 며칠 전에 켜 둔 플래시가 자는 아이 앞에서 터지면 안 된다.
    var flash = FlashMode.off
    var timer = TimerMode.off

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        hasAcceptedNotice = defaults.bool(forKey: "hasAcceptedNotice")
        aspect = defaults.string(forKey: "aspect").flatMap(PhotoAspect.init) ?? .fourThree
        format = defaults.string(forKey: "format").flatMap(PhotoFormat.init) ?? .heif
        showsGrid = defaults.bool(forKey: "showsGrid")
        showsLevel = defaults.bool(forKey: "showsLevel")
        showsHistogram = defaults.bool(forKey: "showsHistogram")
        stampsDate = defaults.bool(forKey: "stampsDate")
        photoPins = Self.pins(defaults, "photoPins") ?? [.flash, .timer]
        videoPins = Self.pins(defaults, "videoPins") ?? [.light, .audio, .quality]
        mirrorsFrontCamera = defaults.bool(forKey: "mirrorsFrontCamera")
        videoQuality = defaults.string(forKey: "videoQuality").flatMap(VideoQuality.init) ?? .hd30
        recordsAudio = defaults.object(forKey: "recordsAudio") as? Bool ?? true
        usesHaptics = defaults.object(forKey: "usesHaptics") as? Bool ?? true
    }

    // MARK: 잠금화면 카메라에 넘기기

    static let keys = [
        "hasAcceptedNotice", "aspect", "format", "showsGrid", "showsLevel", "showsHistogram", "stampsDate",
        "photoPins", "videoPins", "mirrorsFrontCamera", "videoQuality", "recordsAudio", "usesHaptics",
    ]

    /// 지금 설정을 통째로 담은 값.
    var snapshot: Data {
        let values = defaults.dictionaryWithValues(forKeys: Self.keys).filter { !($0.value is NSNull) }
        return (try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)) ?? Data()
    }

    /// `snapshot`을 `defaults`에 풀어 놓고 시작한다.
    convenience init(snapshot: Data, defaults: UserDefaults) {
        let values = try? PropertyListSerialization.propertyList(from: snapshot, format: nil) as? [String: Any]
        for (key, value) in values ?? [:] where Self.keys.contains(key) { defaults.set(value, forKey: key) }
        self.init(defaults: defaults)
    }

    /// 잠금화면 카메라에서 바꾼 설정을 이어받는다.
    func apply(_ snapshot: Data) {
        let new = AppSettings(snapshot: snapshot, defaults: defaults)
        aspect = new.aspect
        format = new.format
        showsGrid = new.showsGrid
        showsLevel = new.showsLevel
        showsHistogram = new.showsHistogram
        stampsDate = new.stampsDate
        photoPins = new.photoPins
        videoPins = new.videoPins
        mirrorsFrontCamera = new.mirrorsFrontCamera
        videoQuality = new.videoQuality
        recordsAudio = new.recordsAudio
        usesHaptics = new.usesHaptics
    }

    private static func pins(_ defaults: UserDefaults, _ key: String) -> [CameraOption]? {
        defaults.stringArray(forKey: key)?.compactMap(CameraOption.init)
    }
}
