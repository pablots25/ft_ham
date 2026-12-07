//
//  AppStatusBarTextTests.swift
//  ft8_hamTests
//
//  Wording of the app status bar: the band chip, its menu and the PSK
//  Reporter chip's state.
//

import XCTest
@testable import ft8_ham

final class AppStatusBarTextTests: XCTestCase {

    // MARK: - Band chip

    func testBandLabel_showsBandAndMode() {
        XCTAssertEqual(AppStatusBarText.bandLabel(band: .band20m, isFT4: false, customDialHz: 0), "20m · FT8")
        XCTAssertEqual(AppStatusBarText.bandLabel(band: .band40m, isFT4: true, customDialHz: 0), "40m · FT4")
    }

    func testBandLabel_customBandShowsTheDialFrequency() {
        let label = AppStatusBarText.bandLabel(band: .custom, isFT4: false, customDialHz: 14_074_000)
        XCTAssertEqual(label, "14.074 MHz · FT8")
    }

    func testBandLabel_customBandWithABadFrequencyDoesNotShowNaN() {
        let label = AppStatusBarText.bandLabel(band: .custom, isFT4: false, customDialHz: .nan)
        XCTAssertFalse(label.contains("nan"), label)
    }

    // MARK: - Band menu

    func testMenuTitle_showsTheDialFrequencyOfTheMode() throws {
        let ft8Hz = try XCTUnwrap(FT8Message.Band.band20m.frequency(for: .ft8))
        let ft4Hz = try XCTUnwrap(FT8Message.Band.band20m.frequency(for: .ft4))
        XCTAssertEqual(
            AppStatusBarText.menuTitle(band: .band20m, isFT4: false, customDialHz: 0),
            "20m  " + AppStatusBarText.megahertz(ft8Hz)
        )
        XCTAssertEqual(
            AppStatusBarText.menuTitle(band: .band20m, isFT4: true, customDialHz: 0),
            "20m  " + AppStatusBarText.megahertz(ft4Hz)
        )
    }

    func testMenuTitle_customUsesTheStoredDialFrequency() {
        XCTAssertEqual(
            AppStatusBarText.menuTitle(band: .custom, isFT4: false, customDialHz: 7_074_000),
            "Custom  7.074 MHz"
        )
    }

    func testMenuTitle_bandWithoutAFrequencyShowsItsNameAlone() {
        XCTAssertEqual(AppStatusBarText.menuTitle(band: .custom, isFT4: false, customDialHz: 0), "Custom")
    }

    /// Every band the menu lists must have a title.
    func testMenuTitle_everyListedBandHasATitle() {
        for band in FT8Message.Band.validBands {
            for isFT4 in [false, true] {
                let title = AppStatusBarText.menuTitle(band: band, isFT4: isFT4, customDialHz: 14_074_000)
                XCTAssertTrue(title.hasPrefix(band.rawValue), title)
            }
        }
    }

    // MARK: - PSK Reporter chip

    func testPSKState_waitingBeforeTheFirstSend() {
        XCTAssertEqual(AppStatusBarText.pskState(lastError: nil, lastSuccess: nil), .waiting)
    }

    func testPSKState_sentAfterASuccess() {
        XCTAssertEqual(AppStatusBarText.pskState(lastError: nil, lastSuccess: Date()), .sent)
    }

    func testPSKState_errorOutranksAnEarlierSuccess() {
        XCTAssertEqual(AppStatusBarText.pskState(lastError: "timeout", lastSuccess: Date()), .failed)
    }
}
