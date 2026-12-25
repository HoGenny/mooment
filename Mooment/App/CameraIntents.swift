import AppIntents
import Foundation

/// 이 파일은 앱, 잠금화면 카메라, 버튼 세 타깃에 모두 들어간다.
enum AppLaunch {
    /// 버튼으로 앱이 열렸을 때 할 일. 앱에서만 정한다.
    @MainActor static var onOpen: () -> Void = {}
}

/// 잠금을 풀고 앱의 카메라를 연다.
struct OpenCameraIntent: OpenIntent {
    static let title: LocalizedStringResource = "카메라 열기"
    static let description = IntentDescription("소리 없이 찍는 카메라를 열어요.")

    enum Screen: String, AppEnum {
        case camera
        static let typeDisplayRepresentation: TypeDisplayRepresentation = "화면"
        static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [.camera: "카메라"]
    }

    @Parameter(title: "화면") var target: Screen

    init() { target = .camera }

    @MainActor func perform() async throws -> some IntentResult {
        AppLaunch.onOpen()
        return .result()
    }
}

#if SELLS_PRO
/// 잠금을 풀지 않고 찍는다. 잠금화면에서는 `MoomentCapture`가, 그 밖에서는 앱이 열린다. 고르는 것은 시스템이다.
struct CaptureIntent: CameraCaptureIntent {
    static let title: LocalizedStringResource = "바로 찍기"
    static let description = IntentDescription("잠금화면에서 소리 없이 찍는 카메라를 열어요.")

    /// 잠금화면 카메라는 앱의 저장소와 네트워크를 쓸 수 없어서, 필요한 값을 앱이 미리 넘겨 둔다. 4KB를 넘으면 안 된다.
    struct AppContext: Codable, Equatable, Sendable {
        var isPro = false
        /// `AppSettings.snapshot`.
        var settings = Data()
        /// 잠금화면 카메라에서 설정을 바꿨는지. 앱이 이어받으면 꺼진다.
        var hasNewSettings = false
    }

    @MainActor func perform() async throws -> some IntentResult {
        AppLaunch.onOpen()
        return .result()
    }
}
#endif
