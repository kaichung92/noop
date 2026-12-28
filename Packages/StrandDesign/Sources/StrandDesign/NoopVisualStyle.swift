import SwiftUI

// MARK: - NOOP visual foundation
//
// These tokens describe the visual treatment used by NOOP's existing views. They deliberately
// contain no navigation, state, or domain semantics: screens keep their current hierarchy and data
// bindings, while cards, gauges, typography, and chrome share one maintainable source of truth.

public enum NoopVisualStyle {
    /// A dark-appearance value, with the iPhone app's own beside it (fork: the warm plum look). This table is
    /// the only place the plum lives: another colour for the whole iPhone app is a change to these values
    /// and to the sky's (`liquidSkyKeys`).
    private static func dark(_ hex: String, iPhone: String) -> String {
        #if os(iOS)
        return iPhone
        #else
        return hex
        #endif
    }

    // Neutral, low-chroma surfaces sampled from the supplied dark-mode reference.
    public static let canvas = Color(light: "#F3F4F6", dark: dark("#1D1E23", iPhone: "#37323C"))
    public static let surface = Color(light: "#FFFFFF", dark: dark("#2A2C34", iPhone: "#4C4655"))
    public static let surfaceTop = Color(light: "#FFFFFF", dark: dark("#30323B", iPhone: "#625B6B"))
    public static let surfaceBottom = Color(light: "#F4F5F7", dark: dark("#282A31", iPhone: "#47414F"))
    public static let inset = Color(light: "#E8E9ED", dark: dark("#23252C", iPhone: "#36313C"))

    public static let border = Color(light: "#D8DAE0", dark: dark("#373A44", iPhone: "#5E5768"))
    public static let borderHighlight = Color(light: "#FFFFFF", dark: dark("#4B4E59", iPhone: "#7A7283"))
    public static let divider = Color(light: "#E4E5E9", dark: dark("#383A43", iPhone: "#5C5565"))

    public static let primaryText = Color(light: "#17181C", dark: dark("#F7F7FA", iPhone: "#FBF7F4"))
    public static let secondaryText = Color(light: "#555861", dark: dark("#C3C4CA", iPhone: "#CDC5CE"))
    public static let tertiaryText = Color(light: "#7D808A", dark: dark("#7D7F88", iPhone: "#ADA4B0"))

    /// A card's edge on iPhone: the light card keeps its rim, the plum one has none and reads by its fill.
    public static let cardRim = Color(light: "#FFFFFFA6", dark: "#FFFFFF00")
    /// The edge of a bar that floats over content, which needs one to stand off it.
    public static let floatingRim = Color(light: "#FFFFFFE6", dark: "#FFFFFF24")

    public static let mint = Color(light: "#149A78", dark: dark("#69DDB8", iPhone: "#7FE3C2"))
    public static let mintDeep = Color(light: "#0D765C", dark: "#13A982")
    public static let mintGlow = Color(light: "#38C99E", dark: "#54E6BD")

    // Fork: the iPhone's Today tab, a cool grey beside the plum of the other tabs.
    public static let todayTop = Color(light: "#E6EBEF", dark: "#2D343B")
    public static let todayMiddle = Color(light: "#F0F2F4", dark: "#1D2126")
    public static let todayBottom = Color(light: "#F3F4F6", dark: "#15181B")
    public static let todayCard = Color(light: "#FFFFFF", dark: "#2A2F34")
    public static let todayInset = Color(light: "#E6E9EC", dark: "#FFFFFF17")
    public static let todayText = Color(light: "#17181C", dark: "#F5F6F7")
    public static let todayMuted = Color(light: "#555861", dark: "#AEB5BC")
    /// The filled button on that page, and the text on it.
    public static let todayButton = Color(light: "#17181C", dark: "#F5F6F7")
    public static let todayOnButton = Color(light: "#FFFFFF", dark: "#15181B")
    /// Rest's ring, bluer than `restColor` so the three rings stay apart on grey.
    public static let todayRest = Color(light: "#4F86BE", dark: "#8DB6E0")
    /// A workout, wherever one is picked or counted, and the text on it.
    public static let workout = Color(light: "#E9803B", dark: "#F08A4B")
    public static let onWorkout = Color(light: "#1B1512", dark: "#1B1512")

