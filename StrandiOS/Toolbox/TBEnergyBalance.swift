import SwiftUI
import Charts
import StrandDesign
import WhoopStore

// MARK: - Math

/// Where a day's "out" figure came from. Always NOOP's own Calories figure, never computed here.
enum TBBurnSource {
    /// Apple Health active energy imported into NOOP (what NOOP's Calories tile shows first).
    case appleHealth
    /// NOOP's heart-rate estimate from the strap.
    case noop
    /// NOOP has no calories figure for that day.
    case none
}

/// One day of calories in vs out.
struct TBEnergyDay: Identifiable {
    let day: String
    /// Food logged in Toolbox, nil when nothing was logged.
    let inKcal: Double?
    /// NOOP's Calories figure for the day, exactly as its Today tile shows it (0 when it has none).
    let outKcal: Double
    /// The burn the day's target is built on. Past days: `outKcal`. Today: `outKcal` so far plus resting
    /// burn until your usual bedtime, when NOOP's day ends (its day runs sleep to sleep).
    let projectedOutKcal: Double
    let source: TBBurnSource
    let isToday: Bool

    var id: String { day }
    /// In minus projected out. Negative = deficit. Nil when no food was logged.
    var net: Double? { source == .none ? nil : inKcal.map { $0 - projectedOutKcal } }
}

enum TBEnergyMath {
    /// kcal in one kg of body weight change (the usual 7,700 kcal/kg rule of thumb).
    static let kcalPerKg = 7_700.0

    /// Your real average daily burn, from what you ate and what the scale did:
    /// average intake minus the energy your weight change accounts for.
    static func observedBurn(avgIn: Double, kgPerWeek: Double) -> Double {
        avgIn - kgPerWeek * kcalPerKg / 7
    }

    /// How far to trust the observed burn over the strap's estimate, 0...1. Grows with logged days
    /// (full at 28) and weigh-ins (full at 12). Zero below the minimums.
    static func calibrationWeight(loggedDays: Int, weighIns: Int) -> Double {
        guard loggedDays >= TBCalibration.minLoggedDays, weighIns >= TBCalibration.minWeighIns else { return 0 }
        return min(1, Double(loggedDays) / 28) * min(1, Double(weighIns) / 12)
    }

    /// The multiplier applied to the strap's burn: observed / strap, clamped to ±30 %, then blended
    /// toward 1 by `weight`.
    static func calibrationFactor(observed: Double, strap: Double, weight: Double) -> Double {
        guard strap > 0, observed > 0 else { return 1 }
        let ratio = min(max(observed / strap, 0.7), 1.3)
        return 1 + weight * (ratio - 1)
    }

    /// Builds one day from NOOP's own figures: Apple Health active energy when imported, else NOOP's
    /// heart-rate estimate (the Today Calories tile's order). `typicalKcal` is the recent average.
    /// `restLeft` is today's resting burn still to come (`TBBurnForecast`); without it today falls back to
    /// the larger of its figure so far and the recent average.
    static func day(_ key: String, inKcal: Double?, appleKcal: Double?, noopKcal: Double?,
                    isToday: Bool, typicalKcal: Double?, restLeft: Double? = nil) -> TBEnergyDay {
        let out: Double, source: TBBurnSource
        if let a = appleKcal { out = a; source = .appleHealth }
        else if let n = noopKcal { out = n; source = .noop }
        else { out = 0; source = .none }
        // Today without a NOOP figure yet (no sync, or NOOP still working it out): the usual burn, not rest
        // alone, which counted a few minutes to bedtime as the whole day and showed a huge surplus.
        let projected: Double
        if !isToday { projected = out }
        else if source == .none { projected = typicalKcal ?? 0 }
        else { projected = restLeft.map { out + $0 } ?? max(out, typicalKcal ?? out) }
        return TBEnergyDay(day: key, inKcal: inKcal, outKcal: out, projectedOutKcal: projected,
                           source: source, isToday: isToday)
    }

    /// Average of NOOP's calories over the last `count` complete days that have a figure, or nil.
    static func typical(_ days: [TBEnergyDay], count: Int = 7) -> Double? {
        let known = days.filter { !$0.isToday && $0.source != .none }.suffix(count)
        guard !known.isEmpty else { return nil }
        return known.reduce(0) { $0 + $1.outKcal } / Double(known.count)
    }

