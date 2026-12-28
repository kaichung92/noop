import SwiftUI
import StrandDesign

// MARK: - The week on top

/// The hub's first line: the week's deficit against its goal, and which week it is. ‹ › step a week.
struct TBHubWeekHeader: View {
    let week: TBWeekBudget
    /// "7 – 13 Dec"
    let title: String
    let isCurrent: Bool
    var step: (Int) -> Void

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(tbSigned(-week.done)).font(.system(size: 20, weight: .bold)).foregroundColor(.tbText)
                    Text("of \(tbSigned(-week.aim)) kcal").font(.system(size: 15)).foregroundColor(.tbMuted)
                }
                status.font(.system(size: 12))
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            TBHubStepper(title: title, unit: "week", atEnd: isCurrent, step: step)
        }
        .frame(minHeight: 44)
    }

    /// Where the week is heading; once it's over, how many of its days were on target.
    private var status: Text {
        let kind = week.aim > 0.5 ? "deficit" : week.aim < -0.5 ? "surplus" : "balance"
        if week.isFinished {
            let logged = week.days.compactMap(\.onTarget)
            if logged.isEmpty { return Text("No food logged that week").foregroundColor(.tbMuted) }
            let hits = logged.filter { $0 }.count
            return Text("Week's \(kind), \(hits) of \(logged.count) days on target").foregroundColor(.tbMuted)
        }
        let lead = Text("Week's \(kind), ").foregroundColor(.tbMuted)
        return week.onPace
            ? lead + Text("on pace for \(tbSigned(-week.projected))").foregroundColor(.tbMuted)
            : lead + Text("heading for \(tbSigned(-week.projected))").foregroundColor(.tbLossRed)
    }
}

/// ‹ 7 – 13 Dec ›. The chevrons take taps over 44 points without moving the row.
struct TBHubStepper: View {
    let title: String
    /// "week" or "month", for VoiceOver.
    let unit: String
    /// Showing the current one: there is nothing further on.
    let atEnd: Bool
    var step: (Int) -> Void

    var body: some View {
        HStack(spacing: 7) {
            arrow("chevron.left", "Previous \(unit)", .trailing) { step(-1) }
                .padding(.leading, -27)
            Text(title).font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundColor(.tbText)
                .lineLimit(1).fixedSize()
            arrow("chevron.right", "Next \(unit)", .leading) { step(1) }
                .padding(.trailing, -27)
                .disabled(atEnd)
                .opacity(atEnd ? 0.3 : 1)
        }
    }

