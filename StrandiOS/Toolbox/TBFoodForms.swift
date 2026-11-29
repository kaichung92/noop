import SwiftUI
import StrandDesign

private func tbParse(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
private func tbText(_ v: Double?) -> String { v.map { tbNum(($0 * 10).rounded() / 10) } ?? "" }

/// A number field with a caption, for the nutrition forms.
private struct TBNumberRow: View {
    var title: String
    @Binding var value: String
    var unit: String
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("—", text: $value).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 90)
            Text(unit).foregroundColor(.tbMuted).frame(width: 34, alignment: .leading)
        }
    }
}

/// Add a food, edit one of yours, or edit a built-in food (saved as your version, replacing it in the list).
struct TBFoodFormView: View {
    var existing: TBFood?
    @Environment(TBCalorieStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var label = TBFoodDB.custom
    @State private var serving = "1 serving"
    @State private var grams = ""
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var sugar = ""
    @State private var error: String?

    private var keepsBuiltInName: Bool { existing.map { !$0.custom || $0.overridesBuiltIn } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                if keepsBuiltInName {
                    Section { Text("Your version replaces the built-in values. Touch and hold it later and choose Reset to default to undo.").font(.footnote).foregroundColor(.tbMuted) }
                        .listRowBackground(Color.tbCard)
                }
                Section("Food") {
                    TextField("Name, e.g. Mum's fried rice", text: $name).disabled(keepsBuiltInName)
                        .foregroundColor(keepsBuiltInName ? .tbMuted : .tbText)
                    TBLabelPicker(existing: store.labels, label: $label)
                    HStack { Text("Serving"); TextField("e.g. 1 bowl", text: $serving).multilineTextAlignment(.trailing) }
                    TBNumberRow(title: "Weight", value: $grams, unit: "g")
                }
                .listRowBackground(Color.tbCard)
                Section("Nutrition per serving") {
                    TBNumberRow(title: "Calories", value: $kcal, unit: "kcal")
                    TBNumberRow(title: "Protein", value: $protein, unit: "g")
                    TBNumberRow(title: "Carbs", value: $carbs, unit: "g")
                    TBNumberRow(title: "Fat", value: $fat, unit: "g")
                    TBNumberRow(title: "Sugar", value: $sugar, unit: "g")
                }
                .listRowBackground(Color.tbCard)
                if let error { Text(error).foregroundColor(.tbLossRed).listRowBackground(Color.clear) }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle(existing == nil ? "Custom food" : keepsBuiltInName && existing?.custom != true ? "Edit \(existing!.name)" : "Edit food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear {
                guard let f = existing else { return }
                name = f.name; label = f.category; serving = f.serving; grams = tbText(f.grams)
                kcal = tbText(f.kcal); protein = tbText(f.protein); carbs = tbText(f.carbs); fat = tbText(f.fat); sugar = tbText(f.sugar)
            }
        }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let k = tbParse(kcal), k >= 0 else { error = "Enter at least a name and calories."; return }
        guard !store.nameTaken(n, except: existing?.name) else { error = "There's already a food called \"\(n)\"."; return }
        let food = TBFood(name: n, category: label, serving: serving.trimmingCharacters(in: .whitespaces).isEmpty ? "1 serving" : serving,
                        grams: tbParse(grams).flatMap { $0 > 0 ? $0 : nil }, kcal: k,
                        protein: tbParse(protein), carbs: tbParse(carbs), fat: tbParse(fat), sugar: tbParse(sugar),
                        custom: true, overridesBuiltIn: keepsBuiltInName)
        store.saveFood(food, replacing: existing?.custom == true ? existing?.name : nil)
        dismiss()
    }
}

/// Log something that isn't in the food list, optionally saving it as a food too.
struct TBQuickAddView: View {
    var day: Date
    @Environment(TBCalorieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var sugar = ""
    @State private var saveAsFood = false
    @State private var label = TBFoodDB.custom
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Office birthday cake", text: $name)
                    TBNumberRow(title: "Calories", value: $kcal, unit: "kcal")
                    TBNumberRow(title: "Protein", value: $protein, unit: "g")
                    TBNumberRow(title: "Carbs", value: $carbs, unit: "g")
                    TBNumberRow(title: "Fat", value: $fat, unit: "g")
                    TBNumberRow(title: "Sugar", value: $sugar, unit: "g")
                }
                .listRowBackground(Color.tbCard)
                Section {
                    Toggle("Also save to my foods", isOn: $saveAsFood)
                    if saveAsFood { TBLabelPicker(existing: store.labels, label: $label) }
                }
                .listRowBackground(Color.tbCard)
                if let error { Text(error).foregroundColor(.tbLossRed).listRowBackground(Color.clear) }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("Quick add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add to log") { add() } }
            }
        }
    }

    private func add() {
        guard let k = tbParse(kcal), k >= 0 else { error = "Enter the calories."; return }
        let n = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Quick add" : name.trimmingCharacters(in: .whitespaces)
        if saveAsFood {
            guard !store.nameTaken(n) else { error = "There's already a food called \"\(n)\" — rename it or turn off save."; return }
            store.saveFood(TBFood(name: n, category: label, serving: "1 serving", kcal: k, protein: tbParse(protein),
                                carbs: tbParse(carbs), fat: tbParse(fat), sugar: tbParse(sugar), custom: true))
        }
        store.add(TBLogEntry(name: n, amount: "quick add", kcal: k, protein: tbParse(protein), carbs: tbParse(carbs),
                           fat: tbParse(fat), sugar: tbParse(sugar)), on: day)
        dismiss()
    }
}

