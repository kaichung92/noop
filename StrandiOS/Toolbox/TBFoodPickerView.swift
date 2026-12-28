import SwiftUI
import StrandDesign

/// Search the food list, pick a food, set the amount. Used for logging and for recipe ingredients.
struct TBFoodPickerView: View {
    enum Mode {
        case log(day: Date)
        /// Picking an ingredient for a recipe; `exclude` keeps a recipe from containing itself.
        case ingredient(exclude: String?, onPick: (TBFood, TBPortion) -> Void)
    }

    let mode: Mode
    @Environment(TBCalorieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var category: String?
    @State private var amountFor: TBFood?
    @State private var formFor: FoodForm?
    @State private var recipeToEdit: TBFood?
    @State private var toDelete: TBFood?
    @State private var toast: String?

    /// What the food form is opened for.
    struct FoodForm: Identifiable {
        var existing: TBFood?
        var id: String { existing?.name ?? "__new" }
    }

    static let myFoods = "My foods"
    private var chipLabels: [String] { store.customFoods.isEmpty ? store.labels : [Self.myFoods] + store.labels }

    private var isLogging: Bool { if case .log = mode { return true } else { return false } }

    private var matches: [TBFood] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        var foods = store.allFoods
        if case .ingredient(let exclude, _) = mode, let exclude { foods.removeAll { $0.name == exclude } }
        let filtered = foods.filter { f in
            let inCategory = category == nil || (category == Self.myFoods ? f.custom : f.category == category)
            return inCategory && words.allSatisfy { f.name.lowercased().contains($0) }
        }
        // With no search, your own foods come first.
        guard let first = words.first else { return filtered.filter(\.custom) + filtered.filter { !$0.custom } }
        // Best matches first: name starts with the search, then a word starts with it, then anywhere
        func rank(_ f: TBFood) -> Int {
            let n = f.name.lowercased()
            if n.hasPrefix(first) { return 0 }
            if n.split(whereSeparator: { " ,(/".contains($0) }).contains(where: { $0.hasPrefix(first) }) { return 1 }
            return 2
        }
        return filtered.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TBChipRow(options: chipLabels, selected: $category)
                        .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .listRowBackground(Color.clear)
                }
                Section {
                    if matches.isEmpty {
                        Text("No match. Add it as a custom food or recipe.").foregroundColor(.tbMuted)
                    }
                    ForEach(matches) { f in
                        Button { amountFor = f } label: { row(f) }
                            .contextMenu { menu(for: f) }
                    }
                }
                .listRowBackground(Color.tbCard)
            }
            .listSectionSpacing(.compact)
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search foods")
            .navigationTitle(isLogging ? "Add food" : "Add ingredient")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if isLogging {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("Custom food", systemImage: "square.and.pencil") { formFor = FoodForm(existing: nil) }
                            Button("Recipe", systemImage: "list.bullet.rectangle") { recipeToEdit = TBFood(name: "", category: "", serving: "", kcal: 0) }
                        } label: { Image(systemName: "plus") }
                    }
                }
            }
            .sheet(item: $amountFor) { f in
                TBAmountSheet(food: f, confirmText: isLogging ? "Add to log" : "Add to recipe") { portion in
                    switch mode {
                    case .log(let day):
                        store.add(.of(f, portion), on: day)
                        toast = "Added \(tbFmt0(f.kcal * portion.factor)) kcal"
                    case .ingredient(_, let onPick):
                        onPick(f, portion)
                        dismiss()
                    }
                }
            }
            .sheet(item: $formFor) { TBFoodFormView(existing: $0.existing).environment(store) }
            .sheet(item: $recipeToEdit) { r in TBRecipeView(editing: r.name.isEmpty ? nil : r).environment(store) }
            .confirmationDialog(deleteTitle, isPresented: Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } }), titleVisibility: .visible) {
                if let f = toDelete {
                    Button(f.overridesBuiltIn ? "Reset" : "Delete", role: .destructive) { store.deleteFood(f) }
                }
            } message: {
                Text("Days you've already logged keep their numbers.")
            }
            .overlay(alignment: .bottom) {
                if let toast {
                    Text(toast).font(.subheadline.weight(.semibold)).padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Capsule().fill(Color.tbCardAlt)).padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .task { try? await Task.sleep(for: .seconds(1.6)); withAnimation { self.toast = nil } }
                }
            }
            .animation(.default, value: toast)
            #if DEBUG
            // Screenshot testing without touch: `-pick "<food name>"` opens the calculator for it
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                if let i = args.firstIndex(of: "-pick"), i + 1 < args.count { amountFor = store.allFoods.first { $0.name == args[i + 1] } }
                if let i = args.firstIndex(of: "-search"), i + 1 < args.count { query = args[i + 1] }
            }
            #endif
        }
    }

    private var deleteTitle: String {
        guard let f = toDelete else { return "" }
        return f.overridesBuiltIn ? "Reset \"\(f.name)\" to the built-in values?" : "Delete \"\(f.name)\"?"
    }

    private func row(_ f: TBFood) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(f.name).foregroundColor(StrandPalette.textPrimary).lineLimit(1)
                    if let tag = f.isRecipe ? "recipe" : f.overridesBuiltIn ? "edited" : f.custom ? "yours" : nil {
                        Text(tag).font(.system(size: 10, weight: .semibold)).foregroundColor(.tbGold)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Color.tbGold.opacity(0.15)))
                    }
                }
                tbMacroText(f.serving, f.protein, f.carbs, f.fat, f.sugar).font(.caption).monospacedDigit().lineLimit(1)
            }
            Spacer()
            Text("\(tbFmt0(f.kcal)) kcal").font(.subheadline).monospacedDigit().foregroundColor(.tbGold)
            Image(systemName: "plus").foregroundColor(.tbMuted).padding(.leading, 6)
        }
    }

    @ViewBuilder private func menu(for f: TBFood) -> some View {
        if f.isRecipe {
            Button("Edit recipe", systemImage: "pencil") { recipeToEdit = f }
            Button("Delete", systemImage: "trash", role: .destructive) { toDelete = f }
        } else if f.overridesBuiltIn {
            Button("Edit", systemImage: "pencil") { formFor = FoodForm(existing: f) }
            Button("Reset to default", systemImage: "arrow.uturn.backward", role: .destructive) { toDelete = f }
        } else if f.custom {
            Button("Edit", systemImage: "pencil") { formFor = FoodForm(existing: f) }
            Button("Delete", systemImage: "trash", role: .destructive) { toDelete = f }
        } else {
            Button("Edit (save your version)", systemImage: "pencil") { formFor = FoodForm(existing: f) }
        }
    }
}

