import Foundation
import Observation

/// What a cardio exercise can record besides how long it took.
enum TBCardioField: String, Codable, CaseIterable, Identifiable {
    case km, incline, speed, steps, level

    var id: String { rawValue }

    var title: String {
        switch self {
        case .km: return "Distance"
        case .incline: return "Incline"
        case .speed: return "Speed"
        case .steps: return "Steps"
        case .level: return "Level"
        }
    }

    var unit: String {
        switch self {
        case .km: return "km"
        case .incline: return "%"
        case .speed: return "km/h"
        case .steps, .level: return ""
        }
    }
}

/// An exercise you can log. Progression uses a rep range: hit `repHigh` on every set and the next
/// session suggests adding `increment` kg; otherwise it suggests one more rep.
struct TBExerciseDef: Codable, Hashable, Identifiable {
    var name: String
    var muscle: String
    var repLow: Int
    var repHigh: Int
    var increment: Double
    var custom = false
    /// For cardio: the details it records besides duration. Nil for weights.
    var cardio: [TBCardioField]? = nil

    var id: String { name }
    var isCardio: Bool { cardio != nil }

    enum CodingKeys: String, CodingKey {
        case name, muscle, cardio, increment
        case repLow = "rep_low", repHigh = "rep_high"
    }

    init(name: String, muscle: String, repLow: Int, repHigh: Int, increment: Double, custom: Bool = false, cardio: [TBCardioField]? = nil) {
        self.name = name; self.muscle = muscle; self.repLow = repLow; self.repHigh = repHigh
        self.increment = increment; self.custom = custom; self.cardio = cardio
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        muscle = try c.decodeIfPresent(String.self, forKey: .muscle) ?? "Other"
        repLow = try c.decodeIfPresent(Int.self, forKey: .repLow) ?? 8
        repHigh = try c.decodeIfPresent(Int.self, forKey: .repHigh) ?? 12
        increment = try c.decodeIfPresent(Double.self, forKey: .increment) ?? 2.5
        // Unknown field keys (from a newer Android build) are skipped rather than failing the file.
        cardio = (try? c.decodeIfPresent([String].self, forKey: .cardio))?.map { $0.compactMap(TBCardioField.init(rawValue:)) }
        custom = true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(muscle, forKey: .muscle)
        try c.encode(repLow, forKey: .repLow)
        try c.encode(repHigh, forKey: .repHigh)
        try c.encode(increment, forKey: .increment)
        try c.encodeIfPresent(cardio?.map(\.rawValue), forKey: .cardio)
    }
}

/// One set: stored as `[weight, reps]`, the same shape as the Android Toolbox's gym.json.
struct TBGymSet: Codable, Hashable {
    var weight: Double
    var reps: Int

    /// Estimated one-rep max (Epley formula).
    var e1rm: Double { reps <= 1 ? weight : weight * (1 + Double(reps) / 30) }

    init(weight: Double, reps: Int) { self.weight = weight; self.reps = reps }

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        weight = try c.decode(Double.self)
        reps = Int(try c.decode(Double.self))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(weight)
        try c.encode(reps)
    }
}

/// One cardio session (or part of one): how long, plus the details its exercise records.
struct TBCardioBout: Codable, Hashable, Identifiable {
    var id = UUID()
    var minutes: Double
    var values: [TBCardioField: Double] = [:]
    /// Average heart rate and calories, e.g. from a watch. Both optional.
    var hr: Int? = nil
    var kcal: Double? = nil

    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(minutes: Double, values: [TBCardioField: Double] = [:], hr: Int? = nil, kcal: Double? = nil) {
        self.minutes = minutes; self.values = values; self.hr = hr; self.kcal = kcal
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        minutes = try c.decodeIfPresent(Double.self, forKey: Key(stringValue: "min")) ?? 0
        var v: [TBCardioField: Double] = [:]
        for f in TBCardioField.allCases {
            if let x = try c.decodeIfPresent(Double.self, forKey: Key(stringValue: f.rawValue)) { v[f] = x }
        }
        values = v
        hr = (try c.decodeIfPresent(Double.self, forKey: Key(stringValue: "hr"))).map { Int($0) }
        kcal = try c.decodeIfPresent(Double.self, forKey: Key(stringValue: "kcal"))
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(minutes, forKey: Key(stringValue: "min"))
        for (f, x) in values { try c.encode(x, forKey: Key(stringValue: f.rawValue)) }
        try c.encodeIfPresent(hr, forKey: Key(stringValue: "hr"))
        try c.encodeIfPresent(kcal, forKey: Key(stringValue: "kcal"))
    }
}

/// One exercise in a day's workout.
struct TBExerciseLog: Codable, Hashable, Identifiable {
    var name: String
    var sets: [TBGymSet] = []
    var cardio: [TBCardioBout] = []
    /// From a workout plan: sets to do (weights) or minutes (cardio).
    var target: Int? = nil
    /// A plan's own rep range, when it differs from the exercise's usual one.
    var repLow: Int? = nil
    var repHigh: Int? = nil
    /// A plan's note for this exercise, e.g. "Rest 90 s".
    var note: String? = nil

    var id: String { name }
    var hasData: Bool { !sets.isEmpty || !cardio.isEmpty }

    enum CodingKeys: String, CodingKey {
        case name, sets, cardio, target, note
        case repLow = "rep_low", repHigh = "rep_high"
    }

    init(name: String, sets: [TBGymSet] = [], cardio: [TBCardioBout] = [], target: Int? = nil,
         repLow: Int? = nil, repHigh: Int? = nil, note: String? = nil) {
        self.name = name; self.sets = sets; self.cardio = cardio; self.target = target
        self.repLow = repLow; self.repHigh = repHigh; self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        sets = try c.decodeIfPresent([TBGymSet].self, forKey: .sets) ?? []
        cardio = try c.decodeIfPresent([TBCardioBout].self, forKey: .cardio) ?? []
        target = try c.decodeIfPresent(Int.self, forKey: .target)
        repLow = try c.decodeIfPresent(Int.self, forKey: .repLow)
        repHigh = try c.decodeIfPresent(Int.self, forKey: .repHigh)
        note = (try c.decodeIfPresent(String.self, forKey: .note)).flatMap { $0.isEmpty ? nil : $0 }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(sets, forKey: .sets)
        if !cardio.isEmpty { try c.encode(cardio, forKey: .cardio) }
        try c.encodeIfPresent(target, forKey: .target)
        try c.encodeIfPresent(repLow, forKey: .repLow)
        try c.encodeIfPresent(repHigh, forKey: .repHigh)
        try c.encodeIfPresent(note, forKey: .note)
    }
}

