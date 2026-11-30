import SwiftUI
import StrandDesign

/// Today tab: a calories strip (opens the Calories screen), then Gym and Body tiles.
struct TBTodayShortcuts: View {
    /// The Today cards' surface opacity, so the tiles match the cards around them.
    var surfaceOpacity: Double = 1

    @State private var gym = TBGymStore.shared
    @State private var bodyStore = TBBodyStore.shared
    @State private var loggingWeight = false

    var body: some View {
        VStack(spacing: 8) {
            if let app = AppModel.shared {
                TBEnergyTile(repo: app.repo, profile: app.profile, surfaceOpacity: surfaceOpacity)
            }
            HStack(spacing: 8) {
                tile(.gym, icon: "dumbbell.fill", title: "Gym", value: gymValue, sub: gymSub)
                tile(.body, icon: "scalemass.fill", title: "Body", value: bodyValue, sub: bodySub)
                    .overlay(alignment: .topTrailing) {
                        Button { loggingWeight = true } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(StrandPalette.surfaceBase)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(StrandPalette.accent))
                        }
                        .buttonStyle(.plain)
                        .padding(8)
                        .accessibilityLabel("Log weigh-in")
                    }
            }
        }
        .sheet(isPresented: $loggingWeight) { TBWeighInView().environment(bodyStore) }
    }

    private func tile(_ screen: TBToolboxScreen, icon: String, title: String, value: String, sub: String) -> some View {
        NavigationLink {
            TBToolboxScreenHost(screen: screen)
                .background(StrandPalette.surfaceBase.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StrandPalette.accent)
                    Text(title).font(StrandFont.caption).foregroundStyle(StrandPalette.textSecondary)
                }
                Text(value).font(StrandFont.number(17)).foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(sub).font(StrandFont.caption).foregroundStyle(StrandPalette.textTertiary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(NoopPanelSurface(cornerRadius: 18, surfaceOpacity: surfaceOpacity))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title): \(value), \(sub)")
    }

    // ── Gym ──

    private var todayGym: [TBExerciseLog] { gym.workout(Date()) }

    private var gymValue: String {
        let sets = todayGym.reduce(0) { $0 + $1.sets.count }
        let minutes = todayGym.reduce(0.0) { $0 + $1.cardio.reduce(0) { $0 + $1.minutes } }
        if sets > 0 { return "\(sets) sets" }
        if minutes > 0 { return TBGymStore.minutesText(minutes) }
        return "Train"
    }

    private var gymSub: String {
        if !todayGym.isEmpty { return "\(todayGym.count) exercise\(todayGym.count == 1 ? "" : "s")" }
        if let plan = gym.activePlan, !plan.days.isEmpty { return "Next: \(plan.days[gym.nextPlanDay].name)" }
        return "No workout yet"
    }

    // ── Body ──

    private var bodyValue: String {
        let avg = TBBodyStore.rollingAverage(bodyStore.entries) { $0.weight }.last ?? nil
        return avg.map { "\(tbFmt1($0)) kg" } ?? "Weigh in"
    }

    private var bodySub: String {
        guard let last = bodyStore.entries.last else { return "7-day average" }
        if let trend = TBBodyStore.trendPerWeek(bodyStore.entries) { return String(format: "%+.2f kg/wk", trend) }
        return last.fat.map { "\(tbNum($0))% body fat" } ?? "7-day average"
    }
}
