#if os(iOS)
import UIKit

/// The iPhone's own clipboard.
public struct SystemClipboard: PhoneClipboard {
    /// iOS puts its question up at once. What makes the app inactive later is something else: a copy still on its way from a Mac, or a call.
    private static let asksWithin: Duration = .milliseconds(1500)
    /// Not documented: only that it came from another device. Without it a copy that didn't arrive counts as one that isn't allowed.
    private static let remote = "com.apple.is-remote-clipboard"

    public init() {}

    public var changeCount: Int { UIPasteboard.general.changeCount }
    public var hasStrings: Bool { UIPasteboard.general.hasStrings }

    public func text() -> CopyRead {
        let started = ContinuousClock.now, question = Question()
        let watching = [UIApplication.willResignActiveNotification, .NSExtensionHostWillResignActive].map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: nil) { _ in
                if ContinuousClock.now - started < Self.asksWithin { question.isThere = true }
            }
        }
        defer { watching.forEach(NotificationCenter.default.removeObserver) }
        let isRemote = UIPasteboard.general.contains(pasteboardTypes: [Self.remote])
        let text = UIPasteboard.general.string
        return CopyRead(text: text, wasAsked: question.isThere || text == nil && !isRemote)
    }

    private final class Question: @unchecked Sendable {
        private let lock = NSLock()
        private var there = false
        var isThere: Bool {
            get { lock.withLock { there } }
            set { lock.withLock { there = newValue } }
        }
    }
}
#endif
