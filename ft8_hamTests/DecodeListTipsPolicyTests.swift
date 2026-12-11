//
//  DecodeListTipsPolicyTests.swift
//  ft8_hamTests
//
//  The RX list tips must not load TipKit while the app is starting.
//

import XCTest
@testable import ft8_ham

final class DecodeListTipsPolicyTests: XCTestCase {
    func test_firstList_waitsTheWholeLaunchDelay() {
        XCTAssertEqual(
            DecodeListTipsPolicy.remainingDelay(sinceFirstList: 0),
            .seconds(DecodeListTipsPolicy.launchDelay)
        )
        XCTAssertGreaterThan(DecodeListTipsPolicy.launchDelay, 0)
    }

    func test_listShownDuringTheDelay_waitsOnlyTheRest() {
        XCTAssertEqual(
            DecodeListTipsPolicy.remainingDelay(sinceFirstList: 2),
            .seconds(DecodeListTipsPolicy.launchDelay - 2)
        )
    }

    func test_listShownAfterTheDelay_doesNotWait() {
        XCTAssertEqual(DecodeListTipsPolicy.remainingDelay(sinceFirstList: 5), .zero)
        XCTAssertEqual(DecodeListTipsPolicy.remainingDelay(sinceFirstList: 3_600), .zero)
    }

    func test_aClockThatGoesBack_neverWaitsLonger() {
        XCTAssertEqual(
            DecodeListTipsPolicy.remainingDelay(sinceFirstList: -60),
            .seconds(DecodeListTipsPolicy.launchDelay)
        )
    }
}
