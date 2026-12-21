import AppKit
import SwiftUI

enum Theme {
    static let ink = Color(hex: 0x0D1859)
    static let inkMuted = Color(hex: 0x5A6285)
    static let inkFaint = Color(hex: 0x8A92B2)
    static let brandBlue = Color(hex: 0x2CAADF)
    static let link = Color(hex: 0x1B8FC0)
    static let brandYellow = Color(hex: 0xF9D523)
    static let surface = Color.white
    static let canvas = Color(hex: 0xF6F7FB)
    static let field = Color(hex: 0xECEFF6)
    static let subtle = Color(hex: 0xF1F3F9)
    static let border = Color(hex: 0xE3E7F2)
    static let borderStrong = Color(hex: 0xD5DAEA)
    static let strip = Color(hex: 0x0D1859)
    static let stripButton = Color(hex: 0x1E2C78)
    static let stripLabel = Color(hex: 0x9AA3CC)
    static let online = Color(hex: 0x28C840)
    static let outgoing = Color(hex: 0xE1F3FB)
    static let outgoingBorder = Color(hex: 0xC5E6F5)
    static let selection = Color(hex: 0xE7F5FC)
    static let warnBackground = Color(hex: 0xFEF6CC)
    static let warnInk = Color(hex: 0x6B5600)
    static let overdue = Color(hex: 0xD64545)
    static let overdueBackground = Color(hex: 0xFDECEC)
    static let overdueInk = Color(hex: 0x9B2C2C)
    static let whatsApp = Color(hex: 0x25D366)
    static let previewGround = Color(hex: 0xECE5DD)
    static let previewBubble = Color(hex: 0xD9FDD3)

    static let avatars: [(Color, Color)] = [
        (Color(hex: 0xD7F0FA), Color(hex: 0x1B8FC0)),
        (Color(hex: 0xFDECC2), Color(hex: 0x8A6A12)),
        (Color(hex: 0xE4E0FA), Color(hex: 0x5B4DB7)),
        (Color(hex: 0xD9F5E5), Color(hex: 0x1F8A4C)),
        (Color(hex: 0xFDE4D8), Color(hex: 0xC45C26)),
        (Color(hex: 0xF0DDF3), Color(hex: 0x8E3D8E))
    ]

    static func avatarColors(_ index: Int) -> (Color, Color) {
        avatars[abs(index) % avatars.count]
    }
}