    /// How much more to eat to land on `deficit` (positive = deficit target), given the day's
    /// calibrated burn. Negative = over.
    static func remaining(burn: Double, eaten: Double, deficit: Double) -> Double {
        burn - deficit - eaten
    }
}

/// The weight-trend correction to the strap's burn estimate.
struct TBCalibration {
    static let minLoggedDays = 14
    static let minWeighIns = 6
    /// Days looked back over, not counting today.
    static let windowDays = 28

    /// Multiplier on the strap's burn (1 = no change).
    let factor: Double
    /// 0...1, how much the observed burn is trusted.
    let weight: Double
    let loggedDays: Int
    let weighIns: Int
    /// Burn implied by intake and the scale, kcal/day. Nil until there are enough weigh-ins.
    let observedBurn: Double?
    /// The strap's average burn over the same logged days, kcal/day.
    let strapBurn: Double

    var isActive: Bool { weight > 0 }
}

// MARK: - Settings

/// The daily calorie target relative to burn, stored on this device.
enum TBEnergyTarget {
    private static let key = "toolbox.energy.deficit"
    private static let fromGoalKey = "toolbox.energy.fromGoal"

    /// Bumped on every change, and read by both settings, so a screen showing the target redraws the
    /// moment it changes anywhere (Coach, the Targets sheet, the weekly review). The settings live in
    /// UserDefaults, which SwiftUI cannot watch, so a Calories screen kept open kept the old target.
    @Observable
    final class Changes {
        fileprivate var count = 0 {
            // The Calories widget shows the target too: republish it (once, after a run of changes).
            didSet { scheduleWidget() }
        }
        @ObservationIgnored private var pending = false

        private func scheduleWidget() {
            guard !pending else { return }
            pending = true
            Task { @MainActor in
                self.pending = false
                await TBCaloriesWidgetPublisher.publishNow(force: false)
            }
        }
    }
    static let changes = Changes()

    /// The calorie target picked by hand. Positive = deficit (lose), negative = surplus (gain).
    static var manualDeficit: Double {
        get {
            _ = changes.count
            return UserDefaults.standard.object(forKey: key) as? Double ?? 550
        }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            changes.count += 1
        }
    }
    /// Whether the target follows the body goal (on unless turned off).
    static var fromGoal: Bool {
        get {
            _ = changes.count
            return UserDefaults.standard.object(forKey: fromGoalKey) as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: fromGoalKey)
            changes.count += 1
        }
    }
    /// The target in use: the body goal's when following it and a plan can be worked out, else the manual one.
    static var deficit: Double {
        if fromGoal, let d = TBBodyStore.shared.goalDeficit { return d }
        return manualDeficit
    }
    /// True when the target in use comes from the body goal.
    static var isFromGoal: Bool { fromGoal && TBBodyStore.shared.goalDeficit != nil }
    struct Option: Identifiable {
        let label: String
        let deficit: Double
        var id: Double { deficit }
    }
    static let options: [Option] = [
        Option(label: "Lose 1 kg / week", deficit: 1_100), Option(label: "Lose 0.75 kg / week", deficit: 825),
        Option(label: "Lose 0.5 kg / week", deficit: 550), Option(label: "Lose 0.25 kg / week", deficit: 275),
        Option(label: "Maintain", deficit: 0),
        Option(label: "Gain 0.25 kg / week", deficit: -275), Option(label: "Gain 0.5 kg / week", deficit: -550),
    ]
    static func label(_ d: Double) -> String {
        options.first { $0.deficit == d }?.label ?? (d >= 0 ? "\(tbFmt0(d)) kcal deficit" : "\(tbFmt0(-d)) kcal surplus")
    }
}

// MARK: - Today's burn still to come

/// What today will still burn: NOOP's day runs from falling asleep to falling asleep, so today's burn
/// stops at tonight's bedtime, and until then you burn at least your resting rate. Activity on top of
/// that is not guessed; it is counted when it happens.
@MainActor
enum TBBurnForecast {
    /// Used when NOOP has no recent sleep to learn a bedtime from: 23:30.
    static let fallbackBedtime = 23 * 60 + 30

