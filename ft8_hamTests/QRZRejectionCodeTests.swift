//
//  QRZRejectionCodeTests.swift
//  ft8_hamTests
//
//  QRZ upload rejections were all reported as `rejected`, so the analytics
//  could not tell a duplicate QSO from a bad API key. The REASON text is
//  sorted into fixed codes, and the text itself is never sent.
//

import XCTest
#if canImport(FTHamPremium)
import FTHamPremium
#endif

final class QRZRejectionCodeTests: XCTestCase {

    #if canImport(FTHamPremium)

    private func code(_ reason: String?) -> String {
        PremiumTelemetryErrorCode.qrzRejection(reason: reason)
    }

    func testDuplicate() {
        XCTAssertEqual(code("Unable to add QSO to database: duplicate"), "duplicate")
        XCTAssertEqual(code("DUPLICATE QSO"), "duplicate")
    }

    func testInvalidKey() {
        XCTAssertEqual(code("invalid api key"), "invalid_key")
        XCTAssertEqual(code("Access denied"), "invalid_key")
    }

    func testWrongCallsign() {
        XCTAssertEqual(code("wrong station_callsign for this logbook EA4XYZ"), "wrong_call")
        XCTAssertEqual(code("Callsign does not match logbook"), "wrong_call")
    }

    func testDuplicateWinsOverCallsignMention() {
        XCTAssertEqual(code("duplicate QSO for callsign K1ABC"), "duplicate")
    }

    func testUnknownOrMissingReasonFallsBackToRejected() {
        XCTAssertEqual(code(nil), "rejected")
        XCTAssertEqual(code(""), "rejected")
        XCTAssertEqual(code("Something else went wrong"), "rejected")
    }

    func testCodeNeverContainsReasonText() {
        let codes = ["duplicate", "invalid_key", "wrong_call", "rejected"]
        XCTAssertTrue(codes.contains(code("wrong station_callsign EA4XYZ")))
        XCTAssertTrue(codes.contains(code("EA4XYZ something odd")))
    }

    #endif
}
