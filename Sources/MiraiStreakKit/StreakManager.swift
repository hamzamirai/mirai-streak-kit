import Foundation
import Observation

/// The main observable class for managing streak state.
///
/// `StreakManager` is isolated to the `@MainActor` for safe SwiftUI integration.
/// It uses Swift's Observation framework, so SwiftUI views automatically update
/// when the streak changes.
///
/// ## Example
///
/// ```swift
/// @main
/// struct MyApp: App {
///     var body: some Scene {
///         WindowGroup {
///             ContentView()
///                 .setupMiraiStreak()
///         }
///     }
/// }
///
/// struct ContentView: View {
///     @Environment(StreakManager.self) private var manager
///
///     var body: some View {
///         VStack {
///             Text("Streak: \(manager.getStreakLength())")
///             Button("Check In") {
///                 manager.updateStreak()
///             }
///         }
///     }
/// }
/// ```
@MainActor
@Observable
public final class StreakManager {
    /// Configuration for the streak manager.
    public struct Config: Sendable, Equatable {
        /// The calendar to use for date comparisons.
        public var calendar: Calendar

        /// The streak length at which a freeze token is earned.
        /// Set to 0 to disable freeze token earning. Defaults to 7 days.
        public var tokenMilestone: Int

        /// Creates a new configuration.
        ///
        /// - Parameters:
        ///   - calendar: The calendar to use. Defaults to the current calendar.
        ///   - tokenMilestone: The streak length for earning freeze tokens. Defaults to 7 days.
        public init(calendar: Calendar = .current, tokenMilestone: Int = 7) {
            self.calendar = calendar
            self.tokenMilestone = tokenMilestone
        }
    }

    /// The current streak data (observable).
    ///
    /// SwiftUI views that read this property will automatically update when it changes.
    public private(set) var streak: Streak

    /// The manager's configuration.
    public var config: Config

    /// Optional analytics delegate for tracking streak events.
    ///
    /// Set this to receive notifications about important streak events
    /// such as updates, milestones, breaks, and freeze token usage.
    public weak var analyticsDelegate: (any StreakAnalyticsDelegate)?

    private let store: any StreakStore
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    /// Creates a new streak manager.
    ///
    /// - Parameters:
    ///   - store: The persistence store to use. Defaults to `UserDefaultsStore()`.
    ///   - config: The manager configuration. Defaults to `.init()`.
    public init(
        store: any StreakStore = UserDefaultsStore(),
        config: Config = .init()
    ) {
        self.store = store
        self.config = config
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
        self.streak = Self.load(from: store, using: decoder) ?? Streak()
    }

    /// Updates the streak for a given date.
    ///
    /// This method:
    /// - Does nothing if already completed today
    /// - Increments the streak if continuing from yesterday
    /// - Resets to 1 if the streak was broken
    /// - Treats skipped days that are all paused as no gap (see `markPaused(on:)`)
    /// - Automatically updates best streak if current exceeds it
    /// - Awards freeze tokens at milestone intervals
    /// - Fires analytics events for tracking
    ///
    /// Changes are automatically persisted to the store.
    ///
    /// - Parameter date: The date to update for. Defaults to the current date.
    public func updateStreak(on date: Date = .now) {
        let previousLength = streak.length
        let previousBest = streak.bestStreak
        var streakWasBroken = false

        switch streak.determineOutcome(on: date, calendar: config.calendar) {
        case .alreadyCompletedToday:
            return
        case .streakContinues:
            streak.lastDate = date
            streak.length += 1
            streak.completedDates.append(
                config.calendar.startOfDay(for: date)
            )
        case .streakBroken:
            streakWasBroken = true
            streak.lastDate = date
            streak.length = 1
            streak.completedDates.append(
                config.calendar.startOfDay(for: date)
            )
        }

        // A completed day is never paused at the same time.
        streak.pausedDates.removeAll { config.calendar.isDate($0, inSameDayAs: date) }

        let isNewStreak = streak.length == 1

        // Fire streak broken event
        if streakWasBroken && previousLength > 0 {
            analyticsDelegate?.streakEventOccurred(
                .streakBroken(previousLength: previousLength, bestStreak: previousBest),
                manager: self
            )
        }

        // Update best streak if current streak exceeds it
        if streak.length > streak.bestStreak {
            streak.bestStreak = streak.length

            // Fire new best streak event
            if streak.length > previousBest {
                analyticsDelegate?.streakEventOccurred(
                    .newBestStreakAchieved(newBest: streak.length, previousBest: previousBest),
                    manager: self
                )
            }
        }

        // Award freeze token at milestones
        var earnedToken = false
        if config.tokenMilestone > 0 &&
           streak.length % config.tokenMilestone == 0 &&
           streak.length > previousLength {
            streak.freezeTokens += 1
            earnedToken = true
        }

        // Fire milestone event if at milestone
        if config.tokenMilestone > 0 &&
           streak.length % config.tokenMilestone == 0 &&
           streak.length > 0 {
            analyticsDelegate?.streakEventOccurred(
                .milestoneReached(length: streak.length, earnedToken: earnedToken),
                manager: self
            )
        }

        // Fire streak updated event
        analyticsDelegate?.streakEventOccurred(
            .streakUpdated(length: streak.length, isNewStreak: isNewStreak),
            manager: self
        )

        save()
    }

