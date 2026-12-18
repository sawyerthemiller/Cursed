import SwiftUI

/// The shape of Compose's `RoundedCornerShape(percent = 50)`.
public typealias PillShape = Capsule

/// Material's press feedback: a layer of the content's colour over the control while it's held,
/// where iOS would dim the whole control instead.
public struct StateLayerStyle<S: Shape>: ButtonStyle {
    let shape: S
    let colour: Color

    public init(_ shape: S, colour: Color) {
        self.shape = shape
        self.colour = colour
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay(shape.fill(colour.opacity(configuration.isPressed ? 0.10 : 0)).animation(.tween(Motion.quickFade), value: configuration.isPressed))
            .contentShape(shape)
    }
}

public extension View {
    /// Makes anything tappable with Material's press layer in `shape` (Compose's `clip(shape).clickable`).
    func materialClickable<S: Shape>(_ shape: S, colour: Color? = nil, action: @escaping () -> Void) -> some View {
        modifier(ClickableModifier(shape: shape, colour: colour, action: action))
    }
}

private struct ClickableModifier<S: Shape>: ViewModifier {
    @Environment(\.leopard) private var scheme
    let shape: S
    let colour: Color?
    let action: () -> Void

    func body(content: Content) -> some View {
        Button(action: action) { content }.buttonStyle(StateLayerStyle(shape, colour: colour ?? scheme.onSurface))
    }
}

/// Material 3's Switch: a 52 by 32 track, and a thumb that's 16 across when off, 24 when on and 28
/// while held, with the colours Compose's `Switch` takes from the scheme.
public struct MaterialSwitch: View {
    @Environment(\.leopard) private var scheme
    @Binding var isOn: Bool
    var enabled: Bool
    @GestureState private var pressed = false

    public init(isOn: Binding<Bool>, enabled: Bool = true) {
        _isOn = isOn
        self.enabled = enabled
    }

    public var body: some View {
        let thumb: CGFloat = pressed ? 28 : (isOn ? 24 : 16)
        let trackOn = enabled ? scheme.primary : scheme.onSurface.opacity(0.12)
        let trackOff = enabled ? scheme.surfaceContainerHighest : scheme.surfaceContainerHighest.opacity(0.12)
        let border = enabled ? scheme.outline : scheme.onSurface.opacity(0.12)
        let thumbOn = enabled ? scheme.onPrimary : scheme.surface
        let thumbOff = enabled ? scheme.outline : scheme.onSurface.opacity(0.38)
        ZStack {
            Capsule().fill(isOn ? trackOn : trackOff)
            Capsule().strokeBorder(isOn ? .clear : border, lineWidth: 2)
            Circle()
                .fill(isOn ? thumbOn : thumbOff)
                .frame(width: thumb, height: thumb)
                .offset(x: isOn ? 10 : -10)
        }
        .frame(width: 52, height: 32)
        // Material's 48 touch target around it.
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .animation(.tween(0.1), value: isOn)
        .animation(.tween(0.1), value: pressed)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($pressed) { _, state, _ in state = true }
                .onEnded { value in
                    guard enabled else { return }
                    // A tap flips it; a drag leaves it on the side it was let go on.
                    if abs(value.translation.width) < 8 { isOn.toggle() } else { isOn = value.translation.width > 0 }
                },
            including: enabled ? .all : .none
        )
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// Material 3's buttons: `Button` (filled), `FilledTonalButton`, `OutlinedButton` and `TextButton`.
public struct MaterialButton<Label: View>: View {
    public enum Kind { case filled, tonal, outlined, text }

    @Environment(\.leopard) private var scheme
    let kind: Kind
    let enabled: Bool
    let height: CGFloat
    let padding: EdgeInsets?
    let fillWidth: Bool
    let action: () -> Void
    let label: Label

    /// `height` is 40 unless said otherwise (the row button's is 36); `padding` replaces Material's
    /// 24 at each side (12 for a text button); `fillWidth` is Compose's `fillMaxWidth()`.
    public init(_ kind: Kind = .filled, enabled: Bool = true, height: CGFloat = 40, padding: EdgeInsets? = nil, fillWidth: Bool = false,
                action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.kind = kind
        self.enabled = enabled
        self.height = height
        self.padding = padding
        self.fillWidth = fillWidth
        self.action = action
        self.label = label()
    }