/// One past session of an exercise.
struct TBSession: Hashable {
    var date: String
    var sets: [TBGymSet]

    var bestE1rm: Double { sets.map(\.e1rm).max() ?? 0 }
    var topSet: TBGymSet? { sets.max { ($0.weight, $0.reps) < ($1.weight, $1.reps) } }
    var volume: Double { sets.reduce(0) { $0 + $1.weight * Double($1.reps) } }
}

// MARK: - Plans

struct TBPlanItem: Codable, Hashable {
    var name: String
    var target: Int
}

struct TBPlanDay: Codable, Hashable {
    var name: String
    var items: [TBPlanItem]
}

struct TBWorkoutPlan: Codable, Hashable, Identifiable {
    var id: String
    var title: String
    var schedule: String
    var level: String
    var blurb: String
    var days: [TBPlanDay]
    /// The shelf a built-in plan sits on (`TBWorkoutPlans.categories`); nil on the user's own plans.
    var category: String? = nil
}

enum TBWorkoutPlans {
    private static func day(_ name: String, _ items: (String, Int)...) -> TBPlanDay {
        TBPlanDay(name: name, items: items.map { TBPlanItem(name: $0.0, target: $0.1) })
    }

    /// The template shelves on the Plans page, in order.
    static let categories = ["Strength", "Muscle building", "Short sessions", "Home & dumbbells", "Cardio & conditioning"]

    static let builtIn: [TBWorkoutPlan] = withCategories([
        TBWorkoutPlan(id: "full_body", title: "Full body A/B", schedule: "3 days a week, alternate A and B", level: "Beginner",
                      blurb: "Every muscle three times a week with a few big lifts. The best start if you're new or coming back.",
                      days: [
                        day("Full body A", ("Squat", 3), ("Bench press", 3), ("Barbell row", 3), ("Overhead press", 2), ("Cable crunch", 2)),
                        day("Full body B", ("Romanian deadlift", 3), ("Lat pulldown", 3), ("Incline dumbbell press", 3), ("Lunge", 2),
                            ("Bicep curl", 2), ("Tricep pushdown", 2)),
                      ]),
        TBWorkoutPlan(id: "upper_lower", title: "Upper / Lower", schedule: "4 days a week", level: "Intermediate",
                      blurb: "Each muscle twice a week with more volume than full body. A solid plan for building muscle.",
                      days: [
                        day("Upper A", ("Bench press", 4), ("Barbell row", 4), ("Overhead press", 3), ("Lat pulldown", 3),
                            ("Bicep curl", 2), ("Tricep pushdown", 2)),
                        day("Lower A", ("Squat", 4), ("Romanian deadlift", 3), ("Leg press", 3), ("Leg curl", 3), ("Calf raise", 3)),
                        day("Upper B", ("Incline dumbbell press", 3), ("Seated cable row", 3), ("Dumbbell shoulder press", 3),
                            ("Pull-up (added weight)", 3), ("Lateral raise", 3), ("Hammer curl", 2), ("Overhead tricep extension", 2)),
                        day("Lower B", ("Deadlift", 3), ("Hip thrust", 3), ("Lunge", 3), ("Leg extension", 3), ("Calf raise", 3), ("Cable crunch", 3)),
                      ]),
        TBWorkoutPlan(id: "ppl", title: "Push / Pull / Legs", schedule: "3 days a week, or 6 for more volume", level: "Intermediate",
                      blurb: "Chest, shoulders and triceps; then back and biceps; then legs.",
                      days: [
                        day("Push", ("Bench press", 4), ("Overhead press", 3), ("Incline dumbbell press", 3), ("Lateral raise", 3),
                            ("Tricep pushdown", 3), ("Overhead tricep extension", 2)),
                        day("Pull", ("Barbell row", 4), ("Pull-up (added weight)", 3), ("Lat pulldown", 3), ("Face pull", 3),
                            ("Bicep curl", 3), ("Hammer curl", 2)),
                        day("Legs", ("Squat", 4), ("Romanian deadlift", 3), ("Leg press", 3), ("Leg curl", 3), ("Leg extension", 2), ("Calf raise", 3)),
                      ]),
        TBWorkoutPlan(id: "fat_loss", title: "Fat loss: lifting + incline walks", schedule: "3 lifting days + 2 walking days", level: "Any level",
                      blurb: "Heavy lifting keeps your muscle while you're in a deficit; incline walks burn extra without wrecking recovery.",
                      days: [
                        day("Lift A", ("Squat", 3), ("Bench press", 3), ("Lat pulldown", 3), ("Dumbbell shoulder press", 2), ("Incline walk (treadmill)", 20)),
                        day("Incline walk", ("Incline walk (treadmill)", 40)),
                        day("Lift B", ("Romanian deadlift", 3), ("Incline dumbbell press", 3), ("Seated cable row", 3), ("Lunge", 2), ("Incline walk (treadmill)", 20)),
                        day("Outdoor walk", ("Walk (outdoor)", 45)),
                      ]),
        TBWorkoutPlan(id: "strength_5x5", title: "5×5 Strength", schedule: "3 days a week, alternate A and B", level: "Beginner",
                      blurb: "Five heavy sets of five on the big lifts, adding weight each session. Simple and very effective for getting strong.",
                      days: [
                        day("Workout A", ("Squat", 5), ("Bench press", 5), ("Barbell row", 5)),
                        day("Workout B", ("Squat", 5), ("Overhead press", 5), ("Deadlift", 1)),
                      ]),
        TBWorkoutPlan(id: "strength_4day", title: "Strength 4-day", schedule: "4 days a week", level: "Intermediate",
                      blurb: "One main lift per day, heavy, with a little accessory work to keep the rest of you strong.",
                      days: [
                        day("Squat day", ("Squat", 5), ("Leg press", 3), ("Leg curl", 3), ("Cable crunch", 3)),
                        day("Bench day", ("Bench press", 5), ("Incline dumbbell press", 3), ("Tricep pushdown", 3), ("Face pull", 3)),
                        day("Deadlift day", ("Deadlift", 4), ("Romanian deadlift", 3), ("Barbell row", 3), ("Hip thrust", 3)),
                        day("Press day", ("Overhead press", 5), ("Pull-up (added weight)", 4), ("Lateral raise", 3), ("Bicep curl", 3)),
                      ]),
        TBWorkoutPlan(id: "short_fullbody", title: "30-minute full body", schedule: "3 days a week", level: "Any level",
                      blurb: "Four lifts, about half an hour. For busy weeks when something beats nothing.",
                      days: [
                        day("Session A", ("Squat", 3), ("Bench press", 3), ("Lat pulldown", 3), ("Cable crunch", 2)),
                        day("Session B", ("Romanian deadlift", 3), ("Dumbbell shoulder press", 3), ("Seated cable row", 3), ("Calf raise", 2)),
                      ]),
        TBWorkoutPlan(id: "short_upperlower", title: "Express upper / lower", schedule: "2–4 days a week", level: "Intermediate",
                      blurb: "Upper and lower days cut to the lifts that matter most, done in about 35 minutes.",
                      days: [
                        day("Upper", ("Bench press", 3), ("Barbell row", 3), ("Overhead press", 2), ("Lat pulldown", 2)),
                        day("Lower", ("Squat", 3), ("Romanian deadlift", 3), ("Leg curl", 2), ("Calf raise", 2)),
                      ]),
        TBWorkoutPlan(id: "home_dumbbell", title: "Dumbbell full body", schedule: "3 days a week, alternate A and B", level: "Beginner",
                      blurb: "Everything with a pair of dumbbells and your bodyweight, at home or in a hotel gym.",
                      days: [
                        day("Home A", ("Goblet squat", 3), ("Dumbbell bench press", 3), ("Dumbbell row", 3),
                            ("Dumbbell shoulder press", 2), ("Hammer curl", 2)),
                        day("Home B", ("Dumbbell Romanian deadlift", 3), ("Bulgarian split squat", 3), ("Push-up", 3),
                            ("Lateral raise", 3), ("Overhead tricep extension", 2)),
                      ]),
        TBWorkoutPlan(id: "home_bodyweight", title: "Bodyweight basics", schedule: "3 days a week", level: "Any level",
                      blurb: "No equipment at all. Push-ups, split squats and walks, done as a circuit.",
                      days: [
                        day("Circuit", ("Push-up", 4), ("Bulgarian split squat", 3), ("Lunge", 3), ("Walk (outdoor)", 20)),
                      ]),
        TBWorkoutPlan(id: "zone2", title: "Zone 2 base", schedule: "3 days a week", level: "Any level",
                      blurb: "Easy, steady cardio you could hold a conversation through. Builds the engine and helps recovery.",
                      days: [
                        day("Bike", ("Stationary bike", 40)),
                        day("Incline walk", ("Incline walk (treadmill)", 45)),
                        day("Row", ("Rowing machine", 30)),
                      ]),
        TBWorkoutPlan(id: "run_3", title: "Run three times a week", schedule: "3 days a week", level: "Beginner",
                      blurb: "An easy run, a shorter harder one, and a long slow one each week.",
                      days: [
                        day("Easy run", ("Run (outdoor)", 30)),
                        day("Tempo run", ("Treadmill run", 25)),
                        day("Long run", ("Run (outdoor)", 45)),
                      ]),
    ])

