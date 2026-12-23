import SwiftUI

extension EnvironmentValues {
    /// 폰이 잠긴 채로 열린 카메라인지. 이때는 공유나 다른 앱으로 이어지는 버튼을 숨긴다.
    @Entry var isLockedCamera = false
}

/// 잠금화면 카메라가 앱을 열면서 어느 화면을 보여 달라고 할지.
enum LockedHandoff: String {
    case camera, settings, systemSettings
    static let key = "destination"
}

/// 화면을 켜 두거나, 화면을 벗어난 뒤에도 저장을 마칠 시간을 얻는 일. 앱과 잠금화면 카메라가 서로 다른 방법을 써야 한다.
@MainActor
protocol HostActivity: AnyObject {
    func keepScreenOn(_ isOn: Bool)
    /// 이미 시간을 얻었으면 아무 일도 하지 않는다.
    func beginSaving()
    func endSaving()
}
