import SwiftUI
import StrandDesign

/// The one calories screen: in vs out (NOOP's burn), protein / carbs / fat, what you ate,
/// ways to add food, and the history.
struct TBFoodView: View {
    @Environment(TBCalorieStore.self) private var store
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    /// Open one of the add sheets on arrival (from a widget button).
    var initialSheet: Sheet? = nil
    @State private var openedInitial = false
    @State private var bodyStore = TBBodyStore.shared
    /// The base calorie target, read live: it can change on another screen (Coach, the body goal).
    private var deficit: Double { TBEnergyTarget.deficit }
    /// The day picked with ‹ ›, or nil for NOOP's current day.
    @State private var pickedDay: Date?
    @State private var sheet: Sheet?
    @State private var confirmClear = false
    @State private var editing: TBLogEntry?
    /// Meals opened to show their items.
    @State private var expanded: Set<TBMeal> = []

    enum Sheet: Identifiable {
        case addFood, quickAdd, newRecipe, goals, aiEstimate, aiCamera, aiGallery, aiSettings, dayTypes, dayRange
        var id: Int { hashValue }
    }

    /// The day on screen. Defaults to NOOP's Today day, which stays on yesterday until 04:00 or waking.
    private var day: Date { pickedDay ?? TBDay.todayDate(repo) }
    private var dayKey: String { TBCalorieStore.dayFormat.string(from: day) }
    private var todayKey: String { TBDay.todayKey(repo) }
    private var isShowingToday: Bool { dayKey == todayKey }
    /// A day still to come: only planning happens there.
    private var isFuture: Bool { dayKey > todayKey }
    private var entries: [TBLogEntry] { store.entries(day) }
    private var plannedItems: [TBLogEntry] { store.plannedEntries(day) }
    /// Days can be planned up to two weeks ahead.
    private static let planAhead = 14
    /// Changes whenever a figure the Calories widget shows could have changed.
    private var widgetKey: String {
        let todayLog = store.logs[todayKey] ?? []
        return "\(todayKey)|\(todayLog.count)|\(todayLog.reduce(0) { $0 + $1.kcal })|\(deficit)|\(store.proteinGoal)|\(TBDayTypeStore.shared.assignments[todayKey]?.rawValue ?? "auto")|\(repo.days.last?.activeKcalEst ?? 0)"
    }
    private var data: TBEnergyData { TBEnergyData(repo: repo, profile: profile, food: store, bodyStore: bodyStore) }

