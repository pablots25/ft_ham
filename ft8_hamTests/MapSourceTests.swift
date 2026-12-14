//
//  MapSourceTests.swift
//  ft8_hamTests
//
//  The map's "Last Decode | On Air" picker: who sees it, what it shows and
//  the analytics the On Air map sends.
//

import Combine
import SwiftUI
import XCTest
@testable import ft8_ham
#if canImport(FTHamPremium)
@testable import FTHamPremium
#endif

@MainActor
final class MapSourceTests: XCTestCase {

    // MARK: - Policy

    func test_premium_showsTheSavedSource() {
        let policy = MapSourcePolicy(isOnAirAvailable: true, isPremium: true)
        XCTAssertTrue(policy.showsPicker)
        XCTAssertFalse(policy.isOnAirLocked)
        XCTAssertEqual(policy.source(saved: .onAir), .onAir)
        XCTAssertEqual(policy.source(saved: .lastDecode), .lastDecode)
        XCTAssertFalse(policy.opensPaywall(selecting: .onAir))
    }

    func test_free_seesThePickerAndOnAirOpensThePaywall() {
        let policy = MapSourcePolicy(isOnAirAvailable: true, isPremium: false)
        XCTAssertTrue(policy.showsPicker)
        XCTAssertTrue(policy.isOnAirLocked)
        XCTAssertTrue(policy.opensPaywall(selecting: .onAir))
        XCTAssertFalse(policy.opensPaywall(selecting: .lastDecode))
    }

    func test_losingPremium_fallsBackToTheLastDecode() {
        let policy = MapSourcePolicy(isOnAirAvailable: true, isPremium: false)
        XCTAssertEqual(policy.source(saved: .onAir), .lastDecode)
    }

    func test_flagOff_hidesThePickerAndKeepsTodaysMap() {
        for isPremium in [true, false] {
            let policy = MapSourcePolicy(isOnAirAvailable: false, isPremium: isPremium)
            XCTAssertFalse(policy.showsPicker)
            XCTAssertFalse(policy.isOnAirLocked)
            XCTAssertEqual(policy.source(saved: .onAir), .lastDecode)
            XCTAssertFalse(policy.opensPaywall(selecting: .onAir))
        }
    }

    func test_savedValues_areStable() {
        XCTAssertEqual(MapSource.allCases.map(\.rawValue), ["last_decode", "on_air"])
    }

    // MARK: - Base map

    /// The picker redraws the map from `objectWillChange`: without it the
    /// first tap only moved the segment, and the map changed later.
    func test_changingTheSource_tellsTheMapToRedraw() {
        let settings = MapSettingsModel.shared
        let saved = settings.source
        defer { settings.source = saved }
        var changes = 0
        let subscription = settings.objectWillChange.sink { changes += 1 }
        defer { subscription.cancel() }

        settings.source = saved == .onAir ? .lastDecode : .onAir
        XCTAssertGreaterThan(changes, 0)
    }

    /// Opened straight on On Air at launch, the map read the history before
    /// it loaded from disk and stayed empty until the next refresh.
    func test_onAirMap_isBuiltAgain_onceTheHistoryLoads() {
        XCTAssertNotEqual(
            GridMapViewWrapper.onAirMapID(myLocator: "IN80", isHistoryLoaded: false),
            GridMapViewWrapper.onAirMapID(myLocator: "IN80", isHistoryLoaded: true)
        )
        XCTAssertNotEqual(
            GridMapViewWrapper.onAirMapID(myLocator: "IN80", isHistoryLoaded: true),
            GridMapViewWrapper.onAirMapID(myLocator: "IN81", isHistoryLoaded: true)
        )
    }

