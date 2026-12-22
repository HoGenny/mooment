import SwiftUI

/// 옵션 창과 화면 위쪽에 놓이는 항목. 선언한 순서대로 옵션 창에 나온다.
/// 자주 바꾸는 구도 → 빛 → 수동 조절 → 나머지 순서다.
enum CameraOption: String, CaseIterable, Identifiable {
    case audio, quality, timer, aspect, grid
    case flash, light, exposure, focus
    case shutterSpeed, whiteBalance, aperture
    case histogram, format, settings

    var id: Self { self }

    var title: String {
        switch self {
        case .flash: "플래시"
        case .light: "조명"
        case .audio: "소리"
        case .aspect: "비율"
        case .timer: "타이머"
        case .quality: "화질"
        case .exposure: "노출"
        case .format: "포맷"
        case .aperture: "렌즈 조리개"
        case .focus: "초점"
        case .shutterSpeed: "셔터 속도"
        case .whiteBalance: "화이트 밸런스"
        case .histogram: "히스토그램"
        case .grid: "격자"
        case .settings: "설정"
        }
    }

    /// 켜고 끄기만 하는 항목. 위쪽 아이콘을 누르면 바로 바뀐다.
    var isToggle: Bool { [.light, .audio, .histogram, .grid].contains(self) }

    /// 이 모드와 렌즈에서 실제로 동작하는 항목만 보여 준다.
    static func available(mode: CaptureMode, lens: LensInfo?) -> [CameraOption] {
        allCases.filter { option in
            switch option {
            case .flash, .aspect, .timer, .format, .histogram: mode == .photo
            case .light: mode == .video && lens?.hasTorch == true
            case .audio, .quality: mode == .video
            case .aperture: (lens?.apertureStops.count ?? 0) > 1
            case .focus: lens?.supportsManualFocus == true
            case .shutterSpeed: lens?.shutterStops.isEmpty == false
            case .whiteBalance: lens?.supportsWhiteBalance == true
            case .exposure, .grid, .settings: true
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
        case .auto: "자동"
        case .tungsten: "백열등"
        case .fluorescent: "형광등"
        case .daylight: "맑은 날"
        case .cloudy: "흐린 날"
        case .shade: "그늘"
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

    var availableOptions: [CameraOption] { CameraOption.available(mode: mode, lens: lens) }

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
        case .audio, .quality, .format, .settings: false
        }
    }

    /// VoiceOver가 읽는 현재 값.
    func valueLabel(_ option: CameraOption) -> String {
        switch option {
        case .flash: settings.flash.label
        case .light: isVideoLightOn ? "켬" : "끔"
        case .audio: isRecordingAudio ? "켬" : "끔"
        case .aspect: settings.aspect.label
        case .timer: settings.timer.label
        case .quality: lens?.activeQuality?.label ?? ""
        case .exposure: OptionText.exposure(controls.exposureBias)
        case .format: settings.format.label
        case .aperture: controls.aperture.map(OptionText.aperture) ?? "자동"
        case .focus: controls.lensPosition == nil ? "자동" : "수동"
        case .shutterSpeed: controls.shutter.map(OptionText.shutter) ?? "자동"
        case .whiteBalance: whiteBalance.label
        case .histogram: settings.showsHistogram ? "켬" : "끔"
        case .grid: settings.showsGrid ? "켬" : "끔"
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
        default: break
        }
    }
}

enum OptionText {
    static func exposure(_ bias: Float) -> String { bias == 0 ? "0.0" : String(format: "%+.1f", bias) }
    static func aperture(_ value: Float) -> String { String(format: "ƒ%.1f", value) }
    static func shutter(_ seconds: Double) -> String {
        guard seconds > 0, seconds.isFinite else { return "" }
        return seconds < 1 ? "1/\(Int((1 / seconds).rounded()))" : "\(Int(seconds.rounded()))초"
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
        case .off: "끔"
        case .auto: "자동"
        case .on: "켬"
        }
    }
}

extension TimerMode {
    var label: String { self == .off ? "끔" : "\(rawValue)초" }
}

extension PhotoFormat {
    var label: String { self == .heif ? "HEIF" : "JPEG" }
}
