import Foundation
import Observation

// MARK: - Plan

/// What a body goal asks for, from where you are now.
enum TBGoalPhase: String {
    case cut, recomp, gain, maintain

    var title: String {
        switch self {
        case .cut: return "Cut"
        case .recomp: return "Recomposition"
        case .gain: return "Lean gain"
        case .maintain: return "Maintain"
        }
    }

    var blurb: String {
        switch self {
        case .cut: return "Lose fat steadily, keep the muscle"
        case .recomp: return "Lose fat and build muscle at about the same weight"
        case .gain: return "Build muscle with a small surplus"
        case .maintain: return "Hold where you are"
        }
    }
}

/// The daily calorie and protein targets that work toward a weight and body fat goal.
///
/// The phase follows from the gap: a weight change of 1 kg or more is a cut or a lean gain, and a fat
/// change at about the same weight is a recomposition. Rates are the usual evidence-based ones: a cut
/// loses 0.5–0.75% of body weight a week (slower when already lean), a lean gain adds 0.25% a week, and a
/// recomposition runs a small deficit while lean mass grows at roughly 0.1 kg a week, which is what sets
/// its timeline. Protein is 2.2 g per kg of lean mass (2.0 g per kg of body weight without a body fat
/// reading).
struct TBGoalPlan: Equatable {
    let phase: TBGoalPhase
    let weightNow: Double
    let fatNow: Double?
    let weightGoal: Double
    let fatGoal: Double?
    /// Goal minus now, kg. Nil without both body fat readings.
    let fatMassChange: Double?
    let leanMassChange: Double?
    /// kcal/day under the burn (negative = surplus).
    let deficit: Double
    /// g/day.
    let protein: Double
    /// Expected weight change, kg/week (signed).
    let weeklyRate: Double
    let etaWeeks: Double?

    static let recompDeficit = 250.0
    static let leanGainPerWeek = 0.1

    static func make(weight: Double?, fat: Double?, goalWeight: Double?, goalFat: Double?) -> TBGoalPlan? {
        guard let weight, weight > 20, goalWeight != nil || goalFat != nil else { return nil }
        let leanNow = fat.map { weight * (1 - $0 / 100) }
        let weightGoal: Double
        if let goalWeight { weightGoal = goalWeight }
        else if let goalFat, let leanNow { weightGoal = TBBodyStore.weightAtFat(lean: leanNow, fatPercent: goalFat) }
        else { return nil }

        let fatMassChange: Double? = goalFat.flatMap { gf in fat.map { weightGoal * gf / 100 - weight * $0 / 100 } }
        let leanGoal: Double? = goalFat.map { weightGoal * (1 - $0 / 100) }
        let leanMassChange: Double? = leanGoal.flatMap { lg in leanNow.map { lg - $0 } }
        let dw = weightGoal - weight

        let phase: TBGoalPhase
        if dw <= -1 { phase = .cut }
        else if dw >= 1 { phase = .gain }
        else if (fatMassChange ?? 0) <= -0.5 || (leanMassChange ?? 0) >= 0.5 { phase = .recomp }
        else { phase = .maintain }

        var deficit = 0.0, rate = 0.0
        var eta: Double? = nil
        switch phase {
        case .cut:
            let pct = fat.map { $0 > 20 ? 0.75 : ($0 > 12 ? 0.6 : 0.5) } ?? 0.5
            rate = -weight * pct / 100
            deficit = min(1_000, -rate * TBEnergyMath.kcalPerKg / 7)
            eta = abs(dw / rate)
        case .gain:
            rate = weight * 0.25 / 100
            deficit = -rate * TBEnergyMath.kcalPerKg / 7
            eta = dw / rate
        case .recomp:
            deficit = recompDeficit
            let fatWeeks = fatMassChange.map { abs(min($0, 0)) / (deficit * 7 / TBEnergyMath.kcalPerKg) } ?? 0
            let leanWeeks = leanMassChange.map { max($0, 0) / leanGainPerWeek } ?? 0
            eta = max(fatWeeks, leanWeeks)
            rate = eta.map { $0 > 0 ? dw / $0 : 0 } ?? 0
        case .maintain:
            break
        }

        let lean = max(leanNow ?? 0, leanGoal ?? 0)
        let protein = lean > 0 ? 2.2 * lean : 2.0 * weight

        return TBGoalPlan(phase: phase, weightNow: weight, fatNow: fat, weightGoal: weightGoal, fatGoal: goalFat,
                          fatMassChange: fatMassChange, leanMassChange: leanMassChange,
                          deficit: (deficit / 25).rounded() * 25, protein: (protein / 5).rounded() * 5,
                          weeklyRate: rate, etaWeeks: eta)
    }
}

