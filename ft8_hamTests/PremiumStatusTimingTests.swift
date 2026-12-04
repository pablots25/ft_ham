//
//  PremiumStatusTimingTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 28/11/26.
//

import XCTest
@testable import ft8_ham

/// Behavior while StoreKit has not yet said whether the user has Premium,
/// and once it has found no Premium:
/// - `feature_state` is not sent early, so Premium users are not reported as `locked`;
/// - Premium features stay idle when Premium was lost while the app was closed;
/// - milestone prompts wait for the Premium status and count during their cooldown.
@MainActor
final class PremiumStatusTimingTests: XCTestCase {

    // MARK: - PremiumManager

    func test_blocksPremiumFeatures_onlyOnceTheCheckFoundNoPremium() {
        XCTAssertFalse(PremiumManager.blocksPremiumFeatures(hasLoadedStatus: false, isPremium: false))
        XCTAssertFalse(PremiumManager.blocksPremiumFeatures(hasLoadedStatus: false, isPremium: true))
        XCTAssertFalse(PremiumManager.blocksPremiumFeatures(hasLoadedStatus: true, isPremium: true))
        XCTAssertTrue(PremiumManager.blocksPremiumFeatures(hasLoadedStatus: true, isPremium: false))
    }

    func test_newManager_hasNotLoadedTheStatus_andBlocksNothing() {
        let manager = PremiumManager(observesTransactions: false)
        XCTAssertFalse(manager.hasLoadedPremiumStatus)
        XCTAssertFalse(manager.blocksPremiumFeatures)
    }

    // MARK: - feature_state snapshot

    private let suiteName = "PremiumStatusTimingTests"

    private func makeAnalytics() -> (UsageAnalytics, MockAnalyticsLogger, UserDefaults) {
        UserDefaults().removePersistentDomain(forName: suiteName)
        let defaults = UserDefaults(suiteName: suiteName)!
        let logger = MockAnalyticsLogger()
        let analytics = UsageAnalytics(
            logger: logger,
            isOptedIn: { true },
            defaults: defaults,
            now: { Date(timeIntervalSince1970: 1_800_000_000) }
        )
        return (analytics, logger, defaults)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func test_snapshot_isNotSent_beforeThePremiumStatusIsKnown() {
        let (analytics, logger, defaults) = makeAnalytics()
        var collected = false

        analytics.recordFeatureStatesIfPremiumStatusKnown(hasLoadedPremiumStatus: false) {
            collected = true
            return [.pskReporter: .locked]
        }

        XCTAssertFalse(collected)
        XCTAssertTrue(logger.events(named: "feature_state").isEmpty)
        // The daily snapshot is still due for when the status arrives.
        XCTAssertNil(defaults.object(forKey: UsageAnalytics.Keys.lastSnapshotDate))
    }

    func test_snapshot_isSentAsDaily_onceThePremiumStatusIsKnown() {
        let (analytics, logger, _) = makeAnalytics()

        analytics.recordFeatureStatesIfPremiumStatusKnown(hasLoadedPremiumStatus: false) { [.pskReporter: .locked] }
        analytics.recordFeatureStatesIfPremiumStatusKnown(hasLoadedPremiumStatus: true) { [.pskReporter: .on] }

        let events = logger.events(named: "feature_state")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.string(AnalyticsParam.state), "on")
        XCTAssertEqual(events.first?.string(AnalyticsParam.triggerSource), "daily")
    }

    func test_premiumUser_isNeverReportedLocked_acrossALaunch() {
        let (analytics, logger, _) = makeAnalytics()
        // App opens: StoreKit has not answered, Premium reads as false.
        let context = { (isPremium: Bool) in
            FeatureStateCollector.Context(
                isPremium: isPremium,
                isFlagEnabled: { _ in true },
                hasQRZKey: false,
                hasLoTWCertificate: false,
                hasEQSLCredentials: false
            )
        }
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.set(true, forKey: FeatureStateCollector.Keys.pskReporterEnabled)

        analytics.recordFeatureStatesIfPremiumStatusKnown(hasLoadedPremiumStatus: false) {
            FeatureStateCollector.states(defaults: defaults, context: context(false))
        }
        // StoreKit answers: Premium.
        analytics.recordFeatureStatesIfPremiumStatusKnown(hasLoadedPremiumStatus: true) {
            FeatureStateCollector.states(defaults: defaults, context: context(true))
        }

        let psk = logger.events(named: "feature_state")
            .filter { $0.string(AnalyticsParam.feature) == AnalyticsFeature.pskReporter.rawValue }
        XCTAssertEqual(psk.map { $0.string(AnalyticsParam.state) }, ["on"])
    }

