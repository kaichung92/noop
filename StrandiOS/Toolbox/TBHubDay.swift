import SwiftUI
import StrandDesign

// MARK: - The day

/// The day the hub's cards show, and how it sits against today.
struct TBHubDay: Equatable {
    let key: String
    /// NOOP's day, which rolls at 04:00 or on waking, as on Calories.
    let today: String
    /// The date on the clock. A workout started now is logged under it, and so is a weigh-in.
    let clock: String

    var isToday: Bool { key == today }
    var isFuture: Bool { key > today }
    var isPast: Bool { key < today }
    var date: Date { TBDay.date(key) ?? Date() }
}

// MARK: - Gym

/// The workout behind a day's Gym card, and where it stands.
struct TBHubWorkout {
    enum State: Equatable {
        /// Trained and, today, finished.
        case done
        /// Today's, part way through.
        case inProgress
        /// On the log with nothing done yet.
        case planned
        /// Nothing on today's log: the plan's day at this index is up.
        case next(Int)
        case rest
        /// Today is a holiday with nothing on the log: nothing is due, and the plan waits.
        case holiday
        case empty
    }

    /// The gym log's day it is on.
    let key: String
    let logs: [TBExerciseLog]
    let state: State
    /// Its session clock is going.
    let running: Bool
    /// Exercises done: at their planned sets, or moved past.
    let doneCount: Int
    /// How long its session lasted, or has so far; nil when it wasn't timed.
    let minutes: Double?

    @MainActor
    init(_ day: TBHubDay, gym: TBGymStore) {
        key = Self.logKey(day, gym: gym)
        logs = gym.workouts[key] ?? []
        running = day.isToday && TBSessionTimer.running(key)
        doneCount = TBGymFinished.doneCount(logs, key)
        minutes = TBSessionTimer.elapsed(key).map { $0 / 60 }
        let finished = doneCount == logs.count || (!running && minutes != nil)
        let next = day.isToday && gym.activePlan?.days.isEmpty == false ? gym.nextPlanDay : nil
        state = Self.state(isToday: day.isToday, logged: !logs.isEmpty, trained: logs.contains(where: \.hasData),
                           finished: finished, running: running,
                           resting: TBDayTypeStore.shared.isGymRestDay(day.key),
                           holiday: TBDayTypeStore.shared.isHoliday(day.key), next: next)
    }

    /// Workouts are logged under the date on the clock, which after midnight is a day ahead of NOOP's. Today's
    /// card stays on the evening's workout until one is begun on the new date.
    @MainActor
    private static func logKey(_ day: TBHubDay, gym: TBGymStore) -> String {
        guard day.isToday, day.clock != day.key else { return day.key }
        let logs = gym.workouts[day.clock] ?? []
        let begun = logs.contains(where: \.hasData) || TBSessionTimer.running(day.clock)
            || (!logs.isEmpty && gym.planTurns.picks[day.clock] != nil)
        return begun ? day.clock : day.key
    }

    static func state(isToday: Bool, logged: Bool, trained: Bool, finished: Bool, running: Bool,
                      resting: Bool, holiday: Bool = false, next: Int?) -> State {
        if logged {
            guard isToday else { return trained ? .done : .planned }
            if trained && finished { return .done }
            return trained || running ? .inProgress : .planned
        }
        if resting { return .rest }
        if holiday && isToday { return .holiday }
        return next.map(State.next) ?? .empty
    }

    /// The day in a word or two, for the week chart: what was or will be trained, else its type.
    func name(type: TBDayType?, gym: TBGymStore) -> String {
        if let title = gym.shortTitle(logs) { return title }
        if case .next(let i) = state, type == nil || type == .training { return gym.planDay(at: i)?.name ?? "" }
        return type?.title ?? ""
    }
}

