import SwiftUI
import Charts
import StrandDesign

/// Progress for one exercise at a time: the best set and how far it has come, what to aim for next time,
/// a chart (estimated max, top weight or volume), and recent sessions with what changed each time.
/// Cardio shows minutes or distance instead.
struct TBGymProgressView: View {
    @Environment(TBGymStore.self) private var gym
    let initial: String
    @State private var selected: String?
    @State private var metric: Metric = .max
    @State private var cardioMetric: CardioMetric = .minutes
    @State private var pickedDate: Date?

    enum Metric: String, CaseIterable { case max = "Est. max", top = "Top weight", volume = "Volume" }
    enum CardioMetric: String, CaseIterable { case minutes = "Minutes", distance = "Distance" }

    private var names: [String] {
        var out: [String] = []
        for n in [initial] + gym.trainedExercises where !n.isEmpty && !out.contains(n) { out.append(n) }
        return out
    }

    private var current: String? { selected.flatMap { names.contains($0) ? $0 : nil } ?? names.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let current {
                    chips(current)
                    if gym.exercise(current).isCardio { cardio(current) } else { weights(current) }
                } else {
                    Text("Log a workout and your progress shows up here.")
                        .font(.subheadline).foregroundColor(.tbMuted)
                        .frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(16)
        }
        .background(TBPageBackground())
        .navigationTitle("Progress")
        .onChange(of: current) { _, _ in pickedDate = nil }
    }

