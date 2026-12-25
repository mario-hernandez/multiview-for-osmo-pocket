#if os(iOS)
    import MonitorUI
    import OpenCineCore
    import SwiftUI

    /// Where the run sheet is pasted, inside the ready sheet: one line per song or speaker, and each
    /// mark takes the next one (`setRunSheet`). Without it, marks are what they always were.
    struct MultiviewRunSheetField<Link: MultiviewMemberLink>: View where Link.Camera: Sendable {
        let coordinator: MultiviewCoordinator<Link>
        @State private var text = ""
        /// The text the coordinator already has: giving it the same one again could take the marks
        /// back to the first name.
        @State private var given = ""
        @FocusState private var writing: Bool

        init(coordinator: MultiviewCoordinator<Link>) { self.coordinator = coordinator }

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(localized("Songs or speakers, in order"))
                        .font(MonitorTheme.font(13, weight: .medium))
                        .foregroundStyle(MonitorTheme.secondary)
                    Spacer(minLength: 8)
                    PasteButton(payloadType: String.self) { pasted in
                        guard let pasted = pasted.first else { return }
                        Task { @MainActor in paste(pasted) }
                    }
                    .labelStyle(.titleOnly).buttonBorderShape(.capsule).controlSize(.small)
                    .accessibilityIdentifier("multiview.ready.runsheet.paste")
                }
                TextEditor(text: $text)
                    .font(MonitorTheme.font(15)).scrollContentBackground(.hidden)
                    .autocorrectionDisabled()
                    .focused($writing)
                    .frame(height: text.isEmpty && !writing ? 44 : 132)
                    .padding(.horizontal, 10).padding(.vertical, 2)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(localized("One line for each"))
                                .font(MonitorTheme.font(15)).foregroundStyle(MonitorTheme.muted)
                                .padding(.horizontal, 15).padding(.vertical, 10)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .background(
                        MonitorTheme.raised, in: RoundedRectangle(cornerRadius: MonitorTheme.radius))
                    .accessibilityLabel(localized("Songs or speakers, in order"))
                    .accessibilityIdentifier("multiview.ready.runsheet")
                Text(
                    localized(
                        "Each Mark takes the next name, and it reaches the edit. Hold Mark down to skip one or go back.")
                )
                .font(MonitorTheme.font(12)).foregroundStyle(MonitorTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(localized("Done")) { writing = false }
                        .accessibilityIdentifier("multiview.ready.runsheet.done")
                }
            }
            .onAppear { read() }
            .onChange(of: writing) { _, writing in if !writing { give() } }
            .onChange(of: coordinator.runSheet.names) { if !writing { read() } }
            // The sheet closes by itself when a take starts.
            .onDisappear { give() }
        }

        private func read() {
            text = coordinator.runSheet.names.joined(separator: "\n")
            given = text
        }

        private func give() {
            guard text != given else { return }
            given = text
            coordinator.setRunSheet(text)
        }

        /// After what is already there: nothing written is lost.
        private func paste(_ pasted: String) {
            let before = text.trimmingCharacters(in: .whitespacesAndNewlines)
            text = before.isEmpty ? pasted : before + "\n" + pasted
            if !writing { give() }
        }
    }
#endif
