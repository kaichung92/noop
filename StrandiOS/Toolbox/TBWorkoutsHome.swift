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

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.locale = .current
        return c
    }

    private var todayKey: String { TBGymStore.key(Date()) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                todayCard
                weekCard
                heatmapCard
                prCard
            }
            .padding(16)
        }
        .background(Color.tbBg)
        .navigationTitle("Workouts")
        .onAppear { refresh += 1 }
        .navigationDestination(item: $openDay) { d in
            TBGymView(day: d).environment(gym)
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
                    Button("Train anyway") { TBDayTypeStore.shared.assignments[todayKey] = nil }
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
                        Button { TBDayTypeStore.shared.assignments[todayKey] = .rest } label: { Label("Rest today", systemImage: "bed.double") }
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
        TBDayTypeStore.shared.assignments[todayKey] == .rest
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
        guard let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start,
              let s = cal.date(byAdding: .weekOfYear, value: offset, to: start) else { return [] }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: s) }
    }

    private var weekCard: some View {
        let days = weekKeys(offset: 0)
        let keys = days.map(TBGymStore.key)
        let now = totals(keys)
        let before = totals(weekKeys(offset: -1).map(TBGymStore.key))
        let target = gym.weeklyTarget
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                tbCaps("This week")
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
            HStack(spacing: 0) {
                ForEach(Array(days.enumerated()), id: \.offset) { i, d in
                    let k = keys[i]
                    let logs = gym.workouts[k] ?? []
                    let lifted = logs.contains { !$0.sets.isEmpty }
                    let cardio = !lifted && logs.contains { !$0.cardio.isEmpty }
                    let isToday = k == todayKey
                    // The day's diet type (T, R, L, C, F, H), so this strip reads like the Food screen's week.
                    let dayType: TBDayType? = TBDayTypeStore.shared.enabled
                        ? TBDayTypeStore.shared.type(on: k, today: TBDay.todayKey()).type : nil
                    Menu {
                        dayMenu(d, key: k, logs: logs)
                    } label: {
                        VStack(spacing: 4) {
                            Text(d.formatted(.dateTime.weekday(.narrow))).font(.caption2).foregroundColor(.tbMuted)
                            ZStack {
                                Circle().fill(lifted ? Color.tbGold : cardio ? Self.cardioColor
                                              : dayType.map { $0.color.opacity(0.18) } ?? Color.tbTrack)
                                if lifted || cardio {
                                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundColor(.tbOnGold)
                                } else if let dayType {
                                    Text(dayType.letter).font(.system(size: 12, weight: .bold, design: .rounded))
                                        .foregroundColor(dayType.color)
                                }
                                if isToday && !(lifted || cardio) {
                                    Circle().strokeBorder(dayType?.color ?? Color.tbGold, lineWidth: 1.2)
                                }
                            }
                            .frame(width: 28, height: 28)
                            // A workout added ahead and not trained yet.
                            Circle().fill(logs.isEmpty || lifted || cardio ? Color.clear : Color.tbGold)
                                .frame(width: 5, height: 5)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 8)
            planProgress(keys)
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

    /// A day's menu in the week strip: open its log, add a plan day (or a blank workout) to it, ahead of
    /// time too, and set its day type.
    @ViewBuilder
    private func dayMenu(_ d: Date, key k: String, logs: [TBExerciseLog]) -> some View {
        Section(d.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))) {
            if !logs.isEmpty {
                Button { openDay = d } label: { Label("Open log", systemImage: "list.bullet.clipboard") }
            }
            if let plan = gym.activePlan, !plan.days.isEmpty {
                Menu {
                    ForEach(Array(plan.days.enumerated()), id: \.offset) { i, day in
                        Button(day.name) {
                            // Only today's start moves the plan on; a day planned ahead moves it once trained.
                            gym.startPlanDay(i, on: d, advance: k == todayKey)
                            openDay = d
                        }
                    }
                    Button { openDay = d } label: { Label("Blank workout", systemImage: "square.dashed") }
                } label: {
                    Label(logs.isEmpty ? (k > todayKey ? "Plan a workout" : "Add a workout") : "Add from plan",
                          systemImage: "plus")
                }
            } else if logs.isEmpty {
                Button { openDay = d } label: {
                    Label(k > todayKey ? "Plan a workout" : "Add a workout", systemImage: "plus")
                }
            }
        }
        let types = TBDayTypeStore.shared
        if types.enabled {
            let current = types.type(on: k, today: TBDay.todayKey())
            Section("Day type") {
                Button { types.assignments[k] = nil } label: {
                    Label("Automatic", systemImage: current.auto ? "checkmark" : "arrow.uturn.backward")
                }
                ForEach(TBDayType.allCases) { t in
                    Button { types.assignments[k] = t } label: {
                        Label(t.title, systemImage: !current.auto && current.type == t ? "checkmark" : t.icon)
                    }
                }
            }
        }
    }

    /// The active plan's days: done this week (a workout matched it), next, or still to come.
    @ViewBuilder
    private func planProgress(_ keys: [String]) -> some View {
        if let plan = gym.activePlan, !plan.days.isEmpty {
            let done = Set(keys.compactMap { k in gym.workouts[k].flatMap { gym.planDayIndex(matching: $0) } })
            let next = gym.nextPlanDay
            VStack(alignment: .leading, spacing: 6) {
                Text("Plan · \(plan.title)").font(.caption).foregroundColor(.tbMuted)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(plan.days.enumerated()), id: \.offset) { i, d in
                            let isDone = done.contains(i)
                            HStack(spacing: 4) {
                                if isDone { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                                Text(d.name + (i == next && !isDone ? " · next" : "")).lineLimit(1)
                            }
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(isDone ? .tbProteinC : .tbText)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Capsule().fill(isDone ? Color.tbProteinC.opacity(0.15) : Color.tbCardAlt))
                            .overlay {
                                if i == next && !isDone { Capsule().strokeBorder(Color.tbProteinC, lineWidth: 1) }
                            }
                        }
                    }
                }
            }
            .padding(.top, 14)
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
