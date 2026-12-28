import SwiftUI
import StrandDesign

// Today (fork): the day and the strap's battery on top, three equal rings, then a card each for calories and
// the workout, and one for the small numbers. Drawn in a cool grey (`NoopVisualStyle.today…`).

/// The page behind Today.
struct TBTodayBackground: View {
    var body: some View {
        LinearGradient(stops: [.init(color: NoopVisualStyle.todayTop, location: 0),
                               .init(color: NoopVisualStyle.todayMiddle, location: 0.34),
                               .init(color: NoopVisualStyle.todayBottom, location: 1)],
                       startPoint: .top, endPoint: .bottom)
    }
}

/// The day in the middle of Today's top row, with a step back and forward on either side.
struct TBTodayDaySwitcher: View {
    let title: String
    let canGoBack: Bool
    let canGoForward: Bool
    let step: (Int) -> Void
    let pick: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Day before", on: canGoBack) { step(1) }
            Button(action: pick) {
                Text(title).font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(NoopVisualStyle.todayText)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Picks a day")
            arrow("chevron.right", "Day after", on: canGoForward) { step(-1) }
        }
    }

    private func arrow(_ icon: String, _ label: String, on: Bool, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                .foregroundStyle(NoopVisualStyle.todayMuted)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!on)
        .opacity(on ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

// MARK: - The rings

/// Three rings the same size. A tap on a ring opens its trend; a tap on its name, how it is scored.
struct TBTodayRings: View {
    let scores: [TBScore]
    /// What Charge is standing on ("Calibrating", "Last night"), when it isn't last night's full score.
    var note: String? = nil
    let animated: Bool

    var body: some View {
        VStack(spacing: 8) {
            ViewThatFits(in: .horizontal) {
                row(size: 104)
                row(size: 92)  // narrower phones
            }
            if let note {
                Text(note).font(.system(size: 13, design: .rounded)).foregroundStyle(NoopVisualStyle.todayMuted)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private func row(size: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(scores.enumerated()), id: \.offset) { i, score in
                if i > 0 { Spacer(minLength: 8) }
                VStack(spacing: 2) {
                    NavigationLink(value: score.route) { TBScoreRing(score: score, size: size, animated: animated) }
                        .buttonStyle(LiquidPressStyle())
                        .accessibilityLabel("\(score.label), \(score.spoken)")
                        .accessibilityHint("Opens the trend and readings")
                    name(score)
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private func name(_ score: TBScore) -> some View {
        Button(action: score.explain) {
            HStack(spacing: 3) {
                Text(score.label).font(.system(size: 15, weight: .semibold, design: .rounded))
                    .foregroundStyle(NoopVisualStyle.todayText)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(NoopVisualStyle.todayMuted)
            }
            .frame(minWidth: 70, minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("How \(score.label) is scored")
    }
}

/// One score as a ring that sweeps to its share while the number counts up, once, when the page opens.
private struct TBScoreRing: View {
    let score: TBScore
    let size: CGFloat
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    @State private var level = 0.0

    var body: some View {
        ZStack {
            Circle().inset(by: 4).stroke(NoopVisualStyle.todayInset, lineWidth: 8)
            Circle().inset(by: 4)
                .trim(from: 0, to: level)
                .stroke(score.tint, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                // A round cap on nothing would still draw a dot.
                .opacity(level > 0 ? 1 : 0)
            Group {
                if score.value != nil {
                    CountUpNumber(value: level * score.top, font: StrandFont.rounded(number, weight: .bold), decimals: score.decimals)
                } else {
                    Text("–").font(StrandFont.rounded(number, weight: .bold))
                }
            }
            .foregroundStyle(NoopVisualStyle.todayText)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, 14)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .onAppear(perform: sweep)
        .onChange(of: score.share) { _, _ in sweep() }
        .onChange(of: animated) { _, _ in sweep() }
    }

    /// "100" and "13.2" don't fit at the size of "71".
    private var number: CGFloat { size * (score.spoken.count > 3 ? 0.28 : 0.33) }

    private func sweep() {
        if animated && !motion.poseStill(reduceMotion) {
            withAnimation(.easeOut(duration: 0.9)) { level = score.share }
        } else {
            level = score.share
        }
    }
}

// MARK: - The cards

extension View {
    /// A card on Today.
    func tbTodayCard(opacity: Double = 1) -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopPanelSurface(cornerRadius: 22, surfaceOpacity: opacity))
    }
}

/// A card's name, with something small to say on the right.
private struct TBTodayCardHead<Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 15, weight: .semibold, design: .rounded)).foregroundStyle(NoopVisualStyle.todayText)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing()
                .font(.system(size: 14, weight: .medium, design: .rounded)).monospacedDigit()
                .foregroundStyle(NoopVisualStyle.todayMuted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(minHeight: 20)
    }
}

/// A figure and its word, "58 min", with the figure standing out. `before` puts the word first.
private func tbFigure(_ value: String, _ word: String, before: Bool = false) -> Text {
    let v = Text(value).fontWeight(.semibold).foregroundColor(NoopVisualStyle.todayText)
    return before ? Text(word + " ") + v : v + Text(" " + word)
}

/// The one filled button on Today.
struct TBTodayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .semibold, design: .rounded))
            .foregroundStyle(NoopVisualStyle.todayOnButton)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Capsule().fill(NoopVisualStyle.todayButton))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .contentShape(Capsule())
    }
}

