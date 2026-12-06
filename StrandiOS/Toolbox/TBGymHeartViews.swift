import SwiftUI
import Charts
import StrandDesign

/// Heart rate for the whole session on the gym log: the live reading and its zone, the session's average
/// and max, and the session from its first set to now as a line, with a dot at each set's peak. The line
/// is the strap's stored heart rate since the session started (so it survives the app closing), joined
/// to the live readings for the last stretch. Before a session it shows the last half hour. Always shown
/// on today's log; with no heart rate yet the chart area says so, rather than the card vanishing.
struct TBGymHeartStrip: View {
    let dayKey: String

    static var heartColor: Color { StrandPalette.liquidHeart }
    private var coach: TBRestCoach { TBRestCoach.shared }

    /// The strap's stored readings since the session started, re-read every half minute.
    @State private var stored: [TBRestCoach.Sample] = []

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let hr = coach.heartRate
            let window = sessionWindow(now: ctx.date)
            let sessionStart: Date? = window?.start
            let start = window?.start ?? ctx.date.addingTimeInterval(-1_800)
            let end = window?.end ?? ctx.date
            let points = Self.downsample(merged(since: start).filter { $0.at <= end }, to: 300)
            let segments = Self.segments(points)
            let marks = setMarks(since: start).filter { $0.at <= end }
            let stats = Self.stats(points)
            VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "heart.fill").font(.subheadline).foregroundColor(Self.heartColor)
                        Text(hr.map(String.init) ?? "—").font(.system(size: 24, weight: .bold)).monospacedDigit()
                            .foregroundColor(Self.heartColor)
                        Text("bpm").font(.caption).foregroundColor(.tbMuted)
                        if let hr, let z = TBRestCoach.zone(hr) { zoneChip(z) }
                        Spacer(minLength: 6)
                        if let stats {
                            Text("avg \(stats.avg) · max \(stats.max)").font(.caption).monospacedDigit().foregroundColor(.tbMuted)
                        }
                    }
                    if points.count >= 2 {
                        Chart {
                            // One line per stretch of readings, so a gap with no heart rate stays a gap
                            // instead of being bridged by a straight line.
                            ForEach(Array(segments.enumerated()), id: \.offset) { seg, list in
                                ForEach(Array(list.enumerated()), id: \.offset) { _, p in
                                    LineMark(x: .value("Time", p.at), y: .value("bpm", p.bpm), series: .value("Stretch", seg))
                                        .foregroundStyle(Self.heartColor)
                                        .lineStyle(StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                                        .interpolationMethod(.monotone)
                                }
                            }
                            ForEach(Array(marks.enumerated()), id: \.offset) { _, m in
                                PointMark(x: .value("Time", m.at), y: .value("bpm", m.bpm))
                                    .foregroundStyle(Color.tbGold)
                                    .symbolSize(28)
                            }
                        }
                        .chartXScale(domain: start...max(end, start.addingTimeInterval(60)))
                        .chartXAxis {
                            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                                AxisValueLabel(format: .dateTime.hour().minute())
                                    .foregroundStyle(Color.tbMuted)
                            }
                        }
                        .chartYAxis {
                            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                                AxisGridLine().foregroundStyle(Color.tbStroke)
                                AxisValueLabel().foregroundStyle(Color.tbMuted)
                            }
                        }
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 110)
                    } else {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.tbTrack.opacity(0.5))
                            .frame(height: 110)
                            .overlay {
                                VStack(spacing: 4) {
                                    Image(systemName: "waveform.path.ecg").font(.title3).foregroundColor(.tbMuted)
                                    Text(hr == nil ? "Waiting for heart rate from the strap" : "Building the graph…")
                                        .font(.caption).foregroundColor(.tbMuted)
                                }
                            }
                    }
                    Text(sessionStart == nil ? "Last 30 minutes · the session starts with your first set"
                                             : window?.running == true ? "This session · dots are your sets"
                                             : "Session \(start.formatted(date: .omitted, time: .shortened))–\(end.formatted(date: .omitted, time: .shortened)) · dots are your sets")
                        .font(.caption2).foregroundColor(.tbMuted)
                }
                .padding(14)
                .background(NoopPanelSurface(cornerRadius: 20))
        }
        .task(id: dayKey) {
            while !Task.isCancelled {
                await loadStored()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// The session's span: from its start (or, when the logged sets show a long break, from the run of
    /// sets after it, less five minutes) to now while it runs, else to when it ended. Nil when there is
    /// no session today.
    private func sessionWindow(now: Date) -> (start: Date, end: Date, running: Bool)? {
        guard var start = TBSessionTimer.startDate(dayKey) else { return nil }
        let ended = TBSessionTimer.endDate(dayKey, now: now)
        // A session left open hours before the real workout (an early tap that kept the clock) would
        // stretch the graph across the whole day: start at the last unbroken run of sets instead.
        let times = setTimes().filter { $0 >= start }
        if let first = times.first {
            var runStart = first
            for (a, b) in zip(times, times.dropFirst()) where b.timeIntervalSince(a) > TBSessionTimer.idle { runStart = b }
            start = max(start, runStart.addingTimeInterval(-300))
        }
        let end = ended ?? now
        return (start, max(end, start.addingTimeInterval(60)), ended == nil)
    }

    /// When each of today's sets was logged, oldest first (sets logged before times were kept have none).
    private func setTimes() -> [Date] {
        let prefix = dayKey + "|"
        return TBGymHRStore.shared.sets.compactMap { key, hr in
            key.hasPrefix(prefix) ? hr.at.map { Date(timeIntervalSince1970: $0) } : nil
        }.sorted()
    }

    /// Readings split wherever two in a row are more than two minutes apart.
    private static func segments(_ points: [TBRestCoach.Sample]) -> [[TBRestCoach.Sample]] {
        var out: [[TBRestCoach.Sample]] = []
        for p in points {
            if let last = out.last?.last, p.at.timeIntervalSince(last.at) <= 120 {
                out[out.count - 1].append(p)
            } else {
                out.append([p])
            }
        }
        return out
    }

    /// Stored readings up to the first live one, then the live ones.
    private func merged(since start: Date) -> [TBRestCoach.Sample] {
        let live = coach.samples.filter { $0.at >= start }
        let cut = live.first?.at ?? .distantFuture
        return stored.filter { $0.at >= start && $0.at < cut } + live
    }

    private func loadStored() async {
        guard let app = AppModel.shared, let window = sessionWindow(now: Date()) else { return }
        let rows = await app.repo.hrSamples(from: Int(window.start.timeIntervalSince1970), to: Int(window.end.timeIntervalSince1970))
        stored = rows.filter { $0.bpm > 0 }.map { TBRestCoach.Sample(at: Date(timeIntervalSince1970: TimeInterval($0.ts)), bpm: $0.bpm) }
    }

    /// Each set logged since `start` with its peak heart rate.
    private func setMarks(since start: Date) -> [TBRestCoach.Sample] {
        let prefix = dayKey + "|"
        return TBGymHRStore.shared.sets.compactMap { key, hr in
            guard key.hasPrefix(prefix), let at = hr.at, let peak = hr.peak else { return nil }
            let date = Date(timeIntervalSince1970: at)
            return date >= start ? TBRestCoach.Sample(at: date, bpm: peak) : nil
        }
    }

    private static func stats(_ points: [TBRestCoach.Sample]) -> (avg: Int, max: Int)? {
        guard !points.isEmpty else { return nil }
        let avg = Double(points.reduce(0) { $0 + $1.bpm }) / Double(points.count)
        return (Int(avg.rounded()), points.map(\.bpm).max() ?? 0)
    }

    private func zoneChip(_ z: Int) -> some View {
        let c: Color = switch z {
        case 1: .tbMuted
        case 2: StrandPalette.restGlow
        case 3: .tbProteinC
        case 4: .tbFatC
        default: .tbLossRed
        }
        return Text("Zone \(z)").font(.caption2.weight(.semibold)).foregroundColor(c)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(c.opacity(0.16)))
    }

    /// At most `n` points, evenly spaced through `list`.
    static func downsample(_ list: [TBRestCoach.Sample], to n: Int) -> [TBRestCoach.Sample] {
        guard list.count > n else { return list }
        let step = Double(list.count) / Double(n)
        return (0..<n).map { list[min(list.count - 1, Int(Double($0) * step))] } + [list[list.count - 1]]
    }
}

