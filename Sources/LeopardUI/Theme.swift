import SwiftUI

/// Material 3's colour roles, as the Kotlin Leopard UI reads them from `MaterialTheme.colorScheme`.
/// iOS has no Material You, so an app fills this from its accent (the Leopard account's colour) or
/// takes the Material baseline.
public struct LeopardScheme: Equatable, Sendable {
    public var primary, onPrimary, primaryContainer, onPrimaryContainer: Color
    public var secondary, onSecondary, secondaryContainer, onSecondaryContainer: Color
    public var background, onBackground, surface, onSurface: Color
    public var surfaceVariant, onSurfaceVariant: Color
    public var outline, outlineVariant: Color
    public var error, onError, errorContainer, onErrorContainer: Color
    public var surfaceContainerLowest, surfaceContainerLow, surfaceContainer: Color
    public var surfaceContainerHigh, surfaceContainerHighest: Color
    public var isDark: Bool

    public init(
        primary: Color, onPrimary: Color, primaryContainer: Color, onPrimaryContainer: Color,
        secondary: Color, onSecondary: Color, secondaryContainer: Color, onSecondaryContainer: Color,
        background: Color, onBackground: Color, surface: Color, onSurface: Color,
        surfaceVariant: Color, onSurfaceVariant: Color, outline: Color, outlineVariant: Color,
        error: Color, onError: Color, errorContainer: Color, onErrorContainer: Color,
        surfaceContainerLowest: Color, surfaceContainerLow: Color, surfaceContainer: Color,
        surfaceContainerHigh: Color, surfaceContainerHighest: Color, isDark: Bool
    ) {
        self.primary = primary; self.onPrimary = onPrimary
        self.primaryContainer = primaryContainer; self.onPrimaryContainer = onPrimaryContainer
        self.secondary = secondary; self.onSecondary = onSecondary
        self.secondaryContainer = secondaryContainer; self.onSecondaryContainer = onSecondaryContainer
        self.background = background; self.onBackground = onBackground
        self.surface = surface; self.onSurface = onSurface
        self.surfaceVariant = surfaceVariant; self.onSurfaceVariant = onSurfaceVariant
        self.outline = outline; self.outlineVariant = outlineVariant
        self.error = error; self.onError = onError
        self.errorContainer = errorContainer; self.onErrorContainer = onErrorContainer
        self.surfaceContainerLowest = surfaceContainerLowest; self.surfaceContainerLow = surfaceContainerLow
        self.surfaceContainer = surfaceContainer
        self.surfaceContainerHigh = surfaceContainerHigh; self.surfaceContainerHighest = surfaceContainerHighest
        self.isDark = isDark
    }

    /// Material 3's baseline scheme, what Compose's `lightColorScheme()` and `darkColorScheme()` give.
    public static func baseline(dark: Bool) -> LeopardScheme {
        dark ? LeopardScheme(
            primary: hex(0xD0BCFF), onPrimary: hex(0x381E72), primaryContainer: hex(0x4F378B), onPrimaryContainer: hex(0xEADDFF),
            secondary: hex(0xCCC2DC), onSecondary: hex(0x332D41), secondaryContainer: hex(0x4A4458), onSecondaryContainer: hex(0xE8DEF8),
            background: hex(0x141218), onBackground: hex(0xE6E0E9), surface: hex(0x141218), onSurface: hex(0xE6E0E9),
            surfaceVariant: hex(0x49454F), onSurfaceVariant: hex(0xCAC4D0), outline: hex(0x938F99), outlineVariant: hex(0x49454F),
            error: hex(0xF2B8B5), onError: hex(0x601410), errorContainer: hex(0x8C1D18), onErrorContainer: hex(0xF9DEDC),
            surfaceContainerLowest: hex(0x0F0D13), surfaceContainerLow: hex(0x1D1B20), surfaceContainer: hex(0x211F26),
            surfaceContainerHigh: hex(0x2B2930), surfaceContainerHighest: hex(0x36343B), isDark: true
        ) : LeopardScheme(
            primary: hex(0x6750A4), onPrimary: hex(0xFFFFFF), primaryContainer: hex(0xEADDFF), onPrimaryContainer: hex(0x21005D),
            secondary: hex(0x625B71), onSecondary: hex(0xFFFFFF), secondaryContainer: hex(0xE8DEF8), onSecondaryContainer: hex(0x1D192B),
            background: hex(0xFEF7FF), onBackground: hex(0x1D1B20), surface: hex(0xFEF7FF), onSurface: hex(0x1D1B20),
            surfaceVariant: hex(0xE7E0EC), onSurfaceVariant: hex(0x49454F), outline: hex(0x79747E), outlineVariant: hex(0xCAC4D0),
            error: hex(0xB3261E), onError: hex(0xFFFFFF), errorContainer: hex(0xF9DEDC), onErrorContainer: hex(0x410E0B),
            surfaceContainerLowest: hex(0xFFFFFF), surfaceContainerLow: hex(0xF7F2FA), surfaceContainer: hex(0xF3EDF7),
            surfaceContainerHigh: hex(0xECE6F0), surfaceContainerHighest: hex(0xE6E0E9), isDark: false
        )
    }