/// A quieter button on Today's cards.
private struct TBTodayQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(NoopVisualStyle.todayText)
            .padding(.horizontal, 18)
            .frame(minHeight: 44)
            .background(Capsule().fill(NoopVisualStyle.todayInset))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .contentShape(Capsule())
    }
}

// MARK: Calories

/// Calories on Today: what is left to eat, the day's meals along the bar, and Snap and Add. Opens Calories. A
/// day gone by says what was eaten and burned.
struct TBTodayCaloriesCard: View {
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    /// The day shown; nil is today.
    var day: String? = nil
    var surfaceOpacity: Double = 1
    @State private var food = TBCalorieStore.shared
    @State private var bodyStore = TBBodyStore.shared

    var body: some View {
        let data = TBEnergyData(repo: repo, profile: profile, food: food, bodyStore: bodyStore)
        let t = data.today()
        let burn = data.targetBurn(t, calibration: data.calibration())
        let planned = TBDayPlanner(data: data).day(t.day)
        let deficit = planned?.displayDeficit(burn: burn) ?? TBEnergyTarget.deficit
        let past = day.flatMap(TBDay.date).map { data.energy(on: $0) }
        let shown = past ?? t
        let entries = food.entries(TBDay.date(shown.day) ?? TBDay.todayDate(repo))
        let protein = entries.reduce(0) { $0 + ($1.protein ?? 0) }
        let words = TBTodayCalories(
            eaten: shown.inKcal ?? 0,
            target: past == nil && t.projectedOutKcal > 0 ? burn - deficit : nil,
            fasting: past == nil && planned?.isFast == true, open: past == nil && planned?.isOpen == true,
            past: past != nil,
            meals: TBMeal.allCases.map { meal in
                (meal.title, entries.filter { $0.mealOrDefault == meal }.reduce(0) { $0 + $1.kcal })
            })
        content(words, burned: shown.source == .none ? nil : shown.outKcal, protein: protein,
                fasted: past == nil && planned?.isFast == true ? TBFasting.hours() : nil)
            // The Calories widget shows the same figures: keep it on them.
            .task(id: "\(t.day)|\(Int(t.inKcal ?? 0))|\(Int(t.outKcal))|\(Int(burn - deficit))|\(Int(protein))|\(repo.days.count)|\(planned?.type.rawValue ?? "")") {
                await TBAppleCalories.shared.refresh(repo)
                TBCaloriesWidgetPublisher.publish(data)
            }
    }

