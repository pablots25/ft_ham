//
//  LogbookDataIntegrityTests.swift
//  ft_ham
//
//  Fixes from the architecture audit (Phase 0): ADIF grid and mode
//  interoperability, the backup kept after a log fails to load, the logbook
//  refresh after an edit, and locators that used to trap.
//

import XCTest
@testable import ft8_ham

final class LogbookDataIntegrityTests: XCTestCase {

    private var directory: URL!
    private var manager: LogbookManager!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("LogbookDataIntegrityTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        manager = LogbookManager(directoryURL: directory)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        manager = nil
        directory = nil
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func entry(
        _ callsign: String = "EA1AA",
        grid: String = "IN80",
        mode: String = "FT8",
        date: Date = Date(timeIntervalSince1970: 1_700_000_000)
    ) -> LogEntry {
        LogEntry(
            callsign: callsign, grid: grid, date: date, frequencyHz: 14_074_000,
            mode: mode, band: "20m", rstSent: "-10", rstRcvd: "-12",
            stationCallsign: nil, cqModifier: nil, mySigInfo: nil, country: nil, flag: nil
        )
    }

    private var logURL: URL { directory.appendingPathComponent("ft8_log.adi") }
    private var backupURL: URL { directory.appendingPathComponent("ft8_log.adi.bak") }

    private func writeImportFile(_ content: String) throws -> URL {
        let url = directory.appendingPathComponent("import-\(UUID().uuidString).adi")
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    // MARK: - GRIDSQUARE

    func testExportWritesGridsquareNotGrid() throws {
        let url = try XCTUnwrap(manager.exportToADIF([entry(grid: "FN31pr")]))
        let content = try String(contentsOf: url, encoding: .utf8)
        try? FileManager.default.removeItem(at: url)

        XCTAssertTrue(content.contains("<GRIDSQUARE:6>FN31pr"))
        XCTAssertFalse(content.contains("<GRID:"))
    }

    func testLoadReadsGridsquare() {
        let adif = "<CALL:5>K1ABC <GRIDSQUARE:4>FN31 <MODE:3>FT8 <BAND:3>20m <QSO_DATE:8>20250118 <TIME_ON:6>164215 <EOR>"
        XCTAssertEqual(manager.loadEntriesFromString(adif).first?.grid, "FN31")
    }

    func testLoadStillReadsLegacyGridTag() {
        let adif = "<CALL:5>K1ABC <GRID:4>FN31 <MODE:3>FT8 <BAND:3>20m <QSO_DATE:8>20250118 <TIME_ON:6>164215 <EOR>"
        XCTAssertEqual(manager.loadEntriesFromString(adif).first?.grid, "FN31")
    }

    func testGridsquareWinsOverGrid() {
        let adif = "<CALL:5>K1ABC <GRID:4>AA00 <GRIDSQUARE:4>FN31 <MODE:3>FT8 <QSO_DATE:8>20250118 <TIME_ON:6>164215 <EOR>"
        XCTAssertEqual(manager.loadEntriesFromString(adif).first?.grid, "FN31")
    }

    func testSaveAndLoadRoundTripKeepsGrid() throws {
        XCTAssertNotNil(manager.saveToADIF([entry(grid: "JN80ab")]))
        XCTAssertEqual(try manager.loadEntries().first?.grid, "JN80ab")
    }

    // MARK: - Mode

    func testMFSKSubmodeFT4IsImportedAsFT4() {
        XCTAssertEqual(LogbookManager.logbookMode(mode: "MFSK", submode: "FT4"), "FT4")
        XCTAssertEqual(LogbookManager.logbookMode(mode: "mfsk", submode: " ft4 "), "FT4")
    }

    func testFT8AndFT4AreKept() {
        XCTAssertEqual(LogbookManager.logbookMode(mode: "FT8", submode: ""), "FT8")
        XCTAssertEqual(LogbookManager.logbookMode(mode: "ft4", submode: ""), "FT4")
    }

    func testOtherModesAreNoLongerRewrittenAsFT8() {
        XCTAssertEqual(LogbookManager.logbookMode(mode: "SSB", submode: "USB"), "SSB")
        XCTAssertEqual(LogbookManager.logbookMode(mode: "CW", submode: ""), "CW")
    }

    func testMissingModeDefaultsToFT8() {
        XCTAssertEqual(LogbookManager.logbookMode(mode: "", submode: ""), "FT8")
        XCTAssertEqual(LogbookManager.logbookMode(mode: "  ", submode: ""), "FT8")
    }

    func testModeLengthIsComputed() throws {
        let url = try XCTUnwrap(manager.exportToADIF([entry(mode: "WSPR")]))
        let content = try String(contentsOf: url, encoding: .utf8)
        try? FileManager.default.removeItem(at: url)

        XCTAssertTrue(content.contains("<MODE:4>WSPR"))
        XCTAssertFalse(content.contains("<MODE:3>"))
    }

    func testAdifFieldCountsValueLength() {
        XCTAssertEqual(LogbookManager.adifField("CALL", "EA1AA"), "<CALL:5>EA1AA ")
        XCTAssertEqual(LogbookManager.adifField("MODE", "FT8"), "<MODE:3>FT8 ")
    }

    func testExportIsDeterministic() throws {
        let pota = LogEntry(
            callsign: "EA1AA", grid: "IN80", date: Date(timeIntervalSince1970: 1_700_000_000),
            frequencyHz: 14_074_000, mode: "FT8", band: "20m", rstSent: "-10", rstRcvd: "-12",
            stationCallsign: "EA4IQL", cqModifier: "POTA", mySigInfo: "EA-0001", country: nil, flag: nil
        )
        let first = try XCTUnwrap(manager.saveToADIF([pota])).absoluteURL
        let firstContent = try String(contentsOf: first, encoding: .utf8)
        _ = manager.saveToADIF([pota])
        let secondContent = try String(contentsOf: first, encoding: .utf8)
        XCTAssertEqual(firstContent, secondContent)
    }

    // MARK: - Import from other loggers

    func testImportOfStandardFT4RecordKeepsGridAndMode() throws {
        let file = """
        Exported by another logger
        <adif_ver:5>3.1.4
        <eoh>
        <call:6>DL1ABC <gridsquare:4>JO62 <mode:4>MFSK <submode:3>FT4 <band:3>20m <freq:9>14.080000 \
        <qso_date:8>20251201 <time_on:6>120000 <rst_sent:3>-05 <rst_rcvd:3>-08 <eor>
        """
        let url = try writeImportFile(file)

        let result = manager.previewADIF(url: url, existingEntries: [])

        XCTAssertNil(result.error)
        let imported = try XCTUnwrap(result.newEntries.first)
        XCTAssertEqual(imported.callsign, "DL1ABC")
        XCTAssertEqual(imported.grid, "JO62")
        XCTAssertEqual(imported.mode, "FT4")
    }

    // MARK: - Unreadable log

    func testUnreadableLogKeepsCopiesAndFreezesBackup() throws {
        // A good log, saved twice so the backup holds a readable copy.
        let good = [entry("EA1AA"), entry("EA2BB", date: Date(timeIntervalSince1970: 1_700_000_600))]
        _ = manager.saveInternalLog(good)
        _ = manager.saveInternalLog(good)
        let goodBackup = try Data(contentsOf: backupURL)

        // The log becomes unreadable.
        try Data([0xFF, 0xFE, 0x00, 0xC3]).write(to: logURL)

        XCTAssertThrowsError(try manager.loadEntries())
        XCTAssertTrue(manager.isBackupFrozen)

        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("ft8_log.unreadable-") && $0.hasSuffix(".adi") },
                      "The unreadable log must be kept: \(names)")
        XCTAssertTrue(names.contains { $0.hasPrefix("ft8_log.unreadable-") && $0.hasSuffix(".adi.bak") },
                      "The backup must be kept too: \(names)")

        // Two saves used to rotate the unreadable file, then the rebuilt one,
        // over the backup.
        _ = manager.saveInternalLog([entry("EA3CC")])
        _ = manager.saveInternalLog([entry("EA3CC")])
        XCTAssertEqual(try Data(contentsOf: backupURL), goodBackup)

        // The restore still finds the good log and unfreezes the backup.
        let restored = try manager.restoreFromBackup()
        XCTAssertEqual(Set(restored.map(\.callsign)), ["EA1AA", "EA2BB"])
        XCTAssertFalse(manager.isBackupFrozen)
    }