    /// Resting kcal an hour from the profile: revised Harris–Benedict, the resting model NOOP's own
    /// calorie estimate uses (and its defaults when the profile is incomplete).
    static func restingPerHour(_ profile: ProfileStore) -> Double {
        let w = profile.weightKg > 0 ? profile.weightKg : 70
        let h = (profile.heightCm > 0 ? profile.heightCm : 170) / 100
        let age = profile.age > 0 ? Double(profile.age) : 30
        let male = 88.362 + 13.397 * w + 479.9 * h - 5.677 * age
        let female = 447.593 + 9.247 * w + 309.8 * h - 4.33 * age
        let bmr: Double
        switch profile.sex.lowercased() {
        case "male": bmr = male
        case "female": bmr = female
        default: bmr = (male + female) / 2
        }
        return max(bmr, 0) / 24
    }

    /// Your usual time of falling asleep, in minutes after midnight: the median over the last two weeks
    /// of main sleeps (3 hours or more).
    static func usualBedtime(_ sleeps: [CachedSleepSession], now: Date = Date()) -> Int {
        let since = Int(now.timeIntervalSince1970) - 14 * 86_400
        let cal = Calendar.current
        // Minutes after noon, so 23:30 and 00:30 sit next to each other.
        let times = sleeps
            .filter { $0.startTs >= since && $0.endTs - $0.startTs >= 3 * 3_600 }
            .map { s -> Int in
                let d = Date(timeIntervalSince1970: TimeInterval(s.startTs))
                let m = cal.component(.hour, from: d) * 60 + cal.component(.minute, from: d)
                return (m - 720 + 1_440) % 1_440
            }
            .sorted()
        guard !times.isEmpty else { return fallbackBedtime }
        return (times[times.count / 2] + 720) % 1_440
    }

    /// Hours from `from` (default `now`) to tonight's usual bedtime (0 once it has passed). Tonight is the
    /// evening of `now`, so an earlier `from` only lengthens the stretch.
    static func hoursToBedtime(_ sleeps: [CachedSleepSession], now: Date = Date(), from: Date? = nil) -> Double {
        let cal = Calendar.current
        // Before 04:00 it is still the evening that started yesterday.
        let evening = cal.component(.hour, from: now) < 4 ? cal.date(byAdding: .day, value: -1, to: now) ?? now : now
        let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: evening) ?? now
        let bed = noon.addingTimeInterval(TimeInterval(((usualBedtime(sleeps, now: now) - 720 + 1_440) % 1_440) * 60))
        return max(bed.timeIntervalSince(min(from ?? now, now)) / 3_600, 0)
    }

    /// Tonight's usual bedtime as a time, for labels ("23:30").
    static func bedtimeText(_ sleeps: [CachedSleepSession], now: Date = Date()) -> String {
        let m = usualBedtime(sleeps, now: now)
        return String(format: "%02d:%02d", m / 60, m % 60)
    }

    /// Resting kcal still to burn before tonight's bedtime. `from` is where the burn figure stops: the last
    /// strap sync, when NOOP's own figure hasn't caught up yet, so the hours since then are counted too.
    static func restLeft(profile: ProfileStore, sleeps: [CachedSleepSession], now: Date = Date(),
                         from: Date? = nil) -> Double {
        restingPerHour(profile) * hoursToBedtime(sleeps, now: now, from: from)
    }

    /// Where NOOP's own burn figure for today stops: the last finished strap sync, no more than 12 hours back
    /// (an older one means today's figure didn't come from it). Nil when there is none to go by.
    static func noopBurnStops(now: Date = Date()) -> Date? {
        guard let ts = AppModel.shared?.live.lastSyncedAt else { return nil }
        let at = Date(timeIntervalSince1970: ts)
        guard at < now, now.timeIntervalSince(at) <= 12 * 3_600 else { return nil }
        return at
    }
}

// MARK: - Data source

/// Reads NOOP's burn and Toolbox's food into energy days.
@MainActor
struct TBEnergyData {
    let repo: Repository
    let profile: ProfileStore
    let food: TBCalorieStore
    let bodyStore: TBBodyStore

