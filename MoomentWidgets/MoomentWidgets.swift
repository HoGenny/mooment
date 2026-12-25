import SwiftUI
import WidgetKit

/// 잠금화면 아래쪽, 제어 센터, 동작 버튼에 놓을 수 있는 버튼.
@main
struct MoomentWidgets: WidgetBundle {
    var body: some Widget {
        OpenCameraControl()
        #if SELLS_PRO
        CaptureControl()
        #endif
    }
}

struct OpenCameraControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.mooment.app.open-camera") {
            ControlWidgetButton(action: OpenCameraIntent()) { Label("카메라 열기", systemImage: "camera") }
        }
        .displayName("카메라 열기")
        .description("소리 없이 찍는 카메라를 열어요.")
    }
}

#if SELLS_PRO
struct CaptureControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.mooment.app.capture") {
            ControlWidgetButton(action: CaptureIntent()) { Label("바로 찍기", systemImage: "camera.fill") }
        }
        .displayName("바로 찍기")
        .description("잠금을 풀지 않고 소리 없이 찍어요. Pro 기능이에요.")
    }
}
#endif
