import Foundation
import Combine
import Observation
import UserNotifications
import StrandAnalytics

// MARK: - Settings

/// How the rest between sets ends: by heart rate within per-exercise limits, a fixed time, or not at all.
enum TBRestSettings {
    enum Mode: String, CaseIterable, Identifiable {
        case smart, s60, s90, s120, s180, off
        var id: String { rawValue }
        var title: String {
            switch self {
            case .smart: return "Smart · heart rate"
            case .s60: return "60 s"
            case .s90: return "90 s"
            case .s120: return "2 min"
            case .s180: return "3 min"
            case .off: return "Off"
            }
        }
        var seconds: TimeInterval? {
            switch self {
            case .s60: return 60
            case .s90: return 90
            case .s120: return 120
            case .s180: return 180
            case .smart, .off: return nil
            }
        }
    }

    private static let modeKey = "toolbox.rest.mode"
    private static let nudgeKey = "toolbox.rest.nudge"
    private static let notifyKey = "toolbox.rest.notify"
    private static let spotKey = "toolbox.rest.spotSets"

    static var mode: Mode {
        get { UserDefaults.standard.string(forKey: modeKey).flatMap(Mode.init(rawValue:)) ?? .smart }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: modeKey) }
    }
    /// A second buzz 60 s after the first if no set has been logged.
    static var nudge: Bool {
        get { UserDefaults.standard.object(forKey: nudgeKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: nudgeKey) }
    }
    /// A phone notification when the strap can't buzz.
    static var notify: Bool {
        get { UserDefaults.standard.object(forKey: notifyKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: notifyKey) }
    }

    /// Spot the next set from heart rate: a climb during a rest stops it, and a drop after the climb asks to
    /// log the set. Nothing is logged without a tap.
    static var spotSets: Bool {
        get { UserDefaults.standard.object(forKey: spotKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: spotKey) }
    }

    /// Never before / always by, in seconds, by how heavy the exercise is (its lowest target reps).
    static func window(repLow: Int) -> (min: TimeInterval, max: TimeInterval, label: String) {
        if repLow <= 6 { return (120, 210, "Heavy") }
        if repLow <= 10 { return (90, 150, "Medium") }
        return (60, 120, "Light")
    }
}

// MARK: - Per-set heart rate and session heart rate

/// Heart rate kept with the gym log: each set's peak and the rest taken before it, and each session's
/// average and max. Its own file (included in the backup), so gym.json stays in the Android shape.
@Observable
final class TBGymHRStore {
    static let shared = TBGymHRStore()

    struct SetHR: Codable, Hashable {
        var peak: Int?
        /// Seconds rested before this set.
        var rest: Int?
        /// When the set was logged (Unix seconds), for its marker on the session graph.
        var at: Double? = nil
    }

    struct SessionHR: Codable, Hashable {
        var sum: Double = 0
        var count: Int = 0
        var max: Int = 0
        var avg: Int? { count > 0 ? Int((sum / Double(count)).rounded()) : nil }
    }

    /// "date|exercise|set index" → that set's heart rate.
    var sets: [String: SetHR] = [:] { didSet { save() } }
    /// date → the session's heart rate.
    var sessions: [String: SessionHR] = [:]

    @ObservationIgnored private var lastSessionSave = Date.distantPast
    @ObservationIgnored private var loading = false

    private struct Snapshot: Codable {
        var sets: [String: SetHR]?
        var sessions: [String: SessionHR]?
    }

    static var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("toolbox-gymhr.json")
    }

    init() {
        guard let data = try? Data(contentsOf: Self.fileURL),
              let s = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        loading = true
        sets = s.sets ?? [:]
        sessions = s.sessions ?? [:]
        loading = false
    }

    private func save() {
        guard !loading else { return }
        let s = Snapshot(sets: sets, sessions: sessions)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: Self.fileURL, options: .atomic) }
    }

    static func key(_ date: String, _ name: String, _ index: Int) -> String { "\(date)|\(name)|\(index)" }

    func set(_ date: String, _ name: String, _ index: Int) -> SetHR? { sets[Self.key(date, name, index)] }

    func record(_ hr: SetHR, _ date: String, _ name: String, _ index: Int) {
        sets[Self.key(date, name, index)] = hr
    }

    /// A set was deleted: drop its entry and move the later sets of that exercise down one.
    func removeSet(_ date: String, _ name: String, _ index: Int, count: Int) {
        var s = sets
        s[Self.key(date, name, index)] = nil
        if index + 1 < count {
            for i in (index + 1)..<count {
                s[Self.key(date, name, i - 1)] = s[Self.key(date, name, i)]
                s[Self.key(date, name, i)] = nil
            }
        }
        sets = s
    }

    /// A heart rate reading during a running session. Written to disk at most every 30 s.
    func addSessionSample(_ date: String, _ bpm: Int) {
        var s = sessions[date] ?? SessionHR()
        s.sum += Double(bpm)
        s.count += 1
        s.max = max(s.max, bpm)
        sessions[date] = s
        if Date().timeIntervalSince(lastSessionSave) > 30 {
            lastSessionSave = Date()
            save()
        }
    }
}

