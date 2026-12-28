import SwiftUI
import Charts
import StrandDesign

private func tbParseNumber(_ s: String) -> Double? {
    Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
}

// MARK: - Shared bits

/// Pill buttons in the NOOP style: the accent fill for the main action, a raised surface otherwise.
struct TBPillButtonStyle: ButtonStyle {
    var prominent = false
    var compact = false
    /// The fill when prominent (red for a delete).
    var fill: Color = .tbGold

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 13 : 15, weight: .semibold))
            .foregroundStyle(prominent ? Color.tbOnGold : Color.tbText)
            .padding(.horizontal, compact ? 12 : 16)
            .padding(.vertical, compact ? 7 : 11)
            .background(Capsule().fill(prominent ? fill : Color.tbCardAlt))
            .overlay(Capsule().strokeBorder(prominent ? Color.clear : Color.tbStroke, lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.85 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .contentShape(Capsule())
    }
}

/// A small spaced-caps label, e.g. "UP NEXT".
func tbCaps(_ text: String, _ color: Color = .tbMuted) -> some View {
    Text(text.uppercased())
        .font(.system(size: 10.5, weight: .semibold))
        .tracking(0.8)
        .foregroundColor(color)
}

/// Shared day switcher: ‹ Today · Sat 29 Nov ›
struct TBDayNav: View {
    @Binding var day: Date

    var body: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(TBPillButtonStyle(compact: true))
            Spacer()
            Text(title).font(.headline)
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(TBPillButtonStyle(compact: true))
                .disabled(atLimit)
                .opacity(atLimit ? 0.4 : 1)
        }
    }

    private var title: String {
        let nice = day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if Calendar.current.isDateInToday(day) { return "Today · \(nice)" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday · \(nice)" }
        if Calendar.current.isDateInTomorrow(day) { return "Tomorrow · \(nice) · plan" }
        return day > Date() ? "\(nice) · plan" : nice
    }

    /// Days can be planned up to two weeks ahead.
    private static let planAhead = 14
    private var limit: Date { Calendar.current.date(byAdding: .day, value: Self.planAhead, to: Date()) ?? Date() }
    private var atLimit: Bool { Calendar.current.date(byAdding: .day, value: 1, to: day).map { $0 > limit } ?? true }

    private func shift(_ days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day), next <= limit else { return }
        day = next
    }
}

// MARK: - Gym home

/// A set being added (`index` nil) or edited.
struct TBSetEdit: Identifiable {
    let name: String
    let index: Int?
    var id: String { "\(name)#\(index ?? -1)" }
}

/// The day's workout. The exercise you're on is shown big; the rest are one line each, ticked when done.
/// Logging a set starts the rest timer, and once an exercise's planned sets are done the next one comes up.
struct TBGymView: View {
    @Environment(TBGymStore.self) private var gym
    @State private var day: Date
    /// The exercise brought up by hand; nil = the first one still to do.
    @State private var focus: String?
    /// Exercises moved on from with Next (or done before coming back to the day).
    @State private var finished: Set<String> = []
    @State private var sheet: Sheet?
    @State private var setEdit: TBSetEdit?
    @State private var cardioEdit: TBSetEdit?
    @State private var progressFor: String?
    /// The plan day tapped on an empty day, by name; nil is the one that's next.
    @State private var picked: String?
    @State private var confirmFinish = false
    @State private var savingPlan = false
    @State private var planName = ""
    /// Bumped after each logged set, for the haptic.
    @State private var logged = 0

    enum Sheet: String, Identifiable {
        case addExercise, plans, importData, rest
        var id: String { rawValue }
    }

    private var coach: TBRestCoach { TBRestCoach.shared }

    init(day: Date = Date()) { _day = State(initialValue: day) }

    private var dayKey: String { TBGymStore.key(day) }
    private var isToday: Bool { Calendar.current.isDateInToday(day) }
    private var logs: [TBExerciseLog] { gym.workout(day) }

