//
//  HelpTipTests.swift
//  ft_ham
//
//  The Show NEW GRID and Show NEW DXCC toggles shared one help tip, so tapping
//  either info button opened the same bubble under both rows. Each toggle now
//  has its own tip and text.
//

import XCTest
@testable import ft8_ham

final class HelpTipTests: XCTestCase {

    func testGridAndDXCCBadges_haveSeparateTips() {
        XCTAssertNotEqual(HelpTip.neededGridBadge, HelpTip.neededDXCCBadge)
    }

    func testGridAndDXCCBadges_explainTheirOwnBadge() {
        XCTAssertNotEqual(HelpTip.neededGridBadge.text, HelpTip.neededDXCCBadge.text)
        XCTAssertNotEqual(HelpTip.neededGridBadge.text, "Needed grid badge help", "The catalog entry is missing")
        XCTAssertNotEqual(HelpTip.neededDXCCBadge.text, "Needed DXCC badge help", "The catalog entry is missing")
    }

    /// Two tips with the same text are almost always one row reusing another's tip.
    func testEveryTip_hasDistinctNonEmptyText() {
        var seen: [String: HelpTip] = [:]
        for tip in HelpTip.allCases {
            XCTAssertFalse(tip.text.isEmpty, "\(tip) has no help text")
            if let other = seen[tip.text] {
                XCTFail("\(tip) and \(other) share the same help text")
            }
            seen[tip.text] = tip
        }
    }
}