// MARK: - Rest coach

/// Ends each rest at the right moment and buzzes the strap. After a set it notes the set's peak heart
/// rate and sets a ready line (the higher of halfway from that peak back to resting heart rate, and 55% of
/// max heart rate). It buzzes once heart rate has stayed at or under the line for 5 s, but never before
/// the exercise's minimum rest, and always by its maximum. With no heart rate, or a fixed rest time, it
/// buzzes at the time. A phone notification stands in when the strap can't buzz.
///
/// The strap sends heart rate about once a second while it's connected, which keeps NOOP running in the
/// background, so the 1 s check keeps going with the phone locked.
@MainActor @Observable
final class TBRestCoach {
    static let shared = TBRestCoach()

    struct Rest: Equatable {
        let exercise: String
        let setNumber: Int
        var start: Date
        let minRest: TimeInterval
        let maxRest: TimeInterval
        /// Nil = time only (no heart rate, or a fixed rest).
        let ready: Int?
        let peak: Int?
        var belowSince: Date? = nil
        var doneAt: Date? = nil
        var reason: String? = nil
        var strapBuzzed = false
        var nudged = false
        /// Climbs are looked for from here on: the rest's start, or when "Not a set" was last tapped.
        var spotFrom: Date? = nil
    }

    /// A set spotted from heart rate and not yet logged. Live while `end` is nil (the rest stopped at
    /// `start`); a draft once heart rate has come off the set's peak and the next rest is counting.
    struct SpottedSet: Equatable {
        let exercise: String
        /// The set's number (1-based) on that exercise.
        let setNumber: Int
        /// Where the climb began; the rest before it ran from the rest's start to here.
        let start: Date
        let restBefore: TimeInterval
        var peak: Int
        var peakAt: Date
        var end: Date? = nil
        var isLive: Bool { end == nil }
    }

    struct Sample: Equatable { let at: Date; let bpm: Int }

    private(set) var rest: Rest? {
        didSet {
            // The Lock Screen banner follows a rest starting, restarting, ending or turning ready.
            if (oldValue == nil) != (rest == nil) || oldValue?.start != rest?.start || oldValue?.doneAt != rest?.doneAt {
                TBWorkoutActivity.post()
            }
        }
    }
    /// The set heart rate says you started without logging it, if any. See `SpottedSet`.
    private(set) var spotted: SpottedSet? {
        didSet { if oldValue != spotted { TBWorkoutActivity.post() } }
    }
    /// The rest a live spotted set stopped, kept so "Not a set" can put it back.
    @ObservationIgnored private var stoppedRest: Rest?

    // Set spotting thresholds: a climb of `climbBy` over the rest's low for `holdFor` seconds, no earlier
    // than `earliest` into the rest. The set is over once its peak has stood for `holdFor` seconds and
    // heart rate is `dropBy` under it.
    static let climbBy = 15, dropBy = 3
    static let holdFor: TimeInterval = 8, earliest: TimeInterval = 45

    /// Readings from the last two hours.
    private(set) var samples: [Sample] = []

    /// Set while the gym session is paused: no rest checks, no set spotting, no "Rest's up" alert.
    private(set) var pausedAt: Date?

    @ObservationIgnored private var subscription: AnyCancellable?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastSetAt: Date?
    @ObservationIgnored private var askedForNotifications = false
    private static let notificationID = "toolbox.rest.ready"