    private func chips(_ current: String) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(names, id: \.self) { n in
                        Button(n) { selected = n }
                            .buttonStyle(TBPillButtonStyle(prominent: n == current, compact: true))
                            .id(n)
                    }
                }
            }
            .onAppear { proxy.scrollTo(current, anchor: .center) }
        }
    }

    // MARK: Weights

    @ViewBuilder
    private func weights(_ name: String) -> some View {
        let def = gym.exercise(name)
        let sessions = gym.history(name)
        if let first = sessions.first, let last = sessions.last,
           let bestSet = sessions.flatMap(\.sets).max(by: { $0.e1rm < $1.e1rm }) {
            let gain = (sessions.map(\.bestE1rm).max() ?? 0) - first.bestE1rm
            let next = TBGymStore.nextSet(def, last: last)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        tbCaps("Best set")
                        Text("\(TBGymStore.kg(bestSet.weight)) × \(bestSet.reps)")
                            .font(.system(size: 26, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
                        Text("≈ \(Int(bestSet.e1rm.rounded())) kg for 1 rep").font(.caption).monospacedDigit().foregroundColor(.tbMuted)
                    }
                    Spacer()
                    if sessions.count > 1 {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(gain >= 0.5 ? "▲ \(Int(gain.rounded())) kg" : "No change")
                                .font(.system(size: 15, weight: .semibold)).monospacedDigit()
                                .foregroundColor(gain >= 0.5 ? .tbProteinC : .tbMuted)
                            Text("since \(shortDate(first.date))").font(.caption).foregroundColor(.tbMuted)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    tbCaps("Next time")
                    Text(next.map { "\(TBGymStore.kg($0.weight)) × " + ($0.reps < def.repHigh ? "\($0.reps)–\(def.repHigh)" : "\($0.reps)") }
                         ?? "\(def.repLow)–\(def.repHigh) reps")
                        .font(.system(size: 17, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
                    Text(TBGymStore.suggestion(def, last: last)).font(.caption).foregroundColor(.tbText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.tbTrack))
                .padding(.top, 14)

                Picker("Chart", selection: $metric) {
                    ForEach(Metric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.top, 16)

                let shown = Array(sessions.suffix(20))
                if shown.count >= 2 {
                    Chart(shown, id: \.date) { s in
                        LineMark(x: .value("Date", date(s.date)), y: .value(metric.rawValue, value(s)))
                            .foregroundStyle(Color.tbGold)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Date", date(s.date)), y: .value(metric.rawValue, value(s)))
                            .foregroundStyle(Color.tbGold)
                            .symbolSize(picked(shown)?.date == s.date ? 90 : 24)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartXSelection(value: $pickedDate)
                    .frame(height: 170)
                    .padding(.top, 12)
                }
                if let s = picked(shown) ?? shown.last {
                    Text(describe(s)).font(.caption).monospacedDigit().foregroundColor(.tbMuted).padding(.top, 6)
                }
            }
            .padding(16)
            .background(NoopPanelSurface(cornerRadius: 22))

            recent(sessions)
        } else {
            Text("No sets logged for \(name) yet.").font(.subheadline).foregroundColor(.tbMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(NoopPanelSurface(cornerRadius: 22))
        }
    }

    private func recent(_ sessions: [TBSession]) -> some View {
        let recent = Array(sessions.suffix(6))
        let offset = sessions.count - recent.count
        return VStack(alignment: .leading, spacing: 0) {
            tbCaps("Recent sessions").padding(.bottom, 4)
            ForEach(Array(recent.enumerated().reversed()), id: \.element.date) { i, s in
                let prev = sessions.indices.contains(offset + i - 1) ? sessions[offset + i - 1] : nil
                HStack(spacing: 10) {
                    Text(shortDate(s.date)).font(.caption).foregroundColor(.tbMuted).frame(width: 50, alignment: .leading)
                    Text(TBGymStore.setsText(s.sets)).font(.subheadline).monospacedDigit().foregroundColor(.tbText).lineLimit(1)
                    Spacer(minLength: 6)
                    if let c = change(prev, s) {
                        Text(c.text).font(.caption.weight(c.up ? .semibold : .regular)).monospacedDigit()
                            .foregroundColor(c.up ? .tbProteinC : .tbMuted)
                    }
                }
                .padding(.vertical, 7)
                if i > 0 { Divider().overlay(Color.tbStroke) }
            }
            if let first = sessions.first {
                Text("\(sessions.count) session\(sessions.count == 1 ? "" : "s") since \(longDate(first.date))")
                    .font(.caption2).foregroundColor(.tbMuted).padding(.top, 6)
            }
        }
        .padding(16)
        .background(NoopPanelSurface(cornerRadius: 22))
    }

    /// "+2.5 kg" or "+2 reps" (up) against the previous session, "same" or a drop otherwise.
    private func change(_ prev: TBSession?, _ s: TBSession) -> (text: String, up: Bool)? {
        guard let p = prev?.topSet, let t = s.topSet, let prev else { return nil }
        if t.weight > p.weight { return ("+\(TBGymStore.kg(t.weight - p.weight))", true) }
        if t.weight < p.weight { return ("−\(TBGymStore.kg(p.weight - t.weight))", false) }
        let d = s.sets.filter { $0.weight == t.weight }.reduce(0) { $0 + $1.reps }
            - prev.sets.filter { $0.weight == p.weight }.reduce(0) { $0 + $1.reps }
        if d > 0 { return ("+\(d) rep\(d == 1 ? "" : "s")", true) }
        if d < 0 { return ("−\(-d) rep\(d == -1 ? "" : "s")", false) }
        return ("same", false)
    }

    private func value(_ s: TBSession) -> Double {
        switch metric {
        case .max: return s.bestE1rm
        case .top: return s.topSet?.weight ?? 0
        case .volume: return s.volume
        }
    }

    private func describe(_ s: TBSession) -> String {
        let what: String
        switch metric {
        case .max: what = "≈ \(Int(s.bestE1rm.rounded())) kg max"
        case .top: what = "top \(TBGymStore.kg(s.topSet?.weight ?? 0))"
        case .volume: what = "\(TBGymStore.volumeText(s.volume)) lifted"
        }
        return "\(fullDate(s.date)) · \(TBGymStore.setsText(s.sets)) · \(what)"
    }

    /// The session nearest the spot picked on the chart.
    private func picked(_ shown: [TBSession]) -> TBSession? {
        guard let pickedDate else { return nil }
        return shown.min { abs(date($0.date).timeIntervalSince(pickedDate)) < abs(date($1.date).timeIntervalSince(pickedDate)) }
    }

    // MARK: Cardio

    @ViewBuilder
    private func cardio(_ name: String) -> some View {
        let hist = gym.cardioHistory(name)
        if let lastEntry = hist.last {
            let lastDate = lastEntry.0, lastBouts = lastEntry.1
            let all = hist.flatMap(\.1)
            let km = all.compactMap { $0.values[.km] }
            let useKm = cardioMetric == .distance && !km.isEmpty
            VStack(alignment: .leading, spacing: 0) {
                tbCaps("Last session · \(shortDate(lastDate))")
                Text(TBGymStore.cardioText(lastBouts)).font(.system(size: 18, weight: .bold)).monospacedDigit()
                    .foregroundColor(.tbGold).padding(.top, 2)
                HStack(alignment: .top) {
                    TBStat(label: "Sessions", value: "\(hist.count)", size: 18)
                    TBStat(label: "Total time", value: TBGymStore.minutesText(all.reduce(0) { $0 + $1.minutes }), size: 18)
                    if !km.isEmpty { TBStat(label: "Distance", value: TBGymStore.fieldText(.km, km.reduce(0, +)), size: 18) }
                }
                .padding(.top, 12)
                if !km.isEmpty {
                    Picker("Chart", selection: $cardioMetric) {
                        ForEach(CardioMetric.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.top, 16)
                }
                let shown = Array(hist.suffix(20))
                if shown.count >= 2 {
                    Chart(Array(shown.enumerated()), id: \.offset) { _, e in
                        let v = useKm ? e.1.compactMap { $0.values[.km] }.reduce(0, +) : e.1.reduce(0) { $0 + $1.minutes }
                        LineMark(x: .value("Date", date(e.0)), y: .value(useKm ? "km" : "min", v))
                            .foregroundStyle(Color.tbGold)
                            .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                        PointMark(x: .value("Date", date(e.0)), y: .value(useKm ? "km" : "min", v))
                            .foregroundStyle(Color.tbGold).symbolSize(24)
                    }
                    .frame(height: 170)
                    .padding(.top, 12)
                }
            }
            .padding(16)
            .background(NoopPanelSurface(cornerRadius: 22))

            VStack(alignment: .leading, spacing: 0) {
                tbCaps("Recent sessions").padding(.bottom, 4)
                let recent = Array(hist.suffix(6))
                let offset = hist.count - recent.count
                ForEach(Array(recent.enumerated().reversed()), id: \.offset) { i, e in
                    let prev = hist.indices.contains(offset + i - 1) ? hist[offset + i - 1].1 : nil
                    let d = prev.map { e.1.reduce(0) { $0 + $1.minutes } - $0.reduce(0) { $0 + $1.minutes } }
                    HStack(spacing: 10) {
                        Text(shortDate(e.0)).font(.caption).foregroundColor(.tbMuted).frame(width: 50, alignment: .leading)
                        Text(TBGymStore.cardioText(e.1)).font(.subheadline).monospacedDigit().lineLimit(1)
                        Spacer(minLength: 6)
                        if let d, abs(d) >= 1 {
                            Text("\(d > 0 ? "+" : "−")\(Int(abs(d).rounded())) min").font(.caption.weight(d > 0 ? .semibold : .regular))
                                .monospacedDigit().foregroundColor(d > 0 ? .tbProteinC : .tbMuted)
                        }
                    }
                    .padding(.vertical, 7)
                    if i > 0 { Divider().overlay(Color.tbStroke) }
                }
            }
            .padding(16)
            .background(NoopPanelSurface(cornerRadius: 22))
        } else {
            Text("Nothing logged for \(name) yet.").font(.subheadline).foregroundColor(.tbMuted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(NoopPanelSurface(cornerRadius: 22))
        }
    }

    // MARK: Dates

    private func date(_ key: String) -> Date { TBGymStore.dayFormat.date(from: key) ?? Date() }
    private func shortDate(_ key: String) -> String { date(key).formatted(.dateTime.day().month(.abbreviated)) }
    private func fullDate(_ key: String) -> String { date(key).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) }
    private func longDate(_ key: String) -> String { date(key).formatted(.dateTime.day().month(.abbreviated).year()) }
}
