import SwiftUI

/// 옵션 창과 화면 위쪽에 놓이는 항목. 선언한 순서대로 옵션 창에 나온다.
/// 자주 바꾸는 구도 → 빛 → 수동 조절 → 나머지 순서다.
enum CameraOption: String, CaseIterable, Identifiable {
    case audio, quality, timer, aspect, grid, level, dateStamp
    case flash, light, exposure, focus
    case shutterSpeed, whiteBalance, aperture
    case histogram, format, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .flash: String(localized: "플래시")
        case .light: String(localized: "조명")
        case .audio: String(localized: "소리")
        case .aspect: String(localized: "비율")
        case .timer: String(localized: "타이머")
        case .quality: String(localized: "화질")
        case .exposure: String(localized: "노출")
        case .format: String(localized: "포맷")
        case .aperture: String(localized: "렌즈 조리개")
        case .focus: String(localized: "초점")
        case .shutterSpeed: String(localized: "셔터 속도")
        case .whiteBalance: String(localized: "화이트 밸런스")
        case .histogram: String(localized: "히스토그램")
        case .grid: String(localized: "격자")
        case .level: String(localized: "수평계")
        case .dateStamp: String(localized: "날짜")
        case .settings: String(localized: "설정")
        }
    }

    /// 켜고 끄기만 하는 항목. 위쪽 아이콘을 누르면 바로 바뀐다.
    var isToggle: Bool { [.light, .audio, .histogram, .grid, .level, .dateStamp].contains(self) }

    /// 이 모드와 렌즈에서 실제로 동작하는 항목만 보여 준다.
    static func available(mode: CaptureMode, lens: LensInfo?) -> [CameraOption] {
        allCases.filter { option in
            switch option {
            case .flash, .aspect, .timer, .format, .histogram, .dateStamp: mode == .photo
            case .light: mode == .video && lens?.hasTorch == true
            case .audio, .quality: mode == .video
            case .aperture: (lens?.apertureStops.count ?? 0) > 1
            case .focus: lens?.supportsManualFocus == true
            case .shutterSpeed: lens?.shutterStops.isEmpty == false
            case .whiteBalance: lens?.supportsWhiteBalance == true
            case .exposure, .grid, .level, .settings: true
            }
        }
    }
}

enum WhiteBalancePreset: CaseIterable {
    case auto, tungsten, fluorescent, daylight, cloudy, shade

    var temperature: Float? {
        switch self {
        case .auto: nil
        case .tungsten: 3200
        case .fluorescent: 4000
        case .daylight: 5500
        case .cloudy: 6500
        case .shade: 7500
        }
    }

    var label: String {
        switch self {
        case .auto: String(localized: "자동")
        case .tungsten: String(localized: "백열등")
        case .fluorescent: String(localized: "형광등")
        case .daylight: String(localized: "맑은 날")
        case .cloudy: String(localized: "흐린 날")
        case .shade: String(localized: "그늘")
        }
    }

    var symbol: String {
        switch self {
        case .auto: "a.circle"
        case .tungsten: "lightbulb"
        case .fluorescent: "lightbulb.led.wide"
        case .daylight: "sun.max"
        case .cloudy: "cloud"
        case .shade: "beach.umbrella"
        }
    }
}

extension CameraModel {
    static let maxPins = 3

    var availableOptions: [CameraOption] {
        CameraOption.available(mode: mode, lens: lens).filter { $0 != .dateStamp || AppConfig.sellsPro || store.isPro }
    }

    var pins: [CameraOption] { mode == .photo ? settings.photoPins : settings.videoPins }

    func togglePin(_ option: CameraOption) {
        var next = pins
        if let index = next.firstIndex(of: option) {
            next.remove(at: index)
        } else if option != .settings {
            // 자리가 없으면 가장 먼저 고정한 것이 빠진다.
            next = (next + [option]).suffix(Self.maxPins)
        }
        if mode == .photo { settings.photoPins = next } else { settings.videoPins = next }
    }

