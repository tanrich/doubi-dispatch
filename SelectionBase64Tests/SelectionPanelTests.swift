import AppKit
import XCTest
@testable import SelectionBase64

final class SelectionPanelTests: XCTestCase {
    @MainActor
    func testPanelLeftEdgeAlignsWithTheSelection() {
        let frame = SelectionPanel.placement(
            for: NSSize(width: 126, height: 38),
            above: NSRect(x: 100, y: 140, width: 180, height: 20),
            within: NSRect(x: 0, y: 0, width: 600, height: 400)
        )

        XCTAssertEqual(frame.minX, 100)
        XCTAssertEqual(frame.minY, 167)
    }

    @MainActor
    func testPanelFitsBelowASelectionNearTheScreenEdge() {
        let screen = NSRect(x: -600, y: 25, width: 600, height: 400)
        let frame = SelectionPanel.placement(
            for: NSSize(width: 126, height: 38),
            above: NSRect(x: -35, y: 399, width: 35, height: 20),
            within: screen
        )

        XCTAssertTrue(screen.contains(frame))
        XCTAssertEqual(frame.maxX, screen.maxX)
        XCTAssertEqual(frame.maxY, 392)
    }
}
