@testable import RaySign
import XCTest

final class TabOrderTests: XCTestCase {
    func testEveryTabIsAlwaysThere() {
        XCTAssertEqual(AppTab.ordered(by: ""), AppTab.allCases)
        XCTAssertEqual(AppTab.ordered(by: "settings,gone,home"), [.settings, .home, .library, .updates, .search])
    }
}
