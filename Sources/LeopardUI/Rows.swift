import SwiftUI

/// Blankie's switch row, as Copycat has it: a title, an optional description under it, and the
/// switch at the end. A row that can't be changed (`enabled` false) takes the unavailable look:
/// the title fades, the description stays readable, and the switch greys out.
public struct SwitchRow: View {
    @Environment(\.leopard) private var scheme
    let title: String
    let description: String?
    @Binding var checked: Bool
    let enabled: Bool

    public init(title: String, description: String? = nil, checked: Binding<Bool>, enabled: Bool = true) {
        self.title = title
        self.description = description
        _checked = checked
        self.enabled = enabled
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).leopardType(.titleMedium).foregroundStyle(enabled ? scheme.onSurface : scheme.onSurface.opacity(0.38))
                if let description {
                    Text(description).leopardType(.bodySmall).foregroundStyle(scheme.onSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            MaterialSwitch(isOn: $checked, enabled: enabled)
        }
        .padding(.vertical, 8)
    }
}

/// A row with a title, a line about it, and a slider from one end to the other.
public struct SliderRow: View {
    @Environment(\.leopard) private var scheme
    let title: String
    let description: String?
    let ends: (String, String)
    @Binding var value: Double
    let enabled: Bool

    public init(title: String, description: String? = nil, ends: (String, String), value: Binding<Double>, enabled: Bool = true) {
        self.title = title
        self.description = description
        self.ends = ends
        _value = value
        self.enabled = enabled
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).leopardType(.titleMedium).foregroundStyle(enabled ? scheme.onSurface : scheme.onSurface.opacity(0.38))
            if let description {
                Text(description).leopardType(.bodySmall).foregroundStyle(scheme.onSurfaceVariant)
            }
            Slider(value: $value, in: 0...1).tint(scheme.primary).disabled(!enabled).padding(.top, 4)
            HStack {
                Text(ends.0)
                Spacer()
                Text(ends.1)
            }
            .leopardType(.bodySmall).foregroundStyle(scheme.onSurfaceVariant)
        }
        .padding(.vertical, 8)
    }
}

/// A row with a title, a line about it, and a dropdown on the right: a tonal
/// pill showing the choice, opening a menu of them in named groups.
public struct DropdownRow<Choice: Hashable>: View {
    @Environment(\.leopard) private var scheme
    let title: String
    let description: String?
    let groups: [(String, [(Choice, String)])]
    @Binding var chosen: Choice
    let enabled: Bool

    public init(title: String, description: String? = nil, groups: [(String, [(Choice, String)])], chosen: Binding<Choice>, enabled: Bool = true) {
        self.title = title
        self.description = description
        self.groups = groups
        _chosen = chosen
        self.enabled = enabled
    }

    private var label: String { groups.flatMap(\.1).first { $0.0 == chosen }?.1 ?? "" }

    public var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Text(title).leopardType(.titleMedium).foregroundStyle(enabled ? scheme.onSurface : scheme.onSurface.opacity(0.38))
                if let description {
                    Text(description).leopardType(.bodySmall).foregroundStyle(scheme.onSurfaceVariant)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                ForEach(groups, id: \.0) { name, choices in
                    let picker = Picker(name, selection: $chosen) {
                        ForEach(choices, id: \.0) { choice, label in Text(label).tag(choice) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    if name.isEmpty { picker } else { Section(name) { picker } }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(label)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .leopardType(.labelLarge)
            .foregroundStyle(enabled ? scheme.onSecondaryContainer : scheme.onSurface.opacity(0.38))
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Capsule().fill(enabled ? scheme.secondaryContainer : scheme.onSurface.opacity(0.12)))
            .disabled(!enabled)
        }
        .padding(.vertical, 8)
    }
}

/// The phone app's inline row button (its Call button): a 36 point pill with an 18 point icon and
/// the word in sentence case, filled for the row's main action and tonal for another.
public struct RowButton: View {
    let label: String
    let icon: MaterialIcon
    let filled: Bool
    let enabled: Bool
    let action: () -> Void

    public init(_ label: String, icon: MaterialIcon, filled: Bool = true, enabled: Bool = true, action: @escaping () -> Void) {
        self.label = label
        self.icon = icon
        self.filled = filled
        self.enabled = enabled
        self.action = action
    }

