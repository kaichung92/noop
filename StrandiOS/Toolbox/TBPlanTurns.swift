import Foundation

// Which day of the plan is next: the one that hasn't been done for the longest. Worked out from the workouts
// themselves, so doing the days out of order never drops one, and taking a workout off again puts its day back.

/// What the gym log alone can't say about the active plan: the days skipped, and which one a workout was
/// started as. Days are kept by name, so editing the plan doesn't mix them up.
struct TBPlanTurns: Codable, Equatable {
    struct Skip: Codable, Equatable {
        var day: String
        /// The date it was skipped on.
        var on: String
        /// Skipped with a workout already on that date, so it counts as later than that workout.
        var after = false
    }

    /// The date the plan was picked. Workouts before it, and on it unless started from the plan, don't count.
    var since: String? = nil
    var skips: [Skip] = []
    /// The plan day started on each date.
    var picks: [String: String] = [:]
}

extension TBGymStore {

    /// When a plan day last had its turn.
    enum PlanTurn: Equatable {
        case done(String)
        case skipped(String)
    }

    /// How far back a workout still counts. A day not done since is as good as new.
    private static let turnDays = 60

    /// The day of the active plan to do next: the one not done (or skipped) for the longest, days never done
    /// first. Ties follow the plan's order. Today's workout counts as soon as it is on the log.
    var nextPlanDay: Int {
        let turns = orderedTurns()
        return turns.indices.min { (turns[$0]?.order ?? "", $0) < (turns[$1]?.order ?? "", $1) } ?? 0
    }

    /// Each plan day's last turn, in the plan's order; nil for one not done yet.
    var lastPlanTurns: [PlanTurn?] { orderedTurns().map { $0?.turn } }

    private struct Turn {
        var turn: PlanTurn
        /// Its place in time: the date, then on one date a skip before the workout, unless it was made after it.
        var order: String
    }

    private func orderedTurns() -> [Turn?] {
        guard let plan = activePlan else { return [] }
        var out = [Turn?](repeating: nil, count: plan.days.count)
        func take(_ days: [Int], _ turn: PlanTurn, order: String) {
            // A plan can hold the same day twice: the workout was whichever was due longer.
            guard let i = days.min(by: { (out[$0]?.order ?? "", $0) < (out[$1]?.order ?? "", $1) }) else { return }
            out[i] = Turn(turn: turn, order: order)
        }

        let today = Self.key(Date())
        let from = Calendar.current.date(byAdding: .day, value: -Self.turnDays, to: Date()).map(Self.key) ?? ""
        var events: [(order: String, days: [Int], turn: PlanTurn)] = []
        for (key, logs) in workouts where key >= from && key <= today {
            guard !logs.isEmpty, key == today || logs.contains(where: \.hasData) else { continue }
            if let since = planTurns.since, key < since || (key == since && planTurns.picks[key] == nil) { continue }
            let days = planDays(done: key == today && !logs.contains(where: \.hasData) ? logs : logs.filter(\.hasData), on: key)
            if !days.isEmpty { events.append((key + "1", days, .done(key))) }
        }
        for (n, skip) in planTurns.skips.enumerated() where skip.on >= from {
            let days = plan.days.indices.filter { plan.days[$0].name == skip.day }
            events.append((skip.on + (skip.after ? "2" : "0") + String(format: "%04d", n), days, .skipped(skip.on)))
        }
        for e in events.sorted(by: { $0.order < $1.order }) { take(e.days, e.turn, order: e.order) }
        return out
    }

    /// The plan days the workout on `key` could have been: the ones its exercises match best, narrowed to the
    /// one it was started as; that one too when half its exercises weren't done.
    private func planDays(done logs: [TBExerciseLog], on key: String) -> [Int] {
        let best = planDays(covering: Set(logs.map(\.name)))
        guard let name = planTurns.picks[key], let days = activePlan?.days else { return best }
        let picked = days.indices.filter { days[$0].name == name }
        let both = best.filter(picked.contains)
        return !both.isEmpty ? both : !best.isEmpty ? best : picked
    }

