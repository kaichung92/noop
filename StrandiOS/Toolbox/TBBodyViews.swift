import SwiftUI
import Charts
import StrandDesign

private func tbParseBody(_ s: String) -> Double? {
    Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
}

/// Weight and body fat: weigh-ins, the 7-day average trend, and progress toward a goal.
struct TBBodyView: View {
    @Environment(TBBodyStore.self) private var body_
    @State private var sheet: Sheet?
    @State private var metric: Metric = .weight
    @State private var range: ChartRange = .threeMonths
    /// The day picked on the chart (dragging across it), if any.
    @State private var selectedDate: Date?

    enum Sheet: Identifiable {
        case weighIn, edit(TBBodyEntry), goal, importData
        var id: String {
            switch self {
            case .weighIn: return "weighIn"
            case .edit(let e): return "edit-\(e.date)"
            case .goal: return "goal"
            case .importData: return "import"
            }
        }
    }

    enum Metric: String, CaseIterable { case weight = "Weight", fat = "Body fat" }

    enum ChartRange: String, CaseIterable {
        case month = "1M", threeMonths = "3M", sixMonths = "6M", year = "1Y", all = "All"
        var days: Int? {
            switch self {
            case .month: return 31
            case .threeMonths: return 92
            case .sixMonths: return 183
            case .year: return 366
            case .all: return nil
            }
        }
    }

    private var entries: [TBBodyEntry] { body_.entries }

