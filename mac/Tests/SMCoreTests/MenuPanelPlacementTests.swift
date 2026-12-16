import CoreGraphics
import XCTest
@testable import SMCore

final class MenuPanelPlacementTests: XCTestCase {
    // Main display 1512x982 with a 33 pt menu bar; a second display to its right, 1920x1080, menu bar 25 pt.
    private let mainVisible = CGRect(x: 0, y: 70, width: 1512, height: 879)
    private let secondFull = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
    private let secondVisible = CGRect(x: 1512, y: 0, width: 1920, height: 1055)

    func testThePanelHangsRightUnderTheItemTopAligned() {
        let anchor = CGRect(x: 1200, y: 949, width: 24, height: 33)
        let f = MenuPanelPlacement.frame(anchor: anchor, content: CGSize(width: 340, height: 420), visibleFrame: mainVisible)
        XCTAssertEqual(f.maxY, 945, "top = item bottom - gap")
        XCTAssertEqual(f.height, 420, "as tall as the content, no blank area")
        XCTAssertEqual(f.midX, 1212, accuracy: 1)
    }

    func testOnTheSecondDisplayItStaysOnThatDisplayAtTheTop() {
        let anchor = CGRect(x: 3000, y: 1055, width: 24, height: 25)
        let f = MenuPanelPlacement.frame(anchor: anchor, content: CGSize(width: 340, height: 500), visibleFrame: secondVisible)
        XCTAssertEqual(f.maxY, 1051)
        XCTAssertEqual(f.height, 500)
        XCTAssertTrue(secondVisible.contains(f))
    }

    func testItIsClampedInsideTheScreenHorizontally() {
        let anchor = CGRect(x: 1500, y: 949, width: 12, height: 33)
        let f = MenuPanelPlacement.frame(anchor: anchor, content: CGSize(width: 340, height: 200), visibleFrame: mainVisible)
        XCTAssertEqual(f.maxX, mainVisible.maxX - MenuPanelPlacement.margin)
    }

    func testATallContentIsCappedToTheVisibleArea() {
        let anchor = CGRect(x: 700, y: 949, width: 24, height: 33)
        let f = MenuPanelPlacement.frame(anchor: anchor, content: CGSize(width: 340, height: 5000), visibleFrame: mainVisible)
        XCTAssertEqual(f.maxY, 945)
        XCTAssertEqual(f.minY, mainVisible.minY + MenuPanelPlacement.margin)
    }

    func testGrowingContentKeepsTheTopEdge() {
        let anchor = CGRect(x: 700, y: 949, width: 24, height: 33)
        let closed = MenuPanelPlacement.frame(anchor: anchor, content: CGSize(width: 340, height: 400), visibleFrame: mainVisible)
        let open = MenuPanelPlacement.frame(anchor: anchor, content: CGSize(width: 340, height: 650), visibleFrame: mainVisible)
        XCTAssertEqual(closed.maxY, open.maxY)
        XCTAssertEqual(open.height, 650)
    }

    func testScreenOfTheAnchor() {
        let screens = [CGRect(x: 0, y: 0, width: 1512, height: 982), secondFull]
        XCTAssertEqual(MenuPanelPlacement.screenIndex(for: CGRect(x: 3000, y: 1055, width: 24, height: 25), screens: screens), 1)
        XCTAssertEqual(MenuPanelPlacement.screenIndex(for: CGRect(x: 100, y: 949, width: 24, height: 33), screens: screens), 0)
        XCTAssertNil(MenuPanelPlacement.screenIndex(for: .zero, screens: []))
    }

    func testTheClickedDisplayWinsWhenTheButtonReportsAnotherOne() {
        let mainFull = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let screens = [mainFull, secondFull]
        let reported = CGRect(x: 1200, y: 949, width: 24, height: 33)   // the item on the main display
        let a = MenuPanelPlacement.anchor(button: reported, mouse: CGPoint(x: 3100, y: 1070), screens: screens)
        XCTAssertEqual(MenuPanelPlacement.screenIndex(for: a, screens: screens), 1)
        XCTAssertEqual(a.midX, 3100, accuracy: 0.5)
        XCTAssertEqual(a.minY, secondFull.maxY - 33)
        XCTAssertEqual(a.size, reported.size)
    }

    func testAClickOnTheButtonsOwnDisplayKeepsTheButtonFrame() {
        let screens = [CGRect(x: 0, y: 0, width: 1512, height: 982), secondFull]
        let button = CGRect(x: 3000, y: 1055, width: 24, height: 25)
        XCTAssertEqual(MenuPanelPlacement.anchor(button: button, mouse: CGPoint(x: 3010, y: 1080), screens: screens), button,
                       "the top edge of the screen counts as on it")
        XCTAssertEqual(MenuPanelPlacement.anchor(button: button, mouse: CGPoint(x: -500, y: -500), screens: screens), button,
                       "a mouse off every screen changes nothing")
    }
}
