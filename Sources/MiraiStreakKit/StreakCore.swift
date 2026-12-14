import Foundation

/// A data structure representing a daily streak.
///
/// A streak tracks consecutive days of completion, storing the current length
/// and the last date a check-in occurred.
///
/// ## Example
///
/// ```swift
/// var streak = Streak(length: 5, lastDate: Date())
/// let outcome = streak.determineOutcome(on: Date())
/// ```
public struct Streak: Codable, Sendable, Equatable {
    /// The current length of the streak (number of consecutive days).
    public var length: Int

    /// The last date when a check-in occurred.
    public var lastDate: Date?

    /// The best (longest) streak ever achieved.
    public var bestStreak: Int

    /// The number of available freeze tokens to protect streaks.
    public var freezeTokens: Int

    /// The last date when a freeze token was used.
    public var lastFreezeDate: Date?

    /// The dates on which the user completed their daily goal (midnight-normalized).
    /// Used for heatmap rendering in widgets. Backward compatible — defaults to empty array.
    public var completedDates: [Date]

    /// The days on which the streak is paused (midnight-normalized).
    ///
    /// A paused day is skipped when walking back through the days: it neither adds to the
    /// streak length nor breaks it. Use it for days the user is excused from the goal.
    /// A day that is also in `completedDates` counts as completed. Backward compatible:
    /// defaults to an empty array when decoding data saved before this field existed.
    public var pausedDates: [Date]

    /// Creates a new streak.
    ///
    /// - Parameters:
    ///   - length: The initial streak length. Defaults to 0.
    ///   - lastDate: The last check-in date. Defaults to nil.
    ///   - bestStreak: The best streak achieved. Defaults to 0.
    ///   - freezeTokens: The number of available freeze tokens. Defaults to 0.
    ///   - lastFreezeDate: The last date a freeze was used. Defaults to nil.
    ///   - completedDates: Historical completion dates for heatmap. Defaults to empty.
    ///   - pausedDates: Days on which the streak is paused. Defaults to empty.
    public init(
        length: Int = 0,
        lastDate: Date? = nil,
        bestStreak: Int = 0,
        freezeTokens: Int = 0,
        lastFreezeDate: Date? = nil,
        completedDates: [Date] = [],
        pausedDates: [Date] = []
    ) {
        self.length = length
        self.lastDate = lastDate
        self.bestStreak = bestStreak
        self.freezeTokens = freezeTokens
        self.lastFreezeDate = lastFreezeDate
        self.completedDates = completedDates
        self.pausedDates = pausedDates
    }

    // MARK: - Codable Implementation

    private enum CodingKeys: String, CodingKey {
        case length
        case lastDate
        case bestStreak
        case freezeTokens
        case lastFreezeDate
        case completedDates
        case pausedDates
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(length, forKey: .length)
        try container.encode(lastDate, forKey: .lastDate)
        try container.encode(bestStreak, forKey: .bestStreak)
        try container.encode(freezeTokens, forKey: .freezeTokens)
        try container.encode(lastFreezeDate, forKey: .lastFreezeDate)
        try container.encode(completedDates, forKey: .completedDates)
        try container.encode(pausedDates, forKey: .pausedDates)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        length = try container.decode(Int.self, forKey: .length)
        lastDate = try container.decodeIfPresent(Date.self, forKey: .lastDate)
        // New fields with backward compatibility: default to 0/nil/[] if not present
        bestStreak = try container.decodeIfPresent(Int.self, forKey: .bestStreak) ?? 0
        freezeTokens = try container.decodeIfPresent(Int.self, forKey: .freezeTokens) ?? 0
        lastFreezeDate = try container.decodeIfPresent(Date.self, forKey: .lastFreezeDate)
        completedDates = try container.decodeIfPresent([Date].self, forKey: .completedDates) ?? []
        pausedDates = try container.decodeIfPresent([Date].self, forKey: .pausedDates) ?? []
    }

    /// Possible outcomes when checking a streak against a date.
    public enum Outcome: Sendable, Equatable {
        /// The streak was already completed on the given date.
        case alreadyCompletedToday
        
