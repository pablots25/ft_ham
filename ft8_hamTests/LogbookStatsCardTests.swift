//
//  LogbookStatsCardTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 28/11/26.
//

import XCTest
@testable import ft8_ham

/// The statistics card at the top of the logbook: when it shows, where a tap
/// leads, the numbers it shows and the events it sends.
@MainActor
final class LogbookStatsCardTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!
    private let suiteName = "LogbookStatsCardTests"

    /// 2026-11-28 12:00 UTC.
    private static let now = Date(timeIntervalSince1970: 1_795_867_200)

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

    // MARK: - Flag

    /// The card ships dark: a key missing from Remote Config keeps it hidden
    /// in Release.
    func test_flag_usesItsRemoteConfigKey_andIsOffInRelease() {
        XCTAssertEqual(FeatureFlag.logbookStatsCard.rawValue, "logbookStatsCard")
        #if DEBUG
        XCTAssertTrue(FeatureFlag.logbookStatsCard.defaultValue)
        #else
        XCTAssertFalse(FeatureFlag.logbookStatsCard.defaultValue)
        #endif
    }

    // MARK: - Visibility

    func test_isVisible_whenFlagOnWithEntriesAndNotSelecting() {
        XCTAssertTrue(LogbookStatsCardPolicy.isVisible(flagEnabled: true, isSelecting: false, hasEntries: true))
    }

    func test_isHidden_whenFlagOff() {
        XCTAssertFalse(LogbookStatsCardPolicy.isVisible(flagEnabled: false, isSelecting: false, hasEntries: true))
    }

    func test_isHidden_whileSelectingRows() {
        XCTAssertFalse(LogbookStatsCardPolicy.isVisible(flagEnabled: true, isSelecting: true, hasEntries: true))
    }

    func test_isHidden_withAnEmptyLogbook() {
        XCTAssertFalse(LogbookStatsCardPolicy.isVisible(flagEnabled: true, isSelecting: false, hasEntries: false))
    }

    // MARK: - Destination

    func test_premiumUser_opensStatistics() {
        XCTAssertEqual(LogbookStatsCardPolicy.destination(isPremium: true), .statistics)
    }

    /// Free users see the card too, so it leads them to the paywall.
    func test_freeUser_opensPaywall() {
        XCTAssertEqual(LogbookStatsCardPolicy.destination(isPremium: false), .paywall)
    }

    /// Paywall views from the card are told apart from the overflow menu's.
    func test_paywallSource_isTheCard() {
        XCTAssertEqual(LogbookStatsCardPolicy.paywallSource.analyticsValue, "statistics_card")
        XCTAssertNotEqual(
            LogbookStatsCardPolicy.paywallSource.analyticsValue,
            PaywallSource.feature(.statistics).analyticsValue
        )
    }

    // MARK: - Numbers

    /// The card summarizes the whole logbook: QSOs, distinct countries,
    /// distinct 4-character grids and QSOs on the current UTC day.
    func test_summary_countsTheWholeLogbook() {
        let entries = [
            entry("EA4ABC", grid: "IN80do", country: "Spain", hoursAgo: 1),
            entry("EA4XYZ", grid: "IN80ab", country: "Spain", hoursAgo: 2),
            entry("K1ABC", grid: "FN42", country: "United States", hoursAgo: 30),
            entry("JA1ABC", grid: "", country: nil, hoursAgo: 48),
        ]

        let summary = LogbookInsights.summary(all: entries, shown: entries.count, now: Self.now)

        XCTAssertEqual(summary.total, 4)
        XCTAssertEqual(summary.countries, 2)
        XCTAssertEqual(summary.grids, 2)
        XCTAssertEqual(summary.today, 2)
    }

    // MARK: - Analytics

    /// Opening Statistics from the card or the toolbar sends `opened` with
    /// the way in, so adoption of the card can be followed.
    func test_openedEvent_carriesTheWayIn() {
        analytics.recordAction(.statistics, .opened, source: LogbookStatsCardPolicy.UsageSource.card)
        analytics.recordAction(.statistics, .opened, source: LogbookStatsCardPolicy.UsageSource.toolbar)

        let actions = logger.events(named: UsageAnalyticsEvent.featureAction(.statistics, .opened).name)
        XCTAssertEqual(actions.count, 2)
        XCTAssertEqual(actions[0].string(AnalyticsParam.feature), "statistics")
        XCTAssertEqual(actions[0].string(AnalyticsParam.action), "opened")
        XCTAssertEqual(actions[0].string(AnalyticsParam.source), "logbook_card")
        XCTAssertEqual(actions[1].string(AnalyticsParam.source), "toolbar")
    }

    // MARK: - Helpers

    private func entry(
        _ callsign: String,
        grid: String,
        country: String?,
        hoursAgo: Double
    ) -> LogEntry {
        LogEntry(
            callsign: callsign, grid: grid, date: Self.now.addingTimeInterval(-hoursAgo * 3_600),
            frequencyHz: 14_074_000, mode: "FT8", band: "20m", rstSent: "-05", rstRcvd: "-10",
            stationCallsign: nil, cqModifier: nil, mySigInfo: nil, country: country, flag: nil
        )
    }
}
