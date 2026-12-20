import XCTest
@testable import IShellCore

private struct PC: PairedRecord {
    var pcID: String
    var name: String
}

final class PairedBookTests: XCTestCase {
    func testAnEmptyBookHasNothingSelected() {
        let book = PairedBook<PC>()
        XCTAssertTrue(book.isEmpty)
        XCTAssertNil(book.selected)
    }

    func testAddingSelectsTheNewPC() {
        var book = PairedBook<PC>()
        book.add(PC(pcID: "a", name: "Desk"))
        book.add(PC(pcID: "b", name: "Laptop"))
        XCTAssertEqual(book.records.map(\.pcID), ["a", "b"])
        XCTAssertEqual(book.selected?.name, "Laptop")
    }

    func testPairingTheSamePCAgainReplacesItsRecord() {
        var book = PairedBook<PC>()
        book.add(PC(pcID: "a", name: "Desk"))
        book.add(PC(pcID: "b", name: "Laptop"))
        book.add(PC(pcID: "a", name: "Desk 2"))
        XCTAssertEqual(book.records, [PC(pcID: "a", name: "Desk 2"), PC(pcID: "b", name: "Laptop")])
        XCTAssertEqual(book.selectedID, "a")
    }

    func testSelectingUnknownIsIgnored() {
        var book = PairedBook<PC>(records: [PC(pcID: "a", name: "Desk")])
        XCTAssertFalse(book.select("zzz"))
        XCTAssertEqual(book.selectedID, "a")
    }

    func testRemovingTheSelectedOneHandsOverToTheFirstLeft() {
        var book = PairedBook<PC>()
        book.add(PC(pcID: "a", name: "Desk"))
        book.add(PC(pcID: "b", name: "Laptop"))
        book.remove("b")
        XCTAssertEqual(book.selectedID, "a")
        book.remove("a")
        XCTAssertTrue(book.isEmpty)
        XCTAssertNil(book.selectedID)
    }

    func testRemovingAnotherKeepsTheSelection() {
        var book = PairedBook<PC>()
        book.add(PC(pcID: "a", name: "Desk"))
        book.add(PC(pcID: "b", name: "Laptop"))
        book.remove("a")
        XCTAssertEqual(book.selected?.pcID, "b")
    }

    func testAStoredBookWithADanglingSelectionOrADuplicateIsRepaired() throws {
        let json = """
        {"records":[{"pcID":"a","name":"Desk"},{"pcID":"a","name":"Again"},{"pcID":"b","name":"Laptop"}],
         "selectedID":"gone"}
        """
        let book = try JSONDecoder().decode(PairedBook<PC>.self, from: Data(json.utf8))
        XCTAssertEqual(book.records.map(\.name), ["Desk", "Laptop"])
        XCTAssertEqual(book.selectedID, "a")
    }

    func testItSurvivesBeingStoredAndRead() throws {
        var book = PairedBook<PC>()
        book.add(PC(pcID: "a", name: "Desk"))
        book.add(PC(pcID: "b", name: "Laptop"))
        book.select("a")
        let back = try JSONDecoder().decode(PairedBook<PC>.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(back, book)
    }
}
