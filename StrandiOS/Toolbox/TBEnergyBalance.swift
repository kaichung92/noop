import SwiftUI
import Charts
import StrandDesign
import WhoopStore

// MARK: - Math

/// Where a day's "out" figure came from.
enum TBBurnSource {
    /// The strap's whole-day heart-rate estimate.
    case strap
    /// The strap's estimate was below resting metabolism (strap off part of the day), so resting was used.
    case restingFloor
    /// No strap data that day: resting metabolism only.
    case restingOnly
}

/// One day of calories in vs out.
struct TBEnergyDay: Identifiable {
    let day: String
    /// Food logged in Toolbox, nil when nothing was logged.
    let inKcal: Double?
    /// Burn so far (today) or for the whole day (past days).
    let outKcal: Double
    /// Today only: burn so far plus resting burn until midnight. Equals `outKcal` for past days.
    let projectedOutKcal: Double
    let source: TBBurnSource
    let isToday: Bool

    var id: String { day }
    /// In minus projected out. Negative = deficit. Nil when no food was logged.
    var net: Double? { inKcal.map { $0 - projectedOutKcal } }
}

enum TBEnergyMath {
    /// kcal in one kg of body weight change (the usual 7,700 kcal/kg rule of thumb).
    static let kcalPerKg = 7_700.0

    /// Resting metabolism per day: revised Harris–Benedict, the same equation NOOP's calorie model uses.
    static func bmr(weightKg: Double, heightCm: Double, age: Double, sex: String) -> Double {
        let h = heightCm / 100
        let v: Double
        switch sex.lowercased() {
        case "male":   v = 88.362 + 13.397 * weightKg + 479.9 * h - 5.677 * age
        case "female": v = 447.593 + 9.247 * weightKg + 309.8 * h - 4.33 * age
        default:       v = 267.9775 + 11.322 * weightKg + 394.85 * h - 5.0035 * age
        }
        return max(0, v)
    }

    /// Fraction of `now`'s local day already gone, 0...1.
    static func elapsedFraction(_ now: Date, calendar: Calendar = .current) -> Double {
        let start = calendar.startOfDay(for: now)
        return min(max(now.timeIntervalSince(start) / 86_400, 0), 1)
    }

    /// Builds one day. `strapKcal` is NOOP's stored whole-day estimate for that day.
    static func day(_ key: String, inKcal: Double?, strapKcal: Double?, bmr: Double,
                    isToday: Bool, elapsed: Double) -> TBEnergyDay {
        let restingSoFar = bmr * (isToday ? elapsed : 1)
        let out: Double, source: TBBurnSource
        if let s = strapKcal, s > 0 {
            if s >= restingSoFar { out = s; source = .strap } else { out = restingSoFar; source = .restingFloor }
        } else {
            out = restingSoFar; source = .restingOnly
        }
        let projected = isToday ? out + bmr * (1 - elapsed) : out
        return TBEnergyDay(day: key, inKcal: inKcal, outKcal: out, projectedOutKcal: projected,
                           source: source, isToday: isToday)
    }

    /// How much more to eat today to land on `deficit` (positive = deficit target). Negative = over.
    static func remaining(_ today: TBEnergyDay, deficit: Double) -> Double {
        today.projectedOutKcal - deficit - (today.inKcal ?? 0)
    }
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

    /// Latest 7-day average weigh-in, else the profile weight.
    var weightKg: Double {
        (TBBodyStore.rollingAverage(bodyStore.entries) { $0.weight }.last ?? nil) ?? profile.weightKg
    }

    var bmr: Double {
        TBEnergyMath.bmr(weightKg: weightKg, heightCm: profile.heightCm, age: Double(profile.age), sex: profile.sex)
    }

    /// The last `count` days, oldest first, ending today.
    func days(_ count: Int, now: Date = Date()) -> [TBEnergyDay] {
        let cal = Calendar.current
        let strap = Dictionary(repo.days.map { ($0.day, $0.activeKcalEst) }, uniquingKeysWith: { a, b in a ?? b })
        let bmr = self.bmr, elapsed = TBEnergyMath.elapsedFraction(now)
        return (0..<count).reversed().compactMap { back in
            guard let date = cal.date(byAdding: .day, value: -back, to: now) else { return nil }
            let key = TBCalorieStore.dayFormat.string(from: date)
            let logged = food.logs[key] ?? []
            let inKcal = logged.isEmpty ? nil : logged.reduce(0) { $0 + $1.kcal }
            return TBEnergyMath.day(key, inKcal: inKcal, strapKcal: strap[key] ?? nil, bmr: bmr,
                                    isToday: back == 0, elapsed: elapsed)
        }
    }

    func today(now: Date = Date()) -> TBEnergyDay { days(1, now: now)[0] }
}