    var body: some View {
        let current = self.current
        List {
            VStack(spacing: 4) {
                if !logs.isEmpty { workoutName.padding(.bottom, 6) }
                TBDayNav(day: $day)
                Text(summary).font(.caption).monospacedDigit().foregroundColor(.tbMuted)
            }
            .tbGymRow()

            if isToday { TBGymHeartStrip(dayKey: dayKey).tbGymRow() }

            if logs.isEmpty {
                Group {
                    if isToday { planCard } else {
                        Text("Nothing logged on this day.").font(.subheadline).foregroundColor(.tbMuted)
                            .frame(maxWidth: .infinity).padding(.vertical, 20)
                    }
                }
                .tbGymRow()
            }

            // The workout as a timeline: done exercises one line each, the one you're on opened up, the
            // rest one line each below.
            ForEach(Array(logs.enumerated()), id: \.element.id) { i, l in
                timelineRow(l, index: i, isCurrent: l.name == current?.name)
            }
            .onMove { gym.move(from: $0, to: $1, on: day) }

            if !logs.isEmpty && current == nil { allDoneCard.tbGymRow() }

            addButtons.tbGymRow()
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(TBPageBackground())
        .safeAreaInset(edge: .bottom) {
            TBGymSessionBar { confirmFinish = true }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: logged)
        // The tab bar would cover the session bar and the Log button; it comes back on leaving.
        .toolbar(.hidden, for: .tabBar)
        .navigationTitle("Gym log")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { progressFor = current?.name ?? logs.first?.name ?? gym.trainedExercises.first ?? "" } label: {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                }
                .accessibilityLabel("Progress")
                NavigationLink { TBGymHistoryView().environment(gym) } label: { Image(systemName: "list.bullet") }
                    .accessibilityLabel("History")
                Button { sheet = .importData } label: { Image(systemName: "square.and.arrow.down") }
                    .accessibilityLabel("Import from Android Toolbox")
            }
        }
        .navigationDestination(item: $progressFor) { name in
            TBGymProgressView(initial: name).environment(gym)
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .addExercise: TBExercisePickerView(day: day).environment(gym)
            case .plans: TBPlansView().environment(gym)
            case .importData: TBImportView()
            case .rest: TBRestSettingsView()
            }
        }
        .sheet(item: $setEdit) { e in setSheet(e) }
        .sheet(item: $cardioEdit) { e in cardioSheet(e) }
        .alert("Finish workout", isPresented: $confirmFinish) {
            Button("Finish workout") {
                let today = TBGymStore.key(Date())
                TBSessionTimer.finish(today)
                TBRestTimer.stop()
                TBRestCoach.shared.stop()
                Task { await TBSessionKcal.refresh(today) }
            }
            Button("Keep going", role: .cancel) {}
        } message: {
            Text(finishMessage)
        }
        .alert("Save as plan", isPresented: $savingPlan) {
            TextField("Plan name", text: $planName)
            Button("Save") { savePlan() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves today's exercises and set counts as a plan you can start again.")
        }
        .onAppear {
            loadDay()
            TBRestCoach.shared.gymLogVisible(true)
            TBTabBarVisibility.shared.hide("gym")
        }
        .onDisappear {
            TBRestCoach.shared.gymLogVisible(false)
            TBTabBarVisibility.shared.show("gym")
        }
        .onChange(of: dayKey) { _, _ in loadDay() }
        .onChange(of: finished) { _, names in TBGymFinished.set(names, dayKey) }
    }

    // MARK: State

    /// Coming back to a day: everything before the last exercise with something logged counts as done.
    private func loadDay() {
        focus = nil
        let l = logs
        let lastLogged = l.lastIndex(where: \.hasData) ?? 0
        finished = TBGymFinished.get(dayKey).union(l.prefix(lastLogged).filter(\.hasData).map(\.name))
    }

    /// Whether `l` has reached its planned sets (weights) or minutes (cardio, or any entry without a plan).
    private func reachedTarget(_ l: TBExerciseLog) -> Bool { TBGymFinished.reachedTarget(l) }

    private func isDone(_ l: TBExerciseLog) -> Bool { finished.contains(l.name) || reachedTarget(l) }

    /// The exercise brought up, else the first one still to do; nil once everything's done.
    private var current: TBExerciseLog? {
        logs.first { $0.name == focus } ?? logs.first { !isDone($0) }
    }

    /// The next exercise still to do after `l` (or before it, if those are left).
    private func nextAfter(_ l: TBExerciseLog) -> TBExerciseLog? {
        let all = logs
        guard let i = all.firstIndex(where: { $0.name == l.name }) else { return nil }
        return (Array(all[(i + 1)...]) + Array(all[..<i])).first { $0.name != l.name && !isDone($0) }
    }

    /// Done with `l`: tick it off and bring up the next one.
    private func moveOn(_ l: TBExerciseLog) {
        finished.insert(l.name)
        focus = nextAfter(l)?.name
    }

    /// After logging on `l`: it stays up until its planned sets are done, then the next comes up.
    /// `before` = it had already reached them.
    private func afterLog(_ l: TBExerciseLog, before: Bool) {
        if isToday {
            TBGymPause.resume()
            TBSessionTimer.touch(dayKey)
        }
        logged += 1
        if !before && reachedTarget(l) {
            finished.insert(l.name)
            focus = nextAfter(l)?.name
        } else {
            focus = l.name
        }
    }

    private func entry(_ name: String) -> TBExerciseLog { logs.first { $0.name == name } ?? TBExerciseLog(name: name) }

    private func addSet(_ set: TBGymSet, to name: String) {
        var l = entry(name)
        let before = reachedTarget(l)
        l.sets.append(set)
        gym.update(l, on: day)
        if isToday {
            TBGymPause.resume()
            TBRestTimer.start(after: "\(name) · set \(l.sets.count)")
            TBRestCoach.shared.setLogged(exercise: name, setIndex: l.sets.count - 1,
                                         repLow: l.repLow ?? gym.exercise(name).repLow)
        }
        afterLog(l, before: before)
    }

    // MARK: Cards

    // The timeline's row and the buttons under it are kept out of `body`: with both in it, Xcode 26 gives up
    // type-checking the screen.

    /// One exercise on the timeline.
    private func timelineRow(_ l: TBExerciseLog, index i: Int, isCurrent: Bool) -> some View {
        let done = isDone(l)
        let node: TBTimelineRail.Node = isCurrent ? .current : done ? (l.hasData ? .done : .skipped) : .upcoming
        return HStack(alignment: .top, spacing: 10) {
            TBTimelineRail(node: node, first: i == 0, last: i == logs.count - 1,
                           doneAbove: i > 0 && isDone(logs[i - 1]), doneBelow: node == .done || node == .skipped)
            card(l, index: i, isCurrent: isCurrent, done: done).padding(.vertical, isCurrent ? 6 : 2)
        }
        .tbTimelineRow()
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                finished.remove(l.name)
                gym.remove(l.name, on: day)
            } label: { Label("Remove", systemImage: "trash") }
            Button { progressFor = l.name } label: { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
                .tint(.tbGold)
        }
    }

    /// The workout's name over the log. With a plan it opens the plan's days, to change to another one: what is
    /// logged stays, the rest makes way.
    @ViewBuilder
    private var workoutName: some View {
        let name = Text(gym.workoutTitle(logs)).font(.system(size: 24, weight: .bold)).foregroundColor(.tbText)
            .lineLimit(1).minimumScaleFactor(0.7)
        if let plan = gym.activePlan, !plan.days.isEmpty {
            let on = gym.planDayIndex(covering: Set(logs.map(\.name)))
            Menu {
                ForEach(Array(plan.days.enumerated()), id: \.offset) { i, d in
                    Button { startDay(i) } label: {
                        Text(d.name)
                        Text(gym.planDayNote(i))
                        if i == on { Image(systemName: "checkmark") }
                    }
                }
                Button("Empty workout", systemImage: "square.dashed") {
                    gym.dropPlanned(on: day)
                    loadDay()
                }
            } label: {
                HStack(spacing: 6) {
                    name
                    Image(systemName: "chevron.down").font(.system(size: 15, weight: .semibold)).foregroundColor(.tbMuted)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Changes the workout")
        } else {
            name.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
    }

    private var addButtons: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Button { sheet = .addExercise } label: {
                    Label("Add exercise", systemImage: "plus").frame(maxWidth: .infinity)
                }
                .buttonStyle(TBPillButtonStyle(prominent: true))
                Button { sheet = .plans } label: { Label("Plans", systemImage: "list.bullet.clipboard") }
                    .buttonStyle(TBPillButtonStyle())
                Button { sheet = .rest } label: { Image(systemName: "timer") }
                    .buttonStyle(TBPillButtonStyle())
                    .accessibilityLabel("Rest timer and buzz")
            }
            if !logs.isEmpty {
                HStack {
                    Spacer()
                    Button {
                        planName = defaultPlanName
                        savingPlan = true
                    } label: { Label("Save as plan", systemImage: "square.and.arrow.down") }
                        .buttonStyle(TBPillButtonStyle(compact: true))
                }
            }
        }
    }

    @ViewBuilder
    private func card(_ l: TBExerciseLog, index i: Int, isCurrent: Bool, done: Bool) -> some View {
        if isCurrent { focusCard(l, index: i) }
        else if done { doneCard(l) }
        else { upcomingCard(l, index: i) }
    }

    private func focusCard(_ l: TBExerciseLog, index i: Int) -> some View {
        let def = gym.exercise(l.name)
        return VStack(alignment: .leading, spacing: 0) {
            tbCaps("Exercise \(i + 1) of \(logs.count) · \(def.muscle)", .tbGold)
            Text(l.name).font(.system(size: 22, weight: .bold)).foregroundColor(.tbText).padding(.top, 3)
            if def.isCardio { cardioBody(l, def) } else { weightBody(l, def) }
            focusFooter(l)
        }
        .padding(16)
        .background(NoopPanelSurface(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.tbGold.opacity(0.75), lineWidth: 1))
        // One menu for the whole card. Inside a List row, iOS lifts the entire row on a long press and shows
        // a single menu, so a menu on each set row came up as one Edit/Delete for an unnamed set. This one
        // names every set; a tap on a set row still opens it directly.
        .contextMenu { focusMenu(l, def) }
    }

    @ViewBuilder
    private func focusMenu(_ l: TBExerciseLog, _ def: TBExerciseDef) -> some View {
        if def.isCardio {
            ForEach(Array(l.cardio.enumerated()), id: \.element.id) { j, b in
                Button { cardioEdit = TBSetEdit(name: l.name, index: j) } label: {
                    Label("Edit \(TBGymStore.boutText(b))", systemImage: "pencil")
                }
            }
        } else {
            let sp = isToday ? coach.spotted.flatMap { $0.exercise == l.name ? $0 : nil } : nil
            if let sp {
                if !sp.isLive {
                    Button { setEdit = TBSetEdit(name: l.name, index: nil) } label: {
                        Label("Log set \(l.sets.count + 1) with other numbers", systemImage: "pencil")
                    }
                }
                Button { coach.notASet() } label: { Label("Not a set", systemImage: "xmark.circle") }
            }
            ForEach(Array(l.sets.enumerated()), id: \.offset) { j, s in
                Button { setEdit = TBSetEdit(name: l.name, index: j) } label: {
                    Label("Edit set \(j + 1) · \(TBGymStore.kg(s.weight)) × \(s.reps)", systemImage: "pencil")
                }
            }
            if let last = l.sets.indices.last {
                Button(role: .destructive) { deleteSet(l.name, last) } label: {
                    Label("Delete set \(last + 1)", systemImage: "trash")
                }
            }
        }
    }

    @ViewBuilder
    private func weightBody(_ l: TBExerciseLog, _ def: TBExerciseDef) -> some View {
        let last = gym.lastSession(l.name, before: day)
        let best = gym.previousBest(l.name, before: day)
        let low = l.repLow ?? def.repLow, high = l.repHigh ?? def.repHigh
        let allDone = l.target.map { l.sets.count >= $0 } ?? false
        HStack(spacing: 10) {
            Text(l.target.map { allDone ? "All \($0) sets done" : "Set \(l.sets.count + 1) of \($0)" } ?? "Set \(l.sets.count + 1)")
                .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                .foregroundColor(allDone ? .tbProteinC : .tbText)
            if let t = l.target, max(t, l.sets.count) <= 10 { setDots(done: l.sets.count, planned: t) }
        }
        .padding(.top, 10)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            tbCaps("Aim")
            Text((TBGymStore.nextSet(def, last: last).map { "\(TBGymStore.kg($0.weight)) × " } ?? "") + "\(low)–\(high)")
                .font(.system(size: 16, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
        }
        .padding(.top, 8)
        Text(last.map { "Last time (\(shortDate($0.date))): \(TBGymStore.setsText($0.sets))" } ?? TBGymStore.suggestion(def, last: nil))
            .font(.caption).monospacedDigit().foregroundColor(.tbMuted).padding(.top, 3)
        if let note = l.note { Text(note).font(.caption).foregroundColor(.tbMuted).padding(.top, 3) }

        if !l.sets.isEmpty {
            Divider().overlay(Color.tbStroke).padding(.top, 10)
            let top = l.sets.map(\.e1rm).max() ?? 0
            ForEach(Array(l.sets.enumerated()), id: \.offset) { j, s in
                Button { setEdit = TBSetEdit(name: l.name, index: j) } label: {
                    HStack(spacing: 10) {
                        Text("\(j + 1)").font(.footnote).monospacedDigit().foregroundColor(.tbMuted).frame(width: 16, alignment: .leading)
                        Text("\(TBGymStore.kg(s.weight)) × \(s.reps)").font(.system(size: 16, weight: .semibold)).monospacedDigit()
                            .foregroundColor(.tbText)
                        if best > 0 && s.e1rm > best && s.e1rm == top { prBadge }
                        Spacer()
                        if let hr = TBGymHRStore.shared.set(dayKey, l.name, j) {
                            if let peak = hr.peak {
                                Text("♥\(peak)").font(.caption).monospacedDigit().foregroundColor(TBGymHeartStrip.heartColor)
                            }
                            if let r = hr.rest {
                                Text("rest \(TBSessionTimer.clock(TimeInterval(r)))").font(.caption).monospacedDigit().foregroundColor(.tbMuted)
                            }
                        } else {
                            Text("1RM \(Int(s.e1rm.rounded()))").font(.caption).monospacedDigit().foregroundColor(.tbMuted)
                        }
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Edit or delete this set")
            }
        }

        // A set heart rate spotted and you haven't logged: a live row while it runs, then a draft to tick.
        let sp = isToday ? coach.spotted.flatMap { $0.exercise == l.name ? $0 : nil } : nil
        if let sp {
            if l.sets.isEmpty { Divider().overlay(Color.tbStroke).padding(.top, 10) }
            spottedRow(sp, l)
        }

        if isToday, coach.rest != nil || sp?.isLive == true {
            let more: Bool = l.target.map { l.sets.count < $0 } ?? true
            let setLabel = l.target.map { "set \(l.sets.count + 1) of \($0)" } ?? "set \(l.sets.count + 1)"
            TBRecoveryPanel(readyLabel: more ? setLabel : (nextAfter(l)?.name ?? "finish up"))
                .padding(.top, 10)
        }

        HStack(spacing: 8) {
            if let sp, !sp.isLive, let lastSet = l.sets.last {
                // The draft's one-tap answer: the guess from the last set, or Edit for other numbers.
                Button { addSet(lastSet, to: l.name) } label: {
                    Text("✓ Log set \(l.sets.count + 1) · \(TBGymStore.kg(lastSet.weight)) × \(lastSet.reps)")
                        .lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
                }
                .buttonStyle(TBPillButtonStyle(prominent: true))
                Button("Edit") { setEdit = TBSetEdit(name: l.name, index: nil) }
                    .buttonStyle(TBPillButtonStyle())
            } else {
                Button { setEdit = TBSetEdit(name: l.name, index: nil) } label: {
                    Text("+ Log set \(l.sets.count + 1)").frame(maxWidth: .infinity)
                }
                .buttonStyle(TBPillButtonStyle(prominent: true))
                if let lastSet = l.sets.last {
                    Button("Same again") { addSet(lastSet, to: l.name) }
                        .buttonStyle(TBPillButtonStyle())
                }
            }
        }
        .padding(.top, 12)
    }

    /// The spotted set's row under the logged ones. Live: "● in progress" in green (the clock is in the
    /// panel below, so it isn't shown twice) and "Not a set" for a wrong guess, such as walking to the rack.
    /// Draft: a dashed row with the guess from the last set and ✓; tap it for other numbers.
    private func spottedRow(_ sp: TBRestCoach.SpottedSet, _ l: TBExerciseLog) -> some View {
        let n = l.sets.count + 1
        let guess = l.sets.last
        return HStack(spacing: 10) {
            Text("\(n)").font(.footnote).monospacedDigit()
                .foregroundColor(sp.isLive ? .tbProteinC : .tbMuted).frame(width: 16, alignment: .leading)
            if sp.isLive {
                Circle().fill(Color.tbProteinC).frame(width: 7, height: 7)
                Text("in progress").font(.caption.weight(.semibold)).foregroundColor(.tbProteinC)
                Spacer()
                Button("Not a set") { coach.notASet() }
                    .font(.caption).foregroundColor(.tbMuted)
                    .buttonStyle(.plain)
            } else {
                Text(guess.map { "\(TBGymStore.kg($0.weight)) × \($0.reps)?" } ?? "Set \(n)?")
                    .font(.system(size: 16, weight: .semibold)).monospacedDigit().foregroundColor(.tbMuted)
                Spacer()
                if let end = sp.end {
                    Text(TBSessionTimer.clock(end.timeIntervalSince(sp.start))).font(.caption).monospacedDigit()
                        .foregroundColor(.tbMuted)
                }
                if let guess {
                    Button { addSet(guess, to: l.name) } label: {
                        Image(systemName: "checkmark.circle.fill").font(.title3).foregroundColor(.tbGold)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Log set \(n) as \(TBGymStore.kg(guess.weight)) × \(guess.reps)")
                }
            }
        }
        .padding(.vertical, 5).padding(.horizontal, 8)
        .background {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            if sp.isLive {
                shape.fill(Color.tbProteinC.opacity(0.10))
            } else {
                shape.strokeBorder(Color.tbGold.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .padding(.horizontal, -8)
        .contentShape(Rectangle())
        .onTapGesture { if !sp.isLive { setEdit = TBSetEdit(name: l.name, index: nil) } }
        .accessibilityHint(sp.isLive ? "Spotted from heart rate" : "Spotted from heart rate. Tap to log")
    }

    @ViewBuilder
    private func cardioBody(_ l: TBExerciseLog, _ def: TBExerciseDef) -> some View {
        let done = l.cardio.reduce(0) { $0 + $1.minutes }
        let last = gym.cardioHistory(l.name).last(where: { $0.0 < dayKey })
        if let t = l.target {
            Text(TBGymFinished.reachedTarget(l) ? "All \(t) min done" : "\(TBGymStore.minutesText(done)) of \(t) min")
                .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                .foregroundColor(TBGymFinished.reachedTarget(l) ? .tbProteinC : .tbText)
                .padding(.top, 10)
            ProgressView(value: min(done / Double(t), 1)).tint(.tbGold).padding(.top, 6)
        }
        Text(last.map { "Last time (\(shortDate($0.0))): \(TBGymStore.cardioText($0.1))" } ?? "No previous sessions")
            .font(.caption).monospacedDigit().foregroundColor(.tbMuted).padding(.top, 8)
        if let note = l.note { Text(note).font(.caption).foregroundColor(.tbMuted).padding(.top, 3) }
        if !l.cardio.isEmpty {
            Divider().overlay(Color.tbStroke).padding(.top, 10)
            ForEach(Array(l.cardio.enumerated()), id: \.element.id) { j, b in
                Button { cardioEdit = TBSetEdit(name: l.name, index: j) } label: {
                    HStack {
                        Text(TBGymStore.boutText(b)).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                            .foregroundColor(.tbText)
                        Spacer()
                        let extras = [b.hr.map { "♥ \($0)" }, b.kcal.map { "\(Int($0.rounded())) kcal" }].compactMap { $0 }
                        if !extras.isEmpty { Text(extras.joined(separator: " · ")).font(.caption).foregroundColor(.tbMuted) }
                    }
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        Button { cardioEdit = TBSetEdit(name: l.name, index: nil) } label: {
            Text(l.cardio.isEmpty ? "+ Log \(l.name.lowercased())" : "+ Add another").frame(maxWidth: .infinity)
        }
        .buttonStyle(TBPillButtonStyle(prominent: true))
        .padding(.top, 12)
    }

    private func focusFooter(_ l: TBExerciseLog) -> some View {
        let next = nextAfter(l)
        return VStack(spacing: 0) {
            Divider().overlay(Color.tbStroke).padding(.top, 14)
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    tbCaps(next != nil ? "Up next" : "Last exercise")
                    Text(next?.name ?? "Then you're done")
                        .font(.system(size: 14, weight: next != nil ? .semibold : .regular))
                        .foregroundColor(next != nil ? .tbText : .tbMuted).lineLimit(1)
                }
                Spacer()
                Button(next != nil ? "Next →" : "Done ✓") { moveOn(l) }
                    .buttonStyle(TBPillButtonStyle(compact: true))
            }
            .padding(.top, 10)
        }
    }

    private func upcomingCard(_ l: TBExerciseLog, index i: Int) -> some View {
        let def = gym.exercise(l.name)
        let plan = l.target.map { t in def.isCardio ? "\(t) min" : "\(t) × \(l.repLow ?? def.repLow)–\(l.repHigh ?? def.repHigh)" }
        let last: String?
        if def.isCardio {
            last = gym.cardioHistory(l.name).last(where: { $0.0 < dayKey }).map { "last \(TBGymStore.cardioText($0.1))" }
        } else {
            last = gym.lastSession(l.name, before: day)?.topSet.map { "last \(TBGymStore.kg($0.weight)) × \($0.reps)" }
        }
        let detail = [plan, last].compactMap { $0 }.joined(separator: " · ")
        return Button { focus = l.name } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.name).font(.system(size: 15, weight: .semibold)).foregroundColor(.tbText).lineLimit(1)
                    if !detail.isEmpty { Text(detail).font(.caption).monospacedDigit().foregroundColor(.tbMuted).lineLimit(1) }
                }
                Spacer(minLength: 6)
                tbCaps(def.muscle)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Do it now")
    }

    private func doneCard(_ l: TBExerciseLog) -> some View {
        let def = gym.exercise(l.name)
        let best = gym.previousBest(l.name, before: day)
        let pr = best > 0 && (l.sets.map(\.e1rm).max() ?? 0) > best
        let what: String
        if !l.hasData { what = "Skipped" }
        else if def.isCardio { what = TBGymStore.cardioText(l.cardio) }
        else {
            let n = l.sets.count
            what = (l.target.map { "\(n) of \($0) sets" } ?? "\(n) set\(n == 1 ? "" : "s")") + " · \(TBGymStore.setsText(l.sets))"
        }
        return Button { focus = l.name } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(l.name).font(.system(size: 15, weight: .semibold)).foregroundColor(.tbText.opacity(0.85)).lineLimit(1)
                    if pr { prBadge }
                    Spacer(minLength: 6)
                    tbCaps(def.muscle)
                }
                Text(what).font(.caption).monospacedDigit().foregroundColor(.tbMuted).lineLimit(2)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Open it again")
    }

    private var allDoneCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.title2).foregroundColor(.tbProteinC)
            VStack(alignment: .leading, spacing: 2) {
                Text("All exercises done").font(.system(size: 16, weight: .semibold)).foregroundColor(.tbProteinC)
                Text(summary).font(.caption).monospacedDigit().foregroundColor(.tbMuted)
            }
            Spacer(minLength: 6)
            if isToday && TBSessionTimer.running(dayKey) {
                Button("Finish") { confirmFinish = true }.buttonStyle(TBPillButtonStyle(prominent: true, compact: true))
            }
        }
        .padding(14)
        .background(NoopPanelSurface(tint: .tbProteinC, cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.tbProteinC.opacity(0.5), lineWidth: 1))
    }

    /// On an empty day: every day of your plan with the next one picked, or a way to choose a plan.
    @ViewBuilder
    private var planCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let plan = gym.activePlan, !plan.days.isEmpty {
                let i = plan.days.firstIndex { $0.name == picked } ?? gym.nextPlanDay
                tbCaps(plan.title)
                TBPlanDayPicker(selected: i) { picked = plan.days[$0].name }.padding(.top, 8)
                TBPlanDayLines(day: plan.days[i]).padding(.top, 12)
                Button { startDay(i) } label: { Text("Start \(plan.days[i].name)").lineLimit(1).frame(maxWidth: .infinity) }
                    .buttonStyle(TBPillButtonStyle(prominent: true))
                    .padding(.top, 12)
                HStack {
                    Button("Change plan") { sheet = .plans }
                    Spacer()
                    Button { sheet = .addExercise } label: { Label("Add exercise", systemImage: "plus") }
                }
                .font(.footnote).foregroundColor(.tbMuted).buttonStyle(.plain)
                .padding(.top, 12)
            } else {
                Text("Start from a plan").font(.system(size: 17, weight: .semibold)).foregroundColor(.tbText)
                Text("Pick a plan and each day's exercises and sets are set up for you.")
                    .font(.caption).foregroundColor(.tbMuted).padding(.top, 3)
                HStack(spacing: 8) {
                    Button { sheet = .plans } label: { Text("Choose a plan").frame(maxWidth: .infinity) }
                        .buttonStyle(TBPillButtonStyle(prominent: true))
                    Button { sheet = .addExercise } label: { Label("Exercise", systemImage: "plus") }
                        .buttonStyle(TBPillButtonStyle())
                }
                .padding(.top, 12)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 22))
    }

    private func setDots(done: Int, planned: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(0..<max(done, planned), id: \.self) { k in
                Circle()
                    .fill(k < done ? Color.tbGold : Color.clear)
                    .overlay(Circle().strokeBorder(k < done ? Color.clear : Color.tbMuted, lineWidth: 1))
                    .frame(width: 10, height: 10)
            }
        }
    }

    private var prBadge: some View {
        Text("PR").font(.system(size: 10, weight: .bold)).foregroundColor(.tbProteinC)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(Color.tbProteinC.opacity(0.18)))
    }

    // MARK: Sheets

    private func setSheet(_ e: TBSetEdit) -> some View {
        let l = entry(e.name)
        let def = gym.exercise(e.name)
        let existing = e.index.flatMap { l.sets.indices.contains($0) ? l.sets[$0] : nil }
        let start = existing ?? l.sets.last ?? TBGymStore.nextSet(def, last: gym.lastSession(e.name, before: day))
        return TBSetSheet(
            title: e.index.map { "Edit set \($0 + 1)" } ?? "\(e.name) · set \(l.sets.count + 1)",
            weight: start?.weight ?? 20, reps: start?.reps ?? def.repLow,
            repRange: "\(l.repLow ?? def.repLow)–\(l.repHigh ?? def.repHigh)",
            onSave: { s in
                if let i = e.index {
                    var cur = entry(e.name)
                    guard cur.sets.indices.contains(i) else { return }
                    cur.sets[i] = s
                    gym.update(cur, on: day)
                } else {
                    addSet(s, to: e.name)
                }
            },
            onDelete: e.index.map { i -> () -> Void in { deleteSet(e.name, i) } })
    }

    private func cardioSheet(_ e: TBSetEdit) -> some View {
        let l = entry(e.name)
        let def = gym.exercise(e.name)
        let existing = e.index.flatMap { l.cardio.indices.contains($0) ? l.cardio[$0] : nil }
        let previous = l.cardio.last ?? gym.cardioHistory(e.name).last(where: { $0.0 < dayKey })?.1.last
        let startMinutes = existing?.minutes ?? (l.cardio.isEmpty ? l.target.map { Double($0) } : nil) ?? previous?.minutes ?? 30
        return TBCardioSheet(
            title: e.index == nil ? e.name : "Edit \(e.name.lowercased())",
            fields: def.cardio ?? [], start: existing ?? previous, minutes: startMinutes,
            onSave: { b in
                var cur = entry(e.name)
                if let i = e.index {
                    guard cur.cardio.indices.contains(i) else { return }
                    var updated = b
                    updated.id = cur.cardio[i].id
                    cur.cardio[i] = updated
                    gym.update(cur, on: day)
                } else {
                    let before = reachedTarget(cur)
                    cur.cardio.append(b)
                    gym.update(cur, on: day)
                    afterLog(cur, before: before)
                }
            },
            onDelete: e.index.map { i -> () -> Void in {
                var cur = entry(e.name)
                guard cur.cardio.indices.contains(i) else { return }
                cur.cardio.remove(at: i)
                gym.update(cur, on: day)
            } })
    }

    // MARK: Actions

    private func deleteSet(_ name: String, _ i: Int) {
        var l = entry(name)
        guard l.sets.indices.contains(i) else { return }
        TBGymHRStore.shared.removeSet(dayKey, name, i, count: l.sets.count)
        l.sets.remove(at: i)
        gym.update(l, on: day)
    }

    /// Loads a plan day. The session clock starts with the first logged set, not here.
    private func startDay(_ i: Int) {
        gym.startPlanDay(i, on: day, advance: dayKey <= TBGymStore.key(Date()))
        picked = nil
        loadDay()
    }

    private var defaultPlanName: String {
        if let plan = gym.activePlan, let i = gym.planDayIndex(matching: gym.workout(day)) { return plan.days[i].name }
        return "\(day.formatted(.dateTime.weekday(.wide))) workout"
    }

    private func savePlan() {
        let name = planName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        let items = logs.map { l -> TBPlanItem in
            if gym.exercise(l.name).isCardio {
                return TBPlanItem(name: l.name, target: l.target ?? max(1, Int(l.cardio.reduce(0) { $0 + $1.minutes }.rounded())))
            }
            return TBPlanItem(name: l.name, target: l.target ?? max(1, l.sets.count))
        }
        gym.savePlan(name: name, items: items)
    }

    // MARK: Text

    private var summary: String {
        let l = logs
        let done = l.filter(\.hasData).count
        guard done > 0 else { return "Nothing logged yet" }
        let sets = l.reduce(0) { $0 + $1.sets.count }
        let volume = l.reduce(0.0) { $0 + $1.sets.reduce(0) { $0 + $1.weight * Double($1.reps) } }
        let cardio = l.reduce(0.0) { $0 + $1.cardio.reduce(0) { $0 + $1.minutes } }
        var parts = ["\(done) exercise\(done == 1 ? "" : "s")"]
        if sets > 0 { parts.append("\(sets) set\(sets == 1 ? "" : "s") · \(TBGymStore.volumeText(volume)) lifted") }
        if cardio > 0 { parts.append("\(TBGymStore.minutesText(cardio)) cardio") }
        if !TBSessionTimer.running(dayKey), let t = TBSessionTimer.elapsed(dayKey), t >= 60 {
            parts.append(TBGymStore.minutesText(t / 60))
            if let b = TBSessionKcal.get(dayKey) { parts.append("\(Int(b.total.rounded())) kcal") }
        }
        return parts.joined(separator: " · ")
    }

    private var finishMessage: String {
        let today = TBGymStore.key(Date())
        let l = gym.workouts[today] ?? []
        let sets = l.reduce(0) { $0 + $1.sets.count }
        let done = l.filter(\.hasData).count
        let line = [TBSessionTimer.clock(TBSessionTimer.elapsed(today) ?? 0),
                    "\(done) exercise\(done == 1 ? "" : "s")",
                    sets > 0 ? "\(sets) set\(sets == 1 ? "" : "s")" : nil].compactMap { $0 }.joined(separator: " · ")
        // The heart rate card keeps the session's calories up to date every half minute.
        guard let b = TBSessionKcal.get(today) else { return line }
        return line + "\n≈ \(Int(b.total.rounded())) kcal burned"
    }

    private func shortDate(_ key: String) -> String {
        TBGymStore.dayFormat.date(from: key)?.formatted(.dateTime.day().month(.abbreviated)) ?? key
    }
}