extension Color {
    init(hex: UInt, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

enum AppFont {
    static let listTitle = Font.system(size: 20, weight: .bold)
    static let headerName = Font.system(size: 15, weight: .semibold)
    static let name = Font.system(size: 14, weight: .semibold)
    static let body = Font.system(size: 14, weight: .regular)
    static let control = Font.system(size: 13, weight: .medium)
    static let controlStrong = Font.system(size: 13, weight: .semibold)
    static let meta = Font.system(size: 12, weight: .medium)
    static let group = Font.system(size: 11, weight: .semibold)
}

struct InstacleanMark: View {
    var body: some View {
        Image(nsImage: Self.image)
            .resizable()
            .scaledToFit()
            .accessibilityLabel("Instaclean")
    }

    static var image: NSImage {
        for url in logoURLs {
            if let image = NSImage(contentsOf: url), image.isValid { return image }
        }
        return NSImage(size: NSSize(width: 1, height: 1))
    }

    // Bundle.module calls fatalError when the SwiftPM resource bundle is missing.
    // Packaged apps ship InstacleanLogo.png in Contents/Resources instead.
    private static var logoURLs: [URL] {
        var urls: [URL] = []
        if let packaged = Bundle.main.url(forResource: "InstacleanLogo", withExtension: "png") {
            urls.append(packaged)
        }
        if let bundled = resourceBundle?.url(forResource: "InstacleanLogo", withExtension: "png") {
            urls.append(bundled)
        }
        return urls
    }

    private static var resourceBundle: Bundle? {
        let name = "InstacleanChat_InstacleanChat.bundle"
        let directories = [
            Bundle.main.resourceURL,
            Bundle.main.bundleURL,
            Bundle.main.executableURL?.deletingLastPathComponent(),
            Bundle(for: BundleToken.self).resourceURL,
            Bundle(for: BundleToken.self).bundleURL
        ]
        for directory in directories.compactMap({ $0 }) {
            if let bundle = Bundle(url: directory.appendingPathComponent(name)) {
                return bundle
            }
        }
        return nil
    }
}

private final class BundleToken {}

struct MarkTile: View {
    var side: CGFloat = 28
    var corner: CGFloat = 7

    var body: some View {
        InstacleanMark()
            .padding(side * 0.16)
            .frame(width: side, height: side)
            .background(.white, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 8, y: 3)
    }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let rows = pack(subviews, maxWidth: width)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in pack(subviews, maxWidth: bounds.width) {
            var x = bounds.minX
            for item in row.items {
                item.view.place(
                    at: CGPoint(x: x, y: y),
                    proposal: ProposedViewSize(item.size)
                )
                x += item.size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Item {
        var view: LayoutSubview
        var size: CGSize
    }
    private struct Row {
        var items: [Item]
        var height: CGFloat
    }

    private func pack(_ subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current: [Item] = []
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            let next = rowWidth == 0 ? size.width : rowWidth + spacing + size.width
            if next > maxWidth, !current.isEmpty {
                rows.append(Row(items: current, height: rowHeight))
                current = []
                rowWidth = 0
                rowHeight = 0
            }
            current.append(Item(view: view, size: size))
            rowWidth = rowWidth == 0 ? size.width : rowWidth + spacing + size.width
            rowHeight = max(rowHeight, size.height)
        }
        if !current.isEmpty { rows.append(Row(items: current, height: rowHeight)) }
        return rows
    }
}

struct InkButtonStyle: ButtonStyle {
    var fill: Color = Theme.ink
    var foreground: Color = .white

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.controlStrong)
            .foregroundStyle(foreground)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(fill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.control)
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Theme.borderStrong, lineWidth: 1)
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct IconButtonStyle: ButtonStyle {
    var side: CGFloat = 30

    func makeBody(configuration: Configuration) -> some View {
        IconButtonBody(configuration: configuration, side: side)
    }
}

private struct IconButtonBody: View {
    let configuration: ButtonStyleConfiguration
    var side: CGFloat
    @State private var hover = false

    var body: some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.ink)
            .frame(width: side, height: side)
            .background(
                hover ? Theme.border : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.85 : 1)
            .onHover { hover = $0 }
    }
}

struct PulseFlash: ViewModifier {
    var active: Bool
    @State private var dimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(active && !reduceMotion && dimmed ? 0.28 : 1)
            .onAppear { start() }
            .onChange(of: active) { _, _ in start() }
    }

    private func start() {
        dimmed = false
        guard active, !reduceMotion else { return }
        withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
            dimmed = true
        }
    }
}

extension View {
    func pulseFlash(_ active: Bool) -> some View {
        modifier(PulseFlash(active: active))
    }
}

struct PillButtonStyle: ButtonStyle {
    var selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.meta)
            .foregroundStyle(selected ? Color.white : Theme.ink)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(selected ? Theme.ink : Color.white, in: Capsule())
            .overlay(Capsule().stroke(selected ? Color.clear : Theme.borderStrong, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

func listClock(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) {
        return date.formatted(
            Date.FormatStyle(date: nil, time: .shortened)
                .hour(.twoDigits(amPM: .omitted))
                .minute(.twoDigits)
        )
    }
    if calendar.isDateInYesterday(date) { return "Yesterday" }
    if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: .now)).day,
       days < 7 {
        return date.formatted(.dateTime.weekday(.abbreviated))
    }
    return date.formatted(.dateTime.day().month(.abbreviated))
}

func bubbleClock(_ date: Date) -> String {
    date.formatted(
        Date.FormatStyle(date: nil, time: .shortened)
            .hour(.twoDigits(amPM: .omitted))
            .minute(.twoDigits)
    )
}

func personInitials(_ name: String) -> String {
    switch name {
    case "Amara": return "AO"
    case "Marta": return "MS"
    case "Kofi": return "KA"
    case "Elena": return "EP"
    default: break
    }
    let parts = name.split(whereSeparator: { $0 == " " || $0 == "." }).filter { !$0.isEmpty }
    let letters = parts.prefix(2).compactMap(\.first)
    if letters.count >= 2 {
        return letters.map { String($0) }.joined().uppercased()
    }
    let compact = name.filter(\.isLetter)
    let fallback = compact.isEmpty ? "IC" : String(compact.prefix(2))
    return fallback.uppercased()
}

func avatarIndex(for name: String) -> Int {
    let total = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
    return total % Theme.avatars.count
}