private func tbSigned(_ v: Double) -> String {
    let r = v.rounded()
    return r == 0 ? "0" : (r > 0 ? "+" : "−") + tbFmt0(abs(r))
}

private func tbShortDay(_ key: String) -> String {
    guard let d = TBCalorieStore.dayFormat.date(from: key) else { return key }
    return d.formatted(.dateTime.weekday(.abbreviated).day())
}

// MARK: - Screen

/// Calories in (food logged in Toolbox) vs calories out (NOOP's heart-rate burn estimate).
struct TBEnergyView: View {
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    @State private var food = TBCalorieStore.shared
    @State private var bodyStore = TBBodyStore.shared
    @State private var deficit = TBEnergyTarget.deficit
    @State private var range = 14

    private var data: TBEnergyData { TBEnergyData(repo: repo, profile: profile, food: food, bodyStore: bodyStore) }

    var body: some View {
        let days = data.days(range)
        let today = days.last ?? data.today()
        List {
            Section { todayCard(today) }
                .listRowBackground(Color.tbCard)

            Section {
                NavigationLink {
                    TBToolboxScreenHost(screen: .food).background(Color.tbBg.ignoresSafeArea())
                } label: {
                    Label("Log food", systemImage: "plus.circle.fill").font(.headline).foregroundColor(.tbGold)
                }
                Picker("Target", selection: $deficit) {
                    ForEach(TBEnergyTarget.options) { Text($0.label).tag($0.deficit) }
                }
                .onChange(of: deficit) { _, v in TBEnergyTarget.deficit = v }
            }
            .listRowBackground(Color.tbCard)

            Section {
                Picker("Range", selection: $range) {
                    Text("7 days").tag(7); Text("14 days").tag(14); Text("30 days").tag(30)
                }
                .pickerStyle(.segmented)
                chart(days)
                averages(days)
            } header: { Text("In vs out") }
            .listRowBackground(Color.tbCard)

            Section {
                ForEach(days.reversed()) { row($0) }
            } header: { Text("Days") } footer: { footnote }
            .listRowBackground(Color.tbCard)
        }
        .scrollContentBackground(.hidden)
        .background(Color.tbBg)
        .navigationTitle("Calories in / out")
    }

    // ── Today ──

