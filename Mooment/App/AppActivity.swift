import UIKit

@MainActor
final class AppActivity: HostActivity {
    private var task = UIBackgroundTaskIdentifier.invalid

    func keepScreenOn(_ isOn: Bool) { UIApplication.shared.isIdleTimerDisabled = isOn }

    func beginSaving() {
        guard task == .invalid else { return }
        task = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.endSaving() }
        }
    }

    func endSaving() {
        guard task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
    }
}