    /// Gets the current streak length, resetting if broken.
    ///
    /// This method checks if the streak is still valid. If it has been broken
    /// (a day was skipped), it resets the streak to 0 and persists the change.
    /// Skipped days that are all paused do not break the streak.
    ///
    /// - Parameter date: The date to check against. Defaults to the current date.
    /// - Returns: The current streak length (may be 0 if broken).
    @discardableResult
    public func getStreakLength(on date: Date = .now) -> Int {
        if streak.determineOutcome(on: date, calendar: config.calendar) == .streakBroken {
            streak.length = 0
            streak.lastDate = nil
            save()
        }

        return streak.length
    }

    /// Checks if the streak has been completed on a given date.
    ///
    /// - Parameter date: The date to check. Defaults to the current date.
    /// - Returns: `true` if a check-in occurred on the given date, `false` otherwise.
    public func hasCompletedStreak(on date: Date = .now) -> Bool {
        guard let lastDate = streak.lastDate else {
            return false
        }

        return config.calendar.isDate(date, inSameDayAs: lastDate)
    }

    /// Gets the best (longest) streak ever achieved.
    ///
    /// - Returns: The best streak length.
    public func getBestStreak() -> Int {
        return streak.bestStreak
    }

    /// Uses a freeze token to protect the streak from breaking.
    ///
    /// This method should be called when a user wants to use a freeze token
    /// to prevent their streak from resetting after missing a day.
    ///
    /// A freeze can only be used if:
    /// - The user has available freeze tokens
    /// - The streak is currently broken (missed days exist)
    /// - A freeze hasn't already been used for this gap
    ///
    /// - Parameter date: The date to apply the freeze for. Defaults to the current date.
    /// - Returns: `true` if the freeze was successfully applied, `false` otherwise.
    @discardableResult
    public func useFreeze(on date: Date = .now) -> Bool {
        // Check if user has tokens
        guard streak.freezeTokens > 0 else {
            return false
        }

        // Check if streak is broken
        guard streak.determineOutcome(on: date, calendar: config.calendar) == .streakBroken else {
            return false
        }

        // Check if freeze already used for this gap
        if let lastFreezeDate = streak.lastFreezeDate,
           let lastDate = streak.lastDate,
           config.calendar.isDate(lastFreezeDate, inSameDayAs: lastDate) {
            return false
        }

        // Use the freeze token
        streak.freezeTokens -= 1
        streak.lastFreezeDate = date
        streak.lastDate = date
        // Don't increment length - just maintain it

        // Fire freeze token used event
        analyticsDelegate?.streakEventOccurred(
            .freezeTokenUsed(tokensRemaining: streak.freezeTokens),
            manager: self
        )

        save()
        return true
    }