    private func todayCard(_ t: TBEnergyDay) -> some View {
        let left = TBEnergyMath.remaining(t, deficit: deficit)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                TBStat(label: "In", value: tbFmt0(t.inKcal ?? 0), sub: "kcal eaten", color: .tbProteinC)
                TBStat(label: "Out", value: tbFmt0(t.outKcal), sub: "burned so far", color: .tbFatC)
                TBStat(label: "Net", value: t.inKcal.map { tbSigned($0 - t.outKcal) } ?? "—", sub: "so far")
            }
            // Eaten vs projected burn for the whole day.
            let maxV = max(t.projectedOutKcal, t.inKcal ?? 0, 1)
            VStack(alignment: .leading, spacing: 4) {
                TBBar(segments: [((t.inKcal ?? 0) / maxV, .tbProteinC)])
                TBBar(segments: [(t.outKcal / maxV, .tbFatC),
                                 ((t.projectedOutKcal - t.outKcal) / maxV, Color.tbFatC.opacity(0.35))])
                Text("Projected burn by midnight: \(tbFmt0(t.projectedOutKcal)) kcal")
                    .font(.caption).foregroundColor(.tbMuted)
            }
            Divider().overlay(Color.tbStroke)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(left >= 0 ? "Eat up to" : "Over target by").font(.subheadline).foregroundColor(.tbMuted)
                    Text("\(tbFmt0(abs(left))) kcal").font(.title2.bold())
                        .foregroundColor(left >= 0 ? .tbText : .tbLossRed)
                }
                Spacer()
                Text(TBEnergyTarget.label(deficit)).font(.caption).foregroundColor(.tbMuted)
                    .multilineTextAlignment(.trailing)
            }
        }
        .padding(.vertical, 4)
    }

    // ── History ──

    private func chart(_ days: [TBEnergyDay]) -> some View {
        Chart {
            ForEach(days) { d in
                if let i = d.inKcal {
                    BarMark(x: .value("Day", tbShortDay(d.day)), y: .value("kcal", i))
                        .foregroundStyle(by: .value("Series", "In"))
                        .position(by: .value("Series", "In"))
                }
                BarMark(x: .value("Day", tbShortDay(d.day)), y: .value("kcal", d.projectedOutKcal))
                    .foregroundStyle(by: .value("Series", "Out"))
                    .position(by: .value("Series", "Out"))
            }
        }
        .chartForegroundStyleScale(["In": Color.tbProteinC, "Out": Color.tbFatC])
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: min(days.count, 7))) { _ in
                AxisValueLabel().font(.caption2)
            }
        }
        .frame(height: 180)
    }

    private func averages(_ days: [TBEnergyDay]) -> some View {
        // Completed days with food logged; today is still in progress.
        let logged = days.filter { !$0.isToday && $0.inKcal != nil }
        let n = Double(logged.count)
        let avgIn = logged.reduce(0) { $0 + ($1.inKcal ?? 0) } / max(n, 1)
        let avgOut = logged.reduce(0) { $0 + $1.outKcal } / max(n, 1)
        let avgNet = avgIn - avgOut
        let predicted = avgNet * 7 / TBEnergyMath.kcalPerKg
        let actual = TBBodyStore.trendPerWeek(bodyStore.entries)
        // How far apart the scale and the logged net are, in kcal/day.
        let gapKcal: Double = actual.map { abs($0 - predicted) * TBEnergyMath.kcalPerKg / 7 } ?? 0
        let basis = "Based on \(logged.count) logged day\(logged.count == 1 ? "" : "s")."
        let gapText = actual == nil ? "" : " If expected and actual keep disagreeing, logging or the burn estimate is off by about \(tbFmt0(gapKcal)) kcal/day."
        return VStack(alignment: .leading, spacing: 10) {
            if logged.isEmpty {
                Text("Log food on a few days to see your averages.").font(.footnote).foregroundColor(.tbMuted)
            } else {
                HStack(alignment: .top) {
                    TBStat(label: "Avg in", value: tbFmt0(avgIn), sub: "kcal/day", size: 20)
                    TBStat(label: "Avg out", value: tbFmt0(avgOut), sub: "kcal/day", size: 20)
                    TBStat(label: "Avg net", value: tbSigned(avgNet), sub: "kcal/day",
                           color: avgNet <= 0 ? .tbProteinC : .tbFatC, size: 20)
                }
                HStack(alignment: .top) {
                    TBStat(label: "Expected", value: String(format: "%+.2f", predicted), sub: "kg/week from net", size: 20)
                    TBStat(label: "Actual", value: actual.map { String(format: "%+.2f", $0) } ?? "—",
                           sub: actual == nil ? "needs 6+ weigh-ins" : "kg/week from scale", size: 20)
                }
                Text(basis + gapText)
                    .font(.caption).foregroundColor(.tbMuted)
            }
        }
    }

    private func row(_ d: TBEnergyDay) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(d.isToday ? "Today" : tbShortDay(d.day)).font(.subheadline.weight(.semibold))
                Text("In \(d.inKcal.map(tbFmt0) ?? "—") · Out \(tbFmt0(d.outKcal))\(d.isToday ? " so far" : "")\(d.source == .strap ? "" : "*")")
                    .font(.caption).foregroundColor(.tbMuted)
            }
            Spacer()
            if let net = d.isToday ? d.inKcal.map({ $0 - d.outKcal }) : d.net {
                Text(tbSigned(net)).font(.body.monospacedDigit().weight(.semibold))
                    // Within 150 kcal of the target net counts as on target.
                    .foregroundColor(abs(net + deficit) <= 150 ? .tbProteinC : .tbText)
            } else {
                Text("not logged").font(.caption).foregroundColor(.tbMuted)
            }
        }
    }

    private var footnote: some View {
        Text("Out is NOOP's heart-rate estimate of your whole-day burn (resting + active). * means the strap was off for much of the day, so resting metabolism (\(tbFmt0(data.bmr)) kcal/day at \(tbFmt1(data.weightKg)) kg) was used instead. Estimates, not lab measurements.")
    }
}

// MARK: - Today tile

/// Full-width Today tile: in, out and how much is left to eat.
struct TBEnergyTile: View {
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    var surfaceOpacity: Double = 1
    @State private var food = TBCalorieStore.shared
    @State private var bodyStore = TBBodyStore.shared

    var body: some View {
        let t = TBEnergyData(repo: repo, profile: profile, food: food, bodyStore: bodyStore).today()
        let left = TBEnergyMath.remaining(t, deficit: TBEnergyTarget.deficit)
        NavigationLink {
            TBEnergyView(repo: repo, profile: profile)
                .background(StrandPalette.surfaceBase.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            HStack(spacing: 14) {
                figure("In", tbFmt0(t.inKcal ?? 0), .tbProteinC)
                figure("Out", tbFmt0(t.outKcal), .tbFatC)
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(left >= 0 ? "Left to eat" : "Over by").font(StrandFont.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                    Text("\(tbFmt0(abs(left)))").font(StrandFont.number(20))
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
        .accessibilityLabel("Calories: \(tbFmt0(t.inKcal ?? 0)) in, \(tbFmt0(t.outKcal)) out, \(tbFmt0(abs(left))) \(left >= 0 ? "left to eat" : "over")")
    }

    private func figure(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(label).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
            }
            Text(value).font(StrandFont.number(20)).foregroundStyle(StrandPalette.textPrimary)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}
