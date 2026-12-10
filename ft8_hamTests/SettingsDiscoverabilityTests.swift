//
//  SettingsDiscoverabilityTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 08/12/26.
//

import XCTest
@testable import ft8_ham

/// Settings discoverability: control-level search, the Alerts row, row
/// summaries, "New" badges and the `settings` usage events.
@MainActor
final class SettingsDiscoverabilityTests: XCTestCase {

    private let allFlagsOn: (FeatureFlag) -> Bool = { _ in true }
    private let allFlagsOff: (FeatureFlag) -> Bool = { _ in false }

    private func search(_ query: String, discoverable: Bool, isEnabled: ((FeatureFlag) -> Bool)? = nil) -> [SettingsSearchMatch] {
        let catalog = SettingsCatalog(isDiscoverabilityEnabled: discoverable)
        return SettingsSearch.results(
            for: query,
            in: catalog.searchableGroups,
            includeEntries: true,
            isEnabled: isEnabled ?? allFlagsOn
        )
    }

    // MARK: - Matching

    func test_matches_isCaseAndDiacriticInsensitive() {
        XCTAssertTrue(SettingsSearch.matches("NOTIFICACION", title: "Notificación", keywords: []))
        XCTAssertTrue(SettingsSearch.matches("vib", title: "x", keywords: ["Vibrate"]))
        XCTAssertFalse(SettingsSearch.matches("zzz", title: "Alerts", keywords: ["sound"]))
    }

    func test_blankQuery_findsNothing() {
        XCTAssertTrue(search("", discoverable: true).isEmpty)
        XCTAssertTrue(search("   ", discoverable: true).isEmpty)
    }

    // MARK: - Control-level search

    func test_controlInsideAScreen_isFoundByItsOwnName() {
        let results = search("Vibrate", discoverable: false)
        let match = results.first { $0.kind == .entry(title: "Vibrate") }
        XCTAssertNotNil(match)
        XCTAssertEqual(match?.item.destination, .display)
        XCTAssertEqual(match?.subtitle, "Display")
    }

    func test_alertControls_openTheAlertsScreen_whenItHasItsOwnRow() {
        let match = search("Vibrate", discoverable: true).first { $0.kind == .entry(title: "Vibrate") }
        XCTAssertEqual(match?.item.destination, .alerts)
        XCTAssertEqual(match?.subtitle, "Alerts")
    }

    func test_screensComeBeforeControls() {
        let results = search("alert", discoverable: true)
        XCTAssertEqual(results.first?.kind, .screen)
        XCTAssertEqual(results.first?.item.destination, .alerts)
        XCTAssertTrue(results.contains { $0.kind == .entry(title: "Alert when a watched station is heard") })
    }

    func test_termsThatFoundNothingBefore_nowFindSomething() {
        for query in ["notification", "vibrate", "watch", "dxpedition", "antenna",
                      "who hears me", "usb", "reply gesture", "hour format",
                      "never-worked", "pile-up", "double tap"] {
            XCTAssertFalse(search(query, discoverable: true).isEmpty, query)
            XCTAssertFalse(search(query, discoverable: false).isEmpty, query)
        }
    }

    func test_flagGatedControl_isHiddenWhileItsFlagIsOff() {
        let isEnabled: (FeatureFlag) -> Bool = { $0 != .enablePSKReporterDashboard }
        let results = search("who hears me", discoverable: true, isEnabled: isEnabled)
        XCTAssertFalse(results.contains { $0.kind == .entry(title: "Who hears me") })
        // The PSK Reporter screen still answers through its keywords.
        XCTAssertTrue(results.contains { $0.item.destination == .reporting && $0.kind == .screen })
    }

    func test_flagGatedScreen_isHiddenWithItsControls() {
        let results = search("WSJT-X", discoverable: true, isEnabled: allFlagsOff)
        XCTAssertFalse(results.contains { $0.item.destination == .udpServer })
    }

    func test_withoutEntries_onlyScreensAreReturned() {
        let results = SettingsSearch.results(
            for: "vibrate",
            in: SettingsCatalog(isDiscoverabilityEnabled: true).searchableGroups,
            includeEntries: false,
            isEnabled: allFlagsOn
        )
        XCTAssertTrue(results.allSatisfy { $0.kind == .screen })
    }

    func test_matchIDs_areUnique() {
        let results = search("a", discoverable: true)
        XCTAssertEqual(Set(results.map(\.id)).count, results.count)
    }

    // MARK: - Layout

    func test_discoverability_addsAlertsAfterDisplay_andRenamesBehavior() {
        let items = SettingsCatalog(isDiscoverabilityEnabled: true).operatingGroup.items
        let destinations = items.map(\.destination)
        let display = destinations.firstIndex(of: .display)
        XCTAssertNotNil(display)
        XCTAssertEqual(destinations[display! + 1], .alerts)
        XCTAssertEqual(items.first { $0.destination == .automation }?.title, "Automation")
    }

