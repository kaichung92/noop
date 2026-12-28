import Foundation

/// Toolbox (fork): gives Coach the body goal, weigh-ins, food log and gym sessions, so questions about
/// them get real numbers. Added to Coach's data context through `CoachContextExtras`, under the same
/// data consent as NOOP's own metrics.
@MainActor
enum TBCoachHook {
    static func register() {
        CoachContextExtras.block = { block() }
        // About 28 days of food and weigh-ins, three days of items, usual foods, My Foods,
        // recent workouts set by set, plans, the exercise library, the rest timer and best lifts.
        CoachContextExtras.estimatedTokens = { 5_000 }
        CoachContextExtras.suggestions = { suggestions() }
        TBCoachActions.register()
    }

    /// Questions built from the user's own numbers right now, most pressing first: what's left to eat
    /// today, a weekly review that flagged a problem, protein running short, a weight move against the
    /// goal, the week's sessions against the target, a fresh PR or a stalled lift, and today's training.
    /// Each carries the figure that prompted it, so a tap asks about the actual situation.
    static func suggestions() -> [String] {
        guard let app = AppModel.shared else { return [] }
        let body = TBBodyStore.shared, food = TBCalorieStore.shared, gym = TBGymStore.shared
        let data = TBEnergyData(repo: app.repo, profile: app.profile, food: food, bodyStore: body)
        let today = data.todayKey()
        let hour = Calendar.current.component(.hour, from: Date())
        var ranked: [(score: Int, text: String)] = []
        func add(_ score: Int, _ text: String) { ranked.append((score, text)) }

        // Food today: what's left, or how far over.
        let day = data.today()
        let eaten = day.inKcal ?? 0
        let protein = (food.logs[today] ?? []).reduce(0) { $0 + ($1.protein ?? 0) }
        // With day types on, today's own targets.
        let planned = TBDayPlanner(data: data).day(today)
        let proteinLeft = (planned?.protein ?? food.proteinGoal) - protein
        if let p = planned, p.isFast {
            add(85, TBFasting.hours().map { "I've fasted \(TBFasting.hoursText($0)). How should I break the fast?" }
                ?? "I'm fasting today. How should I break the fast?")
        } else if let p = planned, p.isOpen {
            add(70, "It's my cheat day. How do I keep it from undoing the week?")
        } else if day.source != .none {
            let burn = data.targetBurn(day, calibration: data.calibration())
            let left = (planned?.kcalTarget(burn: burn) ?? (burn - TBEnergyTarget.deficit)) - eaten
            if left < -150 {
                add(90, "I'm \(tbFmt0(-left)) kcal over today. How do I make up for it?")
            } else if left > 150 {
                let meal = hour < 11 ? "breakfast" : hour < 15 ? "lunch" : hour < 21 ? "dinner" : "a late snack"
                let p = proteinLeft > 10 ? " and \(tbFmt0(proteinLeft)) g protein" : ""
                add(eaten > 0 ? 85 : 60, "I have \(tbFmt0(left)) kcal\(p) left today. What should I have for \(meal)?")
            }
        } else if eaten == 0 {
            add(40, "What should I eat today to hit my targets?")
        }

        // The weekly review, when it flagged something.
        if let r = body.reviews.last, ["stalled", "off_track", "too_slow", "too_fast"].contains(r.verdict),
           TBBodyStore.dayNumber(today) - TBBodyStore.dayNumber(r.date) <= 7 {
            add(88, "My weekly review says \(r.verdictTitle.lowercased()). What should I change this week?")
        }

        // Protein over the last 7 logged days.
        let lastDays = (1...7).compactMap { back -> Double? in
            guard let d = Calendar.current.date(byAdding: .day, value: -back, to: TBDay.date(today) ?? Date()) else { return nil }
            let logged = food.logs[TBCalorieStore.dayFormat.string(from: d)] ?? []
            return logged.isEmpty ? nil : logged.reduce(0) { $0 + ($1.protein ?? 0) }
        }
        if lastDays.count >= 3 {
            let avg = lastDays.reduce(0, +) / Double(lastDays.count)
            if avg < food.proteinGoal * 0.9 {
                add(75, "I've averaged \(tbFmt0(avg)) g protein against my \(tbFmt0(food.proteinGoal)) g goal. How do I close the gap?")
            }
        }

        // Weight this week against the goal.
        if let plan = body.plan {
            let week = TBBodyStore.change(body.entries, days: 7) { $0.weight }
            if let w = week, abs(w) >= 0.3 {
                let against = (plan.phase == .cut && w > 0) || (plan.phase == .gain && w < 0) || plan.phase == .recomp
                add(against ? 80 : 45, "My weight is \(w > 0 ? "up" : "down") \(tbKg(abs(w))) kg this week. "
                    + (plan.phase == .recomp ? "Is that fat or muscle?" : "Is that on track for my \(plan.phase.title.lowercased())?"))
            } else {
                add(35, plan.phase == .maintain ? "Am I holding my weight steady?" : "How's my \(plan.phase.title.lowercased()) going?")
            }
        }

        // Training: today, the week, PRs and stalls.
        let todayGym = gym.workouts[TBGymStore.key(Date())] ?? []
        let trained = todayGym.filter(\.hasData)
        if !trained.isEmpty {
            let names = trained.prefix(2).map(\.name).joined(separator: " and ")
            let hr = TBGymHRStore.shared.sessions[TBGymStore.key(Date())]?.avg.map { " (heart rate averaged \($0))" } ?? ""
            add(70, "I did \(names)\(trained.count > 2 ? " and more" : "") today\(hr). How did it go?")
        } else if let plan = gym.activePlan, !plan.days.isEmpty, hour >= 5, hour < 22,
                  !TBDayTypeStore.shared.isHoliday(data.todayKey()) {
            add(55, "Should I train \(plan.days[gym.nextPlanDay].name) today, or rest?")
        }
        var weekCal = Calendar(identifier: .gregorian)
        weekCal.firstWeekday = 2
        if let start = weekCal.dateInterval(of: .weekOfYear, for: Date())?.start {
            let startKey = TBGymStore.key(start), todayKey = TBGymStore.key(Date())
            let done = gym.workouts.filter { $0.key >= startKey && $0.key <= todayKey && $0.value.contains(where: \.hasData) }.count
            let week = (0..<7).compactMap { weekCal.date(byAdding: .day, value: $0, to: start) }.map(TBGymStore.key)
            // Days left to train on: a holiday isn't one, and it lowers the target.
            let open = week.filter { $0 >= todayKey && !TBDayTypeStore.shared.isHoliday($0) }.count
            let target = TBDayTypeStore.shared.sessionTarget(in: week)
            if done < target && target - done >= open - 1 && open > 0 {
                add(65, "I've trained \(done) of \(target) sessions this week with \(open) days left. How should I fit the rest in?")
            }
        }
        let recentFloor = TBGymStore.key(Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date())
        var pr: String?, stalled: String?
        for name in gym.trainedExercises.prefix(12) where !gym.exercise(name).isCardio {
            let sessions = gym.history(name)
            guard sessions.count >= 2, let last = sessions.last else { continue }
            let before = sessions.dropLast().map(\.bestE1rm).max() ?? 0
            if pr == nil, last.date >= recentFloor, last.bestE1rm > before + 0.01 { pr = name }
            if stalled == nil, sessions.count >= 4 {
                let earlier = sessions.dropLast(3).map(\.bestE1rm).max() ?? 0
                if sessions.suffix(3).map(\.bestE1rm).max() ?? 0 <= earlier { stalled = name }
            }
        }
        if let pr { add(60, "I hit a PR on \(pr). What's next for it?") }
        if let stalled { add(62, "My \(stalled) hasn't gone up in 3 sessions. How do I break through?") }

        return ranked.sorted { $0.score > $1.score }.prefix(6).map(\.text)
    }

