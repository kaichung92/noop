import SwiftUI
import StrandDesign

// Every day of the plan as a button, with how long ago it was done. Today, the Toolbox and Workouts all show
// this one, so changing the workout is a tap on each of them.

/// The colours a workout card is drawn in: Today's grey, or the Toolbox's.
struct TBCardLook {
    var inset: Color
    var text: Color
    var muted: Color

    static let toolbox = TBCardLook(inset: StrandPalette.surfaceOverlay, text: .tbText, muted: .tbMuted)
    static let today = TBCardLook(inset: NoopVisualStyle.todayInset, text: NoopVisualStyle.todayText,
                                  muted: NoopVisualStyle.todayMuted)
}

/// The plan's days side by side, the picked one filled. `other` adds a last button that opens a menu.
struct TBPlanDayPicker<Other: View>: View {
    let selected: Int?
    let look: TBCardLook
    let pick: (Int) -> Void
    private let other: Other?
    @State private var gym = TBGymStore.shared

    init(selected: Int?, look: TBCardLook = .toolbox, pick: @escaping (Int) -> Void, @ViewBuilder other: () -> Other) {
        self.selected = selected
        self.look = look
        self.pick = pick
        self.other = other()
    }

    fileprivate init(selected: Int?, look: TBCardLook, pick: @escaping (Int) -> Void, other: Other?) {
        self.selected = selected
        self.look = look
        self.pick = pick
        self.other = other
    }

    var body: some View {
        let days = gym.activePlan?.days ?? []
        let row = TBPlanPicking.columns(days.count + (other == nil ? 0 : 1))
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: row), spacing: 6) {
            ForEach(Array(days.enumerated()), id: \.offset) { i, day in
                let on = i == selected
                Button { pick(i) } label: { chip(day.name, gym.planDayNote(i), on: on) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(day.name), \(gym.planDayNote(i))")
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
            if let other {
                Menu { other } label: { chip("Other", "anything", on: false) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Other workout")
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func chip(_ name: String, _ note: String, on: Bool) -> some View {
        VStack(spacing: 0) {
            Text(name).font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(on ? NoopVisualStyle.onWorkout : look.text)
            Text(note).font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(on ? NoopVisualStyle.onWorkout : look.muted)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: 54)
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(on ? NoopVisualStyle.workout : look.inset))
        .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

extension TBPlanDayPicker where Other == EmptyView {
    init(selected: Int?, look: TBCardLook = .toolbox, pick: @escaping (Int) -> Void) {
        self.init(selected: selected, look: look, pick: pick, other: nil)
    }
}

enum TBPlanPicking {
    /// Buttons to a row: up to four on one row, then rows as even as they come. They wrap instead of
    /// scrolling, so every day is in sight.
    static func columns(_ count: Int) -> Int {
        count <= 4 ? max(count, 1) : count % 4 == 0 || count % 4 == 3 ? 4 : 3
    }
}

/// A plan day's first exercises, each with its sets and what was lifted last time.
struct TBPlanDayLines: View {
    let day: TBPlanDay
    var look: TBCardLook = .toolbox
    @State private var gym = TBGymStore.shared

    private static let shown = 3

    var body: some View {
        VStack(spacing: 5) {
            ForEach(Array(day.items.prefix(Self.shown).enumerated()), id: \.offset) { _, item in
                TBResultLine(name: item.name, result: gym.planItemNote(item), look: look)
            }
            if day.items.count > Self.shown {
                Text("and \(day.items.count - Self.shown) more")
                    .font(.system(size: 14, design: .rounded)).foregroundStyle(look.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// An exercise on the left, what there is to say about it on the right.
struct TBResultLine: View {
    let name: String
    let result: String
    var look: TBCardLook = .toolbox

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(name).foregroundStyle(look.text)
            Spacer(minLength: 0)
            Text(result).monospacedDigit().foregroundStyle(look.muted).layoutPriority(1)
        }
        .font(.system(size: 15, design: .rounded))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }
}

extension TBGymStore {
    /// An exercise on the log read as one of a plan's: three sets, or no set time for cardio, unless it says.
    func planItem(_ log: TBExerciseLog) -> TBPlanItem {
        TBPlanItem(name: log.name, target: log.target ?? (exercise(log.name).isCardio ? 0 : 3))
    }

    /// "4 sets, last 60 kg × 8", or "20 min" for cardio.
    func planItemNote(_ item: TBPlanItem, before day: Date = Date()) -> String {
        if exercise(item.name).isCardio { return item.target > 0 ? "\(item.target) min" : "cardio" }
        let sets = "\(item.target) set\(item.target == 1 ? "" : "s")"
        guard let top = lastSession(item.name, before: day)?.topSet else { return sets }
        return sets + ", last \(Self.kg(top.weight)) × \(top.reps)"
    }

    /// What an exercise came to on `day`, against the time before: "62.5 kg × 8, your best yet".
    func resultNote(_ log: TBExerciseLog, on day: Date) -> String {
        guard let top = TBSession(date: "", sets: log.sets).topSet else { return Self.cardioText(log.cardio) }
        let now = "\(Self.kg(top.weight)) × \(top.reps)"
        guard let last = lastSession(log.name, before: day)?.topSet else { return now + ", first time" }
        let best = previousBest(log.name, before: day)
        if best > 0, (log.sets.map(\.e1rm).max() ?? 0) > best + 0.01 { return now + ", your best yet" }
        if top.weight != last.weight {
            return now + ", \(Self.kg(abs(top.weight - last.weight))) \(top.weight > last.weight ? "heavier" : "lighter")"
        }
        let more = top.reps - last.reps
        if more == 0 { return now + ", same as last" }
        let count = abs(more) == 1 ? "one" : "\(abs(more))"
        return now + ", \(count) \(more > 0 ? "more" : "fewer") rep\(abs(more) == 1 ? "" : "s")"
    }
}
