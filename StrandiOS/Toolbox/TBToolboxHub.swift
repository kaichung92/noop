import SwiftUI
import StrandDesign

// MARK: - Routing

/// Toolbox (fork): asks the tab shell to show a Toolbox screen. Every way in (the hub, Today's Calories
/// card, the widget, the tab's hold menu) goes through here, so Calories, Workouts and Body only ever open
/// on the Toolbox tab and Back always returns to the hub. Only touched from SwiftUI on the main thread; not
/// actor-isolated so it can seed a view's `@State`, like `TBFoodLinkRouter`.
@Observable
final class TBToolboxRouter {
    static let shared = TBToolboxRouter()
    /// A screen waiting to be pushed on the Toolbox tab; the tab shell clears it once pushed.
    var pending: TBToolboxScreen?
    /// Shows the weigh-in sheet over whatever is on screen.
    var weighIn = false

    func open(_ screen: TBToolboxScreen) { pending = screen }

    /// Opens today's gym log. With nothing logged yet and a plan active, the plan's next day goes in
    /// first, as the Workouts screen's Start does; on a day set to Rest or Holiday it opens blank.
    @MainActor
    func startWorkout() {
        let gym = TBGymStore.shared
        let today = Date()
        // Day types run on NOOP's day (as Calories does), not the calendar date.
        if gym.workout(today).isEmpty, let plan = gym.activePlan, !plan.days.isEmpty, !Self.dayOff {
            gym.startPlanDay(gym.nextPlanDay, on: today)
        }
        open(.gymLog)
    }

    /// Today is set to Rest or Holiday, so no plan day is offered.
    @MainActor
    private static var dayOff: Bool {
        let types = TBDayTypeStore.shared, today = TBDay.todayKey()
        return types.assignments[today] == .rest || types.isHoliday(today)
    }

    /// The hold menu's gym line: carry on with today's workout, or start the plan's next day.
    @MainActor
    static var workoutTitle: String {
        let gym = TBGymStore.shared
        if !gym.workout(Date()).isEmpty { return "Open today's workout" }
        if !dayOff, let plan = gym.activePlan, plan.days.indices.contains(gym.nextPlanDay) {
            return "Start \(plan.days[gym.nextPlanDay].name)"
        }
        return "Start a workout"
    }
}

// MARK: - Card order

/// The cards at the top of the Toolbox hub, one per tracker.
enum TBHubCard: String, CaseIterable, Identifiable {
    case food, gym, weight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .food: return "Food"
        case .gym: return "Gym"
        case .weight: return "Weight"
        }
    }

    var icon: String {
        switch self {
        case .food: return "fork.knife"
        case .gym: return "dumbbell.fill"
        case .weight: return "scalemass.fill"
        }
    }
}

/// The hub's layout settings, kept in UserDefaults, and the smart ordering.
enum TBHubPrefs {
    static let orderKey = "toolbox.hub.order"
    static let hiddenKey = "toolbox.hub.hidden"
    static let smartKey = "toolbox.hub.smartOrder"
    static let weekKey = "toolbox.hub.showWeek"

    /// The saved order, with any card missing from it added at the end.
    static func order(_ csv: String) -> [TBHubCard] {
        var list = csv.split(separator: ",").compactMap { TBHubCard(rawValue: String($0)) }
        for c in TBHubCard.allCases where !list.contains(c) { list.append(c) }
        return list
    }

    static func hidden(_ csv: String) -> Set<TBHubCard> {
        Set(csv.split(separator: ",").compactMap { TBHubCard(rawValue: String($0)) })
    }

    static func encode<S: Sequence>(_ cards: S) -> String where S.Element == TBHubCard {
        cards.map(\.rawValue).joined(separator: ",")
    }

