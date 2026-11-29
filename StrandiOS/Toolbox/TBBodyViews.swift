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

    enum Sheet: String, Identifiable {
        case weighIn, goal, importData
        var id: String { rawValue }
    }

    private var entries: [TBBodyEntry] { body_.entries }

    var body: some View {
        List {
            Section { summary }
                .listRowBackground(Color.tbCard)

            if entries.count >= 2 {
                Section { chart } header: { Text("Weight · 7-day average") }
                    .listRowBackground(Color.tbCard)
            }

            Section {
                Button { sheet = .weighIn } label: {
                    Label("Log weigh-in", systemImage: "plus.circle.fill").font(.headline).foregroundColor(.tbGold)
                }
                Button { sheet = .goal } label: { Label("Set goal", systemImage: "target") }
            }
            .listRowBackground(Color.tbCard)

            Section {
                if entries.isEmpty { Text("No weigh-ins yet.").foregroundColor(.tbMuted) }
                ForEach(entries.reversed()) { e in
                    HStack {
                        Text(e.date).font(.subheadline.monospacedDigit()).foregroundColor(.tbMuted)
                        Spacer()
                        Text("\(tbNum(e.weight)) kg").monospacedDigit()
                        if let fat = e.fat {
                            Text("· \(tbNum(fat))%").monospacedDigit().foregroundColor(.tbMuted)
                        }
                    }
                    .swipeActions { Button("Delete", role: .destructive) { body_.delete(e.date) } }
                }
            } header: { Text("Weigh-ins") } footer: {
                if !entries.isEmpty { Text("Swipe a weigh-in to delete it.") }
            }
            .listRowBackground(Color.tbCard)
        }
        .scrollContentBackground(.hidden)
        .background(Color.tbBg)
        .navigationTitle("Body")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { sheet = .importData } label: { Image(systemName: "square.and.arrow.down") }
                    .accessibilityLabel("Import from Android Toolbox")
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .weighIn: TBWeighInView().environment(body_)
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
                TBStat(label: "Goal", value: target.map { "\(tbFmt1($0)) kg" } ?? "—", sub: goalSub(latestAvg, target, trend), size: 18)
            }
            if let goalFat = body_.goalFat, let target {
                compositionGoal(currentWeight: latestAvg, currentFat: fatAvg, targetWeight: target, targetFat: goalFat)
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
            if let nowLean, targetLean - nowLean > 0.5 {
                Text("Hitting both means gaining about \(tbFmt1(targetLean - nowLean)) kg of lean mass while losing fat.")
                    .font(.caption).foregroundColor(.tbMuted)
            } else if let nowLean, nowLean - targetLean > 0.5 {
                Text("Your goal weight at \(tbNum(targetFat))% means \(tbFmt1(nowLean - targetLean)) kg less lean mass than now. At your current lean mass, \(tbNum(targetFat))% would be \(tbFmt1(TBBodyStore.weightAtFat(lean: nowLean, fatPercent: targetFat))) kg.")
                    .font(.caption).foregroundColor(.tbMuted)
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

    private var chart: some View {
        let avg = TBBodyStore.rollingAverage(entries) { $0.weight }
        let points: [(Date, Double, Double?)] = entries.enumerated().compactMap { i, e in
            guard let d = TBGymStore.dayFormat.date(from: e.date) else { return nil }
            return (d, e.weight, avg[i])
        }
        return Chart {
            ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                PointMark(x: .value("Date", p.0), y: .value("Weight", p.1))
                    .foregroundStyle(Color.tbMuted.opacity(0.6))
                    .symbolSize(18)
                if let a = p.2 {
                    LineMark(x: .value("Date", p.0), y: .value("Average", a))
                        .foregroundStyle(Color.tbGold)
                        .interpolationMethod(.monotone)
                }
            }
            if let target = body_.targetWeight {
                RuleMark(y: .value("Goal", target))
                    .foregroundStyle(Color.tbProteinC)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .frame(height: 180)
    }
}

struct TBWeighInView: View {
    @Environment(TBBodyStore.self) private var body_
    @Environment(\.dismiss) private var dismiss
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
                } footer: { Text("One weigh-in per day; logging the same day again replaces it.") }
                .listRowBackground(Color.tbCard)
                if let error { Text(error).foregroundColor(.tbLossRed).listRowBackground(Color.clear) }
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("Weigh-in")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
            .onAppear {
                if let last = body_.entries.last { weight = tbNum(last.weight); fat = last.fat.map(tbNum) ?? "" }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        guard let w = tbParseBody(weight), w > 20, w < 400 else { error = "Enter your weight in kg."; return }
        let f = tbParseBody(fat)
        if let f, !(2...70).contains(f) { error = "Body fat should be between 2 and 70%."; return }
        body_.save(TBBodyEntry(date: TBGymStore.key(date), weight: w, fat: f))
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
                } footer: {
                    Text("Set either or both. With both, the Body screen shows the fat and lean mass that goal means. With body fat only, the target weight comes from your current lean mass, assuming only fat changes. Leave a field empty to clear it.")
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
