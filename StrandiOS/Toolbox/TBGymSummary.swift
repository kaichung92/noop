import Foundation

/// A session whose best estimated 1-rep max beat every earlier session of that exercise.
struct TBGymRecord: Identifiable {
    let date: String
    let name: String
    let set: TBGymSet
    var id: String { "\(date)|\(name)" }
}

/// What some days of the gym log add up to.
struct TBGymTotals {
    var sessions = 0
    var sets = 0
    var volume = 0.0
    var cardio = 0.0
    var cardioDays = 0
}

/// Names, totals and records read from the gym log. The Workouts screen and the Toolbox hub both show
/// these, so they are worked out here once and the two can't disagree.
extension TBGymStore {

    // ── What a workout is called ──

    /// The plan day a workout is, whether done or only planned.
    func planDay(_ logs: [TBExerciseLog]) -> TBPlanDay? {
        planDayIndex(covering: Set(logs.map(\.name))).flatMap(planDay(at:))
    }

    /// The active plan's day at `index`, when it has one there.
    func planDay(at index: Int) -> TBPlanDay? {
        activePlan.flatMap { $0.days.indices.contains(index) ? $0.days[index] : nil }
    }

    /// The plan day's name when a workout is one, else the muscles it trains.
    func workoutTitle(_ logs: [TBExerciseLog]) -> String {
        if let day = planDay(logs) { return day.name }
        var muscles: [String] = []
        for l in logs { let m = exercise(l.name).muscle; if !muscles.contains(m) { muscles.append(m) } }
        return muscles.prefix(3).joined(separator: " · ")
    }

    /// A workout in a word or two, for a day in a week strip: the plan day, else the first muscle lifted,
    /// else the cardio. Nil without one.
    func shortTitle(_ logs: [TBExerciseLog]) -> String? {
        if let day = planDay(logs) { return day.name }
        if let lift = logs.first(where: { !exercise($0.name).isCardio }) { return exercise(lift.name).muscle }
        guard let c = logs.first else { return nil }
        let name = c.name.components(separatedBy: " (").first ?? c.name
        let km = c.cardio.compactMap { $0.values[.km] }.reduce(0, +)
        return km > 0 ? "\(name) \(tbNum(km))km" : name
    }

    /// Exercise names on one line, with the ones past `limit` characters counted instead: "Squat · Leg
    /// press and 4 more".
    static func shortList(_ names: [String], limit: Int = 96) -> String {
        var shown: [String] = []
        for (i, name) in names.enumerated() {
            let left = names.count - i - 1
            let line = (shown + [name]).joined(separator: " · ") + (left > 0 ? " and \(left) more" : "")
            if !shown.isEmpty && line.count > limit { break }
            shown.append(name)
        }
        let left = names.count - shown.count
        return shown.joined(separator: " · ") + (left > 0 ? " and \(left) more" : "")
    }

    // ── What a day or a week comes to ──

    /// How long a plan day takes you, to 5 minutes: the last time you timed it, else worked out from its sets.
    func usualMinutes(_ day: TBPlanDay) -> Int {
        for k in trainedDays.prefix(60) where planDay(workouts[k] ?? [])?.name == day.name {
            // Under 10 minutes is a session logged afterwards, not one that was timed.
            if let t = TBSessionTimer.elapsed(k), t >= 600 { return Int((t / 300).rounded()) * 5 }
        }
        return minutes(day)
    }

    func totals(_ keys: [String]) -> TBGymTotals {
        var t = TBGymTotals()
        for k in keys {
            let logs = workouts[k] ?? []
            guard logs.contains(where: \.hasData) else { continue }
            t.sessions += 1
            t.sets += logs.reduce(0) { $0 + $1.sets.count }
            t.volume += Self.volume(logs)
            let c = logs.reduce(0.0) { $0 + $1.cardio.reduce(0) { $0 + $1.minutes } }
            t.cardio += c
            if c > 0 { t.cardioDays += 1 }
        }
        return t
    }

    /// Kilograms moved: weight × reps over every set.
    static func volume(_ logs: [TBExerciseLog]) -> Double {
        logs.reduce(0.0) { $0 + $1.sets.reduce(0) { $0 + $1.weight * Double($1.reps) } }
    }

    /// Working sets per muscle over `keys`, in the usual order. A muscle the plan trains is listed at 0
    /// until it is trained; cardio is left out.
    func setsPerMuscle(_ keys: [String]) -> [(muscle: String, sets: Int)] {
        var counts: [String: Int] = [:]
        for k in keys {
            for l in workouts[k] ?? [] where !l.sets.isEmpty {
                counts[exercise(l.name).muscle, default: 0] += l.sets.count
            }
        }
        let planned = Set((activePlan?.days ?? []).flatMap(\.items).map { exercise($0.name).muscle })
        return Self.muscles
            .filter { $0 != "Cardio" && (counts[$0] != nil || planned.contains($0)) }
            .map { ($0, counts[$0] ?? 0) }
    }

    /// Every session whose best estimated 1-rep max beat all earlier sessions of that exercise, newest first.
    var records: [TBGymRecord] {
        var out: [TBGymRecord] = []
        for name in trainedExercises where !exercise(name).isCardio {
            var best = 0.0
            for s in history(name) {
                if best > 0, s.bestE1rm > best + 0.01, let top = s.sets.max(by: { $0.e1rm < $1.e1rm }) {
                    out.append(TBGymRecord(date: s.date, name: name, set: top))
                }
                best = max(best, s.bestE1rm)
            }
        }
        return out.sorted { $0.date > $1.date }
    }
}