    /// The strap's current heart rate: NOOP's smoothed value, else the raw one (nil while it can't read one).
    var heartRate: Int? {
        guard let app = AppModel.shared, let v = app.bpm ?? app.live.heartRate, v > 30, v < 240 else { return nil }
        return v
    }

    // MARK: Live heart rate stream

    /// NOOP streams live heart rate from the strap only while something asks for it (the Live tab, a
    /// live workout). The gym log asks while it's on screen and for as long as today's gym session is
    /// running, so the rest buzz keeps its heart rate with the phone locked. Balanced through NOOP's
    /// ref-counted start/stop, so it never turns the stream off under another screen.
    @ObservationIgnored private var holdingRealtime = false
    @ObservationIgnored private var logVisible = false

    func gymLogVisible(_ visible: Bool) {
        logVisible = visible
        attach()
        syncRealtime()
    }

    private func syncRealtime(now: Date = Date()) {
        let want = logVisible || TBSessionTimer.running(TBGymStore.key(now), now: now)
        guard want != holdingRealtime, let app = AppModel.shared else { return }
        if want { app.startRealtimeHR() } else { app.stopRealtimeHR() }
        holdingRealtime = want
    }

    /// Starts listening to the strap's heart rate. Safe to call repeatedly.
    func attach() {
        if subscription == nil, let live = AppModel.shared?.live {
            subscription = live.$heartRate
                .receive(on: RunLoop.main)
                .sink { [weak self] v in MainActor.assumeIsolated { self?.onSample(v) } }
        }
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
    }

    /// The strap publishes heart rate only when it changes, so readings are taken once a second from the
    /// current value (on the timer, and on each change), not from the changes alone.
    private func onSample(_ v: Int?) { tick() }

    private func record(_ now: Date) {
        guard let v = heartRate else { return }
        if let last = samples.last, now.timeIntervalSince(last.at) < 0.9 { return }
        samples.append(Sample(at: now, bpm: v))
        if let first = samples.first, now.timeIntervalSince(first.at) > 7_260 {
            samples.removeAll { now.timeIntervalSince($0.at) > 7_200 }
        }
        let today = TBGymStore.key(now)
        if pausedAt == nil, TBSessionTimer.running(today, now: now) { TBGymHRStore.shared.addSessionSample(today, v) }
    }

    // MARK: Sets

    /// A set was logged today: record its peak and the rest before it, and start the next rest.
    func setLogged(exercise: String, setIndex: Int, repLow: Int) {
        attach()
        let now = Date()
        let today = TBGymStore.key(now)
        let windowStart = max(lastSetAt ?? .distantPast, now.addingTimeInterval(-180))
        var peak = samples.filter { $0.at >= windowStart }.map(\.bpm).max()
        var restBefore = rest.map { Int(now.timeIntervalSince($0.start)) }.flatMap { $0 <= 900 ? $0 : nil }
        // A spotted set on this exercise is the set being logged: its rest is the one before the climb, and
        // its peak is the set's own (a draft's rest has already started from it).
        pausedAt = nil
        let sp = spotted.flatMap { $0.exercise == exercise ? $0 : nil }
        if let sp {
            restBefore = Int(sp.restBefore)
            peak = max(sp.peak, sp.isLive ? (peak ?? 0) : 0)
        }
        spotted = nil
        stoppedRest = nil
        if peak != nil || restBefore != nil {
            TBGymHRStore.shared.record(.init(peak: peak, rest: restBefore, at: now.timeIntervalSince1970), today, exercise, setIndex)
        }
        lastSetAt = now
        if let sp, !sp.isLive, let r = rest {
            // The rest after it is already running, from its peak: keep it, and keep the rest bar on it too
            // (the log has just restarted that bar from now).
            TBRestTimer.start(after: "\(exercise) · set \(setIndex + 1)", at: r.start)
            return
        }
        cancelNotification()

        let mode = TBRestSettings.mode
        guard mode != .off else { rest = nil; return }
        let w = TBRestSettings.window(repLow: repLow)
        let fixed = mode.seconds
        let ready: Int? = fixed == nil ? peak.map { readyLine(peak: $0) } : nil
        rest = Rest(exercise: exercise, setNumber: setIndex + 1, start: now,
                    minRest: fixed ?? w.min, maxRest: fixed ?? w.max, ready: ready, peak: peak)
        scheduleNotification(at: now.addingTimeInterval(fixed ?? w.max))
    }

