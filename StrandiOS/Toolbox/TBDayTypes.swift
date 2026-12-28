import SwiftUI
import StrandDesign
import UserNotifications

// MARK: - Day types

/// Toolbox (fork): what kind of day a day is for eating. Each type moves the day's calorie target from
/// the base target (the body goal's, or the one set by hand) and sets its protein, carbs and fat, so
/// the targets cycle with training. Training and Rest are picked automatically; the others are set by
/// hand or by Coach.
enum TBDayType: String, Codable, CaseIterable, Identifiable {
    case training, rest, load, cheat, fast, holiday

    var id: String { rawValue }

    var letter: String {
        switch self {
        case .training: "T"
        case .rest: "R"
        case .load: "L"
        case .cheat: "C"
        case .fast: "F"
        case .holiday: "H"
        }
    }

    var title: String {
        switch self {
        case .training: "Training"
        case .rest: "Rest"
        case .load: "Load"
        case .cheat: "Cheat"
        case .fast: "Fast"
        case .holiday: "Holiday"
        }
    }

    var icon: String {
        switch self {
        case .training: "dumbbell.fill"
        case .rest: "bed.double.fill"
        case .load: "fork.knife"
        case .cheat: "birthday.cake.fill"
        case .fast: "hourglass"
        case .holiday: "airplane"
        }
    }

    var color: Color {
        switch self {
        case .training: .tbGold
        case .rest: StrandPalette.restGlow
        case .load: .tbCarbsC
        case .cheat: StrandPalette.metricRose
        case .fast: StrandPalette.metricAmber
        case .holiday: StrandPalette.metricPurple
        }
    }

    /// What the type does, in one line, for the picker.
    var blurb: String {
        switch self {
        case .training: "More calories, mostly carbs; higher protein"
        case .rest: "Fewer calories, low carb, more fat"
        case .load: "Maintenance calories, very high carb"
        case .cheat: "No limit, still logged"
        case .fast: "0 kcal; counts hours since you last ate"
        case .holiday: "Maintenance, protein only; no deficit"
        }
    }

    /// Reads a type from Coach or a setting: the name, or its letter.
    init?(text: String) {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        if let v = TBDayType(rawValue: t) { self = v; return }
        if let v = TBDayType.allCases.first(where: { $0.letter.lowercased() == t }) { self = v; return }
        switch t {
        case "train", "gym", "workout": self = .training
        case "refeed", "carb load", "high carb": self = .load
        case "cheat day", "treat": self = .cheat
        case "fasting": self = .fast
        case "vacation", "maintenance": self = .holiday
        default: return nil
        }
    }

    /// Training and Rest follow the gym log and the week pattern; the rest are only ever set on purpose.
    var isAutomatic: Bool { self == .training || self == .rest }
}

/// How one day type sets its targets. All of it can be edited.
struct TBDayTypeSettings: Codable, Equatable {
    /// kcal added to the day's target: from the base target for Training and Rest, from maintenance for
    /// Load and Holiday. Unused for Cheat and Fast.
    var kcalChange: Double
    /// Protein per kg of lean mass.
    var proteinPerKg: Double
    /// Share of the day's calories from fat, 0...1; carbs take what protein and fat leave.
    var fatShare: Double

    static func defaults(_ type: TBDayType) -> TBDayTypeSettings {
        switch type {
        case .training: TBDayTypeSettings(kcalChange: 250, proteinPerKg: 2.4, fatShare: 0.25)
        case .rest: TBDayTypeSettings(kcalChange: -200, proteinPerKg: 2.0, fatShare: 0.35)
        case .load: TBDayTypeSettings(kcalChange: 0, proteinPerKg: 2.0, fatShare: 0.15)
        case .cheat: TBDayTypeSettings(kcalChange: 0, proteinPerKg: 1.8, fatShare: 0.30)
        case .fast: TBDayTypeSettings(kcalChange: 0, proteinPerKg: 0, fatShare: 0)
        case .holiday: TBDayTypeSettings(kcalChange: 0, proteinPerKg: 1.8, fatShare: 0.30)
        }
    }
}

// MARK: - Store

/// Which type each day is, how each type sets its targets, and the options. Saved to
/// toolbox-daytypes.json, which the full backup carries.
@MainActor
@Observable
final class TBDayTypeStore {
    static let shared = TBDayTypeStore()

