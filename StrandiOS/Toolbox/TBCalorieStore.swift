import Foundation
import Observation

/// Everything the app saves: your foods, each day's log and your goals. Stored as one JSON
/// file in Application Support, written after every change.
@Observable
final class TBCalorieStore {

    /// The one store the Toolbox screens share.
    static let shared = TBCalorieStore()

    var customFoods: [TBFood] = [] { didSet { save() } }
    var logs: [String: [TBLogEntry]] = [:] { didSet { save() } }
    /// Food planned for a day but not eaten yet, by day. Kept apart from `logs` so nothing planned counts
    /// toward a day's totals (or reaches NOOP) until it is ticked off as eaten.
    var planned: [String: [TBLogEntry]] = [:] { didSet { save() } }
    var kcalGoal: Double = 2000 { didSet { save() } }
    var proteinGoal: Double = 160 { didSet { save() } }
    /// ~10% of 2,000 kcal, per HPB guidance on sugar.
    var sugarLimit: Double = 50 { didSet { save() } }

    @ObservationIgnored private var loading = false

    private struct Snapshot: Codable {
        var customFoods: [TBFood]
        var logs: [String: [TBLogEntry]]
        var kcalGoal: Double
        var proteinGoal: Double
        var sugarLimit: Double
        var planned: [String: [TBLogEntry]]?
    }

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("toolbox-calories.json")
    }


    init() { load() }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        loading = true
        customFoods = s.customFoods
        logs = s.logs
        kcalGoal = s.kcalGoal
        proteinGoal = s.proteinGoal
        sugarLimit = s.sugarLimit
        planned = s.planned ?? [:]
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let s = Snapshot(customFoods: customFoods, logs: logs, kcalGoal: kcalGoal, proteinGoal: proteinGoal, sugarLimit: sugarLimit,
                         planned: planned.isEmpty ? nil : planned)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: Self.fileURL, options: .atomic) }
    }

    // ── Foods ──

    var allFoods: [TBFood] { TBFoodDB.all(customFoods) }
    var labels: [String] { TBFoodDB.labels(customFoods) }

    func nameTaken(_ name: String, except: String? = nil) -> Bool {
        allFoods.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame && $0.name != except }
    }

    /// Adds or replaces (by `replacing` name) one of your foods.
    func saveFood(_ food: TBFood, replacing: String? = nil) {
        if let old = replacing, let i = customFoods.firstIndex(where: { $0.name == old && $0.custom }) {
            customFoods[i] = food
        } else {
            customFoods.append(food)
        }
    }

    func deleteFood(_ food: TBFood) { customFoods.removeAll { $0.name == food.name && $0.custom } }

    // ── Log ──

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    func entries(_ day: Date) -> [TBLogEntry] { logs[Self.dayFormat.string(from: day)] ?? [] }

    /// The meal the next added item goes into (set when adding from a meal); nil = by time of day.
    @ObservationIgnored var mealForNextAdd: TBMeal?

    func add(_ entry: TBLogEntry, on day: Date) {
        let key = Self.dayFormat.string(from: day)
        // A day still to come can only be planned.
        if key > Self.dayFormat.string(from: Date()) { plan(entry, on: day); return }
        var e = entry
        if e.meal == nil { e.meal = mealForNextAdd ?? TBMeal.forTime() }
        // Logged for the day in progress (which runs until about 04:00 the next morning): keep the time.
        if e.time == nil, Date().timeIntervalSince(day) < 30 * 3_600 { e.time = Date() }
        logs[key, default: []].append(e)
        TBNutritionSync.sync(day: key, entries: logs[key] ?? [])
    }

    /// Replaces a logged item (matched by id) with its edited version.
    // ── Planned ──

    func plannedEntries(_ day: Date) -> [TBLogEntry] { planned[Self.dayFormat.string(from: day)] ?? [] }

    func plan(_ entry: TBLogEntry, on day: Date) {
        let key = Self.dayFormat.string(from: day)
        var e = entry
        if e.meal == nil { e.meal = mealForNextAdd ?? TBMeal.forTime() }
        e.time = nil
        planned[key, default: []].append(e)
    }

    /// Ticks a planned item off: it moves into the day's log and starts counting.
    func markEaten(_ entry: TBLogEntry, on day: Date) {
        removePlanned(entry, on: day)
        var e = entry
        e.time = nil
        add(e, on: day)
    }

    func removePlanned(_ entry: TBLogEntry, on day: Date) {
        let key = Self.dayFormat.string(from: day)
        planned[key]?.removeAll { $0.id == entry.id }
        if planned[key]?.isEmpty == true { planned[key] = nil }
    }

    func update(_ entry: TBLogEntry, on day: Date) {
        let key = Self.dayFormat.string(from: day)
        guard let i = logs[key]?.firstIndex(where: { $0.id == entry.id }) else { return }
        logs[key]?[i] = entry
        TBNutritionSync.sync(day: key, entries: logs[key] ?? [])
    }

    /// Replaces one logged item with several in its place (a grouped item split into separate items).
    func replace(_ entry: TBLogEntry, with entries: [TBLogEntry], on day: Date) {
        let key = Self.dayFormat.string(from: day)
        guard let i = logs[key]?.firstIndex(where: { $0.id == entry.id }) else { return }
        logs[key]?.replaceSubrange(i...i, with: entries)
        TBNutritionSync.sync(day: key, entries: logs[key] ?? [])
    }

    /// Saves a logged item as one of your foods (one serving = the logged amount). Replaces your own food
    /// of the same name; a built-in name gets " (mine)" so the built-in stays. Returns the saved name.
    @discardableResult
    func saveToMyFoods(_ e: TBLogEntry) -> String {
        var name = e.name.trimmingCharacters(in: .whitespaces)
        let mine = customFoods.contains { $0.name == name && $0.custom && !$0.overridesBuiltIn }
        if !mine && nameTaken(name) { name += " (mine)" }
        let food = TBFood(name: name, category: TBFoodDB.custom, serving: e.amount.isEmpty ? "1 serving" : e.amount,
                          grams: nil, kcal: e.kcal, protein: e.protein, carbs: e.carbs, fat: e.fat, sugar: e.sugar,
                          custom: true)
        saveFood(food, replacing: customFoods.contains { $0.name == name && $0.custom } ? name : nil)
        return name
    }

    func remove(_ entry: TBLogEntry, on day: Date) {
        let key = Self.dayFormat.string(from: day)
        logs[key]?.removeAll { $0.id == entry.id }
        if logs[key]?.isEmpty == true { logs[key] = nil }
        TBNutritionSync.sync(day: key, entries: logs[key] ?? [])
    }

    func clear(_ day: Date) {
        let key = Self.dayFormat.string(from: day)
        logs[key] = nil
        TBNutritionSync.sync(day: key, entries: [])
    }

    /// Sends every logged day to NOOP's Nutrition metrics once per launch (see `TBNutritionSync`).
    @ObservationIgnored private var syncedAllThisLaunch = false

    func syncAllToNOOPOnce() {
        guard !syncedAllThisLaunch else { return }
        syncedAllThisLaunch = true
        TBNutritionSync.syncAll(logs)
    }
}