    /// The weight-trend correction, from the last 28 completed days.
    func calibration(now: Date = Date()) -> TBCalibration {
        // Holiday days (a day type) are left out: they are not eaten to target or logged carefully.
        let holidays = Set(TBDayTypeStore.shared.assignments.filter { $0.value == .holiday }.keys)
        let window = days(TBCalibration.windowDays + 1, now: now).filter { !$0.isToday && !holidays.contains($0.day) }
        let logged = window.filter { $0.inKcal != nil && $0.source != .none }
        let n = Double(logged.count)
        let avgIn = n > 0 ? logged.reduce(0) { $0 + ($1.inKcal ?? 0) } / n : 0
        let strap = n > 0 ? logged.reduce(0) { $0 + $1.outKcal } / n : 0

        // Weigh-ins in the same window, and the trend through them. The latest must be from the last week.
        let todayNum = TBBodyStore.dayNumber(todayKey(now: now))
        let recent = bodyStore.entries.filter {
            (todayNum - TBCalibration.windowDays...todayNum).contains(TBBodyStore.dayNumber($0.date)) && !holidays.contains($0.date)
        }
        let fresh = recent.last.map { todayNum - TBBodyStore.dayNumber($0.date) <= 7 } ?? false
        let trend = fresh ? TBBodyStore.trendPerWeek(recent) : nil

        let observed = trend.map { TBEnergyMath.observedBurn(avgIn: avgIn, kgPerWeek: $0) }
        let weight = observed == nil ? 0 : TBEnergyMath.calibrationWeight(loggedDays: logged.count, weighIns: recent.count)
        let factor = observed.map { TBEnergyMath.calibrationFactor(observed: $0, strap: strap, weight: weight) } ?? 1
        return TBCalibration(factor: factor, weight: weight, loggedDays: logged.count, weighIns: recent.count,
                             observedBurn: observed, strapBurn: strap)
    }

    /// The burn the calorie target is built on: the day's projected burn, corrected by the weight trend.
    func targetBurn(_ day: TBEnergyDay, calibration: TBCalibration) -> Double {
        day.projectedOutKcal * calibration.factor
    }

    /// NOOP's current day, the same one its Today screen shows (rolls at 04:00 or on waking, not midnight).
    func todayKey(now: Date = Date()) -> String { TBDay.todayKey(repo, now: now) }

    /// The last `count` days, oldest first, ending on NOOP's current day.
    func days(_ count: Int, now: Date = Date()) -> [TBEnergyDay] {
        let todayKey = self.todayKey(now: now)
        guard let base = TBDay.date(todayKey) else { return [] }
        let sources = burnSources
        // Today's target needs the week before the range too, so build 7 extra days and drop them.
        let all = (0..<(count + 7)).reversed().compactMap { back -> TBEnergyDay? in
            Calendar.current.date(byAdding: .day, value: -back, to: base)
                .map { energy(on: $0, todayKey: todayKey, sources: sources, typical: nil) }
        }
        let typical = TBEnergyMath.typical(all)
        // NOOP's own figure only runs to the last strap sync, so its resting burn counts from there; Apple
        // Health's runs to now.
        let noopToday = sources.apple[todayKey] == nil && sources.noop[todayKey] != nil
        let restLeft = TBBurnForecast.restLeft(profile: profile, sleeps: repo.sleeps, now: now,
                                               from: noopToday ? TBBurnForecast.noopBurnStops(now: now) : nil)
        return all.suffix(count).map { d in
            d.isToday ? energy(on: TBDay.date(d.day) ?? base, todayKey: todayKey, sources: sources, typical: typical,
                               restLeft: restLeft) : d
        }
    }

    /// One day's in / out.
    func energy(on date: Date, now: Date = Date()) -> TBEnergyDay {
        let todayKey = self.todayKey(now: now)
        if TBCalorieStore.dayFormat.string(from: date) >= todayKey { return today(now: now) }
        return energy(on: date, todayKey: todayKey, sources: burnSources, typical: nil)
    }

    func today(now: Date = Date()) -> TBEnergyDay { days(1, now: now).last! }

    /// NOOP's calories per day: imported Apple Health active energy, and its own heart-rate estimate.
    private var burnSources: (apple: [String: Double], noop: [String: Double]) {
        var noop: [String: Double] = [:]
        for row in repo.days { if let k = row.activeKcalEst { noop[row.day] = k } }
        return (TBAppleCalories.shared.byDay, noop)
    }

