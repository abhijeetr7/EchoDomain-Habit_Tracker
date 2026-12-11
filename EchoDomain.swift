import Foundation
import SwiftData

// ============================================================
// Echo — Domain layer starter for the native iOS app.
// Mirrors the engines implemented in echo-habit-tracker.html so
// the prototype's verified rules can be ported 1:1 to Swift.
// Target: iOS 18+, Swift 6, SwiftData + CloudKit private DB.
// ============================================================

// MARK: - Core enums

enum BoardType: String, Codable {
    case check          // done / not done
    case amount         // pages, litres, rupees, kg, km…
    case daysince       // time since last event
}

enum GoalPeriod: String, Codable {
    case daily, weekly, monthly, lifetime
}

// MARK: - Persistent models (SwiftData)

@Model
final class Board {
    @Attribute(.unique) var id: UUID
    var title: String
    var icon: String          // emoji
    var colorKey: String      // palette key
    var typeRaw: String       // BoardType.rawValue
    var unit: String?
    var dailyTarget: Double?
    var weeklyGoal: Double?
    var weeklyGoalCount: Int?
    var totalGoal: Double?
    var intervalDays: Int?    // daysince repeat interval
    var weekdays: [Int]       // 0=Sun…6=Sat; empty = every day
    var startDayKey: String   // "yyyy-MM-dd"
    var order: Int
    var isArchived: Bool
    var createdAt: Date
    var updatedAt: Date

    @Relationship(deleteRule: .cascade, inverse: \Entry.board)
    var entries: [Entry] = []

    var type: BoardType { BoardType(rawValue: typeRaw) ?? .check }

    init(title: String, icon: String, colorKey: String, type: BoardType,
         unit: String? = nil, dailyTarget: Double? = nil, weeklyGoal: Double? = nil,
         weeklyGoalCount: Int? = nil, totalGoal: Double? = nil, intervalDays: Int? = nil,
         weekdays: [Int] = [], startDayKey: String? = nil, order: Int = 0) {
        self.id = UUID()
        self.title = title
        self.icon = icon
        self.colorKey = colorKey
        self.typeRaw = type.rawValue
        self.unit = unit
        self.dailyTarget = dailyTarget
        self.weeklyGoal = weeklyGoal
        self.weeklyGoalCount = weeklyGoalCount
        self.totalGoal = totalGoal
        self.intervalDays = intervalDays
        self.weekdays = weekdays
        self.startDayKey = startDayKey ?? Self.dayKey(Date())
        self.order = order
        self.isArchived = false
        let now = Date()
        self.createdAt = now
        self.updatedAt = now
    }

    // MARK: Day keys (local calendar, DST-safe)

    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func date(fromKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var c = DateComponents(); c.year = parts[0]; c.month = parts[1]; c.day = parts[2]
        return calendar.date(from: c)
    }
}

@Model
final class Entry {
    @Attribute(.unique) var id: UUID
    var occurredAt: Date
    var dayKey: String
    var amount: Double?       // nil = pure check-in; 0 ≠ nil
    var note: String?
    var createdAt: Date
    var updatedAt: Date
    var isDeleted: Bool        // tombstone for CloudKit sync
    var board: Board?

    init(board: Board, occurredAt: Date = Date(), amount: Double? = nil, note: String? = nil) {
        self.id = UUID()
        self.occurredAt = occurredAt
        self.dayKey = Board.dayKey(occurredAt)
        self.amount = amount
        self.note = note
        let now = Date()
        self.createdAt = now
        self.updatedAt = now
        self.isDeleted = false
        self.board = board
    }
}

// MARK: - Domain engines (pure functions — no SwiftUI / CloudKit imports)

enum Engines {

    // entries for one local day
    static func entries(_ board: Board, on dayKey: String) -> [Entry] {
        board.entries.filter { !$0.isDeleted && $0.dayKey == dayKey }
    }

    static func dayTotal(_ board: Board, on dayKey: String) -> Double {
        entries(board, on: dayKey).reduce(0) { $0 + ($1.amount ?? 0) }
    }

    static func isScheduled(_ board: Board, on date: Date, calendar: Calendar = .current) -> Bool {
        guard !board.weekdays.isEmpty else { return true }
        return board.weekdays.contains(calendar.component(.weekday, from: date) - 1)
    }

    /// A day is done if any entry exists (check type) or total ≥ daily target.
    static func dayDone(_ board: Board, on dayKey: String) -> Bool {
        let es = entries(board, on: dayKey)
        guard !es.isEmpty else { return false }
        guard board.type == .amount, let t = board.dailyTarget, t > 0 else { return true }
        return dayTotal(board, on: dayKey) >= t * 0.999
    }

    // MARK: Streaks

