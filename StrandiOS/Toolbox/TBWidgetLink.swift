import SwiftUI
import WidgetKit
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
        // Never replace a known burn with an unknown one for the same day: at launch the app can publish
        // before NOOP's days have loaded, which left the widget on "— out" with a nonsense landing.
        if snap.outKnown != true, let prev = last ?? CaloriesWidgetData.load(), prev.day == snap.day, prev.outKnown == true {
            return
        }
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
    /// Not a Calories action: the widget's background tap, which lands on Today.
    case home
    var id: String { rawValue }

    init?(url: URL) {
        guard url.scheme == "noop", url.host == "food" else { return nil }
        let path = url.pathComponents.filter { $0 != "/" }.first ?? ""
        self = TBFoodLinkAction(rawValue: path) ?? .open
    }
}

/// Carries a widget tap from `onOpenURL` to the screen that presents the Calories sheet. Only touched
/// from SwiftUI on the main thread; not actor-isolated so it can seed a view's `@State`.
@Observable
final class TBFoodLinkRouter {
    static let shared = TBFoodLinkRouter()
    var pending: TBFoodLinkAction?

    /// Returns true when `url` was a food link.
    /// Bumped by a widget tap meant for the Today screen; the tab shell switches to Today on each change.
    var homeRequests = 0

    @discardableResult
    func handle(_ url: URL) -> Bool {
        guard let action = TBFoodLinkAction(url: url) else { return false }
        if action == .home {
            pending = nil
            homeRequests += 1
        } else {
            pending = action
        }
        return true
    }
}

/// The Calories screen as a sheet, opened from the widget, optionally straight into an add option.
struct TBFoodLinkSheet: View {
    let action: TBFoodLinkAction
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let app = AppModel.shared {
                    TBFoodView(repo: app.repo, profile: app.profile, initialSheet: initialSheet)
                        .environment(TBCalorieStore.shared)
                } else {
                    ProgressView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var initialSheet: TBFoodView.Sheet? {
        switch action {
        case .open: return nil
        case .snap: return TBCameraPicker.isAvailable ? .aiCamera : .aiEstimate
        case .ai: return .aiEstimate
        case .add: return .addFood
        case .quick: return .quickAdd
        case .gallery: return .aiGallery
        case .home: return nil
        }
    }
}
