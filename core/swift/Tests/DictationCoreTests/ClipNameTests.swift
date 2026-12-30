import Foundation
import Testing
@testable import DictationCore

/// A copied text with a name, such as an address.
struct ClipNameTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func list(_ texts: String...) -> ClipList {
        var list = ClipList()
        for (i, text) in texts.enumerated() { list.add(text, now: now + Double(i)) }
        return list
    }

    private func id(_ text: String, in list: ClipList) throws -> UUID { try #require(list.clips.first { $0.text == text }).id }

    @Test func oneWithANameStays() throws {
        var list = list("12 Example Street, Kathmandu", "Order 48213")
        list.setName(try id("12 Example Street, Kathmandu", in: list), "  Home \n address ", now: now)
        #expect(list.favourites.map(\.name) == ["Home address"])
        list.prune(now: now + 400 * 86_400)
        list.clear()
        #expect(list.clips.map(\.text) == ["12 Example Street, Kathmandu"])
    }

    /// Or it wouldn't be clear which one is meant.
    @Test(arguments: ["Home address", "home address", "HOME  address", "Home-address", "homeaddress"])
    func aNameIsOnOneText(again: String) throws {
        var list = list("old address", "new address")
        list.setName(try id("old address", in: list), "Home address", now: now)
        list.setName(try id("new address", in: list), again, now: now + 1)
        #expect(list.clips.first { $0.text == "old address" }?.name == nil)
        #expect(list.favourites.map(\.text) == ["new address", "old address"])
    }

    /// Only capitals, spaces and hyphens make no other name. No name goes without a word.
    @Test(arguments: [("Work 🏠", "Work 💼"), ("C++", "C#"), ("Mom", "Mom ❤️"), ("🏠", "💼"), ("Bank (old)", "Bank (new)"), ("Rent?", "Rent!"), ("-", "+")])
    func twoNamesThatDifferBothStay(first: String, second: String) throws {
        var list = list("one", "two")
        list.setName(try id("one", in: list), first, now: now)
        list.setName(try id("two", in: list), second, now: now + 1)
        #expect(list.favourites.map(\.name) == [second, first])
    }

    @Test func withoutItsNameItIsStillAFavourite() throws {
        var list = list("one")
        let one = try id("one", in: list)
        list.setName(one, "Number", now: now)
        list.setName(one, " ", now: now)
        #expect(list.favourites.map(\.name) == [nil])
        list.setName(one, "Number", now: now)
        list.setFavourite(one, false, now: now)
        #expect(list.recent.map(\.name) == [nil])
    }

    @Test func theNameStaysWhenTheTextChanges() throws {
        var list = list("old address", "new address", "other")
        let old = try id("old address", in: list)
        list.setName(old, "Home address", now: now)
        list.edit(old, to: "new address")
        #expect(list.favourites.map(\.name) == ["Home address"] && list.clips.count == 2)
        list.edit(try id("other", in: list), to: "new address")
        #expect(list.clips.map(\.name) == ["Home address"])
        list.add("new address", now: now + 9)
        #expect(list.clips.map(\.name) == ["Home address"])
    }

    @Test func aTextWrittenInTheAppIsThereOnce() throws {
        var list = list("one", "two")
        list.save("three", name: "", now: now + 5)
        list.save("one", name: "Number", now: now + 6)
        list.save(" ", name: "Nothing", now: now + 7)
        #expect(list.favourites.map(\.text) == ["one", "three"] && list.recent.map(\.text) == ["two"])
        #expect(list.favourites.map(\.name) == ["Number", nil])
    }

    /// A favourite doesn't count towards the recent ones, so writing one takes none of them away.
    @Test func aTextWrittenInTheAppTakesNoCopyAway() {
        var list = ClipList()
        for i in 0..<ClipList.maxRecent { list.add("copy \(i)", now: now + Double(i)) }
        list.save("sam@example.com", name: "Mail", now: now + 200)
        list.save("no name", name: "", now: now + 201)
        #expect(list.recent.count == ClipList.maxRecent && list.recent.last?.text == "copy 0")
        #expect(list.favourites.map(\.text) == ["no name", "sam@example.com"])
        list.save("copy 5", name: "", now: now + 202) // one that was copied leaves them, and nothing else does
        #expect(list.recent.count == ClipList.maxRecent - 1 && list.recent.last?.text == "copy 0")
    }

    @Test func aNameIsNotALetter() throws {
        var list = list("one")
        list.setName(try id("one", in: list), String(repeating: "word ", count: 50), now: now)
        let name = try #require(list.favourites.first?.name)
        #expect(name.count <= ClipList.longestName && !name.hasSuffix(" "))
    }

    /// Files from before there were names.
    @Test func olderFilesAreRead() throws {
        let old = #"{"clips":[{"id":"6F1C2C52-0F2B-4E43-9A53-0B7E6E0B6C11","text":"one","copiedAt":0,"favouriteSince":1}]}"#
        let list = try JSONDecoder().decode(ClipList.self, from: Data(old.utf8))
        #expect(list.favourites.map(\.text) == ["one"] && list.favourites.first?.name == nil)
    }
}
