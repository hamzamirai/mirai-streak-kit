import Foundation
import Testing
@testable import MiraiStreakKit

/// Tests for paused days: days that neither add to a streak nor break it.
@Suite
struct PausedDaysTests {

    // MARK: - recompute(fromCompletedDays:pausedDays:on:)

    @Suite
    struct RecomputeWithPauses {

        @Test @MainActor
        func completedCompletedPausedCompletedCountsThree() {
            let manager = makeManager()

            manager.recompute(
                fromCompletedDays: Set([day(1), day(2), day(4)]),
                pausedDays: Set([day(3)]),
                on: day(4)
            )

            #expect(manager.streak.length == 3)
            #expect(manager.streak.bestStreak == 3)
            #expect(manager.streak.lastDate == day(4))
            #expect(manager.streak.pausedDates == [day(3)])
        }

        @Test @MainActor
        func singleUnpausedMissedDayBreaksStreak() {
            let manager = makeManager()

            manager.recompute(
                fromCompletedDays: Set([day(1), day(2), day(4)]),
                pausedDays: Set<Date>(),
                on: day(4)
            )

            #expect(manager.streak.length == 1)
            #expect(manager.streak.bestStreak == 2)
        }

        @Test @MainActor
        func pausedTodayKeepsYesterdaysStreak() {
            let manager = makeManager()

            manager.recompute(
                fromCompletedDays: Set([day(1), day(2)]),
                pausedDays: Set([day(3)]),
                on: day(3)
            )

            #expect(manager.streak.length == 2)
        }

        @Test @MainActor
        func pausedRunUpToYesterdayKeepsStreakActive() {
            let manager = makeManager()

            manager.recompute(
                fromCompletedDays: Set([day(1), day(2)]),
                pausedDays: Set([day(3), day(4)]),
                on: day(5)
            )

            #expect(manager.streak.length == 2)
        }

        @Test @MainActor
        func unpausedMissedDayBeforeTodayEndsStreak() {
            let manager = makeManager()

            // Day 3 paused, day 4 missed: the streak ending on day 2 is over by day 5.
            manager.recompute(
                fromCompletedDays: Set([day(1), day(2)]),
                pausedDays: Set([day(3)]),
                on: day(5)
            )

            #expect(manager.streak.length == 0)
            #expect(manager.streak.bestStreak == 2)
        }

        @Test @MainActor
        func pausedTodayDoesNotRescueMissedYesterday() {
            let manager = makeManager()

            manager.recompute(
                fromCompletedDays: Set([day(1), day(2)]),
                pausedDays: Set([day(4)]),
                on: day(4)
            )

            #expect(manager.streak.length == 0)
        }

        @Test @MainActor
        func bestStreakRespectsPauses() {
            let manager = makeManager()

            // Run 1: 1, 2, (3 paused), 4, 5 = 4 days. Day 6 missed. Run 2: 7 = 1 day.
            manager.recompute(
                fromCompletedDays: Set([day(1), day(2), day(4), day(5), day(7)]),
                pausedDays: Set([day(3)]),
                on: day(7)
            )

            #expect(manager.streak.length == 1)
            #expect(manager.streak.bestStreak == 4)
        }

        @Test @MainActor
        func dayInBothListsCountsAsCompleted() {
            let manager = makeManager()

            manager.recompute(
                fromCompletedDays: Set([day(1), day(2), day(3)]),
                pausedDays: Set([day(2)]),
                on: day(3)
            )

            #expect(manager.streak.length == 3)
            #expect(manager.streak.pausedDates.isEmpty)
        }

        @Test @MainActor
        func onlyPausedDaysGiveZeroStreak() {
            let manager = makeManager()

            manager.recompute(fromCompletedDays: Set<Date>(), pausedDays: Set([day(1), day(2)]), on: day(2))

            #expect(manager.streak.length == 0)
            #expect(manager.streak.lastDate == nil)
            #expect(manager.streak.pausedDates == [day(1), day(2)])
        }

        @Test @MainActor
        func pausesArePersisted() throws {
            let store = InMemoryStore()
            let manager = makeManager(store: store)

            manager.recompute(fromCompletedDays: Set([day(1), day(3)]), pausedDays: Set([day(2)]), on: day(3))

            let reloaded = makeManager(store: store)
            #expect(reloaded.streak.pausedDates == [day(2)])
            #expect(reloaded.streak.length == 2)
        }

