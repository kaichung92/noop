import SwiftUI
import StrandDesign

private func tbParse(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
private func tbText(_ v: Double?) -> String { v.map { tbNum(($0 * 10).rounded() / 10) } ?? "" }

/// A number field with a caption, for the nutrition forms.
private struct TBNumberRow: View {
    var title: String
    @Binding var value: String
    var unit: String
    var body: some View { TBFieldRow(title: title, text: $value, unit: unit) }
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
                } header: { Text("Ingredients") }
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
    @State private var fromGoal = TBEnergyTarget.fromGoal
    @State private var deficit = TBEnergyTarget.manualDeficit
    @State private var protein = ""
    @State private var sugar = ""

    private var bodyStore: TBBodyStore { TBBodyStore.shared }

    var body: some View {
        let plan = bodyStore.plan
        NavigationStack {
            Form {
                Section {
                    if let plan {
                        Toggle(isOn: $fromGoal) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Follow body goal")
                                Text("\(plan.phase.title) · \(tbDeficitText(bodyStore.goalDeficit ?? plan.deficit))")
                                    .font(.caption).foregroundColor(.tbMuted)
                            }
                        }
                        .tint(.tbGold)
                    }
                    if !fromGoal || plan == nil {
                        Picker("Calories", selection: $deficit) {
                            ForEach(TBEnergyTarget.options) { Text($0.label).tag($0.deficit) }
                        }
                    }
                }
                .listRowBackground(Color.tbCard)
                Section {
                    TBNumberRow(title: "Protein", value: $protein, unit: "g")
                    if fromGoal, let plan, tbParse(protein) != plan.protein {
                        Button("Use goal protein (\(tbFmt0(plan.protein)) g)") { protein = tbNum(plan.protein) }
                    }
                    TBNumberRow(title: "Sugar limit", value: $sugar, unit: "g")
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
                        TBEnergyTarget.fromGoal = fromGoal
                        TBEnergyTarget.manualDeficit = deficit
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

/// Edit one logged item: name, meal, portion (scales the nutrition), nutrition, save to My foods, delete.
struct TBLogEditView: View {
    @Environment(TBCalorieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: TBLogEntry
    let day: Date

    @State private var name = ""
    @State private var meal: TBMeal = .snack
    @State private var amount = ""
    @State private var scale = 1.0
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var sugar = ""
    @State private var savedAs: String?
    @State private var confirmDelete = false
    @State private var showSplit = false

    private static let scales: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    Picker("Meal", selection: $meal) {
                        ForEach(TBMeal.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                    }
                }
                .listRowBackground(Color.tbCard)

                Section("Portion") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.scales, id: \.self) { s in
                                Button { applyScale(s) } label: {
                                    Text("×\(tbNum(s))").font(.subheadline.weight(.semibold)).monospacedDigit()
                                        .padding(.horizontal, 12).padding(.vertical, 6)
                                        .background(Capsule().fill(s == scale ? Color.tbGold : Color.tbCardAlt))
                                        .foregroundColor(s == scale ? .tbOnGold : .tbText)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    TextField("Amount", text: $amount)
                }
                .listRowBackground(Color.tbCard)

                if let parts = entry.parts, !parts.isEmpty {
                    Section("Breakdown") {
                        ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                            let s = scale
                            HStack(alignment: .top) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(.subheadline)
                                    tbMacroText(p.amount, p.protein.map { $0 * s }, p.carbs.map { $0 * s },
                                                p.fat.map { $0 * s }, p.sugar.map { $0 * s })
                                        .font(.caption).monospacedDigit()
                                }
                                Spacer()
                                Text("\(tbFmt0(p.kcal * s))").font(.subheadline).monospacedDigit().foregroundColor(.tbGold)
                            }
                        }
                        if parts.count > 1 {
                            Button { showSplit = true } label: {
                                Label("Split into separate items", systemImage: "square.split.2x1")
                            }
                        }
                    }
                    .listRowBackground(Color.tbCard)
                }

                Section("Nutrition") {
                    TBNumberRow(title: "Calories", value: $kcal, unit: "kcal")
                    TBNumberRow(title: "Protein", value: $protein, unit: "g")
                    TBNumberRow(title: "Carbs", value: $carbs, unit: "g")
                    TBNumberRow(title: "Fat", value: $fat, unit: "g")
                    TBNumberRow(title: "Sugar", value: $sugar, unit: "g")
                }
                .listRowBackground(Color.tbCard)

                Section {
                    Button {
                        savedAs = store.saveToMyFoods(edited)
                    } label: {
                        Label(savedAs.map { "Saved as \($0)" } ?? "Save to My foods",
                              systemImage: savedAs == nil ? "star" : "star.fill")
                    }
                    .disabled(savedAs != nil || tbParse(kcal) == nil)
                    Button("Remove from log", role: .destructive) { confirmDelete = true }
                }
                .listRowBackground(Color.tbCard)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { store.update(edited, on: day); dismiss() }
                        .disabled(tbParse(kcal) == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .confirmationDialog("Remove \(entry.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { store.remove(entry, on: day); dismiss() }
            }
            .sheet(isPresented: $showSplit) {
                TBSplitEntryView(entry: entry, day: day) { dismiss() }
                    .environment(store)
            }
            .onAppear(perform: load)
        }
    }

    /// The entry as currently edited.
    private var edited: TBLogEntry {
        var e = entry
        e.name = name.trimmingCharacters(in: .whitespaces)
        e.meal = meal
        e.amount = amount.trimmingCharacters(in: .whitespaces)
        e.kcal = tbParse(kcal) ?? entry.kcal
        e.protein = tbParse(protein)
        e.carbs = tbParse(carbs)
        e.fat = tbParse(fat)
        e.sugar = tbParse(sugar)
        e.parts = entry.parts?.map { $0.scaled(scale) }
        return e
    }

    private func load() {
        name = entry.name
        meal = entry.mealOrDefault
        amount = entry.amount
        fill(1)
    }

    /// Scales the logged item's original nutrition and amount by `s`.
    private func applyScale(_ s: Double) {
        scale = s
        amount = s == 1 ? entry.amount : "\(tbNum(s)) × \(entry.amount)"
        fill(s)
    }

    private func fill(_ s: Double) {
        func f(_ v: Double?) -> String { v.map { tbNum(($0 * s * 10).rounded() / 10) } ?? "" }
        kcal = tbNum((entry.kcal * s).rounded())
        protein = f(entry.protein); carbs = f(entry.carbs); fat = f(entry.fat); sugar = f(entry.sugar)
    }
}
