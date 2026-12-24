//
//  eQSLDebugUploadTests.swift
//  ft8_hamTests
//
//  The app has no manual QSO entry, so the Debug screen can send the
//  latest logbook QSO to eQSL to check the upload. These cover that path.
//

import XCTest
@testable import ft8_ham
#if canImport(FTHamPremium)
import FTHamPremium
#endif

#if DEBUG
@MainActor
final class eQSLDebugUploadTests: XCTestCase {

    private var mockEQSL: MockEQSLService!
    private var manager: LogSyncManager!

    override func setUp() async throws {
        mockEQSL = MockEQSLService()
        manager = LogSyncManager(qrzService: MockQRZService(), lotwService: MockLoTWService(), eqslService: mockEQSL)
    }

    override func tearDown() async throws {
        for key in ["qrzAutoUpload", "lotwAutoUpload", "eqslAutoUpload",
                    "pendingQRZIDs", "pendingLoTWIDs", "pendingEQSLIDs"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        manager = nil
        mockEQSL = nil
    }

    private func entry(_ callsign: String, at seconds: TimeInterval, mode: String = "FT8") -> LogEntry {
        LogEntry(callsign: callsign, grid: "IN80", date: Date(timeIntervalSince1970: seconds),
                 frequencyHz: 14_074_000, mode: mode, band: "20m", rstSent: "-10", rstRcvd: "-12",
                 stationCallsign: "EA4IQL", cqModifier: nil, mySigInfo: nil, country: nil, flag: nil)
    }

    func testLatestEntryIsTheNewestByDateNotTheLastInTheList() {
        let older = entry("K1AAA", at: 1_700_000_000)
        let newer = entry("K1BBB", at: 1_700_100_000)
        XCTAssertEqual(LogSyncManager.latestEntry(in: [newer, older])?.callsign, "K1BBB")
        XCTAssertNil(LogSyncManager.latestEntry(in: []))
    }

    func testUploadsTheQSOEvenWithAutoUploadOff() async {
        UserDefaults.standard.set(false, forKey: "eqslAutoUpload")
        mockEQSL.hasCredentials = true
        let qso = entry("K1BBB", at: 1_700_100_000, mode: "FT4")

        let result = await manager.uploadToEQSLNow(qso)

        XCTAssertTrue(result.success)
        XCTAssertEqual(mockEQSL.uploadADIFCallCount, 1)
        let adif = mockEQSL.lastUploadedADIF ?? ""
        XCTAssertTrue(adif.contains("<CALL:5>K1BBB"), adif)
        // The same ADIF a real upload sends.
        XCTAssertEqual(adif, manager.buildSingleEntryADIF(qso))
    }

    func testNoCredentialsDoesNotCallEQSL() async {
        mockEQSL.hasCredentials = false
        let result = await manager.uploadToEQSLNow(entry("K1BBB", at: 1_700_100_000))
        XCTAssertFalse(result.success)
        XCTAssertNotNil(result.errorMessage)
        XCTAssertEqual(mockEQSL.uploadADIFCallCount, 0)
    }

    func testFailureMessageIsPassedOn() async {
        mockEQSL.hasCredentials = true
        mockEQSL.uploadResult = eQSLUploadResult(success: false, errorMessage: "eQSL did not accept the callsign or password.")
        let result = await manager.uploadToEQSLNow(entry("K1BBB", at: 1_700_100_000))
        XCTAssertFalse(result.success)
        XCTAssertEqual(result.errorMessage, "eQSL did not accept the callsign or password.")
    }

    func testTestUploadLeavesThePendingSetAlone() async {
        mockEQSL.hasCredentials = true
        _ = await manager.uploadToEQSLNow(entry("K1BBB", at: 1_700_100_000))
        XCTAssertTrue(manager.pendingEQSLIDs.isEmpty)
    }
}
#endif

#if DEBUG
/// The confirmation before a Debug test upload names the QSO, and the
/// upload waits long enough for eQSL.
final class eQSLDebugConfirmationTests: XCTestCase {

    func testSummaryNamesTheQSOInUTC() {
        let entry = LogEntry(callsign: "EA1ABC", grid: "IN80", date: Date(timeIntervalSince1970: 1_766_318_400),
                             frequencyHz: 14_074_000, mode: "FT8", band: "20m", rstSent: "-10", rstRcvd: "-12",
                             stationCallsign: "EA4IQL", cqModifier: nil, mySigInfo: nil, country: nil, flag: nil)
        XCTAssertEqual(DebugSettingsView.eqslTestSummary(entry), "EA1ABC, 20m FT8, 2025-12-21 12:00 UTC")
    }

    #if canImport(FTHamPremium)
    /// The phone timed out after 30 s on a real upload.
    func testUploadWaitsLongerThanThirtySeconds() {
        XCTAssertGreaterThanOrEqual(eQSLUploadRequest.timeout, 120)
    }

    func testTimeoutIsRecognized() {
        XCTAssertTrue(eQSLUploadRequest.isTimeout(URLError(.timedOut)))
        XCTAssertFalse(eQSLUploadRequest.isTimeout(URLError(.notConnectedToInternet)))
        XCTAssertFalse(eQSLUploadRequest.isTimeout(CocoaError(.fileReadNoPermission)))
    }
    #endif
}
#endif
