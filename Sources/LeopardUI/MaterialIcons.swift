import SwiftUI

/// Material's icons as the Kotlin uses them (`Icons.Filled.…`), drawn from the same path data on
/// the same 24 by 24 grid, so the app doesn't swap in iOS symbols that look different.
public struct MaterialIcon: Shape, Sendable {
    public let pathData: String

    public init(_ pathData: String) { self.pathData = pathData }

    public func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        return VectorPath.parse(pathData)
            .applying(CGAffineTransform(scaleX: scale, y: scale))
            .offsetBy(dx: rect.minX + (rect.width - 24 * scale) / 2, dy: rect.minY + (rect.height - 24 * scale) / 2)
    }

    public static let search = MaterialIcon("M15.5 14h-.79l-.28-.27C15.41 12.59 16 11.11 16 9.5 16 5.91 13.09 3 9.5 3S3 5.91 3 9.5 5.91 16 9.5 16c1.61 0 3.09-.59 4.23-1.57l.27.28v.79l5 4.99L20.49 19l-4.99-5zm-6 0C7.01 14 5 11.99 5 9.5S7.01 5 9.5 5 14 7.01 14 9.5 11.99 14 9.5 14z")
    public static let close = MaterialIcon("M19 6.41L17.59 5 12 10.59 6.41 5 5 6.41 10.59 12 5 17.59 6.41 19 12 13.41 17.59 19 19 17.59 13.41 12z")
    public static let code = MaterialIcon("M9.4 16.6L4.8 12l4.6-4.6L8 6l-6 6 6 6 1.4-1.4zm5.2 0l4.6-4.6-4.6-4.6L16 6l6 6-6 6-1.4-1.4z")
    public static let playArrow = MaterialIcon("M8 5v14l11-7z")
    public static let pause = MaterialIcon("M6 19h4V5H6v14zm8-14v14h4V5h-4z")
    public static let arrowBack = MaterialIcon("M20 11H7.83l5.59-5.59L12 4l-8 8 8 8 1.41-1.41L7.83 13H20v-2z")
    public static let bolt = MaterialIcon("M11 21h-1l1-7H7.5c-.58 0-.57-.32-.38-.66.19-.34.05-.08.07-.12C8.48 10.94 10.42 7.54 13 3h1l-1 7h3.5c.49 0 .56.33.47.51l-.07.15C12.96 17.55 11 21 11 21z")
    public static let check = MaterialIcon("M9 16.17L4.83 12l-1.42 1.41L9 19 21 7l-1.41-1.41z")
    public static let starBorder = MaterialIcon("M22 9.24l-7.19-.62L12 2 9.19 8.63 2 9.24l5.46 4.73L5.82 21 12 17.27 18.18 21l-1.63-7.03L22 9.24zM12 15.4l-3.76 2.27 1-4.28-3.32-2.88 4.38-.38L12 6.1l1.71 4.04 4.38.38-3.32 2.88 1 4.28L12 15.4z")
    public static let info = MaterialIcon("M12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10S17.52 2 12 2zm1 15h-2v-6h2v6zm0-8h-2V7h2v2z")
    public static let checklist = MaterialIcon("M22 7h-9v2h9V7zm0 8h-9v2h9v-2zM5.54 11L2 7.46l1.41-1.41 2.12 2.12 4.24-4.24 1.41 1.41L5.54 11zm0 8L2 15.46l1.41-1.41 2.12 2.12 4.24-4.24 1.41 1.41L5.54 19z")
    public static let touchApp = MaterialIcon("M9 11.24V7.5C9 6.12 10.12 5 11.5 5S14 6.12 14 7.5v3.74c1.21-.81 2-2.18 2-3.74C16 5.01 13.99 3 11.5 3S7 5.01 7 7.5c0 1.56.79 2.93 2 3.74zm9.84 4.63l-4.54-2.26c-.17-.07-.35-.11-.54-.11H13v-6c0-.83-.67-1.5-1.5-1.5S10 6.67 10 7.5v10.74l-3.43-.72c-.08-.01-.15-.03-.24-.03-.31 0-.59.13-.79.33l-.79.8 4.94 4.94c.27.27.65.44 1.06.44h6.79c.75 0 1.33-.55 1.44-1.28l.75-5.27c.01-.07.02-.14.02-.2 0-.62-.38-1.16-.91-1.38z")
    public static let questionMark = MaterialIcon("M11.07 12.85c.77-1.39 2.25-2.21 3.11-3.44.91-1.29.4-3.7-2.18-3.7-1.69 0-2.52 1.28-2.87 2.34L6.54 6.96C7.25 4.83 9.18 3 11.99 3c2.35 0 3.96 1.07 4.78 2.41.7 1.15 1.11 3.3.03 4.9-1.2 1.77-2.35 2.31-2.97 3.45-.25.46-.35.76-.35 2.24h-2.89c-.01-.78-.13-2.05.48-3.15zM14 20c0 1.1-.9 2-2 2s-2-.9-2-2 .9-2 2-2 2 .9 2 2z")
    public static let highQuality = MaterialIcon("M19 4H5c-1.11 0-2 .9-2 2v12c0 1.1.89 2 2 2h14c1.1 0 2-.9 2-2V6c0-1.1-.9-2-2-2zm-8 11H9.5v-2h-2v2H6V9h1.5v2.5h2V9H11v6zm7-1c0 .55-.45 1-1 1h-.75v1.5h-1.5V15H14c-.55 0-1-.45-1-1v-4c0-.55.45-1 1-1h3c.55 0 1 .45 1 1v4zm-3.5-.5h2v-3h-2v3z")
    public static let stop = MaterialIcon("M6 6h12v12H6z")
    public static let refresh = MaterialIcon("M17.65 6.35C16.2 4.9 14.21 4 12 4c-4.42 0-7.99 3.58-7.99 8s3.57 8 7.99 8c3.73 0 6.84-2.55 7.73-6h-2.08c-.82 2.33-3.04 4-5.65 4-3.31 0-6-2.69-6-6s2.69-6 6-6c1.66 0 3.14.69 4.22 1.78L13 11h7V4l-2.35 2.35z")
    /// Serious's satellite, beaming two waves: its Listen tab. Drawn for the Android app; here its
    /// tiny rounded corners are straight, its dish is drawn in curves and its waves are filled bands.
    public static let satellite = MaterialIcon("M6.97,9.67 L9.66,6.98 L11.21,6.98 L13.9,9.67 L13.9,11.23 L11.21,13.91 L9.66,13.91 L6.97,11.23 L6.97,9.67 Z M6.65,13.31 L7.85,12.11 L8.77,13.03 L7.57,14.23 Z M12.1,7.87 L13.3,6.67 L14.22,7.58 L13.02,8.79 Z M3.58,13.49 L4.95,12.11 L5.45,12.11 L8.77,15.43 L8.77,15.93 L7.39,17.31 L6.9,17.31 L3.58,13.98 L3.58,13.49 Z M1.21,15.86 L2.59,14.48 L3.08,14.48 L6.4,17.8 L6.4,18.3 L5.03,19.68 L4.53,19.68 L1.21,16.35 L1.21,15.86 Z M12.1,4.97 L13.48,3.59 L13.97,3.59 L17.29,6.91 L17.29,7.41 L15.91,8.79 L15.42,8.79 L12.1,5.46 L12.1,4.97 Z M14.47,2.6 L15.84,1.22 L16.34,1.22 L19.66,4.54 L19.66,5.04 L18.28,6.42 L17.79,6.42 L14.47,3.09 L14.47,2.6 Z M12.1,13.03 L13.02,12.11 L13.79,12.89 L12.87,13.81 Z M13.12,17.24 C11.99,16.11 11.99,14.27 13.12,13.14 C14.25,12.01 16.09,12.01 17.22,13.14 Z M19.9,15.6 Q19.9,19.9 15.6,19.9 L15.5,18.8 Q18.8,18.8 18.8,15.5 Z M22.5,15.8 Q22.5,22.5 15.8,22.5 L15.7,21.4 Q21.4,21.4 21.4,15.7 Z")
    public static let openInNew = MaterialIcon("M19 19H5V5h7V3H5c-1.11 0-2 .9-2 2v14c0 1.1.89 2 2 2h14c1.1 0 2-.9 2-2v-7h-2v7zM14 3v2h3.59l-9.83 9.83 1.41 1.41L19 6.41V10h2V3h-7z")
}

