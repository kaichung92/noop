import SwiftUI
import WidgetKit
import PhotosUI
import StrandDesign

// MARK: - Publishing to the Calories widget

/// Writes the Calories widget's figures into the App Group and reloads the widget, only when they change.
@MainActor
enum TBCaloriesWidgetPublisher {
    private static var last: CaloriesWidgetData?

    /// `force` writes and reloads even when nothing changed (on leaving the app), so the widget can never
    /// be left on a snapshot taken before NOOP's data finished loading.
    static func publish(_ data: TBEnergyData, deficit baseDeficit: Double = TBEnergyTarget.deficit, force: Bool = false) {
        let today = data.today()
        let entries = data.food.logs[today.day] ?? []
        let burn: Double? = today.projectedOutKcal > 0 ? data.targetBurn(today, calibration: data.calibration()) : nil
        // With day types on, today's own target (a Fast is 0; a Cheat day is drawn at maintenance).
        let planned = TBDayPlanner(data: data).day(today.day)
        let deficit = planned.map { p in burn.map { p.displayDeficit(burn: $0) } ?? (p.deficit ?? 0) } ?? baseDeficit
        // 0 = no NOOP burn to build a target on; the widget shows a dash for it.
        let target = burn.map { max($0 - deficit, 0) } ?? 0
        var snap = CaloriesWidgetData(
            day: today.day,
            inKcal: today.inKcal ?? 0,
            outKcal: today.outKcal,
            targetKcal: target,
            proteinG: entries.reduce(0) { $0 + ($1.protein ?? 0) },
            proteinGoalG: planned?.protein ?? data.food.proteinGoal,
            carbsG: entries.reduce(0) { $0 + ($1.carbs ?? 0) },
            fatG: entries.reduce(0) { $0 + ($1.fat ?? 0) },
            updated: Date(),
            burnKcal: burn, deficitKcal: deficit, outKnown: today.source != .none)
        // Ignore changes under 1 kcal / 1 g and the timestamp, so redraws don't reload the widget.
        if !force, let last, last.day == snap.day,
           abs(last.inKcal - snap.inKcal) < 1, abs(last.outKcal - snap.outKcal) < 1,
           abs(last.targetKcal - snap.targetKcal) < 1, abs(last.proteinG - snap.proteinG) < 1,
           abs(last.carbsG - snap.carbsG) < 1, abs(last.fatG - snap.fatG) < 1,
           last.proteinGoalG == snap.proteinGoalG, last.outKnown == snap.outKnown,
           abs((last.burnKcal ?? -1) - (snap.burnKcal ?? -1)) < 1, last.deficitKcal == snap.deficitKcal {
            return
        }
        snap.updated = Date()
        snap.save()
        last = snap
        WidgetCenter.shared.reloadTimelines(ofKind: CaloriesWidgetData.kind)
    }

    /// Publishes from the running app (Apple Health calories refreshed first).
    static func publishNow(force: Bool) async {
        guard let app = AppModel.shared else { return }
        await TBAppleCalories.shared.refresh(app.repo)
        publish(TBEnergyData(repo: app.repo, profile: app.profile, food: .shared, bodyStore: .shared), force: force)
    }

}

// MARK: - noop://food deep links

/// What a `noop://food…` link asks for.
enum TBFoodLinkAction: String, Identifiable {
    case open, snap, add, quick, ai, gallery
    /// Not a Calories action: the widget's background tap, which lands on the Toolbox hub.
    case home
    var id: String { rawValue }

    init?(url: URL) {
        guard url.scheme == "noop", url.host == "food" else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }.first ?? ""
        self = TBFoodLinkAction(rawValue: path) ?? .open
    }
}

/// Carries a widget tap from `onOpenURL` to the tab shell, which opens what the tap names straight away.
/// Only touched from SwiftUI on the main thread; not actor-isolated so it can seed a view's `@State`.
@Observable
final class TBFoodLinkRouter {
    static let shared = TBFoodLinkRouter()
    var pending: TBFoodLinkAction?
    /// Set by a widget tap away from its buttons; the tab shell shows the Toolbox hub and clears it. A flag
    /// rather than a counter, so a tap that cold-launches NOOP is still seen once the shell appears.
    var homeRequested = false

