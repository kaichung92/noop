import SwiftUI
import Charts
import StrandDesign

private func tbParseNumber(_ s: String) -> Double? {
    Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
}

/// Shared day switcher: ‹ Today · Sat 29 Nov ›
struct TBDayNav: View {
    @Binding var day: Date

    var body: some View {
        HStack {
            Button { shift(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.bordered)
            Spacer()
            Text(title).font(.headline)
            Spacer()
            Button { shift(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.bordered)
                .disabled(Calendar.current.isDateInToday(day))
        }
    }

    private var title: String {
        let nice = day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if Calendar.current.isDateInToday(day) { return "Today · \(nice)" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday · \(nice)" }
        return nice
    }

    private func shift(_ days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day), next <= Date() else { return }
        day = next
    }
}

// MARK: - Gym home

/// The day's workout: plan shortcut, each exercise with what's been logged, and ways to add more.
struct TBGymView: View {
    @Environment(TBGymStore.self) private var gym
    @State private var day = Date()
    @State private var sheet: Sheet?

    enum Sheet: String, Identifiable {
        case addExercise, plans, importData
        var id: String { rawValue }
    }

    private var logs: [TBExerciseLog] { gym.workout(day) }

    var body: some View {
        List {
            Section { TBDayNav(day: $day) }
                .listRowBackground(Color.tbCard)

            if let plan = gym.activePlan, !plan.days.isEmpty {
                Section {
                    let next = plan.days[gym.nextPlanDay]
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Next: \(next.name)").font(.headline)
                        Text(next.items.map(\.name).joined(separator: " · ")).font(.caption).foregroundColor(.tbMuted)
                    }
                    Button {
                        gym.startPlanDay(gym.nextPlanDay, on: day)
                    } label: {
                        Label("Start \(next.name)", systemImage: "play.fill").foregroundColor(.tbGold)
                    }
                    Menu("Do another day instead") {
                        ForEach(Array(plan.days.enumerated()), id: \.offset) { i, d in
                            Button(d.name) { gym.startPlanDay(i, on: day) }
                        }
                    }
                } header: { Text(plan.title) }
                .listRowBackground(Color.tbCard)
            }

            Section {
                if logs.isEmpty {
                    Text("Nothing logged yet. Add an exercise or start a plan day.")
                        .font(.subheadline).foregroundColor(.tbMuted)
                }
                ForEach(logs) { log in
                    NavigationLink {
                        TBExerciseLogView(name: log.name, day: day)
                            .environment(gym)
                    } label: {
                        row(log)
                    }
                    .swipeActions { Button("Remove", role: .destructive) { gym.remove(log.name, on: day) } }
                }
            } header: { Text("Workout") } footer: {
                if !logs.isEmpty { Text(summary) }
            }
            .listRowBackground(Color.tbCard)

            Section {
                Button { sheet = .addExercise } label: {
                    Label("Add exercise", systemImage: "plus.circle.fill").font(.headline).foregroundColor(.tbGold)
                }
                Button { sheet = .plans } label: { Label("Workout plans", systemImage: "list.bullet.clipboard") }
                NavigationLink {
                    TBGymHistoryView().environment(gym)
                } label: { Label("History & progress", systemImage: "chart.line.uptrend.xyaxis") }
            }
            .listRowBackground(Color.tbCard)
        }
        .scrollContentBackground(.hidden)
        .background(Color.tbBg)
        .navigationTitle("Gym")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { sheet = .importData } label: { Image(systemName: "square.and.arrow.down") }
                    .accessibilityLabel("Import from Android Toolbox")
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .addExercise: TBExercisePickerView(day: day).environment(gym)
            case .plans: TBPlansView().environment(gym)
            case .importData: TBImportView()
            }
        }
    }

    private var summary: String {
        let sets = logs.reduce(0) { $0 + $1.sets.count }
        let volume = logs.reduce(0.0) { $0 + $1.sets.reduce(0) { $0 + $1.weight * Double($1.reps) } }
        let minutes = logs.reduce(0.0) { $0 + $1.cardio.reduce(0) { $0 + $1.minutes } }
        var parts: [String] = []
        if sets > 0 { parts.append("\(sets) sets · \(tbFmt0(volume)) kg volume") }
        if minutes > 0 { parts.append("\(TBGymStore.minutesText(minutes)) cardio") }
        return parts.joined(separator: " · ")
    }

    private func row(_ log: TBExerciseLog) -> some View {
        let def = gym.exercise(log.name)
        let detail: String
        if def.isCardio {
            detail = log.cardio.isEmpty ? "nothing logged" : log.cardio.map(TBGymStore.boutText).joined(separator: "; ")
        } else {
            detail = TBGymStore.setsText(log.sets)
        }
        let done = def.isCardio ? Int(log.cardio.reduce(0) { $0 + $1.minutes }) : log.sets.count
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(log.name).font(.system(size: 15, weight: .semibold)).foregroundColor(.tbText)
                Text(detail).font(.caption).foregroundColor(.tbMuted).lineLimit(2)
            }
            Spacer()
            if let target = log.target {
                Text(def.isCardio ? "\(done)/\(target) min" : "\(done)/\(target)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(done >= target ? .tbProteinC : .tbMuted)
            }
        }
    }
}