/// How a calorie target is put to an AI: the sign spelled out, since "-200 kcal under burn" reads as a
/// deficit to a model when it is a 200 kcal surplus.
func tbCalorieTargetText(_ d: Double) -> String {
    if d > 0 { return "a \(tbFmt0(d)) kcal/day deficit (eat \(tbFmt0(d)) below burn)" }
    if d < 0 { return "a \(tbFmt0(-d)) kcal/day surplus (eat \(tbFmt0(-d)) above burn)" }
    return "maintenance (eat at burn)"
}

/// "250 under burn", "200 over burn", "At burn".
func tbDeficitText(_ d: Double) -> String {
    if abs(d) < 1 { return "At burn" }
    return d > 0 ? "\(tbFmt0(d)) under burn" : "\(tbFmt0(-d)) over burn"
}

/// "~6 wk", "~8 mo".
func tbEtaText(_ weeks: Double) -> String {
    weeks < 10 ? "~\(max(1, Int(weeks.rounded()))) wk" : "~\(Int((weeks / 4.345).rounded())) mo"
}

// MARK: - Weekly review

/// One weekly AI review of progress toward the body goal.
struct TBGoalReview: Codable, Hashable, Identifiable {
    var date: String
    var verdict: String
    var summary: String
    var actions: [String]
    /// Recommended kcal/day under burn and protein g/day.
    var deficit: Double?
    var protein: Double?
    var etaWeeks: Double?
    var applied: Bool?

    var id: String { date }

    var verdictTitle: String {
        switch verdict {
        case "on_track": return "On track"
        case "too_fast": return "Too fast"
        case "too_slow": return "Too slow"
        case "stalled": return "Stalled"
        case "off_track": return "Off track"
        default: return "Not enough data"
        }
    }
}

/// Runs the weekly review: sends the goal, weigh-ins, food, NOOP's burn and gym sessions of the last four
/// weeks to Claude and stores what comes back. Applying a review is left to the user.
@MainActor @Observable
final class TBGoalReviewer {
    static let shared = TBGoalReviewer()

    var running = false
    var error: String?

    static let intervalDays = 7
    static let minWeighIns = 3
    private static let window = 28

    /// Days until the next automatic review, 0 when it's due.
    func daysUntilDue(_ body: TBBodyStore, today: String) -> Int {
        guard let last = body.reviews.last?.date else { return 0 }
        return max(0, Self.intervalDays - (TBBodyStore.dayNumber(today) - TBBodyStore.dayNumber(last)))
    }

    /// Weigh-ins in the review window.
    func weighIns(_ body: TBBodyStore, today: String) -> Int {
        let t = TBBodyStore.dayNumber(today)
        return body.entries.filter { (t - Self.window...t).contains(TBBodyStore.dayNumber($0.date)) }.count
    }

    /// Starts a review when one is due and there's enough to go on. Survives leaving the screen.
    func runIfDue() {
        let body = TBBodyStore.shared
        let today = TBDay.todayKey()
        guard !running, body.plan != nil, TBAPIKeyStore.effectiveKey != nil,
              daysUntilDue(body, today: today) == 0, weighIns(body, today: today) >= Self.minWeighIns else { return }
        Task { await run() }
    }

