import SwiftUI
import UIKit
import StrandDesign

/// Coach's mark: a mint orb with a white sparkle. On the tab bar, at the top of the chat, and large on an
/// empty one.
struct TBCoachOrb: View {
    var size: CGFloat
    /// Light spilling out around it.
    var glow: CGFloat = 0
    /// How much darker it gets, in the middle and at the edge.
    var shade: (middle: Double, edge: Double) = (0.18, 0.62)

    var body: some View {
        ZStack {
            if glow > 0 {
                Circle().fill(StrandPalette.accent.opacity(0.4)).padding(-glow * 0.3).blur(radius: glow)
            }
            Circle().fill(StrandPalette.accent)
            // Darker towards the edge, so it reads as a ball and the sparkle stands out.
            Circle().fill(RadialGradient(colors: [Color.black.opacity(shade.middle), Color.black.opacity(shade.edge)],
                                         center: UnitPoint(x: 0.5, y: 0.6), startRadius: 0, endRadius: size * 0.6))
            Image(systemName: "sparkles")
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(StrandPalette.onDarkPrimary)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Closes the full-screen Coach, back to the tab it was opened from. Nil where Coach isn't full screen.
private struct TBCloseCoachKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var tbCloseCoach: (() -> Void)? {
        get { self[TBCloseCoachKey.self] }
        set { self[TBCloseCoachKey.self] = newValue }
    }
}

/// Toolbox (fork): the Coach button on the tab bar: the orb filling the button, with soft light around it that
/// swells and fades. Nothing clips the light, so it has no edge of its own.
struct TBCoachGlowButton: View {
    var selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var motion = NoopMotionState.shared
    @State private var breathe = false

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            // Still while Coach is open, and with Reduce Motion or Low Power Mode on.
            let steady = selected || motion.poseStill(reduceMotion)
            ZStack {
                Circle()
                    .fill(StrandPalette.accent)
                    .frame(width: d * 1.1, height: d * 1.1)
                    .blur(radius: d * 0.2)
                    .scaleEffect(steady ? 1 : (breathe ? 1.16 : 0.92))
                    .opacity(steady ? 0.5 : (breathe ? 0.8 : 0.3))
                TBCoachOrb(size: d, shade: (0, 0.3))
            }
            .frame(width: d, height: d)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

/// The glow alone, for when iOS draws Coach as an ordinary tab inside the bar: mint light breathing
/// behind the tab's own sparkle icon, which stays on top with its label.
struct TBCoachGlowHalo: View {
    var selected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)
            let steady = selected || reduceMotion
            Circle()
                .fill(StrandPalette.accent)
                .frame(width: d * 0.6, height: d * 0.6)
                .blur(radius: d * 0.14)
                .scaleEffect(steady ? 1 : (breathe ? 1.12 : 0.75))
                .opacity(steady ? 0.55 : (breathe ? 0.7 : 0.22))
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

/// Puts the Coach glow into the native tab bar. iOS draws a `.search`-role tab one of two ways, and
/// which one a phone gets is up to iOS:
/// - inline, as a fifth tab with its label: the glow goes BEHIND the tab's sparkle icon, found as the
///   image above the "Coach" label;
/// - as its own circle beside the bar: the full glow button is laid over the circle, inside it, found
///   as the largest roughly square UIKit view in the window's bottom-right corner.
/// Either way touches pass through to the native tab, and the glow follows the bar's own animations.
/// When neither is found the tab shows as it is, and debug builds print what was there. Checked once a
/// second, since the bar can rebuild its views.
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
            didSet {
                guard selected != oldValue else { return }
                button?.rootView = TBCoachGlowButton(selected: selected)
                halo?.rootView = TBCoachGlowHalo(selected: selected)
            }
        }
        private var button: UIHostingController<TBCoachGlowButton>?
        private var halo: UIHostingController<TBCoachGlowHalo>?
        private var timer: Timer?
        private var reported = false

        func start() {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.install() }
            }
        }

        func stop() {
            timer?.invalidate()
            button?.view.removeFromSuperview()
            halo?.view.removeFromSuperview()
        }

        func install() {
            guard enabled, let window = probe?.window else {
                button?.view.removeFromSuperview()
                halo?.view.removeFromSuperview()
                return
            }
            let bar = Self.first(in: window) { $0 is UITabBar } ?? window
            // Inline: a visible "Coach" label in the bar means Coach is an ordinary tab.
            if let label = Self.first(in: bar, where: { v in
                guard let l = v as? UILabel, l.text == "Coach", Self.isShown(l) else { return false }
                let f = l.convert(l.bounds, to: window)
                return f.maxY > window.bounds.maxY - 160
            }) as? UILabel {
                button?.view.removeFromSuperview()
                placeHalo(near: label, in: window)
                return
            }
            halo?.view.removeFromSuperview()
            placeButton(in: window)
        }

        // ── Inline tab ──

        /// The halo sits behind the sparkle image above `label`, a bit over twice its size, in the
        /// image's own superview so it moves with it.
        private func placeHalo(near label: UILabel, in window: UIWindow) {
            let labelFrame = label.convert(label.bounds, to: window)
            var scope: UIView? = label.superview
            var icon: UIImageView?
            // Look in the label's container, then up a level or two, for the image above it.
            for _ in 0..<3 {
                guard let s = scope else { break }
                icon = Self.first(in: s) { v in
                    guard let img = v as? UIImageView, !img.isHidden, img.bounds.width > 8 else { return false }
                    let f = img.convert(img.bounds, to: window)
                    return f.maxY <= labelFrame.minY + 6 && abs(f.midX - labelFrame.midX) < 30
                } as? UIImageView
                if icon != nil { break }
                scope = s.superview
            }
            guard let icon, let parent = icon.superview else { return }
            let host = halo ?? makeHost(TBCoachGlowHalo(selected: selected)) { self.halo = $0 }
            let side = max(icon.bounds.width, icon.bounds.height) * 2.6
            let frame = CGRect(x: icon.frame.midX - side / 2, y: icon.frame.midY - side / 2, width: side, height: side)
            if host.view.superview !== parent {
                host.view.removeFromSuperview()
                parent.insertSubview(host.view, belowSubview: icon)
            }
            if host.view.frame != frame { host.view.frame = frame }
        }

        // ── Separate circle ──

        private func placeButton(in window: UIWindow) {
            // Already in place: keep it on top and skip the search.
            if let host = button, let placed = host.view.superview, placed.window === window, Self.inCorner(placed, of: window) {
                placed.bringSubviewToFront(host.view)
                return
            }
            guard let target = Self.coachCircle(in: window, excluding: button?.view) else {
                #if DEBUG
                if !reported { reported = true; Self.report(window) }
                #endif
                return
            }
            let host = button ?? makeHost(TBCoachGlowButton(selected: selected)) { self.button = $0 }
            if host.view.superview !== target {
                host.view.removeFromSuperview()
                host.view.frame = target.bounds
                host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                target.addSubview(host.view)
            }
            target.bringSubviewToFront(host.view)
        }

        private func makeHost<V: View>(_ view: V, keep: (UIHostingController<V>) -> Void) -> UIHostingController<V> {
            let h = UIHostingController(rootView: view)
            h.view.backgroundColor = .clear
            h.view.isUserInteractionEnabled = false
            h.view.isAccessibilityElement = false
            if #available(iOS 16.4, *) { h.safeAreaRegions = [] }
            keep(h)
            return h
        }

        /// The separate Coach circle: a view labelled "Coach" in the bottom-right corner, else the largest
        /// UIKit view there that is roughly square and circle-sized.
        private static func coachCircle(in window: UIWindow, excluding own: UIView?) -> UIView? {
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

        /// On screen: neither it nor anything above it is hidden or transparent. (The separate circle can
        /// keep a hidden "Coach" label around.)
        private static func isShown(_ view: UIView) -> Bool {
            var v: UIView? = view
            while let current = v {
                if current.isHidden || current.alpha < 0.01 { return false }
                v = current.superview
            }
            return view.window != nil
        }

        private static func first(in view: UIView, where match: (UIView) -> Bool) -> UIView? {
            if match(view) { return view }
            for sub in view.subviews {
                if let hit = first(in: sub, where: match) { return hit }
            }
            return nil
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

// MARK: - The app's own tab bar

/// Keeps the app's own tab bar's space clear at the bottom of a tab, so every screen in it (lists, the
/// Coach composer, floating buttons, screens pushed inside the tab) ends above the bar. Scroll content
/// still slides under the glass. Also hides the system tab bar the app's own bar replaces.
///
/// The space is added to the tab controller's safe area in UIKit rather than with SwiftUI's
/// `safeAreaInset`: that one, applied outside a NavigationStack, never reached the screens inside it.
struct TBReservesTabBar: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .tabBar)
            .background(TBTabBarSafeArea(height: height).allowsHitTesting(false))
            .environment(\.tabBarSpaceReserved, height > 0)
    }
}