private extension View {
    /// A workout row: no list chrome, NOOP page margins.
    func tbGymRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
    }

    /// A timeline row: as `tbGymRow`, but with no gap above or below, so the rail runs unbroken.
    func tbTimelineRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
    }
}

/// The rail down the left of the workout timeline: a line through every exercise, with a node for each.
/// Done is a filled mint check, skipped a dash, the one you're on a gold ring, the rest hollow. The line
/// is mint where it joins done exercises.
struct TBTimelineRail: View {
    enum Node { case done, skipped, current, upcoming }
    let node: Node
    let first: Bool
    let last: Bool
    /// The exercise above is done: the line coming in is mint.
    var doneAbove = false
    /// This one is done: the line going out is mint.
    var doneBelow = false

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(first ? Color.clear : (doneAbove ? Color.tbProteinC.opacity(0.6) : Color.tbStroke))
                .frame(width: 2, height: node == .current ? 18 : 12)
            dot.frame(width: 20, height: 20)
            Rectangle().fill(last ? Color.clear : (doneBelow ? Color.tbProteinC.opacity(0.6) : Color.tbStroke))
                .frame(width: 2)
                .frame(maxHeight: .infinity)
        }
        .frame(width: 22)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var dot: some View {
        switch node {
        case .done:
            Circle().fill(Color.tbProteinC)
                .overlay(Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundColor(.tbOnGold))
        case .skipped:
            Circle().strokeBorder(Color.tbMuted, lineWidth: 1.5)
                .overlay(Image(systemName: "minus").font(.system(size: 9, weight: .bold)).foregroundColor(.tbMuted))
        case .current:
            Circle().strokeBorder(Color.tbGold, lineWidth: 2.5)
                .overlay(Circle().fill(Color.tbGold).padding(5))
        case .upcoming:
            Circle().strokeBorder(Color.tbStroke, lineWidth: 1.5)
                .background(Circle().fill(Color.tbBg))
        }
    }
}

