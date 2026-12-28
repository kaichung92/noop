import SwiftUI
import Charts
import StrandDesign

private func tbParseBody(_ s: String) -> Double? {
    Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
}

/// Weight and body fat: the weight dial, a card per number, fat vs lean, progress toward the goal, the
/// weigh-ins chart, the plan, the weekly review, and recent weigh-ins.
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
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                dial
                numbers
                if let w = body_.currentWeight, let f = body_.currentFat { composition(weight: w, fat: f) }
                goalSection
                chartPanel
                if let plan = body_.plan {
                    TBGoalPlanCard(plan: plan).padding(.top, 8)
                    VStack(alignment: .leading, spacing: 8) {
                        tbCaps("Weekly review")
                        TBGoalReviewCard()
                    }
                    .padding(16)
                    .background(NoopPanelSurface(cornerRadius: 22))
                    .padding(.top, 4)
                }
                if !entries.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        lastWeighInTile
                        monthTile
                    }
                    .padding(.top, 4)
                    recentPanel
                }
            }
            .padding(16)
        }
        .background(TBPageBackground())
        .navigationTitle("Body")
        .navigationBarTitleDisplayMode(.inline)
        .task { TBGoalReviewer.shared.runIfDue() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { sheet = .goal } label: { Label("Edit goal", systemImage: "target") }
                    Button { sheet = .importData } label: {
                        Label("Import from Android Toolbox", systemImage: "square.and.arrow.down")
                    }
                } label: { Image(systemName: "ellipsis") }
                    .accessibilityLabel("More")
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

    // MARK: Now

    private var dial: some View {
        TBBodyDial(
            progress: TBBodyProgress(now: body_.currentWeight,
                                     start: body_.goalSince.flatMap { body_.averages(on: $0).weight },
                                     goal: body_.targetWeight, pace: TBBodyStore.trendPerWeek(entries),
                                     planWeeks: body_.plan?.etaWeeks),
            logWeight: { sheet = .weighIn }, editGoal: { sheet = .goal })
    }

    /// The weigh-ins of the last eight weeks, as 7-day averages of whatever `value` picks.
    private func recent(_ value: @escaping (TBBodyEntry) -> Double?) -> [Double] {
        let list = entries.filter { value($0) != nil }
        guard let last = list.last else { return [] }
        let from = TBBodyStore.dayNumber(last.date) - 55
        return zip(list, TBBodyStore.rollingAverage(list, value))
            .filter { TBBodyStore.dayNumber($0.0.date) >= from }.compactMap(\.1)
    }

    @ViewBuilder private var numbers: some View {
        TBSectionTitle("Body")
        paceCard
        if let fat = body_.currentFat {
            TBNumberCard("Body fat", value: "\(tbKg(fat))%", values: recent { $0.fat })
        }
        if let lean = TBBodyStore.leanMass(entries) {
            TBNumberCard("Lean mass", value: "\(tbKg(lean)) kg", values: recent { $0.leanMass })
        }
        if let plan = body_.plan {
            Button { sheet = .goal } label: {
                TBNumberCard(title: "Goal plan", icon: "checkmark.circle.fill", word: plan.phase.title,
                             value: tbDeficitText(plan.deficit)) {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold))
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Edit goal")
        }
    }

    private var paceCard: some View {
        // trendPerWeek needs 6+ weigh-ins spanning 2+ weeks within the last 4.
        let lastDay = entries.last.map { TBBodyStore.dayNumber($0.date) } ?? 0
        let count = entries.filter { lastDay - TBBodyStore.dayNumber($0.date) <= 27 }.count
        let wait = count < 6 ? "After \(6 - count) more weigh-in\(count == 5 ? "" : "s")" : "After 2 weeks of weigh-ins"
        let pace = TBBodyStore.trendPerWeek(entries)
        let trend: TBTrend? = pace.map { $0 >= 0.05 ? .rising : $0 <= -0.05 ? .falling : .steady }
        return TBNumberCard(title: "Weekly pace", icon: trend?.icon, word: trend?.word,
                            value: pace.map { String(format: "%.2f kg a week", abs($0)) } ?? wait) {
            TBTrendLine(values: recent { $0.weight })
        }
    }

    private func composition(weight: Double, fat: Double) -> some View {
        let fatKg = weight * fat / 100
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                tbCaps("Composition")
                Spacer()
                Text("\(tbKg(weight)) kg").font(.caption).monospacedDigit().foregroundColor(.tbMuted)
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    Rectangle().fill(TBBodyColors.fat).frame(width: geo.size.width * CGFloat(min(max(fat / 100, 0), 1)))
                    Rectangle().fill(TBBodyColors.lean)
                }
            }
            .frame(height: 10)
            .clipShape(Capsule())
            HStack {
                Text("Fat \(tbKg(fatKg)) kg").foregroundColor(TBBodyColors.fat)
                Spacer()
                Text("Lean \(tbKg(weight - fatKg)) kg").foregroundColor(TBBodyColors.lean)
            }
            .font(.caption.weight(.semibold)).monospacedDigit()
        }
        .padding(14)
        .background(NoopPanelSurface(cornerRadius: 20))
    }

    // MARK: Goal

    @ViewBuilder
    private var goalSection: some View {
        let goalLabel = [body_.goalWeight.map { "\(tbNum($0)) kg" }, body_.goalFat.map { "\(tbNum($0))%" }]
            .compactMap { $0 }.joined(separator: " · ")
        Button { sheet = .goal } label: {
            HStack {
                tbCaps(goalLabel.isEmpty ? "Goal" : "Goal · \(goalLabel)")
                Spacer()
                Image(systemName: "pencil").font(.caption).foregroundColor(.tbMuted)
            }
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 12)
        .accessibilityLabel(goalLabel.isEmpty ? "Set goal" : "Edit goal")

        let gauges = goalGauges
        if gauges.isEmpty {
            Button { sheet = .goal } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(goalLabel.isEmpty ? "Set a goal" : "Log a weigh-in with body fat")
                            .font(.system(size: 16, weight: .semibold)).foregroundColor(.tbText)
                        Text(goalLabel.isEmpty ? "A weight, a body fat %, or both" : "to see progress toward \(goalLabel)")
                            .font(.caption).foregroundColor(.tbMuted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundColor(.tbMuted)
                }
                .padding(14)
                .background(NoopPanelSurface(cornerRadius: 20))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            HStack(alignment: .top, spacing: 8) {
                ForEach(gauges) { g in TBGoalGaugeTile(gauge: g) }
            }
        }
    }

    /// Body fat, fat mass and lean mass for a body fat goal; weight for a weight-only goal.
    private var goalGauges: [TBGoalGauge] {
        let since = body_.goalSince
        let start = since.map { body_.averages(on: $0) }
        let sinceText = since.flatMap { TBGymStore.dayFormat.date(from: $0) }?.formatted(.dateTime.day().month(.abbreviated))
        var out: [TBGoalGauge] = []
        if let goalFat = body_.goalFat, let fat = body_.currentFat, let weight = body_.currentWeight {
            let goalWeight = body_.targetWeight ?? weight
            let fatKg = weight * fat / 100, goalFatKg = goalWeight * goalFat / 100
            let startFatKg = start.flatMap { s in s.weight.flatMap { w in s.fat.map { w * $0 / 100 } } }
            let startLean = start.flatMap { s in s.weight.flatMap { w in s.fat.map { w - w * $0 / 100 } } }
            out.append(TBGoalGauge(id: "fat%", title: "Body fat", now: fat, goal: goalFat, start: start?.fat,
                                   unit: "%", changeUnit: " pts", since: sinceText, color: .tbGold))
            out.append(TBGoalGauge(id: "fatkg", title: "Fat", now: fatKg, goal: goalFatKg, start: startFatKg,
                                   unit: " kg", changeUnit: " kg", since: sinceText, color: TBBodyColors.fat))
            out.append(TBGoalGauge(id: "lean", title: "Lean", now: weight - fatKg, goal: goalWeight - goalFatKg, start: startLean,
                                   unit: " kg", changeUnit: " kg", since: sinceText, color: TBBodyColors.lean))
        } else if let goalWeight = body_.goalWeight, let weight = body_.currentWeight {
            out.append(TBGoalGauge(id: "weight", title: "Weight", now: weight, goal: goalWeight, start: start?.weight,
                                   unit: " kg", changeUnit: " kg", since: sinceText, color: .tbGold))
        }
        return out
    }

    // MARK: Chart

    private var chartPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                tbCaps("Weigh-ins")
                Spacer()
                Picker("Metric", selection: $metric) {
                    ForEach(Metric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 170)
            }
            if entries.isEmpty {
                Text("No weigh-ins yet. Tap Log weight to add one.").font(.subheadline).foregroundColor(.tbMuted)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                chart
                Picker("Range", selection: $range) {
                    ForEach(ChartRange.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if let sel = selected {
                    Button { sheet = .edit(sel.entry) } label: {
                        HStack {
                            Text(dayName(sel.entry.date)).foregroundColor(.tbMuted)
                            Text("\(tbKg(sel.entry.weight)) kg").fontWeight(.semibold)
                            if let f = sel.entry.fat { Text("\(tbKg(f))%").foregroundColor(.tbMuted) }
                            Spacer()
                            Text("Edit").foregroundColor(.tbGold)
                        }
                        .font(.subheadline).monospacedDigit()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .background(NoopPanelSurface(cornerRadius: 22))
        .padding(.top, 4)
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

    // MARK: Weigh-in tiles

    private var lastWeighInTile: some View {
        let e = entries.last
        let prev = entries.dropLast().last
        return tile {
            tbCaps("Last weigh-in")
            Text(e.map { "\(tbKg($0.weight)) kg" } ?? "—").font(.system(size: 18, weight: .bold)).monospacedDigit()
                .foregroundColor(.tbText)
            Text(e.map { [dayName($0.date), $0.fat.map { "\(tbKg($0))%" }].compactMap { $0 }.joined(separator: " · ") } ?? "")
                .font(.caption).monospacedDigit().foregroundColor(.tbMuted)
            Text(e.flatMap { e in prev.map { String(format: "%+.1f vs %@", e.weight - $0.weight, dayName($0.date)) } } ?? " ")
                .font(.caption).monospacedDigit().foregroundColor(.tbText).padding(.top, 3)
        }
    }

    private var monthTile: some View {
        let today = TBGymStore.dayFormat.string(from: Date())
        let month = String(today.prefix(7))
        let count = entries.filter { $0.date.hasPrefix(month) }.count
        // Days in a row with a weigh-in, counting back from today (or yesterday before today's).
        let have = Set(entries.map(\.date))
        var streak = 0
        var day = Date()
        if !have.contains(today) { day = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day }
        while have.contains(TBGymStore.dayFormat.string(from: day)) {
            streak += 1
            day = Calendar.current.date(byAdding: .day, value: -1, to: day) ?? day
        }
        return tile {
            tbCaps("This month")
            Text("\(count)").font(.system(size: 18, weight: .bold)).monospacedDigit().foregroundColor(.tbText)
            Text("weigh-in\(count == 1 ? "" : "s")").font(.caption).foregroundColor(.tbMuted)
            Text(streak > 1 ? "\(streak)-day streak" : " ").font(.caption).foregroundColor(.tbProteinC).padding(.top, 3)
        }
    }

    private var recentPanel: some View {
        let recent = Array(entries.suffix(6).reversed())
        return VStack(alignment: .leading, spacing: 0) {
            tbCaps("Recent").padding(.bottom, 4)
            ForEach(Array(recent.enumerated()), id: \.element.id) { i, e in
                let prev = entries.last(where: { $0.date < e.date })
                Button { sheet = .edit(e) } label: {
                    HStack(spacing: 10) {
                        Text(dayName(e.date)).font(.caption).foregroundColor(.tbMuted).frame(width: 64, alignment: .leading)
                        Text("\(tbKg(e.weight)) kg").font(.subheadline.weight(.semibold)).foregroundColor(.tbText)
                        Spacer()
                        if let f = e.fat { Text("\(tbKg(f))%").font(.subheadline).foregroundColor(.tbMuted) }
                        Text(prev.map { String(format: "%+.1f", e.weight - $0.weight) } ?? "—")
                            .font(.caption).foregroundColor(.tbMuted).frame(width: 40, alignment: .trailing)
                    }
                    .monospacedDigit()
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button { sheet = .edit(e) } label: { Label("Edit", systemImage: "pencil") }
                    Button(role: .destructive) { body_.delete(e.date) } label: { Label("Delete", systemImage: "trash") }
                }
                if i < recent.count - 1 { Divider().overlay(Color.tbStroke) }
            }
        }
        .padding(16)
        .background(NoopPanelSurface(cornerRadius: 22))
    }

    // MARK: Helpers

    private func tile<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) { content() }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(NoopPanelSurface(cornerRadius: 20))
    }

    /// "Today", "Yesterday", "Sat 28".
    private func dayName(_ key: String) -> String {
        guard let d = TBGymStore.dayFormat.date(from: key) else { return key }
        if Calendar.current.isDateInToday(d) { return "Today" }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.abbreviated).day())
    }
}