        @Test @MainActor
        func legacyOverloadKeepsMarkedPauses() {
            let manager = makeManager()
            manager.markPaused(on: day(3))

            manager.recompute(fromCompletedDays: [day(1), day(2), day(4)], on: day(4))

            #expect(manager.streak.length == 3)
            #expect(manager.streak.pausedDates == [day(3)])
        }

        @Test @MainActor
        func legacyOverloadWithoutPausesIsUnchanged() {
            let manager = makeManager()

            manager.recompute(fromCompletedDays: [day(1), day(2), day(4), day(5)], on: day(5))

            #expect(manager.streak.length == 2)
            #expect(manager.streak.bestStreak == 2)
            #expect(manager.streak.pausedDates.isEmpty)
        }

        @Test @MainActor
        func emptyPausedSetClearsPauses() {
            let manager = makeManager()
            manager.markPaused(on: day(3))

            manager.recompute(fromCompletedDays: Set([day(1), day(2), day(4)]), pausedDays: Set<Date>(), on: day(4))

            #expect(manager.streak.length == 1)
            #expect(manager.streak.pausedDates.isEmpty)
        }
    }

    // MARK: - Incremental API

    @Suite
    struct IncrementalPauses {

        @Test @MainActor
        func checkInAfterPausedDayContinuesStreak() {
            let manager = makeManager()
            manager.updateStreak(on: day(1))
            manager.updateStreak(on: day(2))
            manager.markPaused(on: day(3))

            manager.updateStreak(on: day(4))

            #expect(manager.streak.length == 3)
            #expect(manager.streak.bestStreak == 3)
        }

        @Test @MainActor
        func getStreakLengthDoesNotResetAcrossPausedGap() {
            let manager = makeManager()
            manager.updateStreak(on: day(1))
            manager.updateStreak(on: day(2))
            manager.markPaused(on: day(3))
            manager.markPaused(on: day(4))

            #expect(manager.getStreakLength(on: day(5)) == 2)
            #expect(manager.streak.lastDate != nil)
        }

        @Test @MainActor
        func getStreakLengthResetsAcrossUnpausedMissedDay() {
            let manager = makeManager()
            manager.updateStreak(on: day(1))
            manager.updateStreak(on: day(2))

            #expect(manager.getStreakLength(on: day(4)) == 0)
        }

        @Test @MainActor
        func pausedTodayDoesNotBreakYesterdaysStreak() {
            let manager = makeManager()
            manager.updateStreak(on: day(1))
            manager.updateStreak(on: day(2))
            manager.markPaused(on: day(3))

            #expect(manager.getStreakLength(on: day(3)) == 2)
            #expect(manager.isPaused(on: day(3)))
        }

        @Test @MainActor
        func markPausedRejectsCompletedAndDuplicateDays() {
            let manager = makeManager()
            manager.updateStreak(on: day(1))

            #expect(manager.markPaused(on: day(1)) == false)
            #expect(manager.markPaused(on: day(2)) == true)
            #expect(manager.markPaused(on: day(2)) == false)
            #expect(manager.streak.pausedDates == [day(2)])
        }

        @Test @MainActor
        func unmarkPausedRestoresTheGap() {
            let manager = makeManager()
            manager.updateStreak(on: day(1))
            manager.markPaused(on: day(2))

            #expect(manager.unmarkPaused(on: day(2)) == true)
            #expect(manager.unmarkPaused(on: day(2)) == false)
            #expect(manager.getStreakLength(on: day(3)) == 0)
        }

        @Test @MainActor
        func checkInOnPausedDayRemovesThePause() {
            let manager = makeManager()
            manager.updateStreak(on: day(1))
            manager.markPaused(on: day(2))

            manager.updateStreak(on: day(2))

            #expect(manager.streak.length == 2)
            #expect(manager.streak.pausedDates.isEmpty)
        }

        @Test @MainActor
        func gapLongerThanPausedDaysBreaks() {
            let manager = makeManager()
            manager.updateStreak(on: day(1))
            manager.markPaused(on: day(2))
            manager.markPaused(on: day(3))

            #expect(manager.getStreakLength(on: day(10)) == 0)
        }
    }

    // MARK: - Freeze Tokens

    @Suite
    struct FreezeTokensWithPauses {