    func test_withoutDiscoverability_layoutIsUnchanged() {
        let items = SettingsCatalog(isDiscoverabilityEnabled: false).operatingGroup.items
        XCTAssertFalse(items.contains { $0.destination == .alerts })
        XCTAssertEqual(items.first { $0.destination == .automation }?.title, "Behavior")
    }

    func test_alertTerms_moveOutOfDisplay_withTheirOwnRow() {
        let display = SettingsCatalog(isDiscoverabilityEnabled: true).operatingGroup.items
            .first { $0.destination == .display }
        XCTAssertFalse(display?.matches("vibrate") ?? true)
        XCTAssertFalse(display?.entries.contains { $0.title == "Vibrate" } ?? true)

        let legacyDisplay = SettingsCatalog(isDiscoverabilityEnabled: false).operatingGroup.items
            .first { $0.destination == .display }
        XCTAssertTrue(legacyDisplay?.matches("vibrate") ?? false)
    }

    // MARK: - Row summaries

    func test_radioSummary_showsModeAndBand() {
        var snapshot = SettingsRowSnapshot(isFT4: false, band: "20m")
        XCTAssertEqual(SettingsRowSummary.text(for: .radio, snapshot: snapshot), "FT8 · 20m")
        snapshot.isFT4 = true
        snapshot.band = nil
        XCTAssertEqual(SettingsRowSummary.text(for: .radio, snapshot: snapshot), "FT4")
    }

    func test_onOffSummaries() {
        var snapshot = SettingsRowSnapshot()
        XCTAssertEqual(SettingsRowSummary.text(for: .automation, snapshot: snapshot), "Off")
        XCTAssertEqual(SettingsRowSummary.text(for: .alerts, snapshot: snapshot), "Off")
        XCTAssertEqual(SettingsRowSummary.text(for: .reporting, snapshot: snapshot), "Off")
        XCTAssertEqual(SettingsRowSummary.text(for: .udpServer, snapshot: snapshot), "Off")

        snapshot.automationTogglesOn = 3
        snapshot.alertsOn = true
        snapshot.pskReporterOn = true
        snapshot.udpServerOn = true
        XCTAssertEqual(SettingsRowSummary.text(for: .automation, snapshot: snapshot), "3 on")
        XCTAssertEqual(SettingsRowSummary.text(for: .alerts, snapshot: snapshot), "On")
        XCTAssertEqual(SettingsRowSummary.text(for: .reporting, snapshot: snapshot), "On")
        XCTAssertEqual(SettingsRowSummary.text(for: .udpServer, snapshot: snapshot), "On")
    }

    #if canImport(FTHamPremium)
    func test_logServiceSummaries() {
        let rows: [(SettingsDestination, AnalyticsFeature)] = [
            (.qrzLogbook, .qrzLogbook), (.loTW, .lotwSync), (.eQSL, .eqslSync),
        ]
        for (destination, feature) in rows {
            func text(_ state: FeatureUsageState?) -> String? {
                var snapshot = SettingsRowSnapshot()
                snapshot.syncStates[feature] = state
                return SettingsRowSummary.text(for: destination, snapshot: snapshot)
            }
            XCTAssertEqual(text(.on), "On")
            XCTAssertEqual(text(.configured), "Configured")
            XCTAssertEqual(text(.off), "Not set up")
            XCTAssertNil(text(.locked))
            XCTAssertNil(text(nil))
        }
    }

    func test_iCloudSummary() {
        var snapshot = SettingsRowSnapshot()
        XCTAssertNil(SettingsRowSummary.text(for: .iCloudSync, snapshot: snapshot))
        snapshot.syncStates[.iCloudSync] = .on
        XCTAssertEqual(SettingsRowSummary.text(for: .iCloudSync, snapshot: snapshot), "On")
        snapshot.syncStates[.iCloudSync] = .off
        XCTAssertEqual(SettingsRowSummary.text(for: .iCloudSync, snapshot: snapshot), "Off")
    }
    #endif

    func test_screensWithoutAState_haveNoSummary() {
        for destination in [SettingsDestination.station, .audio, .display, .waterfall, .tutorials, .legal] {
            XCTAssertNil(SettingsRowSummary.text(for: destination, snapshot: SettingsRowSnapshot()), "\(destination)")
        }
    }

    // MARK: - "New" badges