    private func arrow(_ icon: String, _ label: String, _ side: Alignment, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.tbGold)
                .frame(width: 17)
                .frame(width: 44, height: 44, alignment: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Where the week chart's line sits, and how tall a kcal is. The line is what you burned: a deficit hangs
/// under it and a surplus stands on it, so the days read as they add up to the week.
struct TBHubChartScale: Equatable {
    /// What a day's number needs on its side of the line.
    static let numberRoom: CGFloat = 16

    let height: CGFloat
    let perKcal: CGFloat
    /// The line, down from the top of the plot.
    let line: CGFloat

    init(days: [TBWeekBudgetDay], height: CGFloat) {
        // The goals that can get a mark have to fit too.
        let goals = days.filter { $0.actual != nil }.map(\.target)
        self.init(days.compactMap(\.counted) + goals, height: height)
    }

    /// `kcal` are under burn, so a surplus is negative. Both sides are at least 250 kcal deep: a quiet week
    /// doesn't fill the chart.
    init(_ kcal: [Double], height: CGFloat) {
        let over = CGFloat(max(-(kcal.min() ?? 0), 250))
        let under = CGFloat(max(kcal.max() ?? 0, 250))
        var perKcal = height / (over + under)
        var line = over * perKcal
        if line < Self.numberRoom {
            line = Self.numberRoom
            perKcal = (height - line) / under
        } else if height - line < Self.numberRoom {
            line = height - Self.numberRoom
            perKcal = line / over
        }
        self.height = height
        self.perKcal = perKcal
        self.line = line
    }

    /// A bar's length; a day that came out level still shows a sliver.
    func length(_ kcal: Double) -> CGFloat { max(CGFloat(abs(kcal)) * perKcal, 3.5) }

    /// Down from the top of the plot to `kcal` under burn.
    func y(_ kcal: Double) -> CGFloat { line + CGFloat(kcal) * perKcal }

    /// Whether a day's goal gets its mark: clear of the line, and of the day's number when that is on the
    /// same side (the number sits opposite the bar).
    func showsGoal(_ target: Double, reached: Double) -> Bool {
        let besideNumber = (target > 0) == (reached < 0)
        return abs(CGFloat(target) * perKcal) > (besideNumber ? Self.numberRoom + 1 : 5)
    }
}

/// The week's seven days as one chart: the letter, what the day was, and its deficit or surplus as a bar
/// off the burned line. Striped = still to come, at its goal; the white mark = that day's goal. A tap
/// shows the day in the cards below.
struct TBHubWeekChart: View {
    let days: [TBWeekBudgetDay]
    /// What each day was or will be ("Push", "Rest"), by day key.
    let names: [String: String]
    /// The day the cards show.
    let selected: String
    var pick: (String) -> Void

    private static let plot: CGFloat = 78
    /// Everything above the plot: gap, letter, gap, name, gap.
    private static let head: CGFloat = 4 + 25 + 1 + 14 + 5

    var body: some View {
        let scale = TBHubChartScale(days: days, height: Self.plot)
        HStack(alignment: .top, spacing: 0) {
            ForEach(days) { d in column(d, scale) }
        }
        .background(alignment: .top) {
            Rectangle().fill(StrandPalette.textTertiary.opacity(0.65))
                .frame(height: 1)
                .offset(y: Self.head + scale.line - 0.5)
        }
        // Bars line up with the cards' edges, so the columns run a little wider.
        .padding(.horizontal, -6)
    }

    private func column(_ d: TBWeekBudgetDay, _ scale: TBHubChartScale) -> some View {
        let on = d.key == selected
        let circle: Color = !on ? .clear : d.isToday ? .tbGold : .tbText
        return Button { pick(d.key) } label: {
            VStack(spacing: 0) {
                Text(d.date.formatted(.dateTime.weekday(.narrow)))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(on ? .tbOnGold : d.isToday ? .tbGold : .tbMuted)
                    .frame(width: 25, height: 25)
                    .background(Circle().fill(circle))
                    .padding(.top, 4)
                Text(names[d.key] ?? "")
                    .font(.system(size: 11, weight: on ? .semibold : .regular))
                    .foregroundColor(on ? .tbText : .tbMuted)
                    .lineLimit(1).minimumScaleFactor(0.75)
                    .padding(.horizontal, 2)
                    .frame(height: 14)
                    .padding(.top, 1)
                TBHubDayBar(day: d, selected: on, scale: scale)
                    .padding(.top, 5)
                    .padding(.bottom, 5)
            }
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.tbText.opacity(on ? 0.055 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken(d))
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// "Wednesday 9 December, Rest, 578 kcal over what you burned"
    private func spoken(_ d: TBWeekBudgetDay) -> String {
        var parts = [d.date.formatted(.dateTime.weekday(.wide).day().month(.wide))]
        if let name = names[d.key], !name.isEmpty { parts.append(name) }
        if let kcal = d.counted {
            let size = "\(tbFmt0(abs(kcal))) kcal \(kcal < 0 ? "over" : "under") what you burn\(d.isPlanned ? "" : "ed")"
            parts.append(d.isPlanned ? "goal " + size : size)
        } else {
            parts.append("no food logged")
        }
        return parts.joined(separator: ", ")
    }
}

/// One day's bar, its goal mark and its number, on the week's scale.
private struct TBHubDayBar: View {
    let day: TBWeekBudgetDay
    let selected: Bool
    let scale: TBHubChartScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
            if let kcal = day.counted { bar(kcal) }
            if let kcal = day.actual, scale.showsGoal(day.target, reached: kcal) {
                Capsule().fill(Color.tbText)
                    .frame(width: 38, height: 2)
                    .offset(y: scale.y(day.target) - 1)
            }
            number
        }
        .frame(height: scale.height)
    }

    /// Hangs from the line for a deficit, stands on it for a surplus.
    private func bar(_ kcal: Double) -> some View {
        let length = scale.length(kcal)
        let over = kcal < 0
        let far: CGFloat = min(8, length)
        let shape = UnevenRoundedRectangle(topLeadingRadius: over ? far : 2, bottomLeadingRadius: over ? 2 : far,
                                           bottomTrailingRadius: over ? 2 : far, topTrailingRadius: over ? far : 2,
                                           style: .continuous)
        return Group {
            if day.isPlanned {
                TBHubStripes().fill(fill).clipShape(shape)
            } else {
                shape.fill(fill)
            }
        }
        .frame(width: 30, height: length)
        .offset(y: over ? scale.line - length : scale.line)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: length)
    }

    /// Mint on target, orange off it, whichever way the day went.
    private var fill: Color {
        if day.onTarget == false { return .tbLossRed }
        return .tbGold.opacity(selected && !day.isPlanned ? 1 : 0.55)
    }

    /// On the other side of the line from the bar.
    private var number: some View {
        let over = (day.counted ?? 0) < 0
        let loud = selected && !day.isPlanned
        let color: Color = day.isPlanned ? .tbMuted.opacity(0.75)
            : over && day.onTarget == false ? .tbLossRed
            : loud ? .tbText : .tbMuted
        return Text(day.counted.map { tbSigned(-$0) } ?? "–")
            .font(.system(size: 11, weight: loud ? .semibold : .regular))
            .monospacedDigit()
            .foregroundColor(color)
            .lineLimit(1).minimumScaleFactor(0.7)
            .frame(height: 14)
            .offset(y: over ? scale.line + 2 : scale.line - 16)
    }
}

/// Diagonal stripes, for a day that has only its goal so far.
struct TBHubStripes: Shape {
    func path(in rect: CGRect) -> Path {
        // 2.5-point stripes every 6 points, measured across them; along the bar that is √2 longer.
        let root = CGFloat(2).squareRoot()
        let width = 2.5 * root, step = 6 * root
        var p = Path()
        var x = rect.minX - rect.height
        while x < rect.maxX {
            p.move(to: CGPoint(x: x, y: rect.maxY))
            p.addLine(to: CGPoint(x: x + width, y: rect.maxY))
            p.addLine(to: CGPoint(x: x + width + rect.height, y: rect.minY))
            p.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
            p.closeSubpath()
            x += step
        }
        return p
    }
}

// MARK: - The rest of the week

/// The week's training under the day's cards: sessions against the weekly target, sets per muscle, new
/// bests, and the totals beside the week before.
struct TBHubTrainingCard: View {
    /// The week's day keys, and the week before's.
    let keys: [String]
    let before: [String]
    let isCurrent: Bool
    @State private var gym = TBGymStore.shared