/// Kg and % with one decimal (body numbers move in tenths).
func tbKg(_ v: Double) -> String { String(format: "%.1f", v) }

/// Fat and lean colours on the Body screen.
enum TBBodyColors {
    static var fat: Color { .tbFatC }
    static var lean: Color { .tbProteinC }
}

/// One goal gauge: where you are against the goal, and the change since the goal was set.
struct TBGoalGauge: Identifiable {
    let id: String
    let title: String
    let now: Double
    let goal: Double
    let start: Double?
    let unit: String
    let changeUnit: String
    let since: String?
    let color: Color

    /// Lower is better when the goal is below where you are.
    var lowerIsBetter: Bool { goal < (start ?? now) }

    /// How close you are to the goal: now ÷ goal when going up, goal ÷ now when going down.
    var fill: Double {
        guard now > 0, goal > 0 else { return 0 }
        return min(1, lowerIsBetter ? goal / now : now / goal)
    }

    var leftText: String {
        let left = goal - now
        if abs(left) < 0.05 { return "Goal reached" }
        let verb = left < 0 ? "to lose" : "to gain"
        return "\(tbKg(abs(left)))\(changeUnit) \(verb)"
    }

    /// "▲ 0.4 kg since 30 Nov", nil before there's a start value.
    var sinceText: String? {
        guard let start, let since else { return nil }
        let d = now - start
        if abs(d) < 0.05 { return "No change since \(since)" }
        return "\(d > 0 ? "▲" : "▼") \(tbKg(abs(d)))\(changeUnit) since \(since)"
    }