/// Build a food from ingredients in the list; the totals add up automatically.
struct TBRecipeView: View {
    var editing: TBFood?
    @Environment(TBCalorieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var label = TBFoodDB.custom
    @State private var serving = "1 serving"
    @State private var makes = "1"
    @State private var ingredients: [TBIngredient] = []
    @State private var picking = false
    @State private var changing: TBIngredient?
    @State private var error: String?

    private var makesValue: Double { tbParse(makes).flatMap { $0 > 0 ? $0 : nil } ?? 1 }
    private var total: TBFood { TBFood.recipe(name: "", label: "", serving: serving, makes: makesValue, ingredients: ingredients) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Recipe") {
                    TextField("Name, e.g. Chicken smoothie", text: $name)
                    TBLabelPicker(existing: store.labels, label: $label)
                    HStack { Text("Serving name"); TextField("1 glass", text: $serving).multilineTextAlignment(.trailing) }
                    HStack { Text("Makes"); TextField("1", text: $makes).keyboardType(.decimalPad).multilineTextAlignment(.trailing); Text("servings").foregroundColor(.tbMuted) }
                }
                .listRowBackground(Color.tbCard)

                Section {
                    ForEach(ingredients) { x in
                        Button { changing = x } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(x.foodName).foregroundColor(StrandPalette.textPrimary)
                                    tbMacroText(x.amount, x.protein, x.carbs, x.fat, x.sugar).font(.caption).monospacedDigit()
                                }
                                Spacer()
                                Text("\(tbFmt0(x.kcal)) kcal").monospacedDigit().foregroundColor(.tbGold)
                            }
                        }
                    }
                    .onDelete { ingredients.remove(atOffsets: $0) }
                    Button { picking = true } label: { Label("Add ingredient", systemImage: "plus.circle.fill").foregroundColor(.tbGold) }
                } header: { Text("Ingredients") } footer: {
                    if !ingredients.isEmpty { Text("Tap an ingredient to change the amount; swipe to remove.") }
                }
                .listRowBackground(Color.tbCard)

                if !ingredients.isEmpty {
                    Section("Per serving") {
                        Text("\(tbFmt0(total.kcal)) kcal").font(.system(size: 30, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
                        TBMacroPanel(protein: total.protein, carbs: total.carbs, fat: total.fat, sugar: total.sugar)
                        Text("Whole recipe: \(tbFmt0(ingredients.reduce(0) { $0 + $1.kcal })) kcal" + (makesValue != 1 ? " · makes \(tbNum(makesValue)) servings" : ""))
                            .font(.caption).foregroundColor(.tbMuted)
                    }
                    .listRowBackground(Color.tbCard)
                }
                if let error { Text(error).foregroundColor(.tbLossRed).listRowBackground(Color.clear) }
                if let editing {
                    Button("Delete recipe", role: .destructive) { store.deleteFood(editing); dismiss() }
                        .listRowBackground(Color.tbCard)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle(editing == nil ? "New recipe" : "Edit recipe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .sheet(isPresented: $picking) {
                TBFoodPickerView(mode: .ingredient(exclude: editing?.name) { f, p in ingredients.append(.of(f, p)) })
                    .environment(store)
            }
            .sheet(item: $changing) { x in
                if let f = store.allFoods.first(where: { $0.name == x.foodName }) {
                    TBAmountSheet(food: f, confirmText: "Update", initial: TBPortion(amountText: x.amount, factor: x.factor)) { p in
                        if let i = ingredients.firstIndex(where: { $0.id == x.id }) {
                            var updated = TBIngredient.of(f, p); updated.id = x.id
                            ingredients[i] = updated
                        }
                    }
                } else {
                    Text("\(x.foodName) is no longer in your food list — swipe to remove it.").padding()
                }
            }
            .onAppear {
                guard let r = editing else { return }
                name = r.name; label = r.category; serving = r.serving; makes = tbNum(r.makes); ingredients = r.ingredients ?? []
            }
        }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { error = "Give the recipe a name."; return }
        guard !ingredients.isEmpty else { error = "Add at least one ingredient."; return }
        guard !store.nameTaken(n, except: editing?.name) else { error = "There's already a food called \"\(n)\"."; return }
        let s = serving.trimmingCharacters(in: .whitespaces).isEmpty ? "1 serving" : serving
        store.saveFood(.recipe(name: n, label: label, serving: s, makes: makesValue, ingredients: ingredients), replacing: editing?.name)
        dismiss()
    }
}

/// Daily calorie and protein goals, and the sugar limit.
struct TBGoalsView: View {
    @Environment(TBCalorieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var deficit = TBEnergyTarget.deficit
    @State private var protein = ""
    @State private var sugar = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Calories", selection: $deficit) {
                        ForEach(TBEnergyTarget.options) { Text($0.label).tag($0.deficit) }
                    }
                } footer: {
                    Text("Your calorie target each day is what NOOP expects you to burn that day, minus this deficit (or plus the surplus). 0.5 kg a week ≈ 550 kcal a day.")
                }
                .listRowBackground(Color.tbCard)
                Section {
                    TBNumberRow(title: "Protein", value: $protein, unit: "g")
                    TBNumberRow(title: "Sugar limit", value: $sugar, unit: "g")
                } footer: {
                    Text("Sugar counts all sugars, including fruit and milk. HPB suggests keeping sugar under about 10% of your calories (≈ 50 g on 2,000 kcal).")
                }
                .listRowBackground(Color.tbCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("Targets")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        TBEnergyTarget.deficit = deficit
                        if let v = tbParse(protein), v > 0 { store.proteinGoal = v }
                        if let v = tbParse(sugar), v > 0 { store.sugarLimit = v }
                        dismiss()
                    }
                }
            }
            .onAppear { protein = tbNum(store.proteinGoal); sugar = tbNum(store.sugarLimit) }
        }
        .presentationDetents([.medium, .large])
    }
}