    private static let shelf: [String: String] = [
        "full_body": "Muscle building", "upper_lower": "Muscle building", "ppl": "Muscle building",
        "fat_loss": "Cardio & conditioning", "strength_5x5": "Strength", "strength_4day": "Strength",
        "short_fullbody": "Short sessions", "short_upperlower": "Short sessions",
        "home_dumbbell": "Home & dumbbells", "home_bodyweight": "Home & dumbbells",
        "zone2": "Cardio & conditioning", "run_3": "Cardio & conditioning",
    ]

    private static func withCategories(_ plans: [TBWorkoutPlan]) -> [TBWorkoutPlan] {
        plans.map { var p = $0; p.category = shelf[p.id]; return p }
    }
}

// MARK: - Store

/// Exercises, workouts and plan progress. Saved as JSON in Application Support, in the same shape as
/// the Android Toolbox's gym.json, so that file can be imported as-is.
@Observable
final class TBGymStore {

    static let shared = TBGymStore()

    static let muscles = ["Chest", "Back", "Legs", "Shoulders", "Arms", "Core", "Cardio", "Other"]

    static let defaults: [TBExerciseDef] = [
        .init(name: "Bench press", muscle: "Chest", repLow: 6, repHigh: 10, increment: 2.5),
        .init(name: "Incline dumbbell press", muscle: "Chest", repLow: 8, repHigh: 12, increment: 2.0),
        .init(name: "Chest fly (cable)", muscle: "Chest", repLow: 10, repHigh: 15, increment: 2.5),
        .init(name: "Squat", muscle: "Legs", repLow: 5, repHigh: 8, increment: 2.5),
        .init(name: "Deadlift", muscle: "Back", repLow: 3, repHigh: 6, increment: 5.0),
        .init(name: "Romanian deadlift", muscle: "Legs", repLow: 6, repHigh: 10, increment: 2.5),
        .init(name: "Leg press", muscle: "Legs", repLow: 8, repHigh: 12, increment: 5.0),
        .init(name: "Lunge", muscle: "Legs", repLow: 8, repHigh: 12, increment: 2.0),
        .init(name: "Leg curl", muscle: "Legs", repLow: 10, repHigh: 15, increment: 2.5),
        .init(name: "Leg extension", muscle: "Legs", repLow: 10, repHigh: 15, increment: 2.5),
        .init(name: "Calf raise", muscle: "Legs", repLow: 10, repHigh: 15, increment: 2.5),
        .init(name: "Barbell row", muscle: "Back", repLow: 6, repHigh: 10, increment: 2.5),
        .init(name: "Lat pulldown", muscle: "Back", repLow: 8, repHigh: 12, increment: 2.5),
        .init(name: "Seated cable row", muscle: "Back", repLow: 8, repHigh: 12, increment: 2.5),
        .init(name: "Pull-up (added weight)", muscle: "Back", repLow: 5, repHigh: 10, increment: 2.5),
        .init(name: "Overhead press", muscle: "Shoulders", repLow: 6, repHigh: 10, increment: 2.5),
        .init(name: "Dumbbell shoulder press", muscle: "Shoulders", repLow: 8, repHigh: 12, increment: 2.0),
        .init(name: "Lateral raise", muscle: "Shoulders", repLow: 12, repHigh: 15, increment: 1.0),
        .init(name: "Bicep curl", muscle: "Arms", repLow: 8, repHigh: 12, increment: 1.0),
        .init(name: "Hammer curl", muscle: "Arms", repLow: 8, repHigh: 12, increment: 1.0),
        .init(name: "Tricep pushdown", muscle: "Arms", repLow: 10, repHigh: 15, increment: 2.5),
        .init(name: "Overhead tricep extension", muscle: "Arms", repLow: 10, repHigh: 15, increment: 2.5),
        .init(name: "Cable crunch", muscle: "Core", repLow: 10, repHigh: 15, increment: 2.5),
        .init(name: "Face pull", muscle: "Shoulders", repLow: 12, repHigh: 15, increment: 2.5),
        .init(name: "Hip thrust", muscle: "Legs", repLow: 8, repHigh: 12, increment: 5.0),
        .init(name: "Goblet squat", muscle: "Legs", repLow: 8, repHigh: 12, increment: 2.0),
        .init(name: "Bulgarian split squat", muscle: "Legs", repLow: 8, repHigh: 12, increment: 2.0),
        .init(name: "Dumbbell Romanian deadlift", muscle: "Legs", repLow: 8, repHigh: 12, increment: 2.0),
        .init(name: "Dumbbell bench press", muscle: "Chest", repLow: 8, repHigh: 12, increment: 2.0),
        .init(name: "Dumbbell row", muscle: "Back", repLow: 8, repHigh: 12, increment: 2.0),
        .init(name: "Push-up", muscle: "Chest", repLow: 8, repHigh: 20, increment: 0),
        cardio("Walk (outdoor)", .km, .steps),
        cardio("Incline walk (treadmill)", .incline, .speed, .km),
        cardio("Run (outdoor)", .km),
        cardio("Treadmill run", .speed, .incline, .km),
        cardio("Cycling (outdoor)", .km),
        cardio("Stationary bike", .level, .km),
        cardio("Elliptical", .level),
        cardio("Stair climber", .level),
        cardio("Rowing machine", .km),
        cardio("Swimming", .km),
    ]