/// The Gym card: the day's workout with the one thing to do about it, Start, Continue or Open. What else
/// can be done (skip, another plan day, rest, a blank log) is under •••.
struct TBHubGymCard: View {
    let day: TBHubDay
    let workout: TBHubWorkout
    /// This card's button is the next thing to do today.
    let isNext: Bool
    @State private var gym = TBGymStore.shared
    /// The plan day tapped, by name; nil is the one that's next.
    @State private var picked: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TBHubTitle(title, done: workout.state == .done) {
                    TBToolboxRouter.shared.open(.gym)
                } sub: {
                    if workout.state == .inProgress { progress } else { Text(sub) }
                }
                actions
            }
            picker
            if let exercises {
                Text(exercises).font(.system(size: 12)).foregroundColor(.tbMuted)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .tbHubCard(outlined: workout.running && workout.state == .inProgress)
        .onChange(of: gym.nextPlanDay) { _, _ in picked = nil }
        .onChange(of: day.key) { _, _ in picked = nil }
    }

    /// Every day of the plan, to change what Start starts, or what is already on the log with nothing done.
    @ViewBuilder
    private var picker: some View {
        switch workout.state {
        case .next(let next):
            TBPlanDayPicker(selected: chosen(next)) { picked = gym.planDay(at: $0)?.name }.padding(.vertical, 3)
        case .planned where gym.activePlan?.days.isEmpty == false && !day.isPast:
            TBPlanDayPicker(selected: gym.planDayIndex(covering: Set(workout.logs.map(\.name))), pick: change)
                .padding(.vertical, 3)
        default: EmptyView()
        }
    }

    /// The plan day Start starts: the one tapped, else the one that's next.
    private func chosen(_ next: Int) -> Int {
        gym.activePlan?.days.firstIndex { $0.name == picked } ?? next
    }

    // ── What it says ──

    /// The plan day up next (or tapped), or the one that was planned.
    private var planDay: TBPlanDay? {
        if case .next(let i) = workout.state { return gym.planDay(at: chosen(i)) }
        return workout.state == .planned ? gym.planDay(workout.logs) : nil
    }

    private var title: String {
        switch workout.state {
        case .done, .inProgress, .planned: return gym.workoutTitle(workout.logs)
        case .next: return planDay?.name ?? "Workout"
        case .rest: return "Rest day"
        case .holiday: return "No workout due"
        case .empty: return day.isToday ? "No workout yet" : "No workout"
        }
    }

    private var sub: String {
        switch workout.state {
        case .done: return doneText
        case .inProgress: return ""
        case .planned where day.isPast: return "Planned, nothing logged"
        case .planned, .next: return ahead
        case .rest where day.isToday: return gym.planDay(at: gym.nextPlanDay).map { "\($0.name) is up next time" } ?? "Nothing logged"
        case .rest, .empty: return day.isFuture ? "Nothing planned" : "Nothing logged"
        case .holiday: return afterHoliday
        }
    }

    /// "Push is next, from 4 Jan"
    private var afterHoliday: String {
        guard let next = gym.planDay(at: gym.nextPlanDay) else { return "You're on holiday" }
        let back = TBDayTypeStore.shared.holidayEnd(from: day.key).flatMap(TBDay.date)
        return "\(next.name) is next" + (back.map { ", from \($0.formatted(.dateTime.day().month(.abbreviated)))" } ?? "")
    }

    /// "9 exercises · 27 sets · 4.1 t · 58 min"
    private var doneText: String {
        let logs = workout.logs.filter(\.hasData)
        let sets = logs.reduce(0) { $0 + $1.sets.count }
        let cardio = logs.reduce(0.0) { $0 + $1.cardio.reduce(0) { $0 + $1.minutes } }
        var parts = ["\(logs.count) exercise\(logs.count == 1 ? "" : "s")"]
        if sets > 0 {
            parts.append("\(sets) set\(sets == 1 ? "" : "s")")
            parts.append(TBGymStore.volumeText(TBGymStore.volume(logs)))
        }
        if let minutes = workout.minutes, minutes >= 1 {
            parts.append(TBGymStore.minutesText(minutes))
        } else if cardio > 0 {
            parts.append("\(TBGymStore.minutesText(cardio)) cardio")
        }
        return parts.joined(separator: " · ")
    }

    /// "27 sets · about 1 h"
    private var ahead: String {
        // A workout put together by hand matches no plan day: read it as one.
        let day = planDay ?? TBPlanDay(name: "", items: workout.logs.map(gym.planItem))
        let sets = day.items.filter { !gym.exercise($0.name).isCardio }.reduce(0) { $0 + $1.target }
        let minutes = gym.usualMinutes(day)
        return [sets > 0 ? "\(sets) set\(sets == 1 ? "" : "s")" : nil,
                minutes > 0 ? "about \(TBGymStore.minutesText(Double(minutes)))" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// The exercises, while the workout is still ahead.
    private var exercises: String? {
        switch workout.state {
        case .next: return planDay.map { TBGymStore.shortList($0.items.map(\.name)) }
        case .planned: return TBGymStore.shortList(workout.logs.map(\.name))
        default: return nil
        }
    }

    /// "4 of 9 exercises · 12 sets · 32:10", ticking.
    private var progress: some View {
        let logs = workout.logs, key = workout.key
        let sets = logs.reduce(0) { $0 + $1.sets.count }
        return TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(["\(workout.doneCount) of \(logs.count) exercises", sets > 0 ? "\(sets) set\(sets == 1 ? "" : "s")" : nil,
                  Self.clock(key, now: ctx.date)].compactMap { $0 }.joined(separator: " · "))
        }
    }

    /// The session's time, nil when none is running.
    private static func clock(_ key: String, now: Date) -> String? {
        guard TBSessionTimer.running(key, now: now) else { return nil }
        if TBSessionTimer.paused(key, now: now) { return "paused" }
        return TBSessionTimer.elapsed(key, now: now).map(TBSessionTimer.clock)
    }

    // ── What it does ──

    @ViewBuilder
    private var actions: some View {
        switch workout.state {
        case .done:
            Button("Open", action: openLog).buttonStyle(TBHubButtonStyle())
        case .inProgress:
            Button("Continue", action: openLog).buttonStyle(TBHubButtonStyle(prominent: isNext))
        case .planned:
            more {
                copies
                Button("Remove", systemImage: "trash", role: .destructive) { gym.clearWorkout(on: logDate) }
            }
            Button(day.isToday ? "Start" : "Open", action: openLog).buttonStyle(TBHubButtonStyle(prominent: isNext))
        case .next(let next):
            more {
                Button("Skip \(gym.planDay(at: next)?.name ?? "")", systemImage: "forward.end") { gym.skipPlanDay() }
                Button("Rest today", systemImage: "bed.double") { TBDayTypeStore.shared.assignments[day.key] = .rest }
                Button("Blank workout", systemImage: "square.dashed", action: openLog)
            }
            Button("Start") { start(chosen(next)) }.buttonStyle(TBHubButtonStyle(prominent: isNext))
        case .rest where day.isToday:
            Button("Train anyway") { TBDayTypeStore.shared.trainAnyway(on: day.key) }.buttonStyle(TBHubButtonStyle())
        case .rest, .empty: add(addTitle)
        // The day stays a Holiday, so what there is to eat doesn't change.
        case .holiday: add("Train anyway")
        }
    }

    /// The plan's days, a day to copy or a blank workout; a plain button when there is only the last.
    @ViewBuilder
    private func add(_ title: String) -> some View {
        if gym.activePlan != nil || !sources.isEmpty {
            Menu {
                planDays(start)
                copies
                Button("Blank workout", systemImage: "square.dashed", action: openLog)
            } label: { Text(title) }
                .menuStyle(.button)
                .buttonStyle(TBHubButtonStyle(prominent: isNext))
        } else {
            Button(title, action: openLog).buttonStyle(TBHubButtonStyle(prominent: isNext))
        }
    }

    private var addTitle: String { day.isToday ? "Start workout" : day.isFuture ? "Plan workout" : "Add workout" }

    /// The ••• button.
    private func more<Items: View>(@ViewBuilder _ items: () -> Items) -> some View {
        Menu(content: items) { Image(systemName: "ellipsis") }
            .menuStyle(.button)
            .buttonStyle(TBHubButtonStyle(round: true))
            .accessibilityLabel("More for this workout")
    }

    /// The plan's days as menu items, with today's next one marked.
    private func planDays(_ pick: @escaping (Int) -> Void) -> some View {
        ForEach(Array((gym.activePlan?.days ?? []).enumerated()), id: \.offset) { i, d in
            Button { pick(i) } label: {
                Label(d.name, systemImage: day.isToday && i == gym.nextPlanDay ? "arrow.right.circle" : "circle")
            }
        }
    }

    /// The days of the week before with something logged, to copy as a plan.
    private var sources: [(key: String, date: Date)] {
        (1...7).compactMap { back in
            guard let date = Calendar.current.date(byAdding: .day, value: -back, to: logDate) else { return nil }
            let key = TBGymStore.key(date)
            return (gym.workouts[key] ?? []).contains(where: \.hasData) ? (key, date) : nil
        }
    }

    @ViewBuilder
    private var copies: some View {
        let sources = self.sources
        if !sources.isEmpty {
            Menu {
                ForEach(sources, id: \.key) { src in
                    Button("\(src.date.formatted(.dateTime.weekday(.wide))) · \(gym.shortTitle(gym.workouts[src.key] ?? []) ?? "Workout")") {
                        copy(src.key)
                    }
                }
            } label: { Label("Copy a day", systemImage: "doc.on.doc") }
        }
    }

    /// The day the card's workout is, or would be, logged under. One started now goes on the date on the clock,
    /// whatever day NOOP is still on.
    private var logKey: String { day.isToday && workout.logs.isEmpty ? day.clock : workout.key }
    private var logDate: Date { TBDay.date(logKey) ?? day.date }

    private func openLog() {
        TBToolboxRouter.shared.open(logKey == day.clock ? .gymLog : .gymDay(logKey))
    }

    /// Puts a plan day on the log. Today that starts it (its clock starts with the first logged set, not here)
    /// and moves the plan on; a day already past opens to fill in what was done; one to come is just planned, and
    /// moves the plan on once it is trained.
    private func start(_ index: Int) {
        gym.startPlanDay(index, on: logDate, advance: day.isToday)
        if !day.isFuture { openLog() }
    }

    /// Swaps the workout planned for the day.
    private func change(to index: Int) {
        gym.startPlanDay(index, on: logDate, advance: day.isToday)
    }

    private func copy(_ key: String) {
        gym.clearWorkout(on: logDate)
        gym.repeatDay(key, on: logDate)
        if workout.logs.isEmpty && !day.isFuture { openLog() }
    }
}