// MARK: - Session and rest bar

/// Above the tab bar while a session or a rest is running: the session's time and a pause button, the rest
/// count-up with restart and stop, and Finish while not resting (with a set spotted from heart rate, its
/// time). While paused: the held times and Resume.
struct TBGymSessionBar: View {
    let onFinish: () -> Void
    /// Bumped by the buttons so the bar redraws at once rather than on the next tick.
    @State private var bump = 0
    @State private var pickingStart = false
    @State private var startPick = Date()

    /// Right after the session time, so it's there while resting too.
    private var pauseButton: some View {
        Button { TBGymPause.pause(); bump += 1 } label: {
            Image(systemName: "pause.fill").font(.system(size: 12, weight: .semibold))
                .foregroundColor(.tbText)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.tbTrack))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Pause session")
    }

    /// Paused: the rest is held where it was, and Resume takes the place of the rest's buttons and Finish.
    @ViewBuilder
    private func pausedPart(rest: Date?, now: Date) -> some View {
        if let rest {
            Rectangle().fill(Color.tbStroke).frame(width: 0.5, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                tbCaps("Rest held")
                Text(TBSessionTimer.clock(now.timeIntervalSince(rest)))
                    .font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundColor(.tbMuted)
            }
        }
        Spacer(minLength: 4)
        Button { TBGymPause.resume(); bump += 1 } label: { Label("Resume", systemImage: "play.fill") }
            .buttonStyle(TBPillButtonStyle(prominent: true, compact: true))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let today = TBGymStore.key(ctx.date)
            let rest = TBRestTimer.startedAt(now: ctx.date)
            let session = TBSessionTimer.running(today, now: ctx.date)
            let pausedSince = TBSessionTimer.pausedSince(today, now: ctx.date)
            if rest != nil || session {
                HStack(spacing: 10) {
                    if session {
                        // Tap the session time to fix it: a start that was tapped by accident, or a clock
                        // that should have started earlier.
                        Menu {
                            if pausedSince == nil {
                                Button("Pause session", systemImage: "pause") { TBGymPause.pause(); bump += 1 }
                            } else {
                                Button("Resume session", systemImage: "play") { TBGymPause.resume(); bump += 1 }
                            }
                            Button("Restart timer from now", systemImage: "arrow.counterclockwise") {
                                TBGymPause.resume()
                                TBSessionTimer.setStart(today)
                                bump += 1
                            }
                            Button("Set start time…", systemImage: "clock") {
                                startPick = TBSessionTimer.startDate(today) ?? Date()
                                pickingStart = true
                            }
                            Button("Discard session", systemImage: "xmark.circle", role: .destructive) {
                                TBGymPause.resume()
                                TBSessionTimer.discard(today)
                                TBRestTimer.stop()
                                TBRestCoach.shared.stop()
                                bump += 1
                            }
                            Divider()
                            Button("Finish workout", systemImage: "flag.checkered", action: onFinish)
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 3) {
                                    if let pausedSince {
                                        tbCaps("Paused · \(TBSessionTimer.clock(ctx.date.timeIntervalSince(pausedSince)))", StrandPalette.metricAmber)
                                    } else {
                                        tbCaps("Session")
                                    }
                                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundColor(.tbMuted)
                                }
                                Text(TBSessionTimer.clock(TBSessionTimer.elapsed(today, now: ctx.date) ?? 0))
                                    .font(.system(size: 17, weight: .semibold)).monospacedDigit()
                                    .foregroundColor(pausedSince == nil ? .tbText : .tbMuted)
                            }
                        }
                        .accessibilityHint("Pause, restart, set the start time, discard or finish the session")
                        if pausedSince == nil { pauseButton }
                    }
                    if pausedSince != nil {
                        pausedPart(rest: rest, now: ctx.date)
                    } else if let rest {
                        if session { Rectangle().fill(Color.tbStroke).frame(width: 0.5, height: 30) }
                        VStack(alignment: .leading, spacing: 1) {
                            tbCaps("Rest")
                            if let hr = TBRestCoach.shared.heartRate {
                                Text("♥ \(hr)" + (TBRestCoach.shared.rest?.ready.map { " → \($0)" } ?? ""))
                                    .font(.caption2).monospacedDigit().foregroundColor(TBGymHeartStrip.heartColor).lineLimit(1)
                            } else {
                                Text(TBRestTimer.after).font(.caption2).foregroundColor(.tbMuted).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 4)
                        Text(TBSessionTimer.clock(ctx.date.timeIntervalSince(rest)))
                            .font(.system(size: 26, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
                        Button { TBRestTimer.start(after: TBRestTimer.after); TBRestCoach.shared.restart(); bump += 1 } label: {
                            Image(systemName: "arrow.counterclockwise").frame(width: 32, height: 36)
                        }
                        .accessibilityLabel("Restart rest timer")
                        Button { TBRestTimer.stop(); TBRestCoach.shared.stop(); bump += 1 } label: {
                            Image(systemName: "xmark").frame(width: 32, height: 36)
                        }
                        .accessibilityLabel("Stop rest timer")
                    } else {
                        // A set spotted from heart rate: its time in green where the rest was.
                        if let sp = TBRestCoach.shared.spotted, sp.isLive {
                            if session { Rectangle().fill(Color.tbStroke).frame(width: 0.5, height: 30) }
                            VStack(alignment: .leading, spacing: 1) {
                                tbCaps("Set \(sp.setNumber)", .tbProteinC)
                                Text(TBSessionTimer.clock(ctx.date.timeIntervalSince(sp.start)))
                                    .font(.system(size: 17, weight: .semibold)).monospacedDigit().foregroundColor(.tbProteinC)
                            }
                        }
                        Spacer()
                        if let hr = TBRestCoach.shared.heartRate {
                            Text("♥ \(hr)").font(.system(size: 15, weight: .semibold)).monospacedDigit()
                                .foregroundColor(TBGymHeartStrip.heartColor)
                        }
                        Button("Finish", action: onFinish).buttonStyle(TBPillButtonStyle(prominent: true, compact: true))
                    }
                }
                .foregroundColor(.tbMuted)
                .padding(.leading, 18).padding(.trailing, 10).padding(.vertical, 9)
                .background(Capsule().fill(Color.tbCardAlt))
                .overlay(Capsule().strokeBorder(Color.tbStroke, lineWidth: 0.5))
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
                .id(bump)
                .sheet(isPresented: $pickingStart) {
                    NavigationStack {
                        DatePicker("Started at", selection: $startPick, in: ...Date(), displayedComponents: [.hourAndMinute])
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            .padding()
                            .navigationTitle("Session started at")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { pickingStart = false } }
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Set") {
                                        TBSessionTimer.setStart(today, startPick)
                                        pickingStart = false
                                        bump += 1
                                    }
                                }
                            }
                    }
                    .presentationDetents([.height(320)])
                }
            }
        }
    }
}

