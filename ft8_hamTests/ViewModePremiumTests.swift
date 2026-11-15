//
//  ViewModePremiumTests.swift
//  ft8_hamTests
//
//  The iPad dashboard view mode needs Premium as well as its remote flag.
//

import XCTest
@testable import ft8_ham

final class ViewModePremiumTests: XCTestCase {

    func test_dashboard_needsTheIPadDashboardFeature() {
        XCTAssertEqual(ViewMode.dashboard.premiumFeature, .iPadDashboard)
    }

    func test_otherModes_areFree() {
        for mode in ViewMode.allCases where mode != .dashboard {
            XCTAssertNil(mode.premiumFeature, "\(mode) must stay free")
            XCTAssertTrue(mode.canSelect(premiumUnlocked: false), "\(mode) must be selectable without Premium")
        }
    }

    func test_dashboard_cannotBeSelectedWithoutPremium() {
        XCTAssertFalse(ViewMode.dashboard.canSelect(premiumUnlocked: false))
    }

    func test_dashboard_canBeSelectedWithPremium() {
        XCTAssertTrue(ViewMode.dashboard.canSelect(premiumUnlocked: true))
    }

    func test_dashboardAvailable_onlyWithFlagAndPremium() {
        XCTAssertTrue(ViewMode.isDashboardAvailable(flagEnabled: true, premiumUnlocked: true))
        XCTAssertFalse(ViewMode.isDashboardAvailable(flagEnabled: true, premiumUnlocked: false))
        XCTAssertFalse(ViewMode.isDashboardAvailable(flagEnabled: false, premiumUnlocked: true))
        XCTAssertFalse(ViewMode.isDashboardAvailable(flagEnabled: false, premiumUnlocked: false))
    }

    func test_dashboardFeature_isStillSoldOnThePaywall() {
        let listed = PaywallBenefit.visible { $0 == .enableIpadDashboard }.flatMap(\.features)
        XCTAssertTrue(listed.contains(.iPadDashboard))
    }
}
