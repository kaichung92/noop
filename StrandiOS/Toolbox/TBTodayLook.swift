import SwiftUI
import StrandDesign

// The pieces of the new look that Today, Body and Coach share: the big Charge dial, and the quiet card that
// says one number (its name, which way it is going, its value, and a small line).

// MARK: - Which way a number is going

/// The direction of a run of values, oldest first: the last third against the first, measured against how much
/// the values jump about anyway, so a noisy but level week reads as steady.
enum TBTrend: Equatable {
    case rising, falling, steady

    /// Nil with fewer than five values: too few to say.
    init?(_ values: [Double]) {
        guard values.count >= 5 else { return nil }
        let mean = values.reduce(0, +) / Double(values.count)
        let spread = (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)).squareRoot()
        let third = max(2, values.count / 3)
        let first = values.prefix(third).reduce(0, +) / Double(third)
        let last = values.suffix(third).reduce(0, +) / Double(third)
        guard spread > 0, abs(last - first) > spread else { self = .steady; return }
        self = last > first ? .rising : .falling
    }

    var word: String {
        switch self {
        case .rising: return "Rising"
        case .falling: return "Falling"
        case .steady: return "Steady"
        }
    }

    var icon: String {
        switch self {
        case .rising: return "arrow.up.circle.fill"
        case .falling: return "arrow.down.circle.fill"
        case .steady: return "arrow.right.circle.fill"
        }
    }
}

// MARK: - The number card

