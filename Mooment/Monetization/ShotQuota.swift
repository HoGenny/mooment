import Foundation
import Observation

/// 하루 무료 촬영 장수. 기기 시간대 기준 자정에 초기화된다.
@MainActor @Observable
final class ShotQuota {
    private struct State: Codable {
        var day: String
        var used = 0
        var bonus = 0
        var usedGrace = false
    }

    private var state: State
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let calendar: Calendar
    private static let key = "shotQuota"

    init(defaults: UserDefaults = .standard, calendar: Calendar = .current, now: @escaping () -> Date = { .now }) {
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        state = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(State.self, from: $0) }
            ?? State(day: "")
        refresh()
    }

    var remaining: Int { max(0, AppConfig.freeShotsPerDay + state.bonus - state.used) }

    /// 날짜가 바뀌었으면 새로 시작한다.
    func refresh() {
        let parts = calendar.dateComponents([.year, .month, .day], from: now())
        let today = "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
        if state.day != today { update(State(day: today)) }
    }

    /// 한 장을 쓴다. 남은 장수가 없으면 `false`.
    func consume() -> Bool {
        refresh()
        guard remaining > 0 else { return false }
        mutate { $0.used += 1 }
        return true
    }

    /// 촬영이나 저장에 실패한 한 장을 돌려준다.
    func refund() { mutate { $0.used = max(0, $0.used - 1) } }

    func addAdReward() {
        refresh()
        mutate { $0.bonus += AppConfig.shotsPerAd }
    }

    /// 광고를 불러오지 못했을 때 하루 한 번만 준다.
    func addGrace() -> Bool {
        refresh()
        guard !state.usedGrace else { return false }
        mutate { $0.usedGrace = true; $0.bonus += AppConfig.graceShots }
        return true
    }

    private func mutate(_ change: (inout State) -> Void) {
        var next = state
        change(&next)
        update(next)
    }

    private func update(_ next: State) {
        state = next
        defaults.set(try? JSONEncoder().encode(next), forKey: Self.key)
    }
}