    private func content(_ words: TBTodayCalories, burned: Double?, protein: Double, fasted: Double?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TBTodayCardHead(title: "Calories") { Text(words.head) }
            HStack(alignment: .center, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(words.lead).font(.system(size: 40, weight: .bold, design: .rounded)).tracking(-0.8).monospacedDigit()
                        .foregroundStyle(words.over ? StrandPalette.statusCritical : NoopVisualStyle.todayText)
                        .contentTransition(.numericText())
                    Text(words.label).font(.system(size: 16, design: .rounded)).foregroundStyle(NoopVisualStyle.todayMuted)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                if day == nil {
                    log("Snap a meal", "camera", .snap)
                    log("Add food", "plus", .add)
                }
            }
            .padding(.top, 6)
            if !words.segments.isEmpty || words.target {
                TBMealBar(segments: words.segments).padding(.top, 12)
            }
            HStack(spacing: 12) {
                if let burned { tbFigure(tbFmt0(burned), "Burned", before: true) }
                if let fasted { tbFigure("\(Int(fasted)) h", "since you last ate") }
                Spacer(minLength: 0)
                tbFigure(tbFmt0(protein), "Protein", before: true) + Text(" of \(tbFmt0(food.proteinGoal)) g")
            }
            .font(.system(size: 14, design: .rounded)).monospacedDigit()
            .foregroundStyle(NoopVisualStyle.todayMuted)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .padding(.top, 12)
        }
        .tbTodayCard(opacity: surfaceOpacity)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture(perform: open)
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open Calories", open)
    }

    private func open() { TBToolboxRouter.shared.open(day.map { .foodDay($0) } ?? .food) }

    private func log(_ label: String, _ icon: String, _ action: TBFoodLinkAction) -> some View {
        Button { TBFoodLinkRouter.shared.pending = action } label: {
            Image(systemName: icon).font(.system(size: 18, weight: .medium))
                .foregroundStyle(NoopVisualStyle.todayText)
                .frame(width: 44, height: 44)
                .background(Circle().fill(NoopVisualStyle.todayInset))
                .contentShape(Circle())
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel(label)
    }
}

/// The words and the bar on Today's Calories card, from plain numbers.
struct TBTodayCalories: Equatable {
    struct Segment: Equatable {
        let name: String
        /// Where it starts and how long it is, as shares of the bar.
        let start: Double
        let share: Double
    }

    /// "1,166 of 2,150 eaten"
    let head: String
    /// The big number, and what it counts.
    let lead: String
    let label: String
    let over: Bool
    /// There is a target, so an empty bar means something.
    let target: Bool
    let segments: [Segment]

    /// `target` nil when NOOP has no burn to work one out from. `open` is a cheat day: no limit.
    init(eaten: Double, target: Double?, fasting: Bool = false, open: Bool = false, past: Bool = false,
         meals: [(String, Double)] = []) {
        let limit = fasting || open || past ? nil : target.flatMap { $0 > 0 ? $0 : nil }
        self.target = limit != nil
        if let limit {
            let left = limit - eaten
            over = left < -0.5
            lead = tbFmt0(abs(left))
            label = over ? "kcal over" : "kcal left"
            head = "\(tbFmt0(eaten)) of \(tbFmt0(limit)) eaten"
        } else {
            over = false
            lead = tbFmt0(eaten)
            label = "kcal eaten"
            head = fasting ? "Fast day" : open ? "No limit today" : ""
        }
        // Past the target the bar is the food itself, so it never runs off its end.
        let whole = max(limit ?? 0, meals.reduce(0) { $0 + $1.1 })
        var from = 0.0, out: [Segment] = []
        for (name, kcal) in meals where kcal > 0 && whole > 0 {
            out.append(Segment(name: name, start: from, share: kcal / whole))
            from += kcal / whole
        }
        segments = out
    }

    /// The segments whose names fit under a bar this wide: each starts under its own segment, and one that
    /// would run into the name before it, or off the end, is left out.
    static func labelled(_ segments: [Segment], width: Double, perLetter: Double = 7.2) -> [Segment] {
        var free = 0.0
        return segments.filter { s in
            let x = s.start * width, length = Double(s.name.count) * perLetter
            guard x >= free, x + length <= width else { return false }
            free = x + length + 8
            return true
        }
    }
}

