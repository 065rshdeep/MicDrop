import DictationCore
import Foundation
import Observation

/// What the keyboard kept of what was copied, for the app.
@Observable @MainActor
final class Copies {
    private(set) var favourites: [Clip] = []
    private(set) var recent: [Clip] = []
    private(set) var isOn = false
    /// iOS asks about every copy, so none is read until that is changed in the iPhone's settings.
    private(set) var isAsked = false

    @ObservationIgnored private let store: ClipboardStore?
    @ObservationIgnored private let clipboard: any PhoneClipboard
    @ObservationIgnored private let reader: CopyReader
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let access: PasteAccess

    init(store: ClipboardStore? = .shared(), clipboard: any PhoneClipboard = SystemClipboard(), reader: CopyReader = .shared,
         defaults: UserDefaults = .appGroup ?? .standard) {
        self.store = store
        self.clipboard = clipboard
        self.reader = reader
        self.defaults = defaults
        access = PasteAccess(defaults: defaults)
        reload()
    }

    var isEmpty: Bool { favourites.isEmpty && recent.isEmpty }

    /// The keyboard changes all of it while the app is open.
    func reload() {
        let list = store?.list() ?? ClipList()
        if favourites != list.favourites { favourites = list.favourites }
        if recent != list.recent { recent = list.recent }
        isOn = AppSettings.load(from: defaults).keepsClipboard
        isAsked = isOn && access.isAsked
    }

    /// Keeps the last copy, if iOS lets it. Its question can take long, so not on the main thread.
    func look() async {
        reload()
        guard isOn, let store else { return }
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { [clipboard, reader, access] in
                _ = reader.look(at: clipboard, keepingIn: store, access: access)
                done.resume()
            }
        }
        reload()
    }

    /// The app is back. Only after a visit to the settings it looks on its own: the Clipboard page does when it is open.
    func becameActive() {
        reload()
        if access.wasInSettings { Task { await look() } }
    }

    func turn(on: Bool) {
        var settings = AppSettings.load(from: defaults)
        settings.keepsClipboard = on
        settings.save(to: defaults)
        if on { access.isAsked = false } // it is asked for now, so iOS may ask as well
        reload()
        if on { Task { await look() } }
    }

    func goesToSettings() { access.openedSettings() }

    func setFavourite(_ clip: Clip, _ on: Bool) { change { $0.setFavourite(clip.id, on, now: Date()) } }
    func delete(_ clip: Clip) { change { $0.delete(clip.id) } }
    /// All but the favourites.
    func clear() { change { $0.clear() } }

    private func change(_ change: (inout ClipList) -> Void) {
        try? store?.change(change) // when the disk is full it stays as it was
        reload()
    }
}