// MARK: - Food

/// The Food card's figures for a day, worked out from plain numbers.
struct TBHubFood: Equatable {
    struct Day {
        enum When { case past, today, future }
        var when: When
        /// The burn the day's target is built on: the whole day's (today's: by bedtime), or your usual one for a
        /// day still to come. Nil when NOOP has no figure.
        var burn: Double?
        /// NOOP's own figure for today so far; nil without one.
        var burnedSoFar: Double? = nil
        /// Nil when nothing was logged.
        var eaten: Double?
        /// The day's goal as kcal under burn.
        var goal: Double
        /// Cheat: no limit. Fast: nothing to eat.
        var isOpen = false
        var isFast = false
        /// Hours since food was last logged, on a Fast.
        var fasted: Double? = nil
        /// Food planned for a day still to come.
        var planned = 0.0
        var plannedItems = 0
    }

    /// The big number, and what it counts.
    let lead: String
    let label: String
    /// The big number is on the wrong side of the day's goal.
    let isOver: Bool
    let stats: [TBHubStat]

    init(_ d: Day) {
        switch d.when {
        case .today: self.init(today: d)
        case .past: self.init(past: d)
        case .future: self.init(future: d)
        }
    }

    /// Today leads with what is left to eat.
    private init(today d: Day) {
        let eaten = d.eaten ?? 0
        let limit = d.burn.map { max($0 - d.goal, 0) }
        if d.isFast {
            lead = d.fasted.map(TBFasting.hoursText) ?? "—"
            label = "fasted"
            isOver = false
        } else if d.isOpen {
            lead = tbFmt0(eaten)
            label = "kcal eaten, no limit"
            isOver = false
        } else {
            let left = limit.map { ($0 - eaten).rounded() }
            lead = left.map { tbFmt0(abs($0)) } ?? "—"
            isOver = (left ?? 0) < 0
            label = isOver ? "kcal over your target" : "kcal left to eat"
        }
        // By bedtime only means something once there is food in it (or on a Fast, where there won't be).
        let landing = eaten > 0 || d.isFast ? d.burn.map { tbSigned(eaten - $0) } : nil
        stats = [
            TBHubStat("Eaten", tbFmt0(eaten), Self.limitNote(d, limit)),
            TBHubStat("Burned", d.burnedSoFar.map(tbFmt0) ?? "—",
                      d.burnedSoFar.map { eaten > 0 ? "\(tbSigned(eaten - $0)) so far" : "so far" } ?? "no figure yet"),
            TBHubStat("By bedtime", landing ?? "—", d.isOpen ? "no goal" : "goal \(tbSigned(-d.goal))"),
        ]
    }