    func testReadableLogDoesNotFreezeBackup() throws {
        _ = manager.saveInternalLog([entry()])
        _ = try manager.loadEntries()
        XCTAssertFalse(manager.isBackupFrozen)

        _ = manager.saveInternalLog([entry(), entry("EA2BB")])
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
    }

    func testRestoreKeepsQSOsLoggedAfterTheFailedLoad() {
        let restored = [entry("EA1AA"), entry("EA2BB", date: Date(timeIntervalSince1970: 1_700_000_600))]
        let duplicate = entry("EA1AA")
        let session = entry("EA3CC", date: Date(timeIntervalSince1970: 1_700_001_200))

        let merged = FT8ViewModel.mergeRestoredLogbook(restored, keeping: [duplicate, session])

        XCTAssertEqual(merged.map(\.callsign), ["EA1AA", "EA2BB", "EA3CC"])
    }

    func testRestoreWithNothingInMemoryIsTheBackup() {
        let restored = [entry("EA1AA")]
        XCTAssertEqual(FT8ViewModel.mergeRestoredLogbook(restored, keeping: []).map(\.callsign), ["EA1AA"])
    }

    // MARK: - Logbook refresh after an edit

    @MainActor
    func testEditingAQSOInPlaceChangesTheRevision() {
        let vm = FT8ViewModel(
            audioManager: MockAudioManager(),
            engine: MockMessageDecoder(),
            logbookManager: manager
        )
        vm.qsoList = [entry("EA1AA"), entry("EA2BB", date: Date(timeIntervalSince1970: 1_700_000_600))]
        let before = vm.qsoListRevision
        let countBefore = vm.qsoList.count
        let firstBefore = vm.qsoList.first?.id

        let edited = LogEntry(
            id: vm.qsoList[1].id, callsign: "EA2BB", grid: "IN70", date: vm.qsoList[1].date,
            frequencyHz: 14_074_000, mode: "FT8", band: "20m", rstSent: "-1", rstRcvd: "-2",
            stationCallsign: nil, cqModifier: nil, mySigInfo: nil, country: nil, flag: nil
        )
        vm.qsoList[1] = edited

        // What the Logbook used to watch did not change...
        XCTAssertEqual(vm.qsoList.count, countBefore)
        XCTAssertEqual(vm.qsoList.first?.id, firstBefore)
        // ...but the revision it watches now does.
        XCTAssertNotEqual(vm.qsoListRevision, before)
    }