    /// The sets a week the bars are drawn up to, and the range worth aiming for.
    private static let scale = 30.0
    private static let nameWidth: CGFloat = 76
    private static let countWidth: CGFloat = 22

    var body: some View {
        let now = gym.totals(keys)
        let last = gym.totals(before)
        let muscles = gym.setsPerMuscle(keys)
        let week = Set(keys)
        let types = TBDayTypeStore.shared
        let target = types.sessionTarget(in: keys)
        let off = keys.filter(types.isHoliday).count
        // Holidays took every session: no target, and no empty bars either until something is trained.
        let nothingDue = off > 0 && target == 0
        let records = gym.records.filter { week.contains($0.date) }.prefix(4)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                TBHubTitle("Training") { TBToolboxRouter.shared.open(.gym) }
                if nothingDue {
                    Text(now.sessions > 0 ? "\(now.sessions) session\(now.sessions == 1 ? "" : "s")" : isCurrent ? "Off this week" : "Week off")
                        .font(.system(size: 13)).monospacedDigit().foregroundColor(.tbMuted)
                } else {
                    sessions(now.sessions, of: target)
                }
            }
            if nothingDue && now.sets == 0 {
                Text(Self.offText(off, of: keys.count, isCurrent: isCurrent))
                    .font(.system(size: 12)).foregroundColor(.tbMuted).padding(.top, 2)
            } else if !muscles.isEmpty {
                Text(off == 0 ? "Sets per muscle" : "\(off) day\(off == 1 ? "" : "s") off · sets per muscle").font(.system(size: 12)).foregroundColor(.tbMuted).padding(.top, 2)
                muscleBars(muscles).padding(.top, 4)
            }
            if !records.isEmpty {
                Text("New bests").font(.system(size: 12)).foregroundColor(.tbMuted).padding(.top, 10).padding(.bottom, 1)
                ForEach(Array(records)) { r in best(r) }
            }
            Divider().overlay(Color.tbStroke).padding(.top, 11)
            TBHubStats(stats: totals(now, last)).padding(.top, 10)
        }
        .tbHubCard()
    }

    /// Under "Training" in a week with nothing due.
    static func offText(_ off: Int, of days: Int, isCurrent: Bool) -> String {
        guard off == days else { return "\(off) day\(off == 1 ? "" : "s") on holiday, so nothing \(isCurrent ? "is" : "was") due" }
        return isCurrent ? "Nothing due while you're on holiday" : "On holiday all week"
    }

    /// "3 of 5 sessions": tap to set the weekly target.
    private func sessions(_ count: Int, of target: Int) -> some View {
        Menu {
            Picker("Sessions a week", selection: Binding(get: { gym.weeklyTargetSetting }, set: { gym.weeklyTargetSetting = $0 })) {
                Text("Follow my plan").tag(0)
                ForEach(1...7, id: \.self) { Text("\($0) a week").tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text("\(count) of \(target) sessions").monospacedDigit()
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold))
            }
            .font(.system(size: 13))
            .foregroundColor(count >= target ? .tbGold : .tbMuted)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .padding(.vertical, -10)
        .accessibilityLabel("\(count) of \(target) sessions. Change the weekly target")
    }

    /// Sets per muscle on a 0–30 scale, with the 10–20 worth aiming for shaded behind every row.
    private func muscleBars(_ muscles: [(muscle: String, sets: Int)]) -> some View {
        VStack(spacing: 9) {
            ForEach(muscles, id: \.muscle) { m, n in
                HStack(spacing: 0) {
                    Text(m).frame(width: Self.nameWidth, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.tbTrack)
                            if n > 0 {
                                Capsule().fill(n < 10 ? StrandPalette.statusWarning : Color.tbGold.opacity(0.55))
                                    .frame(width: max(geo.size.width * CGFloat(min(Double(n) / Self.scale, 1)), 7))
                            }
                        }
                    }
                    .frame(height: 7)
                    Text("\(n)").fontWeight(.semibold).monospacedDigit()
                        .frame(width: Self.countWidth, alignment: .trailing)
                }
                .font(.system(size: 13))
                .foregroundColor(.tbText)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(m): \(n) sets, aim for 10 to 20")
            }
        }
        .padding(.top, 22)
        .padding(.bottom, 7)
        .background(alignment: .topLeading) {
            GeometryReader { geo in
                let bars = geo.size.width - Self.nameWidth - Self.countWidth
                Text("aim 10–20").font(.system(size: 11)).foregroundColor(.tbMuted)
                    .lineLimit(1).fixedSize()
                    .padding(.top, 3)
                    .frame(width: bars * 10 / Self.scale, height: geo.size.height, alignment: .top)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.tbGold.opacity(0.11)))
                    .offset(x: Self.nameWidth + bars * 10 / Self.scale)
                    .accessibilityHidden(true)
            }
        }
    }

    private func best(_ r: TBGymRecord) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "trophy").font(.system(size: 13, weight: .semibold)).foregroundColor(.tbGold)
                .frame(width: 16)
            Text(r.name).lineLimit(1)
            Spacer(minLength: 8)
            Text("\(TBGymStore.kg(r.set.weight)) × \(r.set.reps)").fontWeight(.semibold).monospacedDigit()
                .lineLimit(1).fixedSize()
        }
        .font(.system(size: 14))
        .foregroundColor(.tbText)
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    /// The week beside the whole week before: half a week's change against a full one always looks bad.
    private func totals(_ now: TBGymTotals, _ last: TBGymTotals) -> [TBHubStat] {
        let when = isCurrent ? "last week" : "week before"
        return [
            TBHubStat("Sets", "\(now.sets)", "\(last.sets) \(when)"),
            TBHubStat("Volume", TBGymStore.volumeText(now.volume), "\(TBGymStore.volumeText(last.volume)) \(when)"),
            TBHubStat("Cardio", now.cardio > 0 ? TBGymStore.minutesText(now.cardio) : "—",
                      now.cardioDays > 0 ? "\(now.cardioDays) session\(now.cardioDays == 1 ? "" : "s")"
                          : isCurrent ? "none yet" : "none"),
        ]
    }
}