// MARK: - One exercise

/// Log sets (or cardio bouts) for one exercise on one day, with the progression suggestion and history.
struct TBExerciseLogView: View {
    let name: String
    let day: Date
    @Environment(TBGymStore.self) private var gym

    @State private var weight = ""
    @State private var reps = ""
    @State private var minutes = ""
    @State private var fields: [TBCardioField: String] = [:]
    @State private var restEnds: Date?
    @State private var restSeconds = 90

    private var def: TBExerciseDef { gym.exercise(name) }
    private var log: TBExerciseLog { gym.workout(day).first { $0.name == name } ?? TBExerciseLog(name: name) }
    private var last: TBSession? { gym.lastSession(name, before: day) }

    var body: some View {
        List {
            if def.isCardio { cardioSections } else { weightSections }
        }
        .scrollContentBackground(.hidden)
        .background(Color.tbBg)
        .navigationTitle(name)
        .onAppear(perform: prefill)
    }

    // ── Weights ──

    @ViewBuilder private var weightSections: some View {
        Section {
            Text(TBGymStore.suggestion(def, last: last)).font(.subheadline)
            if let last {
                Text("Last time (\(last.date)): \(TBGymStore.setsText(last.sets))").font(.caption).foregroundColor(.tbMuted)
            }
            Text("Rep range \(log.repLow ?? def.repLow)–\(log.repHigh ?? def.repHigh) · add \(tbNum(def.increment)) kg when you hit the top on every set")
                .font(.caption).foregroundColor(.tbMuted)
        } header: { Text("Aim") }
        .listRowBackground(Color.tbCard)

        Section {
            ForEach(Array(log.sets.enumerated()), id: \.offset) { i, s in
                HStack {
                    Text("Set \(i + 1)").foregroundColor(.tbMuted)
                    Spacer()
                    Text("\(TBGymStore.kg(s.weight)) × \(s.reps)").monospacedDigit()
                }
                .swipeActions { Button("Delete", role: .destructive) { deleteSet(i) } }
            }
            HStack(spacing: 10) {
                TextField("kg", text: $weight).keyboardType(.decimalPad).multilineTextAlignment(.center)
                    .frame(maxWidth: 80).textFieldStyle(.roundedBorder)
                Text("×").foregroundColor(.tbMuted)
                Button { bumpReps(-1) } label: { Image(systemName: "minus") }.buttonStyle(.bordered)
                TextField("reps", text: $reps).keyboardType(.numberPad).multilineTextAlignment(.center)
                    .frame(maxWidth: 56).textFieldStyle(.roundedBorder)
                Button { bumpReps(1) } label: { Image(systemName: "plus") }.buttonStyle(.bordered)
            }
            Button { addSet() } label: {
                Label("Add set", systemImage: "plus.circle.fill").font(.headline).foregroundColor(.tbGold)
            }
            .disabled(tbParseNumber(weight) == nil || Int(reps) == nil)
        } header: {
            Text(log.target.map { "Sets · target \($0)" } ?? "Sets")
        }
        .listRowBackground(Color.tbCard)

        restTimerSection

        let history = gym.history(name)
        if history.count >= 2 {
            Section {
                Chart(history, id: \.date) { s in
                    LineMark(x: .value("Date", TBGymStore.dayFormat.date(from: s.date) ?? Date()),
                             y: .value("e1RM", s.bestE1rm))
                        .foregroundStyle(Color.tbGold)
                    PointMark(x: .value("Date", TBGymStore.dayFormat.date(from: s.date) ?? Date()),
                              y: .value("e1RM", s.bestE1rm))
                        .foregroundStyle(Color.tbGold)
                }
                .frame(height: 160)
            } header: { Text("Estimated 1-rep max") }
            .listRowBackground(Color.tbCard)
        }

        if !history.isEmpty {
            Section {
                ForEach(history.reversed(), id: \.date) { s in
                    HStack {
                        Text(s.date).font(.caption.monospacedDigit()).foregroundColor(.tbMuted)
                        Spacer()
                        Text(TBGymStore.setsText(s.sets)).font(.caption)
                    }
                }
            } header: { Text("History") }
            .listRowBackground(Color.tbCard)
        }
    }

