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
    /// The burn the day's target is built on. Past days: `outKcal`. Today: the larger of `outKcal` and
    /// your recent average NOOP calories, since today's figure is still accumulating.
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
    static func day(_ key: String, inKcal: Double?, appleKcal: Double?, noopKcal: Double?,
                    isToday: Bool, typicalKcal: Double?) -> TBEnergyDay {
        let out: Double, source: TBBurnSource
        if let a = appleKcal { out = a; source = .appleHealth }
        else if let n = noopKcal { out = n; source = .noop }
        else { out = 0; source = .none }
        let projected = isToday ? max(out, typicalKcal ?? out) : out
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
    /// Positive = deficit (lose), negative = surplus (gain).
    static var deficit: Double {
        get { UserDefaults.standard.object(forKey: key) as? Double ?? 550 }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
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
        let window = days(TBCalibration.windowDays + 1, now: now).filter { !$0.isToday }
        let logged = window.filter { $0.inKcal != nil && $0.source != .none }
        let n = Double(logged.count)
        let avgIn = n > 0 ? logged.reduce(0) { $0 + ($1.inKcal ?? 0) } / n : 0
        let strap = n > 0 ? logged.reduce(0) { $0 + $1.outKcal } / n : 0

        // Weigh-ins in the same window, and the trend through them. The latest must be from the last week.
        let todayNum = TBBodyStore.dayNumber(todayKey(now: now))
        let recent = bodyStore.entries.filter { (todayNum - TBCalibration.windowDays...todayNum).contains(TBBodyStore.dayNumber($0.date)) }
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
        return all.suffix(count).map { d in
            d.isToday ? energy(on: TBDay.date(d.day) ?? base, todayKey: todayKey, sources: sources, typical: typical) : d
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
                        typical: Double?) -> TBEnergyDay {
        let key = TBCalorieStore.dayFormat.string(from: date)
        let logged = food.logs[key] ?? []
        let inKcal = logged.isEmpty ? nil : logged.reduce(0) { $0 + $1.kcal }
        return TBEnergyMath.day(key, inKcal: inKcal, appleKcal: sources.apple[key], noopKcal: sources.noop[key],
                                isToday: key >= todayKey, typicalKcal: typical)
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
    /// Months back from the current one.
    @State private var monthOffset = 0

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2  // Monday
        return c
    }

    var body: some View {
        let todayDate = TBDay.todayDate(data.repo)
        let monthStart = cal.date(byAdding: .month, value: -monthOffset,
                                  to: cal.date(from: cal.dateComponents([.year, .month], from: todayDate)) ?? todayDate) ?? todayDate
        let span = (cal.dateComponents([.day], from: monthStart, to: todayDate).day ?? 0) + 1
        let monthKey = String(TBCalorieStore.dayFormat.string(from: monthStart).prefix(7))
        let monthDays = data.days(max(span, 1)).filter { $0.day.hasPrefix(monthKey) }
        let byKey = Dictionary(monthDays.map { ($0.day, $0) }, uniquingKeysWith: { a, _ in a })
        let factor = data.calibration().factor

        Section {
            Picker("Map", selection: $map) {
                ForEach(Map.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)

            VStack(spacing: 10) {
                monthHeader(monthStart)
                weekdayRow
                grid(monthStart: monthStart, byKey: byKey, factor: factor)
                legend
            }
            .padding(.vertical, 4)

            summary(monthDays.filter { !$0.isToday }, factor: factor)
        } header: { Text("History") } footer: { footnote }
        .listRowBackground(Color.tbCard)
    }

    // ── Calendar ──

    private func monthHeader(_ monthStart: Date) -> some View {
        HStack {
            Button { monthOffset += 1 } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless)
            Spacer()
            Text(monthStart.formatted(.dateTime.month(.wide).year())).font(.headline)
            Spacer()
            Button { monthOffset -= 1 } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
                .disabled(monthOffset == 0)
        }
    }

    private var weekdayRow: some View {
        let symbols = cal.shortWeekdaySymbols
        let ordered = Array(symbols[1...]) + [symbols[0]]  // Mon … Sun
        return HStack(spacing: 6) {
            ForEach(ordered, id: \.self) { Text($0).font(.caption).foregroundColor(.tbMuted).frame(maxWidth: .infinity) }
        }
    }

    private func grid(monthStart: Date, byKey: [String: TBEnergyDay], factor: Double) -> some View {
        let daysInMonth = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let lead = (cal.component(.weekday, from: monthStart) + 5) % 7  // blanks before day 1 (Mon = 0)
        let cells: [Date?] = Array(repeating: nil, count: lead)
            + (0..<daysInMonth).map { cal.date(byAdding: .day, value: $0, to: monthStart) }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 7), spacing: 6) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                if let date { cell(date, byKey: byKey, factor: factor) } else { Color.clear.frame(height: 40) }
            }
        }
    }

    private func cell(_ date: Date, byKey: [String: TBEnergyDay], factor: Double) -> some View {
        let key = TBCalorieStore.dayFormat.string(from: date)
        let d = byKey[key]
        let future = d == nil
        let level = d.flatMap { score($0, factor: factor) }
        let isToday = d?.isToday ?? false
        let number = cal.component(.day, from: date)
        return Button { if !future { onSelect(date) } } label: {
            Text(isToday ? "T" : "\(number)")
                .font(.subheadline.weight(isToday ? .bold : .medium)).monospacedDigit()
                .foregroundColor(future ? Color.tbMuted.opacity(0.5) : (level == nil ? Color.tbMuted : Color.tbText))
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(RoundedRectangle(cornerRadius: 10).fill(future ? Color.clear : fill(level)))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(isToday ? Color.tbGold : (key == selectedDay ? Color.tbText.opacity(0.6) : Color.clear),
                                      lineWidth: isToday || key == selectedDay ? 2 : 0)
                )
        }
        .buttonStyle(.plain)
        .disabled(future)
        .accessibilityLabel(accessibility(date, d, level))
    }

    private var legend: some View {
        HStack(spacing: 6) {
            Text(map == .calories ? "On target" : "Goal hit").font(.caption2).foregroundColor(.tbMuted)
            ForEach(0..<4, id: \.self) { level in
                RoundedRectangle(cornerRadius: 3).fill(fill(level)).frame(width: 16, height: 10)
            }
            Text(map == .calories ? "Well over" : "Low").font(.caption2).foregroundColor(.tbMuted)
            Spacer()
            RoundedRectangle(cornerRadius: 3).fill(fill(nil)).frame(width: 16, height: 10)
            Text("Not logged").font(.caption2).foregroundColor(.tbMuted)
        }
    }

    /// 0 on target … 3 well off. Nil when there is nothing to judge (no food logged, or no NOOP burn
    /// for the calories map). Today is judged on what is known so far.
    private func score(_ d: TBEnergyDay, factor: Double) -> Int? {
        guard let eaten = d.inKcal else { return nil }
        switch map {
        case .calories:
            guard d.source != .none else { return nil }
            let target = d.projectedOutKcal * factor - deficit
            // Off = eaten above target when losing / maintaining, below it when gaining.
            let off = deficit >= 0 ? eaten - target : target - eaten
            if off <= 0 { return 0 }
            if off <= 150 { return 1 }
            if off <= 400 { return 2 }
            return 3
        case .protein:
            let goal = data.food.proteinGoal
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
        default: return Color.tbCardAlt
        }
    }

    private func accessibility(_ date: Date, _ d: TBEnergyDay?, _ level: Int?) -> String {
        let day = date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        guard let level else { return "\(day), not logged" }
        let words = map == .calories ? ["on target", "slightly over", "over", "well over"]
                                     : ["protein goal hit", "protein just under", "protein low", "protein very low"]
        return "\(day), \(words[level])"
    }

    // ── Month summary ──

    private func summary(_ days: [TBEnergyDay], factor: Double) -> some View {
        let logged = days.filter { $0.inKcal != nil }
        let judged = logged.filter { $0.source != .none }
        let n = max(Double(judged.count), 1)
        let onTarget = judged.filter { score($0, factor: factor) == 0 }.count
        let avgIn = judged.reduce(0) { $0 + ($1.inKcal ?? 0) } / n
        let avgOut = judged.reduce(0) { $0 + $1.outKcal } / n
        let entries = logged.map { data.food.logs[$0.day] ?? [] }
        let m = max(Double(logged.count), 1)
        let avgP = entries.reduce(0) { $0 + $1.reduce(0) { $0 + ($1.protein ?? 0) } } / m
        let avgC = entries.reduce(0) { $0 + $1.reduce(0) { $0 + ($1.carbs ?? 0) } } / m
        let avgF = entries.reduce(0) { $0 + $1.reduce(0) { $0 + ($1.fat ?? 0) } } / m
        let proteinHits = entries.filter { $0.reduce(0) { $0 + ($1.protein ?? 0) } >= data.food.proteinGoal }.count
        let calib = data.calibration()
        let predicted = (avgIn - avgOut) * 7 / TBEnergyMath.kcalPerKg
        let actual = TBBodyStore.trendPerWeek(data.bodyStore.entries)

        return VStack(alignment: .leading, spacing: 12) {
            if logged.isEmpty {
                Text("Nothing logged this month yet.").font(.footnote).foregroundColor(.tbMuted)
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
                    TBStat(label: "Avg protein", value: "\(tbFmt0(avgP)) g", sub: "goal \(tbFmt0(data.food.proteinGoal)) g", size: 20)
                }
                HStack(alignment: .top) {
                    TBStat(label: "Avg carbs", value: "\(tbFmt0(avgC)) g", sub: "per day", color: .tbCarbsC, size: 20)
                    TBStat(label: "Avg fat", value: "\(tbFmt0(avgF)) g", sub: "per day", color: .tbFatC, size: 20)
                }
            }
        }
    }

    private var footnote: some View {
        Text(map == .calories
             ? "Green: ate at or under that day's target (NOOP's burn for the day minus your deficit). Amber to red: over it by up to 150, 400, or more kcal. Grey: no food logged, or no NOOP burn that day. Out is NOOP's own Calories figure, the same as the Today tile. Tap a day to open it."
             : "Green: protein goal hit. Lighter green: 85%+. Amber: 60%+. Red: under 60%. Grey: no food logged. Tap a day to open it.")
    }
}

