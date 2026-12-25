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
            store: Store(defaults: freshDefaults()), ads: FakeAds(), library: FakeLibrary(), host: FakeHost(),
            reviewFolder: freshFolder(), authorize: { _ in true }
        )
    }

    @Test func showsOnlyOptionsThatWork() async {
        await model.activate()
        let photo: [CameraOption] = [
            .timer, .aspect, .grid, .level, .dateStamp, .flash, .exposure, .focus, .shutterSpeed, .whiteBalance, .histogram, .format, .settings,
        ]
        #expect(model.availableOptions == photo.filter { $0 != .dateStamp || AppConfig.sellsPro })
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
            store: Store(defaults: freshDefaults()), ads: FakeAds(), library: FakeLibrary(), host: FakeHost(),
            reviewFolder: freshFolder(), authorize: { _ in true }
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

    /// 402×874pt 아이폰의 기준 위치. 다른 기기의 배치를 고치다가 아이폰 화면이 바뀌면 알려 준다.
    @Test func keepsTheIPhonePositions() {
        let resting = layout()
        #expect(abs(resting.shutter.y - 720) < 3)
        #expect(abs(resting.zoom.y - 628) < 3)
    }

    /// 옵션 창을 열어도 미리보기는 그대로이고, 배율과 셔터가 창과 겹치지 않는다.
    @Test func trayNeverCoversTheShutter() {
        let small = CameraLayout(
            size: CGSize(width: 375, height: 667), insets: EdgeInsets(), aspect: .fourThree, panelHeight: OptionTray.height
        )
        for open in [layout(panel: OptionTray.height), small] {
            let trayTop = open.size.height - CameraLayout.floatingMargin - OptionTray.height
            #expect(open.shutter.y + 40 < trayTop)
            #expect(open.zoom.y + 22 < open.shutter.y - 40)
            #expect(open.zoom.y - 22 > open.preview.minY)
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

/// 아이패드, 접고 펴는 아이폰, 크기를 바꾼 창에서도 버튼이 서로 겹치거나 화면 밖으로 나가지 않는지 본다.
@MainActor
struct AdaptiveLayoutTests {
    struct Window: CustomTestStringConvertible, Sendable {
        let name: String
        let width, height: CGFloat
        var top: CGFloat = 0, bottom: CGFloat = 0, leading: CGFloat = 0, trailing: CGFloat = 0
        var fold: CGRect?
        /// 장면이 가로로 긴지. `nil`이면 두 경우를 모두 본다.
        var isLandscape: Bool?
        var testDescription: String { name }
    }

    nonisolated static let windows: [Window] = [
        Window(name: "아이패드 13 세로", width: 1024, height: 1366, top: 24, bottom: 20),
        Window(name: "아이패드 13 가로", width: 1366, height: 1024, top: 24, bottom: 20),
        Window(name: "아이패드 미니 세로", width: 744, height: 1133, top: 24, bottom: 20),
        Window(name: "아이패드 미니 가로", width: 1133, height: 744, top: 24, bottom: 20),
        Window(name: "아이패드 반쪽 창", width: 678, height: 1024, top: 24, bottom: 20),
        Window(name: "아이패드 좁은 창", width: 375, height: 1024, top: 24, bottom: 20),
        Window(name: "가장 작은 창", width: 320, height: 480),
        Window(name: "가장 작은 창, 안전 영역 있음", width: 320, height: 480, top: 24, bottom: 20),
        Window(name: "낮고 좁은 창", width: 480, height: 640, top: 24, bottom: 20),
        Window(name: "거의 정사각형 창", width: 480, height: 480, top: 24, bottom: 20),
        Window(name: "아이폰 SE", width: 375, height: 667, top: 20),
        Window(name: "아이폰 SE, 화면 확대", width: 320, height: 568, top: 20),
        Window(name: "낮고 넓은 창", width: 700, height: 420, top: 24),
        Window(name: "Duo 바깥 화면", width: 466, height: 678, bottom: 34, trailing: 84),
        Window(name: "Duo 바깥 화면, 반대쪽", width: 466, height: 678, bottom: 34, leading: 84),
        Window(name: "Duo 펼침 가로", width: 951, height: 669, bottom: 34),
        Window(name: "Duo 펼침 가로, 시계 있음", width: 951, height: 669, bottom: 34, trailing: 84),
        Window(name: "Duo 펼침 세로", width: 669, height: 951, bottom: 34),
        Window(name: "Duo 반 접음 가로", width: 951, height: 669, bottom: 34, fold: CGRect(x: 455.5, y: 0, width: 40, height: 669)),
        Window(name: "Duo 반 접음 가로, 반대쪽", width: 951, height: 669, bottom: 34, leading: 84,
               fold: CGRect(x: 455.5, y: 0, width: 40, height: 669)),
        Window(name: "Duo 반 접음 세로", width: 669, height: 951, bottom: 34, fold: CGRect(x: 0, y: 455.5, width: 669, height: 40)),
    ]

    private func layout(_ window: Window, _ aspect: PhotoAspect, _ isLandscape: Bool, isOpen: Bool = false) -> CameraLayout {
        CameraLayout(
            size: CGSize(width: window.width - window.leading - window.trailing, height: window.height - window.top - window.bottom),
            insets: EdgeInsets(top: window.top, leading: window.leading, bottom: window.bottom, trailing: window.trailing),
            aspect: aspect, isLandscape: isLandscape, fold: window.fold, panelHeight: isOpen ? OptionTray.height : nil
        )
    }

    /// 누를 수 있는 것들이 차지하는 자리.
    private func buttons(_ layout: CameraLayout, isOpen: Bool) -> [(String, CGRect)] {
        func rect(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) -> CGRect {
            CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
        }
        var result = [
            ("shutter", rect(layout.shutter.x, layout.shutter.y, 80 * (layout.column?.scale ?? 1), 80 * (layout.column?.scale ?? 1))),
            ("zoom", rect(layout.zoom.x, layout.zoom.y, 190, 38)),
        ]
        if isOpen { result.append(("tray", layout.tray)) }
        if let column = layout.column {
            let side = CameraLayout.sideButton * column.scale
            result += [
                ("macro", rect(column.x, column.macro, side, side)), ("flip", rect(column.x, column.flip, side, side)),
                ("options", rect(column.x, column.options, side, side)),
                ("mode", rect(column.x, column.mode, 62 * column.scale, 88 * column.scale)),
                ("thumbnail", rect(column.x, column.thumbnail, side, side)),
            ]
        } else {
            let side = CameraLayout.sideButton, x = layout.rowWidth / 2 - CameraLayout.sideInset
            result += [
                ("macro", rect(layout.shutter.x - x, layout.shutter.y, side, side)),
                ("options", rect(layout.shutter.x + x, layout.shutter.y, side, side)),
            ]
            if !isOpen { result.append(("modeRow", rect(layout.size.width / 2, layout.modeRow, layout.rowWidth - 60, side))) }
        }
        return result
    }

    @Test(arguments: windows, [false, true]) func nothingOverlapsOrLeavesTheScreen(window: Window, isOpen: Bool) {
        for aspect in PhotoAspect.allCases {
            for isLandscape in [false, true] {
                let layout = layout(window, aspect, isLandscape, isOpen: isOpen)
                let screen = CGRect(origin: .zero, size: layout.size)
                let label = "\(window.name) \(aspect) \(isLandscape ? "가로" : "세로") 장면"
                #expect(screen.insetBy(dx: -0.5, dy: -0.5).contains(layout.preview), "\(label): 미리보기 \(layout.preview)")
                let ratio = layout.preview.height / layout.preview.width
                #expect(abs(ratio - (isLandscape ? 1 / aspect.ratio : aspect.ratio)) < 0.01, "\(label): 비율")
                let buttons = buttons(layout, isOpen: isOpen)
                #expect(screen.contains(layout.message) && layout.message.height > 150, "\(label): 안내 \(layout.message)")
                #expect(!layout.message.intersects(buttons[0].1) || isOpen, "\(label): 안내가 셔터와 겹침")
                if let fold = window.fold {
                    #expect(!layout.message.intersects(fold), "\(label): 안내가 접히는 선 위에 있음")
                    #expect(layout.column == nil || layout.previewBottomInset == 0, "\(label): 가리지 않는데 비켜섬")
                }
                for (index, (name, frame)) in buttons.enumerated() {
                    #expect(screen.contains(frame), "\(label): \(name) \(frame)")
                    if let fold = window.fold { #expect(!frame.intersects(fold), "\(label): \(name)이 접히는 선 위에 있음") }
                    for (other, otherFrame) in buttons.dropFirst(index + 1) {
                        #expect(!frame.intersects(otherFrame), "\(label): \(name) \(frame) \(other) \(otherFrame)")
                    }
                }
            }
        }
    }

    /// 넓은 화면에서는 옵션 창을 뺀 어떤 버튼도 장면을 가리지 않는다. 배율은 장면 위에 둔다.
    @Test(arguments: windows.filter { $0.width > 500 || $0.leading + $0.trailing > 0 })
    func controlsStayBesideTheScene(window: Window) {
        for aspect in PhotoAspect.allCases {
            for isLandscape in [false, true] {
                let layout = layout(window, aspect, isLandscape)
                for (name, frame) in buttons(layout, isOpen: false) where name != "zoom" {
                    #expect(!frame.intersects(layout.preview), "\(window.name) \(aspect) \(name) \(frame) \(layout.preview)")
                }
            }
        }
    }

    /// 반쯤 접으면 장면은 한쪽에, 버튼은 반대쪽에 있다.
    @Test(arguments: windows.filter { $0.fold != nil }) func splitsAtTheFold(window: Window) throws {
        let fold = try #require(window.fold)
        for isLandscape in [false, true] {
            #expect(!layout(window, .fourThree, isLandscape).preview.intersects(fold))
        }
    }

    /// 옵션 창을 여닫거나 비율을 바꿔도 셔터와 위쪽 아이콘은 제자리에 있다.
    @Test(arguments: windows.filter { min($0.width, $0.height) >= 700 }) func shutterStaysPut(window: Window) {
        let resting = layout(window, .fourThree, false)
        #expect(layout(window, .fourThree, false, isOpen: true).shutter == resting.shutter)
        #expect(layout(window, .square, false).shutter == resting.shutter)
        #expect(layout(window, .square, false).topRow == resting.topRow)
        #expect(layout(window, .fourThree, false, isOpen: true).preview == resting.preview)
    }

    /// 화면에 붙은 아이콘은 창이 기기를 따라 돌면 돌지 않고, 창이 고정돼 있으면 기기를 돌린 만큼 돈다.
    @Test(arguments: [(90, 90, 0), (0, 0, 0), (90, 0, 90), (90, 180, -90), (0, 270, 90), (270, 0, -90)] as [(CGFloat, CGFloat, Double)])
    func iconsFollowGravity(preview: CGFloat, capture: CGFloat, expected: Double) {
        #expect(PreviewRotation.iconRotation(preview: preview, capture: capture) == expected)
    }

    @Test func sceneShapeFollowsTheRotation() {
        #expect(!PreviewRotation.isLandscape(width: 4032, height: 3024, angle: 90))
        #expect(PreviewRotation.isLandscape(width: 4032, height: 3024, angle: 180))
        #expect(!PreviewRotation.isLandscape(width: 3024, height: 4032, angle: 0))
        #expect(PreviewRotation.isLandscape(width: 3024, height: 4032, angle: 270))
    }
}
