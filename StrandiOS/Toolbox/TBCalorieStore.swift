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
    }

    private static var fileURL: URL {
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
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let s = Snapshot(customFoods: customFoods, logs: logs, kcalGoal: kcalGoal, proteinGoal: proteinGoal, sugarLimit: sugarLimit)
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

    func add(_ entry: TBLogEntry, on day: Date) {
        let key = Self.dayFormat.string(from: day)
        logs[key, default: []].append(entry)
        TBNutritionSync.sync(day: key, entries: logs[key] ?? [])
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