    func test_compareVersions() {
        typealias P = SettingsNewBadgePolicy
        XCTAssertEqual(P.compareVersions("1.3.3", "1.3.4"), .orderedAscending)
        XCTAssertEqual(P.compareVersions("1.3.4", "1.3.4"), .orderedSame)
        XCTAssertEqual(P.compareVersions("1.3.4-dev", "1.3.4"), .orderedSame)
        XCTAssertEqual(P.compareVersions("1.4", "1.3.4"), .orderedDescending)
        XCTAssertEqual(P.compareVersions("1.3", "1.3.0"), .orderedSame)
        XCTAssertEqual(P.compareVersions("1.10.0", "1.9.9"), .orderedDescending)
    }

    func test_badge_showsForOperatorsWhoUpdated() {
        XCTAssertTrue(SettingsNewBadgePolicy.isShown(
            .alerts, baselineVersion: "1.3.3", seen: [], isPremium: false, isEnabled: allFlagsOn))
    }

    func test_badge_hiddenOnAnInstallOfThatVersion() {
        XCTAssertFalse(SettingsNewBadgePolicy.isShown(
            .alerts, baselineVersion: "1.3.4", seen: [], isPremium: false, isEnabled: allFlagsOn))
    }

    func test_badge_hiddenOnceSeen() {
        XCTAssertFalse(SettingsNewBadgePolicy.isShown(
            .udpServer, baselineVersion: "1.3.3", seen: ["udp_server"], isPremium: false, isEnabled: allFlagsOn))
    }

    func test_badge_hiddenWhileAFlagIsOff() {
        XCTAssertFalse(SettingsNewBadgePolicy.isShown(
            .udpServer, baselineVersion: "1.3.3", seen: [], isPremium: false,
            isEnabled: { $0 != .enableUDPServer }))
        XCTAssertFalse(SettingsNewBadgePolicy.isShown(
            .alerts, baselineVersion: "1.3.3", seen: [], isPremium: false,
            isEnabled: { $0 != .settingsDiscoverability }))
    }

    func test_whoHearsMeBadge_needsPremium() {
        XCTAssertFalse(SettingsNewBadgePolicy.isShown(
            .whoHearsMe, baselineVersion: "1.3.3", seen: [], isPremium: false, isEnabled: allFlagsOn))
        XCTAssertTrue(SettingsNewBadgePolicy.isShown(
            .whoHearsMe, baselineVersion: "1.3.3", seen: [], isPremium: true, isEnabled: allFlagsOn))
    }

    // MARK: - Badge store

    private func makeStore(suite: String, version: String = "1.3.4") -> (SettingsNewBadgeStore, UserDefaults) {
        UserDefaults().removePersistentDomain(forName: suite)
        let defaults = UserDefaults(suiteName: suite)!
        return (SettingsNewBadgeStore(defaults: defaults, currentVersion: { version }), defaults)
    }

    func test_store_baselineIsTheLastSeenVersion_afterAnUpdate() {
        let (store, defaults) = makeStore(suite: "SettingsBadgeStoreUpdate")
        defaults.set("1.3.3", forKey: AppVersionManager.Keys.lastSeenAppVersion)
        store.recordBaselineIfNeeded()
        XCTAssertEqual(store.baselineVersion, "1.3.3")
        XCTAssertEqual(store.shownBadges(isPremium: false, isEnabled: allFlagsOn), [.alerts, .udpServer])

        // Later launches keep it, whatever What's New stores next.
        defaults.set("1.3.4", forKey: AppVersionManager.Keys.lastSeenAppVersion)
        store.recordBaselineIfNeeded()
        XCTAssertEqual(store.baselineVersion, "1.3.3")
    }

    func test_store_newInstallShowsNoBadges() {
        let (store, _) = makeStore(suite: "SettingsBadgeStoreInstall")
        store.recordBaselineIfNeeded()
        XCTAssertEqual(store.baselineVersion, "1.3.4")
        XCTAssertTrue(store.shownBadges(isPremium: true, isEnabled: allFlagsOn).isEmpty)
    }

    func test_store_markSeen_persistsAndReportsOnce() {
        let (store, defaults) = makeStore(suite: "SettingsBadgeStoreSeen")
        defaults.set("1.3.3", forKey: AppVersionManager.Keys.lastSeenAppVersion)
        store.recordBaselineIfNeeded()

        XCTAssertTrue(store.markSeen(.alerts, isPremium: false, isEnabled: allFlagsOn))
        XCTAssertFalse(store.markSeen(.alerts, isPremium: false, isEnabled: allFlagsOn))
        XCTAssertFalse(store.isShown(.alerts, isPremium: false, isEnabled: allFlagsOn))

        let reloaded = SettingsNewBadgeStore(defaults: defaults, currentVersion: { "1.3.4" })
        XCTAssertFalse(reloaded.isShown(.alerts, isPremium: false, isEnabled: allFlagsOn))
        XCTAssertTrue(reloaded.isShown(.udpServer, isPremium: false, isEnabled: allFlagsOn))
    }