/// Inside the exercise card while resting: heart rate falling toward the ready line, the time, and once
/// the rest is over, "Ready" with why. When heart rate spots the next set starting, it carries on as that
/// set: the same graph, now climbing, with the set's time.
struct TBRecoveryPanel: View {
    /// What's next: "set 4 of 4", or the next exercise's name.
    let readyLabel: String

    private var coach: TBRestCoach { TBRestCoach.shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            if let sp = coach.spotted, sp.isLive {
                liveSet(sp, ctx.date)
            } else if let r = coach.rest {
                if let done = r.doneAt { ready(r, done) } else { recovering(r, ctx.date) }
            }
        }
    }

    private func recovering(_ r: TBRestCoach.Rest, _ now: Date) -> some View {
        let elapsed = now.timeIntervalSince(r.start)
        let hr = coach.heartRate
        let points = coach.samples.filter { $0.at >= r.start }
        let window: String
        if let ready = r.ready {
            window = "buzz at ≤ \(ready) · \(TBSessionTimer.clock(r.minRest))–\(TBSessionTimer.clock(r.maxRest))"
        } else {
            window = "buzz at \(TBSessionTimer.clock(r.maxRest))"
        }
        let footer = [r.peak.map { "Peak \($0)" },
                      coach.secondsToReady(now: now).map { "about \($0) s to go" },
                      r.ready == nil && TBRestSettings.mode == .smart ? "No heart rate, timing only" : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                tbCaps("Recovering")
                Spacer()
                Text(window).font(.caption2).monospacedDigit().foregroundColor(.tbMuted).lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(hr.map(String.init) ?? "—").font(.system(size: 28, weight: .bold)).monospacedDigit()
                    .foregroundColor(TBGymHeartStrip.heartColor)
                if let ready = r.ready { Text("→ \(ready) bpm").font(.subheadline).monospacedDigit().foregroundColor(.tbMuted) }
                Spacer()
                Text(TBSessionTimer.clock(elapsed)).font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundColor(.tbGold)
            }
            if points.count >= 2 {
                Chart {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("Seconds", p.at.timeIntervalSince(r.start)), y: .value("bpm", p.bpm))
                            .foregroundStyle(TBGymHeartStrip.heartColor)
                            .lineStyle(StrokeStyle(lineWidth: 2.2, lineJoin: .round))
                    }
                    if let ready = r.ready {
                        RuleMark(y: .value("Ready", ready))
                            .foregroundStyle(Color.tbGold)
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .annotation(position: .top, alignment: .trailing) {
                                Text("ready \(ready)").font(.caption2).foregroundColor(.tbGold)
                            }
                    }
                    if r.minRest < r.maxRest {
                        RuleMark(x: .value("Earliest", r.minRest))
                            .foregroundStyle(Color.tbMuted.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                    }
                    RuleMark(x: .value("Latest", r.maxRest))
                        .foregroundStyle(Color.tbMuted.opacity(0.6))
                }
                .chartXScale(domain: 0...max(r.maxRest, elapsed))
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 62)
            }
            if !footer.isEmpty { Text(footer).font(.caption).monospacedDigit().foregroundColor(.tbMuted) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.tbTrack))
    }

    /// A set spotted from heart rate, still going: the rest's graph continued, a line where the set began,
    /// and the set's time in green.
    private func liveSet(_ sp: TBRestCoach.SpottedSet, _ now: Date) -> some View {
        let restStart = sp.start.addingTimeInterval(-sp.restBefore)
        let points = coach.samples.filter { $0.at >= restStart }
        let hr = coach.heartRate
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                tbCaps("Set \(sp.setNumber)", .tbProteinC)
                Spacer()
                Text("spotted from heart rate").font(.caption2).foregroundColor(.tbMuted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(hr.map(String.init) ?? "—").font(.system(size: 28, weight: .bold)).monospacedDigit()
                    .foregroundColor(TBGymHeartStrip.heartColor)
                Text("bpm").font(.subheadline).foregroundColor(.tbMuted)
                Spacer()
                Text(TBSessionTimer.clock(now.timeIntervalSince(sp.start))).font(.system(size: 22, weight: .bold))
                    .monospacedDigit().foregroundColor(.tbProteinC)
            }
            if points.count >= 2 {
                Chart {
                    ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("Seconds", p.at.timeIntervalSince(restStart)), y: .value("bpm", p.bpm))
                            .foregroundStyle(TBGymHeartStrip.heartColor)
                            .lineStyle(StrokeStyle(lineWidth: 2.2, lineJoin: .round))
                    }
                    RuleMark(x: .value("Set", sp.restBefore))
                        .foregroundStyle(Color.tbProteinC.opacity(0.8))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                }
                .chartXScale(domain: 0...max(now.timeIntervalSince(restStart), sp.restBefore + 30))
                .chartYScale(domain: .automatic(includesZero: false))
                .chartXAxis(.hidden)
                .chartYAxis(.hidden)
                .frame(height: 62)
            }
            Text("Rested \(TBSessionTimer.clock(sp.restBefore)) · it asks to log the set when your heart rate drops")
                .font(.caption).monospacedDigit().foregroundColor(.tbMuted)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.tbProteinC.opacity(0.10)))
    }

    private func ready(_ r: TBRestCoach.Rest, _ done: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundColor(.tbProteinC)
                Text("Ready: \(readyLabel)").font(.system(size: 16, weight: .semibold)).foregroundColor(.tbProteinC)
                Spacer()
                Text(TBSessionTimer.clock(done.timeIntervalSince(r.start))).font(.caption).monospacedDigit().foregroundColor(.tbProteinC)
            }
            if let reason = r.reason { Text(reason).font(.caption).foregroundColor(.tbMuted) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.tbProteinC.opacity(0.14)))
        .sensoryFeedback(.success, trigger: r.doneAt)
    }
}