    /// Off = one target every day, as before day types.
    var enabled = true { didSet { save() } }
    /// Days set by hand (or by Coach). A day not here is picked automatically.
    var assignments: [String: TBDayType] = [:] { didSet { save(); rescheduleFastAlerts() } }
    /// Per-type settings changed from the defaults.
    private(set) var custom: [TBDayType: TBDayTypeSettings] = [:]
    /// Training (T) or Rest (R) for Monday…Sunday, set by hand. Nil = worked out from the gym log.
    var pattern: [TBDayType]? { didSet { save() } }
    /// A cheat day's extra comes off the rest of its week.
    var spreadCheat = true { didSet { save() } }
    /// Training and Rest days share a weekly budget (the base deficit on each of them), so the week adds
    /// up to the base target however many days are trained. Off: each type's change stands on its own.
    var balanceWeek = true { didSet { save() } }
    /// A day with high WHOOP effort counts as a training day even without a gym session.
    var useEffort = false { didSet { save() } }
    /// Notifications at fasting milestones.
    var fastAlerts = false { didSet { save(); rescheduleFastAlerts() } }

    private var loading = false

    nonisolated static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("toolbox-daytypes.json")
    }

    private struct Snapshot: Codable {
        var enabled: Bool
        var assignments: [String: TBDayType]
        var settings: [String: TBDayTypeSettings]
        var pattern: [TBDayType]?
        var spreadCheat: Bool
        var useEffort: Bool
        var fastAlerts: Bool
        /// Optional: files written before the option existed don't have it (read as on).
        var balanceWeek: Bool?
    }

    init() {
        loading = true
        if let data = try? Data(contentsOf: Self.fileURL), let s = try? JSONDecoder().decode(Snapshot.self, from: data) {
            enabled = s.enabled
            assignments = s.assignments
            for (k, v) in s.settings { if let t = TBDayType(rawValue: k) { custom[t] = v } }
            pattern = s.pattern
            spreadCheat = s.spreadCheat
            useEffort = s.useEffort
            fastAlerts = s.fastAlerts
            balanceWeek = s.balanceWeek ?? true
        }
        loading = false
    }

    /// Not while loading: the scheduler reads `TBDayTypeStore.shared`, which is still being built during
    /// `init`, and reading it there traps (libdispatch: "trying to lock recursively"). That crashed the
    /// app on launch whenever a day type had been set by hand.
    private func rescheduleFastAlerts() {
        guard !loading else { return }
        TBFastAlerts.reschedule()
    }

    private func save() {
        guard !loading else { return }
        let s = Snapshot(enabled: enabled, assignments: assignments,
                         settings: Dictionary(uniqueKeysWithValues: custom.map { ($0.key.rawValue, $0.value) }),
                         pattern: pattern, spreadCheat: spreadCheat, useEffort: useEffort, fastAlerts: fastAlerts,
                         balanceWeek: balanceWeek)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: Self.fileURL, options: .atomic) }
    }

    func settings(_ type: TBDayType) -> TBDayTypeSettings { custom[type] ?? .defaults(type) }

    func setSettings(_ value: TBDayTypeSettings, for type: TBDayType) {
        custom[type] = value == .defaults(type) ? nil : value
        save()
    }

    /// Sets (or with nil, clears back to automatic) every day from `from` to `to`, inclusive.
    func assign(_ type: TBDayType?, from: String, to: String) {
        guard var d = TBDay.date(from), let end = TBDay.date(to), d <= end else { return }
        var next = assignments
        var count = 0
        while d <= end, count < 120 {
            next[TBCalorieStore.dayFormat.string(from: d)] = type
            d = Calendar.current.date(byAdding: .day, value: 1, to: d) ?? end.addingTimeInterval(86_400)
            count += 1
        }
        assignments = next
    }

    // ── Which type a day is ──

    /// Monday…Sunday, Training or Rest: the hand-set pattern, else the weekdays trained on at least
    /// twice in the last four weeks, else the first sessions-a-week of Mon, Tue, Thu, Fri, Wed, Sat, Sun.
    var weekPattern: [TBDayType] {
        if let p = pattern, p.count == 7 { return p }
        let gym = TBGymStore.shared
        var counts = [Int](repeating: 0, count: 7)
        let today = Date()
        for back in 1...28 {
            guard let d = Calendar.current.date(byAdding: .day, value: -back, to: today) else { continue }
            let logs = gym.workouts[TBGymStore.key(d)] ?? []
            // Lifting days only: cardio alone is a rest day's recovery, not training.
            if logs.contains(where: { !$0.sets.isEmpty }) { counts[Self.weekdayIndex(d)] += 1 }
        }
        if counts.contains(where: { $0 >= 2 }) { return counts.map { $0 >= 2 ? .training : .rest } }
        let order = [0, 1, 3, 4, 2, 5, 6]
        let n = min(max(gym.weeklyTarget, 0), 7)
        var out = [TBDayType](repeating: .rest, count: 7)
        for i in order.prefix(n) { out[i] = .training }
        return out
    }

    /// 0 = Monday … 6 = Sunday.
    nonisolated static func weekdayIndex(_ date: Date) -> Int { (Calendar.current.component(.weekday, from: date) + 5) % 7 }

    /// The type of `key`, and whether it was picked automatically. Past days without a hand-set type are
    /// Training when a session was logged (or, with the option on, effort was high), else Rest. Today
    /// and later follow the week pattern until a session is logged.
    /// `assigned` stands in for the hand-set days, to see what a change would do before it is made.
    func type(on key: String, today: String, assigned: [String: TBDayType]? = nil) -> (type: TBDayType, auto: Bool) {
        if let t = (assigned ?? assignments)[key] { return (t, false) }
        let gym = TBGymStore.shared
        let logs = gym.workouts[key] ?? []
        // Lifting makes a training day. Cardio alone (a walk, an easy run) keeps a rest day a rest day: its
        // burn is already counted, so it needs no Training bump. Set the day by hand to treat it otherwise.
        if logs.contains(where: { !$0.sets.isEmpty }) { return (.training, true) }
        // A lifting workout planned for today or later makes it a training day.
        if key >= today && logs.contains(where: { !gym.exercise($0.name).isCardio }) { return (.training, true) }
        if useEffort, let strain = AppModel.shared?.repo.days.first(where: { $0.day == key })?.strain {
            // WHOOP's 0–21 strain scale, or NOOP's 0–100 effort when that is what is stored.
            if strain > 21 ? strain >= 55 : strain >= 12 { return (.training, true) }
        }
        if key < today { return (.rest, true) }
        guard let date = TBDay.date(key) else { return (.rest, true) }
        return (weekPattern[Self.weekdayIndex(date)], true)
    }
}