    func test_store_resetForTesting_bringsBadgesBack() {
        let (store, _) = makeStore(suite: "SettingsBadgeStoreReset")
        store.recordBaselineIfNeeded()
        store.markSeen(.alerts, isPremium: false, isEnabled: allFlagsOn)
        store.resetForTesting()
        XCTAssertTrue(store.isShown(.alerts, isPremium: false, isEnabled: allFlagsOn))
    }

    // MARK: - Flag

    func test_flag_isOnByDefault() {
        XCTAssertTrue(FeatureFlag.settingsDiscoverability.defaultValue)
        XCTAssertEqual(FeatureFlag.settingsDiscoverability.rawValue, "settingsDiscoverability")
    }
}

// MARK: - Analytics

@MainActor
final class SettingsAnalyticsTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!
    private let suiteName = "SettingsAnalyticsTests"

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

    func test_wireValues() {
        XCTAssertEqual(AnalyticsFeature.settings.rawValue, "settings")
        XCTAssertEqual(AnalyticsScreen.settingsAlerts.rawValue, "settings_alerts")
        XCTAssertEqual(SettingsDestination.alerts.analyticsScreen, .settingsAlerts)
        XCTAssertEqual(SettingsNewBadge.allCases.map(\.analyticsSource),
                       ["new_badge_alerts", "new_badge_udp_server", "new_badge_who_hears_me"])
    }

    func test_search_isRecordedOncePerSession() {
        SettingsAnalytics.recordSearch(analytics: analytics)
        SettingsAnalytics.recordSearch(analytics: analytics)
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.feature), "settings")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "searched")
    }

    func test_searchResultOpened_sendsTheScreen_notTheQuery() {
        let match = SettingsSearch.results(
            for: "vibrate",
            in: SettingsCatalog(isDiscoverabilityEnabled: true).searchableGroups,
            includeEntries: true,
            isEnabled: { _ in true }
        ).first { $0.kind == .entry(title: "Vibrate") }!

        SettingsAnalytics.recordSearchResultOpened(match, analytics: analytics)

        XCTAssertEqual(actions.last?.string(AnalyticsParam.action), "selected")
        XCTAssertEqual(actions.last?.string(AnalyticsParam.source), "search_control_settings_alerts")
        XCTAssertFalse(actions.last?.string(AnalyticsParam.source)?.contains("vibrate") ?? true)
    }

    func test_newBadgeOpened() {
        SettingsAnalytics.recordNewBadgeOpened(.udpServer, analytics: analytics)
        XCTAssertEqual(actions.last?.string(AnalyticsParam.action), "opened")
        XCTAssertEqual(actions.last?.string(AnalyticsParam.source), "new_badge_udp_server")
    }

    func test_helpRowsAndTipActions() {
        for source in ["whats_new", "feature_tour", "who_hears_me", "tip_reply_gesture"] {
            SettingsAnalytics.recordOpened(source, analytics: analytics)
            XCTAssertEqual(actions.last?.string(AnalyticsParam.source), source)
        }
    }

    func test_tipShown_isRecordedOncePerSessionPerTip() {
        SettingsAnalytics.recordTipShown("settings_search", analytics: analytics)
        SettingsAnalytics.recordTipShown("settings_search", analytics: analytics)
        SettingsAnalytics.recordTipShown("watch_list", analytics: analytics)
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.source) }, ["tip_settings_search", "tip_watch_list"])
        XCTAssertTrue(actions.allSatisfy { $0.string(AnalyticsParam.action) == "shown" })
    }

    func test_tipDismissed_isRecordedOncePerSessionPerTip() {
        SettingsAnalytics.recordTipDismissed("watch_list", analytics: analytics)
        SettingsAnalytics.recordTipDismissed("watch_list", analytics: analytics)
        SettingsAnalytics.recordTipDismissed("reply_gesture", analytics: analytics)
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.source) }, ["tip_watch_list", "tip_reply_gesture"])
        XCTAssertTrue(actions.allSatisfy { $0.string(AnalyticsParam.action) == "dismissed" })
    }

    func test_sources_fitFirebaseRules() {
        let sources = SettingsNewBadge.allCases.map(\.analyticsSource)
            + SettingsDestination.allCases.map { "search_control_\($0.analyticsScreen.rawValue)" }
            + ["tip_new_in_settings", "tip_settings_search", "tip_reply_gesture", "tip_watch_list"]
        for source in sources {
            XCTAssertLessThanOrEqual(source.count, 100, source)
            XCTAssertNotNil(source.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), source)
        }
    }
}