    var body: some View {
        List {
            Section { summary }
                .listRowBackground(Color.tbCard)

            if let plan = body_.plan {
                Section { TBGoalPlanCard(plan: plan) } header: { Text("Plan") }
                    .listRowBackground(Color.tbCard)
                Section { TBGoalReviewCard() } header: { Text("Weekly review") }
                    .listRowBackground(Color.tbCard)
            }

            Section {
                if entries.isEmpty {
                    Text("No weigh-ins yet.").foregroundColor(.tbMuted)
                } else {
                    Picker("Metric", selection: $metric) {
                        ForEach(Metric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    chart
                    Picker("Range", selection: $range) {
                        ForEach(ChartRange.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    selectionRow
                }
            } header: { Text("Weigh-ins") }
            .listRowBackground(Color.tbCard)
        }
        .scrollContentBackground(.hidden)
        .background(Color.tbBg)
        .contentMargins(.bottom, 88, for: .scrollContent)  // room for the + button
        .overlay(alignment: .bottomTrailing) {
            Button { sheet = .weighIn } label: {
                Image(systemName: "plus")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(Color.tbOnGold)
                    .frame(width: 58, height: 58)
                    .background(Circle().fill(Color.tbGold))
                    .shadow(color: Color.tbBg.opacity(0.5), radius: 8, y: 4)
            }
            .padding(.trailing, 20)
            .padding(.bottom, 16)
            .accessibilityLabel("Log weigh-in")
        }
        .navigationTitle("Body")
        .task { TBGoalReviewer.shared.runIfDue() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { sheet = .importData } label: { Image(systemName: "square.and.arrow.down") }
                    .accessibilityLabel("Import from Android Toolbox")
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .weighIn: TBWeighInView().environment(body_)
            case .edit(let e): TBWeighInView(existing: e).environment(body_)
            case .goal: TBBodyGoalView().environment(body_)
            case .importData: TBImportView()
            }
        }
    }

    private var summary: some View {
        let avg = TBBodyStore.rollingAverage(entries) { $0.weight }
        let latestAvg = avg.last ?? nil
        let fatAvg = TBBodyStore.rollingAverage(entries.filter { $0.fat != nil }) { $0.fat }.last ?? nil
        let trend = TBBodyStore.trendPerWeek(entries)
        let target = body_.targetWeight
        let lean = TBBodyStore.leanMass(entries)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                TBStat(label: "Weight (7-day avg)", value: latestAvg.map { "\(tbFmt1($0)) kg" } ?? "—",
                       sub: entries.last.map { "Latest \(tbNum($0.weight)) kg on \($0.date)" }, color: .tbGold, size: 24)
                TBStat(label: "Body fat", value: fatAvg.map { "\(tbFmt1($0))%" } ?? "—",
                       sub: lean.map { "Lean mass \(tbFmt1($0)) kg" }, color: .tbProteinC, size: 24)
            }
            HStack(alignment: .top) {
                TBStat(label: "Trend", value: trend.map { String(format: "%+.2f kg/wk", $0) } ?? "—",
                       sub: trend == nil ? "Needs 6+ weigh-ins over 2+ weeks" : "From the last 4 weeks", size: 18)
                Button { sheet = .goal } label: {
                    HStack(alignment: .top, spacing: 4) {
                        TBStat(label: "Goal", value: target.map { w in "\(tbFmt1(w)) kg" + (body_.goalFat.map { " · \(tbNum($0))%" } ?? "") } ?? "Set goal",
                               sub: target == nil ? nil
                                   : body_.plan?.phase == .recomp ? "Same weight, less fat" : goalSub(latestAvg, target, trend),
                               color: target == nil ? .tbGold : .tbText, size: 18)
                        Image(systemName: "pencil").font(.caption).foregroundColor(.tbMuted).padding(.top, 2)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(target == nil ? "Set goal" : "Edit goal")
            }
            if let goalFat = body_.goalFat, let target {
                Button { sheet = .goal } label: {
                    compositionGoal(currentWeight: latestAvg, currentFat: fatAvg, targetWeight: target, targetFat: goalFat)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 6)
    }

    /// What the weight + body fat goal means in fat and lean mass, against where you are now.
    private func compositionGoal(currentWeight: Double?, currentFat: Double?, targetWeight: Double, targetFat: Double) -> some View {
        let targetFatKg = targetWeight * targetFat / 100
        let targetLean = targetWeight - targetFatKg
        let nowFatKg: Double? = currentWeight.flatMap { w in currentFat.map { w * $0 / 100 } }
        let nowLean: Double? = currentWeight.flatMap { w in nowFatKg.map { w - $0 } }
        return VStack(alignment: .leading, spacing: 8) {
            Divider().overlay(Color.tbStroke)
            HStack(alignment: .top) {
                TBStat(label: "Goal body fat", value: "\(tbNum(targetFat))%",
                       sub: currentFat.map { change($0 - targetFat, unit: " pts", verbs: ("to lose", "to gain")) } ?? "Log body fat",
                       color: .tbProteinC, size: 18)
                TBStat(label: "Goal fat mass", value: "\(tbFmt1(targetFatKg)) kg",
                       sub: nowFatKg.map { change($0 - targetFatKg, unit: " kg", verbs: ("to lose", "to gain")) },
                       size: 18)
                TBStat(label: "Goal lean mass", value: "\(tbFmt1(targetLean)) kg",
                       sub: nowLean.map { change(targetLean - $0, unit: " kg", verbs: ("to gain", "to lose"), keep: true) },
                       size: 18)
            }
        }
    }

    /// "1.2 kg to lose" style text. `positive` is the amount in the direction of the first verb.
    private func change(_ positive: Double, unit: String, verbs: (String, String), keep: Bool = false) -> String {
        if abs(positive) < 0.2 { return keep ? "Keep it" : "You're there" }
        return "\(tbFmt1(abs(positive)))\(unit) \(positive > 0 ? verbs.0 : verbs.1)"
    }

    private func goalSub(_ current: Double?, _ target: Double?, _ trend: Double?) -> String? {
        guard let current, let target else { return body_.goalFat.map { "\(tbNum($0))% body fat (log body fat to see a weight)" } }
        let diff = target - current
        if abs(diff) < 0.2 { return "You're there" }
        var s = "\(tbFmt1(abs(diff))) kg to \(diff < 0 ? "lose" : "gain")"
        if let trend, trend != 0, (diff < 0) == (trend < 0) {
            let weeks = abs(diff / trend)
            s += " · ~\(Int(weeks.rounded())) wk at this pace"
        }
        return s
    }

    /// One weigh-in on the chart: its value for the chosen metric and that metric's 7-day average.
    struct BodyPoint: Identifiable {
        let entry: TBBodyEntry
        let date: Date
        let value: Double
        let avg: Double?
        var id: String { entry.date }
    }

    /// Entries in the chosen range, oldest first.
    private var series: [BodyPoint] {
        let source = metric == .weight ? entries : entries.filter { $0.fat != nil }
        let pick: (TBBodyEntry) -> Double? = { metric == .weight ? $0.weight : $0.fat }
        let avg = TBBodyStore.rollingAverage(source, pick)
        let cutoff = range.days.flatMap { Calendar.current.date(byAdding: .day, value: -$0, to: Date()) }
        return source.enumerated().compactMap { i, e in
            guard let d = TBGymStore.dayFormat.date(from: e.date), let v = pick(e) else { return nil }
            if let cutoff, d < cutoff { return nil }
            return BodyPoint(entry: e, date: d, value: v, avg: avg[i])
        }
    }

    private var unit: String { metric == .weight ? "kg" : "%" }

    private var goalLine: Double? { metric == .weight ? body_.targetWeight : body_.goalFat }

    /// The weigh-in nearest the dragged date.
    private var selected: BodyPoint? {
        guard let selectedDate else { return nil }
        return series.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }

    private var chart: some View {
        let points = series
        return Chart {
            ForEach(points) { p in
                PointMark(x: .value("Date", p.date), y: .value(metric.rawValue, p.value))
                    .foregroundStyle(Color.tbMuted.opacity(0.7))
                    .symbolSize(24)
                if let a = p.avg {
                    LineMark(x: .value("Date", p.date), y: .value("7-day average", a))
                        .foregroundStyle(metric == .weight ? Color.tbGold : Color.tbProteinC)
                        .lineStyle(StrokeStyle(lineWidth: 2.5))
                        .interpolationMethod(.monotone)
                }
            }
            if let goal = goalLine {
                RuleMark(y: .value("Goal", goal))
                    .foregroundStyle(Color.tbProteinC.opacity(0.8))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Goal \(tbNum(goal)) \(unit)").font(.caption2).foregroundColor(.tbProteinC)
                    }
            }
            if let sel = selected {
                RuleMark(x: .value("Selected", sel.date))
                    .foregroundStyle(Color.tbMuted.opacity(0.5))
                PointMark(x: .value("Date", sel.date), y: .value(metric.rawValue, sel.value))
                    .foregroundStyle(metric == .weight ? Color.tbGold : Color.tbProteinC)
                    .symbolSize(90)
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXSelection(value: $selectedDate)
        .frame(height: 220)
        .overlay {
            if points.isEmpty {
                Text(metric == .fat ? "No body fat logged in this range." : "No weigh-ins in this range.")
                    .font(.footnote).foregroundColor(.tbMuted)
            }
        }
    }

    /// The picked weigh-in (or the latest) with edit and delete.
    private var selectionRow: some View {
        let shown = selected?.entry ?? series.last?.entry ?? entries.last
        return Group {
            if let e = shown {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(TBGymStore.dayFormat.date(from: e.date)?.formatted(date: .abbreviated, time: .omitted) ?? e.date)
                            .font(.caption).foregroundColor(.tbMuted)
                        HStack(spacing: 6) {
                            Text("\(tbNum(e.weight)) kg").font(.headline.monospacedDigit())
                            if let fat = e.fat { Text("\(tbNum(fat))%").font(.subheadline.monospacedDigit()).foregroundColor(.tbMuted) }
                        }
                    }
                    Spacer()
                    Button("Edit") { sheet = .edit(e) }.buttonStyle(.bordered)
                    Button(role: .destructive) { body_.delete(e.date); selectedDate = nil } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Delete weigh-in")
                }
            }
        }
    }

}

struct TBWeighInView: View {
    @Environment(TBBodyStore.self) private var body_
    @Environment(\.dismiss) private var dismiss
    /// A weigh-in being edited; nil = a new one.
    var existing: TBBodyEntry? = nil
    @State private var date = Date()
    @State private var weight = ""
    @State private var fat = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Date", selection: $date, in: ...Date(), displayedComponents: .date)
                    HStack {
                        Text("Weight")
                        Spacer()
                        TextField("70.0", text: $weight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
                        Text("kg").foregroundColor(.tbMuted)
                    }
                    HStack {
                        Text("Body fat (optional)")
                        Spacer()
                        TextField("—", text: $fat).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
                        Text("%").foregroundColor(.tbMuted)
                    }
                }
                .listRowBackground(Color.tbCard)
                if let error { Text(error).foregroundColor(.tbLossRed).listRowBackground(Color.clear) }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle(existing == nil ? "Weigh-in" : "Edit weigh-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear {
                if let e = existing {
                    date = TBGymStore.dayFormat.date(from: e.date) ?? Date()
                    weight = tbNum(e.weight); fat = e.fat.map(tbNum) ?? ""
                } else if let last = body_.entries.last {
                    weight = tbNum(last.weight); fat = last.fat.map(tbNum) ?? ""
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        guard let w = tbParseBody(weight), w > 20, w < 400 else { error = "Enter your weight in kg."; return }
        let f = tbParseBody(fat)
        if let f, !(2...70).contains(f) { error = "Body fat should be between 2 and 70%."; return }
        let key = TBGymStore.key(date)
        // Moving an edited weigh-in to another day removes it from the old one.
        if let existing, existing.date != key { body_.delete(existing.date) }
        body_.save(TBBodyEntry(date: key, weight: w, fat: f))
        dismiss()
    }
}

struct TBBodyGoalView: View {
    @Environment(TBBodyStore.self) private var body_
    @Environment(\.dismiss) private var dismiss
    @State private var weight = ""
    @State private var fat = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Target weight")
                        Spacer()
                        TextField("—", text: $weight).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
                        Text("kg").foregroundColor(.tbMuted)
                    }
                    HStack {
                        Text("Target body fat")
                        Spacer()
                        TextField("—", text: $fat).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
                        Text("%").foregroundColor(.tbMuted)
                    }
                }
                .listRowBackground(Color.tbCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("Body goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let w = tbParseBody(weight).flatMap { $0 > 0 ? $0 : nil }
                        let f = tbParseBody(fat).flatMap { $0 > 0 && $0 < 70 ? $0 : nil }
                        body_.setGoal(weight: w, fat: f)
                        dismiss()
                    }
                }
            }
            .onAppear {
                weight = body_.goalWeight.map(tbNum) ?? ""
                fat = body_.goalFat.map(tbNum) ?? ""
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Plan and weekly review

/// The body goal's phase and the daily targets it sets, with a button to use them when they're not in use.
struct TBGoalPlanCard: View {
    @Environment(TBBodyStore.self) private var body_
    let plan: TBGoalPlan
    /// Bumped after "Use these targets" so the in-use check re-reads UserDefaults.
    @State private var refresh = 0

    var body: some View {
        let deficit = body_.planOverride ?? plan.deficit
        let protein = goalProtein
        let inUse = TBEnergyTarget.isFromGoal && abs(TBCalorieStore.shared.proteinGoal - protein) < 1
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(plan.phase.title).font(.headline)
                Text(plan.phase.blurb).font(.footnote).foregroundColor(.tbMuted)
            }
            HStack(alignment: .top) {
                TBStat(label: "Calories", value: tbDeficitText(deficit),
                       sub: typicalBurn.map { "≈ \(tbFmt0($0 - deficit)) kcal/day" }, color: .tbGold, size: 18)
                TBStat(label: "Protein", value: "\(tbFmt0(protein)) g", sub: "per day", color: .tbProteinC, size: 18)
                TBStat(label: "Time", value: plan.etaWeeks.map(tbEtaText) ?? "—",
                       sub: plan.phase == .recomp ? "Muscle sets the pace" : "At a steady pace", size: 18)
            }
            if body_.planOverride != nil {
                HStack {
                    Label("Adjusted by weekly review", systemImage: "sparkles").font(.caption).foregroundColor(.tbMuted)
                    Spacer()
                    Button("Reset") { body_.planOverride = nil }.font(.caption)
                }
            }
            if !inUse {
                Button {
                    TBEnergyTarget.fromGoal = true
                    TBCalorieStore.shared.proteinGoal = protein
                    refresh += 1
                } label: {
                    Text("Use these targets").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.tbGold)
                .foregroundStyle(Color.tbOnGold)
            }
        }
        .padding(.vertical, 6)
        .id(refresh)
    }

    /// The applied review's protein while its calorie target is in use, else the plan's.
    private var goalProtein: Double {
        if body_.planOverride != nil, let p = body_.reviews.last(where: { $0.applied == true })?.protein { return p }
        return plan.protein
    }

    /// NOOP's average daily burn over the last 7 completed days, with the weight-trend correction.
    private var typicalBurn: Double? {
        guard let app = AppModel.shared else { return nil }
        let data = TBEnergyData(repo: app.repo, profile: app.profile, food: TBCalorieStore.shared, bodyStore: body_)
        let days = data.days(8).filter { !$0.isToday && $0.source != .none }
        guard days.count >= 3 else { return nil }
        return days.reduce(0) { $0 + $1.outKcal } / Double(days.count) * data.calibration().factor
    }
}

/// The latest weekly review: verdict, summary, actions and the targets it recommends.
struct TBGoalReviewCard: View {
    @Environment(TBBodyStore.self) private var body_
    private var reviewer: TBGoalReviewer { TBGoalReviewer.shared }

    var body: some View {
        let today = TBDay.todayKey()
        VStack(alignment: .leading, spacing: 12) {
            if let r = body_.reviews.last {
                review(r)
            } else if !reviewer.running {
                Text(TBAPIKeyStore.effectiveKey == nil ? "Needs an Anthropic API key (Calories → AI settings)."
                     : reviewer.weighIns(body_, today: today) < TBGoalReviewer.minWeighIns
                        ? "Runs weekly once you have \(TBGoalReviewer.minWeighIns) weigh-ins this month."
                        : "No review yet.")
                    .font(.footnote).foregroundColor(.tbMuted)
            }
            if let e = reviewer.error {
                Text(e).font(.footnote).foregroundColor(.tbLossRed)
            }
            HStack {
                Button {
                    Task { await reviewer.run() }
                } label: {
                    if reviewer.running {
                        HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Reviewing…") }
                    } else {
                        Label("Review now", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(reviewer.running || TBAPIKeyStore.effectiveKey == nil)
                Spacer()
                let wait = reviewer.daysUntilDue(body_, today: today)
                if !body_.reviews.isEmpty && wait > 0 {
                    Text("Next in \(wait) day\(wait == 1 ? "" : "s")").font(.caption).foregroundColor(.tbMuted)
                }
            }
            let past = Array(body_.reviews.dropLast().reversed())
            if !past.isEmpty {
                DisclosureGroup("Past reviews (\(past.count))") {
                    ForEach(past) { r in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(tbShortDay(r.date)).font(.subheadline.weight(.semibold))
                                verdictChip(r)
                            }
                            Text(r.summary).font(.footnote).foregroundColor(.tbMuted)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .font(.subheadline)
                .tint(.tbMuted)
            }
        }
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func review(_ r: TBGoalReview) -> some View {
        HStack {
            Text(tbShortDay(r.date)).font(.subheadline.weight(.semibold))
            verdictChip(r)
            Spacer()
            if let eta = r.etaWeeks, eta > 0 {
                Text("Goal \(tbEtaText(eta))").font(.caption).foregroundColor(.tbMuted)
            }
        }
        if !r.summary.isEmpty { Text(r.summary).font(.subheadline) }
        if !r.actions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(r.actions.enumerated()), id: \.offset) { _, a in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Image(systemName: "checkmark.circle").font(.caption).foregroundColor(.tbGold)
                        Text(a).font(.footnote)
                    }
                }
            }
        }
        if r.deficit != nil || r.protein != nil {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("RECOMMENDED").font(.system(size: 10.5, weight: .medium)).tracking(0.7).foregroundColor(.tbMuted)
                    Text([r.deficit.map(tbDeficitText), r.protein.map { "\(tbFmt0($0)) g protein" }]
                            .compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                Spacer()
                if isInUse(r) {
                    Label("In use", systemImage: "checkmark").font(.caption).foregroundColor(.tbProteinC)
                } else {
                    Button("Apply") { reviewer.apply(r) }
                        .buttonStyle(.borderedProminent).tint(.tbGold).foregroundStyle(Color.tbOnGold)
                }
            }
        }
    }

    /// True when the review's targets are the ones in use.
    private func isInUse(_ r: TBGoalReview) -> Bool {
        let d = r.deficit.map { abs(TBEnergyTarget.deficit - $0) < 1 && TBEnergyTarget.isFromGoal } ?? true
        let p = r.protein.map { abs(TBCalorieStore.shared.proteinGoal - $0) < 1 } ?? true
        return d && p
    }

    private func verdictChip(_ r: TBGoalReview) -> some View {
        let color: Color = switch r.verdict {
        case "on_track": .tbProteinC
        case "too_fast", "too_slow": .tbFatC
        case "stalled", "off_track": .tbLossRed
        default: .tbMuted
        }
        return Text(r.verdictTitle)
            .font(.caption.weight(.semibold))
            .foregroundColor(color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.15)))
    }
}
