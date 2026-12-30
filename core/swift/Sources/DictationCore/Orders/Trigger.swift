import Foundation

/// "Mic drop, turn this into bullet points": words that start with "mic drop" are an order, not text to type. The same on the Mac and on the iPhone.
public enum Trigger {
    /// The order after "mic drop", or nil when it is ordinary dictation.
    public static func command(in heard: String) -> String? {
        guard let match = heard.firstMatch(of: start) else { return nil }
        return String(heard[match.range.upperBound...])
    }

    public enum Beginning { case order, words, maybe }

    /// The same while the words still come in: `maybe` until it can't be "mic drop" any more. `whole`: nothing comes after it.
    public static func beginning(of heard: String, whole: Bool) -> Beginning {
        if command(in: heard) != nil { return .order }
        if whole { return .words }
        var said = heard.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let cut = heard.last.map { $0.isLetter || $0.isNumber } ?? true // the last word may still grow
        while let first = said.first, said.count > 1 || !cut, callings.contains(first) || first.allSatisfy({ "um".contains($0) }) || first.allSatisfy({ "uh".contains($0) }) { said.removeFirst() }
        guard let first = said.first, said.count > 1 || !cut else { return .maybe }
        return firsts.contains(first) && (said.count == 1 || said.count == 2 && cut) ? .maybe : .words
    }

    private static let callings: Set = ["hey", "hi", "ok", "okay", "अरे", "हे", "ओके"]
    private static let firsts: Set = ["mic", "mick", "mik", "mike", "माइक", "माईक", "मिक", "my", "make", "mark", "mac", "mack", "might", "nick", "mid", "big"]

    /// Also what the speech model hears for it now and then ("Make drop.", "My drop,"), but then only when a pause
    /// follows. A sentence that isn't an order after all is still typed: the AI says so ("dictation").
    /// Only a space or a hyphen stands between the two words, or "Mike, drop the kids at school" would be one. A drop-off is none.
    nonisolated(unsafe) private static let start = try! Regex(
        #"^[\s\p{P}]*(?:(?:hey|hi|ok|okay|um+|uh+|अरे|हे|ओके)[\s\p{P}]+)?"#
            + #"(?:(?:mic|mick|mik|mike|माइक|माईक|मिक)(?:\s*|[-‐‑])(?:drop|ड्रॉप|ड्राप|ड्रोप)(?![\p{L}\p{M}\p{N}]|[-‐‑]\p{L})|मिड्रॉ[पड](?![\p{L}\p{M}])"#
            + #"|(?:my|make|mark|mac|mack|might|nick|mid|big)\s+drop(?=\s*[,.:;!?…]))[\s\p{P}]*"#)
        .ignoresCase()
}