    private func energy(on date: Date, todayKey: String, sources: (apple: [String: Double], noop: [String: Double]),
                        typical: Double?, restLeft: Double? = nil) -> TBEnergyDay {
        let key = TBCalorieStore.dayFormat.string(from: date)
        let logged = food.logs[key] ?? []
        let inKcal = logged.isEmpty ? nil : logged.reduce(0) { $0 + $1.kcal }
        return TBEnergyMath.day(key, inKcal: inKcal, appleKcal: sources.apple[key], noopKcal: sources.noop[key],
                                isToday: key >= todayKey, typicalKcal: typical, restLeft: restLeft)
    }
}

/// Imported Apple Health active energy per day, the first thing NOOP's Calories tile shows. Loaded from
/// the store asynchronously; views call `refresh` and redraw when it lands.
@Observable
final class TBAppleCalories {
    static let shared = TBAppleCalories()
    private(set) var byDay: [String: Double] = [:]

    @MainActor
    func refresh(_ repo: Repository) async {
        var next: [String: Double] = [:]
        for row in await repo.appleDailyRows(days: 120) {
            if let k = row.activeKcal { next[row.day] = max(next[row.day] ?? 0, k) }
        }
        if next != byDay { byDay = next }
    }
}

/// The day the tracker treats as "today": NOOP's own Today day, so food, burn and the Calories tile on
/// Today always describe the same day. Between midnight and 04:00 (before waking) that is still yesterday.
@MainActor
enum TBDay {
    /// `repo` nil = the running app's repository. (Resolved in the body: a default argument can't read
    /// the main-actor `AppModel.shared`.)
    static func todayKey(_ repo: Repository? = nil, now: Date = Date()) -> String {
        (repo ?? AppModel.shared?.repo)?.today?.day ?? Repository.logicalDayKey(now)
    }

    static func todayDate(_ repo: Repository? = nil, now: Date = Date()) -> Date {
        date(todayKey(repo, now: now)) ?? now
    }

    nonisolated static func date(_ key: String) -> Date? { TBCalorieStore.dayFormat.date(from: key) }
}

func tbSigned(_ v: Double) -> String {
    let r = v.rounded()
    return r == 0 ? "0" : (r > 0 ? "+" : "−") + tbFmt0(abs(r))
}

func tbShortDay(_ key: String) -> String {
    guard let d = TBCalorieStore.dayFormat.date(from: key) else { return key }
    return d.formatted(.dateTime.weekday(.abbreviated).day())
}

// MARK: - History (on the Food screen)

/// A month calendar coloured by how each day went, green (on target) to red (well off), with a switch
/// between a calories map and a protein map, and the month's averages under it.
struct TBEnergyHistory: View {
    let data: TBEnergyData
    let deficit: Double
    /// The day open at the top of the screen, outlined in the calendar.
    var selectedDay: String? = nil
    /// Tapping a day opens it above.
    var onSelect: (Date) -> Void

    enum Map: String, CaseIterable { case calories = "Calories", protein = "Protein" }

    @State private var map: Map = .calories

    static let weeks = 26

