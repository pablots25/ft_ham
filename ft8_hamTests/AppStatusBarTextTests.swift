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
    //
    // The plain chip uses the dashboard chip's states, so each color means
    // the same in both: green sent in the last 10 minutes, orange nothing
    // sent lately, red error, gray paused.

    private func state(
        hasReceiver: Bool = true,
        lastSuccess: Date? = nil,
        lastError: String? = nil,
        now: Date
    ) -> PSKReporterIndicatorState? {
        PSKReporterDashboard.indicatorState(
            isEnabled: true,
            reportsCurrentMode: true,
            hasReceiver: hasReceiver,
            lastSuccess: lastSuccess,
            lastError: lastError,
            now: now
        )
    }

    func testPSKChip_waitingIsOrangeBeforeTheFirstSend() {
        let now = Date()
        XCTAssertEqual(state(now: now), .waiting)
        XCTAssertEqual(PSKReporterFormat.color(for: .waiting), .orange)
        XCTAssertEqual(
            AppStatusBarText.pskHelp(state: .waiting, sent: 0, lastError: nil),
            String(localized: "PSK Reporter: waiting for the first report")
        )
    }

    func testPSKChip_greenOnlyWithinTheActiveWindow() {
        let now = Date()
        let recent = now.addingTimeInterval(-60)
        let old = now.addingTimeInterval(-(PSKReporterDashboard.activeWindow + 60))
        XCTAssertEqual(state(lastSuccess: recent, now: now), .active)
        XCTAssertEqual(state(lastSuccess: old, now: now), .waiting)
        XCTAssertEqual(PSKReporterFormat.color(for: .active), .green)
    }

    func testPSKChip_waitingAfterEarlierSendsStillCountsThem() {
        let help = AppStatusBarText.pskHelp(state: .waiting, sent: 12, lastError: nil)
        XCTAssertEqual(help, String(format: String(localized: "PSK Reporter: %lld reports sent"), Int64(12)))
    }

    func testPSKChip_errorOutranksAnEarlierSuccess() {
        let now = Date()
        XCTAssertEqual(state(lastSuccess: now, lastError: "timeout", now: now), .error)
        XCTAssertEqual(PSKReporterFormat.color(for: .error), .red)
        XCTAssertTrue(AppStatusBarText.pskHelp(state: .error, sent: 3, lastError: "timeout").contains("timeout"))
    }

    func testPSKChip_pausedIsGrayWithoutAStation() {
        let now = Date()
        XCTAssertEqual(state(hasReceiver: false, lastSuccess: now, now: now), .paused)
        XCTAssertEqual(PSKReporterFormat.color(for: .paused), .gray)
        XCTAssertEqual(
            AppStatusBarText.pskHelp(state: .paused, sent: 0, lastError: nil),
            String(format: String(localized: "PSK Reporter: %@"), PSKReporterFormat.title(for: .paused))
        )
    }
}
