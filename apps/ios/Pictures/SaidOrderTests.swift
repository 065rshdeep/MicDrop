import DictationCore
import WebKit
import XCTest

/// "Mic drop, …" from the mic to the text in the box, with a tone for a microphone, a pretend box and made-up answers. What counts as an
/// order, and what OpenAI is asked: `SpokenOrderTests` of the logic, `OrderRequestTests`.
@MainActor final class SaidOrderTests: XCTestCase {
    private let view = UIView()
    private let folder = FileManager.default.temporaryDirectory.appending(path: "orders-\(UUID().uuidString)")
    private var box: PretendBox!
    private var host: PretendHost!
    private var model: KeyboardModel!
    private var history: HistoryStore!
    private var earlier: AppSettings!
    private var defaults: UserDefaults { .appGroup ?? .standard }

    override func setUp() async throws {
        try XCTSkipUnless(TryOut.isOn, "With a key, OpenAI would be asked")
        earlier = AppSettings.load(from: defaults)
        AppSettings().save(to: defaults)
        MadeUpAnswers.wait = 0.05
        let window = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first)
        window.addSubview(view)
        let recorder = WebAudioRecorder(hostView: view)
        recorder.webView.configuration.userContentController.addUserScript(WKUserScript(source: """
        navigator.mediaDevices.getUserMedia = async () => {
          const audio = new AudioContext(), sound = audio.createOscillator(), out = audio.createMediaStreamDestination();
          sound.connect(out); sound.start(); return out.stream;
        };
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        await recorder.prepare()
        box = PretendBox()
        host = PretendHost(box)
        history = HistoryStore(directory: folder)
        model = KeyboardModel(recorder: recorder, history: history)
        model.host = host
        model.willAppear()
        model.mic = .idle // without a key it asks for one
    }

    override func tearDown() async throws {
        TryOut.says = nil
        MadeUpAnswers.isOffline = false
        MadeUpAnswers.wait = 0.05
        model?.willDisappear()
        earlier?.save(to: defaults)
        view.removeFromSuperview()
        try? FileManager.default.removeItem(at: folder)
        try LearnedWordsStore.shared()?.clear()
    }

    private func start(_ words: String) async throws {
        for _ in 0..<50 where model.mic != .idle { try await Task.sleep(for: .milliseconds(100)) }
        TryOut.says = words
        MadeUpAnswers.asked = 0
        MadeUpAnswers.question = ""
        model.tapMic()
        for _ in 0..<80 { if case .recording = model.mic { break }; try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .seconds(0.9))
        model.tapMic()
    }

    /// What the strip says at the end, if anything.
    @discardableResult private func say(_ words: String) async throws -> String? {
        try await start(words)
        for _ in 0..<100 where model.mic == .processing { try await Task.sleep(for: .milliseconds(50)) }
        model.textDidChange()
        if case .error(let text) = model.mic { return text }
        XCTAssertEqual(model.mic, .idle, words)
        return nil
    }

    private var kept: [DictationRecord] { history.all() }

    func testItTranslatesWhatIsWritten() async throws {
        box.before = "kal milte "
        box.after = "hain, 6 baje"
        let message = try await say("Mic drop, translate what's written here into English")
        XCTAssertNil(message)
        XCTAssertEqual(box.before + box.after, "See you tomorrow at 6.")
        XCTAssertTrue(MadeUpAnswers.question.contains("<text>\nkal milte hain, 6 baje\n</text>"), "All of the text, wherever the cursor is")
        XCTAssertNil(model.restyle, "There is no dictation the row could be for")
        XCTAssertEqual(kept.map(\.cleaned), ["See you tomorrow at 6."])
    }

    func testUndoAndRedoAreDoneWithoutAskingAnybody() async throws {
        box.before = "hey can u send me the files"
        try await say("Mic drop, make this formal")
        XCTAssertEqual(box.before, "Could you please send me the files?")
        var message = try await say("Mic drop, undo")
        XCTAssertNil(message)
        XCTAssertEqual(box.before, "hey can u send me the files")
        XCTAssertEqual(MadeUpAnswers.asked, 1, "Only what was said, not what to do about it")
        try await say("Mic drop, redo that")
        XCTAssertEqual(box.before, "Could you please send me the files?")
        try await say("Mic drop, go back to how it was") // said in other words
        XCTAssertEqual(box.before, "hey can u send me the files")
        message = try await say("Mic drop, undo")
        XCTAssertEqual(message, Strings.Message.nothingToUndo)
        XCTAssertEqual(box.before, "hey can u send me the files")
        XCTAssertEqual(kept.map(\.cleaned), ["Could you please send me the files?"], "One that wrote nothing isn't kept")
    }

    func testUndoTakesBackADictation() async throws {
        box.before = "Hi Ram."
        try await say("um and tell me like which place you like and ill book it")
        XCTAssertTrue(box.before.count > 20)
        try await say("Mic drop, undo")
        XCTAssertEqual(box.before, "Hi Ram.")
        XCTAssertNil(model.restyle)
    }

    func testItWritesInAnEmptyBox() async throws {
        try await say("Mic drop, write that I'm busy today")
        XCTAssertEqual(box.before, "Sorry, I'm busy today. How about tomorrow?")
        try await say("Mic drop, undo")
        XCTAssertEqual(box.before, "")
        let message = try await say("Mic drop, translate this to English")
        XCTAssertEqual(message, Strings.Message.nothingToChange)
    }

    func testWhatItCannotDoChangesNothing() async throws {
        box.before = "see you there"
        for (words, why) in [("Mic drop, send it to Ram", Strings.Message.orderCannot), ("Mic drop.", Strings.Message.orderEmpty)] {
            let message = try await say(words)
            XCTAssertEqual(message, why)
        }
        MadeUpAnswers.isOffline = false
        box.selectedText = "there"
        let message = try await say("Mic drop, make this formal")
        XCTAssertEqual(message, Strings.Message.deselectFirst)
        XCTAssertEqual(box.before, "see you there")
        XCTAssertEqual(kept, [])
    }

    /// The box of an address or a code is never read.
    func testABoxForAnAddressIsNotSent() async throws {
        box.textContentType = .fullStreetAddress
        box.before = "12 Lake Road"
        model.textDidChange()
        let message = try await say("Mic drop, translate this to English")
        XCTAssertEqual(message, Strings.Message.orderNotHere)
        XCTAssertEqual(box.before, "12 Lake Road")
        XCTAssertEqual(MadeUpAnswers.asked, 1)
    }

    func testASentenceThatOnlyBeginsSoIsTyped() async throws {
        try await say("Mic drop is a nice keyboard")
        XCTAssertEqual(box.before, "And tell me which place you like, and I'll book it.", "As every dictation is written here")
        XCTAssertEqual(kept.map(\.status), [.done])
        XCTAssertEqual(model.restyle?.raw, "Mic drop is a nice keyboard")
    }

    /// Typed on while OpenAI was at it: what is there now stays.
    func testTextThatChangedMeanwhileIsLeftAlone() async throws {
        box.before = "kal milte hain, 6 baje"
        MadeUpAnswers.wait = 0.8
        try await start("Mic drop, translate this into English")
        for _ in 0..<100 where MadeUpAnswers.asked < 2 { try await Task.sleep(for: .milliseconds(20)) }
        model.type("!")
        for _ in 0..<100 where model.mic == .processing { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(box.before, "kal milte hain, 6 baje!")
        XCTAssertEqual(model.mic, .error(Strings.Message.changedCannotReplace))
    }

    func testTheCrossStopsIt() async throws {
        box.before = "kal milte hain, 6 baje"
        MadeUpAnswers.wait = 0.8
        try await start("Mic drop, translate this into English")
        for _ in 0..<100 where MadeUpAnswers.asked < 2 { try await Task.sleep(for: .milliseconds(20)) }
        model.cancelDictation()
        try await Task.sleep(for: .seconds(1.2))
        XCTAssertEqual(box.before, "kal milte hain, 6 baje")
        XCTAssertEqual(model.mic, .idle)
        XCTAssertEqual(kept, [])
    }

    /// Never in the wrong place: another chat was opened meanwhile.
    func testAnotherBoxIsLeftAlone() async throws {
        box.before = "kal milte hain, 6 baje"
        MadeUpAnswers.wait = 0.8
        try await start("Mic drop, translate this into English")
        for _ in 0..<100 where MadeUpAnswers.asked < 2 { try await Task.sleep(for: .milliseconds(20)) }
        box.documentIdentifier = UUID()
        for _ in 0..<100 where model.mic == .processing { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(box.before, "kal milte hain, 6 baje")
        XCTAssertEqual(kept.map(\.raw), ["Mic drop, translate this into English"], "Its words are in History")
    }
}
