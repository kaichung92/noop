import SwiftUI
import StrandDesign

/// A calendar heatmap: one column per week (Monday at the top), one square per day, ending with this
/// week. `color` shades a day (nil = nothing logged, drawn as an empty square). Tapping a day calls
/// `onTap`; days after today can't be tapped. Shared by the Workouts and Calories history.
struct TBDayHeatmap: View {
    var weeks = 26
    /// The day key (yyyy-MM-dd) of today, outlined in the accent.
    let today: String
    /// The day picked, outlined in the text colour.
    var selected: String?
    let color: (String) -> Color?
    let onTap: (String, Date) -> Void

    // Sizes in cells, so the whole map keeps its shape at any width.
    private let gapUnits: CGFloat = 0.2
    private let labelUnits: CGFloat = 1.4
    private let monthUnits: CGFloat = 1.7

    private var widthUnits: CGFloat { labelUnits + gapUnits + CGFloat(weeks) + CGFloat(weeks - 1) * gapUnits }
    private var heightUnits: CGFloat { monthUnits + gapUnits + 7 + 6 * gapUnits }

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        c.locale = .current
        return c
    }

    /// Every day shown, week by week (Monday first), oldest week first.
    private var grid: [[Date]] {
        let cal = Self.calendar
        let todayDate = TBGymStore.dayFormat.date(from: today) ?? Date()
        guard let thisWeek = cal.dateInterval(of: .weekOfYear, for: todayDate)?.start,
              let first = cal.date(byAdding: .weekOfYear, value: -(weeks - 1), to: thisWeek) else { return [] }
        return (0..<weeks).map { w in
            (0..<7).compactMap { d in cal.date(byAdding: .day, value: w * 7 + d, to: first) }
        }
    }

    var body: some View {
        let grid = self.grid
        GeometryReader { geo in
            let cell = geo.size.width / widthUnits
            let gap = cell * gapUnits
            let labelW = cell * labelUnits
            VStack(alignment: .leading, spacing: gap) {
                // Each month's name over its first full week.
                ZStack(alignment: .topLeading) {
                    ForEach(Array(grid.enumerated()), id: \.offset) { w, week in
                        if let first = week.first, Self.calendar.component(.day, from: first) <= 7 {
                            Text(first.formatted(.dateTime.month(.abbreviated)))
                                .font(.caption2).foregroundColor(.tbMuted).fixedSize()
                                .offset(x: labelW + gap + CGFloat(w) * (cell + gap))
                        }
                    }
                }
                .frame(width: geo.size.width, height: cell * monthUnits, alignment: .topLeading)

                HStack(alignment: .top, spacing: gap) {
                    VStack(spacing: gap) {
                        ForEach(0..<7, id: \.self) { d in
                            Text(["M", "", "W", "", "F", "", ""][d])
                                .font(.system(size: min(10, cell * 0.9))).foregroundColor(.tbMuted)
                                .frame(width: labelW, height: cell)
                        }
                    }
                    ForEach(Array(grid.enumerated()), id: \.offset) { _, week in
                        VStack(spacing: gap) {
                            ForEach(week, id: \.self) { d in square(d, cell: cell) }
                        }
                    }
                }
            }
        }
        .aspectRatio(widthUnits / heightUnits, contentMode: .fit)
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func square(_ d: Date, cell: CGFloat) -> some View {
        let k = TBGymStore.dayFormat.string(from: d)
        let future = k > today
        let shape = RoundedRectangle(cornerRadius: max(2, cell * 0.22), style: .continuous)
        return shape
            .fill(future ? Color.clear : (color(k) ?? Color.tbTrack))
            .overlay {
                if k == selected {
                    shape.strokeBorder(Color.tbText, lineWidth: 1.5)
                } else if k == today {
                    shape.strokeBorder(Color.tbGold, lineWidth: 1.2)
                }
            }
            .frame(width: cell, height: cell)
            .contentShape(Rectangle())
            .onTapGesture { if !future { onTap(k, d) } }
            .accessibilityElement()
            .accessibilityLabel(d.formatted(.dateTime.weekday(.wide).day().month(.wide)))
            .accessibilityAddTraits(future ? [] : .isButton)
    }
}

/// A legend chip: a small square and its label.
struct TBHeatLegend: View {
    let color: Color
    let label: String

    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
            Text(label).font(.caption2).foregroundColor(.tbMuted)
        }
    }
}
