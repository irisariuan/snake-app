#if canImport(SwiftUI)
import Accessibility
import SwiftUI

// The pairing icons on the Mac's and the iPhone's screens, as pictures.
// Their names, and those of the colours, are for screen readers; only icons
// to compare with an older version show theirs.

extension PairingIcon {
    /// The icon at a size in points, as a template image: SwiftUI paints it
    /// in the foreground colour, like the protocol icons.
    public func image(size: CGFloat = 32) -> Image {
        let scale = size / 32
        let parts = shapes.map { ($0.paint, $0.steps) }
        return Image(size: CGSize(width: size, height: size), label: Text(name)) { context in
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * scale, y: y * scale) }
            for (paint, steps) in parts {
                var path = Path()
                for step in steps {
                    switch step {
                    case let .move(x, y): path.move(to: p(x, y))
                    case let .line(x, y): path.addLine(to: p(x, y))
                    case let .quad(cx, cy, x, y): path.addQuadCurve(to: p(x, y), control: p(cx, cy))
                    case let .cubic(ax, ay, bx, by, x, y): path.addCurve(to: p(x, y), control1: p(ax, ay), control2: p(bx, by))
                    case .close: path.closeSubpath()
                    }
                }
                switch paint {
                case .evenOdd: context.fill(path, with: .color(.black), style: FillStyle(eoFill: true))
                case .nonZero: context.fill(path, with: .color(.black))
                case .stroke(let width):
                    context.stroke(path, with: .color(.black),
                                   style: StrokeStyle(lineWidth: width * scale, lineCap: .round, lineJoin: .round))
                }
            }
        }
        .renderingMode(.template)
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 0xff) / 255, green: Double(rgb >> 8 & 0xff) / 255, blue: Double(rgb & 0xff) / 255)
    }
}

/// An icon on its tile, as large as there is room: in its colour, with that
/// colour's mark in the corner, or without a colour.
struct PairingTile: View {
    let icon: PairingIcon?
    let color: PairColor?

    var body: some View {
        GeometryReader { room in
            let side = min(room.size.width, room.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.2)
                    .fill(color.map { AnyShapeStyle(Color(rgb: $0.tile)) } ?? AnyShapeStyle(.quaternary))
                Group {
                    if let icon {
                        icon.image(size: side * (color == nil ? 0.72 : 0.66))
                    } else {
                        Image(systemName: "questionmark").font(.system(size: side * 0.5))
                    }
                }
                .position(x: side * (color == nil ? 0.5 : 0.41), y: side * (color == nil ? 0.5 : 0.39))
                if let color {
                    color.mark.image(size: side * 0.24)
                        .position(x: side * 0.81, y: side * 0.81)
                }
            }
            .foregroundStyle(color.map { AnyShapeStyle(Color(rgb: $0.ink)) } ?? AnyShapeStyle(.primary))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// Icons to look at, in one row, so that their order is clear: to enter on
/// another device, or to compare. Icons to compare have no colour and show
/// their names: snakey's command line writes only the names of those.
public struct PairingIconRow: View {
    let icons: [PairJoin.Icon]
    let finding: Bool

    /// - Parameter finding: shows the group that each is found in there.
    public init(icons: [PairJoin.Icon], finding: Bool = false) {
        self.icons = icons
        self.finding = finding
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(Array(icons.enumerated()), id: \.offset) { _, icon in
                VStack(spacing: 4) {
                    PairingTile(icon: .number(icon.n), color: icon.color.flatMap(PairColor.number))
                    if let below = below(icon) {
                        Text(below)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                    }
                }
                .frame(maxWidth: 68)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(icons.map { icon in finding ? [icon.name, below(icon)].compactMap(\.self).joined(separator: ", ") : icon.name }.joined(separator: "; "))
    }

    private func below(_ icon: PairJoin.Icon) -> String? {
        if finding { return PairingGroup.of(icon.n)?.name }
        return icon.color == nil ? icon.name : nil
    }
}

/// Takes icons that another screen shows (a server or computer to pair
/// with, a router to copy from): the colours, if they have any, all 64 in
/// their groups to tap, and below them, always in sight, the ones tapped so
/// far. How many there are is in the entry.
public struct IconEntryView: View {
    /// What to do, in a sentence or two.
    let prompt: String
    @Binding var entry: PairEntry
    /// The button that sends them.
    let action: String
    /// Sent, waiting for an answer: what to say meanwhile.
    let sent: String?
    /// Why the last ones were refused.
    let problem: String?
    let send: () -> Void

    public init(prompt: String, entry: Binding<PairEntry>, action: String, sent: String?, problem: String? = nil, send: @escaping () -> Void) {
        self.prompt = prompt
        _entry = entry
        self.action = action
        self.sent = sent
        self.problem = problem
        self.send = send
    }

    private var closed: Bool { sent != nil || entry.isFull }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(prompt)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290, maximum: 420), spacing: 24, alignment: .leading)], alignment: .leading, spacing: 10) {
                    ForEach(PairingGroup.all, id: \.name) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.name)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 4) {
                                ForEach(group.icons, id: \.self) { key($0) }
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(group.name)
                    }
                }
                .disabled(closed)
                .opacity(closed ? 0.5 : 1)
            }
            .padding()
        }
        // Always in sight: the colour in use, and what is entered.
        .safeAreaInset(edge: .top, spacing: 0) { if entry.color != nil { colors } }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
    }

    private func key(_ n: Int) -> some View {
        let pick = PairPick(n: n, color: entry.color)
        return Button {
            entry.add(n)
            AccessibilityNotification.Announcement("\(pick.name). " + tr("Entered \(entry.picks.count) of \(entry.count)")).post()
        } label: {
            PairingTile(icon: .number(n), color: entry.color.flatMap(PairColor.number))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pick.name)
    }

    private var colors: some View {
        HStack(spacing: 14) {
            ForEach(PairColor.all.indices, id: \.self) { c in
                let color = PairColor.all[c], chosen = entry.color == c
                Button { entry.color = c } label: {
                    Circle()
                        .fill(Color(rgb: color.tile))
                        .overlay { color.mark.image(size: 14).foregroundStyle(Color(rgb: color.ink)) }
                        .frame(width: 36, height: 36)
                        .padding(4)
                        .overlay { Circle().strokeBorder(chosen ? AnyShapeStyle(.primary) : AnyShapeStyle(.clear), lineWidth: 2.5) }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(color.mark.name)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .disabled(closed)
        .background(.bar)
    }

    private var bar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<entry.count, id: \.self) { i in
                    Group {
                        if entry.picks.indices.contains(i) {
                            let pick = entry.picks[i]
                            PairingTile(icon: .number(pick.n), color: pick.color.flatMap(PairColor.number))
                        } else {
                            RoundedRectangle(cornerRadius: 9)
                                .strokeBorder(i == entry.picks.count ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                              lineWidth: i == entry.picks.count ? 2 : 1)
                        }
                    }
                    .frame(width: 46, height: 46)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Entered \(entry.picks.count) of \(entry.count)")
            .accessibilityValue(entry.picks.map(\.name).joined(separator: ", "))
            HStack {
                if let sent {
                    ProgressView().controlSize(.small)
                    Text(sent)
                    Spacer()
                } else {
                    Button("Undo", systemImage: "delete.backward") { entry.undo() }
                        .disabled(entry.picks.isEmpty)
                        .keyboardShortcut(.delete, modifiers: [])
                    Spacer()
                    Button(action) { send() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!entry.isFull)
                }
            }
            .frame(minHeight: 34)
        }
        .padding()
        .background(.bar)
    }
}
#endif