/// Rest timer and buzz settings, from the ⏱ button on the gym log.
struct TBRestSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var mode = TBRestSettings.mode
    @State private var nudge = TBRestSettings.nudge
    @State private var notify = TBRestSettings.notify
    @State private var spot = TBRestSettings.spotSets

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Rest", selection: $mode) {
                        ForEach(TBRestSettings.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Nudge if still resting", isOn: $nudge).tint(.tbGold)
                    Toggle("Phone notification backup", isOn: $notify).tint(.tbGold)
                    Toggle("Spot sets from heart rate", isOn: $spot).tint(.tbGold)
                } footer: {
                    if mode == .smart {
                        Text("Heavy 2:00–3:30 · Medium 1:30–2:30 · Light 1:00–2:00")
                    }
                }
                .listRowBackground(Color.tbCardAlt)

                Section {
                    Button {
                        TBRestTimer.start(after: "started by you")
                        dismiss()
                    } label: { Label("Start rest timer now", systemImage: "timer") }
                }
                .listRowBackground(Color.tbCardAlt)
            }
            .scrollContentBackground(.hidden)
            .background(Color.tbCard)
            .navigationTitle("Rest")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onChange(of: mode) { _, v in TBRestSettings.mode = v }
            .onChange(of: nudge) { _, v in TBRestSettings.nudge = v }
            .onChange(of: notify) { _, v in TBRestSettings.notify = v }
            .onChange(of: spot) { _, v in TBRestSettings.spotSets = v }
        }
        .presentationDetents([.medium])
    }
}
