import SwiftUI
import UIKit
import StrandDesign

/// Toolbox (fork): the Coach button's look, a dark glass circle with mint light breathing from behind
/// the sparkle. It is drawn INTO the tab bar's own Coach circle (see `TBCoachGlowInstaller`), so it
/// moves and shrinks with the native bar and the bar still handles the taps.
struct TBCoachGlowButton: View {
    var selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            // Still while Coach is open, and with Reduce Motion on.
            let steady = selected || reduceMotion
            ZStack {
                Circle().fill(StrandPalette.surfaceRaised)
                Circle()
                    .fill(StrandPalette.accent)
                    .frame(width: d * 0.74, height: d * 0.74)
                    .blur(radius: d * 0.16)
                    .scaleEffect(steady ? 1 : (breathe ? 1.1 : 0.72))
                    .opacity(steady ? 0.7 : (breathe ? 0.85 : 0.3))
                Circle().strokeBorder(StrandPalette.accent.opacity(selected ? 0.9 : 0.5), lineWidth: 1)
                Image(systemName: "sparkles")
                    .font(.system(size: d * 0.4, weight: .semibold))
                    .foregroundStyle(selected ? StrandPalette.accent : StrandPalette.textPrimary)
            }
            .frame(width: d, height: d)
            .clipShape(Circle())
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

/// Finds the tab bar's Coach circle and lays `TBCoachGlowButton` over it, inside it, so the glow follows
/// the circle through the bar's own animations (shrinking on scroll included). Touches pass through to
/// the native button. iOS gives the circle no public handle, so it is found by where it is: the largest
/// roughly square UIKit view at the bottom-right corner of the window (an accessibility label of
/// "Coach" is tried first). When nothing matches the native circle shows as it is, and debug builds
/// print what was there. Checked once a second, since the bar can rebuild its buttons.
struct TBCoachGlowInstaller: UIViewRepresentable {
    var selected: Bool
    var enabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let probe = UIView(frame: .zero)
        probe.isUserInteractionEnabled = false
        context.coordinator.probe = probe
        context.coordinator.start()
        return probe
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.selected = selected
        context.coordinator.install()
    }

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.stop() }

    @MainActor
    final class Coordinator {
        weak var probe: UIView?
        var enabled = true
        var selected = false {
            didSet { if selected != oldValue { host?.rootView = TBCoachGlowButton(selected: selected) } }
        }
        private var host: UIHostingController<TBCoachGlowButton>?
        private var timer: Timer?
        private var reported = false

        func start() {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.install() }
            }
        }

        func stop() {
            timer?.invalidate()
            host?.view.removeFromSuperview()
        }

        func install() {
            guard enabled, let window = probe?.window else {
                host?.view.removeFromSuperview()
                return
            }
            // Already in place: keep it on top and skip the search.
            if let placed = host?.view.superview, placed.window === window, Self.inCorner(placed, of: window) {
                placed.bringSubviewToFront(host!.view)
                return
            }
            guard let target = Self.coachButton(in: window, excluding: host?.view) else {
                #if DEBUG
                if !reported { reported = true; Self.report(window) }
                #endif
                return
            }
            let host = self.host ?? {
                let h = UIHostingController(rootView: TBCoachGlowButton(selected: selected))
                h.view.backgroundColor = .clear
                h.view.isUserInteractionEnabled = false
                h.view.isAccessibilityElement = false
                if #available(iOS 16.4, *) { h.safeAreaRegions = [] }
                self.host = h
                return h
            }()
            if host.view.superview !== target {
                host.view.removeFromSuperview()
                host.view.frame = target.bounds
                host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                target.addSubview(host.view)
            }
            target.bringSubviewToFront(host.view)
        }

        /// The Coach circle: a view labelled "Coach" in the bottom-right corner, else the largest UIKit
        /// view there that is roughly square and circle-sized.
        private static func coachButton(in window: UIWindow, excluding own: UIView?) -> UIView? {
            var labelled: UIView?
            var best: (view: UIView, size: CGFloat)?
            walk(window) { v in
                if let own, v === own || v.isDescendant(of: own) { return }
                guard inCorner(v, of: window) else { return }
                if labelled == nil, v.accessibilityLabel?.caseInsensitiveCompare("Coach") == .orderedSame { labelled = v }
                let name = String(describing: type(of: v))
                guard name.hasPrefix("_UI") || name.contains("TabBar") || name.contains("Search") || name.contains("Glass") else { return }
                if best == nil || v.bounds.width > best!.size { best = (v, v.bounds.width) }
            }
            return labelled ?? best?.view
        }

        /// Roughly square, 40–96 pt across, at the bottom-right of the window.
        private static func inCorner(_ v: UIView, of window: UIWindow) -> Bool {
            let f = v.convert(v.bounds, to: window), w = window.bounds
            return abs(f.width - f.height) < 8 && (40...96).contains(f.width)
                && f.maxY > w.maxY - 160 && f.maxX > w.maxX - 48 && !v.isHidden && v.alpha > 0.01
        }

        private static func walk(_ view: UIView, _ visit: (UIView) -> Void) {
            visit(view)
            for sub in view.subviews { walk(sub, visit) }
        }

        #if DEBUG
        /// What sits in the bottom-right corner, for when the circle can't be found.
        private static func report(_ window: UIWindow) {
            var lines: [String] = []
            walk(window) { v in
                let f = v.convert(v.bounds, to: window), w = window.bounds
                guard f.maxY > w.maxY - 160, f.maxX > w.maxX - 120, f.width < 200, f.width > 20 else { return }
                lines.append("\(type(of: v)) \(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))×\(Int(f.height)) label=\(v.accessibilityLabel ?? "-")")
            }
            print("[CoachGlow] circle not found. Bottom-right views:\n" + lines.joined(separator: "\n"))
        }
        #endif
    }
}
