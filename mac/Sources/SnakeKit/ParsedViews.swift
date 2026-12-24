#if canImport(SwiftUI)
import SwiftUI
import UniformTypeIdentifiers

/// The headers and bodies of a request and its answer, parsed or as they
/// came: sections of a form.
struct ExchangeContents: View {
    let helper: any HelperAPI
    let exchange: Exchange
    /// `exchange` is more than the list's.
    let read: Bool
    @AppStorage("liveTrafficRaw") private var raw = false

    var body: some View {
        if let parsed = exchange.parsed {
            Section {
                Picker("Show Contents", selection: $raw) {
                    Text("Parsed").tag(false)
                    Text("Raw").tag(true)
                }
                .pickerStyle(.segmented)
            }
            messages
            if raw {
                rawText(tr("Request Headers"), lines(exchange.requestHeaders))
                rawBody(tr("Request Body"), parsed.requestBody)
                rawText(tr("Answer Headers"), lines(exchange.answerHeaders))
                rawBody(tr("Answer Body"), parsed.answerBody)
            } else {
                fields(tr("Parameters in the Address"), parsed.query)
                fields(tr("Request Headers"), parsed.requestHeaders)
                parsedBody(tr("Request Body"), parsed.requestBody)
                fields(tr("Answer Headers"), parsed.answerHeaders)
                parsedBody(tr("Answer Body"), parsed.answerBody)
            }
        } else {
            messages
            // The list has no contents, and an older helper does not parse.
            rawText(tr("Request Headers"), lines(exchange.requestHeaders))
            rawText(tr("Request Body"), [exchange.requestBody ?? ""])
            rawText(tr("Answer Headers"), lines(exchange.answerHeaders))
            rawText(tr("Answer Body"), [exchange.answerBody ?? ""])
        }
    }

    @ViewBuilder private var messages: some View {
        if exchange.webSocket == true { SocketMessages(helper: helper, exchange: exchange, read: read, raw: raw) }
    }

    private func lines(_ headers: [String]) -> [String] { [headers.map(\.escapingControls).joined(separator: "\n")] }

    @ViewBuilder private func rawText(_ title: String, _ blocks: [String], note: String? = nil, copy: Bool = false) -> some View {
        if blocks.contains(where: { !$0.isEmpty }) || note != nil {
            Section {
                if blocks.contains(where: { !$0.isEmpty }) {
                    Blocks(blocks: blocks) { Text(verbatim: $0.withoutLastBreak) }
                }
            } header: {
                BodyHeader(title: title, text: copy ? { blocks.joined() } : nil)
            } footer: {
                if let note { Text(note) }
            }
        }
    }

    @ViewBuilder private func rawBody(_ title: String, _ body: ParsedExchange.Body?) -> some View {
        if let body { rawText(title, body.raw, note: body.note, copy: !body.raw.isEmpty) }
    }

    @ViewBuilder private func fields(_ title: String, _ list: [ParsedExchange.Field]) -> some View {
        if !list.isEmpty {
            Section(title) { ForEach(Array(list.enumerated()), id: \.offset) { FieldRow(field: $1) } }
        }
    }

    @ViewBuilder private func parsedBody(_ title: String, _ body: ParsedExchange.Body?) -> some View {
        if let body {
            Section {
                ParsedBody(content: body)
            } header: {
                BodyHeader(title: body.title(title), text: body.wholeText)
            } footer: {
                if let note = body.note { Text(note) }
            }
        }
    }
}

extension ParsedExchange.Body {
    /// What of it is not there.
    fileprivate var note: String? {
        if kind == "left_out" { return tr("Not kept. Snake keeps only texts, and a few pictures that are not too large.") }
        return cut == true ? tr("Only the start is kept.") : nil
    }

    fileprivate func title(_ of: String) -> String { format.map { of + " · " + $0 } ?? of }

    /// What Copy takes of it as it is drawn.
    fileprivate var wholeText: (() -> String)? { kind == "text" ? { blocks.joined().map(\.text).joined() } : nil }
}

private struct ParsedBody: View {
    let content: ParsedExchange.Body

    var body: some View {
        switch content.kind {
        case "text": Blocks(blocks: content.blocks) { ColouredText(runs: $0) }
        case "form": ForEach(Array(content.fields.enumerated()), id: \.offset) { FieldRow(field: $1) }
        case "image": PictureView(data: content.data ?? Data())
        case "left_out": EmptyView()
        default: Blocks(blocks: content.raw) { Text(verbatim: $0.withoutLastBreak) }
        }
    }
}

/// What a WebSocket says, the newest first.
private struct SocketMessages: View {
    let helper: any HelperAPI
    let exchange: Exchange
    let read: Bool
    let raw: Bool
    /// A form makes all of its rows at once.
    @State private var most = 100
    /// The open ones: they stay while newer ones come.
    @State private var open: Set<UInt64> = []

    var body: some View {
        let list = exchange.messages.reversed()
        Section {
            ForEach(Array(list.prefix(most)) + list.dropFirst(most).filter { open.contains($0.n) }) { m in
                MessageRow(helper: helper, exchange: exchange.id, message: m, raw: raw, open: open.contains(m.n)) { open.formSymmetricDifference([m.n]) }
            }
            if exchange.messages.count > most { Button("Show Older Messages") { most += 100 } }
        } header: {
            Text("Messages")
        } footer: {
            if exchange.messages.isEmpty {
                Text(none)
            } else {
                Text("Newest first. Choose a message to see all of it.")
            }
        }
    }