/// The week's weigh-ins: their average beside the week before's, and body fat when it was measured.
/// Opens Body.
struct TBHubWeightWeekCard: View {
    let keys: [String]
    let before: [String]
    let isCurrent: Bool
    @State private var bodyStore = TBBodyStore.shared

    var body: some View {
        let week = bodyStore.entries.filter { keys.contains($0.date) }
        let average = Self.mean(week.map(\.weight))
        let last = Self.mean(bodyStore.entries.filter { before.contains($0.date) }.map(\.weight))
        let fat = Self.mean(week.compactMap(\.fat))
        Button { TBToolboxRouter.shared.open(.body) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    TBHubTitleText(title: "Weight")
                    Spacer(minLength: 8)
                    if !week.isEmpty {
                        Text("\(week.count) weigh-in\(week.count == 1 ? "" : "s")")
                            .font(.system(size: 13)).foregroundColor(.tbMuted)
                    }
                }
                if week.isEmpty {
                    Text(isCurrent ? "No weigh-ins this week yet" : "No weigh-ins that week")
                        .font(.system(size: 12)).foregroundColor(.tbMuted)
                } else {
                    TBHubStats(stats: [
                        TBHubStat("Average", average.map(Self.kg) ?? "—"),
                        TBHubStat(isCurrent ? "Last week" : "Week before", last.map(Self.kg) ?? "—"),
                        TBHubStat("Body fat", fat.map { String(format: "%.1f%%", $0) } ?? "—"),
                    ])
                }
            }
            .tbHubCard()
        }
        .buttonStyle(.plain)
    }

    private static func kg(_ v: Double) -> String { String(format: "%.1f kg", v) }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

