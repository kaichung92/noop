import SwiftUI
import StrandDesign

/// The top of the Body screen: the weight now over a dial that runs from the weight the goal was set at
/// (left) to the goal (right). Without a goal the dial is bare and asks for one.
struct TBBodyDial: View {
    let progress: TBBodyProgress
    let logWeight: () -> Void
    let editGoal: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = 0.0

    private static let height: CGFloat = 268

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .top) {
                dial
                reading.padding(.top, 34)
                ends
            }
            .frame(maxWidth: 420)
            .frame(height: Self.height)
            if progress.goal == nil {
                Button("Set a goal", action: editGoal).buttonStyle(TBHubButtonStyle())
            } else if let line = progress.line {
                Text(line).font(.system(size: 15)).foregroundStyle(StrandPalette.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { fill() }
        .onChange(of: progress.share) { _, _ in fill() }
    }

    private func fill() {
        let share = progress.share ?? 0
        if reduceMotion {
            shown = share
        } else {
            withAnimation(.easeOut(duration: 0.9)) { shown = share }
        }
    }

    private var dial: some View {
        ZStack {
            TBBodyArc(share: 1).stroke(StrandPalette.surfaceInset.opacity(0.7), style: StrokeStyle(lineWidth: 22, lineCap: .round))
            TBBodyArcTicks().stroke(StrandPalette.textPrimary.opacity(0.28), lineWidth: 1.5)
            if progress.share != nil {
                TBBodyArc(share: shown).stroke(StrandPalette.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                TBBodyArc(share: shown, dot: true).fill(StrandPalette.textPrimary)
            }
        }
        .accessibilityHidden(true)
    }

    private var reading: some View {
        VStack(spacing: 2) {
            Text(progress.now == nil ? "No weigh-ins yet" : "Weight, 7-day average")
                .font(.system(size: 15)).foregroundStyle(StrandPalette.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(progress.now.map { String(format: "%.1f", $0) } ?? "–")
                    .font(StrandFont.rounded(64, weight: .bold)).monospacedDigit()
                Text("kg").font(.system(size: 20, weight: .semibold)).foregroundStyle(StrandPalette.textSecondary)
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .accessibilityElement(children: .combine)
            Button("Log weight", action: logWeight)
                .buttonStyle(TBHubButtonStyle(prominent: true))
                .padding(.top, 4)
        }
    }

    /// The two ends' names, under the arc's tips.
    @ViewBuilder private var ends: some View {
        if let goal = progress.goal {
            HStack {
                if let start = progress.start { end("Started", start) }
                Spacer()
                end("Goal", goal)
            }
            .frame(width: 372)
            .padding(.top, 190)
        }
    }

    private func end(_ name: String, _ kg: Double) -> some View {
        VStack(spacing: 0) {
            Text(name).font(.system(size: 13)).foregroundStyle(StrandPalette.textSecondary)
            Text(String(format: "%.1f", kg)).font(.system(size: 17, weight: .bold)).monospacedDigit()
                .foregroundStyle(StrandPalette.textPrimary)
        }
        .frame(width: 60)
        .accessibilityElement(children: .combine)
    }
}

/// How far along the weight goal is, from plain numbers.
struct TBBodyProgress: Equatable {
    let now: Double?
    let start: Double?
    let goal: Double?
    /// Kilograms a week the weigh-ins are really moving; nil when there are too few to say.
    let pace: Double?
    /// How long the plan says it takes.
    var planWeeks: Double? = nil

    /// How much of the way from the start to the goal is covered; nil without all three weights.
    var share: Double? {
        guard let now, let start, let goal, abs(goal - start) >= 0.05 else { return nil }
        return min(max((now - start) / (goal - start), 0), 1)
    }

    /// "2.0 kg to go, about 10 weeks at this pace". The pace leads when it points at the goal; otherwise the
    /// plan's own estimate.
    var line: String? {
        guard let now, let goal else { return nil }
        let left = goal - now
        // At the goal, or past it on the side the goal was set from.
        if abs(left) < 0.05 || (start.map { (goal - $0) * left < 0 && abs(goal - $0) >= 0.05 } ?? false) { return "Goal reached" }
        let togo = String(format: "%.1f kg to go", abs(left))
        if let pace, abs(pace) >= 0.05, pace * left > 0 {
            return "\(togo), about \(Self.weeks(left / pace)) at this pace"
        }
        if let planWeeks { return "\(togo), about \(Self.weeks(planWeeks)) on your plan" }
        return togo
    }

    static func weeks(_ w: Double) -> String {
        let n = max(1, Int(w.rounded()))
        return n == 1 ? "1 week" : "\(n) weeks"
    }
}

/// The dial's shape: a wide arc through the bottom, left to right. `dot` draws the marker at its end.
private struct TBBodyArc: Shape {
    var share: Double
    var dot = false
    var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    static let radius: CGFloat = 146
    static func center(_ rect: CGRect) -> CGPoint { CGPoint(x: rect.midX, y: 100) }
    /// Degrees clockwise from the right: 158 at the left tip, 22 at the right one.
    static func angle(_ share: Double) -> Double { 158 - 136 * share }

    static func point(_ share: Double, _ r: CGFloat, in rect: CGRect) -> CGPoint {
        let a = angle(share) * .pi / 180, c = center(rect)
        return CGPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        if dot {
            let c = Self.point(share, Self.radius, in: rect)
            p.addEllipse(in: CGRect(x: c.x - 9, y: c.y - 9, width: 18, height: 18))
            return p
        }
        // Short straight steps, so it needs no reading of which way "clockwise" goes.
        let steps = max(2, Int(68 * share))
        p.move(to: Self.point(0, Self.radius, in: rect))
        for i in 1...steps { p.addLine(to: Self.point(share * Double(i) / Double(steps), Self.radius, in: rect)) }
        return p
    }
}

private struct TBBodyArcTicks: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for i in 0...36 {
            let share = Double(i) / 36
            p.move(to: TBBodyArc.point(share, TBBodyArc.radius - 6, in: rect))
            p.addLine(to: TBBodyArc.point(share, TBBodyArc.radius + 6, in: rect))
        }
        return p
    }
}
