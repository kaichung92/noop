import Foundation
import Observation

/// One weigh-in. Body fat is optional (not every scale measures it).
struct TBBodyEntry: Codable, Hashable, Identifiable {
    var date: String
    var weight: Double
    var fat: Double?

    var id: String { date }
    var fatMass: Double? { fat.map { weight * $0 / 100 } }
    var leanMass: Double? { fat.map { weight - weight * $0 / 100 } }
}

/// Weight and body-fat log, one entry per day. Saved in the same shape as the Android Toolbox's
/// body.json, so that file can be imported as-is.
@Observable
final class TBBodyStore {

    static let shared = TBBodyStore()

    /// All entries, oldest first.
    var entries: [TBBodyEntry] = [] { didSet { save(); syncWeightToNOOP() } }
    /// Goal weight and goal body fat %. Either or both.
    var goalWeight: Double? = nil { didSet { save() } }
    var goalFat: Double? = nil { didSet { save() } }
    /// Calories under burn from an applied weekly review, used instead of the plan's own. Cleared when
    /// the goal changes.
    var planOverride: Double? = nil { didSet { save() } }
    /// The day the goal was set (yyyy-MM-dd): progress is shown from where you were then.
    var goalSince: String? = nil { didSet { save() } }
    /// Weekly AI reviews, newest last.
    var reviews: [TBGoalReview] = [] { didSet { save() } }

    @ObservationIgnored private var loading = false

