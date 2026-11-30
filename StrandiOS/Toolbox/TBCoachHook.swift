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
