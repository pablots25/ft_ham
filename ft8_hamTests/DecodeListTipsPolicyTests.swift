//
//  DecodeListTipsPolicyTests.swift
//  ft8_hamTests
//
//  The RX list tips must not load TipKit while the app is starting, and
//  must show one at a time: two in the narrow RX column pushed the TX/RX
//  buttons and the tab bar off screen on iOS 18.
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

    // MARK: - One tip at a time

    func test_whileTheReplyTipIsUp_onlyTheReplyTipShows() {
        XCTAssertEqual(DecodeListTipsPolicy.slot(replyTipInvalidated: false), .reply)
    }

    func test_onceTheReplyTipIsGone_onlyTheWatchTipShows() {
        XCTAssertEqual(DecodeListTipsPolicy.slot(replyTipInvalidated: true), .watch)
    }

    func test_neverBothTipsAtOnce() {
        for invalidated in [false, true] {
            let slot = DecodeListTipsPolicy.slot(replyTipInvalidated: invalidated)
            XCTAssertTrue(slot == .reply || slot == .watch)
        }
        XCTAssertNotEqual(
            DecodeListTipsPolicy.slot(replyTipInvalidated: false),
            DecodeListTipsPolicy.slot(replyTipInvalidated: true)
        )
    }
}
