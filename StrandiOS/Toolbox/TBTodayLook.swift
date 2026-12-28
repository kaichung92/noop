import SwiftUI
import StrandDesign

// The pieces of the new look that Today, Body and Coach share: a score, and the quiet card that says one
// number (its name, which way it is going, its value, and a small line).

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

/// One of Today's three scores, as its ring draws it.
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

// MARK: - The advice card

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
