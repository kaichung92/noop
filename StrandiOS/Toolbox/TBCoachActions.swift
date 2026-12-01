import SwiftUI
import StrandDesign

// MARK: - Registration and what Coach is told

/// Toolbox (fork): changes Coach can propose in a reply. Coach writes each one as a fenced
/// `noop-action` JSON block; the reply shows it as a card, and nothing changes until the user taps
/// Apply. An applied change can be undone while its reply is still the latest one.
@MainActor
enum TBCoachActions {
    static func register() {
        CoachContextExtras.systemAddendum = { guide }
        CoachContextExtras.actionCard = { AnyView(TBCoachActionCard(block: $0)) }
        CoachContextExtras.claimsBlock = { TBCoachAction.decode($0) != nil }
    }

    static let guide = """
    CHANGES YOU CAN MAKE (this overrides anything above or earlier in the conversation)
    You CAN change the user's Toolbox data: calorie and protein targets, body goal, weigh-ins, food log, \
    training plans, weekly target and today's workout. You do it by proposing the change in a block, \
    described below; the app shows it under your reply as a card with an Apply button and makes the \
    change when the user taps it. If an earlier reply in this conversation said you cannot edit their \
    data, that is no longer true: do not repeat it, and do not send them to a settings screen for \
    anything listed here. Whenever the user asks you to change, set, update, log, add or save one of \
    these, include the block in that reply. Also propose one when a change is the clear answer to \
    their question. Never say a change has been made; say they can tap Apply.
    The "no code blocks" rule does not apply to these blocks: the app hides them and shows a card.

    To propose a change, end your reply with one fenced block per change, exactly like this, the \
    fence labelled noop-action and the JSON always including "type":
    ```noop-action
    {"type": "set_protein", "grams": 160}
    ```
    Each block holds one valid JSON object with no comments. The types:
    - set_deficit: {"kcal": number} the daily calorie target as calories UNDER the strap's burn. \
    Positive is a deficit (300 = eat 300 below burn); negative is a surplus (-200 = eat 200 above \
    burn). Or {"follow_goal": true} to go back to the body goal's own figure.
    - set_protein: {"grams": number} the daily protein target.
    - set_goal: {"weight": kg, "fat": percent} the body goal; either or both.
    - log_weight: {"weight": kg, "fat": percent, "date": "yyyy-MM-dd"}; fat and date are optional, \
    date defaults to today.
    - log_food: {"meal": "breakfast" | "lunch" | "dinner" | "snack", "items": [{"name": text, \
    "amount": text, "kcal": number, "protein": g, "carbs": g, "fat": g}]} logs to today. When suggesting \
    food, prefer the user's usual foods with their usual amounts and numbers, and fit what is left of \
    today's targets. Give one block per alternative so the user can pick one.
    - save_plan: {"title": text, "schedule": "4 days a week", "days": [{"name": text, "exercises": \
    [{"name": text, "sets": number}]}]} saves a training plan and makes it the active one. For cardio \
    give "minutes" instead of "sets". Use names from the user's exercise list where one fits.
    - set_weekly_target: {"sessions": number} gym sessions a week to aim for.
    - add_exercises: {"exercises": [{"name": text, "sets": number}]} adds to today's workout.
    - add_to_library: {"exercises": [{"name": text, "muscle": "Chest" | "Back" | "Legs" | "Shoulders" | \
    "Arms" | "Core" | "Other", "rep_low": number, "rep_high": number, "increment": kg}]} adds new \
    exercises to the user's exercise list, with the rep range they progress in and the weight step. \
    For a cardio exercise give {"name": text, "cardio": ["km", "speed", "incline", "level", "steps"]} \
    with the details it records (any of those, or an empty list for time only). Only add exercises \
    that are not already in the list.

    When you propose a change, keep the text short: the card shows the details. Do not repeat the JSON \
    or mention the block in your text.

    FOLLOW-UP QUESTIONS
    End every reply, after any change blocks, with three short questions the user is likely to ask \
    next, written in their voice, specific to this reply and their numbers, each under ten words:
    ```noop-followups
    ["Swap the rice for something higher protein?", "Is 300 too aggressive for a recomp?", "What if I train twice tomorrow?"]
    ```
    The app shows them as tappable suggestions; do not mention them in your text.
    """

