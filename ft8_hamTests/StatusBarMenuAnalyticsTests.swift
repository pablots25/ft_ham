//
//  StatusBarMenuAnalyticsTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 09/12/26.
//

import XCTest
@testable import ft8_ham

/// The band and mode menus in the status bar send status_bar/selected.
@MainActor
final class StatusBarMenuAnalyticsTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var optedIn = true
    private var analytics: UsageAnalytics!
    private let suiteName = "StatusBarMenuAnalyticsTests"

    override func setUp() {
        super.setUp()
        logger = MockAnalyticsLogger()
        optedIn = true
        UserDefaults().removePersistentDomain(forName: suiteName)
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

    func test_feature_usesItsRawValue() {
        XCTAssertEqual(AnalyticsFeature.statusBar.rawValue, "status_bar")
        XCTAssertEqual(StatusBarMenu.allCases.map(\.rawValue), ["band", "mode"])
    }

    func test_bandPick_sendsSelectedWithBandSource() {
        analytics.recordStatusBarSelection(.band)

        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.feature), "status_bar")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "selected")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.source), "band")
    }

    func test_modePick_sendsSelectedWithModeSource() {
        analytics.recordStatusBarSelection(.mode)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.source), "mode")
    }

    func test_everyPickIsSent() {
        analytics.recordStatusBarSelection(.band)
        analytics.recordStatusBarSelection(.mode)
        analytics.recordStatusBarSelection(.band)
        XCTAssertEqual(actions.count, 3)
    }

    func test_nothingIsSentWithoutOptIn() {
        optedIn = false
        analytics.recordStatusBarSelection(.mode)
        XCTAssertTrue(actions.isEmpty)
    }
}
