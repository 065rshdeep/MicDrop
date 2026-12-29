import Foundation

/// "Mic drop, translate this into English", said to the iPhone's keyboard: what `Trigger` takes for an order, and what is done about it.
/// The rules are in `shared/features/orders.md`. The Mac has more orders, and rules of its own for them.
public enum SpokenOrder {
    /// What can be done without asking OpenAI.
    public enum Known: Equatable, Sendable {
        case undo, redo
        /// Only "mic drop" was said.
        case nothing
    }

    /// `heard`: the whole sentence. Nil when it isn't plainly one of them.
    public static func known(in heard: String) -> Known? {
        guard let order = Trigger.command(in: heard) else { return nil }
        let words = order.lowercased().filter { $0 != "-" }.split { !$0.isLetter && !$0.isNumber }
            .map(String.init).filter { !around.contains($0) }
        switch words.count {
        case 0: return .nothing
        case 1: return undo.contains(words[0]) ? .undo : redo.contains(words[0]) ? .redo : nil
        default: return nil
        }
    }

    private static let undo: Set = ["undo", "अनडू", "अनडु", "अंडू", "अन्डू", "अन्डु"]
    private static let redo: Set = ["redo", "रीडू", "रिडू", "रीडु", "रिडु"]
    /// Said with them, and changes nothing about what they mean. "karo", "gara": do it, in Hindi and Nepali.
    private static let around: Set = ["please", "can", "could", "you", "just", "now", "that", "this", "it", "the", "last", "change", "one", "thing",
                                      "karo", "kar", "do", "kardo", "karna", "gara", "gar", "garnu", "deu", "isko", "yo", "yaar",
                                      "करो", "कर", "दो", "करना", "गर", "गरा", "गर्नु", "इसको", "यो", "प्लीज"]

    /// What OpenAI makes of any other order.
    public enum Place: String, CaseIterable, Codable, Sendable {
        case replace, undo, redo, noText = "no_text", cannot, dictation
    }

    public struct Result: Equatable, Sendable {
        public let place: Place
        /// All that is in the box from now on. Empty unless `place` is `.replace`.
        public let text: String

        public init(place: Place, text: String = "") {
            self.place = place
            self.text = text
        }
    }

    // MARK: - Asking

    static func user(_ heard: String, on text: String) -> String {
        "<order>\n\(heard)\n</order>\n" + (text.isEmpty ? "<no_text>The box is empty.</no_text>" : "<text>\n\(text)\n</text>")
    }

    static func system(writesIn: WritingLanguage?, names: [String] = []) -> String {
        let language = writesIn.map { "\n\n" + Prompts.orderLanguage.replacingOccurrences(of: "{language}", with: $0.title) } ?? ""
        return SpokenNames.told(Prompts.order + language, names)
    }

    /// The form the answer has to have, in OpenAI's words.
    struct Form: Encodable {
        struct Field: Encodable {
            let type = "string"
            var values: [String]?
            enum CodingKeys: String, CodingKey { case type, values = "enum" }
        }
        struct Schema: Encodable {
            let type = "object"
            let properties = ["place": Field(values: Place.allCases.map(\.rawValue)), "text": Field()]
            let required = ["place", "text"]
            let additionalProperties = false
        }
        struct Named: Encodable {
            let name = "order"
            let strict = true
            let schema = Schema()
        }
        let type = "json_schema"
        let form = Named()
        enum CodingKeys: String, CodingKey { case type, form = "json_schema" }
    }

    /// Nil when it is no answer, or says to write nothing.
    static func result(in reply: String) -> Result? {
        struct Answer: Decodable { let place: Place, text: String }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: Data(reply.utf8)) else { return nil }
        guard answer.place == .replace else { return Result(place: answer.place) }
        let text = answer.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : Result(place: .replace, text: text)
    }
}
