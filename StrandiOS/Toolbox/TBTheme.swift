import SwiftUI
import StrandDesign

/// Toolbox colours, mapped onto NOOP's design tokens so the screens follow the app's theme.
extension Color {
    static var tbBg: Color { StrandPalette.surfaceBase }
    static var tbCard: Color { StrandPalette.surfaceRaised }
    static var tbCardAlt: Color { StrandPalette.surfaceOverlay }
    static var tbStroke: Color { StrandPalette.hairline }
    static var tbTrack: Color { StrandPalette.surfaceInset }
    static var tbText: Color { StrandPalette.textPrimary }
    static var tbMuted: Color { StrandPalette.textSecondary }
    static var tbGold: Color { StrandPalette.accent }
    static var tbOnGold: Color { StrandPalette.surfaceBase }
    static var tbLossRed: Color { StrandPalette.statusCritical }

    // Macro colours, used everywhere nutrition is shown
    static var tbProteinC: Color { StrandPalette.statusPositive }
    static var tbCarbsC: Color { StrandPalette.gold }
    static var tbFatC: Color { StrandPalette.statusWarning }
    static var tbSugarC: Color { StrandPalette.liquidHeart }
}

/// The page behind a Toolbox screen: NOOP's canvas with the same light from the top as the tabs, or the
/// background picture picked in Settings.
struct TBPageBackground: View {
    var body: some View {
        ZStack(alignment: .top) {
            StrandPalette.surfaceBase
            liquidScaffoldSky()
        }
        .ignoresSafeArea()
    }
}

// ── Number formatting ──

/// "1,240"
func tbFmt0(_ v: Double) -> String { v.rounded().formatted(.number.grouping(.automatic).precision(.fractionLength(0))) }

/// "3.6" below 10, "31" above.
func tbFmt1(_ v: Double) -> String { v >= 10 ? String(Int(v.rounded())) : String(format: "%.1f", v) }

/// Plain number without trailing zeros: 2.50 → "2.5", 100.0 → "100".
func tbNum(_ v: Double) -> String {
    if v == v.rounded() { return String(Int(v)) }
    var s = String(format: "%.2f", v)
    while s.hasSuffix("0") { s.removeLast() }
    if s.hasSuffix(".") { s.removeLast() }
    return s
}

// ── Shared bits ──

/// "[prefix] · P 31g  C 0g  F 3.6g  S 12g", each value in its colour. Sugar only shows from
/// 0.5 g; foods with nothing known read "calories only".
func tbMacroText(_ prefix: String, _ p: Double?, _ c: Double?, _ f: Double?, _ s: Double?) -> Text {
    var parts: [(String, Double?, Color)] = []
    if p != nil || c != nil || f != nil { parts += [("P", p, .tbProteinC), ("C", c, .tbCarbsC), ("F", f, .tbFatC)] }
    if let s, s >= 0.5 { parts.append((parts.isEmpty ? "Sugar" : "S", s, .tbSugarC)) }
    var t = Text(prefix).foregroundColor(.tbMuted)
    if parts.isEmpty { return t + Text(" · calories only").foregroundColor(.tbMuted) }
    t = t + Text(" · ").foregroundColor(.tbMuted)
    for (i, part) in parts.enumerated() {
        if i > 0 { t = t + Text("  ") }
        t = t + Text("\(part.0) \(part.1.map(tbFmt1) ?? "–")g").foregroundColor(part.2)
    }
    return t
}

/// A rounded progress bar; `segments` are (fraction of width, colour).
struct TBBar: View {
    var segments: [(Double, Color)]
    var height: CGFloat = 8
    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                ForEach(Array(segments.enumerated()), id: \.offset) { _, s in
                    Rectangle().fill(s.1).frame(width: max(0, min(1, s.0)) * geo.size.width)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(Color.tbTrack)
        .clipShape(Capsule())
    }
}