    private struct Snapshot: Codable {
        var entries: [TBBodyEntry]?
        var goalWeight: Double?
        var goalFat: Double?
        var planOverride: Double?
        var reviews: [TBGoalReview]?
        var goalSince: String?
    }

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("toolbox-body.json")
    }


    init() {
        if let data = try? Data(contentsOf: Self.fileURL) { apply(data, merge: false) }
        // A goal set before the start day was recorded starts from now.
        if goalSince == nil && (goalWeight != nil || goalFat != nil) {
            goalSince = TBGymStore.dayFormat.string(from: Date())
        }
    }

    @discardableResult
    private func apply(_ data: Data, merge: Bool) -> Bool {
        guard let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return false }
        loading = true
        defer { loading = false }
        if merge {
            let have = Set(entries.map(\.date))
            entries = (entries + (s.entries ?? []).filter { !have.contains($0.date) }).sorted { $0.date < $1.date }
            if goalWeight == nil && goalFat == nil { goalWeight = s.goalWeight; goalFat = s.goalFat }
            if reviews.isEmpty { reviews = s.reviews ?? [] }
        } else {
            entries = (s.entries ?? []).sorted { $0.date < $1.date }
            goalWeight = s.goalWeight
            goalFat = s.goalFat
            planOverride = s.planOverride
            reviews = s.reviews ?? []
            goalSince = s.goalSince
        }
        return true
    }

    private func save() {
        guard !loading else { return }
        let s = Snapshot(entries: entries, goalWeight: goalWeight, goalFat: goalFat,
                         planOverride: planOverride, reviews: reviews.isEmpty ? nil : reviews, goalSince: goalSince)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: Self.fileURL, options: .atomic) }
    }

    /// Merges a body.json exported from the Android Toolbox: days already logged here are kept.
    func importAndroid(_ data: Data) -> Bool {
        let ok = apply(data, merge: true)
        if ok { save(); syncWeightToNOOP() }
        return ok
    }

    /// Adds or replaces the entry for `e`'s date.
    func save(_ e: TBBodyEntry) {
        entries = (entries.filter { $0.date != e.date } + [e]).sorted { $0.date < $1.date }
    }

    func delete(_ date: String) { entries.removeAll { $0.date == date } }

    /// Keeps NOOP's profile weight on the 7-day average weigh-in, so the strap's own calorie estimate
    /// uses the same weight as Toolbox. Skipped when the latest weigh-in is over 30 days old.
    func syncWeightToNOOP() {
        guard !loading, let lastDate = entries.last?.date,
              let avg = Self.rollingAverage(entries, { $0.weight }).last ?? nil else { return }
        let rounded = (avg * 10).rounded() / 10
        Task { @MainActor in
            let todayNum = Self.dayNumber(TBGymStore.dayFormat.string(from: Date()))
            guard todayNum - Self.dayNumber(lastDate) <= 30, rounded > 20,
                  let profile = AppModel.shared?.profile, abs(profile.weightKg - rounded) >= 0.1 else { return }
            profile.weightKg = rounded
        }
    }

    /// Weight and body fat goals are independent; either or both can be set.
    func setGoal(weight: Double?, fat: Double?) {
        loading = true
        if weight != goalWeight || fat != goalFat { goalSince = TBGymStore.dayFormat.string(from: Date()) }
        goalWeight = weight
        goalFat = fat
        planOverride = nil
        loading = false
        save()
    }

    /// 7-day average weight and body fat at the latest weigh-in.
    var currentWeight: Double? { Self.latestAverage(entries) { $0.weight } }
    var currentFat: Double? { Self.latestAverage(entries.filter { $0.fat != nil }) { $0.fat } }

    /// 7-day average weight and body fat at the last weigh-in on or before `date` (the first weigh-in
    /// if there's none before it).
    func averages(on date: String) -> (weight: Double?, fat: Double?) {
        let upTo = entries.filter { $0.date <= date }
        let list = upTo.isEmpty ? Array(entries.prefix(1)) : upTo
        let fats = list.filter { $0.fat != nil }
        return (Self.rollingAverage(list) { $0.weight }.last ?? nil,
                Self.rollingAverage(fats.isEmpty ? Array(entries.filter { $0.fat != nil }.prefix(1)) : fats) { $0.fat }.last ?? nil)
    }

    /// The plan toward the goal from where you are now. Nil without a goal or a weigh-in.
    var plan: TBGoalPlan? {
        TBGoalPlan.make(weight: currentWeight, fat: currentFat, goalWeight: goalWeight, goalFat: goalFat)
    }

    /// Calories under burn the body goal asks for: an applied review's, else the plan's.
    var goalDeficit: Double? { plan.map { planOverride ?? $0.deficit } }

    // ── Maths ──

    static func dayNumber(_ date: String) -> Int {
        guard let d = TBGymStore.dayFormat.date(from: date) else { return 0 }
        return Int((d.timeIntervalSince1970 / 86_400).rounded(.down))
    }

    /// 7-day average ending on each entry's date. Daily weight swings by 1–2 kg with water and food,
    /// so the average is the number to watch.
    static func rollingAverage(_ list: [TBBodyEntry], _ value: (TBBodyEntry) -> Double?) -> [Double?] {
        list.map { e in
            guard value(e) != nil else { return nil }
            let end = dayNumber(e.date)
            let window = list.filter { (end - 6...end).contains(dayNumber($0.date)) }.compactMap(value)
            return window.isEmpty ? nil : window.reduce(0, +) / Double(window.count)
        }
    }

    /// The last value of `rollingAverage`, read from the last week alone: the full one compares every
    /// weigh-in with every other, and the targets of a week of days ask for this dozens of times. `list` is
    /// oldest first with one entry a day.
    static func latestAverage(_ list: [TBBodyEntry], _ value: (TBBodyEntry) -> Double?) -> Double? {
        guard let last = list.last, value(last) != nil else { return nil }
        let end = dayNumber(last.date)
        let window = list.suffix(7).filter { (end - 6...end).contains(dayNumber($0.date)) }.compactMap(value)
        return window.isEmpty ? nil : window.reduce(0, +) / Double(window.count)
    }

    /// 7-day average lean mass at the latest weigh-in with body fat.
    static func leanMass(_ list: [TBBodyEntry]) -> Double? {
        let withFat = list.filter { $0.fat != nil }
        guard !withFat.isEmpty else { return nil }
        return rollingAverage(withFat) { $0.leanMass }.last ?? nil
    }

    /// The weight at `fatPercent` body fat if lean mass stays at `lean`.
    static func weightAtFat(lean: Double, fatPercent: Double) -> Double { lean / (1 - fatPercent / 100) }

    /// The weight to aim for: the goal weight, or for a body-fat goal, the weight at that body fat
    /// with your current lean mass.
    var targetWeight: Double? {
        if let goalWeight { return goalWeight }
        guard let goalFat, let lean = Self.leanMass(entries) else { return nil }
        return Self.weightAtFat(lean: lean, fatPercent: goalFat)
    }

    /// How fast weight is moving, in kg per week, from a straight-line fit through the weigh-ins of
    /// the 4 weeks up to the latest one. Nil with fewer than 6 weigh-ins or under 2 weeks of them.
    static func trendPerWeek(_ list: [TBBodyEntry]) -> Double? {
        guard let last = list.last else { return nil }
        let endDay = dayNumber(last.date)
        let w = list.filter { (endDay - 27...endDay).contains(dayNumber($0.date)) }
        guard w.count >= 6, let first = w.first, dayNumber(w.last!.date) - dayNumber(first.date) >= 14 else { return nil }
        let xs = w.map { Double(dayNumber($0.date)) }, ys = w.map(\.weight)
        let mx = xs.reduce(0, +) / Double(xs.count), my = ys.reduce(0, +) / Double(ys.count)
        let num = zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) }
        let den = xs.reduce(0) { $0 + ($1 - mx) * ($1 - mx) }
        return den == 0 ? nil : num / den * 7
    }

    /// Change in the 7-day average over the last `days` days.
    static func change(_ list: [TBBodyEntry], days: Int, _ value: (TBBodyEntry) -> Double?) -> Double? {
        let withValue = list.filter { value($0) != nil }
        guard withValue.count >= 2, let lastEntry = withValue.last else { return nil }
        let avg = rollingAverage(withValue, value)
        let lastDay = dayNumber(lastEntry.date)
        guard let startIdx = withValue.lastIndex(where: { dayNumber($0.date) <= lastDay - days }),
              let a = avg.last ?? nil, let b = avg[startIdx] else { return nil }
        return a - b
    }
}