/// The day's meals along one bar, their names under it.
private struct TBMealBar: View {
    let segments: [TBTodayCalories.Segment]

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            VStack(alignment: .leading, spacing: 7) {
                ZStack(alignment: .leading) {
                    Rectangle().fill(NoopVisualStyle.todayInset)
                    ForEach(Array(segments.enumerated()), id: \.offset) { i, s in
                        // A gap between meals, not after the last.
                        Rectangle().fill(StrandPalette.accent)
                            .frame(width: max(1, s.share * width - (i < segments.count - 1 ? 3 : 0)))
                            .offset(x: s.start * width)
                    }
                }
                .frame(height: 12)
                .clipShape(Capsule())
                ZStack(alignment: .topLeading) {
                    ForEach(Array(TBTodayCalories.labelled(segments, width: Double(width)).enumerated()), id: \.offset) { _, s in
                        Text(s.name).font(.system(size: 13, design: .rounded)).foregroundStyle(NoopVisualStyle.todayMuted)
                            .fixedSize()
                            .offset(x: s.start * width)
                    }
                }
            }
        }
        .frame(height: segments.isEmpty ? 12 : 37)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(segments.isEmpty ? "Nothing eaten yet" : "Eaten at " + segments.map(\.name).joined(separator: ", "))
    }
}

// MARK: Workout

/// The workout on Today: the plan's days to choose from until it is started, then how far along it is, then
/// what it came to. Nothing to press on a holiday.
struct TBTodayWorkoutCard: View {
    let day: TBHubDay
    var surfaceOpacity: Double = 1
    @State private var gym = TBGymStore.shared
    @Environment(\.scenePhase) private var scenePhase
    /// The plan day tapped, by name; nil is the one that's next.
    @State private var picked: String?
    /// Bumped on coming back, so what is kept outside the store (the session's clock) is read again.
    @State private var visits = 0

    var body: some View {
        let _ = visits
        let workout = TBHubWorkout(day, gym: gym)
        VStack(alignment: .leading, spacing: 0) {
            TBTodayCardHead(title: "Workout") { if day.isToday { week } }
            state(workout)
        }
        .tbTodayCard(opacity: surfaceOpacity)
        .onAppear { visits += 1 }
        .onChange(of: scenePhase) { _, phase in if phase == .active { visits += 1 } }
        .onChange(of: gym.nextPlanDay) { _, _ in picked = nil }
    }

    @ViewBuilder
    private func state(_ workout: TBHubWorkout) -> some View {
        switch workout.state {
        case .next(let next): choose(next)
        case .planned: ready(workout)
        case .inProgress: going(workout)
        case .done: done(workout)
        case .rest:
            title("Rest day")
            if let next = gym.planDay(at: gym.nextPlanDay), day.isToday { line("\(next.name) is next.") }
            if day.isToday {
                Button("Train anyway") { TBDayTypeStore.shared.trainAnyway(on: day.key) }
                    .buttonStyle(TBTodayQuietButtonStyle()).padding(.top, 12)
            }
        case .holiday:
            title("You're on holiday")
            line(TBTodayWorkoutText.holiday(next: gym.planDay(at: gym.nextPlanDay)?.name,
                                            back: TBDayTypeStore.shared.holidayEnd(from: day.key).flatMap(TBDay.date)))
        case .empty:
            title(day.isToday ? "No workout yet" : "No workout")
            if day.isToday {
                line("Follow a plan and its days show here to pick from.")
                HStack(spacing: 8) {
                    Button("Workouts and plans") { TBToolboxRouter.shared.open(.gym) }
                    Button("Start empty", action: openLog)
                }
                .buttonStyle(TBTodayQuietButtonStyle()).padding(.top, 12)
            }
        }
    }

    // ── Before ──