    /// Moves cards by what is next: a workout under way first, Weight in the morning until the day's weigh-in,
    /// Gym ahead of Food on a training day until it is done, and a tracker already done today further down.
    /// Cards that rank the same keep the wearer's order.
    static func smartOrder(_ base: [TBHubCard], morning: Bool, weighed: Bool,
                           training: Bool, workout: TBHubWorkout.State) -> [TBHubCard] {
        func rank(_ c: TBHubCard) -> Double {
            switch c {
            case .weight: return weighed ? 3 : (morning ? 0 : 2.2)
            case .gym: return workout == .inProgress ? -1 : training && workout != .done ? 1 : 2.5
            case .food: return 2
            }
        }
        return base.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// The card whose button is filled: the next thing to do today, reading down the cards. A workout under
    /// way always is. Never Food, which has no one time for it.
    static func next(_ cards: [TBHubCard], weighed: Bool, training: Bool, workout: TBHubWorkout.State) -> TBHubCard? {
        if workout == .inProgress, cards.contains(.gym) { return .gym }
        return cards.first { c in
            switch c {
            case .food: return false
            case .weight: return !weighed
            case .gym: return training && workout != .done && workout != .rest
            }
        }
    }
}

// MARK: - The hub

/// Toolbox (fork): the Toolbox tab's root. The week's deficit and its seven days on top; a tap on a day
/// shows that day's Food, Gym and Weight cards below, today's in the order the day calls for; then the rest
/// of the week. Each card's title opens its full screen on this tab; the buttons on the cards log in place.
struct TBToolboxHubView: View {
    @EnvironmentObject private var repo: Repository
    @Environment(\.scenePhase) private var scenePhase
    @State private var editing = false
    /// The week with its days, or a month calendar.
    @State private var span: TBHubSpan = .week
    /// The day picked on the week chart (its key); nil = today, whichever day that becomes.
    @State private var picked: String?
    /// The month shown: 0 = this month, -1 = last month, and so on.
    @State private var monthOffset = 0
    /// Bumped on coming back to the hub, so what is kept outside the stores (the workout's session, the clock)
    /// is read again.
    @State private var visits = 0

    var body: some View {
        ScreenScaffold(title: nil, onRefresh: { await repo.refresh() }, topBackground: liquidScaffoldSky()) {
            VStack(alignment: .leading, spacing: 0) {
                titleRow
                if let app = AppModel.shared {
                    if span == .week {
                        TBHubWeekView(repo: app.repo, profile: app.profile, picked: $picked, visits: visits)
                            .padding(.top, 3)
                    } else {
                        month(app).padding(.top, 3)
                    }
                }
            }
            // The title row is 44 points tall for its links, so it starts higher than the scaffold's own title.
            .padding(.top, -20)
            // Pinch in to zoom out to the month, out to come back to the week.
            .simultaneousGesture(
                MagnifyGesture().onEnded { value in
                    if value.magnification < 0.8, span == .week { show(.month) }
                    else if value.magnification > 1.25, span == .month { show(.week) }
                })
        }
        .onAppear { visits += 1 }
        .onChange(of: scenePhase) { _, phase in if phase == .active { visits += 1 } }
        .navigationDestination(for: TBToolboxScreen.self) { screen in
            TBToolboxScreenHost(screen: screen)
                .background(TBPageBackground())
                .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $editing) { TBHubEditView() }
    }

    private var titleRow: some View {
        HStack(spacing: 8) {
            Text("Toolbox").font(StrandFont.rounded(28)).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            link(span == .week ? "Month" : "Week") { show(span == .week ? .month : .week) }
                .accessibilityLabel(span == .week ? "Show the month" : "Show the week")
            link("Edit") { editing = true }
                .accessibilityLabel("Edit Toolbox cards")
        }
        .frame(height: 44)
    }

    private func link(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(StrandPalette.textPrimary)
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(StrandPalette.surfaceOverlay.opacity(0.8), in: Capsule())
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Month

    private func month(_ app: AppModel) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(monthOffset == 0 ? "This month" : "Month").font(.system(size: 20, weight: .bold)).foregroundColor(.tbText)
                    if monthOffset != 0 {
                        Button("Back to this month") { stepMonth(-monthOffset) }
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(StrandPalette.accent)
                            .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 8)
                TBHubStepper(title: monthTitle, unit: "month", atEnd: monthOffset >= 0, step: stepMonth)
            }
            .frame(minHeight: 44)
            TBHubMonthView(repo: app.repo, profile: app.profile, monthOffset: monthOffset) { key in
                guard !TBHubCalendar.isSwiping else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    picked = key == TBDay.todayKey() ? nil : key
                    span = .week
                }
            }
        }
        .simultaneousGesture(TBHubCalendar.swipe(stepMonth))
    }

    private var monthTitle: String {
        let cal = TBHubCalendar.calendar
        let start = cal.dateInterval(of: .month, for: TBHubCalendar.today)?.start ?? TBHubCalendar.today
        return (cal.date(byAdding: .month, value: monthOffset, to: start) ?? start).formatted(.dateTime.month(.wide).year())
    }

    /// Steps the shown month; never past the current one.
    private func stepMonth(_ by: Int) {
        withAnimation(.easeOut(duration: 0.2)) { monthOffset = min(monthOffset + by, 0) }
    }

    /// Switching to Month shows the picked day's month; back to Week keeps the day.
    private func show(_ new: TBHubSpan) {
        guard new != span else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            if new == .month {
                let cal = TBHubCalendar.calendar
                let day = picked.flatMap(TBDay.date) ?? TBHubCalendar.today
                let now = cal.dateInterval(of: .month, for: TBHubCalendar.today)?.start ?? TBHubCalendar.today
                let shown = cal.dateInterval(of: .month, for: day)?.start ?? now
                monthOffset = min(cal.dateComponents([.month], from: now, to: shown).month ?? 0, 0)
            }
            span = new
        }
    }
}