    /// Whether the change since the start is toward the goal.
    var movingRight: Bool {
        guard let start else { return false }
        return lowerIsBetter ? now < start : now > start
    }
}

/// A half-gauge tile: the fill shows how close you are to the goal, with now → goal, what's left and the
/// change since the goal was set.
struct TBGoalGaugeTile: View {
    let gauge: TBGoalGauge

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            tbCaps(gauge.title)
            ZStack(alignment: .bottom) {
                TBHalfArc(fraction: 1).stroke(Color.tbTrack, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                TBHalfArc(fraction: gauge.fill).stroke(gauge.color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                VStack(spacing: 0) {
                    Text(tbKg(gauge.now)).font(.system(size: 17, weight: .bold)).monospacedDigit().foregroundColor(.tbText)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text("→ \(tbKg(gauge.goal))\(gauge.unit)").font(.system(size: 10)).monospacedDigit().foregroundColor(.tbMuted)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .aspectRatio(1.7, contentMode: .fit)
            .padding(.horizontal, 2)
            .padding(.top, 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(gauge.title) \(tbKg(gauge.now)), goal \(tbKg(gauge.goal)), \(Int((gauge.fill * 100).rounded())) percent of the way")
            Text(gauge.leftText).font(.caption).monospacedDigit().foregroundColor(gauge.color)
                .lineLimit(1).minimumScaleFactor(0.75)
            if let s = gauge.sinceText {
                Text(s).font(.caption2).monospacedDigit().foregroundColor(gauge.movingRight ? .tbProteinC : .tbMuted)
                    .lineLimit(2).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(NoopPanelSurface(cornerRadius: 20))
    }
}

/// The top half of a circle, drawn left to right up to `fraction`, inset for a stroke.
struct TBHalfArc: Shape {
    var fraction: Double

    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 5
        let r = min(rect.width / 2, rect.height) - inset
        let center = CGPoint(x: rect.midX, y: rect.maxY - inset)
        var p = Path()
        let f = min(max(fraction, 0), 1)
        guard f > 0 else { return p }
        // From the left end over the top (y grows downwards, so angles past π go up).
        let steps = max(2, Int(48 * f))
        for i in 0...steps {
            let a = Double.pi + Double.pi * f * Double(i) / Double(steps)
            let pt = CGPoint(x: center.x + r * CGFloat(cos(a)), y: center.y + r * CGFloat(sin(a)))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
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
                    TBFieldRow(title: "Weight", text: $weight, unit: "kg", placeholder: "70.0", autofocus: existing == nil)
                    TBFieldRow(title: "Body fat (optional)", text: $fat, unit: "%", placeholder: "—")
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
                    TBFieldRow(title: "Target weight", text: $weight, unit: "kg", placeholder: "—")
                    TBFieldRow(title: "Target body fat", text: $fat, unit: "%", placeholder: "—")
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

/// The body goal's phase and the daily targets it sets, as three tiles, with a button to use them when
/// they're not in use.
struct TBGoalPlanCard: View {
    @Environment(TBBodyStore.self) private var body_
    let plan: TBGoalPlan
    /// Bumped after "Use these targets" so the in-use check re-reads UserDefaults.
    @State private var refresh = 0

    var body: some View {
        let deficit = body_.planOverride ?? plan.deficit
        let protein = goalProtein
        let inUse = TBEnergyTarget.isFromGoal && abs(TBCalorieStore.shared.proteinGoal - protein) < 1
        // With day types on: the base above, this week's average (what the scale sees) and the time to
        // the goal at that average.
        let week = weekAverage
        let eta: Double? = {
            guard let e = plan.etaWeeks else { return nil }
            guard let week, deficit > 0, week > 0, plan.phase != .recomp, plan.phase != .maintain else { return e }
            return e * deficit / week
        }()
        VStack(alignment: .leading, spacing: 8) {
            tbCaps("Plan · \(plan.phase.title)").padding(.horizontal, 4)
            HStack(alignment: .top, spacing: 8) {
                tile(week == nil ? "Calories" : "Base", deficit == 0 ? "At burn" : tbFmt0(abs(deficit)), .tbGold,
                     deficit == 0 ? "maintain" : deficit > 0 ? "under burn" : "over burn",
                     week.map { $0 >= 0 ? "week ≈ \(tbFmt0($0)) under" : "week ≈ \(tbFmt0(-$0)) over" } ?? typicalBurn.map { "≈ \(tbFmt0($0 - deficit))/day" })
                tile("Protein", week == nil ? "\(tbFmt0(protein)) g" : "\(tbFmt0(proteinRange.low))–\(tbFmt0(proteinRange.high))", .tbProteinC,
                     week == nil ? "per day" : "g, by day type", nil)
                tile("Time", eta.map(tbEtaText) ?? "—", .tbText,
                     plan.phase == .recomp ? "muscle sets pace" : plan.phase == .maintain ? "hold steady"
                        : week == nil ? "at a steady pace" : "at this week's pace", nil)
            }
            if body_.planOverride != nil {
                HStack {
                    Label("Adjusted by weekly review", systemImage: "sparkles")
                    Spacer()
                    Button("Reset") { body_.planOverride = nil }.foregroundColor(.tbGold)
                }
                .font(.caption).foregroundColor(.tbMuted).padding(.horizontal, 4)
            }
            if inUse {
                Label("In use on the Calories screen", systemImage: "checkmark.circle")
                    .font(.caption).foregroundColor(.tbMuted).padding(.horizontal, 4)
            } else {
                Button {
                    TBEnergyTarget.fromGoal = true
                    TBCalorieStore.shared.proteinGoal = protein
                    refresh += 1
                } label: { Text("Use these targets").frame(maxWidth: .infinity) }
                    .buttonStyle(TBPillButtonStyle(prominent: true))
            }
        }
        .id(refresh)
    }

    private func tile(_ title: String, _ value: String, _ color: Color, _ sub: String, _ sub2: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            tbCaps(title)
            Text(value).font(.system(size: 18, weight: .bold)).monospacedDigit().foregroundColor(color)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(sub).font(.caption).foregroundColor(.tbMuted).lineLimit(1).minimumScaleFactor(0.8)
            if let sub2 { Text(sub2).font(.caption).monospacedDigit().foregroundColor(.tbMuted).lineLimit(1).minimumScaleFactor(0.8) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(NoopPanelSurface(cornerRadius: 20))
    }

    /// The applied review's protein while its calorie target is in use, else the plan's.
    private var goalProtein: Double {
        if body_.planOverride != nil, let p = body_.reviews.last(where: { $0.applied == true })?.protein { return p }
        return plan.protein
    }

    /// This week's average kcal under burn across its day types, or nil when day types are off.
    private var weekAverage: Double? {
        guard let app = AppModel.shared else { return nil }
        let data = TBEnergyData(repo: app.repo, profile: app.profile, food: TBCalorieStore.shared, bodyStore: body_)
        return TBDayPlanner(data: data).weekAverageDeficit(data.todayKey())
    }

    /// The lowest and highest protein target across the day types in use.
    private var proteinRange: (low: Double, high: Double) {
        guard let app = AppModel.shared else { return (0, 0) }
        let data = TBEnergyData(repo: app.repo, profile: app.profile, food: TBCalorieStore.shared, bodyStore: body_)
        let planner = TBDayPlanner(data: data)
        let values = [TBDayType.training, .rest, .holiday].map { planner.protein($0) }
        return (values.min() ?? 0, values.max() ?? 0)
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