/// Finds the UITabBarController behind SwiftUI's TabView and sets its extra bottom safe area to the
/// app's tab bar height. Every tab, and every screen pushed in one, inherits it.
private struct TBTabBarSafeArea: UIViewRepresentable {
    let height: CGFloat

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let height = height
        // After this pass: the view is only in the window, with its controllers above it, once laid out.
        DispatchQueue.main.async { [weak view] in
            guard let view, let tabs = Self.tabBarController(above: view) else { return }
            if tabs.additionalSafeAreaInsets.bottom != height {
                tabs.additionalSafeAreaInsets.bottom = height
            }
        }
    }

    private static func tabBarController(above view: UIView) -> UITabBarController? {
        var next: UIResponder? = view
        while let responder = next {
            if let tabs = responder as? UITabBarController { return tabs }
            next = responder.next
        }
        return nil
    }
}

/// Screens that want the tab bar out of the way (the gym log) say so here, by name, while they show.
@MainActor
@Observable
final class TBTabBarVisibility {
    static let shared = TBTabBarVisibility()
    private(set) var hiders: Set<String> = []
    var hidden: Bool { !hiders.isEmpty }

    func hide(_ who: String) { hiders.insert(who) }
    func show(_ who: String) { hiders.remove(who) }
}

/// Toolbox (fork): the tab bar the app draws in place of the system one on iOS 18 and later: Today,
/// Trends, Toolbox and More in a glass capsule (iOS 26 glass, material before), and Coach as the glowing
/// circle beside it. The same on every iOS version, which the system bar is not: iOS 26 drew a separate
/// tab as its own circle, iOS 27 puts it back in line. Taps go through the shell's selection, so a
/// re-tap still pops to the root or scrolls to the top. Holding Toolbox offers quick logging.
struct TBTabBar: View {
    let selected: Int
    let coachEnabled: Bool
    let select: (Int) -> Void