/// The hub on one week: its chart, the picked day's cards, and the rest of the week.
private struct TBHubWeekView: View {
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    @Binding var picked: String?
    /// Not read: a new value is what draws the view again.
    let visits: Int
    @State private var food = TBCalorieStore.shared
    @State private var bodyStore = TBBodyStore.shared
    @State private var gym = TBGymStore.shared
    @AppStorage(TBHubPrefs.orderKey) private var orderCSV = ""
    @AppStorage(TBHubPrefs.hiddenKey) private var hiddenCSV = ""
    @AppStorage(TBHubPrefs.smartKey) private var smartOrder = true
    @AppStorage(TBHubPrefs.weekKey) private var showWeek = true
    @State private var sheet: TypeSheet?

    private enum TypeSheet: String, Identifiable {
        case settings, range
        var id: String { rawValue }
    }

    var body: some View {
        let data = TBEnergyData(repo: repo, profile: profile, food: food, bodyStore: bodyStore)
        let today = data.todayKey()
        let day = TBHubDay(key: picked ?? today, today: today, clock: TBGymStore.key(Date()))
        let week = TBWeekBudget(data: data, anchor: day.key)
        let isCurrent = !week.isFinished
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 6) {
                TBHubWeekHeader(week: week, title: TBHubCalendar.weekTitle(week.days.first?.date ?? day.date),
                                isCurrent: isCurrent) { step($0, from: day) }
                TBHubWeekChart(days: week.days, names: names(week, day), selected: day.key) { key in
                    if !TBHubCalendar.isSwiping { picked = key == today ? nil : key }
                }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(TBHubCalendar.swipe { step($0, from: day) })
            if let d = week.days.first(where: { $0.key == day.key }) {
                heading(d, data).padding(.top, 10)
                cards(d, day).padding(.top, 8)
            }
            if showWeek { restOfWeek(week, day, isCurrent: isCurrent).padding(.top, 18) }
        }
        // A new day starts on itself, whatever was being looked at.
        .onChange(of: today) { _, _ in picked = nil }
        // The Calories widget shows today's figures too: keep it on them.
        .task(id: widgetKey(data, today)) {
            await TBAppleCalories.shared.refresh(repo)
            TBCaloriesWidgetPublisher.publish(data)
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .settings: TBDayTypeSettingsView()
            case .range: TBDayTypeRangeView(start: day.date)
            }
        }
    }

    /// ‹ › and the sideways swipe: the same weekday a week away, never past the current week.
    private func step(_ weeks: Int, from day: TBHubDay) {
        picked = TBHubCalendar.pick(day.key, movedBy: weeks, today: day.today)
    }

    private func names(_ week: TBWeekBudget, _ day: TBHubDay) -> [String: String] {
        var out: [String: String] = [:]
        for d in week.days {
            let each = TBHubDay(key: d.key, today: day.today, clock: day.clock)
            out[d.key] = TBHubWorkout(each, gym: gym).name(type: d.type, gym: gym)
        }
        return out
    }

    /// Changes whenever a figure the widget shows could have changed.
    private func widgetKey(_ data: TBEnergyData, _ today: String) -> String {
        let t = data.today()
        let protein = (food.logs[today] ?? []).reduce(0) { $0 + ($1.protein ?? 0) }
        let types = TBDayTypeStore.shared
        let type = types.enabled ? types.type(on: today, today: today).type.rawValue : ""
        return "\(today)|\(t.inKcal ?? 0)|\(Int(t.outKcal))|\(Int(t.projectedOutKcal))|\(Int(protein))|\(repo.days.count)|\(type)|\(Int(TBEnergyTarget.deficit))|\(Int(food.proteinGoal))"
    }

    // MARK: The day

    /// "Today  Saturday 12 Dec", with the way back from another day and the day type.
    private func heading(_ d: TBWeekBudgetDay, _ data: TBEnergyData) -> some View {
        HStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(d.isToday ? "Today" : d.date.formatted(.dateTime.weekday(.wide)))
                    .font(.system(size: 20, weight: .bold)).foregroundColor(.tbText)
                    .accessibilityAddTraits(.isHeader)
                Text(d.isToday ? d.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
                               : d.date.formatted(.dateTime.day().month(.abbreviated)))
                    .font(.system(size: 13)).foregroundColor(.tbMuted)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            if !d.isToday {
                Button { picked = nil } label: {
                    Text("Back to today").font(.system(size: 14, weight: .semibold)).foregroundColor(.tbGold)
                        .lineLimit(1).fixedSize()
                        .padding(.vertical, 13)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.vertical, -13)
                .padding(.trailing, d.planned == nil ? 0 : 6)
            }
            if let planned = d.planned { typeChip(d, planned, data) }
        }
        .frame(height: 32)
    }

    /// The day's type, tap to change it: the same menu as on Calories.
    private func typeChip(_ d: TBWeekBudgetDay, _ planned: TBPlannedDay, _ data: TBEnergyData) -> some View {
        let planner = TBDayPlanner(data: data)
        let burn = d.burn > 0 ? d.burn : nil
        return Menu {
            TBDayTypeMenuItems(key: d.key, planned: planned, targets: { planner.targetsLine(d.key, as: $0, burn: burn) },
                               onSettings: { sheet = .settings }, onRange: { sheet = .range })
        } label: {
            HStack(spacing: 4) {
                Text(planned.type.title).font(.system(size: 13, weight: .semibold)).foregroundColor(.tbText)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundColor(.tbMuted)
            }
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .frame(height: 30)
            .background(Capsule().fill(Color.tbCardAlt))
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .padding(.vertical, -7)
        .accessibilityLabel("Day type: \(planned.type.title)\(planned.auto ? ", automatic" : ""). Change")
    }

    private func cards(_ d: TBWeekBudgetDay, _ day: TBHubDay) -> some View {
        let workout = TBHubWorkout(day, gym: gym)
        let weight = TBHubWeight(day, entries: bodyStore.entries)
        // The day type decides; with day types off, a plan to follow makes it a training day.
        let training = workout.state != .rest && (d.type.map { $0 == .training } ?? (gym.activePlan != nil))
        let order = order(day, weighed: weight.weighed, training: training, workout: workout.state)
        let next = day.isToday ? TBHubPrefs.next(order, weighed: weight.weighed, training: training, workout: workout.state) : nil
        return VStack(spacing: 8) {
            ForEach(order) { card in
                switch card {
                case .food:
                    let eaten = day.isFuture ? food.plannedEntries(d.date) : food.entries(d.date)
                    TBHubFoodCard(day: day, figures: TBHubFood(d, food: food),
                                  protein: eaten.reduce(0) { $0 + ($1.protein ?? 0) },
                                  proteinGoal: d.planned?.protein ?? food.proteinGoal)
                case .gym:
                    TBHubGymCard(day: day, workout: workout, isNext: next == .gym)
                case .weight:
                    TBHubWeightCard(day: day, weight: weight, isNext: next == .weight)
                }
            }
        }
    }

    /// Today's cards in Smart order; another day's in the saved one. There is no weight to show ahead of time.
    private func order(_ day: TBHubDay, weighed: Bool, training: Bool, workout: TBHubWorkout.State) -> [TBHubCard] {
        let hidden = TBHubPrefs.hidden(hiddenCSV)
        let list = TBHubPrefs.order(orderCSV).filter { !hidden.contains($0) && !(day.isFuture && $0 == .weight) }
        guard smartOrder, day.isToday else { return list }
        // After midnight on NOOP's same day it is late, not morning.
        let morning = day.clock == day.key && Calendar.current.component(.hour, from: Date()) < 12
        return TBHubPrefs.smartOrder(list, morning: morning, weighed: weighed, training: training, workout: workout)
    }

    // MARK: The rest of the week

    private func restOfWeek(_ week: TBWeekBudget, _ day: TBHubDay, isCurrent: Bool) -> some View {
        let keys = week.days.map(\.key)
        let before = TBDayPlanner.weekKeys(TBHubCalendar.key(day.key, movedBy: -7) ?? day.key)
        return VStack(alignment: .leading, spacing: 8) {
            Text(isCurrent ? "This week" : "That week").font(.system(size: 20, weight: .bold)).foregroundColor(.tbText)
                .accessibilityAddTraits(.isHeader)
            TBHubTrainingCard(keys: keys, before: before, isCurrent: isCurrent)
            TBHubWeightWeekCard(keys: keys, before: before, isCurrent: isCurrent)
            if isCurrent, bodyStore.plan != nil {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Weekly review").font(.system(size: 18, weight: .bold)).foregroundColor(.tbText)
                    TBGoalReviewCard().environment(bodyStore)
                }
                .tbHubCard()
            }
        }
    }
}