/// Caption / big value / sub-line.
struct TBStat: View {
    var label: String
    var value: String
    var sub: String? = nil
    var color: Color = StrandPalette.textPrimary
    var size: CGFloat = 28
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label.uppercased()).font(.system(size: 10.5, weight: .medium)).tracking(0.7).foregroundColor(.tbMuted)
            Text(value).font(.system(size: size, weight: .bold)).monospacedDigit().foregroundColor(color)
                .lineLimit(1).minimumScaleFactor(0.5)
            if let sub, !sub.isEmpty { Text(sub).font(.caption).foregroundColor(.tbMuted) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Protein / carbs / fat / sugar, plus how the calories split between P, C and F.
struct TBMacroPanel: View {
    var protein: Double?, carbs: Double?, fat: Double?, sugar: Double?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                TBStat(label: "Protein", value: protein.map { "\(tbFmt1($0)) g" } ?? "—", color: .tbProteinC, size: 18)
                TBStat(label: "Carbs", value: carbs.map { "\(tbFmt1($0)) g" } ?? "—", color: .tbCarbsC, size: 18)
                TBStat(label: "Fat", value: fat.map { "\(tbFmt1($0)) g" } ?? "—", color: .tbFatC, size: 18)
                TBStat(label: "Sugar", value: sugar.map { "\(tbFmt1($0)) g" } ?? "—", color: .tbSugarC, size: 18)
            }
            if protein == nil && carbs == nil && fat == nil {
                Text("Protein / carbs / fat not listed for this dish").font(.caption).foregroundColor(.tbMuted)
            } else {
                let kp = (protein ?? 0) * 4, kc = (carbs ?? 0) * 4, kf = (fat ?? 0) * 9
                let total = kp + kc + kf
                if total > 0 {
                    TBBar(segments: [(kp / total, .tbProteinC), (kc / total, .tbCarbsC), (kf / total, .tbFatC)])
                    Text("Calories from protein \(Int((kp / total * 100).rounded()))% · carbs \(Int((kc / total * 100).rounded()))% · fat \(Int((kf / total * 100).rounded()))%")
                        .font(.caption).foregroundColor(.tbMuted)
                }
            }
        }
    }
}

/// A row of selectable pills that scrolls sideways.
struct TBChipRow: View {
    var options: [String]
    var allLabel: String? = "All"
    @Binding var selected: String?
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if let allLabel { chip(allLabel, value: nil) }
                    ForEach(options, id: \.self) { chip($0, value: $0) }
                }
                .padding(.vertical, 2)
            }
            .onAppear { if let s = selected { proxy.scrollTo(s, anchor: .center) } }
        }
    }

    private func chip(_ title: String, value: String?) -> some View {
        let on = selected == value
        return Button { selected = value } label: {
            Text(title).font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundColor(on ? .tbGold : .tbText)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.tbGold.opacity(0.18) : Color.tbCardAlt))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Color.tbGold : Color.tbStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .id(value ?? "__all")
    }
}

/// Label chips (built-in + your own) with a "+ New label" option.
struct TBLabelPicker: View {
    var existing: [String]
    @Binding var label: String
    @State private var typingNew = false
    @State private var newLabel = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(options, id: \.self) { l in
                            pill(l, on: !typingNew && l == label) { label = l; typingNew = false }.id(l)
                        }
                        pill("+ New label", on: typingNew) { typingNew = true }
                    }
                }
                // Show the chosen label even when it's at the end of the row
                .onAppear { proxy.scrollTo(label, anchor: .center) }
            }
            if typingNew {
                TextField("e.g. Breakfast", text: $newLabel)
                    .textInputAutocapitalization(.words)
                    .onChange(of: newLabel) { _, v in
                        let t = v.trimmingCharacters(in: .whitespaces)
                        // Reuse an existing label if the typed one only differs by case
                        label = t.isEmpty ? TBFoodDB.custom : (options.first { $0.caseInsensitiveCompare(t) == .orderedSame } ?? t)
                    }
            }
        }
    }

    private var options: [String] {
        var o = existing
        for extra in [TBFoodDB.custom, label] where !o.contains(extra) && !typingNew { o.append(extra) }
        if !o.contains(TBFoodDB.custom) { o.append(TBFoodDB.custom) }
        return o
    }

    private func pill(_ t: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 13, weight: .medium)).padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundColor(on ? .tbGold : .tbText)
                .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.tbGold.opacity(0.18) : Color.tbCardAlt))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Color.tbGold : Color.tbStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

/// A form row with a number field. The whole row focuses the field (not just the digits at the right),
/// the field fills the space between the label and the unit, and a Done button above the number pad
/// closes it.
struct TBFieldRow: View {
    let title: String
    @Binding var text: String
    var unit: String = ""
    var placeholder: String = "—"
    /// Focus this field when the form opens.
    var autofocus: Bool = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(title).foregroundColor(.tbText).lineLimit(1).layoutPriority(1)
            TextField(placeholder, text: $text)
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .focused($focused)
                .frame(maxWidth: .infinity)
            if !unit.isEmpty {
                Text(unit).foregroundColor(.tbMuted).frame(minWidth: 24, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .toolbar {
            if focused {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = false }
                }
            }
        }
        .task {
            guard autofocus else { return }
            try? await Task.sleep(for: .milliseconds(450))
            focused = true
        }
    }
}
