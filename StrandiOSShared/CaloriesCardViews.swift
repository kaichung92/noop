import SwiftUI
import StrandDesign

/// Toolbox (fork): the calories card drawn on the Today strip and in the medium Calories widget, so both
/// show the same numbers the same way. A ¾ protein ring (0 → goal) beside a calorie balance bar centred on
/// zero: deficit grows left in green, surplus right in red, with a tick at the target.
struct CaloriesBalance: Equatable {
    var inKcal: Double
    /// NOOP's calories figure so far; nil when NOOP has none.
    var outKcal: Double?
    /// The burn the day's target is built on (NOOP's day figure or usual burn, trend-adjusted); nil = unknown.
    var burnKcal: Double?
    /// Target deficit, kcal/day (negative = surplus target).
    var deficit: Double
    var proteinG: Double
    var proteinGoalG: Double
    /// The day type's letter (T, R, L, C, F, H) and colour, shown as a badge; nil when day types are off
    /// (and in the widget).
    var dayLetter: String? = nil
    var dayTint: Color? = nil
    /// Hours since food was last logged, on a Fast day.
    var fastingHours: Double? = nil

    /// In minus NOOP's out so far, exactly the two numbers the card shows. Negative = deficit.
    var net: Double? { outKcal.map { inKcal - $0 } }
    /// Where the day lands by bedtime if nothing more is eaten: in minus the day's whole burn (so far plus
    /// what is still to come). Negative = deficit. Nil when the burn is unknown.
    var landing: Double? { burnKcal.map { inKcal - $0 } }
    /// The landing is at or under the day's target.
    var onTarget: Bool? { landing.map { $0 <= -deficit + 0.5 } }
    /// Calories left before the target (negative = over).
    var left: Double? { burnKcal.map { $0 - deficit - inKcal } }
    var proteinFraction: Double { proteinGoalG > 0 ? min(max(proteinG / proteinGoalG, 0), 1) : 0 }
}

func caloriesFmt(_ v: Double) -> String {
    v.rounded().formatted(.number.grouping(.automatic).precision(.fractionLength(0)))
}

private func caloriesSigned(_ v: Double) -> String {
    let r = v.rounded()
    return r == 0 ? "0" : (r > 0 ? "+" : "−") + caloriesFmt(abs(r))
}

/// ¾ ring, open at the bottom, like NOOP's Charge / Effort / Rest rings.
struct ProteinRing: View {
    let grams: Double
    let goal: Double
    var size: CGFloat = 96
    var lineWidth: CGFloat = 9

    private var fraction: Double { goal > 0 ? min(max(grams / goal, 0), 1) : 0 }

    var body: some View {
        ZStack {
            Circle().trim(from: 0, to: 0.75)
                .stroke(StrandPalette.surfaceInset, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: 0.75 * fraction)
                .stroke(StrandPalette.statusPositive, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(135))
            VStack(spacing: 0) {
                Text("\(caloriesFmt(grams))g")
                    .font(.system(size: size * 0.2, weight: .bold)).monospacedDigit()
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("protein").font(.system(size: size * 0.11)).foregroundStyle(StrandPalette.textSecondary)
            }
        }
        .padding(lineWidth / 2)
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Protein \(caloriesFmt(grams)) of \(caloriesFmt(goal)) grams")
    }
}

/// Calorie balance centred on zero: the track is tinted light green on the deficit side (left) and light
/// orange on the surplus side (right), so zero is where the tints meet. The solid fill is the balance so
/// far, green in deficit and orange in surplus; the white tick is the day's target; the arrow under the
/// bar is where the day lands by bedtime, green at or under the target, orange over it. The arrow sits
/// below the bar so it stays visible when it lands on the target tick. The scale widens to fit whatever
/// the day reaches, so there is no cap.
struct CaloriesBalanceBar: View {
    let net: Double?
    /// Target net (−deficit).
    let target: Double
    /// Where the day lands by bedtime (net, negative = deficit); nil for a day that is over or not begun.
    var landing: Double? = nil
    var height: CGFloat = 6

    private var arrowSize: CGFloat { height + 2 }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let range = max(1_000, abs(net ?? 0) + 150, abs(target) + 150, abs(landing ?? 0) + 150)
            let x: (Double) -> CGFloat = { CGFloat((min(max($0, -range), range) + range) / (2 * range)) * w }
            VStack(alignment: .leading, spacing: 1) {
                ZStack(alignment: .leading) {
                    // Tinted halves and the fill, clipped to the rounded bar.
                    ZStack(alignment: .leading) {
                        HStack(spacing: 0) {
                            Rectangle().fill(StrandPalette.statusPositive.opacity(0.22)).frame(width: x(0))
                            Rectangle().fill(StrandPalette.statusCritical.opacity(0.22))
                        }
                        if let net {
                            let a = x(min(net, 0)), b = x(max(net, 0))
                            Rectangle()
                                .fill(net <= 0 ? StrandPalette.statusPositive : StrandPalette.statusCritical)
                                .frame(width: max(b - a, 0))
                                .offset(x: a)
                        }
                    }
                    .frame(height: height)
                    .clipShape(Capsule())
                    // The target tick stands a little proud of the bar.
                    Capsule().fill(StrandPalette.textPrimary)
                        .frame(width: 2, height: height + 6).offset(x: x(target) - 1)
                }
                .frame(height: height + 6)
                if let landing {
                    CaloriesLandingArrow()
                        .fill(landing <= target + 0.5 ? StrandPalette.statusPositive : StrandPalette.statusCritical)
                        .frame(width: arrowSize * 1.3, height: arrowSize)
                        .offset(x: x(landing) - arrowSize * 0.65)
                }
            }
        }
        .frame(height: height + 6 + (landing == nil ? 0 : arrowSize + 1))
        .accessibilityHidden(true)
    }
}