/// The calculator: servings or grams, with the nutrition shown live before confirming.
struct TBAmountSheet: View {
    let food: TBFood
    let confirmText: String
    var initial: TBPortion? = nil
    let onConfirm: (TBPortion) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var byGrams = false
    @State private var amount = "1"

    private var factor: Double {
        let v = Double(amount.replacingOccurrences(of: ",", with: ".")) ?? 0
        return byGrams ? v / (food.grams ?? 1) : v
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    let weight = food.grams.map { food.serving.hasSuffix(" g") ? "" : " (\(tbNum($0)) g)" } ?? ""
                    Text("Per \(food.serving)\(weight): \(tbFmt0(food.kcal)) kcal").foregroundColor(.tbMuted).font(.subheadline)
                    if food.grams != nil {
                        Picker("Unit", selection: $byGrams) {
                            Text("Servings").tag(false)
                            Text("Grams").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: byGrams) { _, grams in
                            // Keep the same quantity when switching units
                            let v = Double(amount) ?? 0
                            amount = grams ? tbNum((v * food.grams!).rounded()) : tbNum(((v / food.grams!) * 100).rounded() / 100)
                        }
                    }
                    HStack(spacing: 12) {
                        Button { step(-1) } label: { Image(systemName: "minus") }.buttonStyle(.bordered)
                        TextField("Amount", text: $amount).keyboardType(.decimalPad)
                            .multilineTextAlignment(.center).font(.title2.monospacedDigit())
                            .frame(maxWidth: 110)
                        Button { step(1) } label: { Image(systemName: "plus") }.buttonStyle(.bordered)
                        Text(byGrams ? "g" : "× \(food.serving)").foregroundColor(.tbMuted).lineLimit(1)
                    }
                }
                .listRowBackground(Color.tbCard)
                Section {
                    Text("\(tbFmt0(food.kcal * factor)) kcal").font(.system(size: 34, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
                    TBMacroPanel(protein: food.protein.map { $0 * factor }, carbs: food.carbs.map { $0 * factor },
                               fat: food.fat.map { $0 * factor }, sugar: food.sugar.map { $0 * factor })
                }
                .listRowBackground(Color.tbCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle(food.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(confirmText) {
                        guard factor > 0 else { return }
                        let v = Double(amount.replacingOccurrences(of: ",", with: ".")) ?? 0
                        onConfirm(TBPortion(amountText: byGrams ? "\(tbNum(v)) g" : "\(tbNum(factor)) × \(food.serving)", factor: factor))
                        dismiss()
                    }
                    .disabled(factor <= 0)
                }
            }
            .onAppear {
                if let initial {
                    byGrams = initial.amountText.hasSuffix(" g") && food.grams != nil
                    amount = byGrams ? tbNum((initial.factor * food.grams!).rounded()) : tbNum(initial.factor)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func step(_ dir: Double) {
        let v = Double(amount) ?? 0
        amount = tbNum(max(0, v + dir * (byGrams ? 10 : 0.5)))
    }
}