/// One number on one card. `trailing` is the small line, or whatever says it better (a bar).
struct TBNumberCard<Trailing: View>: View {
    let title: String
    /// The small mark and word before the value; both nil when there is nothing to say about it.
    var icon: String? = nil
    var word: String? = nil
    let value: String
    /// A caveat about the value, on its own line.
    var note: String? = nil
    var surfaceOpacity: Double = 1
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(StrandPalette.textPrimary)
                HStack(spacing: 5) {
                    if let icon {
                        Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                    }
                    if let word {
                        Text(word)
                        Text("·")
                    }
                    Text(value).fontWeight(.semibold).monospacedDigit().foregroundStyle(StrandPalette.textPrimary)
                }
                .font(.system(size: 15))
                .foregroundStyle(StrandPalette.textSecondary)
                if let note {
                    Text(note).font(StrandFont.footnote).foregroundStyle(StrandPalette.textSecondary)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
        .background(NoopPanelSurface(cornerRadius: 22, surfaceOpacity: surfaceOpacity))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

extension TBNumberCard where Trailing == TBTrendLine {
    /// A number with its recent values, oldest first: the direction word and the line both come from them.
    init(_ title: String, value: String, values: [Double], note: String? = nil, surfaceOpacity: Double = 1) {
        let trend = TBTrend(values)
        self.init(title: title, icon: trend?.icon, word: trend?.word, value: value, note: note,
                  surfaceOpacity: surfaceOpacity) { TBTrendLine(values: values) }
    }
}

/// The small line on a number card, ending in a dot. Draws nothing with fewer than two values.
struct TBTrendLine: View {
    let values: [Double]

    var body: some View {
        if values.count > 1 {
            ZStack {
                TBTrendShape(values: values)
                    .stroke(StrandPalette.textSecondary, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                TBTrendShape(values: values, dotOnly: true).fill(StrandPalette.textPrimary)
            }
            .frame(width: 92, height: 32)
            .accessibilityHidden(true)
        }
    }
}

private struct TBTrendShape: Shape {
    let values: [Double]
    var dotOnly = false

    func path(in rect: CGRect) -> Path {
        let area = rect.insetBy(dx: 4, dy: 4)
        let low = values.min() ?? 0, high = values.max() ?? 0
        let step = area.width / CGFloat(max(values.count - 1, 1))
        func point(_ i: Int) -> CGPoint {
            // A flat run sits in the middle rather than on the floor.
            let share = high > low ? CGFloat((values[i] - low) / (high - low)) : 0.5
            return CGPoint(x: area.minX + CGFloat(i) * step, y: area.maxY - share * area.height)
        }
        var p = Path()
        guard values.count > 1 else { return p }
        if dotOnly {
            let end = point(values.count - 1)
            p.addEllipse(in: CGRect(x: end.x - 3.5, y: end.y - 3.5, width: 7, height: 7))
            return p
        }
        p.move(to: point(0))
        for i in 1..<values.count { p.addLine(to: point(i)) }
        return p
    }
}

/// A section's name over its cards, with an optional quiet link on the right.
struct TBSectionTitle: View {
    let title: String
    var link: String? = nil
    var action: () -> Void = {}

    init(_ title: String, link: String? = nil, action: @escaping () -> Void = {}) {
        self.title = title
        self.link = link
        self.action = action
    }

    var body: some View {
        HStack {
            Text(title).font(.system(size: 20, weight: .bold)).foregroundStyle(StrandPalette.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let link {
                Button(action: action) {
                    Text(link).font(.system(size: 15, weight: .semibold)).foregroundStyle(StrandPalette.textSecondary)
                        .padding(.leading, 24)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 30)
        .padding(.top, 10)
    }
}

// MARK: - Today's scores

/// One of Today's three scores, as the hero draws it.
struct TBScore {
    let label: String
    /// Nil before there is one.
    let value: Double?
    var top: Double = 100
    var decimals = 0
    let tint: Color
    let route: TabRoute
    /// Opens how the score is worked out.
    let explain: () -> Void

    var share: Double { value.map { min(max($0 / top, 0), 1) } ?? 0 }

    var spoken: String {
        guard let value else { return "no data yet" }
        return decimals > 0 ? String(format: "%.\(decimals)f", value) : String(Int(value.rounded()))
    }
}

/// Today's top: Charge in the middle inside its dial, Effort and Rest beside it, with no card around them.
/// A tap on a score opens its trend; a tap on its name, how it is scored.
struct TBTodayHero: View {
    let charge: TBScore
    let effort: TBScore
    let rest: TBScore
    /// What Charge is standing on ("Calibrating", "Last night"), under its name.
    var chargeNote: String? = nil
    /// Where the scores came from.
    var source: String? = nil
    let animated: Bool

    var body: some View {
        VStack(spacing: 4) {
            ViewThatFits(in: .horizontal) {
                vessels(large: 172, small: 82)
                vessels(large: 146, small: 70)  // narrower phones
            }
            name(charge, size: 17, color: StrandPalette.textPrimary)
            if let line = [chargeNote, source].compactMap({ $0 }).joined(separator: " · ").nonEmpty {
                Text(line).font(.system(size: 13)).foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 6)
    }

    private func vessels(large: CGFloat, small width: CGFloat) -> some View {
        HStack(alignment: .center, spacing: 0) {
            small(effort, size: width)
            Spacer(minLength: 0)
            gauge(charge, size: large, number: large * 0.38)
                .padding(13)
                .background { TBDial(share: charge.share, tint: charge.tint, animated: animated) }
            Spacer(minLength: 0)
            small(rest, size: width)
        }
    }

    private func small(_ score: TBScore, size: CGFloat) -> some View {
        VStack(spacing: 2) {
            gauge(score, size: size, number: size * 0.33)
            name(score, size: 14, color: StrandPalette.textSecondary)
        }
    }

    private func gauge(_ score: TBScore, size: CGFloat, number: CGFloat) -> some View {
        NavigationLink(value: score.route) {
            TBVessel(score: score, size: size, number: number, animated: animated)
        }
        .buttonStyle(LiquidPressStyle())
        .accessibilityLabel("\(score.label), \(score.spoken)")
        .accessibilityHint("Opens the trend and readings")
    }

    private func name(_ score: TBScore, size: CGFloat, color: Color) -> some View {
        Button(action: score.explain) {
            Text(score.label).font(.system(size: size, weight: .semibold)).foregroundStyle(color)
                .frame(minWidth: 60, minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("How \(score.label) is scored")
    }
}

/// A round vessel that fills to its score, with the number over it. The liquid pours in, then stays level as the
/// phone leans and sloshes a little when it stops. It holds still with Reduce Motion or Low Power Mode on.
private struct TBVessel: View {
    let score: TBScore
    let size: CGFloat
    let number: CGFloat
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    @State private var level = 0.0
    @State private var liquid = LiquidSim(target: 0)

    private var moves: Bool { animated && !motion.poseStill(reduceMotion) }

    var body: some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.2))
            Group {
                if moves { moving } else { still }
            }
            .clipShape(Circle())
            Group {
                if score.value != nil {
                    CountUpNumber(value: level * score.top, font: StrandFont.rounded(number, weight: .bold), decimals: score.decimals)
                } else {
                    Text("–").font(StrandFont.rounded(number, weight: .bold))
                }
            }
            .foregroundStyle(StrandPalette.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, size * 0.08)
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
        .onAppear { fill() }
        .onChange(of: score.share) { _, _ in fill() }
        .onChange(of: moves) { _, _ in fill() }
    }

    private var still: some View {
        ZStack {
            TBWave(level: level, flipped: true).fill(score.tint.opacity(0.35))
            TBWave(level: level).fill(score.tint.opacity(0.62))
        }
    }

    private var moving: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
            let now = liquidSeconds(timeline.date)
            Canvas { context, size in
                liquid.step(now: now, tilt: LiquidMotion.shared.lean, target: score.share)
                let swell = 0.028 + 0.1 * min(1, liquid.energy)
                let back = TBLiquid(level: liquid.level, slope: liquid.ab, swell: swell * 1.15, phase: 1.9 - liquid.p1 * 0.7, ripple: liquid.p2 * 0.35)
                let front = TBLiquid(level: liquid.level, slope: liquid.a, swell: swell, phase: liquid.p1 * 0.7, ripple: -liquid.p2 * 0.35)
                context.fill(back.path(in: size), with: .color(score.tint.opacity(0.35)))
                context.fill(front.path(in: size), with: .color(score.tint.opacity(0.62)))
            }
        }
        .onAppear {
            liquid.restartClock()
            LiquidMotion.shared.acquire()
        }
        .onDisappear { LiquidMotion.shared.release() }
    }

    /// Counts the number up once the day's data is in.
    private func fill() {
        if moves {
            withAnimation(.easeOut(duration: 0.9)) { level = score.share }
        } else {
            level = score.share
        }
    }
}

/// One layer of the moving liquid: two waves on a surface that slopes against the phone's lean.
struct TBLiquid {
    /// 0 empty, 1 full.
    var level: Double
    /// The surface's angle to the screen's horizontal, in radians.
    var slope: Double
    /// Wave height, as a share of the radius.
    var swell: Double
    var phase: Double
    var ripple: Double

    /// The surface's height from the top of the vessel at `x`, a share of the radius from its middle (-1...1).
    func surface(at x: Double, radius: Double) -> Double {
        let top = 2 * radius * (1 - min(max(level, 0), 1))
        // Flat when full, so nothing shows over the top.
        guard level < 0.995 else { return top }
        return top + radius * (swell * sin(x * 2.5 + phase) + swell * 0.45 * sin(x * 4.6 + ripple) + tan(slope) * x)
    }

    func path(in size: CGSize) -> Path {
        var p = Path()
        guard level > 0.001, size.width > 0 else { return p }
        let radius = Double(size.width) / 2
        let steps = max(12, Int(size.width / 4))
        p.move(to: CGPoint(x: 0, y: size.height))
        for i in 0...steps {
            let share = Double(i) / Double(steps)
            p.addLine(to: CGPoint(x: share * Double(size.width), y: surface(at: share * 2 - 1, radius: radius)))
        }
        p.addLine(to: CGPoint(x: size.width, y: size.height))
        p.closeSubpath()
        return p
    }
}

/// The liquid held still: a shallow wave across the vessel at `level` (0 empty, 1 full).
private struct TBWave: Shape {
    var level: Double
    var flipped = false
    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard level > 0 else { return p }
        let y = rect.maxY - rect.height * CGFloat(min(level, 1))
        // Flat when full, so nothing shows over the top.
        let lift = level >= 1 ? 0 : rect.height * 0.035 * (flipped ? -1 : 1)
        p.move(to: CGPoint(x: rect.minX, y: y))
        p.addCurve(to: CGPoint(x: rect.maxX, y: y),
                   control1: CGPoint(x: rect.minX + rect.width * 0.35, y: y - lift * 2.4),
                   control2: CGPoint(x: rect.minX + rect.width * 0.65, y: y + lift * 2.4))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// The scale around Charge: ticks over the top, open at the bottom, with the score's share of it lit.
private struct TBDial: View {
    let share: Double
    let tint: Color
    let animated: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = 0.0

    var body: some View {
        ZStack {
            TBTicks(from: 140, to: 400, count: 50, length: 7).stroke(StrandPalette.textPrimary.opacity(0.3), lineWidth: 1.5)
            Circle().inset(by: 4)
                .trim(from: 0, to: 260.0 / 360.0 * lit)
                .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(140))
                .opacity(lit > 0 ? 1 : 0)
        }
        .accessibilityHidden(true)
        .onAppear { turn() }
        .onChange(of: share) { _, _ in turn() }
        .onChange(of: animated) { _, _ in turn() }
    }

    private func turn() {
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.9)) { lit = share }
        } else {
            lit = share
        }
    }
}

/// Tick marks on a circle, from one angle to another (degrees clockwise from the right), every fifth longer.
struct TBTicks: Shape {
    let from: Double
    let to: Double
    let count: Int
    let length: CGFloat

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let outer = min(rect.width, rect.height) / 2
        for i in 0...max(count, 1) {
            let a = (from + (to - from) * Double(i) / Double(max(count, 1))) * .pi / 180
            let inner = outer - (i % 5 == 0 ? length : length * 0.55)
            let x = CGFloat(cos(a)), y = CGFloat(sin(a))
            p.move(to: CGPoint(x: rect.midX + inner * x, y: rect.midY + inner * y))
            p.addLine(to: CGPoint(x: rect.midX + outer * x, y: rect.midY + outer * y))
        }
        return p
    }
}