// MARK: - Pieces the hub's cards share

/// A label, its value and a note under it.
struct TBHubStat: Identifiable, Equatable {
    let label: String
    let value: String
    let note: String?
    var id: String { label }

    init(_ label: String, _ value: String, _ note: String? = nil) {
        self.label = label
        self.value = value
        self.note = note
    }
}

/// Figures side by side in equal columns.
struct TBHubStats: View {
    let stats: [TBHubStat]

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(stats) { s in
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.label).font(.system(size: 12)).foregroundColor(.tbMuted)
                    Text(s.value).font(.system(size: 17, weight: .semibold)).foregroundColor(.tbText)
                    if let note = s.note { Text(note).font(.system(size: 12)).foregroundColor(.tbMuted) }
                }
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A card's name with the chevron that says it opens.
struct TBHubTitleText: View {
    let title: String
    /// A quieter word after the title: "avg".
    var unit: String? = nil
    /// Ticked off for the day.
    var done = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if done {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundColor(.tbGold)
                    .accessibilityLabel("Done")
            }
            Text(title).font(.system(size: 18, weight: .bold)).foregroundColor(.tbText)
            if let unit { Text(unit).font(.system(size: 13, weight: .medium)).foregroundColor(.tbMuted) }
            TBHubChevron()
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
}

struct TBHubChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(StrandPalette.textTertiary)
            .accessibilityHidden(true)
    }
}

/// A card's title and the line under it, as one button that opens the tracker's own screen. Takes the
/// row's free width, so the whole left side of the card can be tapped.
struct TBHubTitle<Sub: View>: View {
    private let text: TBHubTitleText
    private let open: () -> Void
    private let sub: Sub

    init(_ title: String, unit: String? = nil, done: Bool = false, open: @escaping () -> Void, @ViewBuilder sub: () -> Sub) {
        text = TBHubTitleText(title: title, unit: unit, done: done)
        self.open = open
        self.sub = sub()
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 1) {
                text
                sub
                    .font(.system(size: 12)).monospacedDigit().foregroundColor(.tbMuted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension TBHubTitle where Sub == EmptyView {
    init(_ title: String, open: @escaping () -> Void) {
        self.init(title, open: open, sub: { EmptyView() })
    }
}

/// The hub's 40-point buttons: filled for the one thing to do next, quiet for the rest.
struct TBHubButtonStyle: ButtonStyle {
    var prominent = false
    /// A circle, for an icon alone.
    var round = false
    var inset: CGFloat = 18

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(prominent ? Color.tbOnGold : Color.tbText)
            .lineLimit(1)
            .padding(.horizontal, round ? 0 : inset)
            .frame(width: round ? 40 : nil, height: 40)
            .background(Capsule().fill(prominent ? Color.tbGold : StrandPalette.surfaceOverlay))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            // 44 points to tap, 40 to look at.
            .contentShape(Capsule().inset(by: -2))
    }
}

extension View {
    /// The hub's card: 16-point sides on the app's panel, outlined while a workout runs.
    func tbHubCard(outlined: Bool = false) -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopPanelSurface(cornerRadius: 22))
            .overlay {
                if outlined {
                    RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.tbGold.opacity(0.75), lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}
