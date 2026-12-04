//
//  LogbookRowExpandAnimationTests.swift
//  ft8_hamTests
//
//  Opening a QSO in the logbook list grew the cell first and drew the old
//  content centered in it, so the callsign dropped to the middle of the row
//  and climbed back over the details. The row content is now pinned to the
//  top of the cell, and only the chevron's rotation animates.
//

import SwiftUI
import XCTest
@testable import ft8_ham

final class LogbookRowExpandAnimationTests: XCTestCase {

    func testRowContentIsPinnedToTheTopOfTheCell() {
        XCTAssertEqual(LogbookRowCell.contentAlignment, .topLeading)
    }

    func testRowContentIsNotCenteredVertically() {
        XCTAssertNotEqual(LogbookRowCell.contentAlignment.vertical, .center)
        XCTAssertEqual(LogbookRowCell.contentAlignment.vertical, .top)
    }

    func testRowContentStartsAtTheLeadingEdge() {
        XCTAssertEqual(LogbookRowCell.contentAlignment.horizontal, .leading)
    }

    // MARK: - Chevron

    func testChevronPointsDownWhenClosed() {
        XCTAssertEqual(DisclosureChevronRotation.degrees(isExpanded: false), 0)
    }

    func testChevronPointsUpWhenOpen() {
        XCTAssertEqual(DisclosureChevronRotation.degrees(isExpanded: true), 180)
    }
}