// MARK: - Log a set

/// Add or edit a set: drag the ruler (0.5 kg a tick) or type the weight, and ± the reps.
struct TBSetSheet: View {
    let title: String
    let repRange: String
    let onSave: (TBGymSet) -> Void
    let onDelete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var weight: Double
    @State private var reps: Int
    @State private var weightText: String
    @FocusState private var typing: Bool

    init(title: String, weight: Double, reps: Int, repRange: String,
         onSave: @escaping (TBGymSet) -> Void, onDelete: (() -> Void)?) {
        self.title = title
        self.repRange = repRange
        self.onSave = onSave
        self.onDelete = onDelete
        _weight = State(initialValue: weight)
        _reps = State(initialValue: max(1, reps))
        _weightText = State(initialValue: tbNum(weight))
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                tbCaps("Weight")
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    TextField("0", text: $weightText)
                        .keyboardType(.decimalPad)
                        .focused($typing)
                        .font(.system(size: 36, weight: .bold)).monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .fixedSize()
                    Text("kg").foregroundColor(.tbMuted)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 2)
                TBWeightRuler(value: $weight)
                    .frame(height: 56)
                    .padding(.top, 6)

                tbCaps("Reps").padding(.top, 18)
                HStack(spacing: 10) {
                    Button { reps = max(1, reps - 1) } label: { Image(systemName: "minus").frame(maxWidth: .infinity) }
                        .buttonStyle(TBPillButtonStyle())
                    Text("\(reps)").font(.system(size: 32, weight: .bold)).monospacedDigit().frame(maxWidth: .infinity)
                    Button { reps += 1 } label: { Image(systemName: "plus").frame(maxWidth: .infinity) }
                        .buttonStyle(TBPillButtonStyle())
                }
                .padding(.top, 6)
                .sensoryFeedback(.selection, trigger: reps)