    /// The plan days with the largest share of their exercises in `names`, when that is at least half: more
    /// than one only when a plan repeats a day.
    func planDays(covering names: Set<String>) -> [Int] {
        guard let plan = activePlan, !names.isEmpty else { return [] }
        let shares = plan.days.map { d in
            d.items.isEmpty ? 0 : Double(d.items.filter { names.contains($0.name) }.count) / Double(d.items.count)
        }
        guard let best = shares.max(), best >= 0.5 else { return [] }
        return shares.indices.filter { shares[$0] == best }
    }

    /// Moves the plan past its next day without training it.
    func skipPlanDay() {
        guard let day = planDay(at: nextPlanDay) else { return }
        let today = Self.key(Date())
        // Only each day's last skip matters.
        planTurns.skips.removeAll { $0.day == day.name && $0.on < today }
        planTurns.skips.append(.init(day: day.name, on: today, after: !workout(Date()).isEmpty))
    }

    /// Takes the workout off `day`. Its plan day is next again, when it was before.
    func clearWorkout(on day: Date) {
        planTurns.picks[Self.key(day)] = nil
        setWorkout([], on: day)
    }

    func startPlan(_ plan: TBWorkoutPlan?) {
        activePlanID = plan?.id
        planTurns = TBPlanTurns(since: Self.key(Date()))
    }

    /// Puts a plan day on `day`'s workout, with its targets. What was logged already stays; the exercises
    /// nothing was logged for make way, so changing from Push to Pull doesn't leave both. `advance` is false
    /// for a workout planned ahead, which isn't started yet.
    func startPlanDay(_ index: Int, on day: Date, advance: Bool = true) {
        guard let plan = activePlan, plan.days.indices.contains(index) else { return }
        var logs = workout(day).filter(\.hasData)
        for item in plan.days[index].items {
            if let i = logs.firstIndex(where: { $0.name == item.name }) { logs[i].target = item.target }
            else { logs.append(TBExerciseLog(name: item.name, target: item.target)) }
        }
        put(logs, on: day)
        planTurns.picks[Self.key(day)] = advance ? plan.days[index].name : nil
    }

    /// Takes the exercises with nothing logged off `day`'s workout, to carry on without the plan.
    func dropPlanned(on day: Date) {
        planTurns.picks[Self.key(day)] = nil
        put(workout(day).filter(\.hasData), on: day)
    }

    private func put(_ logs: [TBExerciseLog], on day: Date) {
        let key = Self.key(day)
        // An exercise moved past, then swapped out, is still to do if it comes back.
        let moved = TBGymFinished.get(key)
        if !moved.isEmpty { TBGymFinished.set(moved.intersection(logs.filter(\.hasData).map(\.name)), key) }
        setWorkout(logs, on: day)
    }

    // ── What a picker says about each day ──

    /// "today", "yesterday", "6 days ago", "skipped" or "not yet".
    func planDayNote(_ index: Int, now: Date = Date()) -> String {
        let turns = lastPlanTurns
        guard turns.indices.contains(index), let turn = turns[index] else { return "not yet" }
        switch turn {
        case .skipped: return "skipped"
        case .done(let key): return Self.agoText(key, now: now)
        }
    }

    static func agoText(_ key: String, now: Date = Date()) -> String {
        guard let date = dayFormat.date(from: key) else { return "" }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day ?? 0
        return days <= 0 ? "today" : days == 1 ? "yesterday" : "\(days) days ago"
    }

    /// The turns behind a file saved when the plan only knew its last day: a day moved past without a workout
    /// was skipped; the plan was picked on `key` when none had been done.
    func turns(from last: Int, on key: String?) -> TBPlanTurns {
        guard let key else { return TBPlanTurns() }
        guard let day = planDay(at: last) else { return TBPlanTurns(since: key) }
        var t = TBPlanTurns()
        if let logs = workouts[key], !logs.isEmpty { t.picks[key] = day.name } else { t.skips = [.init(day: day.name, on: key)] }
        return t
    }
}