/// A small upward arrowhead: the landing marker under the balance bar.
struct CaloriesLandingArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

/// Ring on the left, balance on the right.
struct CaloriesCardContent: View {
    let balance: CaloriesBalance
    var ringSize: CGFloat = 96
    var compact = false

    var body: some View {
        HStack(alignment: .center, spacing: compact ? 12 : 14) {
            ProteinRing(grams: balance.proteinG, goal: balance.proteinGoalG, size: ringSize,
                        lineWidth: compact ? 8 : 9)
            VStack(alignment: .leading, spacing: compact ? 5 : 6) {
                HStack(spacing: 5) {
                    Image(systemName: "scalemass").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StrandPalette.metricAmber)
                    Text(balance.landing == nil ? "BALANCE" : "BY BEDTIME").font(.system(size: 10.5, weight: .medium)).tracking(1.1)
                        .foregroundStyle(StrandPalette.textSecondary)
                    if let letter = balance.dayLetter {
                        Spacer(minLength: 4)
                        Text(letter)
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(StrandPalette.surfaceBase)
                            .frame(width: 16, height: 16)
                            .background(Circle().fill(balance.dayTint ?? StrandPalette.accent))
                    }
                }
                // Where the day lands by bedtime, coloured by the target; the balance so far when the burn is unknown.
                Text((balance.landing ?? balance.net).map { "\(caloriesSigned($0)) kcal" } ?? "—")
                    .font(.system(size: compact ? 22 : 24, weight: .bold)).monospacedDigit()
                    .foregroundStyle(headlineColor)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Text(detailText)
                    .font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.75)
                CaloriesBalanceBar(net: balance.net, target: -balance.deficit, landing: balance.landing,
                                   height: compact ? 5 : 6)
                    .padding(.top, 3)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var headlineColor: Color {
        if let on = balance.onTarget { return on ? StrandPalette.statusPositive : StrandPalette.statusCritical }
        return balance.net.map { $0 <= 0 ? StrandPalette.statusPositive : StrandPalette.statusCritical }
            ?? StrandPalette.textSecondary
    }

    /// "1,475 in · 2,093 out": the two numbers the balance is made of, and the balance so far when the
    /// headline is the bedtime landing.
    private var detailText: String {
        if let h = balance.fastingHours {
            return "Fasted \(h >= 48 ? "\(Int(h / 24)) d \(Int(h.truncatingRemainder(dividingBy: 24))) h" : "\(Int(h)) h") · "
                + "\(caloriesFmt(balance.inKcal)) in"
        }
        let base = "\(caloriesFmt(balance.inKcal)) in · \(balance.outKcal.map(caloriesFmt) ?? "—") out"
        guard balance.landing != nil, let net = balance.net else { return base }
        return base + " · \(caloriesSigned(net)) so far"
    }
}

/// Half-circle gauge for protein on the Calories screen: fills from 0 to the goal.
struct ProteinHalfGauge: View {
    let grams: Double
    let goal: Double
    var width: CGFloat = 120
    var lineWidth: CGFloat = 10

    private var fraction: Double { goal > 0 ? min(max(grams / goal, 0), 1) : 0 }

    var body: some View {
        let r = (width - lineWidth) / 2
        ZStack(alignment: .bottom) {
            Circle().trim(from: 0.5, to: 1)
                .stroke(StrandPalette.surfaceInset, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .frame(width: r * 2, height: r * 2)
                .offset(y: r - lineWidth / 2)
            Circle().trim(from: 0.5, to: 0.5 + 0.5 * fraction)
                .stroke(StrandPalette.statusPositive, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .frame(width: r * 2, height: r * 2)
                .offset(y: r - lineWidth / 2)
            VStack(spacing: 0) {
                Text("\(caloriesFmt(grams))g")
                    .font(.system(size: width * 0.17, weight: .bold)).monospacedDigit()
                    .foregroundStyle(StrandPalette.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text("protein · of \(caloriesFmt(goal))")
                    .font(.system(size: width * 0.09)).foregroundStyle(StrandPalette.textSecondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(width: width, height: r + lineWidth, alignment: .bottom)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Protein \(caloriesFmt(grams)) of \(caloriesFmt(goal)) grams")
    }
}