    var body: some View {
        let todayKey = TBDay.todayKey(data.repo)
        // Today plus every day the heatmap shows (back to the Monday 25 weeks ago), and the 7 before them.
        let days = data.days(Self.weeks * 7 + 7)
        let byKey = Dictionary(days.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        let factor = data.calibration().factor
        let last30 = Array(days.filter { !$0.isToday }.suffix(30))
        let planner = TBDayPlanner(data: data, known: byKey)

        Section {
            Picker("Map", selection: $map) {
                ForEach(Map.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    tbCaps(map == .calories ? "Calories vs target" : "Protein vs goal")
                    Spacer()
                    Text("\(Self.weeks) weeks").font(.caption).foregroundColor(.tbMuted)
                }
                TBDayHeatmap(weeks: Self.weeks, today: todayKey, selected: selectedDay,
                             color: { k in byKey[k].flatMap { score($0, factor: factor, planner: planner) }.map { fill($0) } },
                             onTap: { _, date in onSelect(date) })
                legend
            }
            .padding(.vertical, 4)

            VStack(alignment: .leading, spacing: 10) {
                tbCaps("Last 30 days")
                summary(last30, factor: factor, planner: planner)
            }
            .padding(.vertical, 4)
        } header: { Text("History") }
        .listRowBackground(Color.tbCard)
    }

    /// The base goal is a surplus. Decides which side of a day's target counts as off, for every day alike.
    private var gaining: Bool { deficit < 0 }

    private var legend: some View {
        HStack(spacing: 10) {
            if map == .calories {
                let side = gaining ? "under" : "over"
                TBHeatLegend(color: fill(0), label: "On target")
                TBHeatLegend(color: fill(1), label: "A bit \(side)")
                TBHeatLegend(color: fill(2), label: side.capitalized)
                TBHeatLegend(color: fill(3), label: "Well \(side)")
            } else {
                TBHeatLegend(color: fill(0), label: "Goal hit")
                TBHeatLegend(color: fill(1), label: "Close")
                TBHeatLegend(color: fill(2), label: "Low")
                TBHeatLegend(color: fill(3), label: "Very low")
            }
        }
    }

    /// 0 on target … 3 well off. Nil when there is nothing to judge (no food logged, or no NOOP burn
    /// for the calories map). Today is judged on what is known so far. With day types on, each day is
    /// judged on its own type's target, and a Cheat day is always on target.
    private func score(_ d: TBEnergyDay, factor: Double, planner: TBDayPlanner) -> Int? {
        guard let eaten = d.inKcal else { return nil }
        let plan = planner.day(d.day)
        switch map {
        case .calories:
            guard d.source != .none else { return nil }
            if plan?.isOpen == true { return 0 }
            let burn = d.projectedOutKcal * factor
            let target = plan?.kcalTarget(burn: burn) ?? (burn - deficit)
            // Off = eaten above target when losing / maintaining, below it when gaining. The direction comes
            // from the base goal, not the day: a Training day's surplus inside a cut is still a cut, so eating
            // under it is on target.
            let off = gaining ? target - eaten : eaten - target
            if off <= 0 { return 0 }
            if off <= 150 { return 1 }
            if off <= 400 { return 2 }
            return 3
        case .protein:
            let goal = plan?.protein ?? data.food.proteinGoal
            guard goal > 0 else { return nil }
            let protein = (data.food.logs[d.day] ?? []).reduce(0) { $0 + ($1.protein ?? 0) }
            let frac = protein / goal
            if frac >= 1 { return 0 }
            if frac >= 0.85 { return 1 }
            if frac >= 0.6 { return 2 }
            return 3
        }
    }

    private func fill(_ level: Int?) -> Color {
        switch level {
        case 0: return Color.tbProteinC.opacity(0.85)
        case 1: return Color.tbProteinC.opacity(0.4)
        case 2: return Color.tbFatC.opacity(0.65)
        case 3: return Color.tbLossRed.opacity(0.7)
        default: return Color.tbTrack
        }
    }

    // ── Last 30 days ──

    private func summary(_ days: [TBEnergyDay], factor: Double, planner: TBDayPlanner) -> some View {
        let logged = days.filter { $0.inKcal != nil }
        let judged = logged.filter { $0.source != .none }
        let n = max(Double(judged.count), 1)
        let onTarget = judged.filter { score($0, factor: factor, planner: planner) == 0 }.count
        let avgIn = judged.reduce(0) { $0 + ($1.inKcal ?? 0) } / n
        let avgOut = judged.reduce(0) { $0 + $1.outKcal } / n
        let entries = logged.map { data.food.logs[$0.day] ?? [] }
        let m = max(Double(logged.count), 1)
        let avgP = entries.reduce(0) { $0 + $1.reduce(0) { $0 + ($1.protein ?? 0) } } / m
        let avgC = entries.reduce(0) { $0 + $1.reduce(0) { $0 + ($1.carbs ?? 0) } } / m
        let avgF = entries.reduce(0) { $0 + $1.reduce(0) { $0 + ($1.fat ?? 0) } } / m
        let goals = logged.map { planner.day($0.day)?.protein ?? data.food.proteinGoal }
        let proteinHits = zip(entries, goals).filter { e, g in e.reduce(0) { $0 + ($1.protein ?? 0) } >= g }.count
        let avgGoal = goals.isEmpty ? data.food.proteinGoal : goals.reduce(0, +) / Double(goals.count)
        let calib = data.calibration()
        let predicted = (avgIn - avgOut) * 7 / TBEnergyMath.kcalPerKg
        let actual = TBBodyStore.trendPerWeek(data.bodyStore.entries)

        return VStack(alignment: .leading, spacing: 12) {
            if logged.isEmpty {
                Text("Nothing logged in the last 30 days.").font(.footnote).foregroundColor(.tbMuted)
            } else if map == .calories {
                HStack(alignment: .top) {
                    TBStat(label: "On target", value: "\(onTarget)/\(judged.count)", sub: "days", color: .tbProteinC, size: 20)
                    TBStat(label: "Avg in", value: tbFmt0(avgIn), sub: "kcal/day", size: 20)
                    TBStat(label: "Avg net", value: judged.isEmpty ? "—" : tbSigned(avgIn - avgOut), sub: "kcal/day", size: 20)
                }
                HStack(alignment: .top) {
                    TBStat(label: "Expected", value: judged.isEmpty ? "—" : String(format: "%+.2f", predicted),
                           sub: "kg/week from net", size: 20)
                    TBStat(label: "Actual", value: actual.map { String(format: "%+.2f", $0) } ?? "—",
                           sub: actual == nil ? "needs 6+ weigh-ins" : "kg/week, scale", size: 20)
                    TBStat(label: "Real burn", value: calib.observedBurn.map(tbFmt0) ?? "—",
                           sub: calib.observedBurn == nil ? "needs weigh-ins" : "kcal/day, 4 wk", size: 20)
                }
            } else {
                HStack(alignment: .top) {
                    TBStat(label: "Goal hit", value: "\(proteinHits)/\(logged.count)", sub: "days", color: .tbProteinC, size: 20)
                    TBStat(label: "Avg protein", value: "\(tbFmt0(avgP)) g", sub: "\(planner.isOn ? "avg goal" : "goal") \(tbFmt0(avgGoal)) g", size: 20)
                }
                HStack(alignment: .top) {
                    TBStat(label: "Avg carbs", value: "\(tbFmt0(avgC)) g", sub: "per day", color: .tbCarbsC, size: 20)
                    TBStat(label: "Avg fat", value: "\(tbFmt0(avgF)) g", sub: "per day", color: .tbFatC, size: 20)
                }
            }
        }
    }

}

// MARK: - Today tile

/// Full-width Calories tile (Today and the Toolbox hub): in, out, protein, and how much is left to eat.
/// Opens the Calories screen on the Toolbox tab.
struct TBEnergyTile: View {
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    var surfaceOpacity: Double = 1
    @State private var food = TBCalorieStore.shared
    @State private var bodyStore = TBBodyStore.shared

