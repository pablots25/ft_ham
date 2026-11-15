//
//  ScreenTrackingTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 15/11/26.
//

import XCTest
@testable import ft8_ham

/// `screen_view` names: one per tab, no `home` double count at launch, no
/// `tx_rx` + `ipad_dashboard` pair on iPad, and no automatic screen views
/// from Firebase mixed in with the manual ones.
final class ScreenTrackingTests: XCTestCase {

    // MARK: - Tabs

    func test_eachTab_mapsToItsScreen() {
        XCTAssertEqual(AnalyticsScreen.forTab(.transmissions, showsDashboard: false), .txRx)
        XCTAssertEqual(AnalyticsScreen.forTab(.waterfall, showsDashboard: false), .waterfall)
        XCTAssertEqual(AnalyticsScreen.forTab(.map, showsDashboard: false), .map)
        XCTAssertEqual(AnalyticsScreen.forTab(.logbook, showsDashboard: false), .logbook)
        XCTAssertEqual(AnalyticsScreen.forTab(.configuration, showsDashboard: false), .configuration)
    }

    func test_transmissionsTab_withDashboard_logsOnlyTheDashboard() {
        XCTAssertEqual(AnalyticsScreen.forTab(.transmissions, showsDashboard: true), .ipadDashboard)
    }

    func test_dashboard_onlyChangesTheTransmissionsTab() {
        let others: [AppTab] = [.waterfall, .map, .logbook, .configuration]
        for tab in others {
            XCTAssertEqual(
                AnalyticsScreen.forTab(tab, showsDashboard: true),
                AnalyticsScreen.forTab(tab, showsDashboard: false),
                "\(tab)"
            )
        }
    }

    func test_tabScreens_areDistinct() {
        let tabs: [AppTab] = [.transmissions, .waterfall, .map, .logbook, .configuration]
        let names = tabs.map { AnalyticsScreen.forTab($0, showsDashboard: false).rawValue }
        XCTAssertEqual(Set(names).count, tabs.count)
    }

    // MARK: - Vocabulary

    func test_thereIsNoHomeScreen() {
        XCTAssertNil(AnalyticsScreen(rawValue: "home"))
    }

    func test_sheetScreens_exist() {
        let expected = [
            "paywall", "support", "statistics", "logbook_export", "logbook_import",
            "logbook_date_filter", "qso_edit", "free_text_tx", "messages_guide"
        ]
        for name in expected {
            XCTAssertNotNil(AnalyticsScreen(rawValue: name), name)
        }
    }

    func test_allScreenNames_areUniqueSnakeCaseAndFitFirebaseLimits() {
        let names = AnalyticsScreen.allCases.map(\.rawValue)
        XCTAssertEqual(Set(names).count, names.count)
        for name in names {
            XCTAssertNotNil(name.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), name)
            XCTAssertLessThanOrEqual(name.count, 100, name)
            XCTAssertFalse(name.hasPrefix("firebase_"), name)
            XCTAssertFalse(name.hasPrefix("google_"), name)
            XCTAssertFalse(name.hasPrefix("ga_"), name)
        }
    }

    // MARK: - Automatic reporting

    func test_automaticScreenReporting_isDisabled() {
        let value = Bundle.main.object(forInfoDictionaryKey: "FirebaseAutomaticScreenReportingEnabled") as? Bool
        XCTAssertEqual(value, false)
    }
}
