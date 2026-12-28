import SwiftUI

// MARK: - What else a change moves

/// Coach proposes one change; this works out what follows from it, so its card can say so before Apply is
/// tapped. Every figure comes from the same code the screens use, not from Coach.
extension TBCoachAction {

    /// The days a set_day_type change covers.
    @MainActor var dayTypeKeys: [String] {
        guard let from else { return [dayKey] }
        let last = to ?? from
        var keys: [String] = []
        var d = TBDay.date(from)
        while let day = d, keys.count < 120 {
            let k = TBCalorieStore.dayFormat.string(from: day)
            guard k <= last else { break }
            keys.append(k)
            d = Calendar.current.date(byAdding: .day, value: 1, to: day)
        }
        return keys
    }

    /// Adds what follows from the change to its card. Nothing when the change can't be made.
    @MainActor
    func addKnockOns(to p: inout TBActionPreview) {
        guard p.blocked == nil else { return }
        let gym = TBGymStore.shared
        switch kind {
        case "set_day_type": addDayTypeKnockOns(to: &p)
        case "set_goal", "clear_goal": addGoalKnockOns(to: &p)
        case "save_plan":
            let days = planDays(gym: gym)
            let new = TBWorkoutPlan(id: "", title: title ?? "Coach plan", schedule: schedule ?? "\(days.count) days a week",
                                    level: "", blurb: "", days: days)
            p.knockOns.append(.init("Plan you follow", from: gym.activePlan?.title ?? "None", to: new.title))
            addPlanKnockOns(to: &p, new: new)
        case "edit_plan":
            guard var new = namedPlan, new.id == gym.activePlanID else { return }
            // An edited built-in is a new copy, followed from its first day.
            let restarts = !gym.customPlans.contains { $0.id == new.id }
            if let s = schedule { new.schedule = s }
            if days != nil { new.days = planDays(gym: gym) }
            addPlanKnockOns(to: &p, new: new, restarts: restarts, changesSchedule: schedule != nil)
        case "set_active_plan":
            let none = ["none", "no plan", "stop", ""].contains((plan ?? "").lowercased())
            addPlanKnockOns(to: &p, new: none ? nil : namedPlan)
        case "delete_plan":
            guard let old = namedPlan, old.id == gym.activePlanID else { return }
            p.knockOns.append(.init("Plan you follow", from: old.title, to: "None"))
            addPlanKnockOns(to: &p, new: nil)
        case "set_weekly_target":
            guard let sessions else { return }
            let due = TBDayTypeStore.shared.sessionTarget(in: TBDayPlanner.weekKeys(TBDay.todayKey(AppModel.shared?.repo)), base: sessions)
            if due != sessions { p.knockOns.append(.init("This week, with your holiday", to: "\(due)")) }
        default: break
        }
    }

    // ── A day's type ──

    @MainActor
    private func addDayTypeKnockOns(to p: inout TBActionPreview) {
        let store = TBDayTypeStore.shared, gym = TBGymStore.shared, food = TBCalorieStore.shared
        let type = dayType.flatMap(TBDayType.init(text:))
        let today = TBDay.todayKey(AppModel.shared?.repo)
        let keys = dayTypeKeys.filter { $0 >= today }
        guard let first = keys.first else { return }
        var after = store.assignments
        for k in dayTypeKeys { after[k] = type }

        // Food: the days changed, then the rest of their weeks when they share out the difference.
        if store.enabled, let app = AppModel.shared {
            let data = TBEnergyData(repo: app.repo, profile: app.profile, food: food, bodyStore: .shared)
            let now = data.today()
            let burn = now.source == .none ? nil : data.targetBurn(now, calibration: data.calibration())
            let was = TBDayPlanner(data: data), will = TBDayPlanner(data: data, assigned: after)
            let a = keys.compactMap { was.day($0) }, b = keys.compactMap { will.day($0) }
            Self.add("Calories a day", Self.calories(a, burn: burn), Self.calories(b, burn: burn), to: &p)
            Self.add("Protein a day", Self.protein(a), Self.protein(b), to: &p)
            let changed = Set(keys)
            let rest = Set(keys.flatMap(TBDayPlanner.weekKeys)).filter { $0 >= today && !changed.contains($0) }.sorted()
            Self.add(rest.count == 1 ? "Calories on \(tbShortDay(rest[0]))" : "Calories on the week's other days",
                     Self.calories(rest.compactMap { was.day($0) }, burn: burn),
                     Self.calories(rest.compactMap { will.day($0) }, burn: burn), to: &p)
        }

        // Gym: sessions in each week it touches, and where the plan picks up again.
        let thisWeek = TBDayPlanner.weekKeys(today)
        var seen: Set<String> = []
        for k in keys {
            let week = TBDayPlanner.weekKeys(k)
            guard let monday = week.first, seen.insert(monday).inserted else { continue }
            let label: String
            if week == thisWeek { label = "Gym sessions this week" }
            else { label = "Gym sessions, week of \(Self.shortDate(monday))" }
            Self.add(label, "\(store.sessionTarget(in: week))", "\(store.sessionTarget(in: week, assigned: after))", to: &p)
        }
        if type == .holiday, first == today, gym.workout(Date()).isEmpty, let next = gym.planDay(at: gym.nextPlanDay) {
            let back = store.holidayEnd(from: today, assigned: after)
            p.knockOns.append(.init("Next workout", to: next.name + (back.map { ", from \(Self.shortDate($0))" } ?? "")))
        }

        // What was already planned for days that now have no place for it.
        if type == .holiday || type == .rest || type == .fast {
            for k in keys {
                guard let logs = gym.workouts[k], !logs.isEmpty, !logs.contains(where: \.hasData), let day = TBDay.date(k) else { continue }
                let name = gym.shortTitle(logs) ?? "workout"
                p.options.append(Self.removal(id: "gym-\(k)", of: name, on: k, today: today) {
                    let workout = Self.gymDaySnapshot(day), plans = Self.gymPlansSnapshot()
                    gym.clearWorkout(on: day)
                    return { workout(); plans() }
                })
            }
        }
        if type == .fast {
            for k in keys where !(food.planned[k] ?? []).isEmpty {
                p.options.append(Self.removal(id: "food-\(k)", of: "planned food", on: k, today: today) {
                    let undo = Self.foodSnapshot(k)
                    food.planned[k] = nil
                    return undo
                })
            }
        }
    }

