//
//  LogbookManager.swift
//  ft_ham
//
//  Created by Pablo Turrion on 1/1/26.
//

import Foundation
import SwiftUI

// MARK: - Log Sync Status

/// Upload/confirmation status for a single QSO in an external logbook service.
/// ✗ local → ✓ uploaded → ★ confirmed
enum LogSyncStatus: String, Codable, Sendable {
    case notUploaded   // QSO exists only locally
    case pending       // Queued for upload; network unavailable or retry in progress
    case uploaded      // Successfully delivered to remote service
    case confirmed     // Remote service confirmed the QSO (award credit)
    case duplicate     // Remote service rejected as duplicate
    case rejected      // Remote service rejected with a permanent error
}

// MARK: - ImportResult

struct ImportResult {
    let imported: Int
    let skipped: Int
    let error: String?

    /// Number of entries skipped because they were duplicates of existing entries.
    var duplicates: Int { skipped }

    init(imported: Int, skipped: Int, error: String? = nil) {
        self.imported = imported
        self.skipped = skipped
        self.error = error
    }
}

// MARK: - LogbookError

enum LogbookError: Error, LocalizedError {
    case noBackupAvailable
    var errorDescription: String? {
        switch self {
        case .noBackupAvailable:
            return "No backup file is available to restore from."
        }
    }
}

// MARK: - LogEntry

struct LogEntry: Identifiable {
    let id: UUID
    let callsign: String
    let grid: String
    let date: Date              // Always UTC instant
    let frequencyHz: Double?
    let mode: String
    let band: String
    let rstSent: String
    let rstRcvd: String
    let stationCallsign: String?
    let cqModifier: String?
    let mySigInfo: String?
    let country: String?        // Resolved country name from CountryResolver
    let flag: String?           // Cached flag emoji for performance

    // MARK: Sync Status
    var qrzStatus: LogSyncStatus
    var lotwStatus: LogSyncStatus

    init(
        id: UUID = UUID(),
        callsign: String,
        grid: String,
        date: Date,
        frequencyHz: Double?,
        mode: String,
        band: String,
        rstSent: String,
        rstRcvd: String,
        stationCallsign: String?,
        cqModifier: String?,
        mySigInfo: String?,
        country: String?,
        flag: String?,
        qrzStatus: LogSyncStatus = .notUploaded,
        lotwStatus: LogSyncStatus = .notUploaded
    ) {
        self.id = id
        self.callsign = callsign
        self.grid = grid
        self.date = date
        self.mode = mode
        self.band = band
        self.rstSent = rstSent
        self.rstRcvd = rstRcvd
        self.stationCallsign = stationCallsign
        self.cqModifier = cqModifier
        self.mySigInfo = mySigInfo
        self.country = country
        self.flag = flag
        self.frequencyHz = frequencyHz
        self.qrzStatus = qrzStatus
        self.lotwStatus = lotwStatus
    }
}

extension LogEntry {
    /// Modes that ADIF lists as submodes of MFSK. They are written as
    /// `MODE=MFSK` with `SUBMODE=<mode>`, as LoTW, QRZ and eQSL expect.
    static let adifMFSKSubmodes: Set<String> = ["FT4", "FT2", "FST4", "FST4W", "JS8", "Q65"]

    /// The ADIF `MODE` and, when there is one, `SUBMODE` for a stored mode.
    /// FT4 is `MODE=MFSK SUBMODE=FT4`. An empty mode is FT8, as logs written
    /// by early versions always were. `LogbookManager.logbookMode` reads it back.
    static func adifMode(_ stored: String) -> (mode: String, submode: String?) {
        let mode = stored.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if mode.isEmpty { return ("FT8", nil) }
        if adifMFSKSubmodes.contains(mode) { return ("MFSK", mode) }
        return (mode, nil)
    }
}

extension LogEntry {
    /// Text stored for a signal report that never arrived. Entries logged
    /// before 1.3.1 stored "Invalid" instead.
    static let missingReport = ""

    /// The report as stored in the log, or `missingReport` when it is unknown.
    static func storedReport(snr: Int, invalidSNR: Int = Int.min) -> String {
        snr == invalidSNR ? missingReport : String(snr)
    }

    /// The report to write to an ADIF field, or `nil` to leave the field out.
    /// Covers empty reports and the "Invalid" text older entries hold.
    static func adifReport(_ stored: String) -> String? {
        let trimmed = stored.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.caseInsensitiveCompare("Invalid") != .orderedSame else {
            return nil
        }
        return trimmed
    }