    /// Lines for Coach's data context: the foods eaten most over the last 30 days, with their usual
    /// amount, numbers and meal, and the names in the exercise list.
    static func contextLines(today: String) -> [String] {
        var lines: [String] = []
        let food = TBCalorieStore.shared
        let start = TBCalorieStore.dayFormat.string(
            from: Calendar.current.date(byAdding: .day, value: -30, to: TBDay.date(today) ?? Date()) ?? Date())
        var byName: [String: [TBLogEntry]] = [:]
        for (day, entries) in food.logs where day >= start && day <= today {
            for e in entries { byName[e.name.lowercased(), default: []].append(e) }
        }
        let usual = byName.values.filter { $0.count >= 2 }.sorted { $0.count > $1.count }.prefix(25)
        if !usual.isEmpty {
            lines += ["", "Foods the user eats most (last 30 days; times eaten, usual amount, average per serving, usual meal):"]
            for list in usual {
                let n = Double(list.count)
                func avg(_ v: (TBLogEntry) -> Double?) -> String { tbFmt0(list.reduce(0) { $0 + (v($1) ?? 0) } / n) }
                let amount = mostCommon(list.map(\.amount)) ?? ""
                let meal = mostCommon(list.map { $0.mealOrDefault.rawValue }) ?? ""
                lines.append("- \(list[0].name)\(amount.isEmpty ? "" : " (\(amount))") ×\(list.count): "
                    + "\(avg { $0.kcal }) kcal, P \(avg { $0.protein }) C \(avg { $0.carbs }) F \(avg { $0.fat }), usually \(meal)")
            }
        }
        let gym = TBGymStore.shared
        let weights = gym.allExercises.filter { !$0.isCardio }.map(\.name)
        let cardio = gym.allExercises.filter(\.isCardio).map(\.name)
        lines += ["", "Exercise list (use these names in plans): " + weights.joined(separator: ", "),
                  "Cardio: " + cardio.joined(separator: ", ")]
        if gym.weeklyTargetSetting > 0 { lines.append("Weekly sessions target, set by hand: \(gym.weeklyTargetSetting)") }
        return lines
    }

    private static func mostCommon(_ values: [String]) -> String? {
        Dictionary(grouping: values.filter { !$0.isEmpty }, by: { $0 }).max { $0.value.count < $1.value.count }?.key
    }
}

// MARK: - The action

/// One proposed change, decoded from a block's JSON.
struct TBCoachAction: Decodable {
    /// Missing when the model left it out; `kind` then works it out from the fields given.
    var type: String?
    var kcal: Double?
    var followGoal: Bool?
    var grams: Double?
    var weight: Double?
    var fat: Double?
    var date: String?
    var meal: String?
    var items: [Food]?
    var title: String?
    var schedule: String?
    var days: [Day]?
    var sessions: Int?
    var exercises: [Item]?

    struct Food: Decodable {
        var name: String
        var amount: String?
        var kcal: Double
        var protein: Double?
        var carbs: Double?
        var fat: Double?
        var sugar: Double?
    }

    struct Day: Decodable {
        var name: String
        var exercises: [Item]
    }

    struct Item: Decodable {
        var name: String
        var sets: Int?
        var minutes: Int?
        /// For add_to_library.
        var muscle: String?
        var repLow: Int?
        var repHigh: Int?
        var increment: Double?
        var cardio: [String]?
        var target: Int { sets ?? minutes ?? 3 }

        /// The exercise this describes, for the library.
        var definition: TBExerciseDef {
            if let fields = cardio {
                return TBExerciseDef(name: name.trimmingCharacters(in: .whitespaces), muscle: "Cardio", repLow: 0,
                                     repHigh: 0, increment: 0, cardio: fields.compactMap { TBCardioField(rawValue: $0.lowercased()) })
            }
            let group = TBGymStore.muscles.first { $0.caseInsensitiveCompare(muscle ?? "") == .orderedSame } ?? "Other"
            let low = repLow ?? 8
            return TBExerciseDef(name: name.trimmingCharacters(in: .whitespaces), muscle: group == "Cardio" ? "Other" : group,
                                 repLow: low, repHigh: max(low, repHigh ?? low + 4), increment: increment ?? 2.5)
        }
    }

    /// Nil when the JSON can't be read or the change is out of range.
    static func decode(_ json: String) -> TBCoachAction? {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let data = json.data(using: .utf8),
              var action = try? decoder.decode(TBCoachAction.self, from: data) else { return nil }
        if action.type == nil { action.type = action.inferredType }
        return action.isValid ? action : nil
    }

    var kind: String { type ?? "" }