    public static let cardRadius: CGFloat = 22
    public static let compactRadius: CGFloat = 16
    public static let pillRadius: CGFloat = 999
    public static let pagePadding: CGFloat = 16
    public static let cardPadding: CGFloat = 16
    public static let itemGap: CGFloat = 12
    public static let sectionGap: CGFloat = 26
}

#if os(iOS)
private struct NoopPanelFillKey: EnvironmentKey {
    static let defaultValue: Color? = nil
}

public extension EnvironmentValues {
    /// Fork: what the panels inside are filled with, in place of the app's own surface. Today sets it, so
    /// the cards it shares with other tabs match its grey.
    var noopPanelFill: Color? {
        get { self[NoopPanelFillKey.self] }
        set { self[NoopPanelFillKey.self] = newValue }
    }
}
#endif

/// Shared card/panel treatment: a solid surface on iOS (where `tint` is not drawn), gradient and soft elevation elsewhere.
/// `tint` is intentionally faint so metric identity never turns the whole card into a coloured tile.
public struct NoopPanelSurface: View {
    public var tint: Color?
    public var cornerRadius: CGFloat
    public var elevated: Bool
    public var surfaceOpacity: Double
    #if os(iOS)
    @Environment(\.noopPanelFill) private var fill
    #else
    @Environment(\.colorScheme) private var scheme
    #endif

    public init(
        tint: Color? = nil,
        cornerRadius: CGFloat = NoopVisualStyle.cardRadius,
        elevated: Bool = false,
        surfaceOpacity: Double = 1
    ) {
        self.tint = tint
        self.cornerRadius = cornerRadius
        self.elevated = elevated
        self.surfaceOpacity = surfaceOpacity
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if os(iOS)
        // Scrolling stacks contain many panels. Layered translucent gradients and blurred shadows
        // multiply their compositing work, so iOS uses one theme-aware fill and a thin tinted rim.
        // This changes decorative depth only; card geometry and the design-system colors stay the same.
        // Fork: cards carry no outline; only a raised panel, which floats over content, keeps a faint one.
        shape
            .fill(fill ?? NoopVisualStyle.surface)
            .overlay(shape.strokeBorder(
                elevated ? NoopVisualStyle.floatingRim : NoopVisualStyle.cardRim,
                lineWidth: 0.8
            ))
            .opacity(surfaceOpacity)
        #else
        shape
            .fill(
                LinearGradient(
                    colors: [NoopVisualStyle.surfaceTop, NoopVisualStyle.surfaceBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay {
                if let tint {
                    shape.fill(
                        LinearGradient(
                            colors: [tint.opacity(0.055), tint.opacity(0.012), .clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            }
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [NoopVisualStyle.borderHighlight.opacity(0.72), NoopVisualStyle.border.opacity(0.52)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.8
                )
            )
            .shadow(
                color: scheme == .dark ? .black.opacity(elevated ? 0.34 : 0.18) : .black.opacity(0.10),
                radius: elevated ? 18 : 9,
                x: 0,
                y: elevated ? 10 : 5
            )
            .opacity(surfaceOpacity)
        #endif
    }
}

/// Shared edge-to-edge chrome for sheet and split-view headers. Unlike a card it has no
/// rounded outline or elevation, but it uses the same top-lit surface ramp and divider token.
public struct NoopChromeSurface: View {
    public init() {}

    public var body: some View {
        LinearGradient(
            colors: [NoopVisualStyle.surfaceTop, NoopVisualStyle.surfaceBottom],
            startPoint: .top,
            endPoint: .bottom
        )
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(NoopVisualStyle.divider)
                .frame(height: 0.5)
        }
    }
}

public extension View {
    func noopPanel(
        tint: Color? = nil,
        cornerRadius: CGFloat = NoopVisualStyle.cardRadius,
        elevated: Bool = false,
        surfaceOpacity: Double = 1
    ) -> some View {
        background {
            NoopPanelSurface(
                tint: tint,
                cornerRadius: cornerRadius,
                elevated: elevated,
                surfaceOpacity: surfaceOpacity
            )
        }
    }
}
