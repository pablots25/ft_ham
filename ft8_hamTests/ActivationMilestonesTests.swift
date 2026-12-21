//
//  ActivationMilestonesTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 05/12/26.
//
//  The activation funnel (first listen, decode and QSO) sent as
//  feature_action activation/completed, once per install, and never for
//  installs that existed before the milestones were tracked.
//

import XCTest
@testable import ft8_ham

@MainActor
final class ActivationMilestonesTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var defaults: UserDefaults!
    private var optedIn = true
    private var analytics: UsageAnalytics!

    private let suiteName = "ActivationMilestonesTests"

    override func setUp() {
        super.setUp()
        logger = MockAnalyticsLogger()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
        optedIn = true
        analytics = UsageAnalytics(
            logger: logger,
            isOptedIn: { [unowned self] in self.optedIn },
            defaults: defaults
        )
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = nil
        defaults = nil
        logger = nil
        super.tearDown()
    }

    private var activationEvents: [MockAnalyticsLogger.Event] {
        logger.events(named: "feature_action").filter {
            $0.string(AnalyticsParam.feature) == "activation"
        }
    }

    private func newInstall() {
        ActivationMilestones.prepare(defaults: defaults)
        defaults.set(true, forKey: ActivationMilestones.Keys.hasAcceptedTerms)
    }

    // MARK: - Vocabulary

    func test_values_matchTheFunnelSteps() {
        XCTAssertEqual(AnalyticsFeature.activation.rawValue, "activation")
        XCTAssertEqual(ActivationMilestone.firstListen.rawValue, "first_listen")
        XCTAssertEqual(ActivationMilestone.firstDecode.rawValue, "first_decode")
        XCTAssertEqual(ActivationMilestone.firstQSO.rawValue, "first_qso")
    }

    func test_values_fitFirebaseRules() {
        for milestone in ActivationMilestone.allCases {
            XCTAssertLessThanOrEqual(milestone.rawValue.count, 100)
            XCTAssertNotNil(milestone.rawValue.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression))
        }
    }

    // MARK: - New install

    func test_newInstall_sendsEachMilestoneOnce() {
        newInstall()

        for _ in 0..<5 {
            analytics.recordActivation(.firstListen, defaults: defaults)
            analytics.recordActivation(.firstDecode, defaults: defaults)
            analytics.recordActivation(.firstQSO, defaults: defaults)
        }

        XCTAssertEqual(activationEvents.map { $0.string(AnalyticsParam.source) },
                       ["first_listen", "first_decode", "first_qso"])
        XCTAssertTrue(activationEvents.allSatisfy { $0.string(AnalyticsParam.action) == "completed" })
    }

    func test_newInstall_milestoneIsRememberedAcrossLaunches() {
        newInstall()
        analytics.recordActivation(.firstDecode, defaults: defaults)

        // Next launch: prepare runs again and must not reset anything.
        ActivationMilestones.prepare(defaults: defaults)
        analytics.recordActivation(.firstDecode, defaults: defaults)

        XCTAssertEqual(activationEvents.count, 1)
    }

    func test_newInstall_sendsOnlyTheMilestonesReached() {
        newInstall()
        analytics.recordActivation(.firstListen, defaults: defaults)

        XCTAssertEqual(activationEvents.map { $0.string(AnalyticsParam.source) }, ["first_listen"])
    }

    // MARK: - Existing install

    func test_existingInstall_sendsNothingAfterTheUpdate() {
        // Terms accepted before the first launch with milestone tracking.
        defaults.set(true, forKey: ActivationMilestones.Keys.hasAcceptedTerms)
        ActivationMilestones.prepare(defaults: defaults)

        for milestone in ActivationMilestone.allCases {
            analytics.recordActivation(milestone, defaults: defaults)
        }

        XCTAssertTrue(activationEvents.isEmpty)
    }

    func test_prepare_runsOncePerInstall() {
        ActivationMilestones.prepare(defaults: defaults)
        // Accepting the terms later must not turn a new install into an
        // existing one on the next launch.
        defaults.set(true, forKey: ActivationMilestones.Keys.hasAcceptedTerms)
        ActivationMilestones.prepare(defaults: defaults)

        XCTAssertTrue(ActivationMilestones.markReached(.firstQSO, defaults: defaults))
    }

    func test_markReached_withoutPrepare_preparesFirst() {
        // Fresh defaults, terms not accepted: treated as a new install.
        XCTAssertTrue(ActivationMilestones.markReached(.firstListen, defaults: defaults))
        XCTAssertFalse(ActivationMilestones.markReached(.firstListen, defaults: defaults))
    }

    // MARK: - Opt-out

    func test_optedOut_sendsNothingAndNeverSendsLate() {
        newInstall()
        optedIn = false
        analytics.recordActivation(.firstDecode, defaults: defaults)

        optedIn = true
        analytics.recordActivation(.firstDecode, defaults: defaults)

        XCTAssertTrue(activationEvents.isEmpty)
    }
}