extension String {
    /// Nil when there is nothing in it.
    var nonEmpty: String? { isEmpty ? nil : self }
}

// MARK: - Today's own cards

/// Start, on Today's advice card: today's workout, as the Toolbox tab's hold menu offers it. Nothing on a day
/// set to Rest, on a holiday with no workout begun, or once the workout is done.
struct TBTodayStartButton: View {
    @State private var gym = TBGymStore.shared

    var body: some View {
        let resting = TBDayTypeStore.shared.assignments[TBDay.todayKey()] == .rest
        let logs = gym.workout(Date())
        let waiting = !logs.isEmpty || !TBDayTypeStore.shared.isHoliday(TBDay.todayKey())
        if !resting, waiting, !logs.contains(where: \.hasData) {
            Button(TBToolboxRouter.workoutTitle) { TBToolboxRouter.shared.startWorkout() }
                .buttonStyle(TBHubButtonStyle(prominent: true))
        }
    }
}

/// What Today's advice card says on a holiday, in place of how hard to train.
enum TBTodayHoliday {
    static let headline = "You're on holiday"

    @MainActor static var isToday: Bool { TBDayTypeStore.shared.isHoliday(TBDay.todayKey()) }

    /// "Nothing to train today. Charge is up 9 since yesterday and you slept 7 h 40 min." `instead` replaces the
    /// numbers when there is something the body needs said.
    static func line(charge: Double?, yesterday: Double?, sleptMinutes: Double?, instead: String? = nil) -> String {
        let start = "Nothing to train today."
        if let instead { return start + " " + instead }
        var facts: [String] = []
        if let charge {
            let now = Int(charge.rounded())
            let change = yesterday.map { now - Int($0.rounded()) }
            switch change {
            case .some(let c) where c != 0: facts.append("Charge is \(c > 0 ? "up" : "down") \(abs(c)) since yesterday")
            case .some: facts.append("Charge is the same as yesterday")
            case .none: facts.append("Charge is \(now)")
            }
        }
        if let sleptMinutes, sleptMinutes >= 1 {
            let m = Int(sleptMinutes.rounded())
            let time = [m >= 60 ? "\(m / 60) h" : nil, m % 60 > 0 ? "\(m % 60) min" : nil].compactMap { $0 }.joined(separator: " ")
            facts.append(facts.isEmpty ? "You slept \(time)" : "you slept \(time)")
        }
        return facts.isEmpty ? start : start + " " + facts.joined(separator: " and ") + "."
    }
}