    private static func cardio(_ name: String, _ fields: TBCardioField...) -> TBExerciseDef {
        TBExerciseDef(name: name, muscle: "Cardio", repLow: 0, repHigh: 0, increment: 0, cardio: fields)
    }

    var customExercises: [TBExerciseDef] = [] { didSet { save() } }
    var workouts: [String: [TBExerciseLog]] = [:] { didSet { save(); TBWorkoutActivity.post() } }
    var activePlanID: String? = nil { didSet { save() } }
    var planLastDay: Int = -1 { didSet { save() } }
    /// The day `planLastDay` was set by Start, Skip or picking a day. A plan day logged on a later day
    /// (by hand, or through Coach) moves the plan on from there instead.
    var planLastDayKey: String? = nil { didSet { save() } }
    /// Plans saved from a day's workout ("Save as plan").
    var customPlans: [TBWorkoutPlan] = [] { didSet { save() } }

    @ObservationIgnored private var loading = false

    private struct Snapshot: Codable {
        var exercises: [TBExerciseDef]?
        var workouts: [String: [TBExerciseLog]]?
        var activePlanID: String?
        var planLastDay: Int?
        var planLastDayKey: String?
        var customPlans: [TBWorkoutPlan]?
    }

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("toolbox-gym.json")
    }


    init() { load() }

    private func load() {
        guard let data = try? Data(contentsOf: Self.fileURL) else { return }
        apply(data, merge: false)
    }

    @discardableResult
    private func apply(_ data: Data, merge: Bool) -> Bool {
        guard let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return false }
        loading = true
        defer { loading = false }
        if merge {
            for e in s.exercises ?? [] where !allExercises.contains(where: { $0.name == e.name }) { customExercises.append(e) }
            for (day, logs) in s.workouts ?? [:] where workouts[day] == nil { workouts[day] = logs }
        } else {
            customExercises = s.exercises ?? []
            workouts = s.workouts ?? [:]
            activePlanID = s.activePlanID
            planLastDay = s.planLastDay ?? -1
            planLastDayKey = s.planLastDayKey
            customPlans = s.customPlans ?? []
        }
        return true
    }

    private func save() {
        guard !loading else { return }
        let s = Snapshot(exercises: customExercises, workouts: workouts, activePlanID: activePlanID, planLastDay: planLastDay,
                         planLastDayKey: planLastDayKey, customPlans: customPlans.isEmpty ? nil : customPlans)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: Self.fileURL, options: .atomic) }
    }

    /// Merges a gym.json exported from the Android Toolbox: new exercises and days are added,
    /// days already logged here are kept as they are. Returns false if the file couldn't be read.
    func importAndroid(_ data: Data) -> Bool {
        let ok = apply(data, merge: true)
        if ok { save() }
        return ok
    }

    // ── Exercises ──

    /// Built-ins first, then your own. One of your own with a built-in's name stands in for it.
    var allExercises: [TBExerciseDef] {
        let own = Set(customExercises.map(\.name))
        return Self.defaults.filter { !own.contains($0.name) } + customExercises
    }

    func exercise(_ name: String) -> TBExerciseDef {
        allExercises.first { $0.name == name } ?? TBExerciseDef(name: name, muscle: "Other", repLow: 8, repHigh: 12, increment: 2.5, custom: true)
    }

    func addExercise(_ def: TBExerciseDef) {
        var d = def
        d.custom = true
        customExercises.removeAll { $0.name == d.name }
        customExercises.append(d)
    }

    func deleteExercise(_ name: String) { customExercises.removeAll { $0.name == name } }

    // ── Workouts ──

    static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func key(_ day: Date) -> String { dayFormat.string(from: day) }

    func workout(_ day: Date) -> [TBExerciseLog] { workouts[Self.key(day)] ?? [] }

    func setWorkout(_ logs: [TBExerciseLog], on day: Date) {
        workouts[Self.key(day)] = logs.isEmpty ? nil : logs
    }

    func update(_ log: TBExerciseLog, on day: Date) {
        var logs = workout(day)
        if let i = logs.firstIndex(where: { $0.name == log.name }) { logs[i] = log } else { logs.append(log) }
        setWorkout(logs, on: day)
    }

    func addToWorkout(_ name: String, target: Int? = nil, on day: Date) {
        var logs = workout(day)
        guard !logs.contains(where: { $0.name == name }) else { return }
        logs.append(TBExerciseLog(name: name, target: target))
        setWorkout(logs, on: day)
    }

    func remove(_ name: String, on day: Date) {
        setWorkout(workout(day).filter { $0.name != name }, on: day)
    }

    /// Reorders the day's workout.
    func move(from: IndexSet, to: Int, on day: Date) {
        var logs = workout(day)
        logs.move(fromOffsets: from, toOffset: to)
        setWorkout(logs, on: day)
    }

    /// The best estimated 1-rep max of `name` before `day`, 0 if none.
    func previousBest(_ name: String, before day: Date) -> Double {
        let k = Self.key(day)
        return history(name).filter { $0.date < k }.map(\.bestE1rm).max() ?? 0
    }

    /// Exercises with anything logged, most recently trained first.
    var trainedExercises: [String] {
        var seen = Set<String>(), out: [String] = []
        for day in workouts.keys.sorted(by: >) {
            for l in workouts[day] ?? [] where l.hasData && !seen.contains(l.name) {
                seen.insert(l.name); out.append(l.name)
            }
        }
        return out
    }

    /// Every session of `name` with at least one set, oldest first.
    func history(_ name: String) -> [TBSession] {
        workouts.keys.sorted().compactMap { date in
            guard let log = workouts[date]?.first(where: { $0.name == name }), !log.sets.isEmpty else { return nil }
            return TBSession(date: date, sets: log.sets)
        }
    }

    /// Every day `name` (a cardio exercise) was logged, oldest first.
    func cardioHistory(_ name: String) -> [(String, [TBCardioBout])] {
        workouts.keys.sorted().compactMap { date in
            guard let log = workouts[date]?.first(where: { $0.name == name }), !log.cardio.isEmpty else { return nil }
            return (date, log.cardio)
        }
    }

    /// The most recent session of `name` before `day`.
    func lastSession(_ name: String, before day: Date) -> TBSession? {
        let k = Self.key(day)
        return history(name).last { $0.date < k }
    }

    /// Days with anything logged, newest first.
    var trainedDays: [String] {
        workouts.filter { $0.value.contains(where: \.hasData) }.keys.sorted(by: >)
    }

    // ── Plans ──

    var allPlans: [TBWorkoutPlan] { customPlans + TBWorkoutPlans.builtIn }

    var activePlan: TBWorkoutPlan? { allPlans.first { $0.id == activePlanID } }

    /// Rough length of a plan day in minutes: about 2½ minutes a working set, plus the cardio minutes.
    func minutes(_ day: TBPlanDay) -> Int {
        let total = day.items.reduce(0.0) { sum, item in
            sum + (exercise(item.name).isCardio ? Double(item.target) : Double(item.target) * 2.5)
        }
        return Int((total / 5).rounded() * 5)
    }

    /// A plan's typical session length in minutes, averaged over its days.
    func minutes(_ plan: TBWorkoutPlan) -> Int {
        guard !plan.days.isEmpty else { return 0 }
        let avg = Double(plan.days.map(minutes).reduce(0, +)) / Double(plan.days.count)
        return Int((avg / 5).rounded() * 5)
    }

    /// Replaces one of your own plans, or saves an edited built-in as your own copy (which takes over as
    /// the active plan if the original was). Returns the saved plan's id.
    @discardableResult
    func savePlanEdit(_ plan: TBWorkoutPlan, editing original: TBWorkoutPlan?) -> String {
        if let original, let i = customPlans.firstIndex(where: { $0.id == original.id }) {
            customPlans[i] = plan
            if activePlanID == plan.id, planLastDay >= plan.days.count { planLastDay = -1 }
            return plan.id
        }
        var copy = plan
        copy.id = "custom-\(UUID().uuidString)"
        copy.category = nil
        if original != nil, copy.level != "Coach" { copy.level = "Custom" }
        customPlans.append(copy)
        if let original, activePlanID == original.id { startPlan(copy) }
        return copy.id
    }

    /// Saves `items` as a one-day plan of your own and makes it the active plan.
    func savePlan(name: String, items: [TBPlanItem]) {
        let plan = TBWorkoutPlan(id: "custom-\(UUID().uuidString)", title: name, schedule: "Your plan", level: "Custom",
                                 blurb: "", days: [TBPlanDay(name: name, items: items)])
        customPlans.append(plan)
        startPlan(plan)
    }

    /// Copies the exercises of the workout on `key` into `day`'s workout, with the sets (or minutes)
    /// done then as each one's target. Exercises already in `day`'s workout are left as they are.
    func repeatDay(_ key: String, on day: Date) {
        var logs = workout(day)
        for l in workouts[key] ?? [] where l.hasData && !logs.contains(where: { $0.name == l.name }) {
            let minutes = Int(l.cardio.reduce(0) { $0 + $1.minutes }.rounded())
            logs.append(TBExerciseLog(name: l.name, target: l.cardio.isEmpty ? l.sets.count : max(1, minutes),
                                      repLow: l.repLow, repHigh: l.repHigh, note: l.note))
        }
        setWorkout(logs, on: day)
    }

    /// Sessions a week set by hand; 0 = follow the plan.
    var weeklyTargetSetting: Int = UserDefaults.standard.integer(forKey: "toolbox.gym.weeklyTarget") {
        didSet { UserDefaults.standard.set(weeklyTargetSetting, forKey: "toolbox.gym.weeklyTarget") }
    }

    /// Sessions a week to aim for: set by hand, else the first number in the active plan's schedule
    /// ("4 days a week"), else 3.
    var weeklyTarget: Int {
        weeklyTargetSetting > 0 ? weeklyTargetSetting : Self.sessionsAWeek(activePlan) ?? 3
    }

    /// The first number in a plan's schedule: 4 for "4 days a week".
    static func sessionsAWeek(_ plan: TBWorkoutPlan?) -> Int? {
        let n = plan?.schedule.split(whereSeparator: { !$0.isNumber }).first.flatMap { Int($0) }
        return n.flatMap { $0 > 0 ? $0 : nil }
    }

    func deletePlan(_ id: String) {
        customPlans.removeAll { $0.id == id }
        if activePlanID == id { startPlan(nil) }
    }

    /// The day of the active plan to do next.
    var nextPlanDay: Int {
        guard let plan = activePlan, !plan.days.isEmpty else { return 0 }
        return (lastPlanDay.index + 1) % plan.days.count
    }

    /// The plan day done last: the one set by Start, Skip or picking a day, unless a later workout matches
    /// a plan day, so a session logged by hand or through Coach moves the plan on too.
    var lastPlanDay: (index: Int, key: String?) {
        if let logged = lastLoggedPlanDay(before: Self.key(Date())), (logged.key ?? "") > (planLastDayKey ?? "") {
            return logged
        }
        return (planLastDay, planLastDayKey)
    }

    /// The plan day a workout was: the one whose exercises were done most, at least half of them.
    func planDayIndex(matching logs: [TBExerciseLog]) -> Int? {
        planDayIndex(covering: Set(logs.filter(\.hasData).map(\.name)))
    }

    /// The plan day most of whose exercises are in `names`, when at least half of them are.
    func planDayIndex(covering names: Set<String>) -> Int? {
        guard let plan = activePlan, !names.isEmpty else { return nil }
        var best: (index: Int, share: Double)?
        for (i, d) in plan.days.enumerated() where !d.items.isEmpty {
            let share = Double(d.items.filter { names.contains($0.name) }.count) / Double(d.items.count)
            if share >= 0.5, share > (best?.share ?? 0) { best = (i, share) }
        }
        return best?.index
    }

    /// The most recent workout in the two weeks before `todayKey` that matches a plan day.
    func lastLoggedPlanDay(before todayKey: String) -> (index: Int, key: String?)? {
        guard let today = Self.dayFormat.date(from: todayKey) else { return nil }
        for back in 1...14 {
            guard let d = Calendar.current.date(byAdding: .day, value: -back, to: today) else { continue }
            let k = Self.key(d)
            if let logs = workouts[k], let i = planDayIndex(matching: logs) { return (i, k) }
        }
        return nil
    }

    /// Moves the plan past its next day without training it.
    func skipPlanDay() {
        planLastDay = nextPlanDay
        planLastDayKey = Self.key(Date())
    }

    /// Takes a workout with nothing logged off `day`. When starting it moved the plan on, its plan day is next
    /// again.
    func clearWorkout(on day: Date) {
        let logs = workout(day)
        if let plan = activePlan, planLastDayKey == Self.key(day), !logs.contains(where: \.hasData),
           planDayIndex(covering: Set(logs.map(\.name))) == planLastDay,
           let before = Calendar.current.date(byAdding: .day, value: -1, to: day) {
            planLastDay = (planLastDay + plan.days.count - 1) % plan.days.count
            // Dated the day before, so whatever is trained on the day after all moves the plan on by itself.
            planLastDayKey = Self.key(before)
        }
        setWorkout([], on: day)
    }

    func startPlan(_ plan: TBWorkoutPlan?) {
        activePlanID = plan?.id
        planLastDay = -1
        planLastDayKey = Self.key(Date())
    }

    /// Adds a plan day's exercises to `day`'s workout, with their targets, and moves the plan on (not when
    /// `advance` is false: a workout planned ahead moves it on once it is trained, by matching).
    func startPlanDay(_ index: Int, on day: Date, advance: Bool = true) {
        guard let plan = activePlan, plan.days.indices.contains(index) else { return }
        var logs = workout(day)
        for item in plan.days[index].items {
            if let i = logs.firstIndex(where: { $0.name == item.name }) { logs[i].target = item.target }
            else { logs.append(TBExerciseLog(name: item.name, target: item.target)) }
        }
        setWorkout(logs, on: day)
        guard advance else { return }
        planLastDay = index
        planLastDayKey = Self.key(day)
    }

    // ── Progression ──

    /// What to aim for next time, based on the last session (double progression).
    static func suggestion(_ def: TBExerciseDef, last: TBSession?) -> String {
        guard let last else { return "First time: pick a weight you can do for \(def.repLow)–\(def.repHigh) reps." }
        guard let top = last.topSet else { return "" }
        let working = last.sets.filter { $0.weight == top.weight }
        if working.allSatisfy({ $0.reps >= def.repHigh }) {
            return "Hit \(def.repHigh)+ reps on every set: go up to \(kg(top.weight + def.increment)) and aim for \(def.repLow)."
        }
        return "Stay at \(kg(top.weight)) and add a rep: aim for \(def.repHigh) on every set."
    }

    /// Starting values for the first set today: the suggested next step after `last`.
    static func nextSet(_ def: TBExerciseDef, last: TBSession?) -> TBGymSet? {
        guard let last, let top = last.topSet else { return nil }
        let working = last.sets.filter { $0.weight == top.weight }
        if working.allSatisfy({ $0.reps >= def.repHigh }) { return TBGymSet(weight: top.weight + def.increment, reps: def.repLow) }
        return TBGymSet(weight: top.weight, reps: min((working.map(\.reps).min() ?? 0) + 1, def.repHigh))
    }

    static func kg(_ v: Double) -> String { tbNum(v) + " kg" }

    /// "850 kg" or "4.2 t".
    static func volumeText(_ kg: Double) -> String {
        kg >= 1_000 ? "\(tbNum((kg / 100).rounded() / 10)) t" : "\(tbFmt0(kg)) kg"
    }

    /// Cardio entries joined with "; ".
    static func cardioText(_ bouts: [TBCardioBout]) -> String { bouts.map(boutText).joined(separator: "; ") }

    static func setsText(_ sets: [TBGymSet]) -> String {
        guard let first = sets.first else { return "no sets" }
        if sets.allSatisfy({ $0.weight == first.weight }) {
            return "\(kg(first.weight)) × \(sets.map { String($0.reps) }.joined(separator: ", "))"
        }
        return sets.map { "\(kg($0.weight)) × \($0.reps)" }.joined(separator: ", ")
    }

    static func minutesText(_ m: Double) -> String {
        let total = Int(m.rounded())
        if total >= 60 { return "\(total / 60) h" + (total % 60 > 0 ? " \(total % 60) min" : "") }
        return "\(total) min"
    }

    static func fieldText(_ f: TBCardioField, _ v: Double) -> String {
        switch f {
        case .km: return "\(tbNum((v * 100).rounded() / 100)) km"
        case .incline: return "\(tbNum(v))% incline"
        case .speed: return "\(tbNum(v)) km/h"
        case .steps: return "\(tbFmt0(v)) steps"
        case .level: return "level \(tbNum(v))"
        }
    }

    /// "30 min · 12% incline · 5 km/h · 2.5 km"
    static func boutText(_ b: TBCardioBout) -> String {
        // A bout logged by distance alone has no time (0): leave it out rather than print "0 min".
        ((b.minutes > 0 ? [minutesText(b.minutes)] : [])
            + TBCardioField.allCases.compactMap { f in b.values[f].map { fieldText(f, $0) } })
            .joined(separator: " · ")
    }
}

