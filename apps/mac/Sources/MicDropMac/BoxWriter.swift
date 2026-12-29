import CoreGraphics
import DictationCore
import Foundation

/// Writes along while somebody talks to a box, when MicDrop listens by itself: one from the first word to the pause. Then the
/// whole text is put in place of it (`put`). Only in boxes that tell what stands before the cursor, and only as long as
/// that is what was written here: nothing of somebody else is ever changed.
@MainActor
final class BoxWriter {
    /// Nothing new was heard for this long: the last word is whole, and so is the phrase.
    static let stands: TimeInterval = 0.7

    /// One phrase in English: `said` and `written` came before it. Nil when it didn't work.
    typealias Translate = (_ phrase: String, _ said: String, _ written: String) async -> String?

    private let line: any LiveLine
    private let place: Task<Place?, Never>
    private let typer: Typer
    private let translate: Translate
    /// What may be gone on with. Asked when the first words are there.
    private let before: () -> BoxText?
    /// False while something that was said earlier still has to be written.
    private let isFree: () -> Bool
    /// When a finger last clicked or pressed a key.
    private let touchedAt: () -> TimeInterval
    /// For so long after that, nobody can tell where the cursor is.
    static let calm: TimeInterval = 0.4
    private var phrases: Phrases
    private var heard = "", heardAt: TimeInterval = 0
    private var beginning = Trigger.Beginning.maybe
    private var ended = false
    private var at: Place?          // the box, as it was last
    private var isElsewhere = false // the cursor, or somebody types: nothing more is written along
    private var text: BoxText?
    private var base = ""           // what stood there already when this one began
    private var startsWithSpace = false // not part of the text: it stays when that goes
    private var working: Task<Void, Never>?
    private var later: DispatchWorkItem?
    private var finishing: Task<(text: String, isWhole: Bool), Never>?

    init(line: any LiveLine, place: Task<Place?, Never>, typer: Typer, english: Bool, before: @escaping () -> BoxText?, isFree: @escaping () -> Bool, touchedAt: @escaping () -> TimeInterval, translate: @escaping Translate) {
        self.touchedAt = touchedAt
        self.line = line; self.place = place; self.typer = typer; self.before = before; self.isFree = isFree; self.translate = translate
        phrases = Phrases(english: english)
        line.onText = { [weak self] in self?.hear($0) }
        line.open()
    }

    /// The sound, for the line.
    var sink: @Sendable (Data) -> Void { { [line] in line.add($0) } }

    /// Something of what is being said is in the box.
    var hasWritten: Bool { text.map { $0.written != base } ?? false }
    /// "Mic drop, …"
    var isOrder: Bool { beginning == .order }

    // MARK: While it is said

    private func hear(_ all: String) {
        guard !ended else { return }
        heard = all
        heardAt = ProcessInfo.processInfo.systemUptime
        work()
        again(after: Self.stands)
    }

    private func again(after seconds: TimeInterval) {
        later?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.work() }
        later = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func work() {
        guard !ended, !isElsewhere, working == nil, !heard.isEmpty else { return }
        if beginning == .maybe { beginning = Trigger.beginning(of: heard, whole: false) }
        guard beginning == .words else { return }
        guard isFree() else { again(after: 0.1); return }
        let quiet = ProcessInfo.processInfo.systemUptime - heardAt
        guard let piece = phrases.next(heard, stands: quiet > Self.stands - 0.05) else { return }
        working = Task {
            let ok = await write(piece, of: heard)
            working = nil
            if ok { work(); if !ended { again(after: Self.stands) } }
        }
    }

    /// False when it isn't in the box: what comes at the end writes it then.
    private func write(_ piece: Phrases.Piece, of heard: String, atTheEnd: Bool = false) async -> Bool {
        guard await stand() || atTheEnd && text != nil else { isElsewhere = true; return false }
        var words = LiveWords.shown(piece.text)
        if !piece.isReady {
            let said = [text?.said ?? "", String(heard.prefix(phrases.used))].joined(separator: " ")
            guard let english = await translate(piece.text, said, text?.written ?? "") else { return false }
            words = LiveWords.shown(english)
            // Only filling words: nothing to write
            if words.allSatisfy({ !$0.isLetter && !$0.isNumber }), piece.text.contains(where: \.isLetter) { phrases.take(piece); return true }
        }
        guard atTheEnd || !ended else { return false }
        if phrases.english, text?.written.last(where: { !$0.isWhitespace }).map({ ".!?".contains($0) }) ?? true { words = words.prefix(1).uppercased() + words.dropFirst() }
        guard await change(to: BoxText.joined(text?.written ?? "", words), fromAfar: atTheEnd) else { isElsewhere = true; return false }
        phrases.take(piece)
        return true
    }

    // MARK: Once it is said

    /// The pause: the line gets no more sound, and tells its last words.
    func release() {
        ended = true
        later?.cancel()
        finishing = Task { [line] in await line.finish() }
    }

    /// Nothing more is written. What is there stays.
    func leave() { ended = true; later?.cancel(); line.close() }

    /// Esc, or it was said for somebody else: what was written along goes away again.
    func drop() {
        leave()
        Task { await working?.value; if hasWritten { _ = await change(to: base) } }
    }

