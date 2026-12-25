import Foundation
import Testing
@testable import Mooment

@MainActor
struct LockScreenTests {
    let library = FakeLibrary()

    private func folder() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func files(in folder: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
    }

    /// 앱을 다시 켜도 남는 설정은 모두 잠금화면 카메라로 넘어가야 한다. 설정을 더하고 목록에 빠뜨리면 여기서 걸린다.
    @Test func everySavedSettingIsHandedOver() {
        let properties = Mirror(reflecting: AppSettings(defaults: freshDefaults())).children.compactMap(\.label)
            .filter { $0.hasPrefix("_") && !$0.hasPrefix("_$") }.map { String($0.dropFirst()) }
        #expect(Set(properties) == Set(AppSettings.keys + ["flash", "timer"]))
    }

    @Test func settingsSurviveTheHandOver() {
        let settings = AppSettings(defaults: freshDefaults())
        settings.hasAcceptedNotice = true
        settings.aspect = .square
        settings.format = .jpeg
        settings.showsGrid = true
        settings.showsLevel = true
        settings.stampsDate = true
        settings.mirrorsFrontCamera = true
        settings.recordsAudio = false
        settings.usesHaptics = false
        settings.videoQuality = .uhd60
        settings.photoPins = [.grid, .dateStamp]
        settings.flash = .on

        let copy = AppSettings(snapshot: settings.snapshot, defaults: freshDefaults())
        #expect(copy.hasAcceptedNotice && copy.showsGrid && copy.showsLevel && copy.stampsDate && copy.mirrorsFrontCamera)
        #expect(copy.aspect == .square && copy.format == .jpeg && copy.videoQuality == .uhd60)
        #expect(!copy.recordsAudio && !copy.usesHaptics)
        #expect(copy.photoPins == [.grid, .dateStamp])
        #expect(copy.flash == .off)
        // 앱을 한 번도 열지 않았으면 넘겨받은 값이 없다.
        #expect(AppSettings(snapshot: Data(), defaults: freshDefaults()).aspect == .fourThree)
    }

    /// 잠금화면에서 바꾼 설정은 앱에서도 바뀌고, 앱을 다시 켜도 남는다.
    @Test func appTakesOverSettingsChangedOnTheLockScreen() {
        let lockScreen = AppSettings(defaults: freshDefaults())
        lockScreen.aspect = .sixteenNine
        lockScreen.format = .jpeg
        lockScreen.showsGrid = true
        lockScreen.showsLevel = true
        lockScreen.showsHistogram = true
        lockScreen.stampsDate = true
        lockScreen.photoPins = [.level]
        lockScreen.videoPins = [.grid]
        lockScreen.mirrorsFrontCamera = true
        lockScreen.videoQuality = .uhd60
        lockScreen.recordsAudio = false
        lockScreen.usesHaptics = false

        let defaults = freshDefaults()
        let app = AppSettings(defaults: defaults)
        app.apply(lockScreen.snapshot)
        for settings in [app, AppSettings(defaults: defaults)] {
            #expect(settings.aspect == .sixteenNine && settings.format == .jpeg && settings.videoQuality == .uhd60)
            #expect(settings.showsGrid && settings.showsLevel && settings.showsHistogram && settings.stampsDate && settings.mirrorsFrontCamera)
            #expect(settings.photoPins == [.level] && settings.videoPins == [.grid])
            #expect(!settings.recordsAudio && !settings.usesHaptics)
        }
        #expect(!app.hasAcceptedNotice)
    }

    #if SELLS_PRO
    /// 4KB를 넘으면 시스템이 저장하지 않는다.
    @Test func handedOverValuesStaySmall() throws {
        let settings = AppSettings(defaults: freshDefaults())
        settings.photoPins = CameraOption.allCases
        settings.videoPins = CameraOption.allCases
        settings.aspect = .sixteenNine
        settings.usesHaptics = true
        let context = CaptureIntent.AppContext(isPro: true, settings: settings.snapshot)
        #expect(try JSONEncoder().encode(context).count < 2048)
    }
    #endif