    /// The picker is a view of its own (so the map's updates do not rebuild
    /// it mid-tap) and still saves the choice or opens the paywall.
    func test_picker_savesTheChoice_orOpensThePaywallWhenLocked() {
        let settings = MapSettingsModel.shared
        let saved = settings.source
        defer { settings.source = saved }
        settings.source = .lastDecode

        var showPaywall = false
        let paywall = Binding(get: { showPaywall }, set: { showPaywall = $0 })
        let locked = MapSourcePicker(
            mapSettings: settings, policy: MapSourcePolicy(isOnAirAvailable: true, isPremium: false), showPaywall: paywall
        )
        locked.select(.onAir)
        XCTAssertTrue(showPaywall)
        XCTAssertEqual(settings.source, .lastDecode)

        showPaywall = false
        let premium = MapSourcePicker(
            mapSettings: settings, policy: MapSourcePolicy(isOnAirAvailable: true, isPremium: true), showPaywall: paywall
        )
        premium.select(.onAir)
        XCTAssertFalse(showPaywall)
        XCTAssertEqual(settings.source, .onAir)
    }

    func test_baseMap_isFullColorInBothModes_inTheAppAndPremium() {
        XCTAssertEqual(MapBaseStyle.emphasis(for: .light), .default)
        XCTAssertEqual(MapBaseStyle.emphasis(for: .dark), .default)
        #if canImport(FTHamPremium)
        for scheme in [ColorScheme.light, .dark] {
            XCTAssertEqual(StatsMapBaseStyle.emphasis(for: scheme), MapBaseStyle.emphasis(for: scheme))
        }
        #endif
    }

    // MARK: - Strings

