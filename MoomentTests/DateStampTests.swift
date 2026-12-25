import CoreImage
import Foundation
import Testing
@testable import Mooment

struct DateStampTests {
    private static func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .japanese)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    /// 일본 연호 달력을 쓰는 폰에서도 서기로 적는다.
    @Test func textFollowsTheTimeZoneButNotTheCalendar() {
        let date = Date(timeIntervalSince1970: 1_767_193_200) // 2025-12-31 15:00 UTC
        #expect(DateStamp.text(for: date, calendar: Self.calendar("Asia/Seoul")) == "'26 01 01")
        #expect(DateStamp.text(for: date, calendar: Self.calendar("UTC")) == "'25 12 31")
    }

    private static func render(_ image: CIImage) -> (pixels: [UInt8], width: Int, height: Int) {
        let width = Int(image.extent.width), height = Int(image.extent.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        CIContext().render(
            image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY)),
            toBitmap: &pixels, rowBytes: width * 4, bounds: CGRect(x: 0, y: 0, width: width, height: height),
            format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        return (pixels, width, height)
    }

    private static func gray(width: Int, height: Int) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(CGColor(gray: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// 폰을 어떻게 들고 찍어도, 셀카를 뒤집어도, 바로 세워 보면 같은 자리에 같은 글자가 있어야 한다.
    @Test(arguments: (1...8).map { CGImagePropertyOrientation(rawValue: $0)! })
    func readsTheSameInEveryOrientation(_ orientation: CGImagePropertyOrientation) throws {
        let isSideways = orientation.rawValue > 4
        let upright = Self.gray(width: 600, height: 800)
        let sensor = isSideways ? Self.gray(width: 800, height: 600) : upright
        let expected = Self.render(CIImage(cgImage: try #require(DateStamp.draw("'26 12 23", on: upright, orientation: .up))))
        let stamped = try #require(DateStamp.draw("'26 12 23", on: sensor, orientation: orientation))
        #expect(stamped.width == sensor.width && stamped.height == sensor.height)
        let actual = Self.render(CIImage(cgImage: stamped).oriented(orientation))
        #expect(actual.width == expected.width && actual.height == expected.height)

        var different = 0, lit = 0, minX = 600, minY = 800
        for index in stride(from: 0, to: expected.pixels.count, by: 4) {
            if abs(Int(expected.pixels[index]) - Int(actual.pixels[index])) > 60 { different += 1 }
            if actual.pixels[index] > 200 {
                lit += 1
                minX = min(minX, index / 4 % 600)
                minY = min(minY, index / 4 / 600)
            }
        }
        #expect(lit > 300)
        #expect(different < lit / 10)
        #expect(minX > 400 && minY > 700, "오른쪽 아래에 있어야 한다: \(minX), \(minY)")
    }

    @Test func everyDigitLooksDifferent() {
        let shapes = (0...9).map { DateStamp.path(for: "\($0)", height: 100) }
        for a in shapes.indices { for b in shapes.indices where a < b { #expect(shapes[a] != shapes[b]) } }
    }

    @Test @MainActor func isOnlyAppliedWithPro() async {
        for isPro in [true, false] {
            let settings = AppSettings(defaults: freshDefaults())
            let model = CameraModel(
                engine: FakeEngine(), settings: settings, quota: ShotQuota(defaults: freshDefaults()),
                store: Store(isPro: isPro), ads: FakeAds(), library: FakeLibrary(), host: FakeHost(),
                reviewFolder: freshFolder(), authorize: { _ in true }
            )
            model.toggle(.dateStamp)
            #expect(model.stampsDate == isPro)
            #expect(model.isPaywallPresented == !isPro)
            // 환불해서 Pro가 아니게 되면 켜 두었더라도 찍지 않는다.
            settings.stampsDate = true
            #expect(model.stampsDate == isPro)
        }
    }
}

struct LevelTests {
    /// 폰의 오른쪽이 내려가면 중력은 오른쪽을 향한다. 화면의 선은 반대로 돌아야 실제 수평과 나란하다.
    @Test func lineTurnsAgainstTheTilt() throws {
        func tilt(_ degrees: Double) -> Double? {
            let angle = degrees * .pi / 180
            return LevelView.tilt(x: sin(angle), y: -cos(angle), z: 0)
        }
        for base in [0.0, 90, -90, 180] {
            #expect(abs(try #require(tilt(base))) < 0.001)
            #expect(abs(try #require(tilt(base + 5)) + 5) < 0.001)
            #expect(abs(try #require(tilt(base - 5)) - 5) < 0.001)
        }
        #expect(LevelView.tilt(x: 0.1, y: 0.1, z: -0.99) == nil)
    }
}