        @Test @MainActor
        func freezeStillRepairsUnpausedGap() throws {
            let manager = try makeManager(seeded: Streak(length: 3, lastDate: day(3), bestStreak: 3, freezeTokens: 1))

            #expect(manager.canUseFreeze(on: day(5)))
            #expect(manager.useFreeze(on: day(5)))
            #expect(manager.getFreezeTokens() == 0)
            #expect(manager.streak.length == 3)
            #expect(manager.useFreeze(on: day(5)) == false)
        }

        @Test @MainActor
        func pausedGapNeedsNoFreeze() throws {
            let manager = try makeManager(seeded: Streak(length: 3, lastDate: day(3), bestStreak: 3, freezeTokens: 1))
            manager.markPaused(on: day(4))

            #expect(manager.canUseFreeze(on: day(5)) == false)
            #expect(manager.useFreeze(on: day(5)) == false)
            #expect(manager.getFreezeTokens() == 1)
            #expect(manager.getStreakLength(on: day(5)) == 3)
        }

        @Test @MainActor
        func milestoneTokenCountsPausedBridgedRun() {
            let manager = makeManager(tokenMilestone: 3)
            manager.updateStreak(on: day(1))
            manager.updateStreak(on: day(2))
            manager.markPaused(on: day(3))
            manager.updateStreak(on: day(4))

            #expect(manager.streak.length == 3)
            #expect(manager.getFreezeTokens() == 1)
        }

        @Test @MainActor
        func recomputeWithPausesLeavesTokensUntouched() throws {
            let lastFreeze = day(2)
            let manager = try makeManager(
                seeded: Streak(length: 1, lastDate: day(2), bestStreak: 1, freezeTokens: 2, lastFreezeDate: lastFreeze)
            )

            manager.recompute(fromCompletedDays: Set([day(1), day(3)]), pausedDays: Set([day(2)]), on: day(3))

            #expect(manager.getFreezeTokens() == 2)
            #expect(manager.streak.lastFreezeDate == lastFreeze)
        }
    }

    // MARK: - Codable Compatibility

    @Suite
    struct CodableCompatibility {

        @Test
        func legacyJSONWithoutPausedDatesDecodes() throws {
            let json = """
            {"length":4,"lastDate":783000000,"bestStreak":9,"freezeTokens":2,"completedDates":[782913600,783000000]}
            """
            let streak = try JSONDecoder().decode(Streak.self, from: Data(json.utf8))

            #expect(streak.length == 4)
            #expect(streak.bestStreak == 9)
            #expect(streak.freezeTokens == 2)
            #expect(streak.completedDates.count == 2)
            #expect(streak.pausedDates.isEmpty)
        }

        @Test
        func minimalLegacyJSONDecodes() throws {
            let streak = try JSONDecoder().decode(Streak.self, from: Data(#"{"length":2}"#.utf8))

            #expect(streak.length == 2)
            #expect(streak.pausedDates.isEmpty)
        }

        @Test @MainActor
        func managerLoadsLegacyStoredData() {
            let store = InMemoryStore()
            store.data = Data(#"{"length":5,"lastDate":783000000,"bestStreak":5}"#.utf8)

            let manager = makeManager(store: store)

            #expect(manager.streak.length == 5)
            #expect(manager.streak.pausedDates.isEmpty)
        }

        @Test
        func pausedDatesRoundTrip() throws {
            let original = Streak(length: 2, lastDate: day(4), bestStreak: 2, completedDates: [day(1), day(4)], pausedDates: [day(2), day(3)])

            let decoded = try JSONDecoder().decode(Streak.self, from: JSONEncoder().encode(original))

            #expect(decoded == original)
        }
    }
}

// MARK: - Fixtures

private let utcCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

/// Midnight UTC on the given day of October 2025.
private func day(_ dayOfMonth: Int) -> Date {
    DateComponents(calendar: utcCalendar, year: 2025, month: 10, day: dayOfMonth).date!
}

@MainActor
private func makeManager(store: InMemoryStore = InMemoryStore(), tokenMilestone: Int = 7) -> StreakManager {
    StreakManager(store: store, config: .init(calendar: utcCalendar, tokenMilestone: tokenMilestone))
}

@MainActor
private func makeManager(seeded streak: Streak) throws -> StreakManager {
    let store = InMemoryStore()
    store.data = try JSONEncoder().encode(streak)
    return makeManager(store: store)
}

private final class InMemoryStore: StreakStore, @unchecked Sendable {
    var data: Data?

    func read() -> Data? {
        data
    }

    func write(_ data: Data) throws {
        self.data = data
    }
}