// MARK: - Timers

/// Exercises moved past with Next (done, or skipped) on each day, so the Workouts home and a reopened
/// log agree on what's left. Kept outside gym.json, which stays in the Android Toolbox's shape.
enum TBGymFinished {
    private static func key(_ date: String) -> String { "toolbox.gym.finished.\(date)" }

    static func get(_ date: String) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key(date)) ?? [])
    }

    static func set(_ names: Set<String>, _ date: String) {
        if names.isEmpty { UserDefaults.standard.removeObject(forKey: key(date)) }
        else { UserDefaults.standard.set(names.sorted(), forKey: key(date)) }
        TBWorkoutActivity.post()
    }

    /// Whether `l` has reached its planned sets (weights) or minutes (cardio, or any entry without a plan).
    /// A cardio bout logged without a time (distance only) counts as done: there are no minutes to compare.
    static func reachedTarget(_ l: TBExerciseLog) -> Bool {
        if !l.cardio.isEmpty {
            if l.cardio.contains(where: { $0.minutes <= 0 }) { return true }
            return l.target.map { l.cardio.reduce(0) { $0 + $1.minutes } >= Double($0) } ?? true
        }
        return l.target.map { l.sets.count >= $0 } ?? false
    }

    /// Exercises on `date` that are done: moved past, or at their planned sets.
    static func doneCount(_ logs: [TBExerciseLog], _ date: String) -> Int {
        let moved = get(date)
        return logs.filter { moved.contains($0.name) || reachedTarget($0) }.count
    }
}

