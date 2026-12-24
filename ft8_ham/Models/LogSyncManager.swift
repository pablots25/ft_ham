//
//  LogSyncManager.swift
//  ft_ham
//
//  Created by Pablo Turrion on 04/04/26.
//

import Foundation
import Combine

// MARK: - Log Sync Strategy

/// Determines which services a QSO must be confirmed by.
enum LogSyncStrategy: String, CaseIterable {
    case qrzOnly   = "QRZ only"
    case lotwOnly  = "LoTW only"
    case either    = "Any (QRZ or LoTW)"
    case both      = "Both QRZ and LoTW"
}

// MARK: - Log Sync Manager

/// Coordinates QRZ and LoTW uploads when QSOs are logged.
/// Builds ADIF records from LogEntry and delegates to the protocol-based services.
/// Queuing and retry for failed uploads is managed here via a persistent pending set.
@MainActor
final class LogSyncManager: ObservableObject {

    static let shared = LogSyncManager()

    private enum StorageKeys {
        static let pendingQRZIDs = "pendingQRZIDs"
        static let pendingLoTWIDs = "pendingLoTWIDs"
        static let pendingEQSLIDs = "pendingEQSLIDs"
    }

    // MARK: - Services (set via PremiumFeatures factory)
    private(set) var qrzService: (any QRZServiceProtocol) = QRZServiceStub.shared
    private(set) var lotwService: (any LoTWServiceProtocol) = LoTWServiceStub.shared
    private(set) var eqslService: (any eQSLServiceProtocol) = eQSLServiceStub.shared

    // MARK: - Settings (read from AppStorage-backed UserDefaults)
    private var qrzAutoUpload: Bool { UserDefaults.standard.bool(forKey: "qrzAutoUpload") }
    private var lotwAutoUpload: Bool { UserDefaults.standard.bool(forKey: "lotwAutoUpload") }
    private var eqslAutoUpload: Bool { UserDefaults.standard.bool(forKey: "eqslAutoUpload") }

    /// Services that poll for confirmations on their own schedule.
    enum ConfirmationService {
        case qrz
        case lotw

        /// UserDefaults key backing the `@AppStorage` setting in `FT8ViewModel`.
        var intervalKey: String {
            switch self {
            case .qrz:  return "qrzConfirmationIntervalHours"
            case .lotw: return "lotwConfirmationIntervalHours"
            }
        }
    }

    /// Hours used when a confirmation interval setting is unset or invalid.
    nonisolated static let defaultConfirmationIntervalHours = 6

    /// Polling interval (and look-back window) for a service's confirmations.
    /// eQSL has no setting of its own and follows the QRZ interval.
    nonisolated static func confirmationIntervalHours(
        for service: ConfirmationService,
        defaults: UserDefaults = .standard
    ) -> Int {
        let v = defaults.integer(forKey: service.intervalKey)
        return v > 0 ? v : defaultConfirmationIntervalHours
    }

    private var qrzConfirmIntervalHours: Int { Self.confirmationIntervalHours(for: .qrz) }
    private var lotwConfirmIntervalHours: Int { Self.confirmationIntervalHours(for: .lotw) }

    // MARK: - Pending upload queue (indexed by LogEntry.id string)
    @Published private(set) var pendingQRZIDs: Set<String> = []
    @Published private(set) var pendingLoTWIDs: Set<String> = []
    @Published private(set) var pendingEQSLIDs: Set<String> = []

    // MARK: - Published combined badge count
    @Published private(set) var totalPendingCount: Int = 0

    private let logger = AppLogger(category: "SYNC")
    private var qrzConfirmationTimer: Task<Void, Never>?
    private var lotwConfirmationTimer: Task<Void, Never>?
    /// Latest confirmation checks, kept so unit tests can await them.
    private(set) var confirmationCheckTask: Task<Void, Never>?
    private(set) var lotwConfirmationCheckTask: Task<Void, Never>?
    /// True once StoreKit has answered and found no Premium. Uploads and
    /// confirmation checks then stay idle even if their settings are still
    /// on, as they are after Premium was lost while the app was closed.
    private let isPremiumBlocked: @MainActor () -> Bool

    private init() {
        isPremiumBlocked = { PremiumManager.shared.blocksPremiumFeatures }
        loadPendingIDs()
        qrzService = PremiumFeatures.qrzService
        lotwService = PremiumFeatures.lotwService
        eqslService = PremiumFeatures.eqslService
        updatePendingCount()
        startConfirmationTimer()
    }

