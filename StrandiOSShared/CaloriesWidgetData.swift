import Foundation

/// Toolbox (fork): the calories figures the Calories widget shows, written by the app into the App
/// Group and read by the widget extension. The widget never computes anything itself.
public struct CaloriesWidgetData: Codable, Equatable {
    /// NOOP's day these figures are for (`yyyy-MM-dd`, the day Today shows).
    public var day: String
    public var inKcal: Double
    /// Burn so far for the day.
    public var outKcal: Double
    /// Calorie target for the day (calibrated burn minus the deficit).
    public var targetKcal: Double
    public var proteinG: Double
    public var proteinGoalG: Double
    public var carbsG: Double
    public var fatG: Double
    public var updated: Date

    public init(day: String, inKcal: Double, outKcal: Double, targetKcal: Double, proteinG: Double,
                proteinGoalG: Double, carbsG: Double, fatG: Double, updated: Date) {
        self.day = day; self.inKcal = inKcal; self.outKcal = outKcal; self.targetKcal = targetKcal
        self.proteinG = proteinG; self.proteinGoalG = proteinGoalG; self.carbsG = carbsG; self.fatG = fatG
        self.updated = updated
    }

    /// Positive = left to eat, negative = over.
    public var leftKcal: Double { targetKcal - inKcal }

    public static let kind = "CaloriesWidget"
    private static let storageKey = "noop.widget.calories"

    public static func load() -> CaloriesWidgetData? {
        guard let data = UserDefaults(suiteName: WidgetSnapshot.suiteName)?.data(forKey: storageKey) else { return nil }
        return try? JSONDecoder().decode(CaloriesWidgetData.self, from: data)
    }

    public func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults(suiteName: WidgetSnapshot.suiteName)?.set(data, forKey: Self.storageKey)
    }

    public static let placeholder = CaloriesWidgetData(
        day: "", inKcal: 1_450, outKcal: 1_620, targetKcal: 2_210, proteinG: 92, proteinGoalG: 160,
        carbsG: 160, fatG: 48, updated: Date())

    /// NOOP's day key for `now`: the calendar date 4 hours earlier, the same 04:00 rollover the app uses
    /// before it knows about waking. The widget uses it to tell a stale snapshot from today's.
    public static func logicalDayKey(_ now: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: now.addingTimeInterval(-4 * 3_600))
    }

    /// Deep links the widget opens. Handled by the app's `noop://food` route.
    public enum Link {
        public static let open = URL(string: "noop://food")!
        public static let snap = URL(string: "noop://food/snap")!
        public static let add = URL(string: "noop://food/add")!
        public static let quick = URL(string: "noop://food/quick")!
    }
}
