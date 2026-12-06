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
    /// first, as the Workouts screen's Start does; on a day set to Rest it opens blank.
    @MainActor
    func startWorkout() {
        let gym = TBGymStore.shared
        let today = Date()
        // Day types run on NOOP's day (as Calories does), not the calendar date.
        let resting = TBDayTypeStore.shared.assignments[TBDay.todayKey()] == .rest
        if gym.workout(today).isEmpty, let plan = gym.activePlan, !plan.days.isEmpty, !resting {
            gym.startPlanDay(gym.nextPlanDay, on: today)
        }
        open(.gymLog)
    }

    /// The hold menu's gym line: carry on with today's workout, or start the plan's next day.
    @MainActor
    static var workoutTitle: String {
        let gym = TBGymStore.shared
        if !gym.workout(Date()).isEmpty { return "Open today's workout" }
        if let plan = gym.activePlan, plan.days.indices.contains(gym.nextPlanDay) {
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

    /// The full screen the card's header opens.
    var screen: TBToolboxScreen {
        switch self {
        case .food: return .food
        case .gym: return .gym
        case .weight: return .body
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

    /// Moves cards by what is next: Weight first in the morning until the day's weigh-in, Gym ahead of
    /// Food on a training day until something is lifted, and a tracker already done today further down.
    /// Cards that rank the same keep the wearer's order.
    static func smartOrder(_ base: [TBHubCard], hour: Int, weighedToday: Bool,
                           trainingToday: Bool, trainedToday: Bool) -> [TBHubCard] {
        func rank(_ c: TBHubCard) -> Double {
            switch c {
            case .weight: return weighedToday ? 3 : (hour < 12 ? 0 : 2.2)
            case .gym: return trainingToday && !trainedToday ? 1 : 2.5
            case .food: return 2
            }
        }
        return base.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }
}

// MARK: - The hub

/// Toolbox (fork): the Toolbox tab's root. Today's Food, Gym and Weight cards, in the order the day calls
/// for, then the week: the deficit budget, training and weight. Each card's header opens its full screen
/// on this tab; the buttons on the cards log in place.
struct TBToolboxHubView: View {
    @EnvironmentObject private var repo: Repository
    @State private var gym = TBGymStore.shared
    @State private var bodyStore = TBBodyStore.shared
    @AppStorage(TBHubPrefs.orderKey) private var orderCSV = ""
    @AppStorage(TBHubPrefs.hiddenKey) private var hiddenCSV = ""
    @AppStorage(TBHubPrefs.smartKey) private var smartOrder = true
    @AppStorage(TBHubPrefs.weekKey) private var showWeek = true
    @State private var editing = false
    /// The week section's zoom: one week, or a month calendar.
    @State private var span: TBHubSpan = .week
    /// The week shown: 0 = this week, -1 = last week, and so on.
    @State private var weekOffset = 0
    /// The month shown: 0 = this month, -1 = last month, and so on.
    @State private var monthOffset = 0

    var body: some View {
        ScreenScaffold(title: "Toolbox",
                       subtitle: LocalizedStringKey(Date().formatted(.dateTime.weekday(.wide).day().month(.wide))),
                       onRefresh: { await repo.refresh() },
                       topBackground: liquidScaffoldSky(),
                       trailing: { headerTrailing },
                       content: {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(cards) { card in
                    VStack(alignment: .leading, spacing: 8) {
                        header(card)
                        cardBody(card)
                    }
                }
                if showWeek { weekSection.padding(.top, 10) }
            }
        })
        .navigationDestination(for: TBToolboxScreen.self) { screen in
            TBToolboxScreenHost(screen: screen)
                .background(StrandPalette.surfaceBase.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
        }
        .sheet(isPresented: $editing) { TBHubEditView() }
    }

    // MARK: Order

    private var todayKey: String { TBGymStore.key(Date()) }

    private var cards: [TBHubCard] {
        let hidden = TBHubPrefs.hidden(hiddenCSV)
        let list = TBHubPrefs.order(orderCSV).filter { !hidden.contains($0) }
        guard smartOrder else { return list }
        // Today's day type as the header chip shows it (hand-set or picked for you), on NOOP's day.
        let types = TBDayTypeStore.shared
        let typeKey = TBDay.todayKey()
        let assigned: TBDayType? = types.enabled ? types.type(on: typeKey, today: typeKey).type : types.assignments[typeKey]
        return TBHubPrefs.smartOrder(
            list,
            hour: Calendar.current.component(.hour, from: Date()),
            weighedToday: bodyStore.entries.contains { $0.date == todayKey },
            // The day type wins; with day types off and none set, an active plan means a training day.
            trainingToday: assigned.map { $0 == .training } ?? (gym.activePlan != nil),
            trainedToday: gym.workout(Date()).contains { !$0.sets.isEmpty })
    }

    // MARK: Header

    @ViewBuilder
    private var headerTrailing: some View {
        HStack(spacing: 8) {
            if TBDayTypeStore.shared.enabled {
                let today = TBDay.todayKey()
                let type = TBDayTypeStore.shared.type(on: today, today: today).type
                HStack(spacing: 5) {
                    Text(type.letter)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(Color.tbOnGold)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(type.color))
                    Text(type.title).font(.caption.weight(.semibold)).foregroundColor(.tbText)
                }
                .padding(.leading, 5)
                .padding(.trailing, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(Color.tbCardAlt))
                .accessibilityElement(children: .combine)
            }
            Button("Edit") { editing = true }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(StrandPalette.accent)
                .accessibilityLabel("Edit Toolbox cards")
        }
    }

    /// A card's title row; tapping it opens the card's full screen.
    private func header(_ card: TBHubCard) -> some View {
        Button { TBToolboxRouter.shared.open(card.screen) } label: {
            HStack(spacing: 6) {
                Image(systemName: card.icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StrandPalette.accent)
                Text(card.title).strandOverline()
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StrandPalette.textTertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Open \(card.title)")
    }

    // MARK: Today's cards

    @ViewBuilder
    private func cardBody(_ card: TBHubCard) -> some View {
        switch card {
        case .food:
            VStack(spacing: 8) {
                if let app = AppModel.shared {
                    TBEnergyTile(repo: app.repo, profile: app.profile)
                }
                HStack(spacing: 8) {
                    foodButton("Snap", icon: "camera", action: .snap)
                    foodButton("Add", icon: "magnifyingglass", action: .add)
                    foodButton("Gallery", icon: "photo.on.rectangle", action: .gallery)
                }
            }
        case .gym:
            TBWorkoutsHomeView(parts: [.today], embedded: true).environment(gym)
        case .weight:
            TBHubWeightCard().environment(bodyStore)
        }
    }

    private func foodButton(_ title: String, icon: String, action: TBFoodLinkAction) -> some View {
        Button { TBFoodLinkRouter.shared.pending = action } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity)
        }
        .buttonStyle(TBPillButtonStyle(compact: true))
    }

    // MARK: The week

    private var weekSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            periodHeader
            if span == .week {
                if let app = AppModel.shared {
                    TBHubFoodWeek(repo: app.repo, profile: app.profile, anchor: weekAnchor)
                }
                TBWorkoutsHomeView(parts: [.week], embedded: true, weekOffset: weekOffset).environment(gym)
                TBHubWeightWeek(weekOffset: weekOffset).environment(bodyStore)
                if weekOffset == 0, bodyStore.plan != nil {
                    VStack(alignment: .leading, spacing: 8) {
                        tbCaps("Weekly review")
                        TBGoalReviewCard().environment(bodyStore)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NoopPanelSurface(cornerRadius: 22))
                }
            } else if let app = AppModel.shared {
                TBHubMonthView(repo: app.repo, profile: app.profile, monthOffset: monthOffset) { day in
                    openWeek(containing: day)
                }
            }
        }
        // Pinch in to zoom out to the month, out to come back to the week.
        .simultaneousGesture(
            MagnifyGesture().onEnded { value in
                if value.magnification < 0.8, span == .week { setSpan(.month) }
                else if value.magnification > 1.25, span == .month { setSpan(.week) }
            })
        // A sideways swipe steps back (right) or forward (left).
        .simultaneousGesture(
            DragGesture(minimumDistance: 30).onEnded { value in
                let dx = value.translation.width, dy = value.translation.height
                guard abs(dx) > 70, abs(dx) > abs(dy) * 2 else { return }
                step(dx < 0 ? 1 : -1)
            })
    }

    /// Week / Month, then ‹ the period › with a way back to now.
    private var periodHeader: some View {
        let offset = span == .week ? weekOffset : monthOffset
        return VStack(spacing: 8) {
            HStack {
                Text(span == .week ? (weekOffset == 0 ? "This week" : "Week") : (monthOffset == 0 ? "This month" : "Month"))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(StrandPalette.textPrimary)
                Spacer(minLength: 8)
                Picker("View", selection: Binding(get: { span }, set: { setSpan($0) })) {
                    Text("Week").tag(TBHubSpan.week)
                    Text("Month").tag(TBHubSpan.month)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }
            HStack {
                Button { step(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 44, height: 36).contentShape(Rectangle())
                }
                .accessibilityLabel(span == .week ? "Previous week" : "Previous month")
                Spacer(minLength: 4)
                VStack(spacing: 1) {
                    Text(periodTitle).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundColor(.tbText)
                    if offset != 0 {
                        Button(span == .week ? "Back to this week" : "Back to this month") {
                            withAnimation(.easeOut(duration: 0.2)) {
                                if span == .week { weekOffset = 0 } else { monthOffset = 0 }
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(StrandPalette.accent)
                    }
                }
                Spacer(minLength: 4)
                Button { step(1) } label: {
                    Image(systemName: "chevron.right").frame(width: 44, height: 36).contentShape(Rectangle())
                }
                .disabled(offset >= 0)
                .opacity(offset >= 0 ? 0.3 : 1)
                .accessibilityLabel(span == .week ? "Next week" : "Next month")
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(StrandPalette.accent)
            .buttonStyle(.plain)
        }
    }

    private static var calendar: Calendar { TBHubCalendar.calendar }

    /// The Monday the shown week starts on.
    private var weekStart: Date {
        let cal = Self.calendar
        let start = cal.dateInterval(of: .weekOfYear, for: TBHubCalendar.today)?.start ?? TBHubCalendar.today
        return cal.date(byAdding: .weekOfYear, value: weekOffset, to: start) ?? start
    }

    /// A day key inside the shown week for the deficit budget; nil = the current week, as before.
    private var weekAnchor: String? {
        weekOffset == 0 ? nil : TBGymStore.key(weekStart)
    }

    private var periodTitle: String {
        let cal = Self.calendar
        if span == .month {
            let start = cal.dateInterval(of: .month, for: TBHubCalendar.today)?.start ?? TBHubCalendar.today
            let month = cal.date(byAdding: .month, value: monthOffset, to: start) ?? start
            return month.formatted(.dateTime.month(.wide).year())
        }
        let end = cal.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
        let sameMonth = cal.component(.month, from: weekStart) == cal.component(.month, from: end)
        let from = sameMonth ? weekStart.formatted(.dateTime.day()) : weekStart.formatted(.dateTime.day().month(.abbreviated))
        return "\(from) – \(end.formatted(.dateTime.day().month(.abbreviated)))"
    }

    /// Steps the shown week or month; never past the current one.
    private func step(_ by: Int) {
        withAnimation(.easeOut(duration: 0.2)) {
            if span == .week { weekOffset = min(weekOffset + by, 0) } else { monthOffset = min(monthOffset + by, 0) }
        }
    }

    /// Switching to Month shows the month of the week on screen; back to Week keeps the week.
    private func setSpan(_ new: TBHubSpan) {
        guard new != span else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            if new == .month {
                let cal = Self.calendar
                let nowMonth = cal.dateInterval(of: .month, for: TBHubCalendar.today)?.start ?? TBHubCalendar.today
                let shownMonth = cal.dateInterval(of: .month, for: weekStart)?.start ?? nowMonth
                monthOffset = min(cal.dateComponents([.month], from: nowMonth, to: shownMonth).month ?? 0, 0)
            }
            span = new
        }
    }

    /// Zooms from the month into the week holding `day`.
    private func openWeek(containing day: Date) {
        let cal = Self.calendar
        let now = cal.dateInterval(of: .weekOfYear, for: TBHubCalendar.today)?.start ?? TBHubCalendar.today
        let target = cal.dateInterval(of: .weekOfYear, for: day)?.start ?? now
        let weeks = Int((target.timeIntervalSince(now) / (7 * 86_400)).rounded())
        withAnimation(.easeOut(duration: 0.2)) {
            weekOffset = min(weeks, 0)
            span = .week
        }
    }
}

/// The hub's week section zoom.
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
}

// MARK: - Weight cards

/// Today's weight: the 7-day average, its trend, a sparkline and the weigh-in button, which says
/// "Weigh in" until today's weigh-in is logged.
private struct TBHubWeightCard: View {
    @Environment(TBBodyStore.self) private var body_

    var body: some View {
        let todayKey = TBGymStore.key(Date())
        let weighed = body_.entries.contains { $0.date == todayKey }
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if let w = body_.currentWeight {
                        Text(String(format: "%.1f kg", w))
                            .font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundColor(.tbText)
                        Text(subline).font(.caption).monospacedDigit().foregroundColor(.tbMuted)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    } else {
                        Text("No weigh-ins yet").font(.system(size: 17, weight: .bold)).foregroundColor(.tbText)
                    }
                }
                Spacer(minLength: 8)
                let recent = body_.entries.suffix(14).map(\.weight)
                if recent.count > 1 {
                    TBHubSparkline(values: recent)
                        .stroke(Color.tbGold, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .frame(width: 80, height: 30)
                        .accessibilityHidden(true)
                }
                Button(weighed ? "Log" : "Weigh in") { TBToolboxRouter.shared.weighIn = true }
                    .buttonStyle(TBPillButtonStyle(prominent: !weighed, compact: true))
            }
            if !weighed, let last = body_.entries.last {
                Text("Not weighed today · last \(String(format: "%.1f", last.weight)) kg")
                    .font(.caption).foregroundColor(.tbMuted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 22))
    }

    private var subline: String {
        var parts = ["7-day average"]
        if let trend = TBBodyStore.trendPerWeek(body_.entries) { parts.insert(String(format: "%+.2f kg/wk", trend), at: 0) }
        if let fat = body_.currentFat { parts.append(String(format: "%.1f%% fat", fat)) }
        return parts.joined(separator: " · ")
    }
}

/// This week's weight against last week's: the average of each week's weigh-ins (Monday to Sunday), the
/// change, how many weigh-ins there were, and body fat when it was measured. Opens Body.
private struct TBHubWeightWeek: View {
    @Environment(TBBodyStore.self) private var body_
    /// 0 = this week, -1 = last week, and so on.
    var weekOffset = 0

    var body: some View {
        let cal = TBHubCalendar.calendar
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: TBHubCalendar.today)?.start ?? TBHubCalendar.today
        let start = cal.date(byAdding: .weekOfYear, value: weekOffset, to: thisWeek) ?? thisWeek
        let lastStart = cal.date(byAdding: .day, value: -7, to: start) ?? start
        let nextStart = cal.date(byAdding: .day, value: 7, to: start) ?? start
        let s = TBGymStore.key(start)
        let l = TBGymStore.key(lastStart)
        let n = TBGymStore.key(nextStart)
        let week = body_.entries.filter { $0.date >= s && $0.date < n }
        let before = body_.entries.filter { $0.date >= l && $0.date < s }
        let avg = Self.mean(week.map(\.weight))
        let prev = Self.mean(before.map(\.weight))
        let fat = Self.mean(week.compactMap(\.fat))
        Button { TBToolboxRouter.shared.open(.body) } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    tbCaps(weekOffset == 0 ? "This week · weight" : "Week · weight")
                    Spacer()
                    Text("\(week.count) weigh-in\(week.count == 1 ? "" : "s")").font(.caption).foregroundColor(.tbMuted)
                }
                if let avg {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(String(format: "%.1f kg", avg))
                            .font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundColor(.tbText)
                        Text("average").font(.caption).foregroundColor(.tbMuted)
                        Spacer(minLength: 8)
                        if let prev {
                            Text(String(format: "%+.1f kg vs last week", avg - prev))
                                .font(.caption.weight(.semibold)).monospacedDigit()
                                .foregroundColor(towardGoal(avg - prev) ? .tbProteinC : .tbMuted)
                        }
                    }
                    if let fat {
                        Text(String(format: "Body fat %.1f%%", fat)).font(.caption).monospacedDigit().foregroundColor(.tbMuted)
                    }
                } else {
                    Text(weekOffset == 0 ? "No weigh-ins this week yet" : "No weigh-ins that week")
                        .font(.subheadline).foregroundColor(.tbMuted)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NoopPanelSurface(cornerRadius: 22))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// A change in the goal's direction (down when the goal weight is below the current one).
    private func towardGoal(_ change: Double) -> Bool {
        guard let goal = body_.goalWeight, let now = body_.currentWeight else { return change < 0 }
        return goal < now ? change < 0 : change > 0
    }

    private static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}