    private var none: String {
        if exchange.messageCount == 0 { return exchange.done ? tr("There were no messages.") : tr("No messages yet.") }
        guard read else { return "" } // the list has only their number
        return exchange.done ? tr("Its messages were not kept.") : tr("Its messages so far were not kept. While live traffic is on, new ones show here.")
    }
}

private struct MessageRow: View {
    let helper: any HelperAPI
    let exchange: UInt64
    let message: SocketMessage
    let raw: Bool
    let open: Bool
    let toggle: () -> Void
    @State private var whole: ParsedExchange.Body?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: toggle) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: message.sent == true ? "arrow.up" : "arrow.down")
                        .foregroundStyle(message.sent == true ? .blue : .green)
                        .accessibilityLabel(message.sent == true ? tr("Sent") : tr("Received"))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: message.line).font(.callout.monospaced()).lineLimit(2)
                        HStack(spacing: 4) {
                            Text(message.time, format: .dateTime.hour().minute().second())
                            Text(verbatim: "· " + message.detail)
                        }
                        .font(.caption)
                        .foregroundStyle(message.blocked == true ? .red : .secondary)
                    }
                    Spacer(minLength: 0)
                    if message.opens {
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!message.opens)
            .accessibilityAddTraits(open ? .isSelected : [])
            if open { all }
        }
        .task(id: open) {
            guard open, whole == nil else { return }
            do {
                whole = try await helper.message(message.n, of: exchange).parsed
                problem = whole == nil ? tr("This message cannot be shown.") : nil
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }

    @ViewBuilder private var all: some View {
        if let whole {
            BodyHeader(title: whole.title(tr("Message")), text: raw ? { whole.raw.joined() } : whole.wholeText)
                .font(.caption)
                // Otherwise a tap anywhere in the row of a form copies.
                .buttonStyle(.borderless)
            if raw { Blocks(blocks: whole.raw) { Text(verbatim: $0.withoutLastBreak) } } else { ParsedBody(content: whole) }
            if let note = whole.note { Text(note).font(.caption).foregroundStyle(.secondary) }
        } else if let problem {
            Text(said(problem)).foregroundStyle(.red)
        } else {
            ProgressView().controlSize(.small)
        }
    }
}

/// The title of a body, with a button that copies all of it: a selection
/// ends with its block.
private struct BodyHeader: View {
    let title: String
    let text: (() -> String)?

    var body: some View {
        HStack {
            Text(verbatim: title)
            if let text {
                Spacer()
                Button("Copy") { copy(text()) }
            }
        }
    }

    /// It can hold passwords, so it stays on this device where the system
    /// can be told so.
    private func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier: text]], options: [.localOnly: true])
        #elseif os(macOS)
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

/// A long text in pieces, one below the other.
private struct Blocks<Block, Shown: View>: View {
    let blocks: [Block]
    @ViewBuilder let text: (Block) -> Shown

    var body: some View {
        // Not a lazy stack: a row of a form has to know its height.
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { text($1) }
        }
        .font(.caption.monospaced())
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A name with its value, or with what the value consists of.
private struct FieldRow: View {
    let field: ParsedExchange.Field

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: field.name).font(.caption).foregroundStyle(.secondary)
            if field.parts.isEmpty {
                Text(verbatim: field.value ?? "")
            } else {
                ForEach(Array(field.parts.enumerated()), id: \.offset) { _, p in
                    if let value = p.value {
                        Text("\(Text(verbatim: p.name).foregroundStyle(.secondary)) \(Text(verbatim: value))")
                    } else {
                        Text(verbatim: p.name)
                    }
                }
            }
        }
        .font(.callout)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ColouredText: View {
    let runs: [ParsedExchange.Run]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        var all = AttributedString()
        for (i, r) in runs.enumerated() {
            var piece = AttributedString(i == runs.count - 1 ? r.text.withoutLastBreak : r.text)
            piece.foregroundColor = Self.colour(r.kind, dark: scheme == .dark)
            all += piece
        }
        return Text(all)
    }

    /// The same colours in every app.
    static func colour(_ kind: String?, dark: Bool) -> Color? {
        let rgb: UInt32
        switch kind {
        case "key": rgb = dark ? 0x79C0FF : 0x0550AE
        case "string": rgb = dark ? 0x7EE787 : 0x116329
        case "number": rgb = dark ? 0xFFA657 : 0x953800
        case "word": rgb = dark ? 0xD2A8FF : 0x8250DF
        case "comment": rgb = dark ? 0x9198A1 : 0x59636E
        case "tag": rgb = dark ? 0xFF9BCE : 0xA0306B
        default: return nil
        }
        return Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

/// A picture from a site. Nothing is loaded: it is what went through.
private struct PictureView: View {
    let data: Data
    @State private var picture: SitePicture?
    @State private var failed = false
    @Environment(\.displayScale) private var scale

    var body: some View {
        VStack(alignment: .leading) {
            if let picture {
                Image(decorative: picture.image, scale: scale)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: CGFloat(picture.image.width), maxHeight: min(CGFloat(picture.image.height), 400))
                    .accessibilityLabel(Text("Picture"))
                Text(verbatim: "\(picture.width) × \(picture.height) · \(Exchange.size(Int64(data.count)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if failed {
                Text("This picture cannot be shown.").foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: data) {
            let data = data
            let opened = await Task.detached { SitePicture.open(data) }.value
            guard !Task.isCancelled else { return }
            picture = opened
            failed = opened == nil
        }
    }
}
#endif
