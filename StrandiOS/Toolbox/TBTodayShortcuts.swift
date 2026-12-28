import SwiftUI
import StrandDesign

/// Today tab: the Calories card, which opens Calories on the Toolbox tab. Gym and Weight live on the
/// Toolbox hub, so Today no longer carries their tiles.
struct TBTodayShortcuts: View {
    /// The Today cards' surface opacity, so the card matches the cards around it.
    var surfaceOpacity: Double = 1

    var body: some View {
        if let app = AppModel.shared {
            TBTodayCaloriesCard(repo: app.repo, profile: app.profile, surfaceOpacity: surfaceOpacity)
        }
    }
}