    private struct Item: Identifiable {
        let tag: Int
        let title: LocalizedStringKey
        let icon: String
        var id: Int { tag }
    }

    private let items = [
        Item(tag: 0, title: "Today", icon: "square.grid.2x2"),
        Item(tag: 1, title: "Trends", icon: "chart.line.uptrend.xyaxis"),
        Item(tag: 2, title: "Toolbox", icon: "wrench.and.screwdriver"),
        Item(tag: 4, title: "More", icon: "ellipsis"),
    ]

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(items) { item in
                    let on = selected == item.tag
                    if item.tag == 2 {
                        // Toolbox: a tap opens the hub, a hold logs straight away.
                        Menu {
                            Button { TBFoodLinkRouter.shared.pending = .snap } label: {
                                Label("Snap a meal", systemImage: "camera")
                            }
                            Button { TBFoodLinkRouter.shared.pending = .add } label: {
                                Label("Add food", systemImage: "magnifyingglass")
                            }
                            Button { TBToolboxRouter.shared.startWorkout() } label: {
                                Label(TBToolboxRouter.workoutTitle, systemImage: "dumbbell")
                            }
                            Button { TBToolboxRouter.shared.weighIn = true } label: {
                                Label("Log weigh-in", systemImage: "scalemass")
                            }
                        } label: {
                            label(item, on: on)
                        } primaryAction: {
                            select(item.tag)
                        }
                        .menuOrder(.fixed)
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityHint("Touch and hold to log food, a workout or a weigh-in")
                    } else {
                        Button { select(item.tag) } label: { label(item, on: on) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .padding(4)
            .modifier(TBGlassCapsule())

            if coachEnabled {
                Button { select(3) } label: {
                    ZStack {
                        Circle().fill(Color.clear)
                        TBCoachGlowButton(selected: selected == 3)
                    }
                    .frame(width: 62, height: 62)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Coach")
                .accessibilityAddTraits(selected == 3 ? .isSelected : [])
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    private func label(_ item: Item, on: Bool) -> some View {
        VStack(spacing: 3) {
            Image(systemName: item.icon)
                .font(.system(size: 19, weight: .semibold))
                .frame(height: 22)
            Text(item.title).font(.system(size: 10.5, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(on ? StrandPalette.accent : StrandPalette.textPrimary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 7)
        .background {
            if on { Capsule().fill(StrandPalette.surfaceInset) }
        }
        .contentShape(Capsule())
    }
}

/// Liquid glass on iOS 26 and later; the thin material before it.
private struct TBGlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(StrandPalette.hairline, lineWidth: 0.5))
        }
    }
}