public extension MaterialIcon {
    /// The icon filled in `colour` at `size` points square (Compose's `Icon(…, Modifier.size(size))`).
    func icon(_ size: CGFloat = 24, colour: Color? = nil) -> some View {
        Group {
            if let colour { fill(colour, style: FillStyle(eoFill: false)) } else { fill(style: FillStyle(eoFill: false)) }
        }
        .frame(width: size, height: size)
    }
}

/// Reads SVG path data (what Android's vector drawables and Material's icons are written in):
/// M, L, H, V, C, S, Q and Z, absolute and relative. Arcs aren't needed by any icon here.
enum VectorPath {
    private static var cache: [String: Path] = [:]
    private static let lock = NSLock()

    static func parse(_ data: String) -> Path {
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[data] { return hit }
        let path = build(data)
        cache[data] = path
        return path
    }

    private static func build(_ data: String) -> Path {
        var path = Path()
        var numbers: [CGFloat] = []
        var command: Character = " "
        var current = CGPoint.zero, start = CGPoint.zero
        var lastControl: CGPoint?
        let chars = Array(data)
        var i = 0

        func flush() {
            var n = numbers[...]
            func take() -> CGFloat { n.popFirst() ?? 0 }
            let relative = command.isLowercase
            func point() -> CGPoint {
                let x = take(), y = take()
                return relative ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
            }
            var first = true
            repeat {
                switch command.uppercased() {
                case "M":
                    let p = point()
                    if first { path.move(to: p); start = p } else { path.addLine(to: p) }
                    current = p; lastControl = nil
                case "L":
                    current = point(); path.addLine(to: current); lastControl = nil
                case "H":
                    let x = take(); current.x = relative ? current.x + x : x; path.addLine(to: current); lastControl = nil
                case "V":
                    let y = take(); current.y = relative ? current.y + y : y; path.addLine(to: current); lastControl = nil
                case "C":
                    let c1 = point(), c2 = point(), end = point()
                    path.addCurve(to: end, control1: c1, control2: c2); current = end; lastControl = c2
                case "S":
                    let c1 = lastControl.map { CGPoint(x: 2 * current.x - $0.x, y: 2 * current.y - $0.y) } ?? current
                    let c2 = point(), end = point()
                    path.addCurve(to: end, control1: c1, control2: c2); current = end; lastControl = c2
                case "Q":
                    let c = point(), end = point()
                    path.addQuadCurve(to: end, control: c); current = end; lastControl = nil
                case "Z":
                    path.closeSubpath(); current = start; lastControl = nil
                default: n = []
                }
                first = false
            } while !n.isEmpty
            numbers = []
        }

        while i < chars.count {
            let c = chars[i]
            if c.isLetter, c != "e", c != "E" {
                if command != " " { flush() }
                command = c
                i += 1
            } else if c == "-" || c == "." || c.isNumber {
                var j = i
                var seenDot = false
                if chars[j] == "-" { j += 1 }
                while j < chars.count {
                    let d = chars[j]
                    if d.isNumber { j += 1 } else if d == ".", !seenDot { seenDot = true; j += 1 } else { break }
                }
                numbers.append(CGFloat(Double(String(chars[i..<j])) ?? 0))
                i = j
            } else {
                i += 1
            }
        }
        if command != " " { flush() }
        return path
    }
}