                HStack {
                    Text("Est. 1-rep max").foregroundColor(.tbMuted)
                    Spacer()
                    Text("\(Int(TBGymSet(weight: weight, reps: reps).e1rm.rounded())) kg")
                        .font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundColor(.tbGold)
                }
                .font(.subheadline)
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.tbTrack))
                .padding(.top, 18)
                Text("Target \(repRange) reps").font(.caption).foregroundColor(.tbMuted).padding(.top, 6).padding(.leading, 4)

                Spacer(minLength: 16)
                Button {
                    onSave(TBGymSet(weight: weight, reps: reps))
                    dismiss()
                } label: { Text("Save set").frame(maxWidth: .infinity) }
                    .buttonStyle(TBPillButtonStyle(prominent: true))
                if let onDelete {
                    Button(role: .destructive) { onDelete(); dismiss() } label: {
                        Text("Delete set").frame(maxWidth: .infinity)
                    }
                    .foregroundColor(.tbLossRed)
                    .padding(.top, 12)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 16)
            .background(Color.tbCard)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .keyboard) {
                    HStack { Spacer(); Button("Done") { typing = false } }
                }
            }
            .onChange(of: weightText) { _, t in
                if typing, let v = tbParseNumber(t), v >= 0, v <= 500 { weight = v }
            }
            .onChange(of: weight) { _, w in
                if !typing { weightText = tbNum(w) }
            }
            .onChange(of: typing) { _, now in
                if !now { weightText = tbNum(weight) }
            }
        }
        .presentationDetents([.height(onDelete == nil ? 520 : 560), .large])
        .presentationBackground(Color.tbCard)
    }
}

