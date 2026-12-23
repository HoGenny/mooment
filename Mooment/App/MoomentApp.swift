import AVFoundation
import LockedCameraCapture
import SwiftUI

@main
struct MoomentApp: App {
    @State private var settings: AppSettings
    @State private var store: Store
    @State private var camera: CameraModel
    @Environment(\.scenePhase) private var scenePhase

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
                .task { await LockedCaptures.watch(savingTo: PhotoLibrarySaver()) }
                .onContinueUserActivity(NSUserActivityTypeLockedCameraCapture, perform: openFromLockScreen)
                // 앱을 나갈 때 바뀐 설정을 넘기고, 돌아오면 잠금화면에서 바꾼 것을 이어받는다.
                .onChange(of: scenePhase, initial: true) { _, phase in
                    syncWithLockScreen()
                    if phase == .active { Task { await LockedCaptures.retry(savingTo: PhotoLibrarySaver()) } }
                }
                .onChange(of: store.isPro) { syncWithLockScreen() }
        }
    }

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
        case .camera, nil: break
        }
    }
}

struct RootView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if settings.hasAcceptedNotice {
            CameraView().modifier(AppSheets())
        } else {
            OnboardingView { settings.hasAcceptedNotice = true }
        }
    }
}