    @ViewBuilder
    private func choose(_ next: Int) -> some View {
        let days = gym.activePlan?.days ?? []
        let i = days.firstIndex { $0.name == picked } ?? next
        TBPlanDayPicker(selected: i, look: .today) { picked = days[$0].name } other: { others }
            .padding(.top, 12)
        if days.indices.contains(i) {
            TBPlanDayLines(day: days[i], look: .today).padding(.top, 12)
            Button(TBTodayWorkoutText.start(days[i].name, minutes: gym.usualMinutes(days[i]))) {
                // The session clock starts with the first logged set, not here.
                gym.startPlanDay(i, on: logDate)
                picked = nil
                openLog()
            }
            .buttonStyle(TBTodayButtonStyle()).padding(.top, 14)
        }
    }

    /// Already on the log with nothing done yet: a tap on another day swaps it there.
    @ViewBuilder
    private func ready(_ workout: TBHubWorkout) -> some View {
        let on = gym.planDayIndex(covering: Set(workout.logs.map(\.name)))
        if day.isToday, gym.activePlan?.days.isEmpty == false {
            TBPlanDayPicker(selected: on, look: .today) { gym.startPlanDay($0, on: logDate(workout)) } other: { others }
                .padding(.top, 12)
        } else {
            title(gym.workoutTitle(workout.logs))
        }
        TBPlanDayLines(day: TBPlanDay(name: "", items: workout.logs.map { gym.planItem($0) }),
                       look: .today)
            .padding(.top, 12)
        if day.isToday {
            Button("Open \(gym.workoutTitle(workout.logs))") { openLog(workout) }
                .buttonStyle(TBTodayButtonStyle()).padding(.top, 14)
        }
    }

    @ViewBuilder
    private var others: some View {
        Button("Empty workout", systemImage: "square.dashed") {
            gym.dropPlanned(on: logDate)
            openLog()
        }
        Menu {
            ForEach(gym.allExercises.filter(\.isCardio)) { e in
                Button(e.name) {
                    gym.dropPlanned(on: logDate)
                    gym.addToWorkout(e.name, on: logDate)
                    openLog()
                }
            }
        } label: { Label("Cardio", systemImage: "figure.run") }
        Button("Rest day", systemImage: "bed.double") {
            gym.dropPlanned(on: logDate)
            TBDayTypeStore.shared.assignments[day.key] = .rest
        }
        if let next = gym.planDay(at: gym.nextPlanDay), gym.workout(logDate).isEmpty {
            Button("Skip \(next.name)", systemImage: "forward.end") { gym.skipPlanDay() }
        }
    }

    // ── During and after ──