/// A line through `values`, scaled to fill the frame.
private struct TBHubSparkline: Shape {
    let values: [Double]

    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard values.count > 1, let lo = values.min(), let hi = values.max() else { return p }
        let span = max(hi - lo, 0.1)
        for (i, v) in values.enumerated() {
            let pt = CGPoint(x: rect.minX + rect.width * CGFloat(i) / CGFloat(values.count - 1),
                             y: rect.maxY - rect.height * CGFloat((v - lo) / span))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

// MARK: - Food week

/// The Calories screen's week budget card, on the hub. A tap on a day opens Calories.
private struct TBHubFoodWeek: View {
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    /// A day key in the week to show; nil = the current week.
    var anchor: String? = nil
    @State private var food = TBCalorieStore.shared
    @State private var bodyStore = TBBodyStore.shared

    var body: some View {
        TBWeekBudgetCard(data: TBEnergyData(repo: repo, profile: profile, food: food, bodyStore: bodyStore),
                         anchor: anchor) { _ in
            TBToolboxRouter.shared.open(.food)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 22))
    }
}

// MARK: - Month

/// The hub's month: a calendar of the days (green on target, orange over, a ring where you trained),
/// the month's deficit against its aim, sessions and the weight change, then one row per week and the
/// weekly average weight. A day or a week row zooms back into that week.
private struct TBHubMonthView: View {
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    /// 0 = this month, -1 = last month, and so on.
    let monthOffset: Int
    /// Opens the week holding the day.
    var openWeek: (Date) -> Void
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
        return VStack(spacing: 8) {
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(0..<7, id: \.self) { i in
                    Text(symbols[i]).font(.caption2).foregroundColor(.tbMuted)
                }
                ForEach(-lead..<0, id: \.self) { _ in Color.clear.frame(height: 1) }
                ForEach(dates, id: \.self) { d in
                    dayCell(d, byKey[TBGymStore.key(d)])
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
        return Button { openWeek(d) } label: {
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
        return Button { TBToolboxRouter.shared.open(.gym) } label: {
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
        return Button { TBToolboxRouter.shared.open(.body) } label: {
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
                    Button { openWeek(w.start) } label: {
                        HStack(spacing: 8) {
                            Text(range(w.start)).font(.subheadline).foregroundColor(.tbText)
                                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            Text(tbSigned(-w.budget.done)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                .foregroundColor(w.budget.done >= w.budget.aim - 50 ? .tbProteinC : .tbLossRed)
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

    private func range(_ start: Date) -> String {
        let cal = TBHubCalendar.calendar
        let end = cal.date(byAdding: .day, value: 6, to: start) ?? start
        let sameMonth = cal.component(.month, from: start) == cal.component(.month, from: end)
        let from = sameMonth ? start.formatted(.dateTime.day()) : start.formatted(.dateTime.day().month(.abbreviated))
        return "\(from) – \(end.formatted(.dateTime.day().month(.abbreviated)))"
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

/// Reorder, hide and show the hub's cards, and turn smart ordering and the week section on or off.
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
                    Text("Weight comes first in the morning until you weigh in, and Gym goes ahead of Food on a training day until you've lifted. Off keeps your order below.")
                }
                .listRowBackground(Color.tbCard)

                Section("Today's cards") {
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
                    Text("The week's deficit, training and weight, below today's cards.")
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
