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
    @State private var deficit = TBEnergyTarget.deficit
    /// The day picked with ‹ ›, or nil for NOOP's current day.
    @State private var pickedDay: Date?
    @State private var sheet: Sheet?
    @State private var confirmClear = false
    @State private var editing: TBLogEntry?
    /// Meals opened to show their items.
    @State private var expanded: Set<TBMeal> = []

    enum Sheet: Identifiable {
        case addFood, quickAdd, newRecipe, goals, aiEstimate, aiCamera, aiSettings
        var id: Int { hashValue }
    }

    /// The day on screen. Defaults to NOOP's Today day, which stays on yesterday until 04:00 or waking.
    private var day: Date { pickedDay ?? TBDay.todayDate(repo) }
    private var dayKey: String { TBCalorieStore.dayFormat.string(from: day) }
    private var todayKey: String { TBDay.todayKey(repo) }
    private var isShowingToday: Bool { dayKey >= todayKey }
    private var entries: [TBLogEntry] { store.entries(day) }
    /// Changes whenever a figure the Calories widget shows could have changed.
    private var widgetKey: String {
        let todayLog = store.logs[todayKey] ?? []
        return "\(todayKey)|\(todayLog.count)|\(todayLog.reduce(0) { $0 + $1.kcal })|\(deficit)|\(store.proteinGoal)|\(repo.days.last?.activeKcalEst ?? 0)"
    }
    private var data: TBEnergyData { TBEnergyData(repo: repo, profile: profile, food: store, bodyStore: bodyStore) }

    var body: some View {
        List {
            Section { summary }
                .listRowBackground(Color.tbCard)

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
                case .aiSettings: TBAISettingsView()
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
            TBCaloriesWidgetPublisher.publish(data, deficit: deficit)
        }
        .onChange(of: sheet == nil) { _, closed in
            if closed { deficit = TBEnergyTarget.deficit; store.mealForNextAdd = nil }
        }
        .sheet(item: $editing) { e in TBLogEditView(entry: e, day: day).environment(store) }
        .confirmationDialog("Clear this day's log?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { store.clear(day) }
        }
    }

    // ── Meals ──

    private func mealGroup(_ meal: TBMeal, _ items: [TBLogEntry]) -> some View {
        let kcal = items.reduce(0) { $0 + $1.kcal }
        let protein = items.reduce(0) { $0 + ($1.protein ?? 0) }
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
            HStack(spacing: 10) {
                Image(systemName: meal.icon).foregroundColor(.tbGold).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(meal.title).font(.system(size: 16, weight: .semibold)).foregroundColor(.tbText)
                    if !expanded.contains(meal) {
                        Text(items.map(\.name).joined(separator: ", "))
                            .font(.caption).foregroundColor(.tbMuted).lineLimit(1)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(tbFmt0(kcal)) kcal").font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
                    Text("P \(tbFmt0(protein))g").font(.caption).monospacedDigit().foregroundColor(.tbProteinC)
                }
            }
        }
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
        let isToday = energy.isToday
        let kcal = entries.reduce(0) { $0 + $1.kcal }
        let protein = entries.reduce(0) { $0 + ($1.protein ?? 0) }
        let carbs = entries.reduce(0) { $0 + ($1.carbs ?? 0) }
        let fat = entries.reduce(0) { $0 + ($1.fat ?? 0) }
        let sugar = entries.reduce(0) { $0 + ($1.sugar ?? 0) }
        let sugarOver = sugar > store.sugarLimit
        let unknown = entries.filter { $0.protein == nil }.count
        // Calorie target for the day = projected burn, corrected by the weight trend, minus the deficit.
        let cal = data.calibration()
        let burn = data.targetBurn(energy, calibration: cal)
        let target = max(burn - deficit, 0)
        let left = target - kcal
        let kp = protein * 4, kc = carbs * 4, kf = fat * 9
        let macroKcal = kp + kc + kf
        let barMax = max(energy.projectedOutKcal, kcal, 1)

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.bordered)
                Spacer()
                Text(dayTitle).font(.headline)
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.bordered)
                    .disabled(isShowingToday)
            }

            // In vs out
            HStack(alignment: .top) {
                TBStat(label: "In", value: tbFmt0(kcal), sub: "kcal eaten", color: .tbGold, size: 24)
                TBStat(label: "Out", value: energy.source == .none ? "—" : tbFmt0(energy.outKcal),
                       sub: energy.source == .none ? "no NOOP data" : (isToday ? "burned so far" : "burned"), size: 24)
                TBStat(label: "Net", value: entries.isEmpty || energy.source == .none ? "—" : tbSigned(kcal - energy.outKcal),
                       sub: isToday ? "so far" : "for the day", size: 24)
            }
            VStack(alignment: .leading, spacing: 4) {
                TBBar(segments: [(kcal / barMax, left < 0 ? .tbLossRed : .tbGold)])
                TBBar(segments: [(energy.outKcal / barMax, .tbMuted),
                                 ((energy.projectedOutKcal - energy.outKcal) / barMax, Color.tbMuted.opacity(0.35))])
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    let known = energy.projectedOutKcal > 0
                    Text(!known ? "Eat up to" : left >= 0 ? (isToday ? "Eat up to" : "Under target by") : "Over target by")
                        .font(.subheadline).foregroundColor(.tbMuted)
                    Text(known ? "\(tbFmt0(abs(left))) kcal" : "—").font(.title2.bold())
                        .foregroundColor(left >= 0 || !known ? .tbText : .tbLossRed)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(TBEnergyTarget.label(deficit)).font(.caption).foregroundColor(.tbMuted)
                    Text(energy.projectedOutKcal > 0 ? "Target \(tbFmt0(target)) kcal" : "No NOOP burn yet").font(.caption.weight(.semibold)).foregroundColor(.tbMuted)
                }
            }
            calibrationNote(cal, burn: burn, projected: energy.projectedOutKcal)

            Divider().overlay(Color.tbStroke)

            // Nutrition
            VStack(alignment: .leading, spacing: 8) {
                TBStat(label: "Protein", value: "\(tbFmt0(protein)) / \(tbFmt0(store.proteinGoal)) g",
                       sub: protein >= store.proteinGoal ? "Goal hit" : "\(tbFmt0(store.proteinGoal - protein)) g to go",
                       color: .tbProteinC, size: 20)
                TBBar(segments: [(protein / store.proteinGoal, .tbProteinC)])
            }
            HStack(alignment: .top) {
                TBStat(label: "Carbs", value: "\(tbFmt0(carbs)) g", sub: macroShare(kc, macroKcal), color: .tbCarbsC, size: 20)
                TBStat(label: "Fat", value: "\(tbFmt0(fat)) g", sub: macroShare(kf, macroKcal), color: .tbFatC, size: 20)
                TBStat(label: "Sugar", value: "\(tbFmt0(sugar)) / \(tbFmt0(store.sugarLimit)) g",
                       sub: sugarOver ? "\(tbFmt0(sugar - store.sugarLimit)) g over" : "\(tbFmt0(store.sugarLimit - sugar)) g left",
                       color: sugarOver ? .tbLossRed : .tbSugarC, size: 20)
            }
            if macroKcal > 0 {
                TBBar(segments: [(kp / macroKcal, .tbProteinC), (kc / macroKcal, .tbCarbsC), (kf / macroKcal, .tbFatC)])
                Text(splitText(kp, kc, kf, unknown: unknown)).font(.caption).foregroundColor(.tbMuted)
            }
        }
        .padding(.vertical, 6)
    }

    /// A short tag when the weight trend has moved the target; nothing otherwise.
    @ViewBuilder
    private func calibrationNote(_ cal: TBCalibration, burn: Double, projected: Double) -> some View {
        if cal.isActive {
            Label("\(String(format: "%+.0f%%", (cal.factor - 1) * 100)) from weight trend", systemImage: "scalemass")
                .font(.caption).foregroundColor(.tbMuted)
        }
    }

    private func pct(_ part: Double, _ total: Double) -> String {
        total > 0 ? "\(Int((part / total * 100).rounded()))%" : "—"
    }

    private func splitText(_ kp: Double, _ kc: Double, _ kf: Double, unknown: Int) -> String {
        let total = kp + kc + kf
        let split = "Calories from protein \(pct(kp, total)) · carbs \(pct(kc, total)) · fat \(pct(kf, total))"
        guard unknown > 0 else { return split }
        return split + " · \(unknown) item\(unknown == 1 ? "" : "s") without macros"
    }

    private func macroShare(_ part: Double, _ total: Double) -> String {
        total > 0 ? "\(pct(part, total)) of kcal" : "—"
    }

    private var dayTitle: String {
        let nice = day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if isShowingToday { return "Today · \(nice)" }
        if let y = Calendar.current.date(byAdding: .day, value: -1, to: TBDay.todayDate(repo)),
           Calendar.current.isDate(day, inSameDayAs: y) { return "Yesterday · \(nice)" }
        return nice
    }

    private func shift(_ days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: day) else { return }
        let key = TBCalorieStore.dayFormat.string(from: next)
        pickedDay = key >= todayKey ? nil : next
    }
}