    private static func removal(id: String, of name: String, on key: String, today: String,
                                apply: @escaping @MainActor () -> () -> Void) -> TBActionPreview.Option {
        let when = key == today ? "today" : "on \(tbShortDay(key))"
        let row = "\(name.prefix(1).uppercased())\(name.dropFirst()) \(when)"
        return .init(id: id, label: "Remove \(name) \(when)", done: .init(row, to: "Removed"), kept: .init(row, to: "Kept"), apply: apply)
    }

    /// Adds a from → to row when the two differ.
    private static func add(_ label: String, _ from: String?, _ to: String?, to p: inout TBActionPreview) {
        guard let to, from != to else { return }
        p.knockOns.append(.init(label, from: from, to: to))
    }

    /// The days' average target. Nil when some have a limit and some don't, or the burn isn't known.
    @MainActor
    private static func calories(_ days: [TBPlannedDay], burn: Double?) -> String? {
        guard !days.isEmpty else { return nil }
        let open = days.filter(\.isOpen).count
        if open == days.count { return "No limit" }
        guard open == 0, let burn else { return nil }
        let targets = days.compactMap { $0.kcalTarget(burn: burn) }
        guard targets.count == days.count else { return nil }
        return tbFmt0(targets.reduce(0, +) / Double(targets.count)) + " kcal"
    }

    private static func protein(_ days: [TBPlannedDay]) -> String? {
        days.isEmpty ? nil : tbFmt0(days.reduce(0) { $0 + $1.protein } / Double(days.count)) + " g"
    }

    /// "4 Jan"
    private static func shortDate(_ key: String) -> String {
        TBDay.date(key)?.formatted(.dateTime.day().month(.abbreviated)) ?? key
    }

    // ── The body goal ──

    /// The calorie target follows the goal unless it was set by hand.
    @MainActor
    private func addGoalKnockOns(to p: inout TBActionPreview) {
        let body = TBBodyStore.shared
        let now = TBEnergyTarget.deficit
        guard TBEnergyTarget.fromGoal else {
            if kind == "set_goal" { p.knockOns.append(.init("Calorie target", to: "Stays \(Self.burnText(now)), set by hand")) }
            return
        }
        let plan = kind == "clear_goal" ? nil
            : TBGoalPlan.make(weight: body.currentWeight, fat: body.currentFat,
                              goalWeight: weight ?? body.goalWeight, goalFat: fat ?? body.goalFat)
        Self.add("Calorie target", Self.burnText(now), Self.burnText(plan?.deficit ?? TBEnergyTarget.manualDeficit), to: &p)
    }

    // ── The training plan ──

    /// Where the new plan starts, and its sessions a week against the target in use.
    @MainActor
    private func addPlanKnockOns(to p: inout TBActionPreview, new: TBWorkoutPlan?, restarts: Bool = true, changesSchedule: Bool = true) {
        let gym = TBGymStore.shared
        if restarts {
            Self.add("Next workout", gym.planDay(at: gym.nextPlanDay)?.name ?? "None", new?.days.first?.name ?? "None", to: &p)
        }
        guard changesSchedule else { return }
        let planned = TBGymStore.sessionsAWeek(new)
        let set = gym.weeklyTargetSetting
        if set == 0 {
            Self.add("Gym sessions a week", "\(gym.weeklyTarget)", "\(planned ?? 3)", to: &p)
        } else if let planned, planned != set {
            p.optionsTitle = "Your session target"
            p.options.append(.init(id: "sessions", label: "Aim for its \(planned) sessions a week, not the \(set) you set",
                                   done: .init("Gym sessions a week", to: "\(planned)"),
                                   kept: .init("Gym sessions a week", to: "\(set), set by you")) {
                gym.weeklyTargetSetting = 0
                return { gym.weeklyTargetSetting = set }
            })
        }
    }
}
