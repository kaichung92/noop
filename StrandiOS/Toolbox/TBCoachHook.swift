import Foundation

/// Toolbox (fork): gives Coach the body goal, weigh-ins, food log and gym sessions, so questions about
/// them get real numbers. Added to Coach's data context through `CoachContextExtras`, under the same
/// data consent as NOOP's own metrics.
@MainActor
enum TBCoachHook {
    static func register() {
        CoachContextExtras.block = { block() }
        // About 28 days of food and weigh-ins, three days of items, the gym log and best lifts.
        CoachContextExtras.estimatedTokens = { 2_500 }
        CoachContextExtras.suggestions = { suggestions() }
        CoachContextExtras.followUps = {
            ["What should I eat for the rest of today?", "How does this affect my body goal?", "Adjust today's workout"]
        }
    }

    /// Questions about the user's own goal, food and training, ahead of Coach's own suggestions.
    static func suggestions() -> [String] {
        let body = TBBodyStore.shared, food = TBCalorieStore.shared, gym = TBGymStore.shared
        let today = TBDay.todayKey()
        var out: [String] = []
        if let plan = body.plan {
            out.append(plan.phase == .maintain ? "Am I holding my weight steady?" : "How's my \(plan.phase.title.lowercased()) going?")
        }
        if !(food.logs[today] ?? []).isEmpty {
            out.append("What should I eat for the rest of today?")
        } else {
            out.append("What should I eat today to hit my targets?")
        }
        let trainedToday = (gym.workouts[TBGymStore.key(Date())] ?? []).contains(where: \.hasData)
        if trainedToday {
            out.append("How did today's workout go?")
        } else if let plan = gym.activePlan, !plan.days.isEmpty {
            out.append("Should I train \(plan.days[gym.nextPlanDay].name) today, or rest?")
        } else {
            out.append("What should I train today?")
        }
        out.append("Is my protein high enough for my goal?")
        if body.entries.count >= 3 { out.append("Why is my weight moving the way it is?") }
        if !gym.trainedExercises.isEmpty { out.append("Which lifts am I progressing on, and which are stuck?") }
        return out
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
        if let r = body.reviews.last {
            var s = "Latest weekly review (\(r.date)): \(r.verdictTitle). \(r.summary)"
            if !r.actions.isEmpty { s += " Actions: " + r.actions.joined(separator: " ") }
            if let d = r.deficit, let p = r.protein {
                s += " Recommended \(tbFmt0(d)) kcal/day under burn and \(tbFmt0(p)) g protein"
                    + (r.applied == true ? " (applied)." : " (not applied).")
            }
            lines += ["", s]
        }
        return lines.joined(separator: "\n")
    }
}
