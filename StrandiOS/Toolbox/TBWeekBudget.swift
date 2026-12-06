import SwiftUI
import StrandDesign

/// One day of the week budget: its type, its target (kcal under burn) and, once eaten, how far under it
/// actually came.
struct TBWeekBudgetDay: Identifiable {
    let key: String
    let date: Date
    let type: TBDayType?
    /// The day's target as kcal under burn.
    let target: Double
    /// Kcal under burn actually reached (today: by bedtime); nil for a day still to come or not logged.
    let actual: Double?
    let isToday: Bool
    let isFuture: Bool

    var id: String { key }
    /// Logged and at or under its target.
    var onTarget: Bool? { actual.map { $0 >= target - 0.5 } }
}

/// The week (Monday to Sunday) as one deficit budget: what the days so far reached, what the days left
/// will add at their targets, and where that lands against the week's aim. Past days without food logged
/// are left out of both, since there is nothing to judge them by.
struct TBWeekBudget {
    let days: [TBWeekBudgetDay]
    /// The sum of every counted day's target.
    let aim: Double
    /// Reached on the days logged so far, today by bedtime.
    let done: Double
    /// The days still to come, at their targets.
    let remaining: Double
    var projected: Double { done + remaining }
    var onPace: Bool { projected >= aim - 50 }
    /// Every day of the week is behind us: its figures are final.
    var isFinished: Bool { days.allSatisfy { !$0.isToday && !$0.isFuture } }

    /// The week holding `anchor` (a day key), or the current week when nil.
    @MainActor
    init(data: TBEnergyData, anchor: String? = nil) {
        let today = data.todayKey()
        let keys = TBDayPlanner.weekKeys(anchor ?? today)
        let planner = TBDayPlanner(data: data)
        let cal = data.calibration()
        let usual = TBEnergyMath.typical(data.days(15)) ?? 0
        let base = TBEnergyTarget.deficit
        var days: [TBWeekBudgetDay] = []
        var aim = 0.0, done = 0.0, remaining = 0.0
        for key in keys {
            guard let date = TBDay.date(key) else { continue }
            let future = key > today
            let energy = future ? nil : data.energy(on: date)
            let burn = energy.map { data.targetBurn($0, calibration: cal) } ?? usual * cal.factor
            let planned = planner.day(key)
            let target = planned?.displayDeficit(burn: burn) ?? base
            var actual: Double?
            if let e = energy, let eaten = e.inKcal, eaten > 0, e.source != .none { actual = burn - eaten }
            if future {
                aim += target
                remaining += target
            } else if let actual {
                aim += target
                done += actual
            }
            days.append(TBWeekBudgetDay(key: key, date: date, type: planned?.type, target: target, actual: actual,
                                        isToday: key == today, isFuture: future))
        }
        self.days = days
        self.aim = aim
        self.done = done
        self.remaining = remaining
    }
}

/// The Calories screen's week card: the deficit budget as a bar (solid = reached, striped = the days
/// left at their targets), where the week lands by Sunday, and a strip of the days with each one's type
/// and deficit, green on target and orange over.
struct TBWeekBudgetCard: View {
    let data: TBEnergyData
    /// A day key in the week to show; nil = the current week.
    var anchor: String? = nil
    /// Opens a day on the Calories screen.
    var open: (Date) -> Void = { _ in }

