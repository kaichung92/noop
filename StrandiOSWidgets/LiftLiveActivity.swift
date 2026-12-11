import WidgetKit
import SwiftUI
import ActivityKit
import StrandDesign

/// Live Activity for a running Lift Log session — the minimised session bar, on the Lock Screen and
/// in the Dynamic Island.
///
/// It carries the same four things the in-app bar does, in the same order, because it is answering
/// the same question from further away: what am I doing, on what, with what numbers, and how long.
/// The colour language matches too — green while a set is being worked, amber through the rest.
///
/// THE CLOCK TICKS WITHOUT THE APP. Both timers are `Text(timerInterval:)`, driven by dates in the
/// content state, so the Lock Screen counts on its own between pushes. The app only sends a new
/// state when something actually changes (stage, set, heart rate), never once a second to animate a
/// number.
struct LiftLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LiftActivityAttributes.self) { context in
            lockScreen(context.state)
                .activityBackgroundTint(StrandPalette.surfaceBase)
                .activitySystemActionForegroundColor(StrandPalette.textPrimary)
        } dynamicIsland: { context in
            let tint = tint(context.state)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.state.exercise, systemImage: "dumbbell.fill")
                        .font(.caption).lineLimit(1)
                        .foregroundStyle(tint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Label {
                        Text(context.state.bpm.map(String.init) ?? "—").monospacedDigit()
                    } icon: {
                        Image(systemName: "heart.fill")
                    }
                    .font(.caption)
                    .foregroundStyle(context.state.bpm == nil
                                     ? StrandPalette.textTertiary
                                     : StrandPalette.metricRose)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if showsRing(context.state) {
                        expandedRest(context.state, tint: tint)
                    } else {
                        HStack {
                            Text(context.state.detail ?? context.state.status)
                                .font(.caption).lineLimit(1)
                                .foregroundStyle(StrandPalette.textSecondary)
                            Spacer(minLength: 8)
                            clock(context.state, tint: tint)
                                .font(.system(size: 15, weight: .semibold, design: .rounded))
                        }
                    }
                }
            } compactLeading: {
                if showsRing(context.state) {
                    // Toolbox (fork): through a rest, the ring filling toward the rest's target takes this side.
                    restRing(context.state, size: 16)
                } else {
                    // The heart rate, where the island has the room for it, with the dumbbell standing in until
                    // the strap reports one — so this side is never the blank it was (Utku, 22 Sep 2026).
                    Label {
                        Text(context.state.bpm.map(String.init) ?? "").monospacedDigit()
                    } icon: {
                        Image(systemName: context.state.pausedClock != nil ? "pause.fill"
                              : context.state.bpm == nil ? "dumbbell.fill" : "heart.fill")
                    }
                    .font(Self.islandFont)
                    .foregroundStyle(context.state.bpm == nil ? tint : StrandPalette.metricRose)
                }
            } compactTrailing: {
                // Sized like the Lock Screen's clock: a running `Text(timerInterval:)` takes every point it
                // is offered, which stretched the island and left the digits adrift in its middle with blank
                // to their right (Utku, 22 Sep 2026). A hidden "00:00" in the same font gives the region the
                // width of the clock itself, and the live one is right-aligned over it.
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(verbatim: "00:00")
                        .font(Self.islandFont)
                        .monospacedDigit()
                        .hidden()
                        .overlay(alignment: .trailing) {
                            clock(context.state, tint: tint)
                                .font(Self.islandFont)
                                .multilineTextAlignment(.trailing)
                        }
                    targetLabel(context.state, size: 10)
                }
            } minimal: {
                if showsRing(context.state) {
                    restRing(context.state, size: 18)
                } else {
                    Image(systemName: "dumbbell.fill").foregroundStyle(tint)
                }
            }
        }
    }

    /// The Lock Screen clock's face, shared by the clock and the hidden template that sizes it.
    private static let clockFont = Font.system(size: 22, weight: .bold, design: .rounded)
    /// The Dynamic Island's compact face, shared by its heart rate, its clock and that clock's template.
    private static let islandFont = Font.system(size: 13, weight: .semibold, design: .rounded)
    /// Fork: the expanded island's rest clock, the largest number there.
    private static let expandedClockFont = Font.system(size: 28, weight: .bold, design: .rounded)

    /// Green while working, amber through the rest — the sheet's and the bar's colour language.
    private func tint(_ state: LiftActivityAttributes.ContentState) -> Color {
        if state.pausedClock != nil { return StrandPalette.textTertiary }   // fork: paused
        if isReady(state) { return StrandPalette.statusPositive }   // fork: the rest is done, go
        return state.isResting ? StrandPalette.metricAmber : StrandPalette.statusPositive
    }

    // MARK: Toolbox (fork): the rest ring
    //
    // The fork's rest counts UP (time rested so far) and carries its target separately. A ring in the
    // compact and minimal island, and a bar in the expanded island and on the Lock Screen, fill toward that
    // target on their own (`ProgressView(timerInterval:)`), and everything turns green once heart rate says
    // ready. NOOP's own Lift Log rest still counts down and sends no target, so none of this shows for it.

    /// A fork rest with a target still ahead of its start.
    private func hasRestTarget(_ state: LiftActivityAttributes.ContentState) -> Bool {
        guard state.isResting, state.restEndsAt == nil, let target = state.restTargetAt else { return false }
        return target > state.stageStartedAt
    }

    private func isReady(_ state: LiftActivityAttributes.ContentState) -> Bool {
        state.isResting && state.restReady == true
    }

    private func showsRing(_ state: LiftActivityAttributes.ContentState) -> Bool {
        state.pausedClock == nil && (hasRestTarget(state) || isReady(state))
    }

    /// Full and green once ready; otherwise amber, filling from the rest's start to its target.
    @ViewBuilder
    private func restRing(_ state: LiftActivityAttributes.ContentState, size: CGFloat) -> some View {
        if isReady(state) {
            Circle()
                .stroke(StrandPalette.statusPositive, lineWidth: max(2, size * 0.14))
                .padding(size * 0.08)
                .frame(width: size, height: size)
        } else if let target = state.restTargetAt, target > state.stageStartedAt {
            ProgressView(timerInterval: state.stageStartedAt...target, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.circular)
            .tint(StrandPalette.metricAmber)
            .frame(width: size, height: size)
        }
    }

    /// The same fill as a bar, for the expanded island and the Lock Screen.
    @ViewBuilder
    private func restBar(_ state: LiftActivityAttributes.ContentState) -> some View {
        if isReady(state) {
            Capsule().fill(StrandPalette.statusPositive).frame(height: 4)
        } else if let target = state.restTargetAt, target > state.stageStartedAt {
            ProgressView(timerInterval: state.stageStartedAt...target, countsDown: false) {
                EmptyView()
            } currentValueLabel: {
                EmptyView()
            }
            .progressViewStyle(.linear)
            .tint(StrandPalette.metricAmber)
        }
    }

    /// "/2:00" beside the clock: the rest's target. Gone once ready, when the clock alone says how long.
    @ViewBuilder
    private func targetLabel(_ state: LiftActivityAttributes.ContentState, size: CGFloat) -> some View {
        if hasRestTarget(state), !isReady(state), let target = state.restTargetAt {
            let secs = Int(target.timeIntervalSince(state.stageStartedAt).rounded())
            Text(verbatim: "/\(secs / 60):" + String(format: "%02d", secs % 60))
                .font(.system(size: size, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(StrandPalette.textTertiary)
        }
    }

    /// The expanded island through a fork rest: the status, a large clock over its target, the heart rate
    /// the rest is waiting for, and the bar.
    private func expandedRest(_ state: LiftActivityAttributes.ContentState, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(state.detail.map { "\(state.status) · \($0)" } ?? state.status)
                        .font(.caption.weight(isReady(state) ? .semibold : .regular))
                        .foregroundStyle(isReady(state) ? tint : StrandPalette.textSecondary)
                        .lineLimit(1)
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(verbatim: "00:00")
                            .font(Self.expandedClockFont)
                            .monospacedDigit()
                            .hidden()
                            .overlay(alignment: .leading) {
                                clock(state, tint: tint).font(Self.expandedClockFont)
                            }
                        targetLabel(state, size: 12)
                    }
                }
                Spacer(minLength: 6)
                if let ready = state.readyBpm, !isReady(state) {
                    Text(verbatim: "ready at ♥ \(ready)")
                        .font(.caption2)
                        .monospacedDigit()
                        .foregroundStyle(StrandPalette.textSecondary)
                }
            }
            restBar(state)
        }
    }

    private func lockScreen(_ state: LiftActivityAttributes.ContentState) -> some View {
        // Width goes to the words. The icon and the numbers sit nearer the banner's edges, and the heart
        // rate stacks over the clock instead of beside it, so the exercise and the next set lose less to
        // truncation — at the same sizes (Utku, 21 Sep 2026: "the writings are usually cut too quick").
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: "dumbbell.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(tint(state))
                    .overlay(alignment: .bottomTrailing) {
                        // Fork: paused.
                        if state.pausedClock != nil {
                            Image(systemName: "pause.circle.fill").font(.system(size: 10))
                                .foregroundStyle(StrandPalette.metricAmber)
                                .offset(x: 4, y: 3)
                        }
                    }

                VStack(alignment: .leading, spacing: 2) {
                    Text(state.exercise)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(StrandPalette.textPrimary)
                        .lineLimit(1)
                    Text(state.detail.map { "\(state.status) — \($0)" } ?? state.status)
                        .font(.caption)
                        .foregroundStyle(StrandPalette.textSecondary)
                        .lineLimit(1)
                    // The set coming up, alone on the line, arriving pre-localized from the app (the
                    // extension has no catalog). It puts the set number before the exercise, so the tail
                    // truncation a long name needs cuts the name and keeps the number.
                    Text(state.next)
                        .font(.caption2)
                        .foregroundStyle(StrandPalette.textTertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 6)

                // Heart rate over the clock, both flush right. A running `Text(timerInterval:)` takes all the
                // width it is offered, so the clock's width comes from a hidden "00:00" in the same font —
                // the widest a set or a rest shows under an hour — and the live clock is right-aligned over
                // it. Sized from the timer itself, a working set's count-up spread across the whole banner.
                //
                // The heart rate is ALWAYS present, dash and all. A readout that vanishes when the strap
                // stops reading is indistinguishable from a missing feature — which is exactly how it
                // was first reported.
                VStack(alignment: .trailing, spacing: 2) {
                    Label {
                        Text(state.bpm.map(String.init) ?? "—").monospacedDigit()
                    } icon: {
                        Image(systemName: "heart.fill")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(state.bpm == nil
                                     ? StrandPalette.textTertiary
                                     : StrandPalette.metricRose)

                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(verbatim: "00:00")
                            .font(Self.clockFont)
                            .monospacedDigit()
                            .hidden()
                            .overlay(alignment: .trailing) {
                                clock(state, tint: tint(state))
                                    .font(Self.clockFont)
                                    .multilineTextAlignment(.trailing)
                            }
                        targetLabel(state, size: 12)
                    }
                }
            }
            // Fork: the rest bar under the banner, filling toward the target.
            if showsRing(state) { restBar(state) }
        }
        .padding(.vertical, 14)
        .padding(.leading, 10)
        .padding(.trailing, 12)
    }

    /// Counts DOWN through a rest (the number you act on) and UP through a set, both self-ticking.
    ///
    /// Both branches use `Text(timerInterval:)`, which is the API widgets are given for a clock that
    /// advances without the app pushing. `Text(date, style: .timer)` looks equivalent and is not: on
    /// the Lock Screen it rendered "25 minutes" — a rounded, prose duration — where a gym timer has
    /// to read 25:02. Verified in the simulator, which is the only reason it was caught.
    ///
    /// A rest that is over reads 0:00 and stays there, as the in-app bar does
    /// (`LiftSessionEngine.restRemaining` floors at zero). It used to count UP past the end, and a
    /// clock climbing from zero on the Lock Screen read as a new timer rather than a finished rest
    /// (gym session, 16 Sep 2026). The countdown's range therefore starts at the REST'S start, not at
    /// `.now`: a widget re-rendered after the end — for a heart-rate push, say — still gets a range
    /// that is entirely past, which `Text(timerInterval:)` shows as its end value instead of switching
    /// to a count-up. A rest with no length (the sheet is complete) has no range to count and shows
    /// the same 0:00. A working set counts up from its start; a zero-length range would render
    /// nothing, so that end is pushed a day out — well beyond any session.
    private func clock(_ state: LiftActivityAttributes.ContentState, tint: Color) -> some View {
        Group {
            if let paused = state.pausedClock {
                // Fork: a paused session's clock stands still.
                Text(verbatim: paused)
            } else if let ends = state.restEndsAt {
                if ends > state.stageStartedAt {
                    Text(timerInterval: state.stageStartedAt...ends, countsDown: true)
                } else {
                    Text(verbatim: "0:00")
                }
            } else {
                Text(timerInterval: state.stageStartedAt...state.stageStartedAt.addingTimeInterval(86_400),
                     countsDown: false)
            }
        }
        .monospacedDigit()
        .foregroundStyle(tint)
    }
}