    /// A finished day leads with how it came out: the number on its bar.
    private init(past d: Day) {
        // A Fast with nothing logged was kept at 0.
        let eaten = d.eaten ?? (d.isFast ? 0 : nil)
        let limit = d.burn.map { max($0 - d.goal, 0) }
        var verdict = "not counted"
        if let eaten, let burn = d.burn {
            let missed = d.goal - (burn - eaten)
            let net = (eaten - burn).rounded()
            lead = tbSigned(net)
            label = net > 0 ? "kcal over what you burned" : "kcal under what you burned"
            isOver = net > 0 && missed > 0.5
            verdict = missed > 0.5 ? "missed by \(tbFmt0(missed))" : "reached"
        } else {
            lead = eaten.map(tbFmt0) ?? "—"
            label = eaten == nil ? "No food logged" : "kcal eaten"
            isOver = false
        }
        stats = [
            TBHubStat("Eaten", eaten.map(tbFmt0) ?? "—", Self.limitNote(d, limit)),
            TBHubStat("Burned", d.burn.map(tbFmt0) ?? "—", d.burn == nil ? "no figure" : "all day"),
            d.isOpen ? TBHubStat("Goal", "None", "cheat day") : TBHubStat("Goal", tbSigned(-d.goal), verdict),
        ]
    }