    /// What stands there now, with what was said before this one. Nil: nothing that can be changed.
    func soFar() async -> BoxText? {
        await working?.value
        let isHere = await stand()
        guard let text, !text.written.isBlank else { return nil }
        guard !isHere else { return text }
        return await ScreenReader.holds(text.written, at: text.start, in: text.place, patient: false) ? text : nil
    }

    /// The whole text, from the first word that may still change. Only the part that is different is written again.
    func put(_ whole: String) async -> Bool {
        await working?.value
        return await change(to: whole, fromAfar: true)
    }

    /// What was said and isn't in the box yet. False when the line lost some of it, or the cursor is somewhere else.
    func writeRest() async -> Bool {
        await working?.value
        guard let (all, isWhole) = await finishing?.value, isWhole, !isOrder else { return false }
        // The last answer may have other letters than the ones before it, so words are counted
        let known = heard.prefix(phrases.used).split(whereSeparator: \.isWhitespace).count
        let rest = all.split(whereSeparator: \.isWhitespace).dropFirst(known).joined(separator: " ")
        phrases = Phrases(english: phrases.english)
        while let piece = phrases.next(rest, stands: true) { guard await write(piece, of: rest, atTheEnd: true) else { return false } }
        return true
    }

    /// Everything that was heard, for History.
    func everything() async -> String { await finishing?.value.text ?? heard }

    /// As it is at the end, to go on with. `said`: all of it.
    func result(_ said: String, _ record: UUID) -> BoxText? {
        guard var text else { return nil }
        text.said = said
        text.records.append(record)
        text.at = ProcessInfo.processInfo.systemUptime
        return text
    }

    // MARK: The box

    /// What was written stands right before the cursor, or there is a box to begin in.
    private func stand() async -> Bool {
        if let old = text {
            guard let now = await ScreenReader.holds(old.written, in: old.place) else { return false }
            text?.place = now
            at = now
            return true
        }
        let first = await place.value
        guard let place = at ?? first, place.isBox, !place.isPassword else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        if let old = before(), old.place.app == place.app, old.goesOn(at: now), let now = await ScreenReader.holds(old.written, in: old.place, patient: now - old.at < 2) {
            text = old
            text?.place = now
            at = now
            base = old.written
            return true
        }
        let (landing, needsSpace) = await ScreenReader.landing(for: place)
        guard landing == .type, let now = await ScreenReader.holds("", in: place), let cursor = await ScreenReader.cursor(in: now) else { return false }
        text = BoxText(place: now, start: cursor.location + (needsSpace ? 1 : 0))
        at = now
        startsWithSpace = needsSpace
        return true
    }

    /// Asked anew right before anything is written: the cursor may have moved since. `fromAfar`: then it is changed where it
    /// stands, and the cursor goes back.
    private func change(to new: String, fromAfar: Bool = false) async -> Bool {
        // Whoever goes on typing for longer than that has the keyboard for themselves
        for _ in 0..<30 where isTouched { try? await Task.sleep(for: .milliseconds(100)) }
        let isHere = await stand()
        guard let old = text, isHere || fromAfar, !isTouched else { return false }
        let isWeb = old.place.isWeb
        var (gone, more) = BoxText.change(old.written, to: new)
        if startsWithSpace, !more.isEmpty { more = " " + more }
        guard !gone.isEmpty || !more.isEmpty else { return true }
        var back: CFRange?
        if !isHere {
            guard let cursor = await ScreenReader.cursor(in: old.place), await ScreenReader.holds(old.written, at: old.start, in: old.place, patient: false) else { return false }
            back = cursor
        }
        if !gone.isEmpty || !isHere {
            guard await ScreenReader.select(gone, at: old.start + old.written.utf16.count - gone.utf16.count, in: old.place) else { return false }
            if isWeb { try? await Task.sleep(for: .milliseconds(40)) } // the page notices a moment later what is selected
        }
        guard Place.isOpen(old.place.app), !isTouched else {
            // Nothing stays selected, or the next key would write over it
            if !gone.isEmpty || !isHere { await ScreenReader.select(back ?? CFRange(location: old.start + old.written.utf16.count, length: 0), in: old.place) }
            return false
        }
        if more.isEmpty { Typer.pressDelete() } else if isWeb, !more.contains(where: \.isNewline) { Typer.write(more) } else { typer.type(more) }
        startsWithSpace = false
        text?.written = new
        if var back, await isIn(new, old) {
            if back.location >= old.start + old.written.utf16.count { back.location += new.utf16.count - old.written.utf16.count }
            await ScreenReader.select(back, in: old.place)
        }
        return true
    }

    /// The app has put it in: it is there, and the cursor is at its end. A key that comes after the cursor went back would
    /// do its work in the wrong place.
    private func isIn(_ new: String, _ old: BoxText) async -> Bool {
        for _ in 0..<20 {
            if let cursor = await ScreenReader.cursor(in: old.place), cursor.length == 0, cursor.location == old.start + new.utf16.count,
               new.isEmpty ? true : await ScreenReader.holds(new, at: old.start, in: old.place, patient: false) { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    private var isTouched: Bool { ProcessInfo.processInfo.systemUptime - touchedAt() < Self.calm }
}