    /// The higher of halfway from `peak` back to resting heart rate, and 55% of max heart rate.
    func readyLine(peak: Int) -> Int {
        let app = AppModel.shared
        let resting = app.map { Self.restingHR(Array($0.repo.days.suffix(14).compactMap(\.restingHr))) } ?? 60
        let hrMax = Double(app?.profile.hrMax ?? 185)
        let halfway = resting + 0.5 * (Double(peak) - resting)
        return Int(max(halfway, 0.55 * hrMax).rounded())
    }

    /// The average resting heart rate of the last 7 days with one, or 60.
    private static func restingHR(_ recent: [Int]) -> Double {
        let vals = recent.suffix(7)
        return vals.isEmpty ? 60 : Double(vals.reduce(0, +)) / Double(vals.count)
    }

    /// The rest bar's restart: the same rest again from now.
    func restart() {
        guard var r = rest else { return }
        r.start = Date()
        r.belowSince = nil
        r.doneAt = nil
        r.reason = nil
        r.strapBuzzed = false
        r.nudged = false
        r.spotFrom = nil
        rest = r
        scheduleNotification(at: r.start.addingTimeInterval(r.maxRest))
    }

    func stop() {
        pausedAt = nil
        rest = nil
        spotted = nil
        stoppedRest = nil
        cancelNotification()
    }

    /// "Not a set": a live spotted set goes back to the rest it stopped, and climbs are looked for afresh
    /// from now; a draft is just dropped, and the rest after it keeps counting.
    func notASet() {
        guard let sp = spotted else { return }
        spotted = nil
        if sp.isLive, var r = stoppedRest {
            r.spotFrom = Date()
            rest = r
            TBRestTimer.start(after: "\(r.exercise) · set \(r.setNumber)", at: r.start)
            if r.doneAt == nil { scheduleNotification(at: r.start.addingTimeInterval(r.maxRest)) }
        }
        stoppedRest = nil
    }

    // MARK: Pause

    /// The session was paused: hold the rest, and drop a set being spotted (its rest goes back as it was).
    func pause(at now: Date = Date()) {
        guard pausedAt == nil else { return }
        if let sp = spotted, sp.isLive { notASet() }
        pausedAt = now
        cancelNotification()
    }

    /// The session carries on: the rest's clock moves on by the time paused, and its alert is booked again.
    func resume(at now: Date = Date()) {
        guard let p = pausedAt else { return }
        pausedAt = nil
        let d = max(0, now.timeIntervalSince(p))
        lastSetAt = lastSetAt.map { $0.addingTimeInterval(d) }
        guard var r = rest else { return }
        r.start = r.start.addingTimeInterval(d)
        r.belowSince = nil
        r.doneAt = r.doneAt.map { $0.addingTimeInterval(d) }
        r.spotFrom = now
        rest = r
        if r.doneAt == nil { scheduleNotification(at: r.start.addingTimeInterval(r.maxRest)) }
    }

    // MARK: Checking

    private func tick() {
        let now = Date()
        syncRealtime(now: now)
        record(now)
        if pausedAt != nil { return }
        if let sp = spotted, sp.isLive { watchSet(sp, now: now); return }
        guard var r = rest else { return }
        let elapsed = now.timeIntervalSince(r.start)
        if elapsed > 900 { stop(); return }
        if spotClimb(r, now: now) { return }

        if let done = r.doneAt {
            if TBRestSettings.nudge && !r.nudged && now.timeIntervalSince(done) >= 60 {
                r.nudged = true
                rest = r
                if !buzz() { notifyNow(title: "Still resting", body: "\(r.exercise): time for the next set") }
            }
            return
        }

        let hr = heartRate
        if let ready = r.ready, let hr, hr <= ready {
            if r.belowSince == nil { r.belowSince = now }
        } else {
            r.belowSince = nil
        }

        var reason: String?
        if elapsed >= r.minRest, let below = r.belowSince, now.timeIntervalSince(below) >= 5, let hr {
            reason = "Recovered to \(hr) bpm"
        } else if elapsed >= r.maxRest {
            if let hr, let ready = r.ready, hr > ready { reason = "Time's up, HR still \(hr)" }
            else { reason = "Rest time's up" }
        }
        guard let reason else {
            if r != rest { rest = r }
            return
        }
        r.doneAt = now
        r.strapBuzzed = buzz()
        r.reason = r.strapBuzzed ? "\(reason) · strap buzzed" : reason
        rest = r
        if r.strapBuzzed {
            cancelNotification()
        } else if elapsed < r.maxRest - 2 {
            // The strap couldn't buzz and the scheduled notification is still to come: send it now.
            notifyNow(title: "Rest's up", body: "\(r.exercise) · next set")
        }
    }