// MARK: - The gym card's day

extension TBDayTypeStore {
    /// A rest day for the gym card, on the gym log's calendar day `key` (the date in the card's header).
    /// With day types on, this is the type the week strips show for that day (set by hand, a logged
    /// session, else the usual week), so the card and the strip cannot disagree. Off: only a hand-set Rest.
    func isGymRestDay(_ key: String) -> Bool {
        guard enabled else { return assignments[key] == .rest }
        return type(on: key, today: TBDay.todayKey()).type == .rest
    }

    /// "Train anyway" on a rest day: drop a hand-set Rest, and when the usual week still makes the day
    /// Rest, set it to Training by hand so the card offers the plan's next day.
    func trainAnyway(on key: String) {
        if assignments[key] != nil { assignments[key] = nil }
        if isGymRestDay(key) { assignments[key] = .training }
    }

    // ── Holidays: nothing is due at the gym ──

    /// Whether `key` is a holiday. Day types have to be on, as they are for every screen that shows one.
    func isHoliday(_ key: String) -> Bool { enabled && assignments[key] == .holiday }

    /// The first day after the holiday `key` is in, or nil when it runs on for months.
    func holidayEnd(from key: String, assigned: [String: TBDayType]? = nil) -> String? {
        let days = assigned ?? assignments
        guard var d = TBDay.date(key) else { return nil }
        for _ in 0..<120 {
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: d) else { return nil }
            d = next
            let k = TBCalorieStore.dayFormat.string(from: d)
            if days[k] != .holiday { return k }
        }
        return nil
    }

    /// The gym sessions to aim for over a week's days: the weekly target, less the usual training days that
    /// are holidays, and never more than the days left. 0 = nothing due. `base` and `assigned` stand in for the
    /// weekly target and the hand-set days, to see what a change would do.
    func sessionTarget(in keys: [String], base: Int? = nil, assigned: [String: TBDayType]? = nil) -> Int {
        let target = base ?? TBGymStore.shared.weeklyTarget
        let days = assigned ?? (enabled ? assignments : [:])
        let off = keys.filter { days[$0] == .holiday }
        guard !off.isEmpty else { return target }
        let usual = weekPattern
        let missed = off.filter { k in TBDay.date(k).map { usual[Self.weekdayIndex($0)] == .training } ?? false }.count
        return max(0, min(target - missed, keys.count - off.count))
    }
}

// MARK: - A planned day

