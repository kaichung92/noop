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

/// The last 7 / 14 / 30 days: in vs out or macros, averages, expected vs actual weight change, day rows.
struct TBEnergyHistory: View {
    let data: TBEnergyData
    let deficit: Double
    /// Tapping a day row opens that day above.
    var onSelect: (Date) -> Void

    @State private var range = 14
    @State private var showMacros = false

    private struct MacroDay: Identifiable {
        let day: String
        let protein: Double, carbs: Double, fat: Double
        var id: String { day }
    }

    var body: some View {
        let days = data.days(range)
        let macros = macroDays(days)
        Section {
            Picker("Range", selection: $range) {
                Text("7 days").tag(7); Text("14 days").tag(14); Text("30 days").tag(30)
            }
            .pickerStyle(.segmented)
            Picker("Chart", selection: $showMacros) {
                Text("Calories").tag(false); Text("Protein / carbs / fat").tag(true)
            }
            .pickerStyle(.segmented)
            if showMacros { macroChart(macros) } else { energyChart(days) }
            averages(days, macros)
        } header: { Text("History") }
        .listRowBackground(Color.tbCard)

        Section {
            ForEach(days.reversed()) { d in
                Button { if let date = TBCalorieStore.dayFormat.date(from: d.day) { onSelect(date) } } label: { row(d) }
                    .buttonStyle(.plain)
            }
        } header: { Text("Days") } footer: { footnote }
        .listRowBackground(Color.tbCard)
    }

    private func macroDays(_ days: [TBEnergyDay]) -> [MacroDay] {
        days.compactMap { d in
            guard let e = data.food.logs[d.day], !e.isEmpty else { return nil }
            return MacroDay(day: d.day,
                            protein: e.reduce(0) { $0 + ($1.protein ?? 0) },
                            carbs: e.reduce(0) { $0 + ($1.carbs ?? 0) },
                            fat: e.reduce(0) { $0 + ($1.fat ?? 0) })
        }
    }