    /// A day to come leads with what there will be to eat, on your usual burn.
    private init(future d: Day) {
        let limit = d.burn.map { max($0 - d.goal, 0) }
        lead = d.isOpen ? "No limit" : d.isFast ? "0" : limit.map(tbFmt0) ?? "—"
        label = d.isOpen ? "cheat day" : d.isFast ? "kcal, a fast day" : "kcal to eat"
        isOver = false
        stats = [
            TBHubStat("Planned", tbFmt0(d.planned),
                      d.plannedItems == 0 ? "nothing yet" : "\(d.plannedItems) item\(d.plannedItems == 1 ? "" : "s")"),
            TBHubStat("Usual burn", d.burn.map(tbFmt0) ?? "—", d.burn == nil ? "no figure yet" : "a day"),
            d.isOpen ? TBHubStat("Goal", "None", "cheat day") : TBHubStat("Goal", tbSigned(-d.goal), "by bedtime"),
        ]
    }

    private static func limitNote(_ d: Day, _ limit: Double?) -> String {
        d.isOpen ? "no limit" : limit.map { "of \(tbFmt0($0))" } ?? "no target yet"
    }
}

extension TBHubFood {
    /// From the same day the week chart draws, so the card and its bar can't differ.
    @MainActor
    init(_ d: TBWeekBudgetDay, food: TBCalorieStore) {
        let planned = d.isFuture ? food.plannedEntries(d.date) : []
        let known = d.energy.map { $0.source != .none } ?? true
        self.init(Day(when: d.isToday ? .today : d.isFuture ? .future : .past,
                      // Today without a figure yet still has your usual burn to go by.
                      burn: d.burn > 0 && (known || d.isToday) ? d.burn : nil,
                      burnedSoFar: known ? d.energy?.outKcal : nil,
                      eaten: d.energy?.inKcal, goal: d.target,
                      isOpen: d.planned?.isOpen == true, isFast: d.planned?.isFast == true,
                      fasted: d.isToday && d.planned?.isFast == true ? TBFasting.hours() : nil,
                      planned: planned.reduce(0) { $0 + $1.kcal }, plannedItems: planned.count))
    }
}