    /// 잠금화면 카메라는 언제든 꺼질 수 있다. 사진 앱에 저장할 때까지는 앱이 이어받을 폴더에 있어야 한다.
    @Test func keepsCapturesForTheAppUntilTheyAreSaved() async throws {
        let unsaved = try folder(), review = try folder()
        let model = CameraModel(
            engine: FakeEngine(), settings: AppSettings(defaults: freshDefaults()), quota: ShotQuota(defaults: freshDefaults()),
            store: Store(isPro: true), ads: FakeAds(), library: library, host: FakeHost(),
            reviewFolder: review, unsavedFolder: unsaved, authorize: { _ in true }
        )
        await library.hold()
        let shot = Task { await model.capture() }
        #expect(await waitUntil { await library.isWaiting })
        #expect(files(in: unsaved).count == 1)
        await library.release()
        await shot.value
        #expect(files(in: unsaved).isEmpty)
        #expect(files(in: review).count == 1)
        #expect(FileManager.default.fileExists(atPath: try #require(model.items.first).url.path))

        await library.fail(with: CocoaError(.fileWriteOutOfSpace))
        await model.capture()
        #expect(files(in: unsaved).count == 1)
        #expect(model.items.first?.isSaved == false)
    }

    /// 앱에서는 권한이 없어서 저장하지 못한 사진을 버리고 다시 찍게 한다. 잠금화면에서는 남겨 두고 앱이 나중에 저장한다.
    @Test func keepsLockScreenCapturesWithoutPhotoAccess() async throws {
        let unsaved = try folder()
        let model = CameraModel(
            engine: FakeEngine(), settings: AppSettings(defaults: freshDefaults()), quota: ShotQuota(defaults: freshDefaults()),
            store: Store(isPro: true), ads: FakeAds(), library: library, host: FakeHost(),
            reviewFolder: try folder(), unsavedFolder: unsaved, authorize: { _ in true }
        )
        await library.fail(with: SaveError.denied)
        await model.capture()
        #expect(files(in: unsaved).count == 1)
        #expect(model.items.first?.isSaved == false)
        #expect(model.notice == .photosDenied)
    }

    /// 잠긴 화면에서는 권한을 물을 수 없어서 앱이 미리 묻는다. 잠금화면에서 찍을 수 없는 사람에게는 묻지 않는다.
    @Test func asksForPhotoAccessAheadOnlyForPro() async {
        for isPro in [false, true] {
            let library = FakeLibrary()
            let model = CameraModel(
                engine: FakeEngine(), settings: AppSettings(defaults: freshDefaults()), quota: ShotQuota(defaults: freshDefaults()),
                store: Store(isPro: isPro), ads: FakeAds(), library: library, host: FakeHost(),
                reviewFolder: freshFolder(), authorize: { _ in true }
            )
            await model.prepareForLockScreen()
            #expect(await library.accessRequests == (isPro ? 1 : 0))
            // 이미 거절했으면 다시 물을 수 없으므로 설정 앱을 열라고 알린다.
            await library.set(.denied)
            await model.openedFromLockScreen()
            #expect(model.notice == (isPro ? .lockScreenNeedsPhotos : nil))
        }
    }

    #if SELLS_PRO
    @Test func appSavesWhatTheLockScreenCouldNot() async throws {
        let session = try folder(), nested = session.appending(path: "Unsaved")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        for name in ["a.heic", "b.jpg", "c.mov", "note.txt"] { try Data([1]).write(to: nested.appending(path: name)) }

        await library.fail(with: CocoaError(.fileWriteOutOfSpace))
        #expect(await LockedCaptures.save(contentsOf: session, into: library) == false)
        #expect(files(in: nested).count == 4)

        await library.fail(with: nil)
        #expect(await LockedCaptures.save(contentsOf: session, into: library))
        #expect(await library.saved.count == 2)
        #expect(await library.savedVideos.count == 1)
        #expect(files(in: nested) == ["note.txt"])
    }
    #endif

    /// 잠금화면 버튼으로 앱을 열면 다른 화면을 닫고 카메라를 보여 준다. 카메라가 바로 켜지지 않으면 시스템이 앱을 종료한다.
    @Test func openingFromTheLockScreenShowsTheCamera() async throws {
        let model = CameraModel(
            engine: FakeEngine(), settings: AppSettings(defaults: freshDefaults()), quota: ShotQuota(defaults: freshDefaults()),
            store: Store(isPro: false), ads: FakeAds(), library: library, host: FakeHost(),
            reviewFolder: freshFolder(), authorize: { _ in true }
        )
        model.isSettingsPresented = true
        model.isReviewPresented = true
        model.isPaywallPresented = true
        model.showCamera()
        #expect(!model.isSettingsPresented && !model.isReviewPresented && !model.isPaywallPresented)
    }
}
