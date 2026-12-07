//
//  BandButtonTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 05/12/26.
//

import XCTest
@testable import ft8_ham

/// The band menu pinned in the controls bar: flag, choices and analytics.
@MainActor
final class BandButtonTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!
    private let suiteName = "BandButtonTests"

    override func setUp() {
        super.setUp()
        logger = MockAnalyticsLogger()
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = UsageAnalytics(
            logger: logger,
            isOptedIn: { true },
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

    // MARK: - Flag

    func test_flag_usesItsRemoteConfigKey() {
        XCTAssertEqual(FeatureFlag.bandButton.rawValue, "bandButton")
    }

    /// Tests build in debug, where the flag is on. Release keeps it off.
    func test_flag_isOnInDebugOffInRelease() {
        #if DEBUG
        XCTAssertTrue(FeatureFlag.bandButton.defaultValue)
        #else
        XCTAssertFalse(FeatureFlag.bandButton.defaultValue)
        #endif
    }

    // MARK: - Choices

    func test_menu_offersTheSameBandsAsThePicker() {
        XCTAssertEqual(BandQuickSelection.bands, FT8Message.Band.validBands)
        XCTAssertFalse(BandQuickSelection.bands.contains(.unknown))
        XCTAssertTrue(BandQuickSelection.bands.contains(.custom))
    }

    func test_title_isTheBandName() {
        XCTAssertEqual(BandQuickSelection.title(for: .band20m), "20m")
        XCTAssertEqual(BandQuickSelection.title(for: .band70cm), "70cm")
    }

    func test_pickingTheCurrentBand_doesNothing() {
        XCTAssertFalse(BandQuickSelection.shouldApply(.band20m, current: .band20m))
        XCTAssertTrue(BandQuickSelection.shouldApply(.band40m, current: .band20m))
        XCTAssertFalse(BandQuickSelection.shouldApply(.unknown, current: .band20m))
    }

    // MARK: - Analytics

    func test_selection_sendsBandButtonSelectedWithTheBand() {
        analytics.recordBandButtonSelection(.band40m)

        XCTAssertEqual(actions.count, 1)
        let parameters = actions.first?.parameters ?? [:]
        XCTAssertEqual(parameters[AnalyticsParam.feature] as? String, "band_button")
        XCTAssertEqual(parameters[AnalyticsParam.action] as? String, "selected")
        XCTAssertEqual(parameters[AnalyticsParam.source] as? String, "40m")
    }

    func test_selection_isSentEveryTime() {
        analytics.recordBandButtonSelection(.band40m)
        analytics.recordBandButtonSelection(.band20m)
        analytics.recordBandButtonSelection(.band40m)
        XCTAssertEqual(actions.count, 3)
    }

    /// The custom dial frequency is never sent.
    func test_customSelection_sendsCustomOnly() {
        analytics.recordBandButtonSelection(.custom)
        XCTAssertEqual(actions.first?.parameters[AnalyticsParam.source] as? String, "custom")
    }

    func test_unknownSelection_sendsNothing() {
        analytics.recordBandButtonSelection(.unknown)
        XCTAssertTrue(actions.isEmpty)
    }

    // MARK: - feature_state

    func test_featureState_isOnOnlyWithTheFlag() {
        let defaults = UserDefaults(suiteName: suiteName)!
        func states(flagOn: Bool) -> [AnalyticsFeature: FeatureUsageState] {
            FeatureStateCollector.states(defaults: defaults, context: FeatureStateCollector.Context(
                isPremium: false,
                isFlagEnabled: { $0 == .bandButton ? flagOn : false },
                hasQRZKey: false,
                hasLoTWCertificate: false,
                hasEQSLCredentials: false
            ))
        }
        XCTAssertEqual(states(flagOn: true)[.bandButton], .on)
        XCTAssertNil(states(flagOn: false)[.bandButton])
    }
}