/// What the hub shows: a week and its days, or a month.
enum TBHubSpan: Hashable { case week, month }

/// Weeks start on Monday on the hub, as on the Workouts screen.
enum TBHubCalendar {
    /// NOOP's day (before 04:00 that is still yesterday), so paging agrees with the deficit card.
    @MainActor static var today: Date { TBDay.todayDate() }

    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.locale = .current
        return c
    }

    /// "7 – 13 Dec": the week starting on `start`.
    static func weekTitle(_ start: Date) -> String {
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        let sameMonth = calendar.component(.month, from: start) == calendar.component(.month, from: end)
        let from = sameMonth ? start.formatted(.dateTime.day()) : start.formatted(.dateTime.day().month(.abbreviated))
        return "\(from) – \(end.formatted(.dateTime.day().month(.abbreviated)))"
    }

    static func key(_ key: String, movedBy days: Int) -> String? {
        TBDay.date(key).flatMap { calendar.date(byAdding: .day, value: days, to: $0) }.map(TBGymStore.key)
    }

    /// The day to pick `weeks` away from `key`: the same weekday, or `key` itself rather than past the current
    /// week. Nil = today.
    @MainActor
    static func pick(_ key: String, movedBy weeks: Int, today: String) -> String? {
        let moved = Self.key(key, movedBy: 7 * weeks) ?? key
        let last = TBDayPlanner.weekKeys(today).last ?? today
        let day = moved <= last ? moved : key
        return day == today ? nil : day
    }

    /// A sideways swipe steps back (right) or forward (left).
    @MainActor
    static func swipe(_ step: @escaping (Int) -> Void) -> some Gesture {
        DragGesture(minimumDistance: 30)
            .onChanged { value in
                if abs(value.translation.width) > abs(value.translation.height) { lastDrag = Date() }
            }
            .onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                guard abs(dx) > 70, abs(dx) > abs(dy) * 2 else { return }
                step(dx < 0 ? 1 : -1)
            }
    }

    @MainActor private static var lastDrag = Date.distantPast
    /// A finger is moving sideways, or just was. A swipe that starts on a button can end as a tap on it too, so
    /// the buttons under `swipe` leave that tap out.
    @MainActor static var isSwiping: Bool { Date().timeIntervalSince(lastDrag) < 0.3 }
}