    /// 골라 둔 항목에, 기본값에서 바뀐 항목을 더한다. 무엇을 바꿔 뒀는지 늘 보이게 하려는 것이다.
    var topOptions: [CameraOption] {
        let available = availableOptions
        let pinned = pins.filter(available.contains)
        let changed = available.filter { !pinned.contains($0) && !$0.isToggle && isActive($0) }
        return Array((pinned + changed).prefix(5))
    }

    /// 강조색으로 보여 줄지.
    func isActive(_ option: CameraOption) -> Bool {
        switch option {
        case .flash: settings.flash != .off
        case .light: isVideoLightOn
        case .aspect: settings.aspect != .fourThree
        case .timer: settings.timer != .off
        case .exposure: controls.exposureBias != 0
        case .aperture: controls.aperture != nil
        case .focus: controls.lensPosition != nil
        case .shutterSpeed: controls.shutter != nil
        case .whiteBalance: controls.temperature != nil
        case .histogram: settings.showsHistogram
        case .grid: settings.showsGrid
        case .level: settings.showsLevel
        case .dateStamp: stampsDate
        case .audio, .quality, .format, .settings: false
        }
    }

    /// VoiceOver가 읽는 현재 값.
    func valueLabel(_ option: CameraOption) -> String {
        switch option {
        case .flash: settings.flash.label
        case .light: OptionText.toggle(isVideoLightOn)
        case .audio: OptionText.toggle(isRecordingAudio)
        case .aspect: settings.aspect.label
        case .timer: settings.timer.label
        case .quality: lens?.activeQuality?.label ?? ""
        case .exposure: OptionText.exposure(controls.exposureBias)
        case .format: settings.format.label
        case .aperture: controls.aperture.map(OptionText.aperture) ?? String(localized: "자동")
        case .focus: controls.lensPosition == nil ? String(localized: "자동") : String(localized: "수동")
        case .shutterSpeed: controls.shutter.map(OptionText.shutter) ?? String(localized: "자동")
        case .whiteBalance: whiteBalance.label
        case .histogram: OptionText.toggle(settings.showsHistogram)
        case .grid: OptionText.toggle(settings.showsGrid)
        case .level: OptionText.toggle(settings.showsLevel)
        case .dateStamp: OptionText.toggle(stampsDate)
        case .settings: ""
        }
    }

    var whiteBalance: WhiteBalancePreset {
        WhiteBalancePreset.allCases.first { $0.temperature == controls.temperature } ?? .auto
    }

    func toggle(_ option: CameraOption) {
        switch option {
        case .light: toggleVideoLight()
        case .audio: Task { await toggleAudio() }
        case .histogram: settings.showsHistogram.toggle()
        case .grid: settings.showsGrid.toggle()
        case .level: settings.showsLevel.toggle()
        case .dateStamp: if store.isPro { settings.stampsDate.toggle() } else { presentPaywall(.feature(.dateStamp)) }
        default: break
        }
    }
}

enum OptionText {
    static func toggle(_ isOn: Bool) -> String { isOn ? String(localized: "켬") : String(localized: "끔") }
    static func exposure(_ bias: Float) -> String { bias == 0 ? "0.0" : String(format: "%+.1f", bias) }
    static func aperture(_ value: Float) -> String { String(format: "ƒ%.1f", value) }
    static func shutter(_ seconds: Double) -> String {
        guard seconds > 0, seconds.isFinite else { return "" }
        return seconds < 1 ? "1/\(Int((1 / seconds).rounded()))" : String(localized: "\(Int(seconds.rounded()))초")
    }
}

extension FlashMode {
    var symbol: String {
        switch self {
        case .off: "bolt.slash.fill"
        case .auto: "bolt.badge.automatic.fill"
        case .on: "bolt.fill"
        }
    }

    var label: String {
        switch self {
        case .off: String(localized: "끔")
        case .auto: String(localized: "자동")
        case .on: String(localized: "켬")
        }
    }
}

extension TimerMode {
    var label: String { self == .off ? OptionText.toggle(false) : String(localized: "\(rawValue)초") }
}

extension PhotoFormat {
    var label: String { self == .heif ? "HEIF" : "JPEG" }
}