    /// The type a block without one must be, from its fields. Weight without a date could be a goal or
    /// a weigh-in, so it stays unknown.
    private var inferredType: String? {
        if grams != nil { return "set_protein" }
        if followGoal != nil || kcal != nil { return "set_deficit" }
        if items != nil { return "log_food" }
        if days != nil { return "save_plan" }
        if sessions != nil { return "set_weekly_target" }
        if let list = exercises {
            return list.contains { $0.muscle != nil || $0.cardio != nil || $0.repLow != nil } ? "add_to_library" : "add_exercises"
        }
        if weight != nil && date != nil { return "log_weight" }
        return nil
    }

    private var isValid: Bool {
        switch kind {
        case "set_deficit": return followGoal == true || kcal.map { (-1_500...1_500).contains($0) } == true
        case "set_protein": return grams.map { (30...400).contains($0) } == true
        case "set_goal":
            return (weight != nil || fat != nil) && weight.map { (30...250).contains($0) } != false
                && fat.map { (3...60).contains($0) } != false
        case "log_weight":
            return weight.map { (30...250).contains($0) } == true && fat.map { (3...60).contains($0) } != false
                && date.map { TBDay.date($0) != nil } != false
        case "log_food": return items?.isEmpty == false && items!.allSatisfy { $0.kcal >= 0 && !$0.name.isEmpty }
        case "save_plan":
            return title?.isEmpty == false && days?.isEmpty == false && days!.allSatisfy { !$0.exercises.isEmpty }
        case "set_weekly_target": return sessions.map { (1...14).contains($0) } == true
        case "add_exercises": return exercises?.isEmpty == false
        case "add_to_library":
            return exercises?.isEmpty == false && exercises!.allSatisfy { e in
                !e.name.trimmingCharacters(in: .whitespaces).isEmpty
                    && e.repLow.map { (1...50).contains($0) } != false && e.repHigh.map { (1...50).contains($0) } != false
                    && e.increment.map { (0...50).contains($0) } != false
            }
        default: return false
        }
    }

    private var mealValue: TBMeal {
        let m = (meal ?? "").lowercased()
        return TBMeal(rawValue: m) ?? (m.hasPrefix("snack") ? .snack : TBMeal.forTime())
    }

    // ── Preview ──