    // ── Cardio ──

    @ViewBuilder private var cardioSections: some View {
        Section {
            ForEach(Array(log.cardio.enumerated()), id: \.element.id) { i, b in
                Text(TBGymStore.boutText(b)).font(.subheadline)
                    .swipeActions { Button("Delete", role: .destructive) { deleteBout(i) } }
            }
            HStack {
                Text("Minutes")
                Spacer()
                TextField("0", text: $minutes).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
            }
            ForEach(def.cardio ?? []) { f in
                HStack {
                    Text(f.title)
                    Spacer()
                    TextField("—", text: Binding(get: { fields[f] ?? "" }, set: { fields[f] = $0 }))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
                    Text(f.unit).foregroundColor(.tbMuted).frame(width: 40, alignment: .leading)
                }
            }
            Button { addBout() } label: {
                Label("Add", systemImage: "plus.circle.fill").font(.headline).foregroundColor(.tbGold)
            }
            .disabled((tbParseNumber(minutes) ?? 0) <= 0)
        } header: {
            Text(log.target.map { "Today · target \($0) min" } ?? "Today")
        }
        .listRowBackground(Color.tbCard)

        let history = gym.cardioHistory(name)
        if !history.isEmpty {
            Section {
                ForEach(Array(history.reversed().enumerated()), id: \.offset) { _, entry in
                    HStack(alignment: .top) {
                        Text(entry.0).font(.caption.monospacedDigit()).foregroundColor(.tbMuted)
                        Spacer()
                        Text(entry.1.map(TBGymStore.boutText).joined(separator: "\n")).font(.caption).multilineTextAlignment(.trailing)
                    }
                }
            } header: { Text("History") }
            .listRowBackground(Color.tbCard)
        }
    }

    // ── Rest timer ──