    static func block() -> String? {
        guard let app = AppModel.shared else { return nil }
        let body = TBBodyStore.shared, food = TBCalorieStore.shared
        guard !body.entries.isEmpty || !food.logs.isEmpty || !TBGymStore.shared.workouts.isEmpty else { return nil }
        let data = TBEnergyData(repo: app.repo, profile: app.profile, food: food, bodyStore: body)

        var lines = [
            "TOOLBOX (the user's body goal, weigh-ins, food log, workout plan and gym log, kept in this app):",
            "Calorie targets are kcal per day under the strap's burn (negative = surplus). Scale body fat is "
                + "noisy, so read it as a multi-week trend. A day with no food logged is missing data, not a fast.",
        ]
        lines += TBGoalReviewer.dataLines(data: data, plan: body.plan, today: data.todayKey())
        lines += TBCoachActions.contextLines(today: data.todayKey())
        if let r = body.reviews.last {
            var s = "Latest weekly review (\(r.date)): \(r.verdictTitle). \(r.summary)"
            if !r.actions.isEmpty { s += " Actions: " + r.actions.joined(separator: " ") }
            if let d = r.deficit, let p = r.protein {
                s += " Recommended \(tbCalorieTargetText(d)) and \(tbFmt0(p)) g protein"
                    + (r.applied == true ? " (applied)." : " (not applied).")
            }
            lines += ["", s]
        }
        return lines.joined(separator: "\n")
    }
}