/// One day's targets from its type.
struct TBPlannedDay {
    let key: String
    let type: TBDayType
    /// Picked automatically (Training or Rest), not set by hand.
    let auto: Bool
    /// kcal per day under burn. Nil on a Cheat day (no limit) and a Fast (a fixed 0).
    let deficit: Double?
    /// Of `deficit`, the share that pays back a cheat day earlier in the week.
    let cheatPayback: Double
    let protein: Double
    let fatShare: Double

    var isOpen: Bool { type == .cheat }
    var isFast: Bool { type == .fast }

    /// The day's calorie target on `burn`, or nil on a Cheat day.
    func kcalTarget(burn: Double) -> Double? {
        if isFast { return 0 }
        guard let deficit else { return nil }
        return max(burn - deficit, 0)
    }

    /// The day's target as kcal under burn, for bars drawn against burn: a Fast is the whole burn, and a
    /// Cheat day is drawn at maintenance.
    func displayDeficit(burn: Double) -> Double {
        if isFast { return burn }
        return deficit ?? 0
    }

    /// Carbs and fat in grams for `kcal`, after protein. Nil when the day has no calorie target.
    func macros(kcal: Double?) -> (carbs: Double, fat: Double)? {
        guard let kcal, !isFast else { return isFast ? (0, 0) : nil }
        let fat = (kcal * fatShare / 9).rounded()
        let carbs = max(kcal - protein * 4 - fat * 9, 0) / 4
        return (carbs.rounded(), fat)
    }
}

/// Works out each day's targets from its type, the base target and, for a cheat day's payback, the
/// week's food and burn. Built once per screen with the energy days it already has.
@MainActor
struct TBDayPlanner {
    let data: TBEnergyData
    /// Energy days already worked out, by key; anything missing is read from `data`.
    let known: [String: TBEnergyDay]
    /// The weight-trend correction, worked out once and only when a cheat day needs paying back.
    private let calibration: TBCalibration?
    /// The hand-set days: the store's, or the ones a change would leave.
    private let assignments: [String: TBDayType]
    /// Day types are on, or a change would turn them on.
    let isOn: Bool
    /// The usual week, worked out once (it reads four weeks of the gym log).
    private let usualWeek: [TBDayType]
    /// Day types and balanced deficits already worked out for this planner.
    private let memo = Memo()

    private final class Memo {
        var types: [String: TBDayType] = [:]
        var shares: [String: Double] = [:]
    }

    /// `assigned` plans the days as if these were the hand-set ones, with day types on.
    init(data: TBEnergyData, known: [String: TBEnergyDay] = [:], assigned: [String: TBDayType]? = nil) {
        self.data = data
        self.known = known
        let store = TBDayTypeStore.shared
        assignments = assigned ?? store.assignments
        isOn = assigned != nil || store.enabled
        calibration = isOn && store.spreadCheat && assignments.values.contains(.cheat) ? data.calibration() : nil
        usualWeek = store.weekPattern
    }

    var store: TBDayTypeStore { .shared }

    /// Lean mass from the latest weight and body fat; a quarter off weight when there is no body fat.
    private var leanMass: Double? {
        guard let w = data.bodyStore.currentWeight else { return nil }
        return w * (1 - (data.bodyStore.currentFat ?? 15) / 100)
    }

    private func energy(_ key: String) -> TBEnergyDay? {
        if let e = known[key] { return e }
        return TBDay.date(key).map { data.energy(on: $0) }
    }

    /// The protein target for a type: g/kg of lean mass rounded to 5 g, else the one set by hand.
    func protein(_ type: TBDayType) -> Double {
        if type == .fast { return 0 }
        guard let lean = leanMass else { return data.food.proteinGoal }
        return (store.settings(type).proteinPerKg * lean / 5).rounded() * 5
    }

    /// The day's plan. Nil when day types are off.
    func day(_ key: String) -> TBPlannedDay? {
        guard isOn else { return nil }
        let (type, auto) = store.type(on: key, today: data.todayKey(), assigned: assignments)
        return day(key, as: type, auto: auto)
    }

    /// The day's plan if it were `type`: what the type picker shows beside each choice.
    func day(_ key: String, as type: TBDayType, auto: Bool = false) -> TBPlannedDay? {
        guard isOn else { return nil }
        let today = data.todayKey()
        let s = store.settings(type)
        let base = TBEnergyTarget.deficit
        var deficit: Double?
        switch type {
        case .training, .rest:
            deficit = store.balanceWeek ? balancedDeficit(key, as: type, base: base, today: today) : base - s.kcalChange
        case .load, .holiday: deficit = -s.kcalChange
        case .cheat, .fast: deficit = nil
        }
        var payback = 0.0
        if type.isAutomatic, store.spreadCheat {
            payback = cheatPayback(for: key, today: today)
            deficit = deficit.map { $0 + payback }
        }
        return TBPlannedDay(key: key, type: type, auto: auto, deficit: deficit, cheatPayback: payback,
                            protein: protein(type), fatShare: s.fatShare)
    }

