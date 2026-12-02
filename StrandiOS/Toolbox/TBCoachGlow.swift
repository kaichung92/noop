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
/// the native button. The circle is looked up by its accessibility label, then by a search-tab class
/// name; when neither is found the native circle simply shows as it is. Checked once a second, since the
/// bar can rebuild its buttons.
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
            guard let bar = Self.find(in: window, where: { $0 is UITabBar }),
                  let target = Self.coachButton(in: bar) else { return }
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

        /// The Coach circle: the view labelled "Coach", else one whose class name says search.
        private static func coachButton(in bar: UIView) -> UIView? {
            find(in: bar) { v in
                v.bounds.width >= 30 && v.accessibilityLabel?.caseInsensitiveCompare("Coach") == .orderedSame
            } ?? find(in: bar) { v in
                v.bounds.width >= 30 && String(describing: type(of: v)).localizedCaseInsensitiveContains("search")
            }
        }

        private static func find(in view: UIView, where match: (UIView) -> Bool) -> UIView? {
            if match(view) { return view }
            for sub in view.subviews {
                if let hit = find(in: sub, where: match) { return hit }
            }
            return nil
        }
    }
}