// MARK: - Today tile

/// Full-width Today tile: in, out, protein, and how much is left to eat. Opens the Food screen.
struct TBEnergyTile: View {
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    var surfaceOpacity: Double = 1
    @State private var food = TBCalorieStore.shared
    @State private var bodyStore = TBBodyStore.shared

    var body: some View {
        let data = TBEnergyData(repo: repo, profile: profile, food: food, bodyStore: bodyStore)
        let t = data.today()
        let left = TBEnergyMath.remaining(burn: data.targetBurn(t, calibration: data.calibration()),
                                          eaten: t.inKcal ?? 0, deficit: TBEnergyTarget.deficit)
        let protein = food.entries(TBDay.todayDate(repo)).reduce(0) { $0 + ($1.protein ?? 0) }
        NavigationLink {
            TBToolboxScreenHost(screen: .food)
                .background(StrandPalette.surfaceBase.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            HStack(spacing: 14) {
                figure("In", tbFmt0(t.inKcal ?? 0), .tbGold)
                figure("Out", t.source == .none ? "—" : tbFmt0(t.outKcal), .tbMuted)
                figure("Protein", "\(tbFmt0(protein))g", .tbProteinC)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(left >= 0 ? "Left to eat" : "Over by").font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                    Text(tbFmt0(abs(left))).font(StrandFont.number(20))
                        .foregroundStyle(left >= 0 ? StrandPalette.textPrimary : StrandPalette.statusCritical)
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(NoopPanelSurface(cornerRadius: 18, surfaceOpacity: surfaceOpacity))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .task(id: "\(t.day)|\(t.inKcal ?? 0)|\(Int(t.outKcal))|\(Int(left))|\(Int(protein))|\(repo.days.count)") {
            await TBAppleCalories.shared.refresh(repo)
            TBCaloriesWidgetPublisher.publish(data)
        }
        .accessibilityLabel("Calories: \(tbFmt0(t.inKcal ?? 0)) in, \(tbFmt0(t.outKcal)) out, \(tbFmt0(protein)) grams protein, \(tbFmt0(abs(left))) \(left >= 0 ? "left to eat" : "over")")
    }

    private func figure(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(label).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            Text(value).font(StrandFont.number(18)).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}