    /// "2,330 kcal · 120 g protein": what the day would aim for as `type`, for the type picker. Nil without a
    /// `burn` to build it on.
    func targetsLine(_ key: String, as type: TBDayType, burn: Double?) -> String? {
        guard let p = day(key, as: type) else { return nil }
        let protein = p.isFast ? "" : " · \(tbFmt0(p.protein)) g protein"
        if p.isOpen { return "No limit" + protein }
        guard let kcal = p.isFast ? 0 : burn.flatMap({ p.kcalTarget(burn: $0) }) else { return nil }
        return "\(tbFmt0(kcal)) kcal" + protein
    }

    // ── The weekly budget ──

    /// A day's type as it stands now: set by hand, a logged or planned session, else the usual week.
    private func currentType(_ key: String, today: String) -> TBDayType {
        if let t = memo.types[key] { return t }
        let t: TBDayType
        if let a = assignments[key] {
            t = a
        } else if key < today || (TBGymStore.shared.workouts[key] ?? []).isEmpty == false || store.useEffort {
            t = store.type(on: key, today: today, assigned: assignments).type
        } else {
            t = TBDay.date(key).map { usualWeek[TBDayTypeStore.weekdayIndex($0)] } ?? .rest
        }
        memo.types[key] = t
        return t
    }

    /// The type a later day was expected to be when an earlier, past day's share was set: set by hand,
    /// else the usual week. Hindsight (a session logged after) does not rewrite a past day's target.
    private func expectedType(_ key: String) -> TBDayType {
        if let a = assignments[key] { return a }
        return TBDay.date(key).map { usualWeek[TBDayTypeStore.weekdayIndex($0)] } ?? .rest
    }

    /// A Training or Rest day's deficit under the weekly budget. The budget is the base deficit on every
    /// Training and Rest day of the week (Monday to Sunday). Days already passed keep the share they were
    /// given; the day in question and the days after it share what is left, each moved from its type's
    /// own change by the same amount, at most 400 kcal either way, and never into a surplus while the base
    /// is a deficit. So training one more day than usual is paid for by the days left in the week, and a
    /// week always aims at the base deficit.
    private func balancedDeficit(_ key: String, as type: TBDayType, base: Double, today: String) -> Double {
        let week = Self.weekKeys(key)
        guard let target = week.firstIndex(of: key) else { return base - store.settings(type).kcalChange }
        var shares: [Double?] = Array(repeating: nil, count: 7)
        for i in 0...target {
            let k = week[i]
            let isTarget = i == target
            let own = isTarget ? type : currentType(k, today: today)
            guard own.isAutomatic else { continue }
            if !isTarget, let done = memo.shares["\(k)|\(base)"] { shares[i] = done; continue }
            // The week as it looked from this day: earlier days as they turned out, this day as it is, later
            // days as expected then (now, for today and after; the usual week, for a day already past).
            let types: [TBDayType] = week.enumerated().map { j, d in
                if j == i { return own }
                if j < i { return currentType(d, today: today) }
                return k >= today ? currentType(d, today: today) : expectedType(d)
            }
            let balanced = types.indices.filter { types[$0].isAutomatic }
            let spent = balanced.filter { $0 < i }.reduce(0.0) { $0 + (shares[$1] ?? base) }
            let left = balanced.filter { $0 >= i }
            let plain = left.reduce(0.0) { $0 + base - store.settings(types[$1]).kcalChange }
            let shift = left.isEmpty ? 0 : (base * Double(balanced.count) - spent - plain) / Double(left.count)
            var share = base - store.settings(own).kcalChange + min(max(shift, -400), 400)
            // While cutting, no Training or Rest day becomes a surplus; the days after it make up the rest.
            if base >= 0 { share = max(share, 0) }
            shares[i] = share
            // Only the day's real type is kept for later days to build on, not a "what if" preview.
            if !isTarget || type == currentType(k, today: today) { memo.shares["\(k)|\(base)"] = share }
        }
        return shares[target] ?? base - store.settings(type).kcalChange
    }