/// The rest timer between sets: when it started and after which set. Kept as a clock time, so it keeps
/// counting while you switch screens or lock the phone. Stops showing after 30 minutes.
enum TBRestTimer {
    private static let startKey = "toolbox.gym.restStart"
    private static let afterKey = "toolbox.gym.restAfter"
    static let maxSeconds: TimeInterval = 30 * 60

    private static let pausedKey = "toolbox.gym.restPaused"

    static func start(after: String, at: Date = Date()) {
        UserDefaults.standard.set(at.timeIntervalSince1970, forKey: startKey)
        UserDefaults.standard.set(after, forKey: afterKey)
        UserDefaults.standard.removeObject(forKey: pausedKey)
    }

    static func stop() {
        UserDefaults.standard.removeObject(forKey: startKey)
        UserDefaults.standard.removeObject(forKey: afterKey)
        UserDefaults.standard.removeObject(forKey: pausedKey)
    }

    /// Holds the rest where it is while the session is paused.
    static func pause(at now: Date = Date()) {
        guard UserDefaults.standard.double(forKey: startKey) > 0,
              UserDefaults.standard.double(forKey: pausedKey) == 0 else { return }
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: pausedKey)
    }

    /// Carries on from where the rest was held: its start moves on by the time paused.
    static func resume(at now: Date = Date()) {
        let p = UserDefaults.standard.double(forKey: pausedKey)
        guard p > 0 else { return }
        UserDefaults.standard.removeObject(forKey: pausedKey)
        let t = UserDefaults.standard.double(forKey: startKey)
        if t > 0 { UserDefaults.standard.set(t + max(0, now.timeIntervalSince1970 - p), forKey: startKey) }
    }

    /// When the current rest started, or nil if there isn't one (or it's gone stale). While paused, the
    /// start moves along with `now`, so `now - start` stays at the time rested when the pause began and
    /// every clock built on it holds still.
    static func startedAt(now: Date = Date()) -> Date? {
        let t = UserDefaults.standard.double(forKey: startKey)
        guard t > 0 else { return nil }
        let d = Date(timeIntervalSince1970: t)
        let p = UserDefaults.standard.double(forKey: pausedKey)
        let ref = p > 0 ? Date(timeIntervalSince1970: p) : now
        // A rest held by a pause that ran out (the session ended itself) is over too.
        guard ref.timeIntervalSince(d) < maxSeconds, now.timeIntervalSince(ref) < TBSessionTimer.idle else { return nil }
        return p > 0 ? d.addingTimeInterval(max(0, now.timeIntervalSince(ref))) : d
    }

    static var after: String { UserDefaults.standard.string(forKey: afterKey) ?? "" }
}