    func run() async {
        guard !running else { return }
        let body = TBBodyStore.shared
        guard let key = TBAPIKeyStore.effectiveKey else {
            error = "Add an Anthropic API key in Calories → AI settings."
            return
        }
        guard let app = AppModel.shared, let plan = body.plan else {
            error = "Set a body goal and log a weigh-in first."
            return
        }
        running = true
        error = nil
        defer { running = false }

        let data = TBEnergyData(repo: app.repo, profile: app.profile, food: TBCalorieStore.shared, bodyStore: body)
        let today = data.todayKey()
        let prompt = Self.prompt(data: data, plan: plan, today: today)
        do {
            let o = try await TBAnthropic.call(apiKey: key, model: TBAISettings.model, system: Self.system,
                                               tool: Self.toolName,
                                               toolDescription: "Record the weekly progress review and recommended targets.",
                                               schema: Self.schema,
                                               content: [["type": "text", "text": prompt]],
                                               requiredKey: "verdict", maxTokens: 2048, what: "a review",
                                               refusal: "Claude couldn't review this week. Try again later.")
            let review = Self.parse(o, date: today)
            body.reviews = Array((body.reviews.filter { $0.date != today } + [review]).suffix(26))
        } catch is CancellationError {
        } catch {
            self.error = (error as? TBEstimateError)?.message ?? error.localizedDescription
        }
    }

    /// Uses a review's targets: the calorie target follows the body goal with the review's deficit, and the
    /// protein goal is set to the review's.
    func apply(_ review: TBGoalReview) {
        let body = TBBodyStore.shared
        if let d = review.deficit { body.planOverride = d }
        if let p = review.protein, p > 0 { TBCalorieStore.shared.proteinGoal = p }
        TBEnergyTarget.fromGoal = true
        body.reviews = body.reviews.map { r in
            var r = r
            r.applied = r.date == review.date ? true : r.applied
            return r
        }
    }

    // MARK: Request

    private static let toolName = "record_review"

    private static let system = """
    You review a person's progress toward a body-composition goal once a week and adjust their daily \
    calorie and protein targets. The data comes from a smart scale (weight, and body fat by bioimpedance), \
    a food log they keep in an app, and daily calorie burn estimated by their WHOOP strap.

    How to judge it:
    - Judge trends, not single readings. Daily weight moves 1–2 kg with water, salt and food. Scale body fat \
    is noisy (2–3 points day to day) and only means something as a multi-week trend.
    - A day with no food logged is missing data, not a fast. A day with implausibly low intake was probably \
    logged partly.
    - The calorie target is kcal per day under the strap's burn (negative means a surplus). The strap's burn \
    can be off by 10–20%; when intake, burn and the weight trend disagree, trust the weight trend.
    - Typical rates: a cut loses 0.5–1% of body weight a week; a trained lifter gains about 0.1–0.25 kg of \
    lean mass a week; a recomposition keeps weight roughly flat while body fat drifts down, and needs \
    progressive lifting and enough protein.
    - Protein: 1.6–2.4 g per kg of lean mass, toward the top end in a deficit.
    - Recommend a deficit between -400 and 1000, and change it by no more than 150 kcal from the current \
    target in one review unless the data is clearly far off. Keep the targets as they are when they're working.
    - With too little data to judge, use the verdict not_enough_data, keep the current targets, and say what \
    to log.
    - When day types are on, the target you recommend is the BASE that each day type moves. Judge each \
    week against its total (the week's average), not day by day: cheat, load and holiday days and fasts are \
    planned, so a cheat day over its base target is not going off plan, and a holiday week is not a stall.

    Write plainly and specifically, using their numbers. No greetings, no medical advice, no disclaimers. \
    The summary is two or three sentences. Each action is one short sentence about this coming week, at most \
    three. Answer by calling the record_review tool.
    """

    private static var schema: [String: Any] {
        [
            "type": "object",
            "properties": [
                "verdict": ["type": "string",
                            "enum": ["on_track", "too_fast", "too_slow", "stalled", "off_track", "not_enough_data"]],
                "summary": ["type": "string", "description": "Two or three sentences on how the last weeks went."],
                "actions": ["type": "array", "items": ["type": "string"], "maxItems": 3,
                            "description": "Up to three concrete things to do this week."],
                "deficit_kcal": ["type": "number",
                                 "description": "Recommended kcal per day under the strap's burn; negative for a surplus."],
                "protein_g": ["type": "number", "description": "Recommended protein, grams per day."],
                "eta_weeks": ["type": "number", "description": "Weeks to reach the goal at the recommended targets."],
            ] as [String: Any],
            "required": ["verdict", "summary", "actions", "deficit_kcal", "protein_g"],
        ]
    }

