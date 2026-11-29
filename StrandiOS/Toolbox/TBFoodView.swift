import SwiftUI
import StrandDesign

/// The main screen: the day's totals against your goals, what you ate, and ways to add food.
struct TBFoodView: View {
    @Environment(TBCalorieStore.self) private var store
    @State private var day = Date()
    @State private var sheet: Sheet?
    @State private var confirmClear = false

    enum Sheet: Identifiable {
        case addFood, quickAdd, newRecipe, goals, aiEstimate, aiSettings
        var id: Int { hashValue }
    }

    private var entries: [TBLogEntry] { store.entries(day) }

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
                Text("Values are approximate, from standard nutrition tables and HPB figures for hawker food. Hawker dishes list calories only, as protein varies too much between stalls. AI estimates use your own Anthropic API key and send the photo to Anthropic. Daily totals also feed NOOP's Nutrition metrics (Calories In, Protein, Carbs, Fat) in Explore and Trends.")
            }
            .listRowBackground(Color.tbCard)
        }
        .scrollContentBackground(.hidden)
        .background(Color.tbBg)
        .navigationTitle("Food")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Daily goals", systemImage: "target") { sheet = .goals }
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
        .onAppear { store.syncAllToNOOPOnce() }
        .confirmationDialog("Clear this day's log?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { store.clear(day) }
        }
    }

    // ── Totals ──

    private var summary: some View {
        let kcal = entries.reduce(0) { $0 + $1.kcal }
        let protein = entries.reduce(0) { $0 + ($1.protein ?? 0) }
        let carbs = entries.reduce(0) { $0 + ($1.carbs ?? 0) }
        let fat = entries.reduce(0) { $0 + ($1.fat ?? 0) }
        let sugar = entries.reduce(0) { $0 + ($1.sugar ?? 0) }
        let over = kcal > store.kcalGoal
        let sugarOver = sugar > store.sugarLimit
        let unknown = entries.filter { $0.protein == nil }.count

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }.buttonStyle(.bordered)
                Spacer()
                Text(dayTitle).font(.headline)
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right") }.buttonStyle(.bordered)
                    .disabled(Calendar.current.isDateInToday(day))
            }
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    TBStat(label: "Calories", value: "\(tbFmt0(kcal)) / \(tbFmt0(store.kcalGoal))",
                         sub: over ? "\(tbFmt0(kcal - store.kcalGoal)) kcal over" : "\(tbFmt0(store.kcalGoal - kcal)) kcal left", color: .tbGold)
                    TBBar(segments: [(kcal / store.kcalGoal, over ? .tbLossRed : .tbGold)])
                }
                VStack(alignment: .leading, spacing: 8) {
                    TBStat(label: "Protein", value: "\(tbFmt0(protein)) / \(tbFmt0(store.proteinGoal)) g",
                         sub: protein >= store.proteinGoal ? "Goal hit" : "\(tbFmt0(store.proteinGoal - protein)) g to go", color: .tbProteinC)
                    TBBar(segments: [(protein / store.proteinGoal, .tbProteinC)])
                }
            }
            HStack(alignment: .top) {
                TBStat(label: "Carbs", value: "\(tbFmt0(carbs)) g", sub: unknown > 0 ? "\(unknown) without macros" : nil, color: .tbCarbsC, size: 20)
                TBStat(label: "Fat", value: "\(tbFmt0(fat)) g", color: .tbFatC, size: 20)
                TBStat(label: "Sugar", value: "\(tbFmt0(sugar)) / \(tbFmt0(store.sugarLimit)) g",
                     sub: sugarOver ? "\(tbFmt0(sugar - store.sugarLimit)) g over" : "\(tbFmt0(store.sugarLimit - sugar)) g left",
                     color: sugarOver ? .tbLossRed : .tbSugarC, size: 20)
            }
        }
        .padding(.vertical, 6)
    }

    private var dayTitle: String {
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
