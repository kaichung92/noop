import SwiftUI
import StrandDesign

/// One day of the week budget: its target (kcal under burn) and, once it counts for itself, how far under
/// its burn it actually came.
struct TBWeekBudgetDay: Identifiable {
    let key: String
    let date: Date
    /// The day's type and targets; nil with day types off.
    let planned: TBPlannedDay?
    /// NOOP's figures for the day; nil for a day still to come.
    let energy: TBEnergyDay?
    /// The burn the target is built on: the day's own (today's: by bedtime), or your usual one for a day
    /// still to come. 0 when NOOP has no figure.
    let burn: Double
    /// The day's target as kcal under burn.
    let target: Double
    /// Kcal under burn actually reached. Nil while the day counts at its target (still to come, or today
    /// until it is eaten to target), and for a past day with nothing to judge it by.
    let actual: Double?
    let isToday: Bool
    let isFuture: Bool

    var id: String { key }
    var type: TBDayType? { planned?.type }
    /// Counts at its target for now.
    var isPlanned: Bool { isFuture || (isToday && actual == nil) }
    /// What the day adds to its week: the kcal under burn it reached, or its target while that is all
    /// there is. Nil for a past day that is left out.
    var counted: Double? { actual ?? (isPlanned ? target : nil) }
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
    /// Reached on the days that count for themselves so far.
    let done: Double
    /// The days still to come, at their targets, with today among them until it is eaten to target.
    let remaining: Double
    var projected: Double { done + remaining }
    var onPace: Bool { projected >= aim - 50 }
    /// Every day of the week is behind us: its figures are final.
    var isFinished: Bool { days.allSatisfy { !$0.isToday && !$0.isFuture } }

    /// Today counts for itself once no more than this many kcal are left to eat.
    static let nearTarget = 100.0

    /// The kcal under burn a day reached, or nil while it has only its target.
    ///
    /// Today's burn runs to bedtime, so a morning with little eaten yet would read as a huge deficit that
    /// shrinks with every meal. It joins the week once it is eaten to within `nearTarget` of its target.
    /// A past Fast with no food logged was kept at 0 kcal, so it counts; any other past day without food
    /// logged doesn't.
    static func reached(burn: Double, target: Double, eaten: Double?, hasBurn: Bool,
                        isToday: Bool, isFast: Bool) -> Double? {
        guard hasBurn else { return nil }
        guard let eaten, eaten > 0 else { return isFast && !isToday ? burn : nil }
        if isToday && burn - target - eaten > nearTarget { return nil }
        return burn - eaten
    }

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
        for key in keys {
            guard let date = TBDay.date(key) else { continue }
            let energy = key > today ? nil : data.energy(on: date)
            let burn = energy.map { data.targetBurn($0, calibration: cal) } ?? usual * cal.factor
            let planned = planner.day(key)
            let target = planned?.displayDeficit(burn: burn) ?? base
            let actual = energy.flatMap { e in
                Self.reached(burn: burn, target: target, eaten: e.inKcal, hasBurn: e.source != .none,
                             isToday: key == today, isFast: planned?.isFast == true)
            }
            days.append(TBWeekBudgetDay(key: key, date: date, planned: planned, energy: energy, burn: burn,
                                        target: target, actual: actual, isToday: key == today, isFuture: key > today))
        }
        self.init(days: days)
    }

    init(days: [TBWeekBudgetDay]) {
        var aim = 0.0, done = 0.0, remaining = 0.0
        for d in days {
            if d.isPlanned {
                aim += d.target
                remaining += d.target
            } else if let actual = d.actual {
                aim += d.target
                done += actual
            }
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
    /// Opens a day on the Calories screen.
    var open: (Date) -> Void = { _ in }

    var body: some View {
        let week = TBWeekBudget(data: data)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("THIS WEEK · DEFICIT").font(.system(size: 10.5, weight: .medium)).tracking(1.1).foregroundColor(.tbMuted)
                Spacer()
                Text(week.onPace ? "on pace" : "behind")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(week.onPace ? .tbProteinC : .tbLossRed)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(tbSigned(-week.done)).font(.system(size: 24, weight: .bold)).monospacedDigit()
                    .foregroundColor(week.done >= 0 ? .tbText : .tbLossRed)
                Text("of \(tbSigned(-week.aim))").font(.subheadline).monospacedDigit().foregroundColor(.tbMuted)
                Spacer()
                Text("\(tbSigned(-week.projected)) by Sun")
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
            // What the day reached; its target while that is all it has; a dash for a past day not logged.
            Text(d.counted.map { tbSigned(-$0) } ?? "–")
                .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                .foregroundColor(d.actual != nil ? tint : .tbMuted)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { open(d.date) }
    }
}