    private var restTimerSection: some View {
        Section {
            if let restEnds {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let left = max(0, Int(restEnds.timeIntervalSince(ctx.date).rounded(.up)))
                    HStack {
                        Text(left > 0 ? "Rest \(left / 60):\(String(format: "%02d", left % 60))" : "Rest done, next set!")
                            .font(.system(size: 22, weight: .bold).monospacedDigit())
                            .foregroundColor(left > 0 ? .tbText : .tbProteinC)
                        Spacer()
                        Button("Stop") { self.restEnds = nil }.buttonStyle(.bordered)
                    }
                }
            } else {
                Stepper("Rest \(restSeconds) s after each set", value: $restSeconds, in: 30...300, step: 15)
            }
        } header: { Text("Rest timer") }
        .listRowBackground(Color.tbCard)
    }

    // ── Actions ──

    private func prefill() {
        if def.isCardio { return }
        if let lastSet = log.sets.last {
            weight = tbNum(lastSet.weight); reps = String(lastSet.reps)
        } else if let next = TBGymStore.nextSet(def, last: last) {
            weight = tbNum(next.weight); reps = String(next.reps)
        } else {
            reps = String(def.repLow)
        }
    }

    private func bumpReps(_ d: Int) { reps = String(max(0, (Int(reps) ?? 0) + d)) }

    private func addSet() {
        guard let w = tbParseNumber(weight), let r = Int(reps), r > 0 else { return }
        var l = log
        l.sets.append(TBGymSet(weight: w, reps: r))
        gym.update(l, on: day)
        restEnds = Date().addingTimeInterval(TimeInterval(restSeconds))
    }

    private func deleteSet(_ i: Int) {
        var l = log
        guard l.sets.indices.contains(i) else { return }
        l.sets.remove(at: i)
        gym.update(l, on: day)
    }

    private func addBout() {
        guard let m = tbParseNumber(minutes), m > 0 else { return }
        var values: [TBCardioField: Double] = [:]
        for (f, s) in fields { if let v = tbParseNumber(s) { values[f] = v } }
        var l = log
        l.cardio.append(TBCardioBout(minutes: m, values: values))
        gym.update(l, on: day)
        minutes = ""; fields = [:]
    }

    private func deleteBout(_ i: Int) {
        var l = log
        guard l.cardio.indices.contains(i) else { return }
        l.cardio.remove(at: i)
        gym.update(l, on: day)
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
                        let added = gym.workout(day).contains { $0.name == e.name }
                        Button {
                            gym.addToWorkout(e.name, on: day)
                            dismiss()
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
                        .disabled(added)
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
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $creating) {
                // A new exercise starts from the search text and the muscle chip, and goes straight into
                // the day's workout.
                TBExerciseFormView(initialName: typedName, initialMuscle: muscle) { name in
                    gym.addToWorkout(name, on: day)
                    // Close this picker once the form's sheet has finished closing.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(400))
                        dismiss()
                    }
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
                        HStack {
                            Text("Add when progressing")
                            Spacer()
                            TextField("2.5", text: $increment).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 70)
                            Text("kg").foregroundColor(.tbMuted)
                        }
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

// MARK: - Plans

struct TBPlansView: View {
    @Environment(TBGymStore.self) private var gym
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(TBWorkoutPlans.builtIn) { plan in
                    Section {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(plan.schedule) · \(plan.level)").font(.caption).foregroundColor(.tbMuted)
                            Text(plan.blurb).font(.subheadline)
                        }
                        ForEach(plan.days, id: \.name) { d in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name).font(.subheadline.weight(.semibold))
                                Text(d.items.map { "\($0.name) \($0.target)" }.joined(separator: " · "))
                                    .font(.caption).foregroundColor(.tbMuted)
                            }
                        }
                        if gym.activePlanID == plan.id {
                            Button("Stop following this plan", role: .destructive) { gym.startPlan(nil) }
                        } else {
                            Button { gym.startPlan(plan); dismiss() } label: {
                                Label("Follow this plan", systemImage: "checkmark.circle").foregroundColor(.tbGold)
                            }
                        }
                    } header: {
                        HStack {
                            Text(plan.title)
                            if gym.activePlanID == plan.id { Text("· active").foregroundColor(.tbGold) }
                        }
                    }
                    .listRowBackground(Color.tbCard)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("Workout plans")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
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