    var body: some View {
        List {
            Section { summary }
                .listRowBackground(Color.tbCard)

            Section { TBWeekBudgetCard(data: data) { pickedDay = $0 } }
                .listRowBackground(Color.tbCard)

            if !plannedItems.isEmpty || isFuture {
                Section {
                    if plannedItems.isEmpty {
                        Text("Nothing planned yet. Add food with + to plan it.").foregroundColor(.tbMuted).font(.subheadline)
                    }
                    ForEach(TBMeal.allCases) { meal in
                        let items = plannedItems.filter { $0.mealOrDefault == meal }
                        if !items.isEmpty { plannedGroup(meal, items) }
                    }
                } header: {
                    HStack {
                        Text("Planned")
                        Spacer()
                        if !isFuture && !plannedItems.isEmpty {
                            Button("Ate all") { for e in plannedItems { store.markEaten(e, on: day) } }
                                .font(.caption).foregroundColor(.tbGold)
                        }
                    }
                } footer: {
                    if !plannedItems.isEmpty {
                        Text(isFuture ? "Planned food doesn't count until you tick it off on the day."
                                      : "Tick off what you ate; the rest doesn't count.")
                    }
                }
                .listRowBackground(Color.tbCard)
            }

            if !isFuture {
            Section {
                if entries.isEmpty {
                    Text("Nothing logged yet.").foregroundColor(.tbMuted).font(.subheadline)
                }
                ForEach(TBMeal.allCases) { meal in
                    let items = entries.filter { $0.mealOrDefault == meal }
                    if !items.isEmpty { mealGroup(meal, items) }
                }
            } header: {
                HStack {
                    Text("Eaten")
                    Spacer()
                    if !entries.isEmpty { Button("Clear day") { confirmClear = true }.font(.caption).foregroundColor(.tbLossRed) }
                }
            }
            .listRowBackground(Color.tbCard)
            }

            TBEnergyHistory(data: data, deficit: deficit, selectedDay: dayKey) { pickedDay = $0 }
        }
        .scrollContentBackground(.hidden)
        .background(Color.tbBg)
        .contentMargins(.bottom, 88, for: .scrollContent)  // room for the + button
        .overlay(alignment: .bottomTrailing) { addButton }
        .navigationTitle("Calories")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Targets", systemImage: "target") { sheet = .goals }
                    Button("Day types", systemImage: "calendar.day.timeline.left") { sheet = .dayTypes }
                    Button("AI settings", systemImage: "key.fill") { sheet = .aiSettings }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Food settings")
            }
        }
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .addFood: TBFoodPickerView(mode: .log(day: day))
                case .quickAdd: TBQuickAddView(day: day)
                case .newRecipe: TBRecipeView(editing: nil)
                case .goals: TBGoalsView()
                case .aiEstimate: TBAIEstimateView(day: day)
                case .aiCamera: TBAIEstimateView(day: day, startWithCamera: true)
                case .aiGallery: TBAIEstimateView(day: day, startWithGallery: true)
                case .aiSettings: TBAISettingsView()
                case .dayTypes: TBDayTypeSettingsView()
                case .dayRange: TBDayTypeRangeView(start: day)
                }
            }
            .environment(store)
        }
        .onAppear {
            store.syncAllToNOOPOnce(); bodyStore.syncWeightToNOOP()
            if let initialSheet, !openedInitial {
                openedInitial = true
                // Let the screen finish appearing; a sheet presented during that is dropped.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(450))
                    sheet = initialSheet
                }
            }
        }
        .task(id: widgetKey) {
            await TBAppleCalories.shared.refresh(repo)
            TBCaloriesWidgetPublisher.publish(data)
            TBFastAlerts.reschedule()
        }
        .onChange(of: sheet == nil) { _, closed in
            if closed { store.mealForNextAdd = nil }
        }
        .sheet(item: $editing) { e in TBLogEditView(entry: e, day: day).environment(store) }
        .confirmationDialog("Clear this day's log?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { store.clear(day) }
        }
    }

    // ── Planned ──

    private func plannedGroup(_ meal: TBMeal, _ items: [TBLogEntry]) -> some View {
        ForEach(items) { e in
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(meal.title) · \(e.name)").font(.system(size: 15, weight: .semibold)).foregroundColor(.tbText)
                    tbMacroText(e.amount, e.protein, e.carbs, e.fat, e.sugar).font(.caption).monospacedDigit()
                }
                Spacer()
                Text(tbFmt0(e.kcal)).font(.subheadline).monospacedDigit().foregroundColor(.tbMuted)
                if !isFuture {
                    Button("Ate it") { store.markEaten(e, on: day) }
                        .buttonStyle(TBPillButtonStyle(prominent: true, compact: true))
                }
            }
            .swipeActions {
                Button("Remove", role: .destructive) { store.removePlanned(e, on: day) }
            }
        }
    }

    // ── Meals ──

    private func mealGroup(_ meal: TBMeal, _ items: [TBLogEntry]) -> some View {
        let kcal = items.reduce(0) { $0 + $1.kcal }
        let isOpen = Binding(get: { expanded.contains(meal) },
                             set: { if $0 { expanded.insert(meal) } else { expanded.remove(meal) } })
        return DisclosureGroup(isExpanded: isOpen) {
            ForEach(items) { e in
                Button { editing = e } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(e.name).font(.system(size: 15, weight: .semibold)).foregroundColor(.tbText)
                            tbMacroText(e.amount, e.protein, e.carbs, e.fat, e.sugar).font(.caption).monospacedDigit()
                        }
                        Spacer()
                        Text("\(tbFmt0(e.kcal))").font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button("Remove", role: .destructive) { store.remove(e, on: day) }
                    Button("Edit") { editing = e }.tint(.tbCarbsC)
                }
            }
            Menu {
                addMenuItems(meal: meal)
            } label: {
                Label("Add to \(meal.title.lowercased())", systemImage: "plus").font(.subheadline).foregroundColor(.tbGold)
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: meal.icon).foregroundColor(.tbGold).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(meal.title).font(.system(size: 16, weight: .semibold)).foregroundColor(.tbText)
                        if !expanded.contains(meal) {
                            Text(items.map(\.name).joined(separator: ", "))
                                .font(.caption).foregroundColor(.tbMuted).lineLimit(1)
                        }
                    }
                    Spacer()
                    Text("\(tbFmt0(kcal)) kcal").font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
                }
                // Macros only when the meal is open, so the closed list stays one line per meal.
                if expanded.contains(meal) { mealMacros(items) }
            }
        }
    }

    /// The meal's calories split by protein / carbs / fat, with the four grams under it.
    @ViewBuilder
    private func mealMacros(_ items: [TBLogEntry]) -> some View {
        let hasMacros = items.contains { $0.protein != nil || $0.carbs != nil || $0.fat != nil }
        if hasMacros {
            let p = items.reduce(0) { $0 + ($1.protein ?? 0) }
            let c = items.reduce(0) { $0 + ($1.carbs ?? 0) }
            let f = items.reduce(0) { $0 + ($1.fat ?? 0) }
            let sg = items.reduce(0) { $0 + ($1.sugar ?? 0) }
            let total = max(p * 4 + c * 4 + f * 9, 1)
            VStack(alignment: .leading, spacing: 5) {
                TBBar(segments: [(p * 4 / total, .tbProteinC), (c * 4 / total, .tbCarbsC), (f * 9 / total, .tbFatC)], height: 6)
                HStack(spacing: 12) {
                    macroGrams("P", p, .tbProteinC)
                    macroGrams("C", c, .tbCarbsC)
                    macroGrams("F", f, .tbFatC)
                    macroGrams("S", sg, .tbSugarC)
                }
            }
            .padding(.leading, 32)
        }
    }

    private func macroGrams(_ letter: String, _ grams: Double, _ color: Color) -> some View {
        (Text(letter).fontWeight(.semibold).foregroundColor(color)
         + Text(" \(tbFmt0(grams))g").foregroundColor(.tbMuted))
            .font(.caption).monospacedDigit()
    }

    // ── Add ──

    /// The ways to add food; `meal` nil = the meal for the current time of day.
    @ViewBuilder
    private func addMenuItems(meal: TBMeal?) -> some View {
        if TBCameraPicker.isAvailable {
            Button { startAdd(.aiCamera, meal) } label: { Label("Snap a meal (AI)", systemImage: "camera") }
        }
        Button { startAdd(.aiEstimate, meal) } label: { Label("AI estimate from photos or text", systemImage: "sparkles") }
        Button { startAdd(.addFood, meal) } label: { Label("Search foods", systemImage: "magnifyingglass") }
        Button { startAdd(.quickAdd, meal) } label: { Label("Quick add calories", systemImage: "bolt.fill") }
        if meal == nil {
            Button { startAdd(.newRecipe, nil) } label: { Label("New recipe", systemImage: "list.bullet.rectangle") }
        }
    }

    private func startAdd(_ s: Sheet, _ meal: TBMeal?) {
        store.mealForNextAdd = meal
        if let meal { expanded.insert(meal) }
        sheet = s
    }

    /// Floating + at the bottom right; the menu holds every way to add food.
    private var addButton: some View {
        Menu {
            addMenuItems(meal: nil)
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color.tbOnGold)
                .frame(width: 58, height: 58)
                .background(Circle().fill(Color.tbGold))
                .shadow(color: Color.tbBg.opacity(0.5), radius: 8, y: 4)
        }
        .padding(.trailing, 20)
        .padding(.bottom, 16)
        .accessibilityLabel("Add food")
    }

    // ── Totals ──

    private var summary: some View {
        let energy = data.energy(on: day)
        // A day still to come shows what is planned, against a target built on your usual burn.
        let shown = isFuture ? plannedItems : entries
        let kcal = shown.reduce(0) { $0 + $1.kcal }
        let protein = shown.reduce(0) { $0 + ($1.protein ?? 0) }
        let carbs = shown.reduce(0) { $0 + ($1.carbs ?? 0) }
        let fat = shown.reduce(0) { $0 + ($1.fat ?? 0) }
        let sugar = shown.reduce(0) { $0 + ($1.sugar ?? 0) }
        let sugarOver = sugar > store.sugarLimit
        // The balance is exactly the two numbers shown: in minus NOOP's out (so far, for today).
        let out: Double? = isFuture || energy.source == .none ? nil : energy.outKcal
        let net = out.map { kcal - $0 }
        // What's left before the target; the weight-trend adjustment, when active, scales the burn.
        let cal = data.calibration()
        // With day types on, the day's own targets, built on the day's projected burn (today's: burned so far
        // plus resting burn until your usual bedtime, when NOOP's day ends).
        let planned = TBDayPlanner(data: data).day(dayKey)
        let projected: Double? = isFuture
            ? TBEnergyMath.typical(data.days(8)).map { $0 * cal.factor }
            : (energy.source == .none ? nil : data.targetBurn(energy, calibration: cal))
        let kcalTarget: Double? = planned.flatMap { p in p.isFast ? 0 : projected.flatMap { p.kcalTarget(burn: $0) } }
        let left: Double?
        if let planned {
            left = planned.isOpen ? nil : kcalTarget.map { $0 - kcal }
        } else {
            left = projected.map { $0 - deficit - kcal }
        }
        // Today: where the day lands by bedtime if nothing more is eaten (the headline, and the landing tick).
        let landing: Double? = isShowingToday && !isFuture ? projected.map { kcal - $0 } : nil
        let onTarget = landing.map { $0 <= barTargetFor(planned, projected) + 0.5 }
        let barTarget = barTargetFor(planned, projected)
        let proteinGoal = planned?.protein ?? store.proteinGoal
        let macroGoals = planned?.macros(kcal: kcalTarget)
        let kp = protein * 4, kc = carbs * 4, kf = fat * 9
        let macroKcal = kp + kc + kf

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.bordered)
                Spacer()
                Text(dayTitle).font(.headline)
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.bordered)
                    .disabled(isAtPlanLimit)
            }

            if let planned {
                HStack {
                    TBDayTypeChip(key: dayKey, planned: planned, targets: { t in
                        let planner = TBDayPlanner(data: data)
                        guard let p = planner.day(dayKey, as: t) else { return nil }
                        let protein = p.isFast ? "" : " · \(tbFmt0(p.protein)) g protein"
                        if p.isOpen { return "No limit" + protein }
                        guard let kcal = p.isFast ? 0 : projected.flatMap({ p.kcalTarget(burn: $0) }) else { return nil }
                        return "\(tbFmt0(kcal)) kcal" + protein
                    }, onSettings: { sheet = .dayTypes }, onRange: { sheet = .dayRange })
                    Spacer()
                    if planned.isFast, isShowingToday, let h = TBFasting.hours() {
                        Label("Fasted \(TBFasting.hoursText(h))", systemImage: "hourglass")
                            .font(.subheadline.weight(.semibold)).monospacedDigit().foregroundColor(TBDayType.fast.color)
                    } else if let kcalTarget, !planned.isFast {
                        Text("Target \(tbFmt0(kcalTarget)) kcal").font(.subheadline).monospacedDigit().foregroundColor(.tbMuted)
                    } else if planned.isOpen {
                        Text("No limit today").font(.subheadline).foregroundColor(.tbMuted)
                    }
                }
            }

            // Balance
            VStack(alignment: .leading, spacing: 4) {
                Text(isFuture ? "PLANNED" : landing != nil ? "BALANCE · BY BEDTIME" : "BALANCE")
                    .font(.system(size: 10.5, weight: .medium)).tracking(1.1).foregroundColor(.tbMuted)
                HStack(alignment: .firstTextBaseline) {
                    Text((landing ?? net).map { "\(tbSigned($0)) kcal" } ?? "—")
                        .font(.system(size: 30, weight: .bold)).monospacedDigit()
                        .foregroundColor(onTarget.map { $0 ? Color.tbProteinC : Color.tbLossRed }
                                         ?? net.map { $0 <= 0 ? Color.tbProteinC : Color.tbLossRed } ?? Color.tbMuted)
                    Spacer()
                    if let left {
                        Text(left >= 0 ? "\(tbFmt0(left)) left" : "\(tbFmt0(-left)) over")
                            .font(.subheadline).monospacedDigit()
                            .foregroundColor(left >= 0 ? .tbMuted : .tbLossRed)
                    }
                }
                Text(isFuture ? "\(tbFmt0(kcal)) kcal planned" + (projected.map { " · usual burn \(tbFmt0($0))" } ?? "")
                              : "\(tbFmt0(kcal)) in · \(out.map(tbFmt0) ?? "—") out" + (landing != nil ? net.map { " · \(tbSigned($0)) so far" } ?? "" : ""))
                    .font(.footnote).monospacedDigit().foregroundColor(.tbMuted)
                if landing != nil, let projected {
                    Text("~\(tbFmt0(projected)) burned by bedtime (\(TBBurnForecast.bedtimeText(repo.sleeps)))")
                        .font(.footnote).monospacedDigit().foregroundColor(.tbMuted)
                }
                CaloriesBalanceBar(net: net, target: barTarget, landing: landing, height: 6)
                    .padding(.top, 6)
                calibrationNote(cal)
                if let planned, planned.cheatPayback >= 1 {
                    Label("\(tbFmt0(planned.cheatPayback)) kcal less to make up this week's cheat day", systemImage: "arrow.uturn.backward")
                        .font(.caption).foregroundColor(.tbMuted).lineLimit(1).minimumScaleFactor(0.8)
                }
            }

            Divider().overlay(Color.tbStroke)

            // Nutrition
            HStack(alignment: .center, spacing: 12) {
                ProteinHalfGauge(grams: protein, goal: proteinGoal, width: 118)
                HStack(alignment: .top, spacing: 8) {
                    macroColumn("Carbs", "\(tbFmt0(carbs))g", macroGoals.map { "of \(tbFmt0($0.carbs))g" } ?? pct(kc, macroKcal), .tbCarbsC,
                                alert: macroGoals.map { carbs > $0.carbs + 10 } ?? false)
                    macroColumn("Fat", "\(tbFmt0(fat))g", macroGoals.map { "of \(tbFmt0($0.fat))g" } ?? pct(kf, macroKcal), .tbFatC,
                                alert: macroGoals.map { fat > $0.fat + 5 } ?? false)
                    macroColumn("Sugar", "\(tbFmt0(sugar))g",
                                sugarOver ? "\(tbFmt0(sugar - store.sugarLimit)) over" : "of \(tbFmt0(store.sugarLimit))",
                                sugarOver ? .tbLossRed : .tbSugarC, alert: sugarOver)
                }
            }
            if macroKcal > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    TBBar(segments: [(kp / macroKcal, .tbProteinC), (kc / macroKcal, .tbCarbsC), (kf / macroKcal, .tbFatC)])
                    Text("Calories from protein \(pct(kp, macroKcal)) · carbs \(pct(kc, macroKcal)) · fat \(pct(kf, macroKcal))")
                        .font(.caption).foregroundColor(.tbMuted)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func macroColumn(_ label: String, _ value: String, _ sub: String, _ color: Color, alert: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.system(size: 10.5, weight: .medium)).tracking(0.7).foregroundColor(.tbMuted)
            Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundColor(color)
                .lineLimit(1).minimumScaleFactor(0.7)
            Text(sub).font(.caption).monospacedDigit().foregroundColor(alert ? .tbLossRed : .tbMuted)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Where the target comes from (the body goal), and a tag when the weight trend has moved it.
    @ViewBuilder
    private func calibrationNote(_ cal: TBCalibration) -> some View {
        let goal = TBEnergyTarget.isFromGoal ? TBBodyStore.shared.plan : nil
        if goal != nil || cal.isActive {
            HStack(spacing: 12) {
                if let goal {
                    Label("\(goal.phase.title) · \(tbDeficitText(deficit))", systemImage: "target")
                }
                if cal.isActive {
                    Label("\(String(format: "%+.0f%%", (cal.factor - 1) * 100)) from weight trend", systemImage: "scalemass")
                }
            }
            .font(.caption).foregroundColor(.tbMuted).lineLimit(1).minimumScaleFactor(0.8)
        }
    }

    /// The bar's target tick as a net (−kcal under burn): the day type's, else the base target.
    private func barTargetFor(_ planned: TBPlannedDay?, _ projected: Double?) -> Double {
        planned.map { p in -(projected.map { p.displayDeficit(burn: $0) } ?? (p.deficit ?? 0)) } ?? -deficit
    }

    private func pct(_ part: Double, _ total: Double) -> String {
        total > 0 ? "\(Int((part / total * 100).rounded()))%" : "—"
    }



    private var dayTitle: String {
        let nice = day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if isShowingToday { return "Today · \(nice)" }
        if isFuture {
            if let t = Calendar.current.date(byAdding: .day, value: 1, to: TBDay.todayDate(repo)),
               Calendar.current.isDate(day, inSameDayAs: t) { return "Tomorrow · \(nice)" }
            return "\(nice) · plan"
        }
        if let y = Calendar.current.date(byAdding: .day, value: -1, to: TBDay.todayDate(repo)),
           Calendar.current.isDate(day, inSameDayAs: y) { return "Yesterday · \(nice)" }
        return nice
    }

    private var isAtPlanLimit: Bool {
        guard let limit = Calendar.current.date(byAdding: .day, value: Self.planAhead, to: TBDay.todayDate(repo)) else { return true }
        return dayKey >= TBCalorieStore.dayFormat.string(from: limit)
    }

    private func shift(_ days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day) else { return }
        let key = TBCalorieStore.dayFormat.string(from: next)
        pickedDay = key == todayKey ? nil : next
    }
}
