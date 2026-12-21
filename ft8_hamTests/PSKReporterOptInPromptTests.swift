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

    /// On by default in every build, so it does not depend on Remote Config.
    func test_flag_isOnByDefault() {
        XCTAssertTrue(FeatureFlag.pskReporterOptInPrompt.defaultValue)
    }
}

/// The prompt's `psk_reporter` usage events.
@MainActor
final class PSKReporterOptInPromptAnalyticsTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var optedIn = true
    private var analytics: UsageAnalytics!
    private let suiteName = "PSKReporterOptInPromptAnalyticsTests"

    override func setUp() {
        super.setUp()
        logger = MockAnalyticsLogger()
        UserDefaults().removePersistentDomain(forName: suiteName)
        optedIn = true
        analytics = UsageAnalytics(
            logger: logger,
            isOptedIn: { [unowned self] in self.optedIn },
            defaults: UserDefaults(suiteName: suiteName)!
        )
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = nil
        logger = nil
        super.tearDown()
    }

    private var actions: [MockAnalyticsLogger.Event] {
        logger.events(named: UsageAnalyticsEvent.Name.featureAction)
    }

    func test_wireValues() {
        XCTAssertEqual(PSKReporterOptInPrompt.analyticsSource, "opt_in_prompt")
        XCTAssertEqual(FeatureAction.declined.rawValue, "declined")
    }

    func test_shown_sendsShownFromThePrompt() {
        PSKReporterOptInPromptAnalytics.shown(analytics: analytics)
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].string(AnalyticsParam.feature), "psk_reporter")
        XCTAssertEqual(actions[0].string(AnalyticsParam.action), "shown")
        XCTAssertEqual(actions[0].string(AnalyticsParam.source), "opt_in_prompt")
    }

    func test_turnOn_sendsStarted() {
        PSKReporterOptInPromptAnalytics.answered(turnedOn: true, analytics: analytics)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "started")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.source), "opt_in_prompt")
    }

    func test_notNow_sendsDeclined() {
        PSKReporterOptInPromptAnalytics.answered(turnedOn: false, analytics: analytics)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "declined")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.source), "opt_in_prompt")
    }

    func test_optedOut_sendsNothing() {
        optedIn = false
        PSKReporterOptInPromptAnalytics.shown(analytics: analytics)
        PSKReporterOptInPromptAnalytics.answered(turnedOn: true, analytics: analytics)
        XCTAssertTrue(logger.events.isEmpty)
    }
}