        /// The streak continues (next consecutive day or first check-in).
        case streakContinues
        
        /// The streak is broken (missed a day).
        case streakBroken
    }

    /// Determines the outcome of a check-in on a specific date.
    ///
    /// This method implements the "next-day window" logic:
    /// - Same day: Already completed
    /// - Next consecutive day: Streak continues
    /// - Skipped day(s) that are all paused: Streak continues
    /// - Skipped day(s) with at least one unpaused day: Streak broken
    /// - No prior date: Streak continues (first check-in)
    ///
    /// - Parameters:
    ///   - date: The date to check against. Defaults to the current date.
    ///   - calendar: The calendar to use for date comparisons. Defaults to the current calendar.
    /// - Returns: The outcome of the check-in.
    public func determineOutcome(
        on date: Date = .now,
        calendar: Calendar = .current
    ) -> Outcome {
        guard let lastDate else {
            return .streakContinues
        }

        if calendar.isDate(date, inSameDayAs: lastDate) {
            return .alreadyCompletedToday
        }

        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: lastDate) else {
            return .streakContinues
        }

        if calendar.isDate(date, inSameDayAs: nextDay) {
            return .streakContinues
        }

        if !pausedDates.isEmpty,
           Self.allDaysPaused(
               strictlyBetween: lastDate,
               and: date,
               pausedDays: pausedDaySet(calendar: calendar),
               calendar: calendar
           ) {
            return .streakContinues
        }

        return .streakBroken
    }

    /// Returns true if the user completed their goal on the given date.
    ///
    /// Uses `completedDates` for historical lookup (any date, not just the last check-in).
    ///
    /// - Parameters:
    ///   - date: The date to check.
    ///   - calendar: The calendar to use for day comparison. Defaults to current.
    /// - Returns: `true` if a completion was recorded for that calendar day.
    public func hasCompleted(on date: Date, calendar: Calendar = .current) -> Bool {
        completedDates.contains { calendar.isDate($0, inSameDayAs: date) }
    }

    /// Returns true if the streak is paused on the given date.
    ///
    /// - Parameters:
    ///   - date: The date to check.
    ///   - calendar: The calendar to use for day comparison. Defaults to current.
    /// - Returns: `true` if a pause was recorded for that calendar day.
    public func isPaused(on date: Date, calendar: Calendar = .current) -> Bool {
        pausedDates.contains { calendar.isDate($0, inSameDayAs: date) }
    }

    // MARK: - Paused Day Helpers

    /// The paused days normalized to the start of day in `calendar`, for fast lookup.
    func pausedDaySet(calendar: Calendar) -> Set<Date> {
        Set(pausedDates.map { calendar.startOfDay(for: $0) })
    }

    /// Returns true when every calendar day strictly between `start` and `end` is paused.
    ///
    /// Consecutive days have no day between them and return `true`. Returns `false` when
    /// `end` is not after `start`. The walk is bounded by the number of paused days, so a
    /// gap longer than that fails without visiting each day.
    ///
    /// - Parameters:
    ///   - start: The earlier day (exclusive).
    ///   - end: The later day (exclusive).
    ///   - pausedDays: Paused days already normalized with `calendar.startOfDay(for:)`.
    ///   - calendar: The calendar that defines day boundaries.
    static func allDaysPaused(
        strictlyBetween start: Date,
        and end: Date,
        pausedDays: Set<Date>,
        calendar: Calendar
    ) -> Bool {
        let startDay = calendar.startOfDay(for: start)
        let endDay = calendar.startOfDay(for: end)
        guard let dayDistance = calendar.dateComponents([.day], from: startDay, to: endDay).day,
              dayDistance >= 1 else {
            return false
        }

        let gapLength = dayDistance - 1
        guard gapLength <= pausedDays.count else {
            return false
        }

        var day = startDay
        for _ in 0..<gapLength {
            guard let nextDay = calendar.date(byAdding: .day, value: 1, to: day) else {
                return false
            }
            day = calendar.startOfDay(for: nextDay)
            if !pausedDays.contains(day) {
                return false
            }
        }
        return true
    }
}