    // MARK: - QSO editor modes

    func testEditorModeOptionsIncludeAnImportedMode() {
        XCTAssertEqual(QSOEditView.modeOptions(for: "FT8"), ["FT8", "FT4"])
        XCTAssertEqual(QSOEditView.modeOptions(for: ""), ["FT8", "FT4"])
        XCTAssertEqual(QSOEditView.modeOptions(for: "SSB"), ["FT8", "FT4", "SSB"])
    }
}

// MARK: - Maidenhead

final class MaidenheadLocatorTests: XCTestCase {

    func testSquareCenter() throws {
        let center = try XCTUnwrap(MaidenheadLocator.parse("IN80")?.center)
        // Same formula the statistics used: field*20-180 + square*2 + 1.
        XCTAssertEqual(center.lon, -3.0, accuracy: 1e-9)
        XCTAssertEqual(center.lat, 40.5, accuracy: 1e-9)
    }

    func testSubsquareCenterAnyCase() throws {
        let lower = try XCTUnwrap(MaidenheadLocator.parse("fn31pr")?.center)
        let upper = try XCTUnwrap(MaidenheadLocator.parse("FN31PR")?.center)
        XCTAssertEqual(lower.lat, upper.lat, accuracy: 1e-12)
        XCTAssertEqual(lower.lon, upper.lon, accuracy: 1e-12)
        XCTAssertEqual(upper.lon, -72.708_333, accuracy: 1e-5)
        XCTAssertEqual(upper.lat, 41.729_166, accuracy: 1e-5)
    }

