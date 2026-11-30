import WidgetKit
import SwiftUI
import StrandDesign

/// Toolbox (fork): calories in / out, protein and what is left to eat, from the snapshot the app writes
/// (`CaloriesWidgetData`). Tap opens the Calories screen; the medium size has Snap / Add / Quick buttons.
struct CaloriesEntry: TimelineEntry {
    let date: Date
    let data: CaloriesWidgetData?
    /// The snapshot is from an earlier day than now: show zeros eaten and ask to open NOOP.
    let stale: Bool
}

struct CaloriesProvider: TimelineProvider {
    func placeholder(in context: Context) -> CaloriesEntry {
        CaloriesEntry(date: Date(), data: .placeholder, stale: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (CaloriesEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<CaloriesEntry>) -> Void) {
        // The app reloads this widget whenever its figures change; the 30-minute refresh only catches
        // the day rolling over while NOOP is closed.
        let now = Date()
        let next = now.addingTimeInterval(30 * 60)
        completion(Timeline(entries: [entry(at: now)], policy: .after(next)))
    }

    private func entry(at now: Date) -> CaloriesEntry {
        let data = CaloriesWidgetData.load()
        let stale = data.map { $0.day < CaloriesWidgetData.logicalDayKey(now) } ?? false
        return CaloriesEntry(date: now, data: data, stale: stale)
    }
}

struct CaloriesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CaloriesEntry

    private var d: CaloriesWidgetData? { entry.stale ? nil : entry.data }

    var body: some View {
        switch family {
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .systemMedium: medium
        default: small
        }
    }

    // ── Numbers ──

    private func kcal(_ v: Double) -> String {
        v.rounded().formatted(.number.grouping(.automatic).precision(.fractionLength(0)))
    }

    private var left: Double? { d.flatMap { $0.targetKcal > 0 ? $0.leftKcal : nil } }
    private var leftTitle: String { (left ?? 0) >= 0 ? "Left to eat" : "Over by" }
    private var leftText: String { left.map { kcal(abs($0)) } ?? "—" }
    private var leftColor: Color { (left ?? 0) >= 0 ? StrandPalette.textPrimary : StrandPalette.statusCritical }

    private var proteinFrac: Double {
        guard let d, d.proteinGoalG > 0 else { return 0 }
        return min(d.proteinG / d.proteinGoalG, 1)
    }

    private var footnote: String {
        if entry.data == nil { return "Open NOOP to start" }
        if entry.stale { return "Open NOOP for today" }
        return "Updated \(entry.data!.updated.formatted(date: .omitted, time: .shortened))"
    }

    // ── Home Screen ──

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            VStack(alignment: .leading, spacing: 0) {
                Text(leftTitle).font(.system(size: 11)).foregroundStyle(StrandPalette.textSecondary)
                Text(leftText).font(.system(size: 28, weight: .bold)).monospacedDigit()
                    .foregroundStyle(leftColor).minimumScaleFactor(0.6).lineLimit(1)
            }
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                stat("In", d.map { kcal($0.inKcal) } ?? "0", StrandPalette.accent)
                stat("Out", d.map { kcal($0.outKcal) } ?? "—", StrandPalette.textTertiary)
            }
            proteinBar
        }
        .widgetURL(CaloriesWidgetData.Link.open)
    }

    private var medium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                header
                VStack(alignment: .leading, spacing: 0) {
                    Text(leftTitle).font(.system(size: 11)).foregroundStyle(StrandPalette.textSecondary)
                    Text(leftText).font(.system(size: 30, weight: .bold)).monospacedDigit()
                        .foregroundStyle(leftColor).minimumScaleFactor(0.6).lineLimit(1)
                }
                Spacer(minLength: 0)
                HStack(spacing: 12) {
                    stat("In", d.map { kcal($0.inKcal) } ?? "0", StrandPalette.accent)
                    stat("Out", d.map { kcal($0.outKcal) } ?? "—", StrandPalette.textTertiary)
                    stat("Carbs", d.map { "\(kcal($0.carbsG))g" } ?? "—", StrandPalette.gold)
                    stat("Fat", d.map { "\(kcal($0.fatG))g" } ?? "—", StrandPalette.statusWarning)
                }
                proteinBar
            }
            VStack(spacing: 6) {
                button("Snap", "camera.fill", CaloriesWidgetData.Link.snap)
                button("Add", "magnifyingglass", CaloriesWidgetData.Link.add)
                button("Quick", "bolt.fill", CaloriesWidgetData.Link.quick)
            }
            .frame(width: 74)
        }
        .widgetURL(CaloriesWidgetData.Link.open)
    }

    private var header: some View {
        HStack(spacing: 5) {
            Image(systemName: "fork.knife").font(.system(size: 11, weight: .bold))
                .foregroundStyle(StrandPalette.accent)
            Text("Calories").font(.system(size: 12, weight: .bold)).foregroundStyle(StrandPalette.textSecondary)
            Spacer(minLength: 0)
            Text(footnote).font(.system(size: 9)).foregroundStyle(StrandPalette.textTertiary).lineLimit(1)
        }
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 3) {
                Circle().fill(color).frame(width: 5, height: 5)
                Text(label).font(.system(size: 10)).foregroundStyle(StrandPalette.textSecondary)
            }
            Text(value).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                .foregroundStyle(StrandPalette.textPrimary).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private var proteinBar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Protein").font(.system(size: 10)).foregroundStyle(StrandPalette.textSecondary)
                Spacer(minLength: 0)
                Text(d.map { "\(kcal($0.proteinG)) / \(kcal($0.proteinGoalG)) g" } ?? "0 g")
                    .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(StrandPalette.statusPositive)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(StrandPalette.surfaceInset)
                    Capsule().fill(StrandPalette.statusPositive).frame(width: geo.size.width * proteinFrac)
                }
            }
            .frame(height: 5)
        }
    }

    private func button(_ title: String, _ icon: String, _ url: URL) -> some View {
        Link(destination: url) {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(StrandPalette.surfaceBase)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12).fill(StrandPalette.accent))
        }
    }

    // ── Lock Screen ──

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: "fork.knife").font(.system(size: 10, weight: .bold))
                Text("\(leftText) \((left ?? 0) >= 0 ? "left" : "over")").font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
            }
            Text("In \(d.map { kcal($0.inKcal) } ?? "0") · Out \(d.map { kcal($0.outKcal) } ?? "—")")
                .font(.system(size: 11)).monospacedDigit()
            Text("Protein \(d.map { "\(kcal($0.proteinG))/\(kcal($0.proteinGoalG))g" } ?? "0g")")
                .font(.system(size: 11)).monospacedDigit()
        }
        .widgetURL(CaloriesWidgetData.Link.open)
    }

    private var inline: some View {
        Text("\(leftText) kcal \((left ?? 0) >= 0 ? "left" : "over") · P \(d.map { kcal($0.proteinG) } ?? "0")g")
    }
}

struct CaloriesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CaloriesWidgetData.kind, provider: CaloriesProvider()) { entry in
            CaloriesWidgetView(entry: entry)
                .containerBackground(StrandPalette.surfaceBase, for: .widget)
        }
        .configurationDisplayName("Calories")
        .description("Calories in and out, protein, and what's left to eat. The medium size has quick buttons to add food.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
    }
}
