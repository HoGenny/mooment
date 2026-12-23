import CoreMotion
import SwiftUI

/// 화면 가운데의 수평계. 수평이 맞으면 한 줄로 이어지면서 강조색이 된다.
struct LevelView: View {
    @State private var tilt: Double?
    private static let length: CGFloat = 96

    var body: some View {
        let isLevel = tilt.map { abs($0) < 1 } ?? false
        ZStack {
            // 양옆의 짧은 선은 화면에 붙어 있고, 가운데 선만 실제 수평을 따라 돈다.
            HStack(spacing: Self.length + 12) {
                line(width: 18)
                line(width: 18)
            }
            line(width: Self.length).rotationEffect(.degrees(isLevel ? 0 : tilt ?? 0))
        }
        .foregroundStyle(isLevel ? Color.brand : .white)
        .shadow(color: .black.opacity(0.4), radius: 1)
        // 일부러 기울여 찍을 때는 방해하지 않는다.
        .opacity(tilt.map { abs($0) < 20 } ?? false ? 1 : 0)
        .animation(.linear(duration: 0.05), value: tilt)
        .accessibilityHidden(true)
        .task { await follow() }
    }

    private func line(width: CGFloat) -> some View { Rectangle().frame(width: width, height: 1.5) }

    private func follow() async {
        #if targetEnvironment(simulator)
        // 시뮬레이터에는 움직임 센서가 없어서 천천히 흔들리는 값을 쓴다.
        for step in 0... {
            tilt = Double(sin(Double(step) / 40) * 6)
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return }
        }
        #else
        let motion = CMMotionManager()
        guard motion.isDeviceMotionAvailable else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 30
        motion.startDeviceMotionUpdates()
        defer { motion.stopDeviceMotionUpdates() }
        while (try? await Task.sleep(for: .milliseconds(33))) != nil {
            guard let gravity = motion.deviceMotion?.gravity else { continue }
            tilt = Self.tilt(x: gravity.x, y: gravity.y, z: gravity.z)
        }
        #endif
    }

    /// 화면의 선을 시계 방향으로 얼마나 돌려야 실제 수평과 나란한지(도). 가장 가까운 가로·세로 자세를 기준으로 한다.
    /// 바닥이나 천장을 향하면 수평을 말할 수 없어서 `nil`이다.
    nonisolated static func tilt(x: Double, y: Double, z: Double) -> Double? {
        guard abs(z) < 0.9 else { return nil }
        let roll = atan2(x, -y) * 180 / .pi
        return (roll / 90).rounded() * 90 - roll
    }
}