    // MARK: Spotting sets

    /// During a rest: a climb of `climbBy` over the rest's low, held for `holdFor` s, means the next set has
    /// started. The rest stops at the start of the climb (so its length is the real rest) and a live set
    /// takes over. Not while a draft is waiting to be logged, so two unlogged sets never stack up.
    private func spotClimb(_ r: Rest, now: Date) -> Bool {
        guard TBRestSettings.spotSets, spotted == nil else { return false }
        let from = max(r.start, r.spotFrom ?? r.start)
        guard now.timeIntervalSince(r.start) >= Self.earliest, now.timeIntervalSince(from) >= 20 else { return false }
        let pts = samples.filter { $0.at >= from }
        guard let low = pts.map(\.bpm).min(), let lowAt = pts.last(where: { $0.bpm == low })?.at else { return false }
        let recent = pts.filter { now.timeIntervalSince($0.at) <= Self.holdFor }
        guard recent.count >= 5, let first = recent.first, now.timeIntervalSince(first.at) >= Self.holdFor - 2,
              recent.allSatisfy({ $0.bpm >= low + Self.climbBy }) else { return false }
        // The climb began at the last reading near the low.
        let start = pts.last(where: { $0.at >= lowAt && $0.bpm <= low + 3 })?.at ?? lowAt
        let top = recent.max { $0.bpm < $1.bpm }!
        stoppedRest = r
        rest = nil
        TBRestTimer.stop()
        // The rest's "Rest's up" alert stays booked: if the climb was a walk to the rack and not a set, it
        // still comes when the rest would have ended. A set that ends books the next rest's in its place,
        // and logging the set cancels it.
        // The set is on the exercise you rested from, unless that one is done: then it's the next one still
        // to do, the same exercise the Live Activity moves on to.
        let gym = TBGymStore.shared
        let today = TBGymStore.key(now)
        let logs = gym.workout(now)
        let name = Self.spottedExercise(after: r.exercise, logs: logs, finished: TBGymFinished.get(today),
                                        isCardio: { gym.exercise($0).isCardio })
        let setNumber = name == r.exercise ? r.setNumber + 1
            : (logs.first { $0.name == name }?.sets.count ?? 0) + 1
        spotted = SpottedSet(exercise: name, setNumber: setNumber, start: start,
                             restBefore: start.timeIntervalSince(r.start), peak: top.bpm, peakAt: top.at)
        return true
    }

    /// Which exercise a set spotted after resting from `rested` is on: `rested` itself while it still has
    /// sets to go, else the next unfinished lifting exercise after it in today's order (wrapping round), and
    /// `rested` again when nothing else is left. Cardio is skipped: a climb during a rest is a lift.
    static func spottedExercise(after rested: String, logs: [TBExerciseLog], finished: Set<String>,
                                isCardio: (String) -> Bool) -> String {
        func done(_ l: TBExerciseLog) -> Bool { finished.contains(l.name) || TBGymFinished.reachedTarget(l) }
        guard let i = logs.firstIndex(where: { $0.name == rested }), done(logs[i]) else { return rested }
        let after = Array(logs[(i + 1)...]) + Array(logs[..<i])
        return after.first { !done($0) && !isCardio($0.name) }?.name ?? rested
    }