    /// Creates an isolated instance for unit testing with injected services.
    /// Does **not** start the confirmation timer or load persisted pending IDs.
    /// (No default argument for `eqslService`: default-argument expressions are
    /// evaluated in the caller's nonisolated context, so referencing the
    /// MainActor-isolated stub singleton there is an error in Swift 6.)
    init(
        qrzService: any QRZServiceProtocol,
        lotwService: any LoTWServiceProtocol,
        eqslService: any eQSLServiceProtocol,
        isPremiumBlocked: @escaping @MainActor () -> Bool = { false }
    ) {
        self.isPremiumBlocked = isPremiumBlocked
        self.qrzService = qrzService
        self.lotwService = lotwService
        self.eqslService = eqslService
    }

    deinit {
        qrzConfirmationTimer?.cancel()
        lotwConfirmationTimer?.cancel()
    }

    // MARK: - Public: Called after a QSO is logged

    /// Upload a newly logged QSO to enabled services.
    /// Called from `FT8ViewModel+QSOLogger` after appending to qsoList.
    func syncNewQSO(_ entry: LogEntry) {
        guard !isPremiumBlocked() else { return }
        let adif = buildSingleEntryADIF(entry)
        let idString = entry.id.uuidString

        if qrzAutoUpload && qrzService.hasAPIKey {
            pendingQRZIDs.insert(idString)
            persistPendingIDs(pendingQRZIDs, forKey: StorageKeys.pendingQRZIDs)
            Task {
                let result = await qrzService.uploadADIF(adif)
                UsageAnalytics.shared.recordUpload(.qrz, success: result.success)
                if result.success {
                    pendingQRZIDs.remove(idString)
                    persistPendingIDs(pendingQRZIDs, forKey: StorageKeys.pendingQRZIDs)
                    logger.info("QRZ upload success for \(entry.callsign)")
                } else {
                    logger.warning("QRZ upload failed for \(entry.callsign): \(result.errorMessage ?? "unknown")")
                }
            }
        }

        if lotwAutoUpload && lotwService.hasCertificate {
            pendingLoTWIDs.insert(idString)
            persistPendingIDs(pendingLoTWIDs, forKey: StorageKeys.pendingLoTWIDs)
            Task {
                let result = await lotwService.uploadADIF(adif)
                UsageAnalytics.shared.recordUpload(.lotw, success: result.success)
                if result.success {
                    pendingLoTWIDs.remove(idString)
                    persistPendingIDs(pendingLoTWIDs, forKey: StorageKeys.pendingLoTWIDs)
                    logger.info("LoTW upload success for \(entry.callsign)")
                } else {
                    logger.warning("LoTW upload failed for \(entry.callsign): \(result.errorMessage ?? "unknown")")
                }
            }
        }
        if eqslAutoUpload && eqslService.hasCredentials {
            pendingEQSLIDs.insert(idString)
            persistPendingIDs(pendingEQSLIDs, forKey: StorageKeys.pendingEQSLIDs)
            Task {
                let result = await eqslService.uploadADIF(adif)
                UsageAnalytics.shared.recordUpload(.eqsl, success: result.success)
                if result.success {
                    pendingEQSLIDs.remove(idString)
                    persistPendingIDs(pendingEQSLIDs, forKey: StorageKeys.pendingEQSLIDs)
                    logger.info("eQSL upload success for \(entry.callsign)")
                } else {
                    logger.warning("eQSL upload failed for \(entry.callsign): \(result.errorMessage ?? "unknown")")
                }
            }
        }    }

    #if DEBUG
    /// Debug screen: the QSO to send as an eQSL test upload, the latest one.
    static func latestEntry(in entries: [LogEntry]) -> LogEntry? {
        entries.max { $0.date < $1.date }
    }

    /// Debug screen: uploads one logged QSO to eQSL now, whatever the
    /// auto-upload setting, so the upload can be checked without making a
    /// QSO on the air. A QSO eQSL already has comes back as a duplicate,
    /// which counts as success. The pending set is left as it is.
    func uploadToEQSLNow(_ entry: LogEntry) async -> eQSLUploadResult {
        guard eqslService.hasCredentials else {
            return eQSLUploadResult(success: false, errorMessage: "No eQSL credentials saved")
        }
        return await eqslService.uploadADIF(buildSingleEntryADIF(entry))
    }
    #endif