    /// The report to prefill in the QSO editor. A missing report, or the
    /// "Invalid" text older entries hold, starts as an empty field.
    static func editableReport(_ stored: String) -> String {
        adifReport(stored) ?? missingReport
    }

    /// The report to show in the logbook, with a placeholder when it is missing.
    static func displayReport(_ stored: String) -> String {
        adifReport(stored) ?? missingReportPlaceholder
    }

    /// Shown in the logbook in place of a missing report.
    static let missingReportPlaceholder = "--"
}

final class LogbookManager: LogbookManaging {
    private let appLogger = AppLogger(category: "LOGBK")
    
    private let persistentFileName = "ft8_log.adi"
    private let backupFileName = "ft8_log.adi.bak"
    private let adifHeader = "ADIF Export from FT8Ham\n<ADIF_VER:5>3.1.4\n<EOH>\n"

    var hasBackup: Bool {
        guard let backupURL = getBackupURL() else { return false }
        return FileManager.default.fileExists(atPath: backupURL.path)
    }
    
    // MARK: - Export filename with timestamp (for user exports)
    private var exportFileName: String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd_HHmm"

        let timestamp = formatter.string(from: Date())
        return "FT_HAM_Log_\(timestamp).adif"
    }
    
    // MARK: - Filtering
    func filterEntries(_ entries: [LogEntry], from startDate: Date?, to endDate: Date?) -> [LogEntry] {
        var filtered = entries
        
        if let start = startDate {
            // Start of the start date (00:00:00 UTC)
            let calendar = Calendar(identifier: .gregorian)
            var components = calendar.dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: start)
            components.hour = 0
            components.minute = 0
            components.second = 0
            if let startOfDay = calendar.date(from: components) {
                filtered = filtered.filter { $0.date >= startOfDay }
            }
        }
        
        if let end = endDate {
            // End of the end date (23:59:59 UTC)
            let calendar = Calendar(identifier: .gregorian)
            var components = calendar.dateComponents(in: TimeZone(secondsFromGMT: 0)!, from: end)
            components.hour = 23
            components.minute = 59
            components.second = 59
            if let endOfDay = calendar.date(from: components) {
                filtered = filtered.filter { $0.date <= endOfDay }
            }
        }
        
        return filtered
    }

    func filterEntriesSince(_ entries: [LogEntry], since date: Date, upTo upperBound: Date = Date()) -> [LogEntry] {
        entries.filter { $0.date > date && $0.date <= upperBound }
    }

    /// Set when the log file could not be read. While it is set, saving does
    /// not rotate the backup: the backup is then the last copy that loaded,
    /// and copying the unreadable file (or a log rebuilt without it) over it
    /// would lose the logbook after two saves. Cleared by a successful
    /// restore or load.
    private(set) var isBackupFrozen = false

    /// Folder of the log file. Tests point it at a temporary folder.
    private let directoryURL: URL?

    init(directoryURL: URL? = nil) {
        self.directoryURL = directoryURL
    }

    // MARK: - Load entries from disk
    func loadEntries() throws -> [LogEntry] {
        guard let fileURL = getFileURL() else { return [] }
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }

        let content: String
        do {
            content = try String(contentsOf: fileURL, encoding: .utf8)
        } catch {
            isBackupFrozen = true
            quarantineUnreadableLog()
            throw error
        }
        isBackupFrozen = false

        let records = content.components(separatedBy: "<EOR>")
        var loadedEntries: [LogEntry] = []

        for record in records where record.contains("<CALL") {
            loadedEntries.append(parseRecord(record))
        }

        return loadedEntries.reversed()
    }
    
    func saveInternalLog(_ qsoList: [LogEntry]) -> URL? {
        createBackup()
        return saveToADIF(qsoList)
    }

    // MARK: - Clear logbook (disk + header reset)
    func clearLogbook() {
        guard let fileURL = getFileURL() else { return }
        
        do {
            if FileManager.default.fileExists(atPath: fileURL.path) {
                try FileManager.default.removeItem(at: fileURL)
                appLogger.info("Removed existing ADIF log file")
            }
            
            try adifHeader.write(to: fileURL, atomically: true, encoding: .utf8)
            appLogger.info("Recreated empty ADIF log with header")
        } catch {
            appLogger.error("Failed to clear logbook: \(error.localizedDescription)")
        }
    }

    // MARK: - Backup & Restore

    private func createBackup() {
        guard !isBackupFrozen else {
            appLogger.warning("Logbook backup not rotated: the log file could not be read at launch")
            return
        }
        guard let fileURL = getFileURL(),
              let backupURL = getBackupURL(),
              FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            if FileManager.default.fileExists(atPath: backupURL.path) {
                try FileManager.default.removeItem(at: backupURL)
            }
            try FileManager.default.copyItem(at: fileURL, to: backupURL)
            appLogger.info("Created logbook backup")
        } catch {
            appLogger.error("Failed to create logbook backup: \(error.localizedDescription)")
        }
    }

    func restoreFromBackup() throws -> [LogEntry] {
        guard let backupURL = getBackupURL(),
              let fileURL = getFileURL() else {
            throw LogbookError.noBackupAvailable
        }
        guard FileManager.default.fileExists(atPath: backupURL.path) else {
            throw LogbookError.noBackupAvailable
        }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
        try FileManager.default.copyItem(at: backupURL, to: fileURL)
        appLogger.info("Restored logbook from backup")
        // A successful load clears `isBackupFrozen`.
        return try loadEntries()
    }

    /// Copies the log file and its backup next to them under names nothing
    /// else writes to, so an unreadable log can still be recovered by hand
    /// whatever the operator does next.
    private func quarantineUnreadableLog() {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())

        for (source, suffix) in [(getFileURL(), "adi"), (getBackupURL(), "adi.bak")] {
            guard let source, FileManager.default.fileExists(atPath: source.path) else { continue }
            let target = source.deletingLastPathComponent()
                .appendingPathComponent("ft8_log.unreadable-\(stamp).\(suffix)")
            guard !FileManager.default.fileExists(atPath: target.path) else { continue }
            do {
                try FileManager.default.copyItem(at: source, to: target)
                appLogger.warning("Kept a copy of the unreadable logbook as \(target.lastPathComponent)")
            } catch {
                appLogger.error("Could not keep a copy of the unreadable logbook: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - ADIF Parsing (UTC)
    private func parseRecord(_ record: String) -> LogEntry {
        // One linear scan of the record; the previous implementation compiled
        // a regular expression per field (14 per record) on every load.
        let fields = Self.parseFields(record)
        func extractField(_ record: String, field: String) -> String {
            fields[field] ?? ""
        }

        let call = extractField(record, field: "CALL")
        // GRIDSQUARE is the ADIF field. Logs written before 1.3.4 used GRID.
        let gridSquare = extractField(record, field: "GRIDSQUARE")
        let grid = gridSquare.isEmpty ? extractField(record, field: "GRID") : gridSquare
        let band = extractField(record, field: "BAND")
        let rSent = extractField(record, field: "RST_SENT")
        let rRcvd = extractField(record, field: "RST_RCVD")
        let mySig = extractField(record, field: "MY_SIG")
        let mySigInfo = extractField(record, field: "MY_SIG_INFO")
        // Dedicated activation fields (ADIF 3.1.5+) — used as fallback when MY_SIG_INFO absent
        let potaRef = extractField(record, field: "MY_POTA_REF")
        let sotaRef = extractField(record, field: "MY_SOTA_REF")
        let wwffRef = extractField(record, field: "MY_WWFF_REF")
        let iotaRef = extractField(record, field: "MY_IOTA_REF")
        let stationCall = extractField(record, field: "STATION_CALLSIGN")
        let qsoDateRaw = extractField(record, field: "QSO_DATE")
        let timeOnRaw = extractField(record, field: "TIME_ON")
        let freqRaw = extractField(record, field: "FREQ")
        let modeRaw = extractField(record, field: "MODE")
        let submodeRaw = extractField(record, field: "SUBMODE")

        let qsoDate = qsoDateRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        let timeOnClean = timeOnRaw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .filter(\.isNumber)

        var parsedDate: Date?

        if qsoDate.count == 8 {

            let normalizedTime: String

            switch timeOnClean.count {
            case 4: // HHmm
                normalizedTime = timeOnClean + "00"
            case 6: // HHmmss
                normalizedTime = timeOnClean
            default:
                normalizedTime = ""
            }

            if normalizedTime.count == 6 {
                parsedDate = Self.dateTimeFormatterHHmmss
                    .date(from: qsoDate + normalizedTime)
            }
        }

        if parsedDate == nil {
            appLogger.warning(
                "Failed to parse QSO date for CALL \(call). Falling back to epoch."
            )
        }

        let parsedFrequencyHz: Double? = {
            let clean = freqRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, let mhz = Double(clean), mhz > 0 else { return nil }
            return mhz * 1_000_000
        }()

        let mode = Self.logbookMode(mode: modeRaw, submode: submodeRaw)
        let countryInfo = CountryResolver.countryAndCoordinates(for: call)

        // Resolve MY_SIG from dedicated fields when the generic MY_SIG tag is absent
        let resolvedMySig: String = {
            if !mySig.isEmpty { return mySig }
            if !potaRef.isEmpty { return "POTA" }
            if !sotaRef.isEmpty { return "SOTA" }
            if !wwffRef.isEmpty { return "WWFF" }
            if !iotaRef.isEmpty { return "IOTA" }
            return ""
        }()

        // Resolve reference: prefer MY_SIG_INFO, then the specific dedicated field
        let resolvedSigInfo: String = {
            if !mySigInfo.isEmpty { return mySigInfo }
            switch resolvedMySig {
            case "POTA": return potaRef
            case "SOTA": return sotaRef
            case "WWFF": return wwffRef
            case "IOTA": return iotaRef
            default: return ""
            }
        }()

        return LogEntry(
            callsign: call,
            grid: grid,
            date: parsedDate ?? Date(timeIntervalSince1970: 0),
            frequencyHz: parsedFrequencyHz,
            mode: mode,
            band: band,
            rstSent: rSent,
            rstRcvd: rRcvd,
            stationCallsign: stationCall.isEmpty ? nil : stationCall,
            cqModifier: resolvedMySig.isEmpty ? nil : resolvedMySig,
            mySigInfo: resolvedSigInfo.isEmpty ? nil : resolvedSigInfo,
            country: countryInfo.country,
            flag: FlagUtility.flag(for: countryInfo.country)
        )
    }

    /// The mode stored for an ADIF record. ADIF files from other programs log
    /// FT4 as `MODE=MFSK` with `SUBMODE=FT4`, so an MFSK submode is the mode.
    /// Other modes are kept as they are: rewriting them as FT8, as before,
    /// turned imported FT4, SSB or CW QSOs into FT8 ones. A record with no mode
    /// is FT8, as logs written by early versions always were.
    static func logbookMode(mode: String, submode: String) -> String {
        let mode = mode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let submode = submode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if mode == "MFSK", !submode.isEmpty { return submode }
        return mode.isEmpty ? "FT8" : mode
    }

    /// One `<NAME:length>value ` ADIF field, its length counted from the
    /// value. A fixed length breaks the record for a value of another size.
    static func adifField(_ name: String, _ value: String) -> String {
        "<\(name):\(value.count)>\(value) "
    }

    /// Splits an ADIF record into `TAG → value` (first occurrence wins, tags
    /// uppercased, values trimmed). Values run from the end of the tag to the
    /// next `<`, matching the previous regex-based extractor.
    static func parseFields(_ record: String) -> [String: String] {
        var fields: [String: String] = [:]
        var cursor = record.startIndex
        let end = record.endIndex
        while cursor < end, let open = record[cursor...].firstIndex(of: "<") {
            guard let close = record[open...].firstIndex(of: ">") else { break }
            let tag = record[record.index(after: open)..<close]
            // Only "<NAME:len[:type]>" tags carry a value; skip <EOH>, <EOR>...
            if let colon = tag.firstIndex(of: ":") {
                let name = tag[..<colon].uppercased()
                let valueStart = record.index(after: close)
                let valueEnd = record[valueStart...].firstIndex(of: "<") ?? end
                if fields[name] == nil {
                    fields[name] = record[valueStart..<valueEnd]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                cursor = valueEnd
            } else {
                cursor = record.index(after: close)
            }
        }
        return fields
    }


    // MARK: - Import from external ADIF file
    func previewADIF(url: URL, existingEntries: [LogEntry]) -> (newEntries: [LogEntry], skipped: Int, error: String?) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let content: String
        do {
            content = try String(contentsOf: url, encoding: .utf8)
        } catch {
            let message = "Could not read the ADIF file: \(error.localizedDescription)"
            appLogger.error("previewADIF: failed to read file at \(url.lastPathComponent): \(error.localizedDescription)")
            return ([], 0, message)
        }

        let normalised = content.replacingOccurrences(of: "<eor>", with: "<EOR>", options: .caseInsensitive)
        let rawRecords = normalised.components(separatedBy: "<EOR>")

        var newEntries: [LogEntry] = []
        var skipped = 0

        for record in rawRecords where record.lowercased().contains("<call") {
            let entry = parseRecord(record)
            if isDuplicate(entry, in: existingEntries) {
                skipped += 1
            } else {
                newEntries.append(entry)
            }
        }

        return (newEntries, skipped, nil)
    }

    func commitImport(newEntries: [LogEntry], existingEntries: [LogEntry]) {
        guard !newEntries.isEmpty else { return }
        _ = saveToADIF(existingEntries + newEntries)
        appLogger.info("commitImport: \(newEntries.count) entries written")
    }

    func importFromADIF(url: URL, existingEntries: [LogEntry]) -> ImportResult {
        let (newEntries, skipped, error) = previewADIF(url: url, existingEntries: existingEntries)
        if let error { return ImportResult(imported: 0, skipped: skipped, error: error) }
        commitImport(newEntries: newEntries, existingEntries: existingEntries)
        appLogger.info("importFromADIF: \(newEntries.count) imported, \(skipped) skipped")
        return ImportResult(imported: newEntries.count, skipped: skipped)
    }

    private func isDuplicate(_ entry: LogEntry, in existing: [LogEntry]) -> Bool {
        existing.contains { e in
            e.callsign == entry.callsign &&
            e.band == entry.band &&
            abs(e.date.timeIntervalSince(entry.date)) < 120
        }
    }

    // MARK: - Save QSO list to ADIF (UTC)
    func saveToADIF(_ qsoList: [LogEntry]) -> URL? {
        guard let fileURL = getFileURL() else { return nil }
        return writeADIF(qsoList, to: fileURL, operationName: "save")
    }

    // MARK: - Helpers
    private func adifFields(for entry: LogEntry) -> [String: String] {
        var fields: [String: String] = [:]

        if let mod = entry.cqModifier?.trimmingCharacters(in: .whitespacesAndNewlines), !mod.isEmpty {
            // MY_SIG is for activation designators (POTA, SOTA, WWFF, IOTA) and custom modifiers.
            // Geographic/directional modifiers (DX, EU, NA…) are not MY_SIG values.
            let normalizedMod = mod.uppercased()
            let isGeographic = CQModifier(rawValue: normalizedMod)?.group == .geographic
            if !isGeographic {
                fields["MY_SIG"] = normalizedMod
            }
        }

        // Only emit MY_SIG_INFO when a corresponding MY_SIG is present.
        if fields["MY_SIG"] != nil,
           let sigInfo = entry.mySigInfo?.trimmingCharacters(in: .whitespacesAndNewlines),
           !sigInfo.isEmpty {
            fields["MY_SIG_INFO"] = sigInfo

            // Emit dedicated activation fields (ADIF 3.1.5+) for direct upload-tool compatibility
            switch fields["MY_SIG"] {
            case "POTA":  fields["MY_POTA_REF"] = sigInfo
            case "SOTA":  fields["MY_SOTA_REF"] = sigInfo
            case "WWFF":  fields["MY_WWFF_REF"] = sigInfo
            case "IOTA":  fields["MY_IOTA_REF"] = sigInfo
            default: break
            }
        }

        return fields
    }

    private var logDirectory: URL? {
        directoryURL ?? FileManager.default
            .urls(for: .documentDirectory, in: .userDomainMask)
            .first
    }

    private func getFileURL() -> URL? {
        logDirectory?.appendingPathComponent(persistentFileName)
    }

    private func getBackupURL() -> URL? {
        logDirectory?.appendingPathComponent(backupFileName)
    }

    private func getExportFileURL() -> URL? {
        logDirectory?.appendingPathComponent(exportFileName)
    }
    
    // MARK: - Export QSO list to ADIF with dynamic filename (for user exports)
    func exportToADIF(_ qsoList: [LogEntry]) -> URL? {
        guard let fileURL = getExportFileURL() else { return nil }
        return writeADIF(qsoList, to: fileURL, operationName: "export")
    }
    
    // MARK: - Private helper to write ADIF content
    private func writeADIF(_ qsoList: [LogEntry], to fileURL: URL, operationName: String) -> URL? {
        if qsoList.isEmpty {
            do {
                try adifHeader.write(to: fileURL, atomically: true, encoding: .utf8)
            } catch {
                appLogger.error("Failed to write ADIF header: \(error.localizedDescription)")
                return nil
            }
            return fileURL
        }

        let adifContent = buildADIFContent(qsoList)

        do {
            try adifContent.write(to: fileURL, atomically: true, encoding: .utf8)
            if operationName == "export" {
                appLogger.info("Successfully exported \(qsoList.count) entries to ADIF with dynamic filename: \(fileURL.lastPathComponent)")
            } else {
                appLogger.info("Successfully saved \(qsoList.count) entries to ADIF (UTC)")
            }
            return fileURL
        } catch {
            appLogger.error("Failed to \(operationName) ADIF: \(error.localizedDescription)")
            return nil
        }
    }
    
    // MARK: - Build ADIF content from QSO list
    private func buildADIFContent(_ qsoList: [LogEntry]) -> String {
        var adifContent = adifHeader
        let dateFormatter = Self.dateFormatter
        let timeFormatter = Self.timeFormatter
        
        let field = Self.adifField
        for entry in qsoList {
            adifContent += field("CALL", entry.callsign)
            if let station = entry.stationCallsign, !station.isEmpty {
                adifContent += field("STATION_CALLSIGN", station)
            }
            if let frequency = adifFrequencyString(fromHz: entry.frequencyHz) {
                adifContent += field("FREQ", frequency)
            }
            // adifBand already returns nil for an empty or unknown band, so there is
            // nothing left to filter out here.
            if let band = FT8Message.Band.adifBand(frequencyHz: entry.frequencyHz, storedBand: entry.band) {
                adifContent += field("BAND", band)
            }
            let adifMode = LogEntry.adifMode(entry.mode)
            adifContent += field("MODE", adifMode.mode)
            if let submode = adifMode.submode {
                adifContent += field("SUBMODE", submode)
            }
            if let rstSent = LogEntry.adifReport(entry.rstSent) {
                adifContent += field("RST_SENT", rstSent)
            }
            if let rstRcvd = LogEntry.adifReport(entry.rstRcvd) {
                adifContent += field("RST_RCVD", rstRcvd)
            }
            adifContent += field("QSO_DATE", dateFormatter.string(from: entry.date))
            adifContent += field("TIME_ON", timeFormatter.string(from: entry.date))
            // Sorted so the same QSO always writes the same bytes.
            for (key, value) in adifFields(for: entry).sorted(by: { $0.key < $1.key }) {
                adifContent += field(key, value)
            }
            if !entry.grid.isEmpty {
                // GRIDSQUARE is the ADIF field other loggers read. The reader
                // still accepts GRID from logs written before 1.3.4.
                adifContent += field("GRIDSQUARE", entry.grid)
            }
            adifContent += "<EOR>\n"
        }
        
        return adifContent
    }

    private func adifFrequencyString(fromHz frequencyHz: Double?) -> String? {
        guard let frequencyHz, frequencyHz > 0 else { return nil }
        let mhz = frequencyHz / 1_000_000
        return Self.adifFrequencyFormatter.string(from: NSNumber(value: mhz))
    }
    
    func getEmptyADIFURL() -> URL? {
        guard let url = getFileURL() else { return nil }
        if !FileManager.default.fileExists(atPath: url.path) {
            do {
                try adifHeader.write(to: url, atomically: true, encoding: .utf8)
            } catch {
                appLogger.error("Failed to write empty ADIF header: \(error.localizedDescription)")
                return nil
            }
        }
        return url
    }



    // MARK: - UTC DateFormatters (Single Source of Truth)
    private static let utcTimeZone = TimeZone(secondsFromGMT: 0)!

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utcTimeZone
        f.dateFormat = "yyyyMMdd"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utcTimeZone
        f.dateFormat = "HHmmss"
        return f
    }()

    private static let dateTimeFormatterHHmm: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utcTimeZone
        f.dateFormat = "yyyyMMddHHmm"
        return f
    }()

    private static let dateTimeFormatterHHmmss: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = utcTimeZone
        f.dateFormat = "yyyyMMddHHmmss"
        return f
    }()

    private static let adifFrequencyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        f.minimumFractionDigits = 6
        f.maximumFractionDigits = 6
        return f
    }()
}

#if DEBUG
extension LogbookManager {

    func loadEntriesFromString(_ content: String) -> [LogEntry] {
        let records = content.components(separatedBy: "<EOR>")
        var loadedEntries: [LogEntry] = []

        for record in records where record.contains("<CALL") {
            loadedEntries.append(parseRecord(record))
        }

        return loadedEntries
    }

}
#endif