    /// `applied`: the change has been made, so the card shows the result rather than comparing with now.
    @MainActor
    func preview(applied: Bool = false) -> TBActionPreview {
        let body = TBBodyStore.shared, food = TBCalorieStore.shared, gym = TBGymStore.shared
        switch kind {
        case "set_deficit":
            let now = TBEnergyTarget.deficit
            let new = followGoal == true ? (body.plan?.deficit ?? now) : (kcal ?? now)
            var p = TBActionPreview(title: "Change calorie target")
            p.rows.append(.init("Target", from: Self.underBurn(now), to: Self.underBurn(new)))
            if let app = AppModel.shared {
                let data = TBEnergyData(repo: app.repo, profile: app.profile, food: food, bodyStore: body)
                let day = data.today()
                if day.source != .none {
                    let burn = data.targetBurn(day, calibration: data.calibration())
                    p.rows.append(.init("Today's intake", from: "\(tbFmt0(burn - now))", to: "\(tbFmt0(burn - new)) kcal"))
                }
            }
            if followGoal == true { p.rows.append(.init("Follows", to: "Your body goal")) }
            return p
        case "set_protein":
            var p = TBActionPreview(title: "Change protein target")
            p.rows.append(.init("Protein", from: tbFmt0(food.proteinGoal), to: "\(tbFmt0(grams ?? 0)) g a day"))
            return p
        case "set_goal":
            var p = TBActionPreview(title: "Change body goal")
            if let w = weight { p.rows.append(.init("Goal weight", from: body.goalWeight.map(tbKg) ?? "None", to: "\(tbKg(w)) kg")) }
            if let f = fat { p.rows.append(.init("Goal body fat", from: body.goalFat.map(tbKg) ?? "None", to: "\(tbKg(f)) %")) }
            return p
        case "log_weight":
            var p = TBActionPreview(title: "Log weigh-in", applyLabel: "Log")
            p.rows.append(.init("Date", to: date.map(tbShortDay) ?? "Today"))
            p.rows.append(.init("Weight", to: "\(tbKg(weight ?? 0)) kg"))
            if let f = fat { p.rows.append(.init("Body fat", to: "\(tbKg(f)) %")) }
            return p
        case "log_food":
            var p = TBActionPreview(title: "Log to \(mealValue.title)", applyLabel: (items?.count ?? 0) > 1 ? "Log all" : "Log it")
            for f in items ?? [] {
                let name = f.amount.map { $0.isEmpty ? f.name : "\(f.name) (\($0))" } ?? f.name
                p.rows.append(.init(name, to: Self.macros(kcal: f.kcal, protein: f.protein)))
            }
            if let list = items, list.count > 1 {
                p.rows.append(.init("Total", to: Self.macros(kcal: list.reduce(0) { $0 + $1.kcal },
                                                             protein: list.reduce(0) { $0 + ($1.protein ?? 0) })))
            }
            return p
        case "save_plan":
            var p = TBActionPreview(title: "New training plan", applyLabel: "Save plan")
            p.headline = title
            for d in days ?? [] { p.rows.append(.init(d.name, to: "\(d.exercises.count) exercises")) }
            p.rows.append(.init("Schedule", to: schedule ?? "\(days?.count ?? 0) days a week"))
            for d in days ?? [] {
                p.detail.append(d.name)
                p.detail += d.exercises.map { "   \(gym.resolvedName($0.name)) · \(Self.amount($0, gym: gym))" }
            }
            return p
        case "set_weekly_target":
            var p = TBActionPreview(title: "Change weekly target")
            p.rows.append(.init("Sessions a week", from: "\(gym.weeklyTarget)", to: "\(sessions ?? 0)"))
            return p
        case "add_exercises":
            var p = TBActionPreview(title: "Add to today's workout", applyLabel: "Add")
            for e in exercises ?? [] { p.rows.append(.init(gym.resolvedName(e.name), to: Self.amount(e, gym: gym))) }
            return p
        case "add_to_library":
            var p = TBActionPreview(title: "Add to exercise library", applyLabel: "Add")
            for e in exercises ?? [] {
                let d = e.definition
                if gym.inLibrary(d.name) && !applied {
                    p.rows.append(.init(d.name, to: "Already in library"))
                } else if let fields = d.cardio {
                    let details = fields.map { $0.title.lowercased() }
                    p.rows.append(.init(d.name, to: (["Cardio", "time"] + details).joined(separator: " · ")))
                } else {
                    p.rows.append(.init(d.name, to: "\(d.muscle) · \(d.repLow)–\(d.repHigh) reps · +\(tbFmt1(d.increment)) kg"))
                }
            }
            return p
        default:
            return TBActionPreview(title: "Change")
        }
    }

    private static func underBurn(_ d: Double) -> String {
        d >= 0 ? "\(tbFmt0(d)) under burn" : "\(tbFmt0(-d)) over burn"
    }

    private static func macros(kcal: Double, protein: Double?) -> String {
        "\(tbFmt0(kcal)) kcal" + (protein.map { " · \(tbFmt0($0)) g P" } ?? "")
    }

    @MainActor
    private static func amount(_ item: Item, gym: TBGymStore) -> String {
        if let m = item.minutes { return "\(m) min" }
        return gym.exercise(gym.resolvedName(item.name)).isCardio ? "\(item.target) min" : "\(item.target) sets"
    }

    // ── Apply ──

