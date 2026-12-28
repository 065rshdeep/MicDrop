import DictationCore
import SwiftUI
import UniformTypeIdentifiers

/// What was copied, the favourites first. A tap copies one again, a swipe to the left shows what else can be done with it.
struct ClipboardView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var asksToClear = false
    /// The tab bar keeps the page while another one is shown.
    @State private var isShown = false

    private var copies: Copies { model.copies }

    var body: some View {
        NavigationStack {
            List {
                if !copies.isEmpty {
                    if copies.isAsked {
                        Section { asked }
                    } else if !copies.isOn {
                        Section { keep.tint(.green) } footer: { Text(Strings.Clipboard.offNote) } // not in shared/design: as iOS shows it
                    }
                }
                rows(copies.favourites)
                rows(copies.recent)
            }
            .scrollContentBackground(.hidden) // white when nothing is in it
            .background(Color(.systemGroupedBackground))
            .listSectionSpacing(20)
            .overlay { if copies.isEmpty { empty } }
            .navigationTitle(Strings.Clipboard.title)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { menu } }
        }
        .animation(.app, value: copies.isOn)
        .animation(.app, value: copies.isAsked)
        .onAppear { isShown = true }
        .onDisappear { isShown = false }
        .task { await copies.look(isOpening: true) }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await copies.look(isOpening: isShown) } } }
    }

    @ViewBuilder private func rows(_ clips: [Clip]) -> some View {
        if !clips.isEmpty { Section { ForEach(clips) { ClipRow(clip: $0, copies: copies) } } }
    }

    // MARK: - When iOS asks about every copy

    private var asked: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Strings.Clipboard.askedTitle).font(.headline)
                Text(Strings.Clipboard.askedHint).font(.subheadline).foregroundStyle(.secondary)
            }
            openSettings.controlSize(.regular)
        }
        .padding(.vertical, 6)
    }

    private var openSettings: some View {
        Button(Strings.Clipboard.openSettings) {
            guard let page = URL(string: UIApplication.openSettingsURLString) else { return }
            copies.goesToSettings()
            openURL(page)
        }
        .buttonStyle(.glassProminent)
        .foregroundStyle(AppTheme.onAccent)
    }

    // MARK: - While nothing is there

    @ViewBuilder private var empty: some View {
        if !copies.isOn {
            page(Strings.Clipboard.off, "square.on.square", Strings.Clipboard.offHint) {
                Button(Strings.Clipboard.turnOn) { copies.turn(on: true) }
                    .buttonStyle(.glassProminent)
                    .foregroundStyle(AppTheme.onAccent)
            }
        } else if copies.isAsked {
            page(Strings.Clipboard.askedTitle, "hand.raised", Strings.Clipboard.askedHint) { openSettings }
        } else {
            page(Strings.Clipboard.emptyTitle, "square.on.square", Strings.Clipboard.empty) {}
        }
    }

    private func page(_ title: String, _ symbol: String, _ text: String, @ViewBuilder button: () -> some View) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(text)
        } actions: {
            button().controlSize(.large)
        }
    }

    // MARK: - Menu

    private var keep: some View {
        Toggle(Strings.Settings.clipboardSwitch, systemImage: "square.on.square", isOn: Binding { copies.isOn } set: { copies.turn(on: $0) })
    }

    private var menu: some View {
        Menu(Strings.History.more, systemImage: "ellipsis") {
            Section(Strings.Clipboard.keepingHint) { keep }
            DeleteButton(title: Strings.Settings.clearClipboard) { asksToClear = true }
                .disabled(!copies.canClear)
        }
        .confirmationDialog(Strings.Clipboard.clearQuestion, isPresented: $asksToClear, titleVisibility: .visible) {
            Button(Strings.Settings.clear, role: .destructive) { withAnimation { copies.clear() } }
        }
    }
}

/// One text, with the start of it when it is long.
private struct ClipRow: View {
    let clip: Clip
    let copies: Copies
    @State private var count = 0
    @State private var showsCopied = false

    var body: some View {
        Button(action: copy) {
            VStack(alignment: .leading, spacing: 4) {
                Text(clip.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)).lineLimit(3)
                HStack(spacing: 4) {
                    if showsCopied {
                        Image(systemName: "checkmark").fontWeight(.semibold).transition(.symbolEffect(.drawOn))
                    } else if clip.isFavourite {
                        Image(systemName: "star.fill")
                    }
                    Text(showsCopied ? Strings.History.copied : clip.copiedAt.inWords).contentTransition(.interpolate)
                }
                .font(.footnote)
                .foregroundStyle(showsCopied ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(Strings.History.copy)
        .swipeActions(edge: .trailing) {
            Group {
                delete
                share.tint(.green) // not in shared/design: as iOS shows it
                favourite.tint(.blue) // not in shared/design: as iOS shows it
            }
            .labelStyle(.iconOnly)
        }
        .contextMenu {
            Button(Strings.History.copy, systemImage: "doc.on.doc", action: copy)
            share
            favourite
            Divider()
            delete
        }
        .sensoryFeedback(.success, trigger: count)
    }

    private var favourite: some View {
        Button(clip.isFavourite ? Strings.Clipboard.unfavourite : Strings.Clipboard.favourite, systemImage: clip.isFavourite ? "star.slash" : "star") {
            withAnimation { copies.setFavourite(clip, !clip.isFavourite) }
        }
    }

    private var share: some View { ShareLink(item: clip.text) { Label(Strings.History.share, systemImage: "square.and.arrow.up") } }

    private var delete: some View { DeleteButton(title: Strings.Clipboard.delete) { withAnimation { copies.delete(clip) } } }

    private func copy() {
        UIPasteboard.general.setItems([[UTType.plainText.identifier: clip.text]], options: [.localOnly: true])
        count += 1
        withAnimation(.app) { showsCopied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.app) { showsCopied = false }
        }
    }
}
