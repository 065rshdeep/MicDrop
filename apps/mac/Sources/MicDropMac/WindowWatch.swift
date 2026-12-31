import AppKit

/// What to do about a window that should be on the screen, look after look.
struct Sight {
    enum Step { case wait, renew, giveUp }
    private var misses = 0

    /// Once can be a moment between two desktops. After that a new window is tried, and it is given up when that isn't shown either.
    mutating func look(isSeen: Bool) -> Step {
        misses = isSeen ? 0 : misses + 1
        return switch misses {
        case 2: .renew
        case 4: .giveUp
        default: .wait
        }
    }
}

/// Looks whether macOS really shows a window. It can stop showing all windows of an app that still thinks they are there, and
/// ordering them in again doesn't help then.
@MainActor
final class WindowWatch {
    nonisolated static let pause: TimeInterval = 0.4
    private let isSeen: () -> Bool, renew: () -> Void, giveUp: () -> Void
    private var sight = Sight()
    private var timer: Timer?

    init(isSeen: @escaping () -> Bool, renew: @escaping () -> Void, giveUp: @escaping () -> Void) {
        self.isSeen = isSeen; self.renew = renew; self.giveUp = giveUp
    }

    func start() {
        stop()
        sight = Sight()
        let timer = Timer(timeInterval: Self.pause, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func look() {
        guard Self.isLookedAt else { return }
        switch sight.look(isSeen: isSeen()) {
        case .wait: break
        case .renew: renew()
        case .giveUp: giveUp()
        }
    }

    /// Nothing is shown while the Mac is locked, its screen sleeps, or somebody else is logged in, and nobody misses it.
    private static var isLookedAt: Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return session["CGSSessionScreenIsLocked"] as? Bool != true && session[kCGSessionOnConsoleKey as String] as? Bool != false
            && CGDisplayIsAsleep(CGMainDisplayID()) == 0
    }
}