    func test_titles_areTranslated() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "es", ofType: "lproj"))
        let spanish = try XCTUnwrap(Bundle(path: path))
        XCTAssertEqual(spanish.localizedString(forKey: "Last Decode", value: nil, table: nil), "Última decodificación")
        XCTAssertEqual(spanish.localizedString(forKey: "On Air", value: nil, table: nil), "En el aire")
    }

    #if canImport(FTHamPremium)
    // MARK: - On Air map

    private func makeStore(_ suite: String) -> UserDefaults {
        UserDefaults().removePersistentDomain(forName: suite)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return UserDefaults(suiteName: suite)!
    }

    private func bucket(band: String) -> StatsOnAirBucket {
        StatsOnAirBucket(
            day: Date(), band: band, mode: "FT8", rxSlots: 1, slotSeconds: 15, decodes: 1,
            transmissions: 0, cqCalls: 0, callsToMe: 0, decodesByHour: [], slotsByHour: [],
            stations: [StatsHeardStation(callsign: "K1ABC", decodes: 1, bestSNR: -5, grid: "FN42",
                                         distanceKm: 5_600, country: nil)]
        )
    }

    func test_onAirMap_opensOnTheLastDay_evenWithNothingRecorded() {
        let store = StatsPeriodStore(defaults: makeStore("MapSourceTests.empty"),
                                     prefix: StatisticsDashboardViewModel.mapPeriodPrefix)
        let vm = StatisticsDashboardViewModel.onAirMap(
            source: StatsOnAirSource(loadBuckets: { [] }), myGrid: "IN80", periodStore: store
        )
        XCTAssertEqual(vm.section, .onAir)
        XCTAssertEqual(vm.filter.period, .last24Hours)
        XCTAssertTrue(vm.logIsEmpty)
    }

    func test_onAirMap_remembersItsPeriodApartFromStatistics() {
        let defaults = makeStore("MapSourceTests.period")
        let statistics = StatsPeriodStore(defaults: defaults)
        let map = StatsPeriodStore(defaults: defaults, prefix: StatisticsDashboardViewModel.mapPeriodPrefix)
        statistics.save(.thisYear, for: .onAir)
        let source = StatsOnAirSource(loadBuckets: { [self] in [bucket(band: "20m")] })

        let first = StatisticsDashboardViewModel.onAirMap(source: source, myGrid: "", periodStore: map)
        XCTAssertEqual(first.filter.period, .last24Hours)
        first.setPeriod(.lastHour)

        let second = StatisticsDashboardViewModel.onAirMap(source: source, myGrid: "", periodStore: map)
        XCTAssertEqual(second.filter.period, .lastHour)
        XCTAssertEqual(statistics.period(for: .onAir), .thisYear)
    }

    func test_onAirMap_showsSquaresAndFollowsNewDecodes() async {
        var buckets = [bucket(band: "20m")]
        let vm = StatisticsDashboardViewModel.onAirMap(
            source: StatsOnAirSource(loadBuckets: { buckets }), myGrid: "IN80",
            periodStore: StatsPeriodStore(defaults: makeStore("MapSourceTests.live"), prefix: "map.period.")
        )
        vm.setPeriod(.allTime)
        await vm.waitForCompute()
        XCTAssertEqual(vm.onAir.squares.map(\.locator), ["FN42"])

        buckets.append(bucket(band: "40m"))
        vm.refreshOnAir()
        await vm.waitForOnAirCompute()
        XCTAssertEqual(vm.onAir.squares.first?.bands, ["40m", "20m"])
    }

    // MARK: - Framing

    func test_fit_liveMapFramesTheFirstSquaresThenStaysPut() {
        let start = Date(timeIntervalSince1970: 1_000)
        let later = start.addingTimeInterval(60)
        var policy = StatsOnAirMapFitPolicy()
        XCTAssertTrue(policy.shouldFit(fitID: "24h", locators: [], now: start))
        XCTAssertTrue(policy.shouldFit(fitID: "24h", locators: ["FN42"], now: later), "First squares")
        XCTAssertFalse(policy.shouldFit(fitID: "24h", locators: ["FN42", "JN11"], now: later), "A new one")
        XCTAssertFalse(policy.shouldFit(fitID: "24h", locators: ["FN42", "JN11"], now: later))
    }

    func test_fit_liveMapFramesAgainAfterAFilterChange() {
        let start = Date(timeIntervalSince1970: 1_000)
        let change = start.addingTimeInterval(60)
        var policy = StatsOnAirMapFitPolicy()
        _ = policy.shouldFit(fitID: "24h", locators: ["FN42"], now: start)
        XCTAssertTrue(policy.shouldFit(fitID: "1h", locators: ["FN42"], now: change))
        XCTAssertTrue(policy.shouldFit(fitID: "1h", locators: ["JN11"], now: change.addingTimeInterval(1)),
                      "The data of the new filter")
        XCTAssertFalse(policy.shouldFit(fitID: "1h", locators: ["JN11", "IO91"], now: change.addingTimeInterval(30)))
    }

    func test_fit_withoutAnID_framesOnEveryChange() {
        var policy = StatsOnAirMapFitPolicy()
        XCTAssertTrue(policy.shouldFit(fitID: nil, locators: ["FN42"]))
        XCTAssertFalse(policy.shouldFit(fitID: nil, locators: ["FN42"]))
        XCTAssertTrue(policy.shouldFit(fitID: nil, locators: ["FN42", "JN11"]))
    }

    // MARK: - Analytics

    func test_interactions_areSentAsOperatingHistory() {
        let logger = MockAnalyticsLogger()
        let analytics = UsageAnalytics(logger: logger, isOptedIn: { true },
                                       defaults: makeStore("MapSourceTests.analytics"), now: Date.init)

        OnAirMapAnalytics.record(.periodSelected("lastHour"), analytics: analytics)
        OnAirMapAnalytics.record(.filterApplied("band"), analytics: analytics)
        OnAirMapAnalytics.record(.filtersCleared, analytics: analytics)
        OnAirMapAnalytics.record(.mapLayerToggled("on_air_paths"), analytics: analytics)
        OnAirMapAnalytics.record(.valueSelected("on_air_square"), analytics: analytics)
        OnAirMapAnalytics.record(.valueSelected("on_air_square"), analytics: analytics)
        OnAirMapAnalytics.record(.tabSelected("map"), analytics: analytics)

        let actions = logger.events(named: "feature_action")
        XCTAssertTrue(actions.allSatisfy { $0.string(AnalyticsParam.feature) == "operating_history" })
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.action) },
                       ["filtered", "filtered", "cleared", "configured", "selected"])
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.source) },
                       ["period", "band", "filters", "map_on_air_paths", "on_air_square"])
    }
    #endif
}
