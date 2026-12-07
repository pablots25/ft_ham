//
//  PSKReporterOptInPromptTests.swift
//  ft8_hamTests
//

import XCTest
@testable import ft8_ham

/// The PSK Reporter offer is shown once, to Premium operators who never
/// decided about reporting, and never over another prompt.
final class PSKReporterOptInPromptTests: XCTestCase {

    private func shouldPresent(
        flagEnabled: Bool = true,
        hasLoadedPremiumStatus: Bool = true,
        isPremium: Bool = true,
        reportingEnabled: Bool = false,
        privacyAccepted: Bool = false,
        alreadyShown: Bool = false,
        hasStation: Bool = true,
        isBlocked: Bool = false
    ) -> Bool {
        PSKReporterOptInPrompt.shouldPresent(
            flagEnabled: flagEnabled,
            hasLoadedPremiumStatus: hasLoadedPremiumStatus,
            isPremium: isPremium,
            reportingEnabled: reportingEnabled,
            privacyAccepted: privacyAccepted,
            alreadyShown: alreadyShown,
            hasStation: hasStation,
            isBlocked: isBlocked
        )
    }

    func test_premiumOperatorWhoNeverDecided_isAsked() {
        XCTAssertTrue(shouldPresent())
    }

    func test_flagOff_isNotAsked() {
        XCTAssertFalse(shouldPresent(flagEnabled: false))
    }

    func test_freeOperator_isNotAsked() {
        XCTAssertFalse(shouldPresent(isPremium: false))
    }

    /// Before StoreKit answers, `isPremiumUnlocked` is false for everyone.
    func test_premiumStatusNotLoaded_isNotAsked() {
        XCTAssertFalse(shouldPresent(hasLoadedPremiumStatus: false))
    }

    func test_reportingAlreadyOn_isNotAsked() {
        XCTAssertFalse(shouldPresent(reportingEnabled: true))
    }

    /// Accepted the notice once and turned reporting off later: their choice.
    func test_turnedReportingOffAfterAccepting_isNotAsked() {
        XCTAssertFalse(shouldPresent(reportingEnabled: false, privacyAccepted: true))
    }

    func test_askedBefore_isNotAskedAgain() {
        XCTAssertFalse(shouldPresent(alreadyShown: true))
    }

    /// No report can be sent without a callsign and grid.
    func test_missingStation_isNotAsked() {
        XCTAssertFalse(shouldPresent(hasStation: false))
    }

    func test_anotherPromptOnScreen_waits() {
        XCTAssertFalse(shouldPresent(isBlocked: true))
    }

    func test_flag_usesItsRemoteConfigKey() {
        XCTAssertEqual(FeatureFlag.pskReporterOptInPrompt.rawValue, "pskReporterOptInPrompt")
    }

    /// Ships dark in release until the Remote Config rollout turns it on.
    func test_flag_isOnInDebugBuildsOnly() {
        #if DEBUG
        XCTAssertTrue(FeatureFlag.pskReporterOptInPrompt.defaultValue)
        #else
        XCTAssertFalse(FeatureFlag.pskReporterOptInPrompt.defaultValue)
        #endif
    }
}