    public var body: some View {
        MaterialButton(filled ? .filled : .tonal, enabled: enabled, height: 36,
                       padding: EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 14), action: action) {
            HStack(spacing: 6) {
                icon.icon(18)
                Text(label)
            }
        }
    }
}

/// A one-line pointer at the top of a screen: an icon (a pointing finger unless `icon` says
/// otherwise), then the tip. Tapping it runs `onClick`, when given, e.g. to open the screen the tip
/// talks about.
public struct ScreenTip: View {
    @Environment(\.leopard) private var scheme
    let text: String
    let icon: MaterialIcon
    let onClick: (() -> Void)?

    public init(_ text: String, icon: MaterialIcon = .touchApp, onClick: (() -> Void)? = nil) {
        self.text = text
        self.icon = icon
        self.onClick = onClick
    }

    public var body: some View {
        let row = HStack(spacing: 12) {
            icon.icon(22, colour: scheme.onSurfaceVariant)
            // As many lines as the tip needs: it's never cut short.
            Text(text).leopardType(.bodySmall).foregroundStyle(scheme.onSurfaceVariant).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        if let onClick {
            row.materialClickable(RoundedRectangle(cornerRadius: 8), action: onClick)
        } else {
            row
        }
    }
}

/// Blankie's red card for something a screen needs that's missing: a bold title, why it's needed,
/// and a button to put it right.
public struct WarningCard: View {
    @Environment(\.leopard) private var scheme
    let title: String
    let message: String
    let buttonLabel: String
    let action: () -> Void

    public init(title: String, message: String, buttonLabel: String, action: @escaping () -> Void) {
        self.title = title
        self.message = message
        self.buttonLabel = buttonLabel
        self.action = action
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).leopardType(.titleSmall, weight: .bold)
            Spacer().frame(height: 4)
            Text(message).leopardType(.bodySmall)
            Spacer().frame(height: 12)
            MaterialButton(buttonLabel, action: action)
        }
        .foregroundStyle(scheme.onErrorContainer)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(scheme.errorContainer))
    }
}

/// A full-bleed divider between sections of a settings page, with a little room either side.
public struct SectionDivider: View {
    @Environment(\.leopard) private var scheme

    public init() {}

    public var body: some View {
        Rectangle().fill(scheme.outlineVariant).frame(height: 1)
            // Out past the page's margins to the screen's edges.
            .padding(.horizontal, -1000)
            .padding(.vertical, 8)
    }
}

/// Text pressed into the page behind the content: two low-contrast copies offset in opposite
/// directions read as a shape pressed into the background rather than text drawn on top of it.
/// Each time `trigger` changes (the screen coming into view) the copies spring out from under the
/// face with a little bounce.
public struct EmbossedText: View {
    @Environment(\.leopard) private var scheme
    let text: String
    let size: CGFloat
    let trigger: Int
    @State private var spread: CGFloat = 0

    /// How far the copies sit from the face once in place.
    private let depth: CGFloat = 2

    public init(_ text: String, size: CGFloat = 120, trigger: Int = 0) {
        self.text = text
        self.size = size
        self.trigger = trigger
    }

    public var body: some View {
        // A faint white highlight vanishes on a near-white background, so light mode needs it
        // opaque to stand out by roughly the same amount as the dark-mode highlight does.
        let highlight = scheme.isDark ? Color.white.opacity(0.07) : Color.white
        ZStack {
            face.foregroundStyle(highlight).offset(x: -depth * spread, y: -depth * spread).opacity(min(max(spread, 0), 1))
            face.foregroundStyle(scheme.onSurface.opacity(0.10)).offset(x: depth * spread, y: depth * spread).opacity(min(max(spread, 0), 1))
            face.foregroundStyle(scheme.onSurface.opacity(0.06))
        }
        .task(id: trigger) {
            spread = 0
            // Partway into the page's own fade-in (300 ms), so the pop is already going as it appears.
            try? await Task.sleep(seconds: Double(150) / 1000)
            // Compose's medium-bouncy, very-low-stiffness spring.
            withAnimation(.interpolatingSpring(mass: 1, stiffness: 50, damping: 7.07)) { spread = 1 }
        }
    }

    private var face: some View {
        Text(text).font(Roboto.font(size, weight: .black)).lineLimit(1).fixedSize()
    }
}
