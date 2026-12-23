import SwiftUI
import Testing
import UIKit
@testable import Mooment

struct ManualControlTests {
    private let steps = [
        LensStep(kind: .ultraWide, zoom: 0.5), LensStep(kind: .wide, zoom: 1), LensStep(kind: .telephoto, zoom: 4),
    ]

    @Test func picksLensForZoom() {
        #expect(LensStep.lens(for: 0.5, in: steps, keeping: nil) == .ultraWide)
        #expect(LensStep.lens(for: 1, in: steps, keeping: nil) == .wide)
        #expect(LensStep.lens(for: 3.9, in: steps, keeping: nil) == .wide)
        #expect(LensStep.lens(for: 8, in: steps, keeping: nil) == .telephoto)
        #expect(LensStep.lens(for: 1, in: [], keeping: nil) == nil)
    }

    @Test func keepsLensOnlyWhileItCanReachTheZoom() {
        // 매크로로 초광각을 쓰던 1배에서는 초광각을 그대로 쓴다.
        #expect(LensStep.lens(for: 1, in: steps, keeping: .ultraWide) == .ultraWide)
        // 망원은 4배보다 넓게 볼 수 없다.
        #expect(LensStep.lens(for: 2, in: steps, keeping: .telephoto) == .wide)
    }

    @Test func onlyValuesTheCombinedCameraRejectsNeedOneLens() {
        #expect(!ManualControls().needsSingleLens)
        #expect(!ManualControls(exposureBias: 1).needsSingleLens)
        #expect(ManualControls(lensPosition: 0.3).needsSingleLens)
        #expect(ManualControls(shutter: 1 / 60).needsSingleLens)
        #expect(ManualControls(temperature: 5500).needsSingleLens)
    }
}

struct HistogramTests {
    @Test func countsDarkAndBrightHalves() {
        // 왼쪽 절반은 검정, 오른쪽 절반은 흰색. 줄 끝의 여분 바이트는 세지 않는다.
        let width = 8, height = 4, bytesPerRow = 10
        var bytes = [UInt8](repeating: 128, count: bytesPerRow * height)
        for y in 0..<height { for x in 0..<width { bytes[y * bytesPerRow + x] = x < 4 ? 0 : 255 } }
        let bins = bytes.withUnsafeBytes { Histogram.luma($0, width: width, height: height, bytesPerRow: bytesPerRow, step: 1) }
        #expect(bins.count == Histogram.binCount)
        #expect(bins.first == 1 && bins.last == 1)
        #expect(bins.dropFirst().dropLast().allSatisfy { $0 == 0 })
    }

    @Test func emptyCountsStayFlat() {
        #expect(Histogram.normalized([0, 0]) == [0, 0])
        #expect(Histogram.normalized([1, 4]) == [0.5, 1])
    }
}

@MainActor
struct OptionsTests {
    let engine = FakeEngine()
    let settings = AppSettings(defaults: freshDefaults())
    let model: CameraModel

    init() {
        model = CameraModel(
            engine: engine, settings: settings, quota: ShotQuota(defaults: freshDefaults()),
            store: Store(defaults: freshDefaults()), ads: FakeAds(), library: FakeLibrary(), host: FakeHost(), authorize: { _ in true }
        )
    }

