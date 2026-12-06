import SwiftUI
import StrandDesign

/// The Workouts home: today's workout (in progress, or the plan's next day), this week against the
/// weekly target, a calendar heatmap of training over the last 26 weeks with a tap-for-detail day view,
/// and recent PRs. The gym log opens from here.
struct TBWorkoutsHomeView: View {
    @Environment(TBGymStore.self) private var gym
    /// The day tapped on the heatmap; nil shows the last 30 days.
    @State private var pickedDay: String?
    /// The day whose gym log is open.
    @State private var openDay: Date?
    /// Bumped on coming back from the log, so state kept outside the store (what was moved past, the
    /// session) is read again.
    @State private var refresh = 0
    /// The day opened under the week strip (its key), nil when none is.
    @State private var weekDay: String?
    /// The cards to show, in order. The Toolbox hub shows the Today card and the week card on their own.
    var parts: [Part] = Part.allCases
    /// Shown inside another screen's scroll view (the Toolbox hub): just the cards, with no scroll view,
    /// background or title of its own.
    var embedded = false
    /// Which week the week card shows: 0 = this week, -1 = last week, and so on.
    var weekOffset = 0

    /// One card of the Workouts home.
    enum Part: CaseIterable { case today, week, heatmap, prs }

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.locale = .current
        return c
    }

    private var todayKey: String { TBGymStore.key(Date()) }
    /// Today for day types: NOOP's day (rolls at 04:00), the one Calories reads, so "Rest today" after
    /// midnight marks the same day the food is on. The gym log itself stays on the calendar date.
    private var dayTypeKey: String { TBDay.todayKey() }

    var body: some View {
        Group {
            if embedded {
                cards
            } else {
                ScrollView { cards.padding(16) }
                    .background(Color.tbBg)
                    .navigationTitle("Workouts")
            }
        }
        .onAppear { refresh += 1 }
        .navigationDestination(item: $openDay) { d in
            TBGymView(day: d).environment(gym)
        }
    }

    private var cards: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(parts, id: \.self) { part in
                switch part {
                case .today: todayCard
                case .week: weekCard
                case .heatmap: heatmapCard
                case .prs: prCard
                }
            }
        }
    }

    // MARK: Today

    private var todayCard: some View {
        _ = refresh
        let logs = gym.workout(Date())
        let done = TBGymFinished.doneCount(logs, todayKey)
        let sets = logs.reduce(0) { $0 + $1.sets.count }
        let running = TBSessionTimer.running(todayKey)
        // Finished: every exercise done or moved past, or the session finished (or gone idle) with something logged.
        let complete = !logs.isEmpty && logs.contains(where: \.hasData)
            && (done == logs.count || (!running && TBSessionTimer.elapsed(todayKey) != nil))
        return VStack(alignment: .leading, spacing: 4) {
            tbCaps("Today · \(Date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))",
                   complete ? .tbProteinC : .tbGold)
            if complete {
                let lifted = logs.filter(\.hasData).count
                let volume = logs.reduce(0.0) { $0 + $1.sets.reduce(0) { $0 + $1.weight * Double($1.reps) } }
                let minutes = TBSessionTimer.elapsed(todayKey).map { $0 / 60 }
                let parts: [String?] = ["\(lifted) exercise\(lifted == 1 ? "" : "s")",
                                        sets > 0 ? "\(sets) set\(sets == 1 ? "" : "s")" : nil,
                                        sets > 0 ? TBGymStore.volumeText(volume) : nil,
                                        minutes.flatMap { $0 >= 1 ? TBGymStore.minutesText($0) : nil }]
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: "checkmark.circle.fill").foregroundColor(.tbProteinC)
                            Text(workoutTitle(logs)).font(.system(size: 18, weight: .bold)).foregroundColor(.tbText).lineLimit(1)
                        }
                        Text("Done · " + parts.compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).monospacedDigit().foregroundColor(.tbMuted)
                    }
                    Spacer(minLength: 8)
                    Button("Open") { openDay = Date() }
                        .buttonStyle(TBPillButtonStyle(compact: true))
                }
            } else if !logs.isEmpty {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workoutTitle(logs)).font(.system(size: 18, weight: .bold)).foregroundColor(.tbText).lineLimit(1)
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            let running = TBSessionTimer.running(todayKey, now: ctx.date)
                            let clock = TBSessionTimer.elapsed(todayKey, now: ctx.date).map(TBSessionTimer.clock)
                            Text(["\(done) of \(logs.count) exercises", sets > 0 ? "\(sets) set\(sets == 1 ? "" : "s")" : nil,
                                  running ? clock : nil].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).monospacedDigit().foregroundColor(.tbMuted)
                        }
                    }
                    Spacer(minLength: 8)
                    Button("Continue") { openDay = Date() }
                        .buttonStyle(TBPillButtonStyle(prominent: true, compact: true))
                }
            } else if restingToday {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Rest day").font(.system(size: 18, weight: .bold)).foregroundColor(.tbText)
                        if let plan = gym.activePlan, plan.days.indices.contains(gym.nextPlanDay) {
                            Text("\(plan.days[gym.nextPlanDay].name) is up next time").font(.caption).foregroundColor(.tbMuted)
                        }
                    }
                    Spacer(minLength: 8)
                    Button("Train anyway") { TBDayTypeStore.shared.assignments[dayTypeKey] = nil }
                        .buttonStyle(TBPillButtonStyle(compact: true))
                }
            } else if let plan = gym.activePlan, !plan.days.isEmpty {
                let next = gym.nextPlanDay
                let d = plan.days[next]
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Next: \(d.name)").font(.system(size: 18, weight: .bold)).foregroundColor(.tbText).lineLimit(1)
                        Text(d.items.map(\.name).joined(separator: " · ")).font(.caption).foregroundColor(.tbMuted).lineLimit(2)
                        if let last = lastDoneText(plan) {
                            Text(last).font(.caption).foregroundColor(.tbProteinC).padding(.top, 2)
                        }
                    }
                    Spacer(minLength: 8)
                    Button("Start") {
                        // The session clock starts with the first logged set, not here.
                        gym.startPlanDay(next, on: Date())
                        openDay = Date()
                    }
                    .buttonStyle(TBPillButtonStyle(prominent: true, compact: true))
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button { gym.skipPlanDay() } label: { Label("Skip", systemImage: "forward.end") }
                        Menu {
                            ForEach(Array(plan.days.enumerated()), id: \.offset) { i, day in
                                Button { gym.startPlanDay(i, on: Date()); openDay = Date() } label: {
                                    Label(day.name, systemImage: i == next ? "arrow.right.circle" : "circle")
                                }
                            }
                        } label: { Label("Pick day", systemImage: "list.bullet") }
                        .menuStyle(.button)
                        Button { TBDayTypeStore.shared.assignments[dayTypeKey] = .rest } label: { Label("Rest today", systemImage: "bed.double") }
                        Button { openDay = Date() } label: { Label("Blank", systemImage: "plus") }
                    }
                    .buttonStyle(TBPillButtonStyle(compact: true))
                    .labelStyle(.titleAndIcon)
                }
                .padding(.top, 8)
            } else {
                HStack(spacing: 10) {
                    Text("No workout yet").font(.system(size: 18, weight: .bold)).foregroundColor(.tbText)
                    Spacer(minLength: 8)
                    Button("Start workout") { openDay = Date() }
                        .buttonStyle(TBPillButtonStyle(prominent: true, compact: true))
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 22))
        .overlay {
            if !complete && running {
                RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.tbGold.opacity(0.75), lineWidth: 1)
            }
        }
    }

    /// Today is marked as a rest day (from the card's "Rest today", or the day type set by hand).
    private var restingToday: Bool {
        TBDayTypeStore.shared.assignments[dayTypeKey] == .rest
    }

    /// "Legs & Abs done yesterday": the plan day the next one follows, when it was trained (not skipped).
    private func lastDoneText(_ plan: TBWorkoutPlan) -> String? {
        guard let logged = gym.lastLoggedPlanDay(before: todayKey), let key = logged.key,
              key >= (gym.planLastDayKey ?? ""), plan.days.indices.contains(logged.index),
              let date = TBGymStore.dayFormat.date(from: key) else { return nil }
        let cal = Calendar.current
        let ago = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: Date())).day ?? 0
        let when = ago == 1 ? "yesterday" : "\(date.formatted(.dateTime.weekday(.wide)))"
        return "\(plan.days[logged.index].name) done \(when) ✓"
    }

    /// The plan day's name when today's workout is one, else the muscles trained.
    private func workoutTitle(_ logs: [TBExerciseLog]) -> String {
        if let plan = gym.activePlan, let i = gym.planDayIndex(matching: logs) { return plan.days[i].name }
        var muscles: [String] = []
        for l in logs { let m = gym.exercise(l.name).muscle; if !muscles.contains(m) { muscles.append(m) } }
        return muscles.prefix(3).joined(separator: " · ")
    }

    // MARK: This week

    private struct WeekTotals { var sessions = 0, sets = 0, volume = 0.0, cardio = 0.0, cardioDays = 0 }

    private func totals(_ keys: [String]) -> WeekTotals {
        var t = WeekTotals()
        for k in keys {
            let logs = gym.workouts[k] ?? []
            guard logs.contains(where: \.hasData) else { continue }
            t.sessions += 1
            t.sets += logs.reduce(0) { $0 + $1.sets.count }
            t.volume += logs.reduce(0.0) { $0 + $1.sets.reduce(0) { $0 + $1.weight * Double($1.reps) } }
            let c = logs.reduce(0.0) { $0 + $1.cardio.reduce(0) { $0 + $1.minutes } }
            t.cardio += c
            if c > 0 { t.cardioDays += 1 }
        }
        return t
    }

    private func weekKeys(offset: Int) -> [Date] {
        let cal = Self.calendar
        guard let start = cal.dateInterval(of: .weekOfYear, for: TBHubCalendar.today)?.start,
              let s = cal.date(byAdding: .weekOfYear, value: offset, to: start) else { return [] }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: s) }
    }

    private var weekCard: some View {
        let days = weekKeys(offset: weekOffset)
        let keys = days.map(TBGymStore.key)
        let now = totals(keys)
        let before = totals(weekKeys(offset: weekOffset - 1).map(TBGymStore.key))
        let target = gym.weeklyTarget
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                tbCaps(weekOffset == 0 ? "This week" : "Week · training")
                Spacer()
                Menu {
                    Picker("Sessions a week", selection: Binding(get: { gym.weeklyTargetSetting }, set: { gym.weeklyTargetSetting = $0 })) {
                        Text("Follow my plan").tag(0)
                        ForEach(1...7, id: \.self) { Text("\($0) a week").tag($0) }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Text("\(now.sessions) of \(target) sessions").monospacedDigit()
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9))
                    }
                    .font(.caption)
                    .foregroundColor(now.sessions >= target ? .tbProteinC : .tbMuted)
                }
            }
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                    dayColumn(d, key: keys[i])
                }
            }
            .padding(.top, 8)
            if let k = weekDay, let i = keys.firstIndex(of: k) {
                dayPanel(days[i], key: k)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            muscleSets(keys)
            weekRecords(keys)
            Divider().overlay(Color.tbStroke).padding(.top, 12)
            HStack(alignment: .top) {
                weekStat("Sets", "\(now.sets)", delta: Double(now.sets - before.sets), unit: "")
                weekStat("Volume", TBGymStore.volumeText(now.volume), delta: (now.volume - before.volume) / 1000, unit: " t")
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cardio").font(.caption).foregroundColor(.tbMuted)
                    Text(now.cardio > 0 ? TBGymStore.minutesText(now.cardio) : "—")
                        .font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundColor(.tbText)
                    Text(now.cardioDays > 0 ? "\(now.cardioDays) session\(now.cardioDays == 1 ? "" : "s")" : " ")
                        .font(.caption).foregroundColor(.tbMuted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.top, 10)
        }
        .padding(16)
        .background(NoopPanelSurface(cornerRadius: 22))
    }

    // MARK: Week days

    /// The day's type for the strip: its diet day type, else Training when lifted and Rest otherwise.
    private func stripType(_ k: String, _ logs: [TBExerciseLog]) -> TBDayType {
        if TBDayTypeStore.shared.enabled { return TBDayTypeStore.shared.type(on: k, today: TBDay.todayKey()).type }
        return logs.contains { !$0.sets.isEmpty } ? .training : .rest
    }

    /// The plan day a workout is (done or only planned), when it matches one.
    private func planDayName(_ logs: [TBExerciseLog]) -> String? {
        guard let plan = gym.activePlan else { return nil }
        let names = Set(logs.map(\.name))
        var best: (name: String, share: Double)?
        for d in plan.days where !d.items.isEmpty {
            let share = Double(d.items.filter { names.contains($0.name) }.count) / Double(d.items.count)
            if share >= 0.5, share > (best?.share ?? 0) { best = (d.name, share) }
        }
        return best?.name
    }

    /// What a day was or will be, in a word or two: the plan day, else the muscles lifted, else the cardio.
    private func dayLabel(_ k: String, _ logs: [TBExerciseLog], _ type: TBDayType) -> String {
        if logs.isEmpty { return type == .training ? "—" : type.title }
        if let name = planDayName(logs) { return name }
        let lifts = logs.filter { !gym.exercise($0.name).isCardio }
        if let first = lifts.first { return gym.exercise(first.name).muscle }
        if let c = logs.first {
            let km = c.cardio.compactMap { $0.values[.km] }.reduce(0, +)
            return km > 0 ? "\(c.name.components(separatedBy: " (").first ?? c.name) \(tbNum(km))km" : c.name
        }
        return "—"
    }

    /// One day in the strip: its type letter, filled when trained, a dashed ring when only planned, and a
    /// word for what it is. Tap to open the day under the strip; tap again to close it.
    private func dayColumn(_ d: Date, key k: String) -> some View {
        let logs = gym.workouts[k] ?? []
        let trained = logs.contains(where: \.hasData)
        let planned = !logs.isEmpty && !trained
        let type = stripType(k, logs)
        let selected = weekDay == k
        return Button {
            withAnimation(.easeOut(duration: 0.2)) { weekDay = selected ? nil : k }
        } label: {
            VStack(spacing: 4) {
                Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption2)
                    .foregroundColor(selected ? type.color : .tbMuted)
                ZStack {
                    Circle().fill(trained ? type.color : type.color.opacity(planned ? 0.08 : 0.18))
                    if planned {
                        Circle().strokeBorder(type.color, style: StrokeStyle(lineWidth: 1.4, dash: [3, 2.5]))
                    }
                    Text(type.letter).font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(trained ? Color.tbBg : type.color)
                }
                .frame(width: 28, height: 28)
                .overlay {
                    if k == todayKey || selected {
                        Circle().strokeBorder(selected ? type.color : Color.tbText.opacity(0.5), lineWidth: 1.2)
                            .padding(-3)
                    }
                }
                Text(dayLabel(k, logs, type)).font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(planned ? type.color : .tbMuted)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .padding(.horizontal, 1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(d.formatted(.dateTime.weekday(.wide))), \(type.title), \(dayLabel(k, logs, type))")
    }

    /// The opened day: what was trained (sets, records) or is planned (targets, last time), with everything
    /// that can be done to it: open or start the log, plan or change a workout, copy an earlier day, remove
    /// a plan, and set the day type.
    private func dayPanel(_ d: Date, key k: String) -> some View {
        let logs = gym.workouts[k] ?? []
        let trained = logs.contains(where: \.hasData)
        let type = stripType(k, logs)
        let records = prList.filter { $0.date == k }
        let status = trained ? "Done" : logs.isEmpty ? (k > todayKey ? "Nothing planned" : "Nothing logged") : "Planned"
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) · \(dayLabel(k, logs, type))")
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(.tbText)
                Text("\(status) · \(type.title) day").font(.caption).foregroundColor(.tbMuted)
            }
            ForEach(logs) { l in
                HStack(alignment: .firstTextBaseline) {
                    Text(l.name).font(.subheadline).foregroundColor(.tbText).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(exerciseLine(l, before: k)).font(.caption).monospacedDigit().foregroundColor(.tbMuted).lineLimit(1)
                }
                .padding(.vertical, 2)
            }
            ForEach(records) { pr in
                HStack(spacing: 6) {
                    Image(systemName: "trophy.fill").font(.system(size: 11)).foregroundColor(.tbGold)
                    Text("\(pr.name) \(TBGymStore.kg(pr.set.weight)) × \(pr.set.reps)").font(.caption).foregroundColor(.tbText)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if !logs.isEmpty {
                        Button(k == todayKey && !trained ? "Start" : "Open log") { openDay = d }
                            .buttonStyle(TBPillButtonStyle(prominent: k == todayKey && !trained, compact: true))
                    }
                    if !trained { planMenu(d, key: k, replacing: !logs.isEmpty) }
                    copyMenu(d, key: k)
                    if !logs.isEmpty && !trained {
                        Button("Remove") { gym.setWorkout([], on: d) }
                            .buttonStyle(TBPillButtonStyle(compact: true))
                    }
                    typeMenu(k, current: type)
                }
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.tbCardAlt))
        .padding(.top, 12)
    }

    /// A done exercise's sets and best, a cardio bout, or a planned one's target and last time.
    private func exerciseLine(_ l: TBExerciseLog, before k: String) -> String {
        if !l.cardio.isEmpty { return l.cardio.map(TBGymStore.boutText).joined(separator: ", ") }
        if let top = l.sets.max(by: { ($0.weight, $0.reps) < ($1.weight, $1.reps) }) {
            return "\(l.sets.count) set\(l.sets.count == 1 ? "" : "s") · best \(TBGymStore.kg(top.weight)) × \(top.reps)"
        }
        let isCardio = gym.exercise(l.name).isCardio
        var parts: [String] = []
        if let t = l.target { parts.append(isCardio ? "\(t) min" : "\(t) set\(t == 1 ? "" : "s")") }
        if let last = gym.history(l.name).last(where: { $0.date < k })?.topSet {
            parts.append("last \(TBGymStore.kg(last.weight)) × \(last.reps)")
        }
        return parts.isEmpty ? "planned" : parts.joined(separator: " · ")
    }

    /// Plan a workout on the day from the active plan, or a blank one; with `replacing`, swaps the one planned.
    private func planMenu(_ d: Date, key k: String, replacing: Bool) -> some View {
        Menu {
            if let plan = gym.activePlan {
                ForEach(Array(plan.days.enumerated()), id: \.offset) { i, day in
                    Button(day.name) {
                        if replacing { gym.setWorkout([], on: d) }
                        // Only today's start moves the plan on; a day planned ahead moves it once trained.
                        gym.startPlanDay(i, on: d, advance: k == todayKey)
                    }
                }
            }
            Button { openDay = d } label: { Label("Blank workout", systemImage: "square.dashed") }
        } label: {
            Text(replacing ? "Change" : k > todayKey ? "Plan workout" : "Add workout")
        }
        .menuStyle(.button)
        .buttonStyle(TBPillButtonStyle(compact: true))
    }

    /// Copy an earlier day's exercises (as a plan: names and targets, no sets) onto this day.
    @ViewBuilder
    private func copyMenu(_ d: Date, key k: String) -> some View {
        let sources: [(key: String, date: Date)] = (1...7).compactMap { back in
            guard let date = Calendar.current.date(byAdding: .day, value: -back, to: d) else { return nil }
            let key = TBGymStore.key(date)
            return (gym.workouts[key] ?? []).contains(where: \.hasData) ? (key, date) : nil
        }
        if !sources.isEmpty && !(gym.workouts[k] ?? []).contains(where: \.hasData) {
            Menu {
                ForEach(sources, id: \.key) { src in
                    let logs = gym.workouts[src.key] ?? []
                    Button("\(src.date.formatted(.dateTime.weekday(.wide))) · \(dayLabel(src.key, logs, stripType(src.key, logs)))") {
                        let copied = logs.filter(\.hasData).map { l in
                            TBExerciseLog(name: l.name,
                                          target: l.cardio.isEmpty ? l.sets.count
                                                                   : Int(l.cardio.reduce(0) { $0 + $1.minutes }.rounded()),
                                          repLow: l.repLow, repHigh: l.repHigh, note: l.note)
                        }
                        gym.setWorkout(copied, on: d)
                    }
                }
            } label: { Text("Copy a day") }
            .menuStyle(.button)
            .buttonStyle(TBPillButtonStyle(compact: true))
        }
    }

    /// The day's type: automatic, or set by hand.
    @ViewBuilder
    private func typeMenu(_ k: String, current: TBDayType) -> some View {
        let types = TBDayTypeStore.shared
        if types.enabled {
            let auto = types.assignments[k] == nil
            Menu {
                Button { types.assignments[k] = nil } label: {
                    Label("Automatic", systemImage: auto ? "checkmark" : "arrow.uturn.backward")
                }
                ForEach(TBDayType.allCases) { t in
                    Button { types.assignments[k] = t } label: {
                        Label(t.title, systemImage: !auto && current == t ? "checkmark" : t.icon)
                    }
                }
            } label: { Text("Day type: \(current.letter)") }
            .menuStyle(.button)
            .buttonStyle(TBPillButtonStyle(compact: true))
        }
    }

    /// Working sets per muscle this week against the usual 10–20 a week for growth (amber under 10).
    @ViewBuilder
    private func muscleSets(_ keys: [String]) -> some View {
        let counts: [String: Int] = keys.reduce(into: [:]) { acc, k in
            for l in gym.workouts[k] ?? [] where !l.sets.isEmpty {
                let m = gym.exercise(l.name).muscle
                if m != "Cardio" { acc[m, default: 0] += l.sets.count }
            }
        }
        let planned = Set((gym.activePlan?.days ?? []).flatMap(\.items).map { gym.exercise($0.name).muscle })
        let shown = TBGymStore.muscles.filter { $0 != "Cardio" && (counts[$0] != nil || planned.contains($0)) }
        if !shown.isEmpty {
            let scale: CGFloat = 30
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Sets per muscle").font(.caption).foregroundColor(.tbMuted)
                    Spacer()
                    Text("aim 10–20").font(.caption).foregroundColor(.tbMuted)
                }
                ForEach(shown, id: \.self) { m in
                    let n = counts[m] ?? 0
                    let filled: CGFloat = min(CGFloat(n), scale) / scale
                    HStack(spacing: 8) {
                        Text(m).font(.caption).foregroundColor(.tbText).frame(width: 70, alignment: .leading)
                        GeometryReader { geo in
                            let w = geo.size.width
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.tbTrack)
                                Rectangle().fill(Color.tbProteinC.opacity(0.15))
                                    .frame(width: w * 10 / scale).offset(x: w * 10 / scale)
                                Capsule().fill(n >= 10 ? Color.tbProteinC : Color.tbGold)
                                    .frame(width: max(w * filled, n > 0 ? 6 : 0))
                            }
                        }
                        .frame(height: 7)
                        Text("\(n)").font(.caption).monospacedDigit().foregroundColor(.tbMuted).frame(width: 24, alignment: .trailing)
                    }
                }
            }
            .padding(.top, 14)
        }
    }

    /// New bests this week (an estimated 1-rep max above every earlier session).
    @ViewBuilder
    private func weekRecords(_ keys: [String]) -> some View {
        let week = Set(keys)
        let records = prList.filter { week.contains($0.date) }
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Records this week").font(.caption).foregroundColor(.tbMuted)
                ForEach(records.prefix(4)) { pr in
                    HStack(spacing: 6) {
                        Image(systemName: "trophy.fill").font(.system(size: 11)).foregroundColor(.tbGold)
                        Text(pr.name).font(.subheadline.weight(.semibold)).foregroundColor(.tbText).lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(TBGymStore.kg(pr.set.weight)) × \(pr.set.reps)").font(.subheadline).monospacedDigit()
                            .foregroundColor(.tbText)
                    }
                }
            }
            .padding(.top, 14)
        }
    }

    private func weekStat(_ label: String, _ value: String, delta: Double, unit: String) -> some View {
        let shown = unit.isEmpty ? String(Int(delta)) : tbNum((abs(delta) * 10).rounded() / 10)
        let text: String
        if abs(delta) < (unit.isEmpty ? 1 : 0.05) { text = "same as last wk" }
        else if unit.isEmpty { text = "\(delta > 0 ? "+" : "")\(shown) vs last wk" }
        else { text = "\(delta > 0 ? "+" : "−")\(shown)\(unit) vs last wk" }
        return VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundColor(.tbMuted)
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundColor(.tbText)
            Text(text).font(.caption).monospacedDigit().foregroundColor(delta > 0 ? .tbProteinC : .tbMuted).lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Heatmap

    static let weeks = 26
    private static var cardioColor: Color { StrandPalette.restGlow }

    /// Sets and cardio minutes per day.
    private var marks: [String: (sets: Int, cardio: Double)] {
        var out: [String: (sets: Int, cardio: Double)] = [:]
        for (k, logs) in gym.workouts {
            let sets = logs.reduce(0) { $0 + $1.sets.count }
            let cardio = logs.reduce(0.0) { $0 + $1.cardio.reduce(0) { $0 + $1.minutes } }
            if sets > 0 || cardio > 0 { out[k] = (sets, cardio) }
        }
        return out
    }

    private func color(_ m: (sets: Int, cardio: Double)?) -> Color {
        guard let m else { return Color.tbTrack }
        if m.sets >= 20 { return Color.tbGold }
        if m.sets >= 10 { return Color.tbGold.opacity(0.65) }
        if m.sets > 0 { return Color.tbGold.opacity(0.35) }
        return Self.cardioColor
    }

    private var heatmapCard: some View {
        let marks = self.marks
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                tbCaps("Training")
                Spacer()
                Text("\(Self.weeks) weeks").font(.caption).foregroundColor(.tbMuted)
            }
            TBDayHeatmap(weeks: Self.weeks, today: todayKey, selected: pickedDay,
                         color: { k in marks[k].map { color($0) } },
                         onTap: { k, _ in pickedDay = pickedDay == k ? nil : k })
                .padding(.top, 8)

            HStack(spacing: 12) {
                legend(Color.tbGold.opacity(0.35), "Light")
                legend(Color.tbGold.opacity(0.65), "Medium")
                legend(Color.tbGold, "Heavy")
                legend(Self.cardioColor, "Cardio")
            }
            .padding(.top, 8)

            Divider().overlay(Color.tbStroke).padding(.top, 12)
            if let pickedDay { dayDetail(pickedDay) } else { last30 }
        }
        .padding(16)
        .background(NoopPanelSurface(cornerRadius: 22))
    }

    private func legend(_ c: Color, _ t: String) -> some View { TBHeatLegend(color: c, label: t) }

    private var last30: some View {
        let cal = Self.calendar
        let start = cal.date(byAdding: .day, value: -29, to: Date()).map(TBGymStore.key) ?? todayKey
        let days = gym.workouts.filter { $0.key >= start && $0.key <= todayKey && $0.value.contains(where: \.hasData) }
        let sets = days.values.reduce(0) { $0 + $1.reduce(0) { $0 + $1.sets.count } }
        let prs = prList.filter { $0.date >= start }.count
        return VStack(alignment: .leading, spacing: 6) {
            tbCaps("Last 30 days")
            HStack(alignment: .top) {
                stat("\(days.count)", "days trained", .tbGold)
                stat(tbNum((Double(days.count) / 30 * 7 * 10).rounded() / 10), "per week", .tbText)
                stat("\(sets)", "sets", .tbText)
                stat("\(prs)", "PRs", .tbProteinC)
            }
        }
        .padding(.top, 10)
    }

    private func stat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundColor(color)
            Text(label).font(.caption).foregroundColor(.tbMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dayDetail(_ key: String) -> some View {
        let logs = (gym.workouts[key] ?? []).filter(\.hasData)
        let date = TBGymStore.dayFormat.date(from: key) ?? Date()
        let sets = logs.reduce(0) { $0 + $1.sets.count }
        let volume = logs.reduce(0.0) { $0 + $1.sets.reduce(0) { $0 + $1.weight * Double($1.reps) } }
        let cardio = logs.reduce(0.0) { $0 + $1.cardio.reduce(0) { $0 + $1.minutes } }
        let prNames = Set(prList.filter { $0.date == key }.map(\.name))
        let minutes = TBSessionTimer.elapsed(key).map { $0 / 60 }
        let hr = TBGymHRStore.shared.sessions[key]
        let parts: [String?] = [logs.isEmpty ? nil : workoutTitle(logs),
                    logs.isEmpty ? nil : "\(logs.count) exercise\(logs.count == 1 ? "" : "s")",
                    sets > 0 ? "\(sets) sets" : nil, sets > 0 ? TBGymStore.volumeText(volume) : nil,
                    cardio > 0 ? "\(TBGymStore.minutesText(cardio)) cardio" : nil,
                    minutes.flatMap { $0 >= 1 ? TBGymStore.minutesText($0) : nil },
                    hr.flatMap { h in h.avg.map { "♥ avg \($0) · max \(h.max)" } }]
        let line = parts.compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                        .font(.system(size: 16, weight: .semibold)).foregroundColor(.tbText)
                    Text(logs.isEmpty ? "Rest day" : line).font(.caption.weight(.medium)).monospacedDigit()
                        .foregroundColor(logs.isEmpty ? .tbMuted : .tbGold)
                }
                Spacer()
                Button { pickedDay = nil } label: { Image(systemName: "xmark").font(.footnote).foregroundColor(.tbMuted) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close day")
            }
            ForEach(logs) { l in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(l.name).font(.subheadline).foregroundColor(.tbText).lineLimit(1)
                    if prNames.contains(l.name) {
                        Text("PR").font(.system(size: 10, weight: .bold)).foregroundColor(.tbProteinC)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 5).fill(Color.tbProteinC.opacity(0.18)))
                    }
                    Spacer(minLength: 8)
                    Text(l.cardio.isEmpty ? TBGymStore.setsText(l.sets) : TBGymStore.cardioText(l.cardio))
                        .font(.caption).monospacedDigit().foregroundColor(.tbMuted).lineLimit(1)
                }
                .padding(.vertical, 5)
            }
            .padding(.top, 6)
            if !logs.isEmpty {
                HStack(spacing: 8) {
                    Button { openDay = date } label: { Text("Open this day").frame(maxWidth: .infinity) }
                        .buttonStyle(TBPillButtonStyle(compact: true))
                    if key != todayKey {
                        Button {
                            gym.repeatDay(key, on: Date())
                            openDay = Date()
                        } label: { Label("Repeat today", systemImage: "doc.on.doc").frame(maxWidth: .infinity) }
                            .buttonStyle(TBPillButtonStyle(compact: true))
                    }
                }
                .padding(.top, 10)
            }
        }
        .padding(.top, 10)
    }

    // MARK: PRs

    struct PR: Identifiable {
        let date: String
        let name: String
        let set: TBGymSet
        var id: String { "\(date)|\(name)" }
    }

    /// Every session whose best estimated 1-rep max beat all earlier sessions of that exercise, newest first.
    private var prList: [PR] {
        var out: [PR] = []
        for name in gym.trainedExercises where !gym.exercise(name).isCardio {
            var best = 0.0
            for s in gym.history(name) {
                if best > 0, s.bestE1rm > best + 0.01, let top = s.sets.max(by: { $0.e1rm < $1.e1rm }) {
                    out.append(PR(date: s.date, name: name, set: top))
                }
                best = max(best, s.bestE1rm)
            }
        }
        return out.sorted { $0.date > $1.date }
    }

    @ViewBuilder
    private var prCard: some View {
        let recent = Array(prList.prefix(5))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                tbCaps("Recent PRs").padding(.bottom, 4)
                ForEach(Array(recent.enumerated()), id: \.element.id) { i, pr in
                    HStack(spacing: 8) {
                        Text(pr.name).font(.subheadline.weight(.semibold)).foregroundColor(.tbText).lineLimit(1)
                        Spacer(minLength: 8)
                        Text("\(TBGymStore.kg(pr.set.weight)) × \(pr.set.reps)").font(.subheadline).monospacedDigit()
                            .foregroundColor(.tbText)
                        Text(TBGymStore.dayFormat.date(from: pr.date)?.formatted(.dateTime.day().month(.abbreviated)) ?? pr.date)
                            .font(.caption).foregroundColor(.tbMuted).frame(width: 48, alignment: .trailing)
                    }
                    .padding(.vertical, 7)
                    if i < recent.count - 1 { Divider().overlay(Color.tbStroke) }
                }
            }
            .padding(16)
            .background(NoopPanelSurface(cornerRadius: 22))
        }
    }
}
