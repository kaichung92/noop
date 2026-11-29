import Foundation
import StrandImport
import WhoopStore

/// Mirrors the Food tracker's daily totals into NOOP's own Nutrition metrics (Calories In, Protein,
/// Carbs, Fat), the same metric-series keys and source the nutrition CSV import writes. That puts the
/// food log on the same timeline as Charge, Rest and HRV in Explore, Trends and What Moves You.
///
/// A day is written whole: its totals are upserted, and a macro with no known values that day is
/// removed rather than written as 0, so an unknown never reads as "ate nothing". Clearing a day in
/// the Food tracker removes that day's points. Days the Food tracker never logged are left alone, so
/// an earlier CSV import for those days survives.
enum TBNutritionSync {

    static let source = NutritionCsvImporter.sourceId

    private static let caloriesKey = NutritionCsvImporter.Keys.caloriesIn
    private static let macroKeys: [(String, (TBLogEntry) -> Double?)] = [
        (NutritionCsvImporter.Keys.proteinG, { $0.protein }),
        (NutritionCsvImporter.Keys.carbsG, { $0.carbs }),
        (NutritionCsvImporter.Keys.fatG, { $0.fat }),
    ]

    /// Coalesces repo refreshes after a burst of edits. Only touched on the main actor.
    private static var refreshTask: Task<Void, Never>?

    /// What to write and what to remove for one day.
    static func change(day: String, entries: [TBLogEntry]) -> (upsert: [MetricPoint], delete: [String]) {
        guard !entries.isEmpty else { return ([], [caloriesKey] + macroKeys.map(\.0)) }
        var upsert = [MetricPoint(day: day, key: caloriesKey, value: entries.reduce(0) { $0 + $1.kcal })]
        var delete: [String] = []
        for (key, pick) in macroKeys {
            let known = entries.compactMap(pick)
            if known.isEmpty { delete.append(key) }
            else { upsert.append(MetricPoint(day: day, key: key, value: known.reduce(0, +))) }
        }
        return (upsert, delete)
    }

    /// Writes one day after it changed in the Food tracker.
    static func sync(day: String, entries: [TBLogEntry]) {
        let c = change(day: day, entries: entries)
        Task { @MainActor in
            await write([(day, c.upsert, c.delete)])
        }
    }

    /// Writes every logged day, e.g. on first open after an update, so history logged before this
    /// sync existed reaches NOOP too.
    static func syncAll(_ logs: [String: [TBLogEntry]]) {
        let batch = logs.filter { !$0.value.isEmpty }.map { day, entries -> (String, [MetricPoint], [String]) in
            let c = change(day: day, entries: entries)
            return (day, c.upsert, c.delete)
        }
        guard !batch.isEmpty else { return }
        Task { @MainActor in
            await write(batch)
        }
    }

    @MainActor
    private static func write(_ days: [(String, [MetricPoint], [String])]) async {
        guard let repo = AppModel.shared?.repo, let store = await repo.storeHandle() else { return }
        let upserts = days.flatMap { $0.1 }
        if !upserts.isEmpty { _ = try? await store.upsertMetricSeries(upserts, deviceId: source) }
        for (day, _, deletes) in days {
            for key in deletes { _ = try? await store.deleteMetricSeriesPoint(deviceId: source, day: day, key: key) }
        }
        refreshTask?.cancel()
        refreshTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled, let repo = AppModel.shared?.repo else { return }
            await repo.refresh()
        }
    }
}