    func testMalformedLocatorsAreRejected() {
        for text in ["", "IN8", "12AB", "ZZ00", "SA00", "IN8X", "JN%0", "ＪＮ80", "I N80"] {
            XCTAssertNil(MaidenheadLocator.parse(text), "\(text) should not parse")
        }
    }

    func testBadSubsquareFallsBackToTheSquare() throws {
        // A digit, a symbol, or a letter past "x" where the subsquare belongs
        // used to underflow `char - 97` and trap.
        for text in ["JN8012", "JN80 1", "JN80a1", "JN80zz", "JN80@@", "JN80é1"] {
            let parsed = try XCTUnwrap(MaidenheadLocator.parse(text), text)
            XCTAssertNil(parsed.lonSubsquare, text)
            XCTAssertEqual(parsed.width, 2.0, text)
        }
    }

    func testGridPolygonDoesNotTrapOnMalformedInput() {
        for text in ["12AB", "JN8012", "JN80 1", "!!00", "JN80@@", "00000000"] {
            _ = MaidenheadGrid.gridPolygon(for: text)
        }
        XCTAssertNil(MaidenheadGrid.gridPolygon(for: "12AB"))
        XCTAssertEqual(MaidenheadGrid.gridPolygon(for: "JN8012")?.count, 4)
    }

    func testGridPolygonMatchesPreviousGeometry() throws {
        let square = try XCTUnwrap(MaidenheadGrid.gridPolygon(for: "IN80"))
        XCTAssertEqual(square[0].latitude, 40.0, accuracy: 1e-9)
        XCTAssertEqual(square[0].longitude, -4.0, accuracy: 1e-9)
        XCTAssertEqual(square[2].latitude, 41.0, accuracy: 1e-9)
        XCTAssertEqual(square[2].longitude, -2.0, accuracy: 1e-9)

        let sub = try XCTUnwrap(MaidenheadGrid.gridPolygon(for: "IN80ab"))
        XCTAssertEqual(sub[0].longitude, -4.0, accuracy: 1e-9)
        XCTAssertEqual(sub[0].latitude, 40.0 + 2.5 / 60.0, accuracy: 1e-9)
        XCTAssertEqual(sub[2].longitude - sub[0].longitude, 5.0 / 60.0, accuracy: 1e-9)
    }

    func testStatisticsGridToCoordinateNoLongerTraps() throws {
        XCTAssertNil(ft8_ham.StatisticsEngine.gridToCoordinate("12AB"))
        let fallback = try XCTUnwrap(ft8_ham.StatisticsEngine.gridToCoordinate("JN8012"))
        let square = try XCTUnwrap(ft8_ham.StatisticsEngine.gridToCoordinate("JN80"))
        XCTAssertEqual(fallback.lat, square.lat, accuracy: 1e-12)
        XCTAssertEqual(fallback.lon, square.lon, accuracy: 1e-12)
    }
}

#if canImport(FTHamPremium)
import FTHamPremium

/// The premium statistics keep their own copy of the conversion.
final class PremiumGridToCoordinateTests: XCTestCase {

    func testBadSubsquareNoLongerTraps() throws {
        let fallback = try XCTUnwrap(FTHamPremium.StatisticsEngine.gridToCoordinate("JN8012"))
        let square = try XCTUnwrap(FTHamPremium.StatisticsEngine.gridToCoordinate("JN80"))
        XCTAssertEqual(fallback.lat, square.lat, accuracy: 1e-12)
        XCTAssertEqual(fallback.lon, square.lon, accuracy: 1e-12)
        _ = FTHamPremium.StatisticsEngine.gridToCoordinate("JN80 1")
        _ = FTHamPremium.StatisticsEngine.gridToCoordinate("JN80@@")
    }

    func testValidSubsquareUnchanged() throws {
        let center = try XCTUnwrap(FTHamPremium.StatisticsEngine.gridToCoordinate("FN31pr"))
        XCTAssertEqual(center.lon, -72.708_333, accuracy: 1e-5)
        XCTAssertEqual(center.lat, 41.729_166, accuracy: 1e-5)
    }

    func testNonASCIIDigitIsRejected() {
        XCTAssertNil(FTHamPremium.StatisticsEngine.gridToCoordinate("JN٨٠"))
    }
}
#endif
