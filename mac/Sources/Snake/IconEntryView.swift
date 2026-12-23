import Accessibility
import SnakeKit
import SwiftUI

/// Takes icons that another screen shows (a server or computer to pair
/// with, a router to copy from): all 64 to tap, and below them, always in
/// sight, the ones tapped so far. How many there are is in the entry.
struct IconEntryView: View {
    /// What to do, in a sentence or two.
    let prompt: String
    @Binding var entry: PairEntry
    /// The button that sends them.
    let action: String
    /// Sent, waiting for an answer: what to say meanwhile.
    let sent: String?
    /// Why the last ones were refused.
    var problem: String?
    let send: () -> Void

    var body: some View {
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 60), spacing: 4, alignment: .top)], spacing: 6) {
                    ForEach(PairingIcon.all.indices, id: \.self) { n in
                        Button {
                            entry.add(n)
                            AccessibilityNotification.Announcement("\(PairingIcon.all[n].name). " + tr("Entered \(entry.numbers.count) of \(entry.count)")).post()
                        } label: {
                            VStack(spacing: 3) {
                                PairingIcon.all[n].image(size: 28)
                                Text(PairingIcon.all[n].name)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(PairingIcon.all[n].name)
                    }
                }
                .disabled(sent != nil || entry.isFull)
                .opacity(sent != nil || entry.isFull ? 0.5 : 1)
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { bar }
    }

    private var bar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(0..<entry.count, id: \.self) { i in
                    ZStack {
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(i == entry.numbers.count ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary),
                                          lineWidth: i == entry.numbers.count ? 2 : 1)
                        if entry.numbers.indices.contains(i), let icon = PairingIcon.number(entry.numbers[i]) {
                            icon.image(size: 28)
                        } else {
                            Text("\(i + 1)").font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: 46)
                    .frame(height: 42)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Entered \(entry.numbers.count) of \(entry.count)")
            .accessibilityValue(entry.numbers.compactMap { PairingIcon.number($0)?.name }.joined(separator: ", "))
            HStack {
                if let sent {
                    ProgressView().controlSize(.small)
                    Text(sent)
                    Spacer()
                } else {
                    Button("Undo", systemImage: "delete.backward") { entry.undo() }
                        .disabled(entry.numbers.isEmpty)
                        .keyboardShortcut(.delete, modifiers: [])
                    Spacer()
                    Button(action) { send() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!entry.isFull)
                }
            }
            .frame(minHeight: 24)
        }
        .padding()
        .background(.bar)
    }
}