    /// During a live spotted set: follow its peak, and once the peak has stood for `holdFor` s and heart
    /// rate is `dropBy` under it, the set is over. It becomes a draft to log, and the next rest starts
    /// counting from 0:00 there and then.
    private func watchSet(_ sp: SpottedSet, now: Date) {
        var sp = sp
        // A "set" still going after 10 minutes was something else: let it go, and the rest with it.
        if now.timeIntervalSince(sp.start) > 600 { spotted = nil; stoppedRest = nil; return }
        if let hr = heartRate, hr > sp.peak { sp.peak = hr; sp.peakAt = now }
        // Heart rate keeps climbing for a while after the last rep, so waiting for a long, steady fall left
        // the set's clock running well into the rest. A peak that has stood for `holdFor` s with heart rate
        // now under it is enough.
        let after = samples.filter { $0.at > sp.peakAt }
        let dropped = after.count >= 5 && now.timeIntervalSince(sp.peakAt) >= Self.holdFor
            && (heartRate ?? after.last!.bpm) <= sp.peak - Self.dropBy
        guard dropped else {
            if sp != spotted { spotted = sp }
            return
        }
        sp.end = sp.peakAt
        let base = stoppedRest
        stoppedRest = nil
        spotted = sp
        let mode = TBRestSettings.mode
        guard mode != .off, let base else { return }
        let ready: Int? = base.ready == nil ? nil : readyLine(peak: sp.peak)
        // The rest starts from 0:00 now, when the set is called over, not back at the peak.
        rest = Rest(exercise: sp.exercise, setNumber: sp.setNumber, start: now,
                    minRest: base.minRest, maxRest: base.maxRest, ready: ready, peak: sp.peak)
        TBRestTimer.start(after: "\(sp.exercise) · set \(sp.setNumber)", at: now)
        scheduleNotification(at: now.addingTimeInterval(base.maxRest))
    }

    /// Buzzes the strap if it's connected and bonded. False when it couldn't.
    private func buzz() -> Bool {
        guard let app = AppModel.shared, app.live.connected, app.live.encryptedBond else { return false }
        app.buzzStrapOnce()
        return true
    }

    /// Estimated seconds until heart rate reaches the ready line, from how fast it fell over the last 20 s.
    func secondsToReady(now: Date = Date()) -> Int? {
        guard let r = rest, r.doneAt == nil, let ready = r.ready, let hr = heartRate, hr > ready else { return nil }
        let recent = samples.filter { now.timeIntervalSince($0.at) <= 20 && $0.at >= r.start }
        guard let first = recent.first, let last = recent.last, last.at.timeIntervalSince(first.at) >= 8 else { return nil }
        let slope = Double(last.bpm - first.bpm) / last.at.timeIntervalSince(first.at)
        guard slope < -0.05 else { return nil }
        let secs = Double(hr - ready) / -slope
        let floorToMin = max(0, r.minRest - now.timeIntervalSince(r.start))
        let est = max(secs, floorToMin)
        return est < 300 ? Int(est.rounded()) : nil
    }

    // MARK: Notifications

    private func scheduleNotification(at date: Date) {
        cancelNotification()
        guard TBRestSettings.notify, let r = rest else { return }
        let center = UNUserNotificationCenter.current()
        if !askedForNotifications {
            askedForNotifications = true
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        let content = UNMutableNotificationContent()
        content.title = "Rest's up"
        content.body = "\(r.exercise) · next set"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, date.timeIntervalSinceNow), repeats: false)
        center.add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: trigger))
    }

    private func notifyNow(title: String, body: String) {
        guard TBRestSettings.notify else { return }
        cancelNotification()
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notificationID, content: content, trigger: nil))
    }

    private func cancelNotification() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.notificationID])
    }

    // MARK: Zones

    /// The heart rate zone (1–5) for `bpm`, from NOOP's zones; nil below zone 1.
    static func zone(_ bpm: Int) -> Int? {
        guard let set = AppModel.shared?.profile.hrZoneSet else { return nil }
        return set.zones.last { Double(bpm) >= $0.lower }?.number
    }
}

/// Pausing a gym session: the session clock, the rest timer and the rest coach stop and start together.
@MainActor
enum TBGymPause {
    static func pause(now: Date = Date()) {
        let today = TBGymStore.key(now)
        guard TBSessionTimer.running(today, now: now), !TBSessionTimer.paused(today, now: now) else { return }
        TBRestTimer.pause(at: now)
        TBRestCoach.shared.pause(at: now)
        TBSessionTimer.pause(today, now: now)
    }

    /// No-op when the session isn't paused.
    static func resume(now: Date = Date()) {
        let today = TBGymStore.key(now)
        guard TBSessionTimer.paused(today, now: now) else { return }
        TBRestTimer.resume(at: now)
        TBRestCoach.shared.resume(at: now)
        TBSessionTimer.resume(today, now: now)
    }
}