    @Test func showsOnlyOptionsThatWork() async {
        await model.activate()
        #expect(model.availableOptions == [
            .timer, .aspect, .grid, .level, .dateStamp, .flash, .exposure, .focus, .shutterSpeed, .whiteBalance, .histogram, .format, .settings,
        ])
        await model.setMode(.video)
        #expect(model.availableOptions == [
            .audio, .quality, .grid, .level, .light, .exposure, .focus, .shutterSpeed, .whiteBalance, .settings,
        ])
    }

    @Test func apertureNeedsAVariableLens() async {
        engine.apertureStops = [1.5, 2, 2.8]
        await model.activate()
        #expect(model.availableOptions.contains(.aperture))
    }

    @Test func frontCameraWithoutManualFocusHidesIt() async {
        await model.activate()
        await model.flipCamera()
        #expect(!model.availableOptions.contains(.focus))
        #expect(!model.availableOptions.contains(.light))
    }

    @Test func changedOptionsAppearNextToPinnedOnes() async {
        await model.activate()
        #expect(model.topOptions == [.flash, .timer])
        settings.aspect = .square
        model.setControls { $0.shutter = 1 / 500 }
        #expect(model.topOptions == [.flash, .timer, .aspect, .shutterSpeed])
        model.setControls { $0.shutter = nil }
        #expect(model.topOptions == [.flash, .timer, .aspect])
    }

    @Test func pinsAreLimitedAndSaved() async {
        let defaults = freshDefaults()
        let model = CameraModel(
            engine: engine, settings: AppSettings(defaults: defaults), quota: ShotQuota(defaults: freshDefaults()),
            store: Store(defaults: freshDefaults()), ads: FakeAds(), library: FakeLibrary(), host: FakeHost(), authorize: { _ in true }
        )
        model.togglePin(.histogram)
        model.togglePin(.grid)
        #expect(model.pins == [.timer, .histogram, .grid])
        model.togglePin(.timer)
        #expect(AppSettings(defaults: defaults).photoPins == [.histogram, .grid])
        #expect(AppSettings(defaults: defaults).videoPins == [.light, .audio, .quality])
    }

    @Test func manualValuesReturnToAutoWhenTheCameraChanges() async {
        await model.activate()
        model.setControls { $0.lensPosition = 0.2 }
        model.setControls { $0.lensPosition = 0.2 }
        #expect(engine.controls == [ManualControls(lensPosition: 0.2)])
        await model.flipCamera()
        #expect(model.controls == ManualControls())
        #expect(engine.controls.last == ManualControls())

        model.setControls { $0.exposureBias = 1 }
        await model.setMode(.video)
        #expect(model.controls == ManualControls())
    }

    /// Camera Control로 바꾼 값은 카메라에 이미 적용돼 있어서 다시 보내지 않는다.
    @Test func exposureFromCameraControlIsShown() async {
        await model.activate()
        engine.sink.yield(.exposureChanged(1))
        #expect(await waitUntil { model.controls.exposureBias == 1 })
        #expect(engine.controls.isEmpty)
    }

    @Test func flashAndTimerAreOffAfterRelaunch() {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults)
        settings.flash = .on
        settings.timer = .ten
        let relaunched = AppSettings(defaults: defaults)
        #expect(relaunched.flash == .off)
        #expect(relaunched.timer == .off)
    }

    @Test func tappingDoesNothingWhenEverythingIsManual() async {
        await model.activate()
        model.setControls { $0.lensPosition = 0.5 }
        model.focus(at: .zero, devicePoint: .zero, locked: false)
        #expect(engine.focusRequests == 1)
        model.setControls { $0.shutter = 1 / 60 }
        model.focus(at: .zero, devicePoint: .zero, locked: false)
        #expect(engine.focusRequests == 1)
    }

    @Test func optionTexts() {
        #expect(OptionText.shutter(1 / 125) == "1/125")
        #expect(OptionText.shutter(0) == "")
        #expect(OptionText.exposure(0) == "0.0")
        #expect(OptionText.exposure(2.0 / 3) == "+0.7")
        #expect(OptionText.exposure(-1) == "-1.0")
        #expect(OptionText.aperture(1.8) == "ƒ1.8")
    }

    /// 없는 이름을 쓰면 버튼이 빈칸으로 나온다.
    @Test func everySymbolExists() {
        let names = FlashMode.allCases.map(\.symbol) + WhiteBalancePreset.allCases.map(\.symbol) + [
            "mic.fill", "mic.slash.fill", "viewfinder", "timer", "plusminus", "camera.aperture", "dot.viewfinder",
            "cloud.sun", "grid", "gearshape", "person.fill", "mountain.2.fill", "pin", "pin.fill", "xmark", "camera.macro", "arrow.triangle.2.circlepath",
        ]
        for name in names { #expect(UIImage(systemName: name) != nil, "\(name)") }
    }
}

@MainActor
struct OptionLayoutTests {
    private let insets = EdgeInsets(top: 62, leading: 0, bottom: 34, trailing: 0)
    private func layout(panel: CGFloat? = nil) -> CameraLayout {
        CameraLayout(size: CGSize(width: 402, height: 778), insets: insets, aspect: .fourThree, panelHeight: panel)
    }

    /// 기대값은 iPhone 17 Pro 기본 카메라 화면에서 잰 위치(pt).
    @Test func matchesTheNativeCamera() {
        let resting = layout()
        #expect(abs(resting.shutterRow - 720) < 3)
        #expect(abs(resting.zoomRow - 628) < 3)
    }

    /// 옵션 창을 열어도 미리보기는 그대로이고, 배율과 셔터가 창과 겹치지 않는다.
    @Test func trayNeverCoversTheShutter() {
        let small = CameraLayout(
            size: CGSize(width: 375, height: 667), insets: EdgeInsets(), aspect: .fourThree, panelHeight: OptionTray.height
        )
        for open in [layout(panel: OptionTray.height), small] {
            let trayTop = open.size.height - CameraLayout.floatingMargin - OptionTray.height
            #expect(open.shutterRow + 40 < trayTop)
            #expect(open.zoomRow + 22 < open.shutterRow - 40)
            #expect(open.zoomRow - 22 > open.preview.minY)
        }
        #expect(layout(panel: OptionTray.height).preview == layout().preview)
    }

    @Test func sliderFindsTheNearestDot() {
        for dot in 0..<20 {
            let position = DotSlider.offset(of: dot, count: 20, isDense: true)
            #expect(DotSlider.index(at: position, count: 20, isDense: true) == dot)
        }
        #expect(DotSlider.index(at: -1, count: 13, isDense: false) == 0)
        #expect(DotSlider.index(at: 2, count: 13, isDense: false) == 12)
        #expect(OptionTray.nearest(Float(0.7), in: ManualControls.exposureStops) == 8)
    }
}