    private func energyChart(_ days: [TBEnergyDay]) -> some View {
        Chart {
            ForEach(days) { d in
                if let i = d.inKcal {
                    BarMark(x: .value("Day", tbShortDay(d.day)), y: .value("kcal", i))
                        .foregroundStyle(by: .value("Series", "In"))
                        .position(by: .value("Series", "In"))
                }
                if d.source != .none {
                    BarMark(x: .value("Day", tbShortDay(d.day)), y: .value("kcal", d.outKcal))
                        .foregroundStyle(by: .value("Series", "Out"))
                        .position(by: .value("Series", "Out"))
                }
            }
        }
        .chartForegroundStyleScale(["In": Color.tbGold, "Out": Color.tbMuted])
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 7)) { _ in AxisValueLabel().font(.caption2) } }
        .frame(height: 180)
    }

    private func macroChart(_ macros: [MacroDay]) -> some View {
        Chart {
            ForEach(macros) { m in
                BarMark(x: .value("Day", tbShortDay(m.day)), y: .value("g", m.protein))
                    .foregroundStyle(by: .value("Macro", "Protein"))
                BarMark(x: .value("Day", tbShortDay(m.day)), y: .value("g", m.carbs))
                    .foregroundStyle(by: .value("Macro", "Carbs"))
                BarMark(x: .value("Day", tbShortDay(m.day)), y: .value("g", m.fat))
                    .foregroundStyle(by: .value("Macro", "Fat"))
            }
            RuleMark(y: .value("Protein goal", data.food.proteinGoal))
                .foregroundStyle(Color.tbProteinC.opacity(0.6))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
        .chartForegroundStyleScale(["Protein": Color.tbProteinC, "Carbs": Color.tbCarbsC, "Fat": Color.tbFatC])
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 7)) { _ in AxisValueLabel().font(.caption2) } }
        .frame(height: 180)
        .overlay {
            if macros.isEmpty { Text("No food logged in this range.").font(.footnote).foregroundColor(.tbMuted) }
        }
    }

    private func averages(_ days: [TBEnergyDay], _ macros: [MacroDay]) -> some View {
        // Completed days with food logged; today is still in progress.
        let logged = days.filter { !$0.isToday && $0.inKcal != nil && $0.source != .none }
        let keys = Set(logged.map(\.day))
        let done = macros.filter { keys.contains($0.day) }
        let n = max(Double(logged.count), 1)
        let avgIn = logged.reduce(0) { $0 + ($1.inKcal ?? 0) } / n
        let avgOut = logged.reduce(0) { $0 + $1.outKcal } / n
        let avgNet = avgIn - avgOut
        let avgP = done.reduce(0) { $0 + $1.protein } / n
        let avgC = done.reduce(0) { $0 + $1.carbs } / n
        let avgF = done.reduce(0) { $0 + $1.fat } / n
        let proteinDays = done.filter { $0.protein >= data.food.proteinGoal }.count
        let predicted = avgNet * 7 / TBEnergyMath.kcalPerKg
        let actual = TBBodyStore.trendPerWeek(data.bodyStore.entries)
        let cal = data.calibration()
        let gapKcal: Double = actual.map { abs($0 - predicted) * TBEnergyMath.kcalPerKg / 7 } ?? 0
        let basis = "Averages over \(logged.count) logged day\(logged.count == 1 ? "" : "s"), not counting today."
        let gapText = actual == nil ? "" : " If expected and actual keep disagreeing, logging or the burn estimate is off by about \(tbFmt0(gapKcal)) kcal/day."
        return VStack(alignment: .leading, spacing: 10) {
            if logged.isEmpty {
                Text("Log food on a few days to see your averages.").font(.footnote).foregroundColor(.tbMuted)
            } else {
                HStack(alignment: .top) {
                    TBStat(label: "Avg in", value: tbFmt0(avgIn), sub: "kcal/day", size: 20)
                    TBStat(label: "Avg out", value: tbFmt0(avgOut), sub: "kcal/day", size: 20)
                    TBStat(label: "Avg net", value: tbSigned(avgNet), sub: "kcal/day",
                           color: abs(avgNet + deficit) <= 150 ? .tbProteinC : .tbText, size: 20)
                }
                HStack(alignment: .top) {
                    TBStat(label: "Protein", value: "\(tbFmt0(avgP)) g", sub: "goal hit \(proteinDays)/\(logged.count)",
                           color: .tbProteinC, size: 20)
                    TBStat(label: "Carbs", value: "\(tbFmt0(avgC)) g", sub: "per day", color: .tbCarbsC, size: 20)
                    TBStat(label: "Fat", value: "\(tbFmt0(avgF)) g", sub: "per day", color: .tbFatC, size: 20)
                }
                HStack(alignment: .top) {
                    TBStat(label: "Expected", value: String(format: "%+.2f", predicted), sub: "kg/week from net", size: 20)
                    TBStat(label: "Actual", value: actual.map { String(format: "%+.2f", $0) } ?? "—",
                           sub: actual == nil ? "needs 6+ weigh-ins" : "kg/week from scale", size: 20)
                    TBStat(label: "Real burn", value: cal.observedBurn.map(tbFmt0) ?? "—",
                           sub: cal.observedBurn == nil ? "needs weigh-ins" : "kcal/day, last 4 wk", size: 20)
                }
                Text(basis + gapText).font(.caption).foregroundColor(.tbMuted)
            }
        }
    }

    private func row(_ d: TBEnergyDay) -> some View {
        let entries = data.food.logs[d.day] ?? []
        let protein = entries.reduce(0) { $0 + ($1.protein ?? 0) }
        let net: Double? = d.source == .none ? nil : (d.isToday ? d.inKcal.map { $0 - d.outKcal } : d.net)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(d.isToday ? "Today" : tbShortDay(d.day)).font(.subheadline.weight(.semibold))
                Text("In \(d.inKcal.map(tbFmt0) ?? "—") · Out \(d.source == .none ? "—" : tbFmt0(d.outKcal))\(d.isToday && d.source != .none ? " so far" : "")\(entries.isEmpty ? "" : " · P \(tbFmt0(protein)) g")")
                    .font(.caption).foregroundColor(.tbMuted)
            }
            Spacer()
            if let net {
                Text(tbSigned(net)).font(.body.monospacedDigit().weight(.semibold))
                    // Within 150 kcal of the target net counts as on target.
                    .foregroundColor(abs(net + deficit) <= 150 ? .tbProteinC : .tbText)
            } else {
                Text("not logged").font(.caption).foregroundColor(.tbMuted)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundColor(.tbMuted)
        }
        .contentShape(Rectangle())
    }

    private var footnote: some View {
        Text("Out is NOOP's own Calories figure, the same number as the Calories tile on Today: Apple Health active energy if you import it, else NOOP's heart-rate estimate from the strap. Nothing is added or estimated on top. Today's target uses your average NOOP calories over the last 7 days until today's figure passes it.")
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
