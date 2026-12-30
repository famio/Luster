import XCTest

@testable import LusterMacKit

final class EngravedTextTests: XCTestCase {

    func testFullWidthLettersBecomeAscii() {
        XCTAssertEqual(EngravedText.plain("２０２６．１２．３０"), "2026.12.30")
        XCTAssertEqual(EngravedText.plain("２０２６年１２月３０日"), "2026年12月30日")
    }

    func testCurlyQuotesAndLongDashesBecomePlain() {
        XCTAssertEqual(EngravedText.plain("“Sho’s” — 10–12"), "\"Sho's\" -- 10-12")
    }

    func testSpaceAroundIsLeftOut() {
        XCTAssertEqual(EngravedText.plain("  A B\u{3000}"), "A B")
    }

    /// What cannot be engraved stays, for the engine to name.
    func testOtherLettersAreKept() {
        XCTAssertEqual(EngravedText.plain("山田"), "山田")
    }
}