    /// Monday…Sunday keys of the week holding `key`.
    static func weekKeys(_ key: String) -> [String] {
        guard let d = TBDay.date(key) else { return [] }
        let start = Calendar.current.date(byAdding: .day, value: -TBDayTypeStore.weekdayIndex(d), to: d) ?? d
        return (0..<7).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: start) }
            .map { TBCalorieStore.dayFormat.string(from: $0) }
    }

    /// kcal a day this Training or Rest day gives back for cheat days earlier in its week: each cheat
    /// day's intake above the base target, shared over the Training and Rest days after it, up to 400
    /// kcal a day.
    private func cheatPayback(for key: String, today: String) -> Double {
        let week = Self.weekKeys(key)
        guard let calibration, let i = week.firstIndex(of: key) else { return 0 }
        var total = 0.0
        for (j, k) in week.enumerated() where j < i && assignments[k] == .cheat {
            guard let e = energy(k), let eaten = e.inKcal, e.source != .none else { continue }
            let over = eaten - (data.targetBurn(e, calibration: calibration) - TBEnergyTarget.deficit)
            guard over > 0 else { continue }
            let after = week[(j + 1)...].filter { store.type(on: $0, today: today, assigned: assignments).type.isAutomatic }.count
            if after > 0 { total += over / Double(after) }
        }
        return min(total, 400)
    }

    /// The average kcal under burn over Monday…Sunday of the week holding `key`, with a Fast counted as the
    /// typical burn and a Cheat day as maintenance (or what was eaten, once logged).
    func weekAverageDeficit(_ key: String) -> Double? {
        guard isOn else { return nil }
        let typical = TBEnergyMath.typical(data.days(8)) ?? 0
        let days = Self.weekKeys(key)
        var sum = 0.0
        for k in days {
            guard let p = day(k) else { return nil }
            if p.isFast { sum += typical; continue }
            if p.isOpen {
                if let e = energy(k), let eaten = e.inKcal, e.source != .none { sum += e.projectedOutKcal - eaten }
                continue
            }
            sum += p.deficit ?? 0
        }
        return sum / Double(days.count)
    }
}

// MARK: - Fasting

enum TBFasting {
    /// When food was last logged with a time (items logged since times were kept), or nil.
    @MainActor static var lastAte: Date? {
        let food = TBCalorieStore.shared
        return food.logs.keys.sorted(by: >).prefix(4).compactMap { k in
            (food.logs[k] ?? []).compactMap(\.time).max()
        }.max()
    }

    /// Hours since food was last logged, or nil when that isn't known.
    @MainActor static func hours(now: Date = Date()) -> Double? {
        lastAte.map { now.timeIntervalSince($0) / 3_600 }
    }

    static func hoursText(_ h: Double) -> String {
        h >= 48 ? "\(Int(h / 24)) d \(Int(h.truncatingRemainder(dividingBy: 24))) h" : "\(Int(h)) h"
    }
}

/// Notifications at fasting milestones, while today is a Fast and the option is on.
@MainActor
enum TBFastAlerts {
    private static let prefix = "toolbox.fast."
    static let milestones: [Double] = [16, 24, 36, 48, 72]

    static func reschedule() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: milestones.map { "\(prefix)\(Int($0))" })
        let store = TBDayTypeStore.shared
        guard store.enabled, store.fastAlerts, let start = TBFasting.lastAte else { return }
        let today = TBDay.todayKey()
        guard store.type(on: today, today: today).type == .fast else { return }
        let marks = milestones, pre = prefix
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            for h in marks {
                let at = start.addingTimeInterval(h * 3_600)
                guard at > Date() else { continue }
                let content = UNMutableNotificationContent()
                content.title = "\(Int(h)) hours fasted"
                content.body = h >= 48 ? "Remember water and electrolytes." : "Keep going, or log food to end the fast."
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: at.timeIntervalSinceNow, repeats: false)
                center.add(UNNotificationRequest(identifier: "\(pre)\(Int(h))", content: content, trigger: trigger))
            }
        }
    }
}

// MARK: - Badge and picker

/// The day type's letter in its colour: the badge used on the Food screen, the Today card and the week
/// strips.
struct TBDayTypeBadge: View {
    let type: TBDayType
    var size: CGFloat = 22
    var filled = true

    var body: some View {
        Text(type.letter)
            .font(.system(size: size * 0.55, weight: .bold, design: .rounded))
            .foregroundStyle(filled ? Color.tbOnGold : type.color)
            .frame(width: size, height: size)
            .background(Circle().fill(filled ? type.color : type.color.opacity(0.18)))
            .accessibilityLabel("\(type.title) day")
    }
}