/// How long a day's workout lasts: from the first set logged (or a plan day started) to Finish, less any
/// time paused. If you forget to finish, it ends on its own at your last set (or at the pause) once you've
/// been idle for 90 minutes.
enum TBSessionTimer {
    static let idle: TimeInterval = 90 * 60

    /// `pausedAt` is set while paused; `pauses` are the finished pauses as [from, to] pairs. Both optional,
    /// so a session saved before pausing existed still decodes.
    private struct Session: Codable {
        var start: Double; var last: Double; var end: Double?
        var pausedAt: Double? = nil
        var pauses: [[Double]]? = nil
    }

    private static func key(_ date: String) -> String { "toolbox.gym.session.\(date)" }

    private static func read(_ date: String) -> Session? {
        UserDefaults.standard.data(forKey: key(date)).flatMap { try? JSONDecoder().decode(Session.self, from: $0) }
    }

    private static func write(_ date: String, _ s: Session) {
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: key(date)) }
        TBWorkoutActivity.post()
    }

    /// Something was logged now: keeps a running session going, or starts a new one. A session that was
    /// finished, or left idle past `idle`, is not reopened, so an old start never runs into a new workout.
    static func touch(_ date: String) {
        let now = Date().timeIntervalSince1970
        if var s = read(date), s.end == nil, now - s.last < idle {
            // Logging while paused carries on: the pause ends here.
            if let p = s.pausedAt { s.pauses = (s.pauses ?? []) + [[p, now]]; s.pausedAt = nil }
            s.last = now
            write(date, s)
        } else {
            write(date, Session(start: now, last: now, end: nil))
        }
    }

    /// When the day's session ended: when it was finished, or its last activity once it went idle. Nil
    /// while it is still running (or when there was none).
    static func endDate(_ date: String, now: Date = Date()) -> Date? {
        guard let s = read(date) else { return nil }
        if let e = s.end { return Date(timeIntervalSince1970: e) }
        return now.timeIntervalSince1970 - s.last < idle ? nil : Date(timeIntervalSince1970: s.last)
    }

    /// When the day's session started, finished or not; nil when there was none.
    static func startDate(_ date: String) -> Date? {
        read(date).map { Date(timeIntervalSince1970: $0.start) }
    }

    /// Starts the clock again from `at` (now by default), keeping the session going.
    /// Pauses after the new start are kept, and so is a pause still going.
    static func setStart(_ date: String, _ at: Date = Date()) {
        let now = Date().timeIntervalSince1970
        let start = min(at.timeIntervalSince1970, now)
        let old = read(date).flatMap { $0.end == nil ? $0 : nil }
        let kept = old?.pauses?.filter { ($0.first ?? 0) >= start }
        let pausedAt = old?.pausedAt.flatMap { $0 >= start ? $0 : nil }
        write(date, Session(start: start, last: pausedAt ?? now, end: nil, pausedAt: pausedAt,
                            pauses: kept?.isEmpty == false ? kept : nil))
    }

    /// Drops the day's session: no timer, nothing to finish. Logged sets are untouched.
    static func discard(_ date: String) {
        UserDefaults.standard.removeObject(forKey: key(date))
        UserDefaults.standard.removeObject(forKey: "toolbox.gym.kcal.\(date)")   // TBSessionKcal's
        TBWorkoutActivity.post()
    }

    static func finish(_ date: String) {
        guard var s = read(date) else { return }
        let now = Date().timeIntervalSince1970
        if let p = s.pausedAt { s.pauses = (s.pauses ?? []) + [[p, now]]; s.pausedAt = nil }
        s.end = now
        write(date, s)
    }

    /// Stops the clock. A paused session still ends itself `idle` after the pause, at the pause.
    static func pause(_ date: String, now: Date = Date()) {
        guard running(date, now: now), var s = read(date), s.pausedAt == nil else { return }
        let t = now.timeIntervalSince1970
        s.pausedAt = t
        s.last = t
        write(date, s)
    }

    /// Starts the clock again after a pause. Returns how long it was paused (nil if it wasn't).
    @discardableResult
    static func resume(_ date: String, now: Date = Date()) -> TimeInterval? {
        guard var s = read(date), s.end == nil, let p = s.pausedAt else { return nil }
        let t = now.timeIntervalSince1970
        s.pauses = (s.pauses ?? []) + [[p, t]]
        s.pausedAt = nil
        s.last = t
        write(date, s)
        return t - p
    }

    /// True while the day's session is running and paused.
    static func paused(_ date: String, now: Date = Date()) -> Bool {
        running(date, now: now) && read(date)?.pausedAt != nil
    }

    /// When the current pause began, while paused.
    static func pausedSince(_ date: String, now: Date = Date()) -> Date? {
        guard paused(date, now: now), let p = read(date)?.pausedAt else { return nil }
        return Date(timeIntervalSince1970: p)
    }

    /// The day's pauses, the one still going included (up to `now`), oldest first.
    static func pauses(_ date: String, now: Date = Date()) -> [ClosedRange<Date>] {
        guard let s = read(date) else { return [] }
        var list: [ClosedRange<Double>] = (s.pauses ?? []).compactMap { p -> ClosedRange<Double>? in
            p.count == 2 && p[1] >= p[0] ? p[0]...p[1] : nil
        }
        if let p = s.pausedAt, s.end == nil {
            let to = running(date, now: now) ? now.timeIntervalSince1970 : p
            list.append(p...max(p, to))
        }
        return list.map { Date(timeIntervalSince1970: $0.lowerBound)...Date(timeIntervalSince1970: $0.upperBound) }
    }

    /// Total time paused, so far.
    static func pausedTotal(_ date: String, now: Date = Date()) -> TimeInterval {
        pauses(date, now: now).reduce(0) { $0 + $1.upperBound.timeIntervalSince($1.lowerBound) }
    }

    /// Where a clock counting up from it shows `elapsed`: the start moved on by the time paused.
    static func clockStart(_ date: String, now: Date = Date()) -> Date? {
        elapsed(date, now: now).map { now.addingTimeInterval(-$0) }
    }

    static func running(_ date: String, now: Date = Date()) -> Bool {
        guard let s = read(date) else { return false }
        return s.end == nil && now.timeIntervalSince1970 - s.last < idle
    }

    /// How long it has lasted (so far, if running), or nil if there was no session.
    static func elapsed(_ date: String, now: Date = Date()) -> TimeInterval? {
        guard let s = read(date) else { return nil }
        let t = now.timeIntervalSince1970
        let stop = s.end ?? (t - s.last < idle ? t : s.last)
        return max(0, stop - s.start - pausedTotal(date, now: now))
    }

    /// "42:10", or "1:02:10" past an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let t = max(0, Int(seconds))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }
}