    var body: some View {
        let week = TBWeekBudget(data: data, anchor: anchor)
        let finished = week.isFinished
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(finished ? "WEEK · DEFICIT" : "THIS WEEK · DEFICIT").font(.system(size: 10.5, weight: .medium)).tracking(1.1).foregroundColor(.tbMuted)
                Spacer()
                Text(status(week))
                    .font(.caption.weight(.semibold))
                    .foregroundColor((finished ? week.done >= week.aim - 0.5 : week.onPace) ? .tbProteinC : .tbLossRed)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(tbSigned(-week.done)).font(.system(size: 24, weight: .bold)).monospacedDigit()
                    .foregroundColor(week.done >= 0 ? .tbText : .tbLossRed)
                Text("of \(tbSigned(-week.aim))").font(.subheadline).monospacedDigit().foregroundColor(.tbMuted)
                Spacer()
                Text(finished ? daysOnTarget(week) : "\(tbSigned(-week.projected)) by Sun")
                    .font(.caption).monospacedDigit().foregroundColor(.tbMuted)
            }
            .padding(.top, 4)
            bar(week).padding(.top, 10)
            Text("Solid = reached · striped = days left at their targets")
                .font(.caption2).foregroundColor(.tbMuted).padding(.top, 5)
            HStack(spacing: 0) {
                ForEach(week.days) { d in dayColumn(d) }
            }
            .padding(.top, 12)
        }
        .padding(.vertical, 4)
    }

    /// "on pace" / "behind" while the week runs; once it's over, whether it reached its aim.
    private func status(_ week: TBWeekBudget) -> String {
        guard week.isFinished else { return week.onPace ? "on pace" : "behind" }
        if week.done >= week.aim - 0.5 { return "reached" }
        return "\(tbFmt0(week.aim - week.done)) short"
    }

    private func daysOnTarget(_ week: TBWeekBudget) -> String {
        let logged = week.days.filter { $0.actual != nil }
        return "\(logged.filter { $0.onTarget == true }.count) of \(logged.count) days on target"
    }

    private func bar(_ week: TBWeekBudget) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let scale = max(week.aim, week.projected, week.done, 1)
            let solid = w * CGFloat(max(week.done, 0) / scale)
            let striped = w * CGFloat(max(week.remaining, 0) / scale)
            let aimX = w * CGFloat(min(week.aim / scale, 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.tbTrack)
                HStack(spacing: 0) {
                    Rectangle().fill(week.onPace ? Color.tbProteinC : Color.tbGold).frame(width: solid)
                    Rectangle()
                        .fill(LinearGradient(stops: Self.stripes, startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: min(striped, max(w - solid, 0)))
                }
                .clipShape(Capsule())
                // The week's aim.
                Capsule().fill(Color.tbText)
                    .frame(width: 2, height: 16).offset(x: aimX - 1)
            }
        }
        .frame(height: 10)
        .accessibilityElement()
        .accessibilityLabel("\(tbFmt0(week.done)) of \(tbFmt0(week.aim)) kcal under burn this week, \(tbFmt0(week.projected)) by Sunday")
    }

    /// Diagonal stripes in the design palette, for the part of the week still to come.
    private static let stripes: [Gradient.Stop] = (0..<24).flatMap { i -> [Gradient.Stop] in
        let a = Double(i) / 24, b = Double(i + 1) / 24
        let c = i.isMultiple(of: 2) ? Color.tbProteinC.opacity(0.45) : Color.tbTrack
        return [.init(color: c, location: a), .init(color: c, location: b)]
    }

    private func dayColumn(_ d: TBWeekBudgetDay) -> some View {
        let tint: Color = d.onTarget.map { $0 ? Color.tbProteinC : Color.tbLossRed } ?? (d.type?.color ?? .tbMuted)
        return VStack(spacing: 4) {
            Text(d.date.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundColor(.tbMuted)
            ZStack {
                Circle().fill(d.actual != nil ? tint.opacity(0.18) : Color.tbCardAlt)
                Text(d.type?.letter ?? "·").font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(d.actual != nil ? tint : (d.type?.color ?? .tbMuted))
                if d.isToday { Circle().strokeBorder(tint, lineWidth: 1.2) }
            }
            .frame(width: 26, height: 26)
            // Logged days: what they reached; days to come: their target; past days not logged: a dash.
            Text(d.actual.map { tbSigned(-$0) } ?? (d.isFuture ? tbSigned(-d.target) : "–"))
                .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                .foregroundColor(d.actual != nil ? tint : .tbMuted)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { open(d.date) }
    }
}
