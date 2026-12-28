import Foundation
import ActivityKit

/// Toolbox (fork): the gym log's session on the Lock Screen, in Notification Center and in the Dynamic
/// Island. It rides NOOP's own Lift Log banner (`LiftActivityAttributes`, `LiftLiveActivityController`):
/// when no Lift Log session is running, the app shows this one instead, with the exercise you're on, the
/// set, the time rested so far counting up, what's
/// next, and the heart rate. The banner's clocks tick on their own; the app pushes only when something
/// changes, and the gym log posts `changed` whenever it does.
@MainActor
enum TBWorkoutActivity {
    /// Posted when anything the banner shows may have changed: a set, an exercise, the rest, the session.
    nonisolated static let changed = Notification.Name("toolbox.workout.changed")

    nonisolated static func post() { NotificationCenter.default.post(name: changed, object: nil) }

    private static let hrBannerOffKey = "toolbox.liveActivity.hrOff.v1"

    /// Once: turns off NOOP's everyday heart-rate banner, which this fork replaces with the workout one.
    /// The switch stays in Settings for anyone who wants it back.
    static func turnOffHeartRateBannerOnce() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: hrBannerOffKey) else { return }
        d.set(false, forKey: UnitPrefs.liveActivityKey)
        d.set(true, forKey: hrBannerOffKey)
    }

    /// The banner for today's gym session, or nil when none is running.
    static func state(bpm: Int?, now: Date = Date()) -> LiftActivityAttributes.ContentState? {
        let today = TBGymStore.key(now)
        guard TBSessionTimer.running(today, now: now) else { return nil }
        let gym = TBGymStore.shared
        let logs = gym.workout(now)
        let finished = TBGymFinished.get(today)
        func done(_ l: TBExerciseLog) -> Bool { finished.contains(l.name) || TBGymFinished.reachedTarget(l) }
        let doneCount = logs.filter(done).count
        // A set spotted from heart rate names its exercise (TBRestCoach.spottedExercise), so the banner shows
        // the same one the gym log files it under; otherwise the first exercise still to do.
        let spottedOn = TBRestCoach.shared.spotted.flatMap { sp in logs.first { $0.name == sp.exercise } }
        let current = spottedOn ?? logs.first { !done($0) }
        let rest = TBRestCoach.shared.rest
        let restStart = TBRestTimer.startedAt(now: now)
        let resting = restStart != nil

        let exercise: String
        let status: String
        var detail: String?
        let paused = TBSessionTimer.paused(today, now: now)
        if paused {
            // Paused: the clock stands still and nothing counts.
            exercise = current?.name ?? (logs.isEmpty ? "Workout" : "All exercises done")
            status = "Paused"
        } else if let current {
            let def = gym.exercise(current.name)
            exercise = current.name
            if def.isCardio {
                status = "Cardio"
                detail = current.cardio.isEmpty ? current.target.map { "\($0) min planned" } : TBGymStore.cardioText(current.cardio)
            } else {
                let n = current.sets.count
                if let sp = TBRestCoach.shared.spotted, sp.isLive, sp.exercise == current.name {
                    status = "Set \(n + 1) · spotted"
                } else if resting, let sp = TBRestCoach.shared.spotted, !sp.isLive, sp.exercise == current.name {
                    status = "Resting after set \(n + 1) · log it"
                } else if resting {
                    status = rest?.doneAt != nil ? "Ready for set \(n + 1)" : "Resting after set \(max(n, 1))"
                } else {
                    status = current.target.map { "Set \(n + 1) of \($0)" } ?? "Set \(n + 1)"
                }
                detail = current.sets.last.map { "\(TBGymStore.kg($0.weight)) × \($0.reps)" }
            }
        } else {
            exercise = logs.isEmpty ? "Workout" : "All exercises done"
            status = "\(doneCount) of \(logs.count) done"
        }

        let next: String
        if let current, let i = logs.firstIndex(where: { $0.name == current.name }),
           let after = (Array(logs[(i + 1)...]) + Array(logs[..<i])).first(where: { $0.name != current.name && !done($0) }) {
            next = "Next: \(after.name) · \(doneCount) of \(logs.count) done"
        } else {
            next = logs.isEmpty ? "" : "\(doneCount) of \(logs.count) done"
        }

        // Resting: count UP from the rest's start, the time rested so far, the same as the in-app rest bar
        // (Kai, 6 Dec: "how long I have rested instead of how long more to rest"). With no end date the
        // widget's clock counts up; "Ready for set N" in the status says when heart rate says go. Working:
        // count up from the session's start.
        // A set spotted from heart rate counts up from where the climb began.
        let liveSet = TBRestCoach.shared.spotted.flatMap { $0.isLive ? $0.start : nil }
        // Working counts up the session's time less its pauses, the same as the session bar.
        let stageStart = resting ? (restStart ?? now) : (liveSet ?? TBSessionTimer.clockStart(today, now: now) ?? now)
        let restEnds: Date? = nil
        // The rest ring: it fills toward the rest's target (the heart-rate window's latest, or the fixed rest),
        // and shows full and green once heart rate says ready.
        var restTarget: Date?
        if resting, !paused, let start = restStart {
            if let r = rest, r.maxRest > 0 {
                restTarget = start.addingTimeInterval(r.maxRest)
            } else if let s = TBRestSettings.mode.seconds {
                restTarget = start.addingTimeInterval(s)
            }
        }
        let ready = resting && rest?.doneAt != nil
        return LiftActivityAttributes.ContentState(
            isResting: resting, exercise: exercise, status: status, detail: detail, bpm: bpm, next: next,
            stageStartedAt: stageStart, restEndsAt: restEnds,
            restTargetAt: restTarget, restReady: resting ? ready : nil, readyBpm: resting ? rest?.ready : nil,
            pausedClock: paused ? TBSessionTimer.clock(TBSessionTimer.elapsed(today, now: now) ?? 0) : nil)
    }
}