    /// Checks if a freeze token can be used for the current streak state.
    ///
    /// - Parameter date: The date to check for. Defaults to the current date.
    /// - Returns: `true` if a freeze token can be used, `false` otherwise.
    public func canUseFreeze(on date: Date = .now) -> Bool {
        guard streak.freezeTokens > 0 else {
            return false
        }

        guard streak.determineOutcome(on: date, calendar: config.calendar) == .streakBroken else {
            return false
        }

        if let lastFreezeDate = streak.lastFreezeDate,
           let lastDate = streak.lastDate,
           config.calendar.isDate(lastFreezeDate, inSameDayAs: lastDate) {
            return false
        }

        return true
    }

    /// Gets the number of available freeze tokens.
    ///
    /// - Returns: The number of freeze tokens.
    public func getFreezeTokens() -> Int {
        return streak.freezeTokens
    }

    // MARK: - Paused Days

    /// Marks a day as paused, so it neither breaks the streak nor adds to it.
    ///
    /// Use this for days the user is excused from the goal. When the streak is later checked,
    /// a gap made only of paused days is skipped over. Mark the pause before the gap is
    /// checked: once `getStreakLength(on:)` has reset a broken streak, marking a past day
    /// does not restore it. For edits to past days, rebuild the streak with
    /// `recompute(fromCompletedDays:pausedDays:on:)` instead.
    ///
    /// A day that is already completed is not marked, since a completion wins over a pause.
    /// Changes are automatically persisted to the store.
    ///
    /// - Parameter date: The day to pause. Defaults to the current date.
    /// - Returns: `true` if the day was newly marked, `false` if it was already paused or completed.
    @discardableResult
    public func markPaused(on date: Date = .now) -> Bool {
        let calendar = config.calendar
        guard !streak.isPaused(on: date, calendar: calendar),
              !streak.hasCompleted(on: date, calendar: calendar) else {
            return false
        }

        streak.pausedDates.append(calendar.startOfDay(for: date))
        streak.pausedDates.sort()
        save()
        return true
    }

    /// Removes the pause from a day.
    ///
    /// The day counts as missed again, so the next check may break the streak.
    /// Changes are automatically persisted to the store.
    ///
    /// - Parameter date: The day to unpause. Defaults to the current date.
    /// - Returns: `true` if a pause was removed, `false` if the day was not paused.
    @discardableResult
    public func unmarkPaused(on date: Date = .now) -> Bool {
        let calendar = config.calendar
        let countBefore = streak.pausedDates.count
        streak.pausedDates.removeAll { calendar.isDate($0, inSameDayAs: date) }
        guard streak.pausedDates.count != countBefore else {
            return false
        }

        save()
        return true
    }

    /// Checks if the streak is paused on a given date.
    ///
    /// - Parameter date: The date to check. Defaults to the current date.
    /// - Returns: `true` if the day is marked paused.
    public func isPaused(on date: Date = .now) -> Bool {
        streak.isPaused(on: date, calendar: config.calendar)
    }

    /// Recomputes the entire streak from a source-of-truth list of completed calendar days.
    ///
    /// Unlike `updateStreak(on:)`, which incrementally advances the streak for a single
    /// check-in, this method rebuilds `length`, `lastDate`, `bestStreak`, and `completedDates`
    /// from scratch based on the full history of completed days. Use this whenever completions
    /// can be logged or edited out of order (e.g. backfilling or editing a past day), since the
    /// incremental approach only ever accounts for the most recent check-in.
    ///
    /// Days already marked paused (`streak.pausedDates`) keep bridging gaps. To replace the
    /// paused days as well, call `recompute(fromCompletedDays:pausedDays:on:)`.
    ///
    /// Freeze tokens (`freezeTokens`, `lastFreezeDate`) are left untouched. Changes are
    /// automatically persisted to the store.
    ///
    /// - Parameters:
    ///   - completedDays: Every calendar day the user completed their goal. Need not be sorted or deduplicated.
    ///   - date: The reference "today" used to decide whether the streak is still active. Defaults to now.
    public func recompute(fromCompletedDays completedDays: [Date], on date: Date = .now) {
        recompute(fromCompletedDays: completedDays, pausedDays: streak.pausedDates, on: date)
    }