    /// Returns true when `url` was a food link.
    @discardableResult
    func handle(_ url: URL) -> Bool {
        guard let action = TBFoodLinkAction(url: url) else { return false }
        if action == .home {
            pending = nil
            homeRequested = true
        } else {
            pending = action
        }
        return true
    }
}

/// Opens a food link's destination directly over whatever is on screen: Snap goes straight to the camera,
/// Gallery straight to the photo library (both then land on the AI estimate with the photos in), and Add,
/// Quick add and AI estimate open their own sheet. Only `open` goes to the Calories screen, on the Toolbox
/// tab. Used by the widget's buttons, the hub's food buttons and the Toolbox hold menu.
struct TBFoodLinkPresenter: ViewModifier {
    @State private var links = TBFoodLinkRouter.shared
    @State private var camera = false
    @State private var shots: [UIImage] = []
    @State private var library = false
    @State private var picks: [PhotosPickerItem] = []
    @State private var route: Route?

    /// The sheet a link ends on.
    struct Route: Identifiable {
        enum Kind { case add, quick, ai }
        let id = UUID()
        let kind: Kind
        var photos: [UIImage] = []
        var picks: [PhotosPickerItem] = []
    }

    func body(content: Content) -> some View {
        content
            // `initial`: a tap that cold-launches NOOP is already pending when the shell appears.
            .onChange(of: links.pending, initial: true) { _, action in
                guard let action else { return }
                links.pending = nil
                // Something already up (Coach, a weigh-in, an earlier food sheet) would swallow the new sheet
                // or camera: close it first, then open what the tap asked for once it has gone.
                if Self.closePresented() {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        open(action)
                    }
                } else {
                    open(action)
                }
            }
            .fullScreenCover(isPresented: $camera, onDismiss: {
                // Cancelling the camera leaves nothing open.
                if !shots.isEmpty { route = Route(kind: .ai, photos: shots) }
            }) {
                TBCameraPicker { shots.append($0) }.ignoresSafeArea()
            }
            .photosPicker(isPresented: $library, selection: $picks, maxSelectionCount: 4, matching: .images)
            .onChange(of: library) { _, showing in
                guard !showing, !picks.isEmpty else { return }
                let chosen = picks
                // Let the photo library finish closing; a sheet presented during that is dropped.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(400))
                    route = Route(kind: .ai, picks: chosen)
                }
            }
            .sheet(item: $route) { r in
                let day = TBDay.todayDate(AppModel.shared?.repo)
                Group {
                    switch r.kind {
                    case .add: TBFoodPickerView(mode: .log(day: day))
                    case .quick: TBQuickAddView(day: day)
                    case .ai: TBAIEstimateView(day: day, photos: r.photos, photoPicks: r.picks)
                    }
                }
                .environment(TBCalorieStore.shared)
            }
    }

    /// Dismisses whatever is presented over the app's window, if anything. True when something was.
    @MainActor
    private static func closePresented() -> Bool {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        guard let shown = window?.rootViewController?.presentedViewController, !shown.isBeingDismissed else {
            return false
        }
        shown.presentingViewController?.dismiss(animated: true)
        return true
    }

    private func open(_ action: TBFoodLinkAction) {
        // A meal picked on the Calories screen earlier must not carry over to a widget add.
        TBCalorieStore.shared.mealForNextAdd = nil
        switch action {
        case .snap:
            if TBCameraPicker.isAvailable {
                shots = []
                camera = true
            } else {
                route = Route(kind: .ai)
            }
        case .gallery:
            picks = []
            library = true
        case .add: route = Route(kind: .add)
        case .quick: route = Route(kind: .quick)
        case .ai: route = Route(kind: .ai)
        case .open: TBToolboxRouter.shared.open(.food)
        case .home: break
        }
    }
}
