//
//  LandscapeLayoutTests.swift
//  ft8_hamTests
//

import XCTest
@testable import ft8_ham

final class LandscapeLayoutTests: XCTestCase {

    /// The panel and the lists used to add up to 48 pt more than the screen,
    /// which pushed both off its edges.
    func test_panelAndLists_fitTheScreen() {
        let widths: [CGFloat] = [568, 667, 750, 832]
        for width in widths {
            let total = LandscapePanelLayout.panelWidth(in: width)
                + LandscapePanelLayout.contentLeadingPadding
                + LandscapePanelLayout.contentWidth(in: width)
            XCTAssertLessThanOrEqual(total, width + 0.001, "width \(width)")
        }
    }

    func test_lists_getMoreRoomThanTheControls() {
        XCTAssertGreaterThan(
            LandscapePanelLayout.contentWidth(in: 750),
            LandscapePanelLayout.panelWidth(in: 750)
        )
    }

    /// Both decode lists still fit side by side at the default text size.
    func test_bothLists_fitSideBySide() {
        let layout = TransmissionSectionLayout(
            availableWidth: LandscapePanelLayout.contentWidth(in: 750),
            rowWidth: DecodeRowMetrics.baseRowWidth,
            spacing: 25
        )
        XCTAssertNotEqual(layout, .single)
    }

    func test_widths_areNeverNegative() {
        XCTAssertEqual(LandscapePanelLayout.panelWidth(in: 0), 0)
        XCTAssertEqual(LandscapePanelLayout.contentWidth(in: 0), 0)
    }

    /// Only an iPhone in landscape has the empty gap over navigation bars,
    /// and only from iOS 26. Anywhere else a trim would hide the bar.
    func test_navigationBarGap_isTrimmedOnlyInPhoneLandscape() {
        XCTAssertEqual(LandscapeNavigationBar.emptyGap(isPhoneLandscape: false), 0)
        if #available(iOS 26.0, *) {
            XCTAssertEqual(LandscapeNavigationBar.emptyGap(isPhoneLandscape: true), 20)
        } else {
            XCTAssertEqual(LandscapeNavigationBar.emptyGap(isPhoneLandscape: true), 0)
        }
    }
}
