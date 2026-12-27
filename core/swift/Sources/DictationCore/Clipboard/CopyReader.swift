import Foundation

/// An iPhone's clipboard, or a pretend one in tests. Only `text()` can make iOS ask the user.
public protocol PhoneClipboard: Sendable {
    /// Goes up with every copy, and starts again when the phone does.
    var changeCount: Int { get }
    var hasStrings: Bool { get }
    /// Takes as long as the user does to answer, or another device to send it.
    func text() -> CopyRead
}

/// What came of reading a copy.
public struct CopyRead: Equatable, Sendable {
    /// Nil when the user doesn't allow it, or it didn't arrive.
    public let text: String?
    /// iOS asked the user, or the user told iOS never to allow it.
    public let wasAsked: Bool

    public init(text: String?, wasAsked: Bool) { (self.text, self.wasAsked) = (text, wasAsked) }
}

/// Reads each copy once, however often it is asked to look, because iOS can ask the user every time. Once it did, no other copy is read
/// until the user was in the iPhone's settings: one question is enough.
public final class CopyReader: @unchecked Sendable {
    public enum Look: Sendable { case nothingNew, looked, asked }

    /// For all keyboards of this process: iOS makes a new one each time it opens.
    public static let shared = CopyReader()

    private let boot: String
    private let lock = NSLock()
    /// The copy looked at last. `ClipboardStore` remembers it too, but can't when the disk is full.
    private var seen: String?
    private var isReading = false

    public init(boot: String = CopyReader.thisBoot) { self.boot = boot }

    /// Not for the main thread: see `PhoneClipboard.text()`.
    public func look(at clipboard: any PhoneClipboard, keepingIn store: ClipboardStore, access: PasteAccess) -> Look {
        // Then also at a copy that was read already: only reading shows whether iOS still asks
        let again = access.wasInSettings
        guard again || !access.isAsked else { return .nothingNew }
        let marker = "\(boot) \(clipboard.changeCount)"
        guard lock.withLock({
            guard !isReading, again || seen != marker else { return false }
            isReading = true
            return true
        }) else { return .nothingNew }
        var isSeen = true
        defer {
            lock.withLock {
                if isSeen { seen = marker }
                isReading = false
            }
        }
        if again, access.isBackFromSettings() { access.isAsked = false }
        guard again || store.isNew(marker) else { return .nothingNew }
        let read = clipboard.hasStrings ? clipboard.text() : nil
        if let read, read.wasAsked {
            access.isAsked = true
            isSeen = read.text != nil // one that wasn't allowed is kept once it is
        }
        if isSeen { try? store.take(read?.text, marker: marker) }
        return read?.wasAsked == true ? .asked : .looked
    }

    /// Another one each time the phone starts.
    public static let thisBoot: String = {
        var size = 0
        if sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 {
            var name = [UInt8](repeating: 0, count: size)
            if sysctlbyname("kern.bootsessionuuid", &name, &size, nil, 0) == 0 {
                return String(decoding: name.prefix { $0 != 0 }, as: UTF8.self)
            }
        }
        // It changes when the clock is set, too. The worst of that is that a copy is looked at twice.
        var time = timeval()
        size = MemoryLayout<timeval>.size
        sysctlbyname("kern.boottime", &time, &size, nil, 0)
        return String(time.tv_sec)
    }()
}
