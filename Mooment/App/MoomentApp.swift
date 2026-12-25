import AVFoundation
import SwiftUI
#if SELLS_PRO
import LockedCameraCapture
#endif

@main
struct MoomentApp: App {
    @State private var settings: AppSettings
    @State private var store: Store
    @State private var camera: CameraModel
    #if SELLS_PRO
    @Environment(\.scenePhase) private var scenePhase
    #endif

    init() {
        let settings = AppSettings()
        let store = Store()
        let camera = CameraModel(
            engine: makeCameraEngine(),
            settings: settings,
            quota: ShotQuota(),
            store: store,
            ads: GoogleRewardedAds(),
            library: PhotoLibrarySaver(),
            host: AppActivity()
        )
        _settings = State(initialValue: settings)
        _store = State(initialValue: store)
        _camera = State(initialValue: camera)
        AppLaunch.onOpen = { camera.showCamera() }
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(settings)
                .environment(store)
                .environment(camera)
                .preferredColorScheme(.dark)
                .tint(.brand)
                .task { await store.start() }
                #if SELLS_PRO
                .task { await LockedCaptures.watch(savingTo: PhotoLibrarySaver()) }
                .onContinueUserActivity(NSUserActivityTypeLockedCameraCapture, perform: openFromLockScreen)
                // 앱을 나갈 때 바뀐 설정을 넘기고, 돌아오면 잠금화면에서 바꾼 것을 이어받는다.
                .onChange(of: scenePhase, initial: true) { _, phase in
                    syncWithLockScreen()
                    if phase == .active { Task { await LockedCaptures.retry(savingTo: PhotoLibrarySaver()) } }
                }
                .onChange(of: store.isPro) { syncWithLockScreen() }
                #endif
                // 아이패드에서 창을 이보다 작게 줄이면 셔터와 옵션이 들어갈 자리가 없다.
                .frame(minWidth: 320, minHeight: 480)
        }
        .windowResizability(.contentMinSize)
    }

    #if SELLS_PRO
    private func syncWithLockScreen() {
        Task {
            let hasNewSettings = await LockedCaptures.sync(isPro: store.isPro, settings: settings)
            // 화질과 소리는 카메라를 다시 맞춰야 바뀐다.
            if hasNewSettings, scenePhase == .active, camera.mode == .video { await camera.activate() }
        }
    }

    private func openFromLockScreen(_ activity: NSUserActivity) {
        guard !camera.isShowingAd else { return }
        camera.showCamera()
        switch (activity.userInfo?[LockedHandoff.key] as? String).flatMap(LockedHandoff.init) {
        case .settings: camera.isSettingsPresented = true
        case .systemSettings:
            Task {
                // 마이크를 한 번도 묻지 않았으면 설정 앱에 스위치가 없다. 여기서 바로 묻는다.
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    _ = await CameraModel.systemAuthorization(for: .audio)
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    await UIApplication.shared.open(url)
                }
            }
        case .camera, nil: Task { await camera.openedFromLockScreen() }
        }
    }
    #endif
}

struct RootView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if settings.hasAcceptedNotice {
            CameraView().modifier(AppSheets())
        } else {
            // 버튼으로 앱을 처음 열었을 때도 시스템이 닫지 않게 음량 버튼을 받아 둔다. 동의하기 전에는 찍지 않는다.
            OnboardingView { settings.hasAcceptedNotice = true }.modifier(CaptureButtons { _ in })
        }
    }
}
