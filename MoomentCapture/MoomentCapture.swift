import AVKit
import ExtensionKit
import LockedCameraCapture
import Photos
import SwiftUI

/// 폰이 잠긴 채로 여는 카메라. 앱의 촬영 화면을 그대로 쓰므로 "촬영됨"과 녹화 시간도 똑같이 보인다.
@main
struct MoomentCapture: LockedCameraCaptureExtension {
    var body: some LockedCameraCaptureExtensionScene {
        LockedCameraCaptureUIScene { session in LockedCameraView(session: session) }
    }
}

struct LockedCameraView: View {
    let session: LockedCameraCaptureSession
    @Environment(\.scenePhase) private var scenePhase
    @State private var camera: CameraModel?
    @State private var hasBeenActive = false
    @State private var savedSettings = Data()
    /// 잠긴 화면에서는 권한을 새로 물을 수 없다. 앱에서 모두 허용했을 때만 찍는다.
    private let canSave = PHPhotoLibrary.authorizationStatus(for: .addOnly) == .authorized

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let camera {
                Group {
                    if camera.store.isPro, camera.settings.hasAcceptedNotice, canSave { CameraView() } else {
                        LockedPreview(needsPhotoAccess: camera.store.isPro && !canSave, openApp: { openApp() })
                    }
                }
                .environment(camera)
                // 확장에서는 화면이 떠 있어도 `.background`로 시작할 수 있다. 한 번 `.active`가 될 때까지는 켜진 것으로 본다.
                .environment(\.scenePhase, hasBeenActive ? scenePhase : .active)
                .onChange(of: camera.isSettingsPresented) { _, isPresented in
                    guard isPresented else { return }
                    camera.isSettingsPresented = false
                    openApp(.settings)
                }
            }
        }
        .environment(\.isLockedCamera, true)
        // 잠긴 화면에서는 다른 앱을 열 수 없다. 권한 안내의 "설정 열기"도 앱으로 보낸다.
        .environment(\.openURL, OpenURLAction { _ in openApp(.systemSettings); return .handled })
        .preferredColorScheme(.dark)
        .tint(.brand)
        .onChange(of: scenePhase, initial: true) { _, phase in if phase == .active { hasBeenActive = true } else { Task { await keepSettings() } } }
        .task {
            guard camera == nil else { return }
            let camera = await makeCamera()
            savedSettings = camera.settings.snapshot
            self.camera = camera
        }
    }

    /// 확장의 저장소는 꺼질 때 지워진다. 여기서 바꾼 설정은 앱과 다음 잠금화면 카메라가 이어받게 넘겨 둔다.
    private func keepSettings() async {
        guard let camera, camera.settings.snapshot != savedSettings else { return }
        savedSettings = camera.settings.snapshot
        let context = CaptureIntent.AppContext(isPro: camera.store.isPro, settings: savedSettings, hasNewSettings: true)
        try? await CaptureIntent.updateAppContext(context)
    }

    private func makeCamera() async -> CameraModel {
        let context = try? await CaptureIntent.appContext
        let defaults = UserDefaults.standard
        return CameraModel(
            engine: makeCameraEngine(),
            settings: AppSettings(snapshot: context?.settings ?? Data(), defaults: defaults),
            quota: ShotQuota(defaults: defaults),
            store: Store(isPro: context?.isPro ?? false),
            ads: NoAds(),
            library: PhotoLibrarySaver(),
            host: ExtensionActivity(),
            unsavedFolder: session.sessionContentURL.appending(path: "Unsaved"),
            authorize: { AVCaptureDevice.authorizationStatus(for: $0) == .authorized }
        )
    }

    /// 잠금을 풀고 앱으로 넘어간다.
    private func openApp(_ destination: LockedHandoff = .camera) {
        Task { [session] in
            // 앱이 먼저 열리면 여기서 바꾼 설정을 놓친다.
            await keepSettings()
            await Self.open(session, destination)
        }
    }

    private nonisolated static func open(_ session: LockedCameraCaptureSession, _ destination: LockedHandoff) async {
        let activity = NSUserActivity(activityType: NSUserActivityTypeLockedCameraCapture)
        activity.userInfo = [LockedHandoff.key: destination.rawValue]
        try? await session.openApplication(for: activity)
    }
}

/// Pro가 아니거나 권한이 없으면 찍지는 않고 앱으로 이어 준다. 시스템은 카메라 화면이 없는 확장을 바로 닫으므로 미리보기는 보여 준다.
/// 구입 안내는 앱에서만 한다.
private struct LockedPreview: View {
    @Environment(CameraModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// Pro인데 사진 권한만 없는 경우. 까닭을 알려 주지 않으면 고장 난 것처럼 보인다.
    let needsPhotoAccess: Bool
    let openApp: () -> Void

    var body: some View {
        Viewfinder(onSwipe: { _ in })
            .aspectRatio(model.isPreviewLandscape ? 4 / 3 : 3 / 4, contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                VStack(spacing: 14) {
                    if needsPhotoAccess {
                        Text("무먼트 앱에서 사진 저장을 허용하면 여기서 바로 찍을 수 있어요.")
                            .font(.footnote)
                            .foregroundStyle(.white)
                            .multilineTextAlignment(.center)
                            .shadow(radius: 3)
                    }
                    Button(action: openApp) {
                        Text("잠금 풀고 찍기")
                            .font(.headline)
                            .foregroundStyle(.black)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Color.brand, in: .rect(cornerRadius: 18))
                    }
                    .buttonStyle(.plain)
                }
                .frame(maxWidth: 440)
                .padding(20)
            }
            // 음량 버튼과 카메라 컨트롤을 눌러도 앱으로 넘어간다. 이 연결이 없으면 시스템이 확장을 닫는다.
            .modifier(CaptureButtons { phase in if phase == .ended { openApp() } })
            .onChange(of: scenePhase, initial: true) { _, phase in
                switch phase {
                case .active: Task { await model.activate() }
                case .background: model.deactivate()
                default: break
                }
            }
    }
}

/// 잠금화면에서는 광고를 불러올 수 없고, Pro만 찍으므로 부를 일도 없다.
@MainActor
private final class NoAds: RewardedAds {
    func preload() {}
    func show() async -> AdResult { .unavailable }
}

/// 확장은 `UIApplication`을 쓸 수 없어서, 저장을 마칠 시간을 다른 방법으로 얻는다.
@MainActor
private final class ExtensionActivity: HostActivity {
    private var finished: DispatchSemaphore?

    /// 확장에는 화면을 켜 두는 방법이 없다.
    func keepScreenOn(_ isOn: Bool) {}

    func beginSaving() {
        guard finished == nil else { return }
        let finished = DispatchSemaphore(value: 0)
        self.finished = finished
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Saving captures") { isExpired in
            // 이 블록이 도는 동안은 확장이 멈추지 않는다. 시간이 다 되면 `isExpired`로 한 번 더 불린다.
            if isExpired { finished.signal() } else { finished.wait() }
        }
    }

    func endSaving() {
        finished?.signal()
        finished = nil
    }
}