    public var body: some View {
        let content: Color = {
            guard enabled else { return scheme.onSurface.opacity(0.38) }
            switch kind {
            case .filled: return scheme.onPrimary
            case .tonal: return scheme.onSecondaryContainer
            case .outlined, .text: return scheme.primary
            }
        }()
        let container: Color = {
            switch kind {
            case .filled: return enabled ? scheme.primary : scheme.onSurface.opacity(0.12)
            case .tonal: return enabled ? scheme.secondaryContainer : scheme.onSurface.opacity(0.12)
            case .outlined, .text: return .clear
            }
        }()
        let side: CGFloat = kind == .text ? 12 : 24
        Button(action: action) {
            label
                .leopardType(.labelLarge)
                .foregroundStyle(content)
                .padding(padding ?? EdgeInsets(top: 0, leading: side, bottom: 0, trailing: side))
                .frame(maxWidth: fillWidth ? .infinity : nil)
                .frame(height: height)
                .background(Capsule().fill(container))
                .overlay(kind == .outlined ? Capsule().strokeBorder(enabled ? scheme.outline : scheme.onSurface.opacity(0.12), lineWidth: 1) : nil)
        }
        .buttonStyle(StateLayerStyle(Capsule(), colour: content))
        .disabled(!enabled)
    }
}

public extension MaterialButton where Label == Text {
    init(_ title: String, kind: Kind = .filled, enabled: Bool = true, fillWidth: Bool = false, action: @escaping () -> Void) {
        self.init(kind, enabled: enabled, fillWidth: fillWidth, action: action) { Text(title) }
    }
}

/// Material's `IconButton`: a 40 point round press area in a 48 point slot, around a 24 point icon.
public struct MaterialIconButton: View {
    @Environment(\.leopard) private var scheme
    let icon: MaterialIcon
    let label: String
    let size: CGFloat
    let iconSize: CGFloat
    let colour: Color?
    let action: () -> Void

    public init(_ icon: MaterialIcon, label: String, size: CGFloat = 48, iconSize: CGFloat = 24, colour: Color? = nil, action: @escaping () -> Void) {
        self.icon = icon
        self.label = label
        self.size = size
        self.iconSize = iconSize
        self.colour = colour
        self.action = action
    }

    public var body: some View {
        let tint = colour ?? scheme.onSurfaceVariant
        Button(action: action) {
            icon.icon(iconSize, colour: tint).frame(width: size, height: size)
        }
        .buttonStyle(StateLayerStyle(Circle().inset(by: size > 40 ? (size - 40) / 2 : 0), colour: tint))
        .accessibilityLabel(label)
    }
}

/// Material's indeterminate `CircularProgressIndicator`: an arc that grows and shrinks as it turns.
public struct MaterialProgress: View {
    @Environment(\.leopard) private var scheme
    let size: CGFloat
    let stroke: CGFloat
    let colour: Color?

    public init(size: CGFloat = 40, stroke: CGFloat = 4, colour: Color? = nil) {
        self.size = size
        self.stroke = stroke
        self.colour = colour
    }

    public var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            // Compose's timings: a turn every 1332 ms under the arc's own sweep of that length.
            let cycle = t.truncatingRemainder(dividingBy: 1.332) / 1.332
            let head = Easing.fastOutSlowIn(min(cycle * 2, 1))
            let tail = Easing.fastOutSlowIn(max(cycle * 2 - 1, 0))
            let turn = (t.truncatingRemainder(dividingBy: 6.66) / 6.66) * 5 * 360 + cycle * 286
            Circle()
                .trim(from: 0, to: 1)
                .stroke(.clear)
                .overlay(
                    Circle()
                        .inset(by: stroke / 2)
                        .trim(from: tail * 0.79, to: max(head * 0.79, tail * 0.79 + 0.01))
                        .stroke(colour ?? scheme.primary, style: StrokeStyle(lineWidth: stroke, lineCap: .butt))
                        .rotationEffect(.degrees(turn - 90))
                )
        }
        .frame(width: size, height: size)
    }
}