// MARK: - Month

/// The hub's month: a calendar of the days (green on target, orange over, a ring where you trained),
/// the month's deficit against its aim, sessions and the weight change, then one row per week and the
/// weekly average weight. A day opens on itself, a week row on that week.
private struct TBHubMonthView: View {
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    /// 0 = this month, -1 = last month, and so on.
    let monthOffset: Int
    /// Opens a day, by its key.
    var open: (String) -> Void
    @State private var food = TBCalorieStore.shared
    @State private var bodyStore = TBBodyStore.shared
    @State private var gym = TBGymStore.shared

    /// One week of the month, with what the rows and bars need.
    private struct Week: Identifiable {
        let start: Date
        let budget: TBWeekBudget
        let lifts: Int
        let weight: Double?
        var id: Date { start }
    }

    var body: some View {
        let cal = TBHubCalendar.calendar
        let thisMonth = cal.dateInterval(of: .month, for: TBHubCalendar.today)?.start ?? TBHubCalendar.today
        let monthStart = cal.date(byAdding: .month, value: monthOffset, to: thisMonth) ?? thisMonth
        let monthEnd = cal.date(byAdding: .month, value: 1, to: monthStart) ?? monthStart
        let startKey = TBGymStore.key(monthStart)
        let endKey = TBGymStore.key(monthEnd)
        let weeks = makeWeeks(cal, from: monthStart, to: monthEnd)
        let days = weeks.flatMap(\.budget.days).filter { $0.key >= startKey && $0.key < endKey }
        VStack(alignment: .leading, spacing: 12) {
            calendarCard(days, cal: cal, monthStart: monthStart)
            deficitCard(days)
            HStack(alignment: .top, spacing: 8) {
                trainingTile(startKey, endKey)
                weightTile(startKey, endKey)
            }
            weekRows(weeks)
            weightBars(weeks)
        }
    }

