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
            Text("This week")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(StrandPalette.textPrimary)
            if let app = AppModel.shared {
                TBHubFoodWeek(repo: app.repo, profile: app.profile)
            }
            TBWorkoutsHomeView(parts: [.week], embedded: true).environment(gym)
            TBHubWeightWeek().environment(bodyStore)
            if bodyStore.plan != nil {
                VStack(alignment: .leading, spacing: 8) {
                    tbCaps("Weekly review")
                    TBGoalReviewCard().environment(bodyStore)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(NoopPanelSurface(cornerRadius: 22))
            }
        }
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

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.locale = .current
        return c
    }

    var body: some View {
        let cal = Self.calendar
        let start = cal.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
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
                    tbCaps("This week · weight")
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
                    Text("No weigh-ins this week yet").font(.subheadline).foregroundColor(.tbMuted)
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
    @State private var food = TBCalorieStore.shared
    @State private var bodyStore = TBBodyStore.shared

    var body: some View {
        TBWeekBudgetCard(data: TBEnergyData(repo: repo, profile: profile, food: food, bodyStore: bodyStore)) { _ in
            TBToolboxRouter.shared.open(.food)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 22))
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