    /// Consecutive scheduled days with successful activity, ending today (if met) or yesterday.
    /// Unscheduled days never break the streak; missed scheduled days do.
    static func currentStreak(_ board: Board, calendar: Calendar = .current, now: Date = Date()) -> Int {
        var streak = 0
        var day = now
        // if today is scheduled but not yet done, count from yesterday
        if isScheduled(board, on: day, calendar: calendar) && !dayDone(board, on: Board.dayKey(day)) {
            day = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        }
        while Board.dayKey(day) >= board.startDayKey {
            if isScheduled(board, on: day, calendar: calendar) {
                if dayDone(board, on: Board.dayKey(day)) { streak += 1 }
                else { break }
            }
            day = calendar.date(byAdding: .day, value: -1, to: day) ?? day
        }
        return streak
    }

    /// Longest historical uninterrupted run of successful scheduled days.
    static func bestStreak(_ board: Board, calendar: Calendar = .current, now: Date = Date()) -> Int {
        var best = 0, run = 0
        var day = Board.date(fromKey: board.startDayKey, calendar: calendar) ?? now
        while day <= now {
            if isScheduled(board, on: day, calendar: calendar) {
                if dayDone(board, on: Board.dayKey(day)) { run += 1; best = max(best, run) }
                else { run = 0 }
            }
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day
        }
        return best
    }

    // MARK: Consistency

    /// Completed scheduled days ÷ eligible scheduled days over the last N days.
    static func consistency(_ board: Board, days: Int = 30,
                            calendar: Calendar = .current, now: Date = Date()) -> Double {
        var eligible = 0, done = 0
        for offset in 0..<days {
            guard let d = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let key = Board.dayKey(d, calendar: calendar)
            guard key >= board.startDayKey else { continue }
            guard isScheduled(board, on: d, calendar: calendar) else { continue }
            eligible += 1
            if dayDone(board, on: key) { done += 1 }
        }
        guard eligible > 0 else { return 0 }
        return Double(done) / Double(eligible) * 100
    }

    // MARK: Goals

    struct Progress { let value: Double; let goal: Double; var pct: Double { goal > 0 ? min(value / goal * 100, 999) : 0 } }

    /// Weekly goal: days done (check type) or amount summed, this week.
    static func weeklyProgress(_ board: Board, weekStartsMonday: Bool = true,
                               calendar: Calendar = .current, now: Date = Date()) -> Progress {
        let cal = weekStartsMonday ? calendar.mergedMondayStart : calendar
        let start = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let days = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
        let value: Double
        if board.type == .check { value = Double(days.filter { dayDone(board, on: Board.dayKey($0)) }.count) }
        else { value = days.reduce(0) { $0 + dayTotal(board, on: Board.dayKey($1)) } }
        let goal = board.type == .check ? Double(board.weeklyGoalCount ?? 0) : (board.weeklyGoal ?? 0)
        return Progress(value: value, goal: goal)
    }

    /// Lifetime goal progress.
    static func totalGoalProgress(_ board: Board) -> Progress {
        let active = board.entries.filter { !$0.isDeleted }
        let value: Double
        if board.type == .check { value = Double(Set(active.map(\.dayKey)).count) }
        else { value = active.reduce(0) { $0 + ($1.amount ?? 0) } }
        return Progress(value: value, goal: board.totalGoal ?? 0)
    }

    // MARK: Days Since

    struct DaysSinceInfo { let days: Int?; let remaining: Int?; let overdue: Bool; let lastDate: Date? }

    /// Elapsed days since the newest entry; remaining days to the configured interval.
    static func daysSince(_ board: Board, calendar: Calendar = .current, now: Date = Date()) -> DaysSinceInfo {
        guard let last = board.entries.filter({ !$0.isDeleted }).max(by: { $0.occurredAt < $1.occurredAt })
        else { return DaysSinceInfo(days: nil, remaining: nil, overdue: false, lastDate: nil) }
        let lastDay = Board.date(fromKey: last.dayKey, calendar: calendar) ?? now
        let today = calendar.startOfDay(for: now)
        let elapsed = calendar.dateComponents([.day], from: lastDay, to: today).day ?? 0
        let interval = board.intervalDays ?? 30
        let remaining = interval - elapsed
        return DaysSinceInfo(days: elapsed, remaining: remaining, overdue: remaining < 0, lastDate: lastDay)
    }
}

private extension Calendar {
    /// A calendar whose week starts on Monday (weekday symbols reindexed for schedule checks).
    var mergedMondayStart: Calendar {
        var c = self
        c.firstWeekday = 2
        return c
    }
}

// MARK: - Usage sketch (in the SwiftUI app)
//
// let container = try ModelContainer(for: Board.self, Entry.self)
//   // add `.cloudKitDatabase(.private("iCloud.<bundle-id>")`) for sync —
//   // everything above already works offline-first; sync is additive.
//
// Check-in funnel (mirrors the prototype):
//   1. validate amount/date      2. create Entry
//   3. save locally              4. recompute affected stats (engines are pure)
//   5. refresh dashboard/grids   6. invalidate widget timelines
//   7. queue CloudKit sync