    /// Makes the change and returns what undoes it.
    @MainActor
    func apply() -> () -> Void {
        let body = TBBodyStore.shared, food = TBCalorieStore.shared, gym = TBGymStore.shared
        let repo = AppModel.shared?.repo
        switch kind {
        case "set_deficit":
            let wasFromGoal = TBEnergyTarget.fromGoal, wasManual = TBEnergyTarget.manualDeficit
            let wasOverride = body.planOverride
            if followGoal == true {
                TBEnergyTarget.fromGoal = true
                body.planOverride = nil
            } else if let k = kcal {
                // Following the goal: the figure stands in for the plan's own, as an applied review does.
                if TBEnergyTarget.isFromGoal { body.planOverride = k } else { TBEnergyTarget.manualDeficit = k }
            }
            return {
                TBEnergyTarget.fromGoal = wasFromGoal
                TBEnergyTarget.manualDeficit = wasManual
                body.planOverride = wasOverride
            }
        case "set_protein":
            let was = food.proteinGoal
            food.proteinGoal = grams ?? was
            return { food.proteinGoal = was }
        case "set_goal":
            let w = body.goalWeight, f = body.goalFat, since = body.goalSince, override = body.planOverride
            body.setGoal(weight: weight ?? w, fat: fat ?? f)
            return {
                body.goalWeight = w
                body.goalFat = f
                body.goalSince = since
                body.planOverride = override
            }
        case "log_weight":
            let key = date ?? TBDay.todayKey(repo)
            let old = body.entries.first { $0.date == key }
            body.save(TBBodyEntry(date: key, weight: weight ?? 0, fat: fat))
            return { if let old { body.save(old) } else { body.delete(key) } }
        case "log_food":
            let day = TBDay.todayDate(repo)
            let entries = (items ?? []).map {
                TBLogEntry(name: $0.name, amount: $0.amount ?? "1 serving", kcal: $0.kcal, protein: $0.protein,
                           carbs: $0.carbs, fat: $0.fat, sugar: $0.sugar, meal: mealValue)
            }
            for e in entries { food.add(e, on: day) }
            return { for e in entries { food.remove(e, on: day) } }
        case "save_plan":
            let wasActive = gym.activePlanID, wasLastDay = gym.planLastDay
            var added: [String] = []
            let planDays = (days ?? []).map { d in
                TBPlanDay(name: d.name, items: d.exercises.map { e in
                    let name = gym.resolvedName(e.name)
                    if !gym.allExercises.contains(where: { $0.name == name }) {
                        gym.addExercise(TBExerciseDef(name: name, muscle: e.minutes != nil ? "Cardio" : "Other",
                                                      repLow: e.minutes != nil ? 0 : 8, repHigh: e.minutes != nil ? 0 : 12,
                                                      increment: e.minutes != nil ? 0 : 2.5,
                                                      cardio: e.minutes != nil ? [] : nil))
                        added.append(name)
                    }
                    return TBPlanItem(name: name, target: e.target)
                })
            }
            let plan = TBWorkoutPlan(id: "custom-\(UUID().uuidString)", title: title ?? "Coach plan",
                                     schedule: schedule ?? "\(planDays.count) days a week", level: "Coach",
                                     blurb: "Made with Coach", days: planDays)
            gym.customPlans.append(plan)
            gym.startPlan(plan)
            return {
                gym.customPlans.removeAll { $0.id == plan.id }
                gym.activePlanID = wasActive
                gym.planLastDay = wasLastDay
                for name in added { gym.deleteExercise(name) }
            }
        case "set_weekly_target":
            let was = gym.weeklyTargetSetting
            gym.weeklyTargetSetting = sessions ?? was
            return { gym.weeklyTargetSetting = was }
        case "add_exercises":
            let day = TBDay.todayDate(repo)
            let before = Set(gym.workout(day).map(\.name))
            var added: [String] = []
            for e in exercises ?? [] {
                let name = gym.resolvedName(e.name)
                if before.contains(name) || added.contains(name) { continue }
                gym.addToWorkout(name, target: e.target, on: day)
                added.append(name)
            }
            return { for name in added { gym.remove(name, on: day) } }
        case "add_to_library":
            var added: [String] = []
            for e in exercises ?? [] {
                let d = e.definition
                guard !gym.inLibrary(d.name), !added.contains(d.name) else { continue }
                gym.addExercise(d)
                added.append(d.name)
            }
            return { for name in added { gym.deleteExercise(name) } }
        default:
            return {}
        }
    }
}

extension TBGymStore {
    /// True when the exercise list already has `name` (case-insensitive).
    func inLibrary(_ name: String) -> Bool {
        allExercises.contains { $0.name.caseInsensitiveCompare(name.trimmingCharacters(in: .whitespaces)) == .orderedSame }
    }

    /// The exercise list's own spelling of `name` when it has one (case-insensitive), else `name`.
    func resolvedName(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        return allExercises.first { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }?.name ?? trimmed
    }
}

/// What a card shows for an action.
struct TBActionPreview {
    struct Row {
        var label: String
        /// The current value, shown as "from → to" until the change is applied.
        var from: String?
        var to: String
        init(_ label: String, from: String? = nil, to: String) {
            self.label = label
            self.from = from
            self.to = to
        }
    }

    var title: String
    var applyLabel = "Apply"
    var headline: String?
    var rows: [Row] = []
    /// Extra lines behind a Preview button (a plan's exercises).
    var detail: [String] = []
}

// MARK: - Applied state

/// Which proposed changes were applied or turned down, kept across launches, and how to undo the ones
/// applied in this session.
@MainActor
@Observable
final class TBCoachActionState {
    static let shared = TBCoachActionState()

    enum Status: String { case applied, dismissed }

    private static let key = "toolbox.coach.actions"
    private static let limit = 300