/// The Food card: one big number, protein as a ring beside it, the three figures behind the number, and
/// today the ways to log. The top opens Calories on the same day.
struct TBHubFoodCard: View {
    let day: TBHubDay
    let figures: TBHubFood
    let protein: Double
    let proteinGoal: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { TBToolboxRouter.shared.open(day.isToday ? .food : .foodDay(day.key)) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(figures.lead)
                                .font(.system(size: 46, weight: .bold)).tracking(-1.5).monospacedDigit()
                                .foregroundColor(figures.isOver ? .tbLossRed : .tbText)
                                .lineLimit(1).minimumScaleFactor(0.6)
                                // The digits, without the line spacing above and below them.
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.vertical, -5)
                            HStack(spacing: 4) {
                                Text(figures.label).font(.system(size: 15, weight: .semibold)).foregroundColor(.tbText)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                TBHubChevron()
                            }
                        }
                        .accessibilityElement(children: .combine)
                        Spacer(minLength: 8)
                        TBHubProteinRing(grams: protein, goal: proteinGoal)
                    }
                    Divider().overlay(Color.tbStroke).padding(.top, 11)
                    TBHubStats(stats: figures.stats).padding(.top, 10)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if day.isToday {
                HStack(spacing: 8) {
                    log("Snap", "camera", .snap)
                    log("Add", "magnifyingglass", .add)
                    log("Gallery", "photo.on.rectangle", .gallery)
                }
            }
        }
        .tbHubCard()
    }

    private func log(_ title: String, _ icon: String, _ action: TBFoodLinkAction) -> some View {
        Button { TBFoodLinkRouter.shared.pending = action } label: {
            HStack(spacing: 7) {
                Image(systemName: icon)
                Text(title)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(TBHubButtonStyle(inset: 6))
    }
}

/// Protein against its goal: a ¾ ring open at the bottom, where its name sits.
struct TBHubProteinRing: View {
    let grams: Double
    let goal: Double

    private var fraction: Double { goal > 0 ? min(max(grams / goal, 0), 1) : 0 }

    var body: some View {
        ZStack {
            arc(1).stroke(Color.tbTrack, style: stroke)
            if fraction > 0 { arc(fraction).stroke(Color.tbGold, style: stroke) }
        }
        .rotationEffect(.degrees(135))
        .padding(5)
        .overlay {
            VStack(spacing: 0) {
                Text("\(tbFmt0(grams)) g").font(.system(size: 17, weight: .bold)).foregroundColor(.tbText)
                if goal > 0 { Text("of \(tbFmt0(goal))").font(.system(size: 11)).foregroundColor(.tbMuted) }
            }
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 13)
            .padding(.bottom, 4)
        }
        .overlay(alignment: .bottom) {
            Text("protein").font(.system(size: 11)).foregroundColor(.tbMuted).fixedSize().offset(y: 3)
        }
        .frame(width: 74, height: 74)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Protein \(tbFmt0(grams)) of \(tbFmt0(goal)) grams")
    }

    private var stroke: StrokeStyle { StrokeStyle(lineWidth: 8, lineCap: .round) }

    private func arc(_ part: Double) -> some Shape { Circle().trim(from: 0, to: 0.75 * part) }
}

// MARK: - Weight

/// The Weight card's words for a day: today your 7-day average, on another day what the scale said.
struct TBHubWeight: Equatable {
    let title: String
    let isAverage: Bool
    let sub: String
    /// The last weigh-ins up to the day, oldest first.
    let line: [Double]
    /// Weighed on the day.
    let weighed: Bool

