import SwiftUI

/// Foods sorted into log lines: an AI estimate before it is logged, or a grouped log item being split.
/// Each line is logged as its own item; a line with several foods keeps them as its breakdown.
enum TBFoodGrouping {
    /// Line names in the order they first appear.
    static func order<T>(_ items: [T], line: (T) -> String) -> [String] {
        var seen: [String] = []
        for item in items where !seen.contains(line(item)) { seen.append(line(item)) }
        return seen
    }

    /// A name for a new line that no current line uses.
    static func freshName(_ base: String, taken: [String]) -> String {
        guard taken.contains(base) else { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    /// One log line from its foods: a single food logs as itself, several as a grouped item.
    static func entry(name: String, parts: [TBLogPart], meal: TBMeal?, time: Date? = nil) -> TBLogEntry {
        if parts.count == 1, let p = parts.first {
            return TBLogEntry(name: name, amount: p.amount.isEmpty ? "AI estimate" : p.amount, kcal: p.kcal,
                              protein: p.protein, carbs: p.carbs, fat: p.fat, sugar: p.sugar, meal: meal, time: time)
        }
        func sum(_ pick: (TBLogPart) -> Double?) -> Double? {
            let values = parts.compactMap(pick)
            return values.isEmpty ? nil : values.reduce(0, +)
        }
        return TBLogEntry(name: name, amount: "\(parts.count) items", kcal: parts.reduce(0) { $0 + $1.kcal },
                          protein: sum(\.protein), carbs: sum(\.carbs), fat: sum(\.fat), sugar: sum(\.sugar),
                          meal: meal, parts: parts, time: time)
    }
}

/// A line's header: its name (tap to rename) and its calories.
struct TBLineHeader: View {
    let name: String
    let kcal: Double
    let rename: (String) -> Void

    @State private var editing = false
    @State private var draft = ""

    var body: some View {
        HStack {
            Button {
                draft = name
                editing = true
            } label: {
                HStack(spacing: 5) {
                    Text(name).lineLimit(1)
                    Image(systemName: "pencil").font(.caption2)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Rename this line")
            Spacer()
            Text("\(tbFmt0(kcal)) kcal").monospacedDigit()
        }
        .alert("Line name", isPresented: $editing) {
            TextField("Name", text: $draft)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let t = draft.trimmingCharacters(in: .whitespaces)
                if !t.isEmpty { rename(t) }
            }
        }
    }
}

/// A food's menu for moving it onto another line, or onto a line of its own.
struct TBMoveToLineMenu: View {
    let current: String
    let lines: [String]
    /// Already the only food on its line, so "own line" would change nothing.
    let alone: Bool
    /// The line to move to; nil = a new line of its own.
    let move: (String?) -> Void

    var body: some View {
        Menu {
            Section("Move to") {
                ForEach(lines.filter { $0 != current }, id: \.self) { line in
                    Button(line) { move(line) }
                }
                if !alone {
                    Button("Its own line", systemImage: "plus.rectangle.on.rectangle") { move(nil) }
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down.circle")
                .font(.title3)
                .foregroundColor(.tbMuted)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .disabled(alone && lines.count < 2)
        .accessibilityLabel("Move to another line")
    }
}

/// Splits a grouped log item (an AI-estimated meal) into separate items. Every food starts on its own
/// line; move foods onto the same line to keep them together.
struct TBSplitEntryView: View {
    @Environment(TBCalorieStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let entry: TBLogEntry
    let day: Date
    /// After splitting: closes the edit screen underneath too.
    var onDone: () -> Void = {}

    private struct Food: Identifiable {
        let id = UUID()
        var part: TBLogPart
        var line: String
    }

    @State private var foods: [Food] = []

    private var lines: [String] { TBFoodGrouping.order(foods, line: \.line) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Each line becomes its own item in the log. Move foods onto the same line to keep them together.")
                        .font(.footnote).foregroundColor(.tbMuted)
                }
                .listRowBackground(Color.clear)

                ForEach(lines, id: \.self) { line in
                    let onLine = foods.filter { $0.line == line }
                    Section {
                        ForEach(onLine) { food in
                            row(food, alone: onLine.count == 1)
                        }
                    } header: {
                        TBLineHeader(name: line, kcal: onLine.reduce(0) { $0 + $1.part.kcal }) { rename(line, to: $0) }
                    }
                    .listRowBackground(Color.tbCard)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("Split")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Split") { split() }.disabled(lines.count < 2)
                }
            }
            .onAppear(perform: load)
        }
    }

    private func row(_ food: Food, alone: Bool) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(food.part.name).font(.subheadline).foregroundColor(.tbText)
                tbMacroText(food.part.amount, food.part.protein, food.part.carbs, food.part.fat, food.part.sugar)
                    .font(.caption).monospacedDigit()
            }
            Spacer()
            Text(tbFmt0(food.part.kcal)).font(.subheadline).monospacedDigit().foregroundColor(.tbGold)
            TBMoveToLineMenu(current: food.line, lines: lines, alone: alone) { move(food, to: $0) }
        }
    }

    private func load() {
        guard foods.isEmpty else { return }
        var taken: [String] = []
        foods = (entry.parts ?? []).map { p in
            let name = TBFoodGrouping.freshName(p.name, taken: taken)
            taken.append(name)
            return Food(part: p, line: name)
        }
    }

    /// Moves a food to the end of another line, or onto a new line of its own at the bottom.
    private func move(_ food: Food, to line: String?) {
        guard let i = foods.firstIndex(where: { $0.id == food.id }) else { return }
        var f = foods.remove(at: i)
        f.line = line ?? TBFoodGrouping.freshName(f.part.name, taken: lines)
        if let line, let last = foods.lastIndex(where: { $0.line == line }) {
            foods.insert(f, at: last + 1)
        } else {
            foods.append(f)
        }
    }

    private func rename(_ line: String, to name: String) {
        for i in foods.indices where foods[i].line == line { foods[i].line = name }
    }

    private func split() {
        let entries = lines.map { line in
            TBFoodGrouping.entry(name: line, parts: foods.filter { $0.line == line }.map(\.part),
                                 meal: entry.meal, time: entry.time)
        }
        store.replace(entry, with: entries, on: day)
        onDone()
    }
}
