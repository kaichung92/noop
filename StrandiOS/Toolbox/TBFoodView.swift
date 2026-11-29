import SwiftUI
import StrandDesign

/// The one calories screen: in vs out (NOOP's burn), protein / carbs / fat, what you ate,
/// ways to add food, and the history.
struct TBFoodView: View {
    @Environment(TBCalorieStore.self) private var store
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    @State private var bodyStore = TBBodyStore.shared
    @State private var deficit = TBEnergyTarget.deficit
    /// The day picked with ‹ ›, or nil for NOOP's current day.
    @State private var pickedDay: Date?
    @State private var sheet: Sheet?
    @State private var confirmClear = false

    enum Sheet: Identifiable {
        case addFood, quickAdd, newRecipe, goals, aiEstimate, aiSettings
        var id: Int { hashValue }
    }

    /// The day on screen. Defaults to NOOP's Today day, which stays on yesterday until 04:00 or waking.
    private var day: Date { pickedDay ?? TBDay.todayDate(repo) }
    private var dayKey: String { TBCalorieStore.dayFormat.string(from: day) }
    private var todayKey: String { TBDay.todayKey(repo) }
    private var isShowingToday: Bool { dayKey >= todayKey }
    private var entries: [TBLogEntry] { store.entries(day) }
    private var data: TBEnergyData { TBEnergyData(repo: repo, profile: profile, food: store, bodyStore: bodyStore) }

    var body: some View {
        List {
            Section { summary }
                .listRowBackground(Color.tbCard)

            Section {
                if entries.isEmpty {
                    Text("Nothing logged yet. Tap Add food below.").foregroundColor(.tbMuted).font(.subheadline)
                }
                ForEach(entries) { e in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(e.name).font(.system(size: 15, weight: .semibold))
                            tbMacroText(e.amount, e.protein, e.carbs, e.fat, e.sugar).font(.caption).monospacedDigit()
                        }
                        Spacer()
                        Text("\(tbFmt0(e.kcal)) kcal").font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
                    }
                    .swipeActions { Button("Remove", role: .destructive) { store.remove(e, on: day) } }
                }
            } header: {
                HStack {
                    Text("Eaten")
                    Spacer()
                    if !entries.isEmpty { Button("Clear day") { confirmClear = true }.font(.caption).foregroundColor(.tbLossRed) }
                }
            } footer: {
                if !entries.isEmpty { Text("Swipe left on an item to remove it.") }
            }
            .listRowBackground(Color.tbCard)

            Section {
                Button { sheet = .addFood } label: {
                    Label("Add food", systemImage: "plus.circle.fill").font(.headline).foregroundColor(.tbGold)
                }
                Button { sheet = .aiEstimate } label: { Label("AI estimate (photo or description)", systemImage: "camera.viewfinder") }
                Button { sheet = .quickAdd } label: { Label("Quick add", systemImage: "bolt.fill") }
                Button { sheet = .newRecipe } label: { Label("New recipe", systemImage: "list.bullet.rectangle") }
            } footer: {
                Text("Food values are approximate, from standard nutrition tables and HPB figures for hawker food. Hawker dishes list calories only, as protein varies too much between stalls. AI estimates use your own Anthropic API key and send the photo to Anthropic. Daily totals also feed NOOP's Nutrition metrics (Calories In, Protein, Carbs, Fat) in Explore and Trends.")
            }
            .listRowBackground(Color.tbCard)

            TBEnergyHistory(data: data, deficit: deficit) { pickedDay = $0 }
        }
        .scrollContentBackground(.hidden)
        .background(Color.tbBg)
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
                case .aiSettings: TBAISettingsView()
                }
            }
            .environment(store)
        }
        .onAppear { store.syncAllToNOOPOnce(); bodyStore.syncWeightToNOOP() }
        .onChange(of: sheet == nil) { _, closed in if closed { deficit = TBEnergyTarget.deficit } }
        .confirmationDialog("Clear this day's log?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { store.clear(day) }
        }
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
                TBStat(label: "Out", value: tbFmt0(energy.outKcal),
                       sub: isToday ? "burned so far" : "burned\(energy.source == .strap ? "" : "*")", size: 24)
                TBStat(label: "Net", value: entries.isEmpty ? "—" : tbSigned(kcal - energy.outKcal),
                       sub: isToday ? "so far" : "for the day", size: 24)
            }
            VStack(alignment: .leading, spacing: 4) {
                TBBar(segments: [(kcal / barMax, left < 0 ? .tbLossRed : .tbGold)])
                TBBar(segments: [(energy.outKcal / barMax, .tbMuted),
                                 ((energy.projectedOutKcal - energy.outKcal) / barMax, Color.tbMuted.opacity(0.35))])
                if isToday {
                    Text("Projected burn for the day: \(tbFmt0(energy.projectedOutKcal)) kcal")
                        .font(.caption).foregroundColor(.tbMuted)
                }
            }
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(left >= 0 ? (isToday ? "Eat up to" : "Under target by") : "Over target by")
                        .font(.subheadline).foregroundColor(.tbMuted)
                    Text("\(tbFmt0(abs(left))) kcal").font(.title2.bold())
                        .foregroundColor(left >= 0 ? .tbText : .tbLossRed)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(TBEnergyTarget.label(deficit)).font(.caption).foregroundColor(.tbMuted)
                    Text("Target \(tbFmt0(target)) kcal").font(.caption.weight(.semibold)).foregroundColor(.tbMuted)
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

    /// Says which burn the target is built on, and how far the weight trend has moved it.
    private func calibrationNote(_ cal: TBCalibration, burn: Double, projected: Double) -> some View {
        let text: String
        let icon: String
        if cal.isActive {
            let diff = burn - projected
            let pctText = String(format: "%+.0f%%", (cal.factor - 1) * 100)
            icon = "scalemass"
            text = "Burn adjusted \(pctText) (\(tbSigned(diff)) kcal) from your weight trend: \(cal.loggedDays) logged days and \(cal.weighIns) weigh-ins in the last 4 weeks, trusted \(Int((cal.weight * 100).rounded()))%."
        } else {
            let needDays = max(TBCalibration.minLoggedDays - cal.loggedDays, 0)
            let needWeighIns = max(TBCalibration.minWeighIns - cal.weighIns, 0)
            var parts: [String] = []
            if needDays > 0 { parts.append("\(needDays) more logged day\(needDays == 1 ? "" : "s")") }
            if needWeighIns > 0 { parts.append("\(needWeighIns) more weigh-in\(needWeighIns == 1 ? "" : "s")") }
            icon = "waveform.path.ecg"
            text = parts.isEmpty
                ? "Using the strap's burn estimate. It starts adjusting from your weight trend once your weigh-ins span 2 weeks, with one in the last 7 days."
                : "Using the strap's burn estimate. It starts adjusting from your weight trend after \(parts.joined(separator: " and ")) (last 4 weeks)."
        }
        return Label(text, systemImage: icon).font(.caption).foregroundColor(.tbMuted)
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