/// What a day-type menu holds: automatic, every type with what it would set for the day, then a range of
/// days and the settings.
struct TBDayTypeMenuItems: View {
    let key: String
    let planned: TBPlannedDay
    /// "2,330 kcal · 120 g protein" for a type on this day, or nil when there's no burn to build on.
    var targets: (TBDayType) -> String? = { _ in nil }
    var onSettings: () -> Void
    var onRange: () -> Void
    @State private var store = TBDayTypeStore.shared

    var body: some View {
        Button {
            store.assignments[key] = nil
        } label: {
            // Whether the day was picked for you lives here, not on the chip.
            Label {
                Text("Automatic")
                Text(planned.auto ? "Picked for you: \(planned.type.title)" : "Let the app pick again")
            } icon: {
                Image(systemName: planned.auto ? "checkmark" : "arrow.uturn.backward")
            }
        }
        Divider()
        ForEach(TBDayType.allCases) { t in
            Button {
                store.assignments[key] = t
            } label: {
                Label {
                    Text(t.title)
                    if let line = targets(t) { Text(line) }
                } icon: {
                    Image(systemName: !planned.auto && planned.type == t ? "checkmark" : t.icon)
                }
            }
        }
        Divider()
        Button("Set several days…", systemImage: "calendar", action: onRange)
        Button("Day type settings…", systemImage: "slider.horizontal.3", action: onSettings)
    }
}

/// The chip at the top of the Food screen: the day's type as its letter and icon (a wand when it was
/// picked automatically), tap to change it. The menu shows what each type would set for the day.
struct TBDayTypeChip: View {
    let key: String
    let planned: TBPlannedDay
    /// "2,330 kcal · 120 g protein" for a type on this day, or nil when there's no burn to build on.
    var targets: (TBDayType) -> String? = { _ in nil }
    var onSettings: () -> Void
    var onRange: () -> Void

    var body: some View {
        Menu {
            TBDayTypeMenuItems(key: key, planned: planned, targets: targets, onSettings: onSettings, onRange: onRange)
        } label: {
            HStack(spacing: 7) {
                TBDayTypeBadge(type: planned.type, size: 22)
                Image(systemName: planned.type.icon).font(.system(size: 13, weight: .semibold)).foregroundColor(planned.type.color)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9)).foregroundColor(.tbMuted)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(Capsule().fill(planned.type.color.opacity(0.14)))
        }
        .accessibilityLabel("Day type: \(planned.type.title)\(planned.auto ? ", automatic" : ""). Change")
    }
}

// MARK: - Settings

