import Foundation
import Testing
@testable import Mooment

@MainActor
struct QuotaTests {
    @Test func limitsDailyShots() {
        let quota = ShotQuota(defaults: freshDefaults())
        for _ in 0..<AppConfig.freeShotsPerDay { #expect(quota.consume()) }
        #expect(quota.remaining == 0)
        #expect(!quota.consume())
        quota.refund()
        #expect(quota.remaining == 1)
    }

    @Test func resetsAtMidnightAndPersists() {
        let defaults = freshDefaults()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        var now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23, minute: 59))!
        let quota = ShotQuota(defaults: defaults, calendar: calendar, now: { now })
        _ = quota.consume()
        quota.addAdReward()

        let reopened = ShotQuota(defaults: defaults, calendar: calendar, now: { now })
        #expect(reopened.remaining == AppConfig.freeShotsPerDay - 1 + AppConfig.shotsPerAd)

        now.addTimeInterval(120)
        reopened.refresh()
        #expect(reopened.remaining == AppConfig.freeShotsPerDay)
    }

    @Test func givesGraceOncePerDay() {
        let quota = ShotQuota(defaults: freshDefaults())
        #expect(quota.addGrace())
        #expect(!quota.addGrace())
        #expect(quota.remaining == AppConfig.freeShotsPerDay + AppConfig.graceShots)
    }
}
