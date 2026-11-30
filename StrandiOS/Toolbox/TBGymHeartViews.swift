import SwiftUI
import Charts
import StrandDesign

/// Live heart rate on the gym log: the reading and its zone, the session's average and max, and the
/// session so far as a line (sets are the peaks, rests the dips). Hidden until the strap sends heart rate.
struct TBGymHeartStrip: View {
    let dayKey: String

    static var heartColor: Color { StrandPalette.liquidHeart }
    private var coach: TBRestCoach { TBRestCoach.shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let hr = coach.heartRate
            let session = TBGymHRStore.shared.sessions[dayKey]
            let start = TBSessionTimer.elapsed(dayKey, now: ctx.date).map { ctx.date.addingTimeInterval(-$0) }
                ?? ctx.date.addingTimeInterval(-1_800)
            let points = Self.downsample(coach.samples.filter { $0.at >= start }, to: 240)
            if hr != nil || (session?.count ?? 0) > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "heart.fill").font(.subheadline).foregroundColor(Self.heartColor)
                        Text(hr.map(String.init) ?? "—").font(.system(size: 24, weight: .bold)).monospacedDigit()
                            .foregroundColor(Self.heartColor)
                        Text("bpm").font(.caption).foregroundColor(.tbMuted)
                        if let hr, let z = TBRestCoach.zone(hr) { zoneChip(z) }
                        Spacer(minLength: 6)
                        if let s = session, let avg = s.avg {
                            Text("avg \(avg) · max \(s.max)").font(.caption).monospacedDigit().foregroundColor(.tbMuted)
                        }
                    }
                    if points.count >= 2 {
                        Chart(Array(points.enumerated()), id: \.offset) { _, p in
                            LineMark(x: .value("Time", p.at), y: .value("bpm", p.bpm))
                                .foregroundStyle(Self.heartColor)
                                .lineStyle(StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                                .interpolationMethod(.monotone)
                        }
                        .chartXAxis(.hidden)
                        .chartYAxis(.hidden)
                        .chartYScale(domain: .automatic(includesZero: false))
                        .frame(height: 40)
                    }
                    if hr == nil {
                        Text("Waiting for heart rate from the strap").font(.caption).foregroundColor(.tbMuted)
                    }
                }
                .padding(14)
                .background(NoopPanelSurface(cornerRadius: 20))
            }
        }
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
/// the rest is over, "Ready" with why.
struct TBRecoveryPanel: View {
    /// What's next: "set 4 of 4", or the next exercise's name.
    let readyLabel: String

    private var coach: TBRestCoach { TBRestCoach.shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            if let r = coach.rest {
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

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Rest", selection: $mode) {
                        ForEach(TBRestSettings.Mode.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Nudge if still resting", isOn: $nudge).tint(.tbGold)
                    Toggle("Phone notification backup", isOn: $notify).tint(.tbGold)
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
        }
        .presentationDetents([.medium])
    }
}