    @ViewBuilder
    private func going(_ workout: TBHubWorkout) -> some View {
        let sets = workout.logs.reduce(0) { $0 + $1.sets.count }
        title(gym.workoutTitle(workout.logs))
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let clock = !TBSessionTimer.running(workout.key, now: ctx.date) ? nil
                : TBSessionTimer.paused(workout.key, now: ctx.date) ? "paused"
                : TBSessionTimer.elapsed(workout.key, now: ctx.date).map(TBSessionTimer.clock)
            line(["\(workout.doneCount) of \(workout.logs.count) exercises", sets > 0 ? "\(sets) set\(sets == 1 ? "" : "s")" : nil, clock]
                .compactMap { $0 }.joined(separator: ", "))
                .monospacedDigit()
        }
        Button("Continue") { openLog(workout) }.buttonStyle(TBTodayButtonStyle()).padding(.top, 14)
    }

    private func done(_ workout: TBHubWorkout) -> some View {
        let logs = workout.logs.filter(\.hasData)
        let sets = logs.reduce(0) { $0 + $1.sets.count }
        let date = TBDay.date(workout.key) ?? Date()
        let shown = 3
        return Button { openLog(workout) } label: {
            VStack(alignment: .leading, spacing: 0) {
                title("\(gym.workoutTitle(workout.logs)), done")
                VStack(spacing: 5) {
                    ForEach(logs.prefix(shown)) { TBResultLine(name: $0.name, result: gym.resultNote($0, on: date), look: .today) }
                    if logs.count > shown {
                        Text("and \(logs.count - shown) more").font(.system(size: 14, design: .rounded))
                            .foregroundStyle(NoopVisualStyle.todayMuted).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.top, 9)
                HStack(spacing: 14) {
                    if let m = workout.minutes, m >= 1 { tbFigure("\(Int(m.rounded()))", "min") }
                    if sets > 0 { tbFigure("\(sets)", sets == 1 ? "set" : "sets") }
                    if let burn = TBSessionKcal.get(workout.key) { tbFigure(tbFmt0(burn.total), "kcal") }
                    Spacer(minLength: 0)
                    if day.isToday, let next = gym.planDay(at: gym.nextPlanDay) { tbFigure(next.name, "Next:", before: true) }
                }
                .font(.system(size: 14, design: .rounded)).monospacedDigit()
                .foregroundStyle(NoopVisualStyle.todayMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.top, 12)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the gym log")
    }

    // ── Bits ──

    /// "2 of 5 this week", with a dash for each.
    @ViewBuilder
    private var week: some View {
        let keys = TBDayPlanner.weekKeys(day.key)
        let done = gym.totals(keys).sessions, target = TBDayTypeStore.shared.sessionTarget(in: keys)
        if target == 0 {
            Text(done > 0 ? "\(done) this week" : "Off this week")
        } else {
            HStack(spacing: 8) {
                Text("\(done) of \(target) this week")
                HStack(spacing: 5) {
                    ForEach(0..<min(target, 7), id: \.self) { i in
                        Capsule().fill(i < done ? NoopVisualStyle.workout : NoopVisualStyle.todayInset).frame(width: 18, height: 6)
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 28, weight: .bold, design: .rounded)).tracking(-0.3)
            .foregroundStyle(NoopVisualStyle.todayText)
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.top, 5)
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.system(size: 15, design: .rounded)).foregroundStyle(NoopVisualStyle.todayMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 4)
    }

    /// A workout started now goes on the date on the clock, whatever day NOOP is still on.
    private var logDate: Date { TBDay.date(day.isToday ? day.clock : day.key) ?? Date() }
    private func logDate(_ workout: TBHubWorkout) -> Date { TBDay.date(workout.key) ?? logDate }

    private func openLog() { TBToolboxRouter.shared.open(.gymLog) }
    private func openLog(_ workout: TBHubWorkout) {
        TBToolboxRouter.shared.open(workout.key == day.clock ? .gymLog : .gymDay(workout.key))
    }
}

/// The lines on Today's Workout card that are put together from parts.
enum TBTodayWorkoutText {
    /// "Start Push, about 60 min"
    static func start(_ name: String, minutes: Int) -> String {
        "Start \(name)" + (minutes > 0 ? ", about \(minutes) min" : "")
    }

    /// "Nothing due. Push is next, from 4 Jan."
    static func holiday(next: String?, back: Date?) -> String {
        guard let next else { return "Nothing due." }
        return "Nothing due. \(next) is next" + (back.map { ", from \($0.formatted(.dateTime.day().month(.abbreviated)))" } ?? "") + "."
    }
}

// MARK: Small numbers

/// One of the small numbers at the bottom, and where a tap on it goes.
struct TBTodayNumber: Identifiable {
    let value: String
    let name: String
    /// Nil opens the Toolbox's Body screen.
    var route: TabRoute? = nil
    var id: String { name }
}

/// Weight, HRV and resting heart rate side by side on one card.
struct TBTodayNumbersCard: View {
    let numbers: [TBTodayNumber]
    var surfaceOpacity: Double = 1

    var body: some View {
        HStack(spacing: 8) {
            ForEach(numbers) { n in
                if let route = n.route {
                    NavigationLink(value: route) { column(n) }
                } else {
                    Button { TBToolboxRouter.shared.open(.body) } label: { column(n) }
                }
            }
        }
        .buttonStyle(.plain)
        .tbTodayCard(opacity: surfaceOpacity)
    }

    private func column(_ n: TBTodayNumber) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(n.value).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(NoopVisualStyle.todayText)
            Text(n.name).font(.system(size: 13, design: .rounded)).foregroundStyle(NoopVisualStyle.todayMuted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
