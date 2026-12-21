//
//  ADIFModeTests.swift
//  ft8_hamTests
//
//  FT4 QSOs were uploaded and exported as MODE=FT4, which is not an ADIF
//  mode: ADIF, LoTW, QRZ and eQSL list FT4 as a submode of MFSK.
//

import XCTest
@testable import ft8_ham

final class ADIFModeTests: XCTestCase {

    func testFT4IsMFSKSubmode() {
        let result = LogEntry.adifMode("FT4")
        XCTAssertEqual(result.mode, "MFSK")
        XCTAssertEqual(result.submode, "FT4")
    }

    func testFT8StaysAMode() {
        let result = LogEntry.adifMode("FT8")
        XCTAssertEqual(result.mode, "FT8")
        XCTAssertNil(result.submode)
    }

    func testEmptyModeIsFT8() {
        let result = LogEntry.adifMode("  ")
        XCTAssertEqual(result.mode, "FT8")
        XCTAssertNil(result.submode)
    }

    func testCaseAndSpacesAreNormalized() {
        let result = LogEntry.adifMode(" ft4 ")
        XCTAssertEqual(result.mode, "MFSK")
        XCTAssertEqual(result.submode, "FT4")
    }

    func testOtherMFSKSubmodes() {
        for mode in ["FT2", "FST4", "FST4W", "JS8", "Q65"] {
            XCTAssertEqual(LogEntry.adifMode(mode).mode, "MFSK", mode)
            XCTAssertEqual(LogEntry.adifMode(mode).submode, mode, mode)
        }
    }

    func testModesThatAreNotSubmodesAreKept() {
        for mode in ["SSB", "CW", "WSPR", "MFSK"] {
            XCTAssertEqual(LogEntry.adifMode(mode).mode, mode, mode)
            XCTAssertNil(LogEntry.adifMode(mode).submode, mode)
        }
    }

    /// Reading the written fields back gives the stored mode again.
    func testRoundTripWithImport() {
        for stored in ["FT8", "FT4", "SSB", "Q65"] {
            let written = LogEntry.adifMode(stored)
            XCTAssertEqual(LogbookManager.logbookMode(mode: written.mode, submode: written.submode ?? ""), stored, stored)
        }
    }
}