    var body: some View {
        let data = TBEnergyData(repo: repo, profile: profile, food: food, bodyStore: bodyStore)
        let t = data.today()
        let burn = data.targetBurn(t, calibration: data.calibration())
        // With day types on, today's own target and protein, and its letter on the card.
        let planned = TBDayPlanner(data: data).day(t.day)
        let deficit = planned?.displayDeficit(burn: burn) ?? TBEnergyTarget.deficit
        let left = TBEnergyMath.remaining(burn: burn, eaten: t.inKcal ?? 0, deficit: deficit)
        let protein = food.entries(TBDay.todayDate(repo)).reduce(0) { $0 + ($1.protein ?? 0) }
        let known = t.projectedOutKcal > 0
        let balance = CaloriesBalance(
            inKcal: t.inKcal ?? 0, outKcal: t.source == .none ? nil : t.outKcal,
            burnKcal: known ? burn : nil,
            deficit: deficit, proteinG: protein, proteinGoalG: planned?.protein ?? food.proteinGoal,
            dayLetter: planned?.type.letter, dayTint: planned?.type.color,
            fastingHours: planned?.isFast == true ? TBFasting.hours() : nil)
        // Calories opens on the Toolbox tab, wherever the card is (Today or the Toolbox hub).
        Button { TBToolboxRouter.shared.open(.food) } label: {
            CaloriesCardContent(balance: balance, ringSize: 96)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(NoopPanelSurface(cornerRadius: 18, surfaceOpacity: surfaceOpacity))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: "\(t.day)|\(t.inKcal ?? 0)|\(Int(t.outKcal))|\(Int(left))|\(Int(protein))|\(repo.days.count)|\(planned?.type.rawValue ?? "")") {
            await TBAppleCalories.shared.refresh(repo)
            TBCaloriesWidgetPublisher.publish(data)
        }
        .accessibilityLabel("Calories: \(tbFmt0(t.inKcal ?? 0)) in, \(tbFmt0(t.outKcal)) out, \(tbFmt0(protein)) grams protein, \(tbFmt0(abs(left))) \(left >= 0 ? "left to eat" : "over")")
    }

}
