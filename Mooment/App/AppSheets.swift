import SwiftUI

/// 카메라 위에 뜨는 설정과 구입 화면. 잠금화면 카메라에는 없어서 `CameraView`와 나눠 둔다.
struct AppSheets: ViewModifier {
    @Environment(CameraModel.self) private var model

    func body(content: Content) -> some View {
        @Bindable var model = model
        content
            .sheet(isPresented: $model.isPaywallPresented, onDismiss: { model.showHeldNotice() }) { PaywallView(reason: model.paywallReason) }
            .sheet(isPresented: $model.isSettingsPresented, onDismiss: { Task { await model.resumePreview() } }) { SettingsView() }
    }
}