    // MARK: - Log sync

    func test_syncNewQSO_uploadsNothing_whenPremiumIsBlocked() async throws {
        let qrz = MockQRZService()
        let lotw = MockLoTWService()
        let eqsl = MockEQSLService()
        qrz.hasAPIKey = true
        lotw.hasCertificate = true
        eqsl.hasCredentials = true
        let keys = ["qrzAutoUpload", "lotwAutoUpload", "eqslAutoUpload"]
        keys.forEach { UserDefaults.standard.set(true, forKey: $0) }
        defer {
            (keys + ["pendingQRZIDs", "pendingLoTWIDs", "pendingEQSLIDs"]).forEach {
                UserDefaults.standard.removeObject(forKey: $0)
            }
        }
        let manager = LogSyncManager(qrzService: qrz, lotwService: lotw, eqslService: eqsl, isPremiumBlocked: { true })

        manager.syncNewQSO(makeEntry())
        manager.checkConfirmations()
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(qrz.uploadADIFCallCount, 0)
        XCTAssertEqual(lotw.uploadADIFCallCount, 0)
        XCTAssertEqual(eqsl.uploadADIFCallCount, 0)
        XCTAssertNil(manager.confirmationCheckTask)
        XCTAssertNil(manager.lotwConfirmationCheckTask)
        XCTAssertTrue(manager.pendingQRZIDs.isEmpty)
    }

    func test_syncNewQSO_stillUploads_whilePremiumStatusIsUnknown() async throws {
        let qrz = MockQRZService()
        qrz.hasAPIKey = true
        qrz.uploadResult = QRZUploadResult(success: true)
        UserDefaults.standard.set(true, forKey: "qrzAutoUpload")
        defer {
            UserDefaults.standard.removeObject(forKey: "qrzAutoUpload")
            UserDefaults.standard.removeObject(forKey: "pendingQRZIDs")
        }
        let manager = LogSyncManager(
            qrzService: qrz,
            lotwService: MockLoTWService(),
            eqslService: MockEQSLService(),
            isPremiumBlocked: { false }
        )

        manager.syncNewQSO(makeEntry())
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertEqual(qrz.uploadADIFCallCount, 1)
    }

    private func makeEntry() -> LogEntry {
        LogEntry(
            callsign: "W1AW",
            grid: "FN31",
            date: Date(),
            frequencyHz: 14_074_000,
            mode: "FT8",
            band: "20m",
            rstSent: "-10",
            rstRcvd: "-12",
            stationCallsign: nil,
            cqModifier: nil,
            mySigInfo: nil,
            country: nil,
            flag: nil
        )
    }

    // MARK: - Milestone prompts

    func test_skipReason_waitsForThePremiumStatus() {
        XCTAssertEqual(
            PromptMomentPolicy.premiumMomentSkipReason(
                isPremium: false,
                premiumStatusLoaded: false,
                presentedThisSession: false,
                shareSheetActive: false
            ),
            .premiumStatusUnknown
        )
        XCTAssertEqual(PremiumMomentSkipReason.premiumStatusUnknown.rawValue, "premium_status_unknown")
    }

    func test_skipReason_isPremiumStillWins_whenTheStatusIsKnown() {
        XCTAssertEqual(
            PromptMomentPolicy.premiumMomentSkipReason(
                isPremium: true,
                premiumStatusLoaded: true,
                presentedThisSession: false,
                shareSheetActive: false
            ),
            .isPremium
        )
    }

    func test_cooldown_doesNotApply_beforeTheFirstPrompt() {
        XCTAssertFalse(PromptMomentPolicy.isInMilestoneCooldown(launches: 1, lastPromptLaunch: nil, cooldown: 10))
    }

    func test_cooldown_countsLaunchesSinceTheLastPrompt() {
        XCTAssertTrue(PromptMomentPolicy.isInMilestoneCooldown(launches: 14, lastPromptLaunch: 5, cooldown: 10))
        XCTAssertFalse(PromptMomentPolicy.isInMilestoneCooldown(launches: 15, lastPromptLaunch: 5, cooldown: 10))
        // A prompt on the very first launch still starts a cooldown.
        XCTAssertTrue(PromptMomentPolicy.isInMilestoneCooldown(launches: 3, lastPromptLaunch: 0, cooldown: 10))
    }
}