struct TBDayTypeSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var store = TBDayTypeStore.shared

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Use day types", isOn: $store.enabled)
                } footer: {
                    Text("Each day's calories and macros follow its type. Off: the same target every day.")
                }
                if store.enabled {
                    patternSection
                    ForEach(TBDayType.allCases) { t in typeSection(t) }
                    weekSection
                    Section("Options") {
                        Toggle("Spread cheat days over the week", isOn: $store.spreadCheat)
                        Toggle("High WHOOP effort counts as training", isOn: $store.useEffort)
                        Toggle("Fasting notifications", isOn: $store.fastAlerts)
                    }
                }
            }
            .navigationTitle("Day types")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    /// This week's Training and Rest targets and what they add up to, so the cycling can be checked
    /// against the base deficit.
    @ViewBuilder
    private var weekSection: some View {
        Section {
            Toggle("Balance the week", isOn: $store.balanceWeek)
            if let app = AppModel.shared {
                let data = TBEnergyData(repo: app.repo, profile: app.profile, food: .shared, bodyStore: .shared)
                let planner = TBDayPlanner(data: data)
                let keys = TBDayPlanner.weekKeys(data.todayKey())
                let days = keys.compactMap { planner.day($0) }
                let names = ["M", "T", "W", "T", "F", "S", "S"]
                HStack(spacing: 4) {
                    ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                        VStack(spacing: 3) {
                            Text(names[i]).font(.caption2).foregroundColor(.tbMuted)
                            TBDayTypeBadge(type: d.type, size: 26)
                            Text(d.deficit.map { tbSigned(-$0) } ?? "–")
                                .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                                .foregroundColor(.tbText).lineLimit(1).minimumScaleFactor(0.6)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                let counted = days.filter { $0.type.isAutomatic }
                let total = counted.reduce(0) { $0 + ($1.deficit ?? 0) - $1.cheatPayback }
                let goal = TBEnergyTarget.deficit * Double(counted.count)
                Text("Training and Rest days: \(tbFmt0(total)) kcal under burn this week · aim \(tbFmt0(goal))")
                    .font(.footnote).monospacedDigit().foregroundColor(.tbMuted)
            }
        } header: {
            Text("This week")
        } footer: {
            Text(store.balanceWeek
                 ? "Training and Rest days share your deficit for the week: each day moves by its type, then they all shift together so the week adds up. Days already past keep their target. Kcal under burn below each day (negative = under)."
                 : "Each Training and Rest day is your deficit plus its own change, so the week adds up to whatever the mix of days gives.")
        }
    }

    private var patternSection: some View {
        let pattern = store.weekPattern
        let names = ["M", "T", "W", "T", "F", "S", "S"]
        return Section {
            HStack(spacing: 6) {
                ForEach(0..<7, id: \.self) { i in
                    VStack(spacing: 4) {
                        Text(names[i]).font(.caption2).foregroundColor(.tbMuted)
                        Button {
                            var p = pattern
                            p[i] = p[i] == .training ? .rest : .training
                            store.pattern = p
                        } label: { TBDayTypeBadge(type: pattern[i], size: 32) }
                        .buttonStyle(.plain)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            if store.pattern != nil {
                Button("Work it out from my gym log") { store.pattern = nil }.foregroundColor(.tbGold)
            }
        } header: {
            Text("Usual week")
        } footer: {
            Text(store.pattern == nil
                 ? "From the weekdays you trained on lately. Tap a day to set it yourself. A logged session always makes the day Training."
                 : "Tap a day to switch it. A logged session always makes the day Training.")
        }
    }

    @ViewBuilder
    private func typeSection(_ t: TBDayType) -> some View {
        let s = store.settings(t)
        let set: (TBDayTypeSettings) -> Void = { store.setSettings($0, for: t) }
        Section {
            if t == .training || t == .rest || t == .load || t == .holiday {
                Stepper(value: Binding(get: { s.kcalChange }, set: { var n = s; n.kcalChange = $0; set(n) }),
                        in: -1_000...1_000, step: 50) {
                    row(t == .load || t == .holiday ? "Calories vs maintenance" : "Calories vs base", tbSigned(s.kcalChange) + " kcal")
                }
            }
            if t != .fast {
                Stepper(value: Binding(get: { s.proteinPerKg }, set: { var n = s; n.proteinPerKg = ($0 * 10).rounded() / 10; set(n) }),
                        in: 1.0...3.4, step: 0.1) {
                    row("Protein", String(format: "%.1f g/kg lean", s.proteinPerKg))
                }
            }
            if t != .fast && t != .cheat {
                Stepper(value: Binding(get: { s.fatShare }, set: { var n = s; n.fatShare = ($0 * 100).rounded() / 100; set(n) }),
                        in: 0.1...0.6, step: 0.05) {
                    row("Fat", "\(Int((s.fatShare * 100).rounded()))% of calories · carbs the rest")
                }
            }
            if s != .defaults(t) {
                Button("Reset \(t.title)") { set(.defaults(t)) }.foregroundColor(.tbGold)
            }
        } header: {
            HStack(spacing: 6) {
                TBDayTypeBadge(type: t, size: 18)
                Text(t.title)
            }
        } footer: {
            Text(t.blurb)
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundColor(.tbMuted).monospacedDigit().multilineTextAlignment(.trailing)
        }
    }
}

/// Sets one type (or automatic) on a run of days: a holiday, a multi-day fast.
struct TBDayTypeRangeView: View {
    @Environment(\.dismiss) private var dismiss
    var start: Date
    @State private var type: TBDayType? = .holiday
    @State private var from = Date()
    @State private var to = Date()

    var body: some View {
        NavigationStack {
            Form {
                Picker("Type", selection: $type) {
                    Text("Automatic").tag(TBDayType?.none)
                    ForEach(TBDayType.allCases) { Text("\($0.letter) · \($0.title)").tag(TBDayType?.some($0)) }
                }
                DatePicker("From", selection: $from, displayedComponents: .date)
                DatePicker("To", selection: $to, in: from..., displayedComponents: .date)
            }
            .navigationTitle("Set several days")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") {
                        TBDayTypeStore.shared.assign(type, from: TBCalorieStore.dayFormat.string(from: from),
                                                     to: TBCalorieStore.dayFormat.string(from: max(to, from)))
                        dismiss()
                    }
                }
            }
            .onAppear {
                from = start
                to = Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start
            }
        }
        .presentationDetents([.medium])
    }
}