    /// Recomputes the entire streak from source-of-truth lists of completed and paused days.
    ///
    /// Works like `recompute(fromCompletedDays:on:)`, and also replaces `pausedDates`.
    /// A paused day is skipped when walking back through the days: it neither adds 1 to the
    /// streak nor breaks it. This applies to the current streak, to the best streak, and to
    /// the days between the last completed day and `date`, so a paused today (or a run of
    /// paused days up to today) keeps the streak that ended before it alive.
    ///
    /// A day present in both lists counts as completed. Freeze tokens (`freezeTokens`,
    /// `lastFreezeDate`) are left untouched. Changes are automatically persisted to the store.
    ///
    /// - Parameters:
    ///   - completedDays: Every calendar day the user completed their goal. Need not be sorted or deduplicated.
    ///   - pausedDays: Every calendar day the streak is paused. Need not be sorted or deduplicated.
    ///   - date: The reference "today" used to decide whether the streak is still active. Defaults to now.
    public func recompute(
        fromCompletedDays completedDays: some Sequence<Date>,
        pausedDays: some Sequence<Date>,
        on date: Date = .now
    ) {
        let calendar = config.calendar
        let completedDaySet = Set(completedDays.map { calendar.startOfDay(for: $0) })
        let pausedDaySet = Set(pausedDays.map { calendar.startOfDay(for: $0) })
            .subtracting(completedDaySet)
        let sortedDays = completedDaySet.sorted()
        let previousBest = streak.bestStreak

        streak.pausedDates = pausedDaySet.sorted()

        guard !sortedDays.isEmpty else {
            streak.length = 0
            streak.lastDate = nil
            streak.completedDates = []
            save()
            return
        }

        func isBridged(_ earlierDay: Date, _ laterDay: Date) -> Bool {
            Streak.allDaysPaused(
                strictlyBetween: earlierDay,
                and: laterDay,
                pausedDays: pausedDaySet,
                calendar: calendar
            )
        }

        var bestRun = 1
        var runLength = 1
        for i in 1..<sortedDays.count {
            if isBridged(sortedDays[i - 1], sortedDays[i]) {
                runLength += 1
                bestRun = max(bestRun, runLength)
            } else {
                runLength = 1
            }
        }

        var activeRun = 1
        var index = sortedDays.count - 1
        while index > 0, isBridged(sortedDays[index - 1], sortedDays[index]) {
            activeRun += 1
            index -= 1
        }

        let lastDay = sortedDays[sortedDays.count - 1]
        let today = calendar.startOfDay(for: date)
        // Active when the last completed day is today, or every day between it and today
        // is paused (yesterday has no day in between, so it is always active).
        let streakIsActive = calendar.isDate(lastDay, inSameDayAs: today) ||
                              isBridged(lastDay, today)
        let currentLength = streakIsActive ? activeRun : 0

        streak.length = currentLength
        streak.lastDate = lastDay
        streak.bestStreak = max(bestRun, currentLength, previousBest)
        streak.completedDates = sortedDays

        if streak.bestStreak > previousBest {
            analyticsDelegate?.streakEventOccurred(
                .newBestStreakAchieved(newBest: streak.bestStreak, previousBest: previousBest),
                manager: self
            )
        }

        analyticsDelegate?.streakEventOccurred(
            .streakUpdated(length: streak.length, isNewStreak: false),
            manager: self
        )

        save()
    }

    /// Discards the in-memory streak and re-reads it from the store.
    ///
    /// Call this after something outside the manager has written to the store, for example a
    /// value merged in from another device. It does not write back, so it cannot echo into
    /// a syncing store.
    public func reload() {
        streak = Self.load(from: store, using: decoder) ?? Streak()
    }

    private func save() {
        guard let data = try? encoder.encode(streak) else { return }
        try? store.write(data)
    }

    private static func load(from store: any StreakStore, using decoder: JSONDecoder) -> Streak? {
        guard let data = store.read() else { return nil }
        return try? decoder.decode(Streak.self, from: data)
    }
}
