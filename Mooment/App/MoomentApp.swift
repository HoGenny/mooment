import SwiftUI

@main
struct MoomentApp: App {
    @State private var settings: AppSettings
    @State private var store: Store
    @State private var camera: CameraModel

    init() {
        let settings = AppSettings()
        let store = Store()
        _settings = State(initialValue: settings)
        _store = State(initialValue: store)
        _camera = State(initialValue: CameraModel(
            engine: makeCameraEngine(),
            settings: settings,
            quota: ShotQuota(),
            store: store,
            ads: GoogleRewardedAds(),
            library: PhotoLibrarySaver()
        ))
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
        }
    }
}

@MainActor
private func makeCameraEngine() -> any CameraEngine {
    #if targetEnvironment(simulator)
    SimulatedCameraEngine()
    #else
    CaptureSessionEngine()
    #endif
}

struct RootView: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        if settings.hasAcceptedNotice {
            CameraView()
        } else {
            OnboardingView { settings.hasAcceptedNotice = true }
        }
    }
}
