import XCTest
@testable import OdysseyCore

final class SmokeTests: XCTestCase {
    func testPackageBuilds() {
        XCTAssertEqual(Odyssey.logicFPS, 60)
        XCTAssertEqual(Odyssey.designHeight, 540)
    }
}
