import CoreText
import SwiftUI

/// Roboto, the font the Android apps are set in, from the same three files Blankie bundles
/// (regular, medium and bold). iOS has no Roboto of its own, so it's carried here and registered
/// the first time it's asked for. Weights between the three take the nearest one.
public enum Roboto {
    private static let registered: Bool = {
        for name in ["Roboto-Regular", "Roboto-Medium", "Roboto-Bold"] {
            if let url = Bundle.main.url(forResource: name, withExtension: "ttf") {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        return true
    }()

    /// The file for `weight`: regular up to regular, medium for medium and semibold, bold above.
    public static func name(_ weight: Font.Weight) -> String {
        _ = registered
        switch weight {
        case .bold, .heavy, .black: return "Roboto-Bold"
        case .medium, .semibold: return "Roboto-Medium"
        default: return "Roboto-Regular"
        }
    }

    /// Roboto at `size` points, growing with the system's text size as Android's sp does.
    public static func font(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .custom(name(weight), size: size)
    }

    static func uiFont(_ size: CGFloat, weight: Font.Weight = .regular) -> NSFont {
        NSFont(name: name(weight), size: size) ?? .systemFont(ofSize: size)
    }
}

extension NSFont {
    /// What UIFont calls its line height.
    var lineHeight: CGFloat { ascender - descender + leading }
}