    /// Retry all pending uploads using the current qsoList.
    func retryPendingUploads(_ allEntries: [LogEntry]) {
        // Pending uploads are kept, so they go out if Premium comes back.
        guard !isPremiumBlocked() else { return }
        pruneOrphanedPendingIDs(validIDs: Set(allEntries.map { $0.id.uuidString }))

        let pendingQRZ = allEntries.filter { pendingQRZIDs.contains($0.id.uuidString) }
        let pendingLoTW = allEntries.filter { pendingLoTWIDs.contains($0.id.uuidString) }

        for entry in pendingQRZ {
            let adif = buildSingleEntryADIF(entry)
            let idString = entry.id.uuidString
            Task {
                let result = await qrzService.uploadADIF(adif)
                UsageAnalytics.shared.recordUpload(.qrz, success: result.success)
                if result.success {
                    pendingQRZIDs.remove(idString)
                    persistPendingIDs(pendingQRZIDs, forKey: StorageKeys.pendingQRZIDs)
                }
            }
        }

        for entry in pendingLoTW {
            let adif = buildSingleEntryADIF(entry)
            let idString = entry.id.uuidString
            Task {
                let result = await lotwService.uploadADIF(adif)
                UsageAnalytics.shared.recordUpload(.lotw, success: result.success)
                if result.success {
                    pendingLoTWIDs.remove(idString)
                    persistPendingIDs(pendingLoTWIDs, forKey: StorageKeys.pendingLoTWIDs)
                }
            }
        }

        let pendingEQSL = allEntries.filter { pendingEQSLIDs.contains($0.id.uuidString) }
        for entry in pendingEQSL {
            let adif = buildSingleEntryADIF(entry)
            let idString = entry.id.uuidString
            Task {
                let result = await eqslService.uploadADIF(adif)
                UsageAnalytics.shared.recordUpload(.eqsl, success: result.success)
                if result.success {
                    pendingEQSLIDs.remove(idString)
                    persistPendingIDs(pendingEQSLIDs, forKey: StorageKeys.pendingEQSLIDs)
                }
            }
        }
    }

    /// Trigger a confirmation check on demand for every service.
    func checkConfirmations() {
        checkQRZAndEQSLConfirmations()
        checkLoTWConfirmations()
    }

    /// QRZ and eQSL look back over the QRZ confirmation interval.
    /// A service without credentials is skipped, so the check never reports
    /// a `no_credentials` error for a service the user did not set up.
    private func checkQRZAndEQSLConfirmations() {
        guard !isPremiumBlocked() else { return }
        let since = Date(timeIntervalSinceNow: -Double(qrzConfirmIntervalHours) * 3600)
        let checkQRZ = qrzService.hasAPIKey
        let checkEQSL = eqslService.hasCredentials
        guard checkQRZ || checkEQSL else { return }
        confirmationCheckTask = Task {
            if checkQRZ {
                let qrz = await qrzService.fetchConfirmations(since: since)
                recordConfirmations(.qrzLogbook, response: qrz)
            }
            if checkEQSL {
                let eqsl = await eqslService.fetchConfirmations(since: since)
                recordConfirmations(.eqslSync, response: eqsl)
            }
            logger.info("QRZ and eQSL confirmation check completed")
        }
    }

    /// LoTW looks back over its own confirmation interval.
    /// Uploads only need the certificate, but confirmations need the LoTW
    /// account login, so a certificate-only setup skips this check.
    private func checkLoTWConfirmations() {
        guard !isPremiumBlocked() else { return }
        guard lotwService.hasAccountCredentials else { return }
        let since = Date(timeIntervalSinceNow: -Double(lotwConfirmIntervalHours) * 3600)
        lotwConfirmationCheckTask = Task {
            let lotw = await lotwService.fetchConfirmations(since: since)
            recordConfirmations(.lotwSync, response: lotw)
            logger.info("LoTW confirmation check completed")
        }
    }

    /// Counts the QSOs a confirmation fetch returned (never their content).
    private func recordConfirmations(_ feature: AnalyticsFeature, response: String?) {
        let count = ConfirmationCounter.count(in: response)
        guard count > 0 else { return }
        UsageAnalytics.shared.recordAction(feature, .confirmed, count: count)
    }