/// Calories on Today, as a number card: what is left to eat, against the day's target. Opens Calories.
struct TBTodayCaloriesCard: View {
    @ObservedObject var repo: Repository
    @ObservedObject var profile: ProfileStore
    var surfaceOpacity: Double = 1
    @State private var food = TBCalorieStore.shared
    @State private var bodyStore = TBBodyStore.shared

    var body: some View {
        let data = TBEnergyData(repo: repo, profile: profile, food: food, bodyStore: bodyStore)
        let t = data.today()
        let burn = data.targetBurn(t, calibration: data.calibration())
        let planned = TBDayPlanner(data: data).day(t.day)
        let deficit = planned?.displayDeficit(burn: burn) ?? TBEnergyTarget.deficit
        let eaten = t.inKcal ?? 0
        let protein = food.entries(TBDay.todayDate(repo)).reduce(0) { $0 + ($1.protein ?? 0) }
        let words = TBTodayCalories(eaten: eaten, target: t.projectedOutKcal > 0 ? burn - deficit : nil,
                                    fasting: planned?.isFast == true)
        let fasted = planned?.isFast == true ? TBFasting.hours().map { "\(Int($0)) h since you last ate" } : nil
        Button { TBToolboxRouter.shared.open(.food) } label: {
            TBNumberCard(title: "Calories", icon: words.icon, word: words.word, value: words.value,
                         note: fasted, surfaceOpacity: surfaceOpacity) {
                TBBar(segments: [(words.share, words.over ? StrandPalette.statusCritical : Color.tbGold)], height: 7)
                    .frame(width: 88)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(LiquidPressStyle())
        // The Calories widget shows the same figures: keep it on them.
        .task(id: "\(t.day)|\(Int(eaten))|\(Int(t.outKcal))|\(Int(burn - deficit))|\(Int(protein))|\(repo.days.count)|\(planned?.type.rawValue ?? "")") {
            await TBAppleCalories.shared.refresh(repo)
            TBCaloriesWidgetPublisher.publish(data)
        }
    }
}

/// The words on Today's Calories card, from plain numbers.
struct TBTodayCalories: Equatable {
    let word: String
    let icon: String
    let value: String
    /// How much of the target is eaten, for the bar.
    let share: Double
    let over: Bool

    /// `target` nil when NOOP has no burn to work one out from.
    init(eaten: Double, target: Double?, fasting: Bool) {
        guard let target, target > 0, !fasting else {
            word = fasting ? "Fast day" : "So far"
            icon = fasting ? "moon.circle.fill" : "circle.fill"
            value = "\(tbFmt0(eaten)) kcal eaten"
            share = 0
            over = false
            return
        }
        let left = target - eaten
        over = left < -0.5
        word = over ? "Over" : "On track"
        icon = over ? "exclamationmark.circle.fill" : "checkmark.circle.fill"
        value = over ? "\(tbFmt0(-left)) kcal over" : "\(tbFmt0(left)) kcal left"
        share = min(max(eaten / target, 0), 1)
    }
}