    private static func f1(_ v: Double) -> String { String(format: "%.1f", v) }

    /// Day types, when on: what each type does, this week day by day with its targets, the last weeks
    /// as letters, and this week's average. Shared by the weekly review and Coach.
    static func dayTypeLines(data: TBEnergyData, today: String, window: Int) -> [String] {
        let store = TBDayTypeStore.shared
        guard store.enabled else { return ["Day types: off (the same targets every day)."] }
        let planner = TBDayPlanner(data: data)
        var lines = ["", "Day types are on. The base target above is moved per day by the day's type "
            + "(letters: T training, R rest, L load, C cheat, F fast, H holiday):"]
        for t in TBDayType.allCases {
            let s = store.settings(t)
            var d = "- \(t.letter) \(t.title): "
            switch t {
            case .training, .rest: d += "base \(tbSigned(s.kcalChange)) kcal, "
            case .load, .holiday: d += "maintenance \(tbSigned(s.kcalChange)) kcal, "
            case .cheat: d += "no calorie limit, "
            case .fast: d += "0 kcal"
            }
            if t != .fast { d += "protein \(String(format: "%.1f", s.proteinPerKg)) g/kg lean (\(tbFmt0(planner.protein(t))) g)" }
            if t != .fast && t != .cheat { d += ", fat \(Int((s.fatShare * 100).rounded()))% of calories, carbs the rest" }
            lines.append(d)
        }
        lines.append("Options: cheat days \(store.spreadCheat ? "are paid back over the rest of their week" : "are not paid back"); "
            + "high WHOOP effort \(store.useEffort ? "counts" : "doesn't count") as training; usual week "
            + store.weekPattern.map(\.letter).joined() + " (Mon–Sun, \(store.pattern == nil ? "from the gym log" : "set by hand")).")
        let cal = data.calibration()
        lines.append("This week (date, type, set by hand or auto, calorie target, protein / carbs / fat g):")
        for k in TBDayPlanner.weekKeys(today) {
            guard let p = planner.day(k) else { continue }
            var l = "- \(k) \(weekday(k)) \(p.type.letter)\(p.auto ? " auto" : "")"
            let e = TBDay.date(k).map { data.energy(on: $0) }
            let burn = e.flatMap { $0.source == .none && !$0.isToday ? nil : data.targetBurn($0, calibration: cal) }
            if p.isOpen { l += ": no limit" }
            else if let kcal = p.isFast ? 0 : burn.flatMap({ p.kcalTarget(burn: $0) }) {
                let m = p.macros(kcal: kcal)
                l += ": \(tbFmt0(kcal)) kcal, P \(tbFmt0(p.protein))" + (m.map { " C \(tbFmt0($0.carbs)) F \(tbFmt0($0.fat))" } ?? "")
            } else if let d = p.deficit { l += ": \(tbCalorieTargetText(d)), P \(tbFmt0(p.protein))" }
            if p.cheatPayback >= 1 { l += " (includes \(tbFmt0(p.cheatPayback)) kcal paying back a cheat day)" }
            if k == today { l += " ← today" }
            lines.append(l)
        }
        if let avg = planner.weekAverageDeficit(today) { lines.append("This week's average: \(tbCalorieTargetText(avg)).") }
        // Earlier weeks as letters, oldest first, so the review can see the pattern.
        if let end = TBDay.date(today) {
            let keys = (1...window).reversed().compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: end) }
                .map { TBCalorieStore.dayFormat.string(from: $0) }
            if let first = keys.first {
                lines.append("Day types for the \(window) days before today, from \(first): "
                    + keys.map { store.type(on: $0, today: today).type.letter }.joined())
            }
        }
        lines.append("Fasting: \(TBFasting.hours().map { "last logged food \(TBFasting.hoursText($0)) ago" } ?? "no timed food log yet").")
        return lines
    }

    private static func weekday(_ key: String) -> String {
        TBDay.date(key).map { $0.formatted(.dateTime.weekday(.abbreviated)) } ?? ""
    }

    static func prompt(data: TBEnergyData, plan: TBGoalPlan, today: String) -> String {
        var lines = dataLines(data: data, plan: plan, today: today)
        if let last = data.bodyStore.reviews.last {
            lines.append("")
            lines.append("Your previous review (\(last.date)): \(last.verdictTitle). \(last.summary) "
                         + "Recommended \(last.deficit.map { tbFmt0($0) } ?? "-") kcal/day under burn, "
                         + "\(last.protein.map { tbFmt0($0) } ?? "-") g protein; "
                         + (last.applied == true ? "they applied it." : "they didn't apply it."))
        }
        return lines.joined(separator: "\n")
    }

    /// The goal, targets, today so far, and the last four weeks of weigh-ins, food, burn and gym sessions,
    /// one fact per line. Shared by the weekly review and Coach's context.
    static func dataLines(data: TBEnergyData, plan: TBGoalPlan?, today: String) -> [String] {
        let body = data.bodyStore
        let food = data.food
        var lines: [String] = []
        lines.append("Today is \(weekday(today)) \(today).")

        // Goal and where they are.
        if let plan {
            var goal = "Goal: \(f1(plan.weightGoal)) kg"
            if let gf = plan.fatGoal {
                let fm = plan.weightGoal * gf / 100
                goal += " at \(f1(gf))% body fat (fat mass \(f1(fm)) kg, lean mass \(f1(plan.weightGoal - fm)) kg)"
            }
            lines.append(goal)
        } else {
            lines.append("Goal: none set.")
        }
        if let since = body.goalSince, body.goalWeight != nil || body.goalFat != nil {
            let start = body.averages(on: since)
            var then = "Goal set on \(since)"
            if let w = start.weight { then += ", when they were \(f1(w)) kg" + (start.fat.map { " at \(f1($0))% body fat" } ?? "") }
            lines.append(then)
        }
        if let w = body.currentWeight {
            var now = "Now (7-day averages): \(f1(w)) kg"
            if let f = body.currentFat {
                let fm = w * f / 100
                now += ", \(f1(f))% body fat (fat mass \(f1(fm)) kg, lean mass \(f1(w - fm)) kg)"
            }
            lines.append(now)
        }
        if let t = TBBodyStore.trendPerWeek(body.entries) {
            lines.append("Weight trend over the last 4 weeks: \(String(format: "%+.2f", t)) kg/week")
        }
        if let plan {
            lines.append("Starting plan: \(plan.phase.title), \(tbCalorieTargetText(plan.deficit)), protein \(tbFmt0(plan.protein)) g/day"
                         + (plan.etaWeeks.map { ", about \(Int($0.rounded())) weeks" } ?? ""))
        }
        lines.append("Targets in use now: \(tbCalorieTargetText(TBEnergyTarget.deficit)) (\(TBEnergyTarget.isFromGoal ? "from the body goal" : "set by hand")), protein \(tbFmt0(food.proteinGoal)) g/day, sugar under \(tbFmt0(food.sugarLimit)) g/day")
        lines += dayTypeLines(data: data, today: today, window: window)

        let cal = data.calibration()
        if cal.isActive, let observed = cal.observedBurn {
            lines.append("Burn implied by intake and the weight trend: \(tbFmt0(observed)) kcal/day vs the strap's \(tbFmt0(cal.strapBurn)); the app already scales the strap's burn by \(String(format: "%+.0f%%", (cal.factor - 1) * 100)).")
        }

        // Today so far.
        let now = data.today()
        let todayLog = food.logs[today] ?? []
        let todayProtein = todayLog.reduce(0) { $0 + ($1.protein ?? 0) }
        var todayLine = "Today so far: \(tbFmt0(now.inKcal ?? 0)) kcal eaten, \(tbFmt0(todayProtein)) g protein"
        if now.source != .none {
            todayLine += ", \(tbFmt0(now.outKcal)) kcal burned so far"
            let burn = data.targetBurn(now, calibration: cal)
            // NOOP's day ends at sleep, so today's burn is what's burned so far plus rest until bedtime.
            if let app = AppModel.shared {
                todayLine += ", about \(tbFmt0(burn)) kcal expected by bedtime (usual bedtime "
                    + "\(TBBurnForecast.bedtimeText(app.repo.sleeps)); tonight's sleep counts toward tomorrow)"
            }
            let planned = TBDayPlanner(data: data).day(now.day)
            if planned?.isOpen == true {
                todayLine += ", today is a cheat day with no limit"
            } else {
                let left = (planned?.kcalTarget(burn: burn) ?? (burn - TBEnergyTarget.deficit)) - (now.inKcal ?? 0)
                todayLine += left >= 0 ? ", about \(tbFmt0(left)) kcal left today" : ", \(tbFmt0(-left)) kcal over today's target"
            }
        }
        lines.append(todayLine)
        if !todayLog.isEmpty {
            lines.append("Logged today: " + todayLog.map { e in
                "\(e.name) (\(tbFmt0(e.kcal)) kcal\(e.protein.map { ", \(tbFmt0($0)) g protein" } ?? ""))"
            }.joined(separator: "; "))
        }

        // Weigh-ins.
        let t = TBBodyStore.dayNumber(today)
        let weighIns = body.entries.filter { (t - window...t).contains(TBBodyStore.dayNumber($0.date)) }
        lines.append("")
        lines.append("Weigh-ins, last \(window) days (date, kg, body fat %):")
        for e in weighIns {
            lines.append("\(e.date), \(f1(e.weight)), \(e.fat.map(f1) ?? "-")")
        }
        if weighIns.isEmpty { lines.append("none") }

        // Food and burn.
        lines.append("")
        lines.append("Food and burn per day, last \(window) days (date, kcal eaten, protein g, carbs g, fat g, sugar g, kcal burned per the strap; - = not logged):")
        for d in data.days(window + 1).filter({ !$0.isToday }) {
            let logged = food.logs[d.day] ?? []
            func grams(_ k: (TBLogEntry) -> Double?) -> String { logged.isEmpty ? "-" : tbFmt0(logged.reduce(0) { $0 + (k($1) ?? 0) }) }
            let eaten = d.inKcal.map { tbFmt0($0) } ?? "-"
            let out = d.source == .none ? "-" : tbFmt0(d.outKcal)
            lines.append("\(weekday(d.day)) \(d.day), \(eaten), \(grams { $0.protein }), \(grams { $0.carbs }), \(grams { $0.fat }), \(grams { $0.sugar }), \(out)")
        }
        // What was eaten, item by item, on the last few days.
        let itemDays = (1...3).compactMap { back -> String? in
            TBDay.date(today).flatMap { Calendar.current.date(byAdding: .day, value: -back, to: $0) }
                .map { TBCalorieStore.dayFormat.string(from: $0) }
        }
        let itemLines = itemDays.compactMap { day -> String? in
            guard let logged = food.logs[day], !logged.isEmpty else { return nil }
            return "\(weekday(day)) \(day): " + logged.map { e in
                "\(e.mealOrDefault.title.lowercased()) \(e.name) (\(tbFmt0(e.kcal)) kcal\(e.protein.map { ", \(tbFmt0($0)) g protein" } ?? ""))"
            }.joined(separator: "; ")
        }
        if !itemLines.isEmpty {
            lines.append("")
            lines.append("Foods logged, last 3 days:")
            lines += itemLines
        }

        // Gym.
        lines.append("")
        lines.append("Gym sessions, last \(window) days (exercise, sets, top set):")
        let gym = TBGymStore.shared.workouts
            .filter { (t - window...t).contains(TBBodyStore.dayNumber($0.key)) && !$0.value.isEmpty }
            .sorted { $0.key < $1.key }
        for (day, logs) in gym {
            let lifts = logs.filter { !$0.sets.isEmpty }
            let sets = lifts.reduce(0) { $0 + $1.sets.count }
            let cardio = logs.reduce(0.0) { $0 + $1.cardio.reduce(0) { $0 + $1.minutes } }
            let hr = TBGymHRStore.shared.sessions[day].flatMap { h in h.avg.map { ", heart rate avg \($0) max \(h.max)" } } ?? ""
            var s = "\(weekday(day)) \(day)" + (TBSessionTimer.elapsed(day).flatMap { $0 >= 60 ? " (\(Int($0 / 60)) min session\(hr))" : nil } ?? "") + ": "
            if !lifts.isEmpty {
                s += lifts.map { l -> String in
                    let top = l.sets.max { ($0.weight, $0.reps) < ($1.weight, $1.reps) }
                    return "\(l.name) \(l.sets.count)×" + (top.map { " (top \(tbNum($0.weight)) kg × \($0.reps))" } ?? "")
                }.joined(separator: ", ") + " — \(sets) sets"
            }
            if cardio > 0 { s += (lifts.isEmpty ? "" : "; ") + "\(tbFmt0(cardio)) min cardio" }
            lines.append(s)
        }
        if gym.isEmpty { lines.append("none logged") }

        let store = TBGymStore.shared
        if let plan = store.activePlan, !plan.days.isEmpty {
            let next = plan.days[store.nextPlanDay]
            lines.append("Workout plan: \(plan.title) (\(plan.schedule)); next day: \(next.name) — "
                         + next.items.map { "\($0.name) \($0.target)" }.joined(separator: ", "))
        } else {
            lines.append("Workout plan: none")
        }
        var weekCal = Calendar(identifier: .gregorian)
        weekCal.firstWeekday = 2
        if let weekStart = weekCal.dateInterval(of: .weekOfYear, for: TBDay.date(today) ?? Date())?.start {
            let startKey = TBGymStore.key(weekStart)
            let sessions = store.workouts.filter { $0.key >= startKey && $0.key <= today && $0.value.contains(where: \.hasData) }.count
            let week = TBDayPlanner.weekKeys(today), types = TBDayTypeStore.shared
            let off = week.filter(types.isHoliday).count
            lines.append("Sessions this week (from Monday): \(sessions) of a \(store.weeklyTarget)-a-week target"
                         + (off > 0 ? "; \(off) of its days are holiday, so only \(types.sessionTarget(in: week)) are due" : ""))
        }

        // All-time bests for the lifts trained most recently.
        let bests = store.trainedExercises.filter { !store.exercise($0).isCardio }.prefix(10).compactMap { name -> String? in
            let sessions = store.history(name)
            guard let best = sessions.max(by: { $0.bestE1rm < $1.bestE1rm }),
                  let set = best.sets.max(by: { $0.e1rm < $1.e1rm }) else { return nil }
            return "\(name): \(tbNum(set.weight)) kg × \(set.reps) on \(best.date) (≈ \(Int(set.e1rm.rounded())) kg 1-rep max), \(sessions.count) sessions"
        }
        if !bests.isEmpty {
            lines.append("")
            lines.append("Best sets, all time (most recently trained lifts):")
            lines += bests
        }
        return lines
    }

    static func parse(_ o: [String: Any], date: String) -> TBGoalReview {
        let actions = (o["actions"] as? [Any] ?? []).compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let deficit = TBAnthropic.number(o["deficit_kcal"]).map { min(1_000, max(-400, ($0 / 25).rounded() * 25)) }
        let protein = TBAnthropic.number(o["protein_g"]).flatMap { $0 > 0 ? ($0 / 5).rounded() * 5 : nil }
        return TBGoalReview(date: date, verdict: o["verdict"] as? String ?? "not_enough_data",
                            summary: (o["summary"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                            actions: Array(actions.prefix(3)), deficit: deficit, protein: protein,
                            etaWeeks: TBAnthropic.number(o["eta_weeks"]), applied: false)
    }
}
