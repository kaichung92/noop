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
    You CAN change everything the user keeps in Toolbox: calorie, protein and sugar targets, body goal \
    and weigh-ins, the food log and My Foods, the gym log, training plans, the exercise library and the \
    rest timer. You do it by proposing the change in a block, described below; the app shows it under \
    your reply as a card with an Apply button and makes the change when the user taps it. If an earlier \
    reply in this conversation said you cannot edit their data, that is no longer true: do not repeat \
    it, and do not send them to a settings screen for anything listed here. Whenever the user asks you \
    to change, set, update, log, add, move, remove, delete or save one of these, include the block in \
    that reply. Also propose one when a change is the clear answer to their question. Never say a \
    change has been made; say they can tap Apply. You cannot change API keys, backups or the strap.
    The "no code blocks" rule does not apply to these blocks: the app hides them and shows a card.

    To propose a change, end your reply with one fenced block per change, exactly like this, the \
    fence labelled noop-action and the JSON always including "type":
    ```noop-action
    {"type": "set_protein", "grams": 160}
    ```
    Each block holds one valid JSON object with no comments. Dates are "yyyy-MM-dd"; wherever "date" \
    is allowed it is optional and defaults to today.

    Planning ahead: food logged for a later date (log_food with a future "date", or "planned": true for \
    today) is PLANNED: it shows on that day and counts only once the user ticks it off as eaten. \
    add_exercises with a future date plans that day's workout (which makes it a training day), and \
    set_day_type works on future dates. Use these whenever the user wants to plan meals, workouts or \
    days ahead, up to two weeks out. Sets, cardio and weigh-ins can't be logged for a future date. Name a logged item, plan or exercise exactly as \
    it appears in the data. The types:

    Targets
    - set_deficit: {"kcal": number} the daily calorie target as calories UNDER the strap's burn. \
    Positive is a deficit (300 = eat 300 below burn); negative is a surplus (-200 = eat 200 above \
    burn). {"follow_goal": true} goes back to the body goal's own figure; {"follow_goal": false, \
    "kcal": number} sets it by hand and stops following the goal.
    - set_protein: {"grams": number} the daily protein target. With day types on, protein comes from \
    each type's g/kg of lean mass and set_protein is blocked: never propose it then; use edit_day_type \
    with protein_per_kg for each type to change (the data shows each type's g/kg and grams).
    - set_sugar: {"grams": number} the daily sugar limit.

    Day types (each day's calories and macros follow its type; see the data for what each does)
    - set_day_type: {"day_type": "training" | "rest" | "load" | "cheat" | "fast" | "holiday" | "auto", \
    "date": d} or {"day_type": ..., "from": d, "to": d} for a run of days (a holiday, a multi-day fast). \
    "auto" goes back to Training or Rest picked from the gym log and the usual week.
    - edit_day_type: {"day_type": type, then any of "kcal_change" (kcal vs the base target for training \
    and rest, vs maintenance for load and holiday), "protein_per_kg" (g per kg lean mass), "fat_percent" \
    (share of calories from fat; carbs take the rest)}
    - set_day_type_options: any of {"enabled": bool, "spread_cheat": bool (pay a cheat day back over the \
    rest of its week), "balance_week": bool (Training and Rest days share the week's deficit so the \
    week adds up to the base target; each day's figure in the data already includes it), "use_effort": bool (high WHOOP effort counts as training), "fast_alerts": bool \
    (notifications at fasting milestones), "pattern": "TTRTTRR" (the usual week Mon–Sun, T or R; "auto" \
    to work it out from the gym log)}

    Body
    - set_goal: {"weight": kg, "fat": percent} the body goal; either or both.
    - clear_goal: {} removes the body goal.
    - log_weight: {"weight": kg, "fat": percent, "date": d}; fat is optional.
    - delete_weight: {"date": d}
    - apply_review: {} uses the latest weekly review's calorie and protein targets.

    Food
    - log_food: {"date": d, "planned": false, "meal": "breakfast" | "lunch" | "dinner" | "snack", "items": [{"name": \
    text, "amount": text, "kcal": number, "protein": g, "carbs": g, "fat": g, "sugar": g}]}. When \
    suggesting food, prefer the user's usual foods and My Foods with their usual amounts and numbers, \
    and fit what is left of today's targets. Give one block per alternative so the user can pick one.
    - update_food_entry: {"date": d, "name": logged name, "meal": its meal, only needed if the name is \
    logged twice that day, then any of "amount", "kcal", "protein", "carbs", "fat", "sugar" (grams), \
    "move_to": meal}
    - delete_food_entry: {"date": d, "name": logged name, "meal": as above}
    - clear_food_day: {"date": d} deletes everything logged that day.
    - save_my_food: {"name": text, "serving": "1 bowl", "grams": number, "kcal": number, "protein": g, \
    "carbs": g, "fat": g, "sugar": g} adds a food to My Foods or updates one, per serving.
    - delete_my_food: {"name": text}

    Gym log
    - add_exercises: {"date": d, "exercises": [{"name": text, "sets": number}]} adds exercises to a \
    day's workout with a target number of sets (minutes for cardio).
    - log_sets: {"date": d, "exercise": name, "sets": [{"weight": kg, "reps": number}], "replace": \
    false} records sets. "replace": true swaps all of that exercise's sets that day, to fix mistakes. \
    Bodyweight exercises use weight 0.
    - log_cardio: {"date": d, "exercise": name, "minutes": number, "km": number, "speed": km/h, \
    "incline": percent, "level": number, "steps": number, "hr": average bpm, "kcal": number}. Give \
    minutes, or km / steps / kcal when the user gave no time ("log a 4 km run"): never invent a time.
    - delete_set: {"date": d, "exercise": name, "set_number": number} (1 is the first set).
    - remove_exercise: {"date": d, "exercise": name} removes it and its sets from that day.
    - update_workout_exercise: {"date": d, "exercise": name, "target": sets or minutes, "note": text}

    Plans
    - save_plan: {"title": text, "schedule": "4 days a week", "days": [{"name": text, "exercises": \
    [{"name": text, "sets": number}]}]} saves a training plan and makes it the active one. For cardio \
    give "minutes" instead of "sets". Use names from the user's exercise list where one fits.
    - edit_plan: {"plan": title, then any of "title", "schedule", "days"} where "days" replaces all of \
    the plan's days. A built-in plan is saved as an edited copy of the user's own.
    - set_active_plan: {"plan": title}, or {"plan": "none"} to stop following a plan.
    - start_plan_day: {"plan_day": day name or number (1 is the first)} loads that day of the active \
    plan into today's workout; leave plan_day out for the next day in order.
    - delete_plan: {"plan": title}; the user's own plans only.
    - set_weekly_target: {"sessions": number} gym sessions a week to aim for.

    Exercise library
    - add_to_library: {"exercises": [{"name": text, "muscle": "Chest" | "Back" | "Legs" | "Shoulders" | \
    "Arms" | "Core" | "Other", "rep_low": number, "rep_high": number, "increment": kg}]} adds new \
    exercises with the rep range they progress in and the weight step. For a cardio exercise give \
    {"name": text, "cardio": ["km", "speed", "incline", "level", "steps"]} with the details it records \
    (any of those, or an empty list for time only). Only add exercises not already in the list.
    - edit_library_exercise: {"name": text, then any of "muscle", "rep_low", "rep_high", "increment"}; \
    the user's own exercises only.
    - delete_library_exercise: {"name": text}; the user's own exercises only. Logged history is kept.

    Rest timer
    - set_rest_timer: {"mode": "smart" | "60" | "90" | "120" | "180" | "off", "nudge": true or false \
    (buzz the strap when rested), "notify": true or false (phone notification)}; any of them.

    When you propose a change, keep the text short: the card shows the details. Do not repeat the JSON \
    or mention the block in your text.

    THINK A CHANGE THROUGH
    The card works out and shows what else a change moves (calories, protein, gym sessions, the next \
    workout, workouts already planned), so don't recite those figures, but do say in a sentence what the \
    change means for the user's week. Before you propose one, check it against their data: what is \
    planned on those days, their goal, the active plan, a target set by hand. If it clashes with one of \
    those, say so and propose the other change too, as its own block. If you can't tell which days or \
    amounts they mean, ask one short question instead of guessing.
    On a holiday nothing is due at the gym: the week's sessions drop, no workout is suggested and the \
    plan waits at its next day. For a trip, set every day of it with "from" and "to", and don't push \
    training on those days or count them as missed.

    FOLLOW-UP QUESTIONS
    End every reply, after any change blocks, with three short questions the user is likely to ask \
    next, written in their voice, specific to this reply and their numbers, each under ten words:
    ```noop-followups
    ["Swap the rice for something higher protein?", "Is 300 too aggressive for a recomp?", "What if I train twice tomorrow?"]
    ```
    The app shows them as tappable suggestions; do not mention them in your text.
    """

    /// Lines for Coach's data context, the things it needs to name when it proposes a change: the foods
    /// eaten most over the last 30 days, My Foods, recent workouts set by set, the plans, the exercise
    /// library and the rest timer.
    static func contextLines(today: String) -> [String] {
        var lines: [String] = []
        let food = TBCalorieStore.shared, gym = TBGymStore.shared
        let todayDate = TBDay.date(today) ?? Date()
        let start = TBCalorieStore.dayFormat.string(
            from: Calendar.current.date(byAdding: .day, value: -30, to: todayDate) ?? Date())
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

        let mine = food.customFoods.filter { !$0.isRecipe || $0.custom }.prefix(40)
        if !mine.isEmpty {
            lines += ["", "My Foods (per serving):"]
            for f in mine {
                lines.append("- \(f.name) (\(f.serving)): \(tbFmt0(f.kcal)) kcal, P \(tbFmt0(f.protein ?? 0)) "
                    + "C \(tbFmt0(f.carbs ?? 0)) F \(tbFmt0(f.fat ?? 0))\(f.overridesBuiltIn ? ", edited built-in" : "")")
            }
        }

        // What is planned ahead, so Coach can build on it.
        let ahead = food.planned.keys.filter { $0 >= today }.sorted()
        if !ahead.isEmpty {
            lines += ["", "Food planned (not eaten yet; counts once ticked off):"]
            for k in ahead {
                let list = food.planned[k] ?? []
                lines.append("- \(k): " + list.map { "\($0.mealOrDefault.rawValue) \($0.name) \(tbFmt0($0.kcal)) kcal, P \(tbFmt0($0.protein ?? 0))" }
                    .joined(separator: "; ") + " (total \(tbFmt0(list.reduce(0) { $0 + $1.kcal })) kcal)")
            }
        }
        let plannedWorkouts = gym.workouts.keys.filter { $0 > today && !(gym.workouts[$0] ?? []).isEmpty }.sorted()
        if !plannedWorkouts.isEmpty {
            lines += ["", "Workouts planned:"]
            for k in plannedWorkouts {
                lines.append("- \(k): " + (gym.workouts[k] ?? []).map { "\($0.name)\($0.target.map { " \($0)" } ?? "")" }.joined(separator: ", "))
            }
        }

        // Workouts set by set, so a set can be named to fix or delete.
        let weekAgo = TBGymStore.dayFormat.string(from: Calendar.current.date(byAdding: .day, value: -7, to: todayDate) ?? Date())
        let recent = gym.workouts.keys.filter { $0 >= weekAgo && $0 <= today }.sorted(by: >).prefix(3)
        if !recent.isEmpty {
            lines += ["", "Workouts in the last week, set by set (newest first):"]
            for day in recent {
                let parts = (gym.workouts[day] ?? []).map { l -> String in
                    var s = l.name
                    if let t = l.target { s += " (target \(t))" }
                    if !l.sets.isEmpty { s += ": " + l.sets.map { "\(tbKg($0.weight))×\($0.reps)" }.joined(separator: ", ") }
                    if !l.cardio.isEmpty { s += ": " + l.cardio.map { "\(tbFmt0($0.minutes)) min" }.joined(separator: ", ") }
                    if let n = l.note, !n.isEmpty { s += " [\(n)]" }
                    return s
                }
                lines.append("- \(day): " + (parts.isEmpty ? "nothing" : parts.joined(separator: "; ")))
            }
        }

        // Plans.
        lines += ["", "Plans (the user's own first; * = active):"]
        for p in gym.allPlans {
            let active = p.id == gym.activePlanID
            let days = p.days.map { "\($0.name) [" + $0.items.map { "\($0.name) \($0.target)" }.joined(separator: ", ") + "]" }
            let own = gym.customPlans.contains { $0.id == p.id }
            lines.append("- \(active ? "* " : "")\(p.title) (\(own ? "own" : "built-in"), \(p.schedule))"
                + (own || active ? ": " + days.joined(separator: "; ") : ": " + p.days.map(\.name).joined(separator: ", ")))
        }
        if let plan = gym.activePlan, !plan.days.isEmpty {
            lines.append("Next day of the active plan: \(plan.days[gym.nextPlanDay].name)")
        }

        // Library.
        let weights = gym.allExercises.filter { !$0.isCardio }.map(\.name)
        let cardio = gym.allExercises.filter(\.isCardio).map(\.name)
        lines += ["", "Exercise list (use these names): " + weights.joined(separator: ", "),
                  "Cardio: " + cardio.joined(separator: ", ")]
        let own = gym.customExercises
        if !own.isEmpty {
            lines.append("The user's own exercises: " + own.map { e in
                e.isCardio ? "\(e.name) (cardio)" : "\(e.name) (\(e.muscle), \(e.repLow)–\(e.repHigh) reps, +\(tbFmt1(e.increment)) kg)"
            }.joined(separator: "; "))
        }
        if gym.weeklyTargetSetting > 0 { lines.append("Weekly sessions target, set by hand: \(gym.weeklyTargetSetting)") }
        lines.append("Rest timer: \(TBRestSettings.mode.title), strap buzz \(TBRestSettings.nudge ? "on" : "off"), "
            + "notification \(TBRestSettings.notify ? "on" : "off")")
        return lines
    }

    private static func mostCommon(_ values: [String]) -> String? {
        Dictionary(grouping: values.filter { !$0.isEmpty }, by: { $0 }).max { $0.value.count < $1.value.count }?.key
    }
}

// MARK: - The action

/// One proposed change, decoded from a block's JSON. One flat set of fields serves every type; each
/// type reads the ones it documents.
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
    // Gym log
    var exercise: String?
    var sets: [SetIn]?
    var replace: Bool?
    var minutes: Double?
    var km: Double?
    /// Other names models use for a cardio entry's distance (km) and time (minutes); folded into km and
    /// minutes on decode.
    var distanceKm: Double?
    var distance: Double?
    var durationMin: Double?
    var durationMinutes: Double?
    var duration: Double?
    var speed: Double?
    var incline: Double?
    var level: Double?
    var steps: Double?
    var hr: Int?
    var setNumber: Int?
    var target: Int?
    var note: String?
    // Plans
    var plan: String?
    var planDay: Flex?
    // Food entries, My Foods, library
    var name: String?
    var amount: String?
    var protein: Double?
    var carbs: Double?
    var sugar: Double?
    var moveTo: String?
    var serving: String?
    var muscle: String?
    var repLow: Int?
    var repHigh: Int?
    var increment: Double?
    // Rest timer
    var mode: Flex?
    var nudge: Bool?
    var notify: Bool?
    /// log_food: plan it rather than log it as eaten.
    var planned: Bool?
    // Day types
    var dayType: String?
    var from: String?
    var to: String?
    var kcalChange: Double?
    var proteinPerKg: Double?
    var fatPercent: Double?
    var enabled: Bool?
    var spreadCheat: Bool?
    var balanceWeek: Bool?
    var useEffort: Bool?
    var fastAlerts: Bool?
    var pattern: String?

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

    struct SetIn: Decodable {
        var weight: Double
        var reps: Int
    }

    /// A value a model may write as text or as a number ("90" or 90).
    struct Flex: Decodable {
        var text: String
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) { text = s }
            else if let i = try? c.decode(Int.self) { text = String(i) }
            else { text = tbFmt0(try c.decode(Double.self)) }
        }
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
        action.km = action.km ?? action.distanceKm ?? action.distance
        action.minutes = action.minutes ?? action.durationMin ?? action.durationMinutes ?? action.duration
        if action.type == nil { action.type = action.inferredType }
        return action.isValid ? action : nil
    }

    var kind: String { type ?? "" }

    /// The type a block without one must be, from its fields. Weight without a date could be a goal or
    /// a weigh-in, so it stays unknown.
    private var inferredType: String? {
        if dayType != nil { return kcalChange != nil || proteinPerKg != nil || fatPercent != nil ? "edit_day_type" : "set_day_type" }
        if exercise != nil && sets != nil { return "log_sets" }
        if exercise != nil && (minutes != nil || km != nil || steps != nil) { return "log_cardio" }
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

    private static func filled(_ s: String?) -> Bool { !(s ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    private static func within<T: Comparable>(_ v: T?, _ r: ClosedRange<T>) -> Bool { v.map { r.contains($0) } != false }

    private var isValid: Bool {
        guard date.map({ TBDay.date($0) != nil }) != false else { return false }
        let f = Self.filled
        switch kind {
        case "set_deficit":
            if followGoal != nil && kcal == nil { return true }
            return kcal.map { (-1_500...1_500).contains($0) } == true
        case "set_protein": return grams.map { (30...400).contains($0) } == true
        case "set_sugar": return grams.map { (5...300).contains($0) } == true
        case "set_goal":
            return (weight != nil || fat != nil) && Self.within(weight, 30...250) && Self.within(fat, 3...60)
        case "clear_goal", "apply_review": return true
        case "log_weight": return weight.map { (30...250).contains($0) } == true && Self.within(fat, 3...60)
        case "delete_weight", "clear_food_day": return true
        case "log_food": return items?.isEmpty == false && items!.allSatisfy { $0.kcal >= 0 && !$0.name.isEmpty }
        case "update_food_entry":
            return f(name) && (amount != nil || kcal != nil || protein != nil || carbs != nil || fat != nil
                               || sugar != nil || moveTo != nil) && Self.within(kcal, 0...5_000)
        case "delete_food_entry", "delete_my_food", "delete_library_exercise": return f(name)
        case "save_my_food": return f(name) && kcal.map { (0...5_000).contains($0) } == true
        case "add_exercises": return exercises?.isEmpty == false
        case "log_sets":
            return f(exercise) && sets?.isEmpty == false
                && sets!.allSatisfy { (0...600).contains($0.weight) && (1...100).contains($0.reps) }
        // A time, or failing that a distance, steps or calories: "log a 4 km run" has no time to give.
        case "log_cardio":
            let measured = minutes.map { (1...600).contains($0) }
                ?? (km.map { $0 > 0 } == true || steps.map { $0 > 0 } == true || kcal.map { $0 > 0 } == true)
            return f(exercise) && measured && Self.within(hr, 30...230)
        case "delete_set": return f(exercise) && setNumber.map { $0 >= 1 } == true
        case "remove_exercise": return f(exercise)
        case "update_workout_exercise": return f(exercise) && (target != nil || note != nil) && Self.within(target, 1...60)
        case "save_plan":
            return f(title) && days?.isEmpty == false && days!.allSatisfy { !$0.exercises.isEmpty }
        case "edit_plan":
            return f(plan) && (title != nil || schedule != nil || days != nil)
                && days.map { !$0.isEmpty && $0.allSatisfy { !$0.exercises.isEmpty } } != false
        case "set_active_plan", "delete_plan": return f(plan)
        case "start_plan_day": return true
        case "set_weekly_target": return sessions.map { (1...14).contains($0) } == true
        case "add_to_library":
            return exercises?.isEmpty == false && exercises!.allSatisfy { e in
                Self.filled(e.name) && Self.within(e.repLow, 1...50) && Self.within(e.repHigh, 1...50)
                    && Self.within(e.increment, 0...50)
            }
        case "edit_library_exercise":
            return f(name) && (muscle != nil || repLow != nil || repHigh != nil || increment != nil)
                && Self.within(repLow, 1...50) && Self.within(repHigh, 1...50) && Self.within(increment, 0...50)
        case "set_rest_timer": return (mode != nil || nudge != nil || notify != nil) && (mode == nil || restMode != nil)
        case "set_day_type":
            guard let t = dayType, t.lowercased() == "auto" || TBDayType(text: t) != nil else { return false }
            if from != nil || to != nil {
                guard let a = from.flatMap(TBDay.date), let b = (to ?? from).flatMap(TBDay.date), a <= b else { return false }
                return b.timeIntervalSince(a) <= 120 * 86_400
            }
            return true
        case "edit_day_type":
            return dayType.flatMap(TBDayType.init(text:)) != nil && (kcalChange != nil || proteinPerKg != nil || fatPercent != nil)
                && Self.within(kcalChange, -1_500...1_500) && Self.within(proteinPerKg, 0.5...4) && Self.within(fatPercent, 5...70)
        case "set_day_type_options":
            if let p = pattern, p.lowercased() != "auto" {
                guard p.count == 7, p.uppercased().allSatisfy({ $0 == "T" || $0 == "R" }) else { return false }
            }
            return enabled != nil || spreadCheat != nil || balanceWeek != nil || useEffort != nil || fastAlerts != nil
                || pattern != nil
        default: return false
        }
    }

    private var mealValue: TBMeal { Self.meal(meal) ?? TBMeal.forTime() }

    private static func meal(_ text: String?) -> TBMeal? {
        let m = (text ?? "").lowercased()
        if m.isEmpty { return nil }
        return TBMeal(rawValue: m) ?? (m.hasPrefix("snack") ? .snack : nil)
    }

    /// The rest timer mode named by `mode`: "smart", "off", or a number of seconds.
    private var restMode: TBRestSettings.Mode? {
        guard let t = mode?.text.lowercased().trimmingCharacters(in: .whitespaces) else { return nil }
        if let m = TBRestSettings.Mode(rawValue: t) { return m }
        let digits = t.filter(\.isNumber)
        switch Int(digits) {
        case 60, 1: return .s60
        case 90: return .s90
        case 120, 2: return .s120
        case 180, 3: return .s180
        default: return t.contains("smart") || t.contains("heart") ? .smart : t.contains("off") ? .off : nil
        }
    }

    // ── Finding things ──

    @MainActor var dayKey: String { date ?? TBDay.todayKey(AppModel.shared?.repo) }
    @MainActor private var day: Date { TBDay.date(dayKey) ?? TBDay.todayDate(AppModel.shared?.repo) }
    @MainActor private var isFuture: Bool { dayKey > TBDay.todayKey(AppModel.shared?.repo) }
    /// More than two weeks ahead.
    @MainActor private var tooFar: Bool {
        guard let limit = Calendar.current.date(byAdding: .day, value: 14, to: TBDay.todayDate(AppModel.shared?.repo)) else { return false }
        return (to ?? dayKey) > TBCalorieStore.dayFormat.string(from: limit)
    }
    /// log_food that plans rather than logs.
    @MainActor private var plansFood: Bool { isFuture || planned == true }

    @MainActor private var dayLabel: String {
        dayKey == TBDay.todayKey(AppModel.shared?.repo) ? "Today" : tbShortDay(dayKey)
    }

    /// The logged food item named by `name` (and `meal`, when given) on the action's day.
    @MainActor private var foodEntry: TBLogEntry? {
        let list = TBCalorieStore.shared.logs[dayKey] ?? []
        let wanted = (name ?? "").trimmingCharacters(in: .whitespaces)
        let inMeal = Self.meal(meal).map { m in list.filter { $0.mealOrDefault == m } } ?? list
        return inMeal.first { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }
            ?? inMeal.first { $0.name.localizedCaseInsensitiveContains(wanted) }
    }

    /// The exercise named by `exercise` in the action's day's workout.
    @MainActor private var workoutLog: TBExerciseLog? {
        let gym = TBGymStore.shared
        let wanted = gym.resolvedName(exercise ?? "")
        return gym.workout(day).first { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }
    }

    /// The plan named by `plan`: by id, then by title.
    @MainActor var namedPlan: TBWorkoutPlan? {
        let gym = TBGymStore.shared, wanted = (plan ?? "").trimmingCharacters(in: .whitespaces)
        return gym.allPlans.first { $0.id == wanted }
            ?? gym.allPlans.first { $0.title.caseInsensitiveCompare(wanted) == .orderedSame }
            ?? gym.allPlans.first { $0.title.localizedCaseInsensitiveContains(wanted) }
    }

    /// The index of the day named by `plan_day` in `plan`, else the next one.
    @MainActor private func planDayIndex(_ plan: TBWorkoutPlan) -> Int? {
        guard let t = planDay?.text.trimmingCharacters(in: .whitespaces), !t.isEmpty else {
            return plan.days.isEmpty ? nil : TBGymStore.shared.nextPlanDay
        }
        if let n = Int(t), plan.days.indices.contains(n - 1) { return n - 1 }
        return plan.days.firstIndex { $0.name.caseInsensitiveCompare(t) == .orderedSame }
            ?? plan.days.firstIndex { $0.name.localizedCaseInsensitiveContains(t) }
    }

    @MainActor private var libraryExercise: TBExerciseDef? {
        let gym = TBGymStore.shared, wanted = gym.resolvedName(name ?? "")
        return gym.allExercises.first { $0.name == wanted }
    }

    @MainActor private var myFood: TBFood? {
        let wanted = (name ?? "").trimmingCharacters(in: .whitespaces)
        return TBCalorieStore.shared.customFoods.first { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }
    }

    @MainActor func planDays(gym: TBGymStore) -> [TBPlanDay] {
        (days ?? []).map { d in
            TBPlanDay(name: d.name, items: d.exercises.map { TBPlanItem(name: gym.resolvedName($0.name), target: $0.target) })
        }
    }

    // ── Preview ──

    /// What the card shows. `applied`: the change has been made, so the card shows the result rather
    /// than comparing with now.
    @MainActor
    func preview(applied: Bool = false) -> TBActionPreview {
        let body = TBBodyStore.shared, food = TBCalorieStore.shared, gym = TBGymStore.shared
        var p = TBActionPreview(title: "Change")
        if isFuture && ["log_weight", "log_sets", "log_cardio"].contains(kind) {
            p.blocked = "That date is in the future. It can be logged on the day."
        }
        if tooFar && ["log_food", "add_exercises", "set_day_type"].contains(kind) {
            p.blocked = "Plans go up to two weeks ahead."
        }
        switch kind {
        case "set_deficit":
            let now = TBEnergyTarget.deficit
            let new = followGoal == true ? (body.plan?.deficit ?? now) : (kcal ?? now)
            p.title = "Change calorie target"
            p.rows.append(.init("Target", from: Self.burnText(now), to: Self.burnText(new)))
            if let app = AppModel.shared {
                let data = TBEnergyData(repo: app.repo, profile: app.profile, food: food, bodyStore: body)
                let today = data.today()
                if today.source != .none {
                    let burn = data.targetBurn(today, calibration: data.calibration())
                    p.rows.append(.init("Today's intake", from: "\(tbFmt0(burn - now))", to: "\(tbFmt0(burn - new)) kcal"))
                }
            }
            if followGoal == true { p.rows.append(.init("Follows", to: "Your body goal")) }
            if followGoal == false { p.rows.append(.init("Follows", from: TBEnergyTarget.isFromGoal ? "Body goal" : nil, to: "Set by hand")) }
        case "set_protein":
            p.title = "Change protein target"
            p.rows.append(.init("Protein", from: tbFmt0(food.proteinGoal), to: "\(tbFmt0(grams ?? 0)) g a day"))
            if TBDayTypeStore.shared.enabled && body.currentWeight != nil {
                p.blocked = "Protein follows day types. Ask Coach to change a day type's protein instead."
            }
        case "set_sugar":
            p.title = "Change sugar limit"
            p.rows.append(.init("Sugar", from: tbFmt0(food.sugarLimit), to: "under \(tbFmt0(grams ?? 0)) g a day"))
        case "set_goal":
            p.title = "Change body goal"
            if let v = weight { p.rows.append(.init("Goal weight", from: body.goalWeight.map(tbKg) ?? "None", to: "\(tbKg(v)) kg")) }
            if let v = fat { p.rows.append(.init("Goal body fat", from: body.goalFat.map(tbKg) ?? "None", to: "\(tbKg(v)) %")) }
        case "clear_goal":
            p.title = "Remove body goal"
            p.applyLabel = "Remove"
            p.destructive = true
            if let v = body.goalWeight { p.rows.append(.init("Goal weight", to: "\(tbKg(v)) kg")) }
            if let v = body.goalFat { p.rows.append(.init("Goal body fat", to: "\(tbKg(v)) %")) }
            if body.goalWeight == nil && body.goalFat == nil && !applied { p.blocked = "There's no body goal set." }
        case "log_weight":
            p.title = "Log weigh-in"
            p.applyLabel = "Log"
            p.rows.append(.init("Date", to: dayLabel))
            let old = body.entries.first { $0.date == dayKey }
            p.rows.append(.init("Weight", from: applied ? nil : old.map { tbKg($0.weight) }, to: "\(tbKg(weight ?? 0)) kg"))
            if let v = fat { p.rows.append(.init("Body fat", from: applied ? nil : old?.fat.map(tbKg), to: "\(tbKg(v)) %")) }
        case "delete_weight":
            p.title = "Delete weigh-in"
            p.applyLabel = "Delete"
            p.destructive = true
            p.rows.append(.init("Date", to: dayLabel))
            if let e = body.entries.first(where: { $0.date == dayKey }) {
                p.rows.append(.init("Weight", to: "\(tbKg(e.weight)) kg" + (e.fat.map { " · \(tbKg($0)) %" } ?? "")))
            } else if !applied { p.blocked = "There's no weigh-in on \(dayLabel.lowercased() == "today" ? "today" : dayLabel)." }
        case "apply_review":
            p.title = "Use weekly review"
            if let r = body.reviews.last {
                p.headline = "\(r.verdictTitle) · \(tbShortDay(r.date))"
                if let d = r.deficit { p.rows.append(.init("Target", from: applied ? nil : Self.burnText(TBEnergyTarget.deficit), to: Self.burnText(d))) }
                if let g = r.protein { p.rows.append(.init("Protein", from: applied ? nil : tbFmt0(food.proteinGoal), to: "\(tbFmt0(g)) g a day")) }
                if r.deficit == nil && r.protein == nil { p.blocked = "The latest review has no targets to use." }
                else if r.applied == true && !applied { p.blocked = "The latest review is already in use." }
            } else { p.blocked = "There's no weekly review yet." }
        case "log_food":
            p.title = (plansFood ? "Plan for " : "Log to ") + mealValue.title + (dayLabel == "Today" ? "" : " · \(dayLabel)")
            p.applyLabel = plansFood ? ((items?.count ?? 0) > 1 ? "Plan all" : "Plan it") : ((items?.count ?? 0) > 1 ? "Log all" : "Log it")
            for f in items ?? [] {
                let label = f.amount.map { $0.isEmpty ? f.name : "\(f.name) (\($0))" } ?? f.name
                p.rows.append(.init(label, to: Self.macros(kcal: f.kcal, protein: f.protein)))
            }
            if let list = items, list.count > 1 {
                p.rows.append(.init("Total", to: Self.macros(kcal: list.reduce(0) { $0 + $1.kcal },
                                                             protein: list.reduce(0) { $0 + ($1.protein ?? 0) })))
            }
        case "update_food_entry":
            p.title = "Edit logged food · \(dayLabel)"
            if let e = foodEntry {
                p.headline = e.name
                if let v = amount { p.rows.append(.init("Amount", from: applied ? nil : e.amount, to: v)) }
                if let v = kcal { p.rows.append(.init("Calories", from: applied ? nil : tbFmt0(e.kcal), to: "\(tbFmt0(v)) kcal")) }
                if let v = protein { p.rows.append(.init("Protein", from: applied ? nil : tbFmt0(e.protein ?? 0), to: "\(tbFmt0(v)) g")) }
                if let v = carbs { p.rows.append(.init("Carbs", from: applied ? nil : tbFmt0(e.carbs ?? 0), to: "\(tbFmt0(v)) g")) }
                if let v = fat { p.rows.append(.init("Fat", from: applied ? nil : tbFmt0(e.fat ?? 0), to: "\(tbFmt0(v)) g")) }
                if let v = sugar { p.rows.append(.init("Sugar", from: applied ? nil : tbFmt0(e.sugar ?? 0), to: "\(tbFmt0(v)) g")) }
                if let m = Self.meal(moveTo) { p.rows.append(.init("Meal", from: applied ? nil : e.mealOrDefault.title, to: m.title)) }
            } else if !applied { p.blocked = "There's no \"\(name ?? "")\" logged on \(dayLabel)." }
        case "delete_food_entry":
            p.title = "Delete logged food · \(dayLabel)"
            p.applyLabel = "Delete"
            p.destructive = true
            if let e = foodEntry {
                p.rows.append(.init("\(e.name) (\(e.mealOrDefault.title))", to: Self.macros(kcal: e.kcal, protein: e.protein)))
            } else if !applied { p.blocked = "There's no \"\(name ?? "")\" logged on \(dayLabel)." }
        case "clear_food_day":
            p.title = "Clear food log · \(dayLabel)"
            p.applyLabel = "Clear day"
            p.destructive = true
            let list = food.logs[dayKey] ?? []
            if list.isEmpty && !applied { p.blocked = "Nothing is logged on \(dayLabel)." }
            else {
                p.rows.append(.init("Items", to: "\(list.count)"))
                p.rows.append(.init("Total", to: Self.macros(kcal: list.reduce(0) { $0 + $1.kcal },
                                                             protein: list.reduce(0) { $0 + ($1.protein ?? 0) })))
            }
        case "save_my_food":
            let old = myFood
            p.title = old == nil ? "Add to My Foods" : "Update My Foods"
            p.applyLabel = "Save"
            p.headline = name
            p.rows.append(.init("Serving", from: applied ? nil : old?.serving, to: serving ?? old?.serving ?? "1 serving"))
            p.rows.append(.init("Per serving", from: applied ? nil : old.map { Self.macros(kcal: $0.kcal, protein: $0.protein) },
                                to: Self.macros(kcal: kcal ?? 0, protein: protein)))
            p.rows.append(.init("Carbs · fat", to: "\(tbFmt0(carbs ?? 0)) g · \(tbFmt0(fat ?? 0)) g"))
        case "delete_my_food":
            p.title = "Delete from My Foods"
            p.applyLabel = "Delete"
            p.destructive = true
            if let f = myFood {
                p.rows.append(.init(f.name, to: f.overridesBuiltIn ? "Back to the built-in values" : Self.macros(kcal: f.kcal, protein: f.protein)))
            } else if !applied { p.blocked = "\"\(name ?? "")\" isn't one of your foods." }
        case "add_exercises":
            p.title = (isFuture ? "Plan workout" : "Add to workout") + (dayLabel == "Today" ? "" : " · \(dayLabel)")
            p.applyLabel = isFuture ? "Plan it" : "Add"
            for e in exercises ?? [] { p.rows.append(.init(gym.resolvedName(e.name), to: Self.amount(e, gym: gym))) }
        case "log_sets":
            let name = gym.resolvedName(exercise ?? "")
            p.title = (replace == true ? "Replace sets · " : "Log sets · ") + dayLabel
            p.applyLabel = "Log"
            p.headline = name
            if replace == true, let old = workoutLog, !old.sets.isEmpty, !applied {
                p.rows.append(.init("Before", to: old.sets.map { "\(tbKg($0.weight))×\($0.reps)" }.joined(separator: ", ")))
            }
            let first = replace == true || applied ? 1 : (workoutLog?.sets.count ?? 0) + 1
            for (i, s) in (sets ?? []).enumerated() {
                p.rows.append(.init("Set \(first + i)", to: "\(tbKg(s.weight)) kg × \(s.reps)"))
            }
        case "log_cardio":
            p.title = "Log cardio · \(dayLabel)"
            p.applyLabel = "Log"
            p.headline = gym.resolvedName(exercise ?? "")
            if let m = minutes { p.rows.append(.init("Time", to: TBGymStore.minutesText(m))) }
            for (field, v) in cardioValues.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
                p.rows.append(.init(field.title, to: tbFmt1(v)))
            }
            if let v = hr { p.rows.append(.init("Average HR", to: "\(v) bpm")) }
            if let v = kcal { p.rows.append(.init("Calories", to: "\(tbFmt0(v)) kcal")) }
        case "delete_set":
            p.title = "Delete set · \(dayLabel)"
            p.applyLabel = "Delete"
            p.destructive = true
            if let log = workoutLog, let n = setNumber, log.sets.indices.contains(n - 1) {
                p.headline = log.name
                p.rows.append(.init("Set \(n)", to: "\(tbKg(log.sets[n - 1].weight)) kg × \(log.sets[n - 1].reps)"))
            } else if !applied { p.blocked = "There's no set \(setNumber ?? 0) of \(exercise ?? "") on \(dayLabel)." }
            else { p.headline = gym.resolvedName(exercise ?? "") }
        case "remove_exercise":
            p.title = "Remove from workout · \(dayLabel)"
            p.applyLabel = "Remove"
            p.destructive = true
            if let log = workoutLog {
                p.headline = log.name
                if !log.sets.isEmpty { p.rows.append(.init("Sets deleted", to: "\(log.sets.count)")) }
                if !log.cardio.isEmpty { p.rows.append(.init("Cardio deleted", to: "\(tbFmt0(log.cardio.reduce(0) { $0 + $1.minutes })) min")) }
            } else if !applied { p.blocked = "\(exercise ?? "") isn't in the workout on \(dayLabel)." }
            else { p.headline = gym.resolvedName(exercise ?? "") }
        case "update_workout_exercise":
            p.title = "Edit workout · \(dayLabel)"
            if let log = workoutLog {
                p.headline = log.name
                if let t = target { p.rows.append(.init("Target", from: applied ? nil : log.target.map(String.init), to: "\(t)")) }
                if let n = note { p.rows.append(.init("Note", from: applied ? nil : log.note, to: n.isEmpty ? "None" : n)) }
            } else if !applied { p.blocked = "\(exercise ?? "") isn't in the workout on \(dayLabel)." }
        case "save_plan":
            p.title = "New training plan"
            p.applyLabel = "Save plan"
            p.headline = title
            for d in days ?? [] { p.rows.append(.init(d.name, to: "\(d.exercises.count) exercises")) }
            p.rows.append(.init("Schedule", to: schedule ?? "\(days?.count ?? 0) days a week"))
            p.detail = Self.detail(planDays(gym: gym), gym: gym)
        case "edit_plan":
            p.title = "Edit training plan"
            p.applyLabel = "Save"
            if let old = namedPlan {
                let builtIn = !gym.customPlans.contains { $0.id == old.id }
                p.headline = old.title
                if let t = title { p.rows.append(.init("Title", from: applied ? nil : old.title, to: t)) }
                if let s = schedule { p.rows.append(.init("Schedule", from: applied ? nil : old.schedule, to: s)) }
                if let d = days {
                    p.rows.append(.init("Days", from: applied ? nil : "\(old.days.count)", to: "\(d.count)"))
                    p.detail = Self.detail(planDays(gym: gym), gym: gym)
                }
                if builtIn && !applied { p.rows.append(.init("Saved as", to: "Your own copy")) }
            } else if !applied { p.blocked = "There's no plan called \"\(plan ?? "")\"." }
        case "set_active_plan":
            p.title = "Change active plan"
            let none = ["none", "no plan", "stop", ""].contains((plan ?? "").lowercased())
            let target = none ? nil : namedPlan
            if !none && target == nil && !applied { p.blocked = "There's no plan called \"\(plan ?? "")\"." }
            p.rows.append(.init("Active plan", from: applied ? nil : (gym.activePlan?.title ?? "None"), to: target?.title ?? "None"))
        case "start_plan_day":
            p.title = "Start plan day"
            p.applyLabel = "Load today"
            if let plan = gym.activePlan, let i = planDayIndex(plan) {
                p.headline = "\(plan.title) · \(plan.days[i].name)"
                for item in plan.days[i].items {
                    p.rows.append(.init(item.name, to: gym.exercise(item.name).isCardio ? "\(item.target) min" : "\(item.target) sets"))
                }
            } else if !applied { p.blocked = gym.activePlan == nil ? "No plan is active." : "That plan has no such day." }
        case "delete_plan":
            p.title = "Delete training plan"
            p.applyLabel = "Delete"
            p.destructive = true
            if let old = namedPlan {
                p.headline = old.title
                if !gym.customPlans.contains(where: { $0.id == old.id }) && !applied { p.blocked = "Built-in plans can't be deleted." }
                else { p.rows.append(.init("Days", to: "\(old.days.count)")) }
            } else if !applied { p.blocked = "There's no plan called \"\(plan ?? "")\"." }
        case "set_weekly_target":
            p.title = "Change weekly target"
            p.rows.append(.init("Sessions a week", from: applied ? nil : "\(gym.weeklyTarget)", to: "\(sessions ?? 0)"))
        case "add_to_library":
            p.title = "Add to exercise library"
            p.applyLabel = "Add"
            for e in exercises ?? [] {
                let d = e.definition
                if gym.inLibrary(d.name) && !applied {
                    p.rows.append(.init(d.name, to: "Already in library"))
                } else {
                    p.rows.append(.init(d.name, to: Self.libraryText(d)))
                }
            }
        case "edit_library_exercise":
            p.title = "Edit exercise"
            if let e = libraryExercise {
                p.headline = e.name
                if !e.custom && !applied { p.blocked = "Built-in exercises can't be edited. Coach can add a copy under a new name." }
                else if e.isCardio && !applied { p.blocked = "Cardio exercises have no rep range to edit." }
                else {
                    let new = edited(e)
                    p.rows.append(.init("Settings", from: applied ? nil : Self.libraryText(e), to: Self.libraryText(new)))
                }
            } else if !applied { p.blocked = "\"\(name ?? "")\" isn't in the exercise list." }
        case "delete_library_exercise":
            p.title = "Delete exercise"
            p.applyLabel = "Delete"
            p.destructive = true
            if let e = libraryExercise {
                p.headline = e.name
                if !e.custom && !applied { p.blocked = "Built-in exercises can't be deleted." }
                else { p.rows.append(.init("Logged history", to: "Kept")) }
            } else if !applied { p.blocked = "\"\(name ?? "")\" isn't in the exercise list." }
        case "set_rest_timer":
            p.title = "Change rest timer"
            if let m = restMode { p.rows.append(.init("Timer", from: applied ? nil : TBRestSettings.mode.title, to: m.title)) }
            if let v = nudge { p.rows.append(.init("Strap buzz", from: applied ? nil : (TBRestSettings.nudge ? "On" : "Off"), to: v ? "On" : "Off")) }
            if let v = notify { p.rows.append(.init("Notification", from: applied ? nil : (TBRestSettings.notify ? "On" : "Off"), to: v ? "On" : "Off")) }
        case "set_day_type":
            let store = TBDayTypeStore.shared
            let type = dayType.flatMap(TBDayType.init(text:))
            let today = TBDay.todayKey(AppModel.shared?.repo)
            p.title = type == nil ? "Day type back to automatic" : "Set day type"
            if let a = from {
                let b = to ?? a
                p.rows.append(.init("Days", to: a == b ? tbShortDay(a) : "\(tbShortDay(a)) – \(tbShortDay(b))"))
            } else {
                p.rows.append(.init("Day", to: dayLabel))
                if !applied {
                    let now = store.type(on: dayKey, today: today)
                    p.rows.append(.init("Type", from: "\(now.type.title)\(now.auto ? " (auto)" : "")",
                                        to: type?.title ?? "Automatic"))
                } else { p.rows.append(.init("Type", to: type?.title ?? "Automatic")) }
            }
            if from != nil { p.rows.append(.init("Type", to: type.map { "\($0.letter) · \($0.title)" } ?? "Automatic")) }
            if !store.enabled && !applied { p.rows.append(.init("Day types", from: "Off", to: "On")) }
        case "edit_day_type":
            guard let t = dayType.flatMap(TBDayType.init(text:)) else { break }
            let s = TBDayTypeStore.shared.settings(t)
            p.title = "Edit \(t.title) days"
            if let v = kcalChange { p.rows.append(.init(t == .load || t == .holiday ? "Vs maintenance" : "Vs base",
                                                        from: applied ? nil : tbSigned(s.kcalChange), to: "\(tbSigned(v)) kcal")) }
            if let v = proteinPerKg { p.rows.append(.init("Protein", from: applied ? nil : String(format: "%.1f", s.proteinPerKg),
                                                          to: String(format: "%.1f g/kg lean", v))) }
            if let v = fatPercent { p.rows.append(.init("Fat", from: applied ? nil : "\(Int((s.fatShare * 100).rounded()))%",
                                                        to: "\(Int(v.rounded()))% of calories")) }
        case "set_day_type_options":
            let store = TBDayTypeStore.shared
            p.title = "Day type options"
            func onOff(_ b: Bool) -> String { b ? "On" : "Off" }
            if let v = enabled { p.rows.append(.init("Day types", from: applied ? nil : onOff(store.enabled), to: onOff(v))) }
            if let v = spreadCheat { p.rows.append(.init("Pay back cheat days", from: applied ? nil : onOff(store.spreadCheat), to: onOff(v))) }
            if let v = balanceWeek { p.rows.append(.init("Balance the week", from: applied ? nil : onOff(store.balanceWeek), to: onOff(v))) }
            if let v = useEffort { p.rows.append(.init("Effort counts as training", from: applied ? nil : onOff(store.useEffort), to: onOff(v))) }
            if let v = fastAlerts { p.rows.append(.init("Fasting notifications", from: applied ? nil : onOff(store.fastAlerts), to: onOff(v))) }
            if let v = pattern {
                p.rows.append(.init("Usual week", from: applied ? nil : store.weekPattern.map(\.letter).joined(),
                                    to: v.lowercased() == "auto" ? "From gym log" : v.uppercased()))
            }
        default:
            break
        }
        if !applied && p.blocked == nil && isNoOp { p.blocked = "Already set. Nothing to change." }
        if applied { p.blocked = nil }
        return p
    }

    /// True when the change would leave everything as it is (Coach proposing the current value).
    @MainActor private var isNoOp: Bool {
        let food = TBCalorieStore.shared, gym = TBGymStore.shared, store = TBDayTypeStore.shared
        func same(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 0.5 } ?? true }
        switch kind {
        case "set_protein": return same(grams, food.proteinGoal)
        case "set_sugar": return same(grams, food.sugarLimit)
        case "set_weekly_target": return sessions == gym.weeklyTarget && gym.weeklyTargetSetting != 0
        case "set_deficit":
            if followGoal == true { return TBEnergyTarget.isFromGoal && TBBodyStore.shared.planOverride == nil }
            if followGoal == false { return !TBEnergyTarget.fromGoal && same(kcal, TBEnergyTarget.manualDeficit) }
            return same(kcal, TBEnergyTarget.deficit)
        case "set_rest_timer":
            return (restMode == nil || restMode == TBRestSettings.mode) && (nudge == nil || nudge == TBRestSettings.nudge)
                && (notify == nil || notify == TBRestSettings.notify)
        case "edit_day_type":
            guard let t = dayType.flatMap(TBDayType.init(text:)) else { return false }
            let s = store.settings(t)
            return same(kcalChange, s.kcalChange) && (proteinPerKg.map { abs($0 - s.proteinPerKg) < 0.05 } ?? true)
                && (fatPercent.map { abs($0 / 100 - s.fatShare) < 0.005 } ?? true)
        case "set_day_type":
            guard store.enabled else { return false }
            let type = dayType.flatMap(TBDayType.init(text:))
            return dayTypeKeys.allSatisfy { store.assignments[$0] == type }
        case "set_day_type_options":
            let pat = pattern.map { $0.lowercased() == "auto" ? nil : $0.uppercased() }
            return (enabled == nil || enabled == store.enabled) && (spreadCheat == nil || spreadCheat == store.spreadCheat)
                && (balanceWeek == nil || balanceWeek == store.balanceWeek)
                && (useEffort == nil || useEffort == store.useEffort) && (fastAlerts == nil || fastAlerts == store.fastAlerts)
                && (pat == nil || pat! == store.pattern.map { $0.map(\.letter).joined() })
        default: return false
        }
    }

    private var cardioValues: [TBCardioField: Double] {
        var v: [TBCardioField: Double] = [:]
        v[.km] = km
        v[.speed] = speed
        v[.incline] = incline
        v[.level] = level
        v[.steps] = steps
        return v
    }

    @MainActor private func edited(_ e: TBExerciseDef) -> TBExerciseDef {
        var d = e
        if let m = muscle { d.muscle = TBGymStore.muscles.first { $0.caseInsensitiveCompare(m) == .orderedSame && $0 != "Cardio" } ?? d.muscle }
        if let v = repLow { d.repLow = v }
        if let v = repHigh { d.repHigh = v }
        d.repHigh = max(d.repLow, d.repHigh)
        if let v = increment { d.increment = v }
        return d
    }

    private static func libraryText(_ d: TBExerciseDef) -> String {
        if let fields = d.cardio { return (["Cardio", "time"] + fields.map { $0.title.lowercased() }).joined(separator: " · ") }
        return "\(d.muscle) · \(d.repLow)–\(d.repHigh) reps · +\(tbFmt1(d.increment)) kg"
    }

    @MainActor private static func detail(_ days: [TBPlanDay], gym: TBGymStore) -> [String] {
        days.flatMap { d in
            [d.name] + d.items.map { "   \($0.name) · " + (gym.exercise($0.name).isCardio ? "\($0.target) min" : "\($0.target) sets") }
        }
    }

    static func burnText(_ d: Double) -> String {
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

    /// Makes the change and returns what undoes it. Each undo puts back a snapshot of exactly what the
    /// change touched.
    @MainActor
    func apply() -> () -> Void {
        let body = TBBodyStore.shared, food = TBCalorieStore.shared, gym = TBGymStore.shared
        switch kind {
        case "set_deficit":
            let undo = Self.targetsSnapshot()
            if followGoal == true {
                TBEnergyTarget.fromGoal = true
                body.planOverride = nil
            } else if followGoal == false {
                TBEnergyTarget.manualDeficit = kcal ?? TBEnergyTarget.deficit
                TBEnergyTarget.fromGoal = false
            } else if let k = kcal {
                // Following the goal: the figure stands in for the plan's own, as an applied review does.
                if TBEnergyTarget.isFromGoal { body.planOverride = k } else { TBEnergyTarget.manualDeficit = k }
            }
            return undo
        case "set_protein":
            let was = food.proteinGoal
            food.proteinGoal = grams ?? was
            return { food.proteinGoal = was }
        case "set_sugar":
            let was = food.sugarLimit
            food.sugarLimit = grams ?? was
            return { food.sugarLimit = was }
        case "set_goal", "clear_goal":
            let w = body.goalWeight, f = body.goalFat, since = body.goalSince, override = body.planOverride
            if kind == "clear_goal" { body.setGoal(weight: nil, fat: nil) } else { body.setGoal(weight: weight ?? w, fat: fat ?? f) }
            return {
                body.goalWeight = w
                body.goalFat = f
                body.goalSince = since
                body.planOverride = override
            }
        case "apply_review":
            guard let r = body.reviews.last else { return {} }
            let undo = Self.targetsSnapshot()
            let reviews = body.reviews
            TBGoalReviewer.shared.apply(r)
            return {
                undo()
                body.reviews = reviews
            }
        case "log_weight", "delete_weight":
            let key = dayKey
            let old = body.entries.first { $0.date == key }
            if kind == "log_weight" { body.save(TBBodyEntry(date: key, weight: weight ?? 0, fat: fat)) } else { body.delete(key) }
            return { if let old { body.save(old) } else { body.delete(key) } }
        case "log_food":
            let undo = Self.foodSnapshot(dayKey)
            for f in items ?? [] {
                let e = TBLogEntry(name: f.name, amount: f.amount ?? "1 serving", kcal: f.kcal, protein: f.protein,
                                   carbs: f.carbs, fat: f.fat, sugar: f.sugar, meal: mealValue)
                if plansFood { food.plan(e, on: day) } else { food.add(e, on: day) }
            }
            return undo
        case "update_food_entry":
            guard var e = foodEntry else { return {} }
            let undo = Self.foodSnapshot(dayKey)
            if let v = amount { e.amount = v }
            if let v = kcal { e.kcal = v }
            if let v = protein { e.protein = v }
            if let v = carbs { e.carbs = v }
            if let v = fat { e.fat = v }
            if let v = sugar { e.sugar = v }
            if let m = Self.meal(moveTo) { e.meal = m }
            food.update(e, on: day)
            return undo
        case "delete_food_entry":
            guard let e = foodEntry else { return {} }
            let undo = Self.foodSnapshot(dayKey)
            food.remove(e, on: day)
            return undo
        case "clear_food_day":
            let undo = Self.foodSnapshot(dayKey)
            food.clear(day)
            return undo
        case "save_my_food":
            let was = food.customFoods
            let existing = myFood
            let builtIn = existing == nil && food.allFoods.contains { $0.name.caseInsensitiveCompare(name ?? "") == .orderedSame }
            let finalName = existing?.name ?? (name ?? "").trimmingCharacters(in: .whitespaces)
            var f = TBFood(name: finalName, category: existing?.category ?? TBFoodDB.custom,
                           serving: serving ?? existing?.serving ?? "1 serving", grams: grams ?? existing?.grams,
                           kcal: kcal ?? 0, protein: protein, carbs: carbs, fat: fat, sugar: sugar, custom: true)
            f.overridesBuiltIn = existing?.overridesBuiltIn ?? builtIn
            food.saveFood(f, replacing: existing?.name)
            return { food.customFoods = was }
        case "delete_my_food":
            guard let f = myFood else { return {} }
            let was = food.customFoods
            food.deleteFood(f)
            return { food.customFoods = was }
        case "add_exercises":
            let undo = Self.gymDaySnapshot(day)
            for e in exercises ?? [] {
                gym.addToWorkout(gym.resolvedName(e.name), target: e.target, on: day)
            }
            return undo
        case "log_sets":
            let undo = Self.gymDaySnapshot(day)
            let name = workoutLog?.name ?? gym.resolvedName(exercise ?? "")
            var log = workoutLog ?? TBExerciseLog(name: name)
            let new = (sets ?? []).map { TBGymSet(weight: $0.weight, reps: $0.reps) }
            log.sets = replace == true ? new : log.sets + new
            gym.update(log, on: day)
            return undo
        case "log_cardio":
            let undo = Self.gymDaySnapshot(day)
            var log = workoutLog ?? TBExerciseLog(name: gym.resolvedName(exercise ?? ""))
            log.cardio.append(TBCardioBout(minutes: minutes ?? 0, values: cardioValues, hr: hr, kcal: kcal))
            gym.update(log, on: day)
            return undo
        case "delete_set":
            guard var log = workoutLog, let n = setNumber, log.sets.indices.contains(n - 1) else { return {} }
            let undo = Self.gymDaySnapshot(day)
            log.sets.remove(at: n - 1)
            gym.update(log, on: day)
            return undo
        case "remove_exercise":
            guard let log = workoutLog else { return {} }
            let undo = Self.gymDaySnapshot(day)
            gym.remove(log.name, on: day)
            return undo
        case "update_workout_exercise":
            guard var log = workoutLog else { return {} }
            let undo = Self.gymDaySnapshot(day)
            if let t = target { log.target = t }
            if let n = note { log.note = n.isEmpty ? nil : n }
            gym.update(log, on: day)
            return undo
        case "save_plan":
            let undo = Self.gymPlansSnapshot()
            for d in days ?? [] {
                for e in d.exercises where !gym.inLibrary(e.name) {
                    gym.addExercise(TBExerciseDef(name: gym.resolvedName(e.name), muscle: e.minutes != nil ? "Cardio" : "Other",
                                                  repLow: e.minutes != nil ? 0 : 8, repHigh: e.minutes != nil ? 0 : 12,
                                                  increment: e.minutes != nil ? 0 : 2.5, cardio: e.minutes != nil ? [] : nil))
                }
            }
            let built = planDays(gym: gym)
            let plan = TBWorkoutPlan(id: "custom-\(UUID().uuidString)", title: title ?? "Coach plan",
                                     schedule: schedule ?? "\(built.count) days a week", level: "Coach",
                                     blurb: "Made with Coach", days: built)
            gym.customPlans.append(plan)
            gym.startPlan(plan)
            return undo
        case "edit_plan":
            guard let old = namedPlan else { return {} }
            let undo = Self.gymPlansSnapshot()
            for d in days ?? [] {
                for e in d.exercises where !gym.inLibrary(e.name) {
                    gym.addExercise(TBExerciseDef(name: gym.resolvedName(e.name), muscle: e.minutes != nil ? "Cardio" : "Other",
                                                  repLow: e.minutes != nil ? 0 : 8, repHigh: e.minutes != nil ? 0 : 12,
                                                  increment: e.minutes != nil ? 0 : 2.5, cardio: e.minutes != nil ? [] : nil))
                }
            }
            var plan = old
            if let t = title { plan.title = t }
            if let s = schedule { plan.schedule = s }
            if days != nil { plan.days = planDays(gym: gym) }
            if let i = gym.customPlans.firstIndex(where: { $0.id == old.id }) {
                gym.customPlans[i] = plan
                if gym.activePlanID == plan.id, gym.planLastDay >= plan.days.count { gym.planLastDay = -1 }
            } else {
                // A built-in plan: saved as the user's own copy, which takes over if the original was active.
                plan.id = "custom-\(UUID().uuidString)"
                if title == nil { plan.title = old.title + " (edited)" }
                plan.level = "Custom"
                let wasActive = gym.activePlanID == old.id
                gym.customPlans.append(plan)
                if wasActive { gym.startPlan(plan) }
            }
            return undo
        case "set_active_plan":
            let undo = Self.gymPlansSnapshot()
            let none = ["none", "no plan", "stop", ""].contains((plan ?? "").lowercased())
            gym.startPlan(none ? nil : namedPlan)
            return undo
        case "start_plan_day":
            guard let plan = gym.activePlan, let i = planDayIndex(plan) else { return {} }
            let today = TBDay.todayDate(AppModel.shared?.repo)
            let dayUndo = Self.gymDaySnapshot(today), planUndo = Self.gymPlansSnapshot()
            gym.startPlanDay(i, on: today)
            return {
                dayUndo()
                planUndo()
            }
        case "delete_plan":
            guard let old = namedPlan, gym.customPlans.contains(where: { $0.id == old.id }) else { return {} }
            let undo = Self.gymPlansSnapshot()
            gym.deletePlan(old.id)
            return undo
        case "set_weekly_target":
            let was = gym.weeklyTargetSetting
            gym.weeklyTargetSetting = sessions ?? was
            return { gym.weeklyTargetSetting = was }
        case "add_to_library":
            let was = gym.customExercises
            var added: [String] = []
            for e in exercises ?? [] {
                let d = e.definition
                guard !gym.inLibrary(d.name), !added.contains(d.name) else { continue }
                gym.addExercise(d)
                added.append(d.name)
            }
            return { gym.customExercises = was }
        case "edit_library_exercise":
            guard let e = libraryExercise, e.custom, !e.isCardio else { return {} }
            let was = gym.customExercises
            if let i = gym.customExercises.firstIndex(where: { $0.name == e.name }) { gym.customExercises[i] = edited(e) }
            return { gym.customExercises = was }
        case "delete_library_exercise":
            guard let e = libraryExercise, e.custom else { return {} }
            let was = gym.customExercises
            gym.deleteExercise(e.name)
            return { gym.customExercises = was }
        case "set_day_type":
            let store = TBDayTypeStore.shared
            let undo = Self.dayTypesSnapshot()
            let type = dayType.flatMap(TBDayType.init(text:))
            store.enabled = true
            if let a = from { store.assign(type, from: a, to: to ?? a) } else { store.assignments[dayKey] = type }
            return undo
        case "edit_day_type":
            guard let t = dayType.flatMap(TBDayType.init(text:)) else { return {} }
            let store = TBDayTypeStore.shared
            let undo = Self.dayTypesSnapshot()
            var s = store.settings(t)
            if let v = kcalChange { s.kcalChange = v }
            if let v = proteinPerKg { s.proteinPerKg = v }
            if let v = fatPercent { s.fatShare = v / 100 }
            store.setSettings(s, for: t)
            return undo
        case "set_day_type_options":
            let store = TBDayTypeStore.shared
            let undo = Self.dayTypesSnapshot()
            if let v = enabled { store.enabled = v }
            if let v = spreadCheat { store.spreadCheat = v }
            if let v = balanceWeek { store.balanceWeek = v }
            if let v = useEffort { store.useEffort = v }
            if let v = fastAlerts { store.fastAlerts = v }
            if let v = pattern {
                store.pattern = v.lowercased() == "auto" ? nil
                    : v.uppercased().map { $0 == "T" ? TBDayType.training : TBDayType.rest }
            }
            return undo
        case "set_rest_timer":
            let m = TBRestSettings.mode, n = TBRestSettings.nudge, o = TBRestSettings.notify
            if let v = restMode { TBRestSettings.mode = v }
            if let v = nudge { TBRestSettings.nudge = v }
            if let v = notify { TBRestSettings.notify = v }
            return {
                TBRestSettings.mode = m
                TBRestSettings.nudge = n
                TBRestSettings.notify = o
            }
        default:
            return {}
        }
    }

    // ── Snapshots for undo ──

    /// The calorie target settings, the goal's override, the protein goal and the reviews.
    @MainActor private static func targetsSnapshot() -> () -> Void {
        let body = TBBodyStore.shared, food = TBCalorieStore.shared
        let fromGoal = TBEnergyTarget.fromGoal, manual = TBEnergyTarget.manualDeficit
        let override = body.planOverride, protein = food.proteinGoal
        return {
            TBEnergyTarget.fromGoal = fromGoal
            TBEnergyTarget.manualDeficit = manual
            body.planOverride = override
            food.proteinGoal = protein
        }
    }

    /// Everything about day types, put back as it was.
    @MainActor private static func dayTypesSnapshot() -> () -> Void {
        let store = TBDayTypeStore.shared
        let assignments = store.assignments, pattern = store.pattern, enabled = store.enabled
        let spread = store.spreadCheat, effort = store.useEffort, alerts = store.fastAlerts, balance = store.balanceWeek
        let settings = TBDayType.allCases.map { ($0, store.settings($0)) }
        return {
            store.assignments = assignments
            store.pattern = pattern
            store.enabled = enabled
            store.spreadCheat = spread
            store.balanceWeek = balance
            store.useEffort = effort
            store.fastAlerts = alerts
            for (t, s) in settings { store.setSettings(s, for: t) }
        }
    }

    /// One day's food log and plan, put back as they were.
    @MainActor static func foodSnapshot(_ key: String) -> () -> Void {
        let food = TBCalorieStore.shared
        let was = food.logs[key], plannedWas = food.planned[key]
        return {
            food.planned[key] = plannedWas
            food.logs[key] = was
            TBNutritionSync.sync(day: key, entries: was ?? [])
        }
    }

    /// One day's workout, put back as it was.
    @MainActor static func gymDaySnapshot(_ day: Date) -> () -> Void {
        let gym = TBGymStore.shared
        let was = gym.workout(day)
        return { gym.setWorkout(was, on: day) }
    }

    /// The plans, which one is active and where it is up to, and the exercise library (plans can add to it).
    @MainActor static func gymPlansSnapshot() -> () -> Void {
        let gym = TBGymStore.shared
        let plans = gym.customPlans, active = gym.activePlanID, last = gym.planLastDay, library = gym.customExercises
        let lastKey = gym.planLastDayKey
        return {
            gym.customPlans = plans
            gym.activePlanID = active
            gym.planLastDay = last
            gym.planLastDayKey = lastKey
            gym.customExercises = library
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
    /// Deletes or clears something: the card is drawn in red.
    var destructive = false
    /// What else moves with the change, worked out by the app: a holiday's calories and sessions.
    var knockOns: [Row] = []
    /// Follow-ups the user can leave out, each with a switch, on to begin with.
    var options: [Option] = []
    var optionsTitle = "Already planned"

    struct Option: Identifiable {
        let id: String
        /// Beside the switch: "Remove Pull on Wednesday".
        let label: String
        /// The row once applied: with the switch on, and off.
        let done: Row
        let kept: Row
        /// Makes the follow-up and returns what undoes it.
        let apply: @MainActor () -> () -> Void
    }

    /// Why the change can't be made as written (nothing by that name, a built-in that can't be edited).
    /// The card shows this instead of Apply.
    var blocked: String?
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
    /// What each card showed when it was applied this session, so it still reads right afterwards (a
    /// deleted item can't be looked up again).
    @ObservationIgnored private(set) var appliedPreviews: [String: TBActionPreview] = [:]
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

    /// `leavingOut`: the follow-ups whose switch was turned off.
    func apply(_ action: TBCoachAction, key: String, leavingOut off: Set<String> = []) {
        guard status[key] != .applied else { return }
        var shown = action.preview()
        action.addKnockOns(to: &shown)
        let options = shown.options
        shown.knockOns += options.map { off.contains($0.id) ? $0.kept : $0.done }
        shown.options = []
        shown.blocked = nil
        for i in shown.rows.indices { shown.rows[i].from = nil }
        for i in shown.knockOns.indices { shown.knockOns[i].from = nil }
        appliedPreviews[key] = shown
        let undo = action.apply()
        let more = options.filter { !off.contains($0.id) }.map { $0.apply() }
        undos[key] = {
            for u in more.reversed() { u() }
            undo()
        }
        undoable.insert(key)
        set(.applied, for: key)
        Self.refreshWidget()
    }

    /// A change can move what the Calories widget shows (targets, food, day types): republish it now
    /// rather than when the app is next left. The publisher skips the reload when nothing moved.
    private static func refreshWidget() {
        Task { @MainActor in await TBCaloriesWidgetPublisher.publishNow(force: false) }
    }

    func undo(_ key: String) {
        guard let undo = undos.removeValue(forKey: key) else { return }
        undo()
        undoable.remove(key)
        appliedPreviews[key] = nil
        set(nil, for: key)
        Self.refreshWidget()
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
    /// Follow-ups switched off on this card.
    @State private var off: Set<String> = []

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
        let p = preview(action, status)
        let accent: Color = p.destructive ? .tbLossRed : .tbGold
        return VStack(alignment: .leading, spacing: 8) {
            tbCaps(p.title, accent)
            if let h = p.headline {
                Text(h).font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.tbText)
            }
            rows(p.rows, applied: status == .applied)
            if !p.knockOns.isEmpty {
                heading(status == .applied ? "This also changed" : "This also changes")
                rows(p.knockOns, applied: status == .applied)
            }
            if !p.options.isEmpty {
                heading(p.optionsTitle)
                ForEach(p.options) { o in
                    Toggle(o.label, isOn: Binding(get: { !off.contains(o.id) },
                                                  set: { on in if on { off.remove(o.id) } else { off.insert(o.id) } }))
                        .font(.system(size: 14))
                        .foregroundStyle(Color.tbText)
                        .tint(accent)
                }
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
            footer(action, preview: p, status: status, accent: accent)
                .padding(.top, 2)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.tbCard))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(status == nil && p.blocked == nil ? accent.opacity(0.6) : Color.tbStroke, lineWidth: 1))
    }

    private func preview(_ action: TBCoachAction, _ status: TBCoachActionState.Status?) -> TBActionPreview {
        if status == .applied { return state.appliedPreviews[block.key] ?? action.preview(applied: true) }
        var p = action.preview()
        action.addKnockOns(to: &p)
        return p
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.tbText).padding(.top, 4)
    }

    private func rows(_ rows: [TBActionPreview.Row], applied: Bool) -> some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(row.label).foregroundStyle(Color.tbMuted)
                Spacer(minLength: 8)
                Text(applied || row.from == nil ? row.to : "\(row.from!) → \(row.to)")
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.tbText)
                    .multilineTextAlignment(.trailing)
            }
            .font(.system(size: 14))
        }
    }

    @ViewBuilder
    private func footer(_ action: TBCoachAction, preview p: TBActionPreview, status: TBCoachActionState.Status?,
                        accent: Color) -> some View {
        switch status {
        case .applied:
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(accent)
                Text(p.destructive ? "Done" : "Applied").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.tbText)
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
                if p.blocked == nil {
                    Button(p.applyLabel) { state.apply(action, key: block.key, leavingOut: off) }
                        .buttonStyle(TBPillButtonStyle(compact: true))
                }
            }
        case nil:
            if let reason = p.blocked {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(Color.tbMuted)
                    Text(reason).font(.system(size: 13)).foregroundStyle(Color.tbMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                HStack(spacing: 8) {
                    Button(p.applyLabel) { state.apply(action, key: block.key, leavingOut: off) }
                        .buttonStyle(TBPillButtonStyle(prominent: true, compact: true, fill: accent))
                    if !p.detail.isEmpty { detailButton }
                    Spacer(minLength: 0)
                    Button("Not now") { state.dismiss(block.key) }
                        .buttonStyle(TBPillButtonStyle(compact: true))
                }
            }
        }
    }

    private var detailButton: some View {
        Button(showDetail ? "Hide" : "Preview") { withAnimation(.easeOut(duration: 0.2)) { showDetail.toggle() } }
            .buttonStyle(TBPillButtonStyle(compact: true))
    }
}