    // MARK: - Private: ADIF Builder

    func buildSingleEntryADIF(_ entry: LogEntry) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter.dateFormat = "yyyyMMdd"

        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        timeFormatter.dateFormat = "HHmmss"

        var adif = ""
        adif += adifField("CALL", entry.callsign)
        adif += adifField("QSO_DATE", dateFormatter.string(from: entry.date))
        adif += adifField("TIME_ON", timeFormatter.string(from: entry.date))
        let adifMode = LogEntry.adifMode(entry.mode)
        adif += adifField("MODE", adifMode.mode)
        if let submode = adifMode.submode {
            adif += adifField("SUBMODE", submode)
        }
        if let band = FT8Message.Band.adifBand(frequencyHz: entry.frequencyHz, storedBand: entry.band) {
            adif += adifField("BAND", band)
        }
        if let rstSent = LogEntry.adifReport(entry.rstSent) {
            adif += adifField("RST_SENT", rstSent)
        }
        if let rstRcvd = LogEntry.adifReport(entry.rstRcvd) {
            adif += adifField("RST_RCVD", rstRcvd)
        }
        if !entry.grid.isEmpty {
            adif += adifField("GRIDSQUARE", entry.grid)
        }
        if let freq = entry.frequencyHz {
            adif += adifField("FREQ", String(format: "%.6f", freq / 1_000_000))
        }
        if let station = entry.stationCallsign, !station.isEmpty {
            adif += adifField("STATION_CALLSIGN", station)
        }
        adif += "<EOR>"
        return adif
    }

    private func adifField(_ name: String, _ value: String) -> String {
        "<\(name):\(value.count)>\(value) "
    }

    private func loadPendingIDs() {
        pendingQRZIDs = loadPendingIDs(forKey: StorageKeys.pendingQRZIDs)
        pendingLoTWIDs = loadPendingIDs(forKey: StorageKeys.pendingLoTWIDs)
        pendingEQSLIDs = loadPendingIDs(forKey: StorageKeys.pendingEQSLIDs)
    }

    private func loadPendingIDs(forKey key: String) -> Set<String> {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder().decode(Set<String>.self, from: data) else {
            return []
        }

        return decoded
    }

    private func persistPendingIDs(_ ids: Set<String>, forKey key: String) {
        if ids.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else if let encoded = try? JSONEncoder().encode(ids) {
            UserDefaults.standard.set(encoded, forKey: key)
        }

        updatePendingCount()
    }

    private func pruneOrphanedPendingIDs(validIDs: Set<String>) {
        let prunedQRZIDs = pendingQRZIDs.intersection(validIDs)
        if prunedQRZIDs != pendingQRZIDs {
            pendingQRZIDs = prunedQRZIDs
            persistPendingIDs(prunedQRZIDs, forKey: StorageKeys.pendingQRZIDs)
        }

        let prunedLoTWIDs = pendingLoTWIDs.intersection(validIDs)
        if prunedLoTWIDs != pendingLoTWIDs {
            pendingLoTWIDs = prunedLoTWIDs
            persistPendingIDs(prunedLoTWIDs, forKey: StorageKeys.pendingLoTWIDs)
        }

        let prunedEQSLIDs = pendingEQSLIDs.intersection(validIDs)
        if prunedEQSLIDs != pendingEQSLIDs {
            pendingEQSLIDs = prunedEQSLIDs
            persistPendingIDs(prunedEQSLIDs, forKey: StorageKeys.pendingEQSLIDs)
        }
    }

    // MARK: - Private: Confirmation timer

    private func startConfirmationTimer() {
        // Each service polls on its own user-configured interval.
        qrzConfirmationTimer?.cancel()
        qrzConfirmationTimer = Task {
            while !Task.isCancelled {
                let intervalSeconds = Double(qrzConfirmIntervalHours) * 3600
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                checkQRZAndEQSLConfirmations()
            }
        }

        lotwConfirmationTimer?.cancel()
        lotwConfirmationTimer = Task {
            while !Task.isCancelled {
                let intervalSeconds = Double(lotwConfirmIntervalHours) * 3600
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                checkLoTWConfirmations()
            }
        }
    }

    private func updatePendingCount() {
        totalPendingCount = pendingQRZIDs.count + pendingLoTWIDs.count + pendingEQSLIDs.count
    }
}