    private(set) var status: [String: Status] = [:]
    private(set) var undoable: Set<String> = []
    @ObservationIgnored private var order: [String] = []
    @ObservationIgnored private var undos: [String: () -> Void] = [:]

    init() {
        for line in UserDefaults.standard.stringArray(forKey: Self.key) ?? [] {
            let parts = line.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2, let s = Status(rawValue: parts[1]) {
                status[parts[0]] = s
                order.append(parts[0])
            }
        }
    }

    func apply(_ action: TBCoachAction, key: String) {
        guard status[key] != .applied else { return }
        undos[key] = action.apply()
        undoable.insert(key)
        set(.applied, for: key)
    }

    func undo(_ key: String) {
        guard let undo = undos.removeValue(forKey: key) else { return }
        undo()
        undoable.remove(key)
        set(nil, for: key)
    }

    func dismiss(_ key: String) { set(.dismissed, for: key) }

    private func set(_ s: Status?, for key: String) {
        status[key] = s
        order.removeAll { $0 == key }
        if s != nil { order.append(key) }
        if order.count > Self.limit {
            for k in order.prefix(order.count - Self.limit) { status[k] = nil }
            order.removeFirst(order.count - Self.limit)
        }
        UserDefaults.standard.set(order.compactMap { k in status[k].map { "\(k)=\($0.rawValue)" } }, forKey: Self.key)
    }
}

// MARK: - The card

struct TBCoachActionCard: View {
    let block: CoachActionBlock
    @State private var showDetail = false

    private var state: TBCoachActionState { .shared }

    var body: some View {
        Group {
            if let action = TBCoachAction.decode(block.json) {
                card(action)
            } else {
                Text("Coach suggested a change the app couldn't read. Ask it to try again.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.tbMuted)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.tbCard))
            }
        }
        .frame(maxWidth: 560, alignment: .leading)
    }

    private func card(_ action: TBCoachAction) -> some View {
        let status = state.status[block.key]
        let p = action.preview(applied: status == .applied)
        return VStack(alignment: .leading, spacing: 8) {
            tbCaps(p.title, .tbGold)
            if let h = p.headline {
                Text(h).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.tbText)
            }
            ForEach(Array(p.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(row.label).foregroundStyle(Color.tbMuted)
                    Spacer(minLength: 8)
                    Text(status == .applied || row.from == nil ? row.to : "\(row.from!) → \(row.to)")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color.tbText)
                        .multilineTextAlignment(.trailing)
                }
                .font(.system(size: 14))
            }
            if showDetail {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(p.detail.enumerated()), id: \.offset) { _, line in
                        Text(line)
                            .font(.system(size: 13, weight: line.hasPrefix(" ") ? .regular : .semibold))
                            .foregroundStyle(line.hasPrefix(" ") ? Color.tbMuted : Color.tbText)
                    }
                }
                .padding(.top, 2)
            }
            footer(action, preview: p, status: status)
                .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.tbCard))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(status == nil ? Color.tbGold.opacity(0.6) : Color.tbStroke, lineWidth: 1))
    }

    @ViewBuilder
    private func footer(_ action: TBCoachAction, preview p: TBActionPreview, status: TBCoachActionState.Status?) -> some View {
        switch status {
        case .applied:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.tbGold)
                Text("Applied").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.tbText)
                Spacer(minLength: 0)
                if block.isLatest && state.undoable.contains(block.key) {
                    Button("Undo") { state.undo(block.key) }
                        .buttonStyle(TBPillButtonStyle(compact: true))
                }
                if !p.detail.isEmpty { detailButton }
            }
        case .dismissed:
            HStack(spacing: 8) {
                Text("Not applied").font(.system(size: 14)).foregroundStyle(Color.tbMuted)
                Spacer(minLength: 0)
                Button(p.applyLabel) { state.apply(action, key: block.key) }
                    .buttonStyle(TBPillButtonStyle(compact: true))
            }
        case nil:
            HStack(spacing: 8) {
                Button(p.applyLabel) { state.apply(action, key: block.key) }
                    .buttonStyle(TBPillButtonStyle(prominent: true, compact: true))
                if !p.detail.isEmpty { detailButton }
                Spacer(minLength: 0)
                Button("Not now") { state.dismiss(block.key) }
                    .buttonStyle(TBPillButtonStyle(compact: true))
            }
        }
    }

    private var detailButton: some View {
        Button(showDetail ? "Hide" : "Preview") { withAnimation(.easeOut(duration: 0.2)) { showDetail.toggle() } }
            .buttonStyle(TBPillButtonStyle(compact: true))
    }
}