    /// `entries` oldest first, one a day.
    init(_ day: TBHubDay, entries: [TBBodyEntry]) {
        // A weigh-in after midnight is dated a day ahead of NOOP's day; it is still today's.
        let end = day.isToday ? max(day.key, day.clock) : day.key
        let upTo = entries.filter { $0.date <= end }
        let onDay = upTo.last { $0.date == day.key || $0.date == end }
        line = upTo.suffix(14).map(\.weight)
        weighed = onDay != nil
        guard let last = upTo.last, let average = TBBodyStore.latestAverage(upTo, { $0.weight }) else {
            title = "No weigh-ins yet"
            isAverage = false
            sub = day.isToday ? "Your 7-day average will show here" : "Nothing up to this day"
            return
        }
        guard day.isToday else {
            title = Self.kg(onDay?.weight ?? average)
            isAverage = onDay == nil
            sub = onDay == nil ? "Not weighed that day" : "On the scale that day"
            return
        }
        title = Self.kg(average)
        isAverage = true
        if weighed {
            let trend = TBBodyStore.trendPerWeek(upTo).map { "\($0 < 0 ? "−" : "+")\(String(format: "%.2f", abs($0))) kg a week" }
            let fat = TBBodyStore.latestAverage(upTo.filter { $0.fat != nil }, { $0.fat }).map { String(format: "%.1f%% fat", $0) }
            let parts = [trend, fat].compactMap { $0 }
            sub = parts.isEmpty ? "7-day average" : parts.joined(separator: " · ")
        } else {
            let ago = TBBodyStore.dayNumber(day.key) - TBBodyStore.dayNumber(last.date)
            let when = ago == 1 ? "yesterday" : ago < 7 ? "\(ago) days ago" : tbShortDate(last.date)
            sub = "Last \(Self.kg(last.weight)), \(when)"
        }
    }

    private static func kg(_ v: Double) -> String { String(format: "%.1f kg", v) }
}

/// "6 Dec"
private func tbShortDate(_ key: String) -> String {
    TBDay.date(key)?.formatted(.dateTime.day().month(.abbreviated)) ?? key
}

struct TBHubWeightCard: View {
    let day: TBHubDay
    let weight: TBHubWeight
    /// This card's button is the next thing to do today.
    let isNext: Bool

    var body: some View {
        HStack(spacing: 12) {
            TBHubTitle(weight.title, unit: weight.isAverage ? "avg" : nil) {
                TBToolboxRouter.shared.open(.body)
            } sub: {
                Text(weight.sub)
            }
            if weight.line.count > 1 {
                TBHubSparkline(values: weight.line)
                    .frame(width: 80, height: 30)
                    .accessibilityHidden(true)
            }
            if day.isToday {
                Button(weight.weighed ? "Log" : "Weigh in") { TBToolboxRouter.shared.weighIn = true }
                    .buttonStyle(TBHubButtonStyle(prominent: isNext))
            }
        }
        .frame(minHeight: 40)
        .tbHubCard()
    }
}

/// The weigh-ins as a line, ending on a dot at the latest.
struct TBHubSparkline: View {
    let values: [Double]

    var body: some View {
        GeometryReader { geo in
            let points = Self.points(values, in: geo.size)
            Path { p in p.addLines(points) }
                .stroke(Color.tbMuted, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            if let last = points.last {
                Circle().fill(Color.tbText).frame(width: 6, height: 6).position(last)
            }
        }
    }

    /// Fills the frame, inset by the dot's radius. Weigh-ins under 0.1 kg apart draw level, half way up.
    static func points(_ values: [Double], in size: CGSize) -> [CGPoint] {
        guard values.count > 1, let lo = values.min(), let hi = values.max() else { return [] }
        let span = max(hi - lo, 0.1), middle = (hi + lo) / 2, inset: CGFloat = 3
        let width = size.width - 2 * inset, height = size.height - 2 * inset
        return values.enumerated().map { i, v in
            CGPoint(x: inset + width * CGFloat(i) / CGFloat(values.count - 1),
                    y: inset + height * CGFloat(0.5 - (v - middle) / span))
        }
    }
}