    private static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

private struct LeopardSchemeKey: EnvironmentKey {
    static let defaultValue = LeopardScheme.baseline(dark: false)
}

public extension EnvironmentValues {
    /// The colour scheme Leopard UI's components draw with (Compose's `MaterialTheme.colorScheme`).
    var leopard: LeopardScheme {
        get { self[LeopardSchemeKey.self] }
        set { self[LeopardSchemeKey.self] = newValue }
    }
}

public extension View {
    /// Installs the scheme for everything inside, with its text and background colours, as
    /// Compose's `MaterialTheme { Surface(color = background) { … } }` does. `scheme` is given the
    /// system's light or dark setting and returns the colours for it; nil means Material's baseline.
    func leopardTheme(_ scheme: ((_ dark: Bool) -> LeopardScheme)? = nil) -> some View {
        modifier(LeopardThemeModifier(scheme: scheme))
    }
}

private struct LeopardThemeModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let scheme: ((Bool) -> LeopardScheme)?

    func body(content: Content) -> some View {
        let dark = colorScheme == .dark
        let s = scheme?(dark) ?? .baseline(dark: dark)
        content
            .environment(\.leopard, s)
            .foregroundStyle(s.onSurface)
            .tint(s.primary)
            .background(s.background.ignoresSafeArea())
    }
}

/// Material 3's type scale at the sizes, weights and letter spacing Compose uses, in Roboto.
public enum LeopardType {
    case displayMedium, displaySmall, headlineSmall, titleLarge, titleMedium, titleSmall
    case bodyLarge, bodyMedium, bodySmall, labelLarge, labelMedium

    var size: CGFloat {
        switch self {
        case .displayMedium: 45
        case .displaySmall: 36
        case .headlineSmall: 24
        case .titleLarge: 22
        case .titleMedium, .bodyLarge: 16
        case .titleSmall, .bodyMedium, .labelLarge: 14
        case .bodySmall, .labelMedium: 12
        }
    }

    var lineHeight: CGFloat {
        switch self {
        case .displayMedium: 52
        case .displaySmall: 44
        case .headlineSmall: 32
        case .titleLarge: 28
        case .titleMedium, .bodyLarge: 24
        case .titleSmall, .bodyMedium, .labelLarge: 20
        case .bodySmall, .labelMedium: 16
        }
    }

    var weight: Font.Weight {
        switch self {
        case .titleMedium, .titleSmall, .labelLarge, .labelMedium: .medium
        default: .regular
        }
    }

    var tracking: CGFloat {
        switch self {
        case .titleMedium: 0.15
        case .titleSmall, .labelLarge: 0.1
        case .bodyLarge, .labelMedium: 0.5
        case .bodyMedium: 0.25
        case .bodySmall: 0.4
        default: 0
        }
    }
}

public extension View {
    /// Sets text in a Material type style, optionally in another weight (Compose's `fontWeight =`).
    func leopardType(_ style: LeopardType, weight: Font.Weight? = nil) -> some View {
        let font = Roboto.uiFont(style.size, weight: weight ?? style.weight)
        // Material's line height, as extra room between and around lines.
        let extra = max(0, style.lineHeight - font.lineHeight)
        return self
            .font(Roboto.font(style.size, weight: weight ?? style.weight))
            .modifier(Tracking(amount: style.tracking))
            .lineSpacing(extra)
            .padding(.vertical, extra / 2)
    }
}

/// Letter spacing, which views only take from macOS 13. On 12 the text is a touch tighter.
private struct Tracking: ViewModifier {
    let amount: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 13, *) { content.tracking(amount) } else { content }
    }
}

/// Blankie's shared timings: the same kind of move takes the same time everywhere.
public enum Motion {
    /// Something small fading, either way.
    public static let quickFade = 0.15
    /// A panel, backdrop or piece of content fading in.
    public static let fade = 0.2
    /// A panel sliding into place, or content moving, expanding or crossfading.
    public static let move = 0.3
}

public extension Animation {
    /// Compose's `tween(ms)` with its default easing (FastOutSlowIn).
    static func tween(_ seconds: Double) -> Animation { .timingCurve(0.4, 0, 0.2, 1, duration: seconds) }
}

/// Compose's easings, for moves drawn frame by frame.
enum Easing {
    static func fastOutSlowIn(_ t: Double) -> Double { bezier(t, 0.4, 0, 0.2, 1) }
    static func linearOutSlowIn(_ t: Double) -> Double { bezier(t, 0, 0, 0.2, 1) }

    /// y on the cubic through (0,0), (x1,y1), (x2,y2), (1,1) at x = t.
    private static func bezier(_ t: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        func at(_ u: Double, _ a: Double, _ b: Double) -> Double { 3 * a * u * (1 - u) * (1 - u) + 3 * b * u * u * (1 - u) + u * u * u }
        var lo = 0.0, hi = 1.0
        for _ in 0..<24 {
            let mid = (lo + hi) / 2
            if at(mid, x1, x2) < t { lo = mid } else { hi = mid }
        }
        return at((lo + hi) / 2, y1, y2)
    }
}

/// Compose's `lerp` between two colours.
func blend(_ a: Color, _ b: Color, _ t: Double) -> Color {
    let x = NSColor(a).usingColorSpace(.sRGB) ?? .black, y = NSColor(b).usingColorSpace(.sRGB) ?? .black
    var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
    var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
    x.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
    y.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
    let k = CGFloat(min(max(t, 0), 1))
    return Color(red: r1 + (r2 - r1) * k, green: g1 + (g2 - g1) * k, blue: b1 + (b2 - b1) * k, opacity: a1 + (a2 - a1) * k)
}