/// A horizontal weight ruler: drag it left or right, 0.5 kg per tick, labelled every 5 kg.
struct TBWeightRuler: View {
    @Binding var value: Double
    var step = 0.5
    var range: ClosedRange<Double> = 0...500
    var spacing: CGFloat = 9
    @State private var dragStart: Double?

    var body: some View {
        Canvas { ctx, size in
            let mid = size.width / 2
            let half = Int(mid / spacing) + 1
            let center = (value / step).rounded()
            for k in -half...half {
                let v = (center + Double(k)) * step
                guard range.contains(v) else { continue }
                let x = mid + CGFloat((v - value) / step) * spacing
                let major = abs(v.remainder(dividingBy: 5)) < 0.001
                let whole = abs(v.remainder(dividingBy: 1)) < 0.001
                let h: CGFloat = major ? 26 : (whole ? 17 : 10)
                var line = Path()
                line.move(to: CGPoint(x: x, y: 4))
                line.addLine(to: CGPoint(x: x, y: 4 + h))
                ctx.stroke(line, with: .color(major ? Color.tbText.opacity(0.55) : Color.tbMuted.opacity(0.45)), lineWidth: major ? 1.5 : 1)
                if major {
                    ctx.draw(Text(tbNum(v)).font(.caption2).monospacedDigit().foregroundColor(.tbMuted),
                             at: CGPoint(x: x, y: size.height - 8))
                }
            }
        }
        .overlay {
            Capsule().fill(Color.tbGold).frame(width: 3, height: 34).offset(y: -7)
        }
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.tbTrack))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { g in
                    let startValue = dragStart ?? value
                    if dragStart == nil { dragStart = value }
                    let raw = startValue - Double(g.translation.width / spacing) * step
                    value = min(max((raw / step).rounded() * step, range.lowerBound), range.upperBound)
                }
                .onEnded { _ in dragStart = nil }
        )
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement()
        .accessibilityLabel("Weight")
        .accessibilityValue("\(tbNum(value)) kilograms")
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: value = min(value + step, range.upperBound)
            case .decrement: value = max(value - step, range.lowerBound)
            @unknown default: break
            }
        }
    }
}

// MARK: - Log cardio

/// Add or edit a cardio entry: minutes, whatever this exercise records, and optional heart rate and calories.
struct TBCardioSheet: View {
    let title: String
    let fields: [TBCardioField]
    let onSave: (TBCardioBout) -> Void
    let onDelete: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var minutes: String
    @State private var values: [TBCardioField: String]
    @State private var hr: String
    @State private var kcal: String

    init(title: String, fields: [TBCardioField], start: TBCardioBout?, minutes: Double,
         onSave: @escaping (TBCardioBout) -> Void, onDelete: (() -> Void)?) {
        self.title = title
        self.fields = fields
        self.onSave = onSave
        self.onDelete = onDelete
        _minutes = State(initialValue: tbNum(minutes))
        _values = State(initialValue: Dictionary(uniqueKeysWithValues: fields.compactMap { f in start?.values[f].map { (f, tbNum($0)) } }))
        _hr = State(initialValue: start?.hr.map(String.init) ?? "")
        _kcal = State(initialValue: start?.kcal.map(tbNum) ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row("Minutes", $minutes, "min")
                    ForEach(fields) { f in
                        row(f.title, Binding(get: { values[f] ?? "" }, set: { values[f] = $0 }), f.unit)
                    }
                }
                .listRowBackground(Color.tbCardAlt)
                Section {
                    row("Average heart rate", $hr, "bpm")
                    row("Calories", $kcal, "kcal")
                }
                .listRowBackground(Color.tbCardAlt)
                if let onDelete {
                    Section {
                        Button("Delete entry", role: .destructive) { onDelete(); dismiss() }
                    }
                    .listRowBackground(Color.tbCardAlt)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbCard)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let m = tbParseNumber(minutes), m > 0 else { return }
                        var v: [TBCardioField: Double] = [:]
                        for (f, s) in values { if let x = tbParseNumber(s) { v[f] = x } }
                        var b = TBCardioBout(minutes: m, values: v)
                        b.hr = Int(hr.trimmingCharacters(in: .whitespaces))
                        b.kcal = tbParseNumber(kcal)
                        onSave(b)
                        dismiss()
                    }
                    .disabled((tbParseNumber(minutes) ?? 0) <= 0)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: String, _ value: Binding<String>, _ unit: String) -> some View {
        TBFieldRow(title: title, text: value, unit: unit)
    }
}