    private func makeWeeks(_ cal: Calendar, from monthStart: Date, to monthEnd: Date) -> [Week] {
        let data = TBEnergyData(repo: repo, profile: profile, food: food, bodyStore: bodyStore)
        var out: [Week] = []
        var w = cal.dateInterval(of: .weekOfYear, for: monthStart)?.start ?? monthStart
        while w < monthEnd, w <= TBHubCalendar.today {
            let keys = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: w) }.map(TBGymStore.key)
            let lifts = keys.filter { k in (gym.workouts[k] ?? []).contains { !$0.sets.isEmpty } }.count
            let weights = bodyStore.entries.filter { keys.contains($0.date) }.map(\.weight)
            out.append(Week(start: w, budget: TBWeekBudget(data: data, anchor: TBGymStore.key(w)), lifts: lifts,
                            weight: weights.isEmpty ? nil : weights.reduce(0, +) / Double(weights.count)))
            guard let next = cal.date(byAdding: .day, value: 7, to: w) else { break }
            w = next
        }
        return out
    }

    // MARK: Calendar

    private func calendarCard(_ days: [TBWeekBudgetDay], cal: Calendar, monthStart: Date) -> some View {
        let byKey = Dictionary(days.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let count = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let lead = TBDayTypeStore.weekdayIndex(monthStart)
        let dates = (0..<count).compactMap { cal.date(byAdding: .day, value: $0, to: monthStart) }
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
        let symbols = ["M", "T", "W", "T", "F", "S", "S"]
        // The hub goes as far as the end of the current week.
        let last = TBDayPlanner.weekKeys(TBDay.todayKey()).last ?? TBDay.todayKey()
        return VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(0..<7, id: \.self) { i in
                    Text(symbols[i]).font(.caption2).foregroundColor(.tbMuted)
                }
                ForEach(-lead..<0, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(dates, id: \.self) { d in
                    dayCell(d, byKey[TBGymStore.key(d)]).disabled(TBGymStore.key(d) > last)
                }
            }
            HStack(spacing: 12) {
                legend(Color.tbProteinC, "on target")
                legend(Color.tbLossRed, "over")
                HStack(spacing: 4) {
                    Circle().strokeBorder(Color.tbGold, lineWidth: 1.5).frame(width: 9, height: 9)
                    Text("trained").font(.caption2).foregroundColor(.tbMuted)
                }
            }
        }
        .padding(14)
        .background(NoopPanelSurface(cornerRadius: 22))
    }

    private func dayCell(_ d: Date, _ day: TBWeekBudgetDay?) -> some View {
        let key = TBGymStore.key(d)
        let trained = (gym.workouts[key] ?? []).contains { !$0.sets.isEmpty }
        let tint: Color? = day?.onTarget.map { $0 ? Color.tbProteinC : Color.tbLossRed }
        let future = day?.isFuture ?? (key > TBGymStore.key(TBHubCalendar.today))
        return Button { open(key) } label: {
            VStack(spacing: 1) {
                Text(d.formatted(.dateTime.day())).font(.system(size: 9)).foregroundColor(.tbMuted)
                Text(day?.type?.letter ?? "·")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundColor(tint ?? (future ? .tbMuted : (day?.type?.color ?? .tbMuted)))
            }
            .frame(maxWidth: .infinity, minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(tint.map { $0.opacity(0.18) } ?? Color.tbCardAlt.opacity(future ? 0.4 : 1)))
            .overlay {
                if trained {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.tbGold, lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(d.formatted(.dateTime.weekday(.wide).day().month(.wide)))
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(c).frame(width: 7, height: 7)
            Text(t).font(.caption2).foregroundColor(.tbMuted)
        }
    }

    // MARK: Totals

    private func deficitCard(_ days: [TBWeekBudgetDay]) -> some View {
        let logged = days.filter { $0.actual != nil }
        let done = logged.reduce(0) { $0 + ($1.actual ?? 0) }
        let aim = logged.reduce(0) { $0 + $1.target }
        let hits = logged.filter { $0.onTarget == true }.count
        let fill = aim > 0 ? min(max(done / aim, 0), 1) : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                tbCaps("Deficit")
                Spacer()
                Text("\(hits) of \(logged.count) logged days on target").font(.caption).foregroundColor(.tbMuted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(tbSigned(-done)).font(.system(size: 22, weight: .bold)).monospacedDigit()
                    .foregroundColor(done >= 0 ? .tbText : .tbLossRed)
                Text("of \(tbSigned(-aim))").font(.subheadline).monospacedDigit().foregroundColor(.tbMuted)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.tbTrack)
                    Capsule().fill(done >= aim - 0.5 ? Color.tbProteinC : Color.tbGold)
                        .frame(width: geo.size.width * CGFloat(fill))
                }
            }
            .frame(height: 8)
            Text("Counts the days with food logged, against each day's own target.")
                .font(.caption2).foregroundColor(.tbMuted)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 22))
    }

    private func trainingTile(_ startKey: String, _ endKey: String) -> some View {
        let keys = gym.workouts.keys.filter { $0 >= startKey && $0 < endKey }
        let sessions = keys.filter { k in (gym.workouts[k] ?? []).contains(where: \.hasData) }
        let sets = sessions.reduce(0) { acc, k in acc + (gym.workouts[k] ?? []).reduce(0) { $0 + $1.sets.count } }
        return Button { if !TBHubCalendar.isSwiping { TBToolboxRouter.shared.open(.gym) } } label: {
            VStack(alignment: .leading, spacing: 3) {
                tbCaps("Training")
                Text("\(sessions.count)").font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundColor(.tbText)
                    + Text(" sessions").font(.caption).foregroundColor(.tbMuted)
                Text("\(sets) sets").font(.caption).monospacedDigit().foregroundColor(.tbMuted)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopPanelSurface(cornerRadius: 22))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func weightTile(_ startKey: String, _ endKey: String) -> some View {
        let month = bodyStore.entries.filter { $0.date >= startKey && $0.date < endKey }
        let change = month.count > 1 ? month.last!.weight - month.first!.weight : nil
        return Button { if !TBHubCalendar.isSwiping { TBToolboxRouter.shared.open(.body) } } label: {
            VStack(alignment: .leading, spacing: 3) {
                tbCaps("Weight")
                if let change, let first = month.first, let last = month.last {
                    Text(String(format: "%+.1f", change)).font(.system(size: 22, weight: .bold)).monospacedDigit()
                        .foregroundColor(.tbText)
                        + Text(" kg").font(.caption).foregroundColor(.tbMuted)
                    Text(String(format: "%.1f → %.1f", first.weight, last.weight)).font(.caption).monospacedDigit()
                        .foregroundColor(.tbMuted)
                } else {
                    Text(month.isEmpty ? "No weigh-ins" : "1 weigh-in").font(.subheadline.weight(.semibold))
                        .foregroundColor(.tbText)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopPanelSurface(cornerRadius: 22))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Weeks

    private func weekRows(_ weeks: [Week]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            tbCaps("Weeks")
            VStack(spacing: 0) {
                ForEach(weeks.reversed()) { w in
                    Button { open(sameWeekday(w)) } label: {
                        HStack(spacing: 8) {
                            Text(TBHubCalendar.weekTitle(w.start)).font(.subheadline).foregroundColor(.tbText)
                                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text(tbSigned(-w.budget.done)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                .foregroundColor(w.budget.onPace ? .tbProteinC : .tbLossRed)
                                .frame(width: 64, alignment: .trailing)
                            Text("\(w.lifts) lifts").font(.caption).monospacedDigit().foregroundColor(.tbMuted)
                                .frame(width: 46, alignment: .trailing)
                            Text(w.weight.map { String(format: "%.1f", $0) } ?? "—").font(.subheadline).monospacedDigit()
                                .foregroundColor(.tbText).frame(width: 40, alignment: .trailing)
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(StrandPalette.textTertiary)
                        }
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if w.id != weeks.first?.id { Divider().overlay(Color.tbStroke).padding(.leading, 14) }
                }
            }
            .background(NoopPanelSurface(cornerRadius: 22))
        }
    }

    /// The week's day with today's weekday: today itself in the current week.
    private func sameWeekday(_ w: Week) -> String {
        let i = TBDayTypeStore.weekdayIndex(TBHubCalendar.today)
        return w.budget.days.indices.contains(i) ? w.budget.days[i].key : TBGymStore.key(w.start)
    }

    /// The weekly average weight as bars, on a scale from just under the lightest week.
    @ViewBuilder
    private func weightBars(_ weeks: [Week]) -> some View {
        let shown = weeks.filter { $0.weight != nil }
        if shown.count > 1, let lo = shown.compactMap(\.weight).min(), let hi = shown.compactMap(\.weight).max() {
            let floor = lo - max((hi - lo) * 0.5, 0.3)
            VStack(alignment: .leading, spacing: 8) {
                tbCaps("Weekly average weight")
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(shown) { w in
                        let v = w.weight ?? lo
                        VStack(spacing: 3) {
                            Text(String(format: "%.1f", v)).font(.system(size: 9)).monospacedDigit().foregroundColor(.tbMuted)
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(w.id == shown.last?.id ? Color.tbGold : Color.tbGold.opacity(0.5))
                                .frame(height: max(6, CGFloat((v - floor) / max(hi - floor, 0.1)) * 60))
                            Text(w.start.formatted(.dateTime.day().month(.abbreviated))).font(.system(size: 9))
                                .foregroundColor(.tbMuted).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 96, alignment: .bottom)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopPanelSurface(cornerRadius: 22))
        }
    }
}

// MARK: - Editing the hub

/// Reorder, hide and show the hub's cards, and turn smart ordering and the rest of the week on or off.
struct TBHubEditView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(TBHubPrefs.orderKey) private var orderCSV = ""
    @AppStorage(TBHubPrefs.hiddenKey) private var hiddenCSV = ""
    @AppStorage(TBHubPrefs.smartKey) private var smartOrder = true
    @AppStorage(TBHubPrefs.weekKey) private var showWeek = true
    @State private var order: [TBHubCard] = TBHubCard.allCases

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Smart order", isOn: $smartOrder).tint(.tbGold)
                } footer: {
                    Text("For today: a workout under way comes first, Weight in the morning until you weigh in, and Gym goes ahead of Food on a training day until you're done. Off keeps your order below.")
                }
                .listRowBackground(Color.tbCard)

                Section("Cards") {
                    ForEach(order) { card in
                        HStack(spacing: 12) {
                            Image(systemName: card.icon).foregroundStyle(Color.tbGold).frame(width: 24)
                            Text(card.title).foregroundColor(.tbText)
                            Spacer()
                            Toggle(card.title, isOn: shown(card)).labelsHidden().tint(.tbGold)
                        }
                    }
                    .onMove { from, to in
                        order.move(fromOffsets: from, toOffset: to)
                        orderCSV = TBHubPrefs.encode(order)
                    }
                }
                .listRowBackground(Color.tbCard)

                Section {
                    Toggle("This week", isOn: $showWeek).tint(.tbGold)
                } footer: {
                    Text("Training, weight and the weekly review, below the day's cards.")
                }
                .listRowBackground(Color.tbCard)
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .background(Color.tbBg)
            .navigationTitle("Edit Toolbox")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { order = TBHubPrefs.order(orderCSV) }
        }
    }

    private func shown(_ card: TBHubCard) -> Binding<Bool> {
        Binding(
            get: { !TBHubPrefs.hidden(hiddenCSV).contains(card) },
            set: { on in
                var hidden = TBHubPrefs.hidden(hiddenCSV)
                if on { hidden.remove(card) } else { hidden.insert(card) }
                hiddenCSV = TBHubPrefs.encode(TBHubCard.allCases.filter { hidden.contains($0) })
            })
    }
}