// MARK: - Pick / create exercises

struct TBExercisePickerView: View {
    let day: Date
    @Environment(TBGymStore.self) private var gym
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var muscle: String?
    @State private var creating = false
    /// Exercises added while the picker is open, for the Done count.
    @State private var addedHere: Set<String> = []

    /// The search text as an exercise name ("cable fly" → "Cable Fly").
    private var typedName: String {
        query.trimmingCharacters(in: .whitespaces).capitalized
    }

    private var newLabel: String {
        let n = typedName
        let exact = gym.allExercises.contains { $0.name.caseInsensitiveCompare(n) == .orderedSame }
        return n.isEmpty || exact ? "New exercise" : "Add \u{201C}\(n)\u{201D} as a new exercise"
    }

    private var matches: [TBExerciseDef] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        return gym.allExercises.filter { e in
            (muscle == nil || e.muscle == muscle) && words.allSatisfy { e.name.lowercased().contains($0) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TBChipRow(options: TBGymStore.muscles, selected: $muscle)
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .listRowBackground(Color.clear)
                }
                Section {
                    Button { creating = true } label: {
                        Label(newLabel, systemImage: "plus.circle.fill").foregroundColor(.tbGold)
                    }
                    ForEach(matches) { e in
                        let entry = gym.workout(day).first { $0.name == e.name }
                        let added = entry != nil
                        // Tap to add, tap again to take it back out (only while nothing is logged on it).
                        // The picker stays open so a whole workout can be picked in one go.
                        Button {
                            if let entry {
                                if !entry.hasData { gym.remove(e.name, on: day); addedHere.remove(e.name) }
                            } else {
                                gym.addToWorkout(e.name, on: day)
                                addedHere.insert(e.name)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(e.name).foregroundColor(.tbText)
                                    Text(e.isCardio ? "Cardio" : "\(e.muscle) · \(e.repLow)–\(e.repHigh) reps")
                                        .font(.caption).foregroundColor(.tbMuted)
                                }
                                Spacer()
                                Image(systemName: added ? "checkmark" : "plus").foregroundColor(added ? .tbProteinC : .tbMuted)
                            }
                        }
                        .disabled(entry?.hasData == true)
                        .swipeActions {
                            if e.custom { Button("Delete", role: .destructive) { gym.deleteExercise(e.name) } }
                        }
                    }
                }
                .listRowBackground(Color.tbCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search exercises")
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(addedHere.isEmpty ? "Done" : "Done (\(addedHere.count))") { dismiss() }
                }
            }
            .sensoryFeedback(.selection, trigger: addedHere.count)
            .sheet(isPresented: $creating) {
                // A new exercise starts from the search text and the muscle chip, and goes straight into
                // the day's workout.
                TBExerciseFormView(initialName: typedName, initialMuscle: muscle) { name in
                    gym.addToWorkout(name, on: day)
                    addedHere.insert(name)
                    query = ""
                }
                .environment(gym)
            }
        }
    }
}

struct TBExerciseFormView: View {
    @Environment(TBGymStore.self) private var gym
    @Environment(\.dismiss) private var dismiss
    var initialName = ""
    var initialMuscle: String? = nil
    /// Called with the new exercise's name after it is saved.
    var onCreated: ((String) -> Void)? = nil
    @State private var name = ""
    @State private var muscle = "Chest"
    @State private var repLow = 8
    @State private var repHigh = 12
    @State private var increment = "2.5"
    @State private var cardioFields: Set<TBCardioField> = [.km]
    @State private var error: String?

    private var isCardio: Bool { muscle == "Cardio" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Pec deck", text: $name).textInputAutocapitalization(.words)
                    Picker("Muscle", selection: $muscle) {
                        ForEach(TBGymStore.muscles, id: \.self) { Text($0).tag($0) }
                    }
                }
                .listRowBackground(Color.tbCard)
                if isCardio {
                    Section("Records") {
                        ForEach(TBCardioField.allCases) { f in
                            Toggle(f.title, isOn: Binding(get: { cardioFields.contains(f) },
                                                          set: { if $0 { cardioFields.insert(f) } else { cardioFields.remove(f) } }))
                        }
                    }
                    .listRowBackground(Color.tbCard)
                } else {
                    Section("Progression") {
                        Stepper("Lowest reps: \(repLow)", value: $repLow, in: 1...50)
                        Stepper("Highest reps: \(repHigh)", value: $repHigh, in: 1...50)
                        TBFieldRow(title: "Add when progressing", text: $increment, unit: "kg", placeholder: "2.5")
                    }
                    .listRowBackground(Color.tbCard)
                }
                if let error { Text(error).foregroundColor(.tbLossRed).listRowBackground(Color.clear) }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("New exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear {
                if name.isEmpty { name = initialName }
                if let initialMuscle { muscle = initialMuscle }
            }
        }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { error = "Give the exercise a name."; return }
        guard !gym.allExercises.contains(where: { $0.name.caseInsensitiveCompare(n) == .orderedSame }) else {
            error = "There's already an exercise called \"\(n)\"."; return
        }
        if isCardio {
            gym.addExercise(TBExerciseDef(name: n, muscle: "Cardio", repLow: 0, repHigh: 0, increment: 0,
                                          cardio: TBCardioField.allCases.filter { cardioFields.contains($0) }))
        } else {
            guard repLow <= repHigh else { error = "Lowest reps must be at most the highest."; return }
            gym.addExercise(TBExerciseDef(name: n, muscle: muscle, repLow: repLow, repHigh: repHigh,
                                          increment: tbParseNumber(increment) ?? 2.5))
        }
        dismiss()
        onCreated?(n)
    }
}

// MARK: - History

struct TBGymHistoryView: View {
    @Environment(TBGymStore.self) private var gym

    var body: some View {
        List {
            let trained = Set(gym.workouts.values.flatMap { $0.filter(\.hasData).map(\.name) })
            let lifts = gym.allExercises.filter { !$0.isCardio && trained.contains($0.name) }
            if !lifts.isEmpty {
                Section {
                    ForEach(lifts) { e in
                        let h = gym.history(e.name)
                        HStack {
                            Text(e.name)
                            Spacer()
                            if let best = h.map(\.bestE1rm).max() {
                                Text("best e1RM \(TBGymStore.kg((best * 10).rounded() / 10))").font(.caption.monospacedDigit()).foregroundColor(.tbMuted)
                            }
                        }
                    }
                } header: { Text("Lifts") }
                .listRowBackground(Color.tbCard)
            }

            Section {
                if gym.trainedDays.isEmpty { Text("No workouts yet.").foregroundColor(.tbMuted) }
                ForEach(gym.trainedDays, id: \.self) { date in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(date).font(.subheadline.weight(.semibold))
                        ForEach(gym.workouts[date] ?? []) { l in
                            Text(gym.exercise(l.name).isCardio
                                 ? "\(l.name): \(l.cardio.map(TBGymStore.boutText).joined(separator: "; "))"
                                 : "\(l.name): \(TBGymStore.setsText(l.sets))")
                                .font(.caption).foregroundColor(.tbMuted)
                        }
                    }
                }
            } header: { Text("Days") }
            .listRowBackground(Color.tbCard)
        }
        .scrollContentBackground(.hidden)
        .background(Color.tbBg)
        .navigationTitle("Gym history")
    }
}
