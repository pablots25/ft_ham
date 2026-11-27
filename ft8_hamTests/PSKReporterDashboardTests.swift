//
//  PSKReporterDashboardTests.swift
//  ft8_hamTests
//
//  The PSK Reporter dashboard: the lenient retrieve parser, the store's
//  disk cache and adaptive refresh, grouping, sorting and filtering, the
//  main-screen indicator, the flag and the analytics it sends.
//

import XCTest
import CoreLocation
@testable import ft8_ham

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func reception(
    _ receiver: String,
    locator: String? = "JO62",
    snr: Int? = -10,
    age: TimeInterval = 60,
    frequency: Int64? = 14_074_500,
    mode: String = "FT8",
    dxcc: String? = nil
) -> ReceptionReport {
    ReceptionReport(
        receiverCallsign: receiver, receiverLocator: locator, senderCallsign: "EA4IQL",
        frequencyHz: frequency, snr: snr, mode: mode, flowStart: now.addingTimeInterval(-age),
        receiverDXCC: dxcc
    )
}

// MARK: - Parser

final class PSKReporterRetrieveParserTests: XCTestCase {

    private func parse(_ rows: String) throws -> [ReceptionReport] {
        try ReceptionReportXMLParser.parse(Data("""
        <?xml version="1.0"?>
        <receptionReports currentSeconds="1800000000">\(rows)</receptionReports>
        """.utf8))
    }

    func test_validReport_readsEveryField() throws {
        let reports = try parse("""
        <receptionReport receiverCallsign="k1abc" receiverLocator="fn31pr" senderCallsign="EA4IQL" \
        frequency="14075210" flowStartSeconds="1799999700" mode="FT8" sNR="-7" receiverDXCC="United States"/>
        """)
        let report = try XCTUnwrap(reports.first)
        XCTAssertEqual(report.receiverCallsign, "K1ABC")
        XCTAssertEqual(report.receiverLocator, "FN31PR")
        XCTAssertEqual(report.frequencyHz, 14_075_210)
        XCTAssertEqual(report.snr, -7)
        XCTAssertEqual(report.receiverDXCC, "United States")
        XCTAssertEqual(report.band, .band20m)
    }

    func test_missingOrInvalidGrid_keepsTheReportWithoutOne() throws {
        let reports = try parse("""
        <receptionReport receiverCallsign="NOGRID" senderCallsign="EA4IQL" flowStartSeconds="1799999700" mode="FT8"/>
        <receptionReport receiverCallsign="BADGRID" receiverLocator="ZZ99" senderCallsign="EA4IQL" flowStartSeconds="1799999700" mode="FT8"/>
        <receptionReport receiverCallsign="SHORT" receiverLocator="JO" senderCallsign="EA4IQL" flowStartSeconds="1799999700" mode="FT8"/>
        """)
        XCTAssertEqual(reports.map(\.receiverCallsign), ["NOGRID", "BADGRID", "SHORT"])
        XCTAssertTrue(reports.allSatisfy { $0.receiverLocator == nil })
    }

    func test_missingSNRAndFrequency_areNilNotZero() throws {
        let reports = try parse("""
        <receptionReport receiverCallsign="A1A" receiverLocator="JO62" senderCallsign="EA4IQL" flowStartSeconds="1799999700" mode="FT8"/>
        <receptionReport receiverCallsign="B1B" receiverLocator="JO62" senderCallsign="EA4IQL" frequency="0" flowStartSeconds="1799999701" mode="FT8"/>
        """)
        XCTAssertNil(reports[0].snr)
        XCTAssertNil(reports[0].frequencyHz)
        XCTAssertNil(reports[1].frequencyHz)
        XCTAssertNil(reports[1].band)
    }

    func test_duplicateRows_areKeptOnce() throws {
        let row = """
        <receptionReport receiverCallsign="DL1ABC" receiverLocator="JO62" senderCallsign="EA4IQL" \
        frequency="7075000" flowStartSeconds="1799999700" mode="FT8" sNR="-3"/>
        """
        XCTAssertEqual(try parse(row + row).count, 1)
    }

    func test_rowsWithoutReceiverSenderOrTime_areDropped() throws {
        let reports = try parse("""
        <receptionReport receiverLocator="JO62" senderCallsign="EA4IQL" flowStartSeconds="1799999700"/>
        <receptionReport receiverCallsign="A1A" flowStartSeconds="1799999700"/>
        <receptionReport receiverCallsign="A1A" senderCallsign="EA4IQL"/>
        """)
        XCTAssertTrue(reports.isEmpty)
    }

    func test_emptyResponses_meanNoReports() throws {
        XCTAssertEqual(try ReceptionReportXMLParser.parse(Data()).count, 0)
        XCTAssertEqual(try ReceptionReportXMLParser.parse(Data(" \n".utf8)).count, 0)
        XCTAssertEqual(try parse("").count, 0)
        XCTAssertEqual(try ReceptionReportXMLParser.parse(Data("<receptionReports/>".utf8)).count, 0)
    }

    func test_malformedXML_throws() {
        XCTAssertThrowsError(try ReceptionReportXMLParser.parse(Data("<receptionReports><receptionReport".utf8)))
        XCTAssertThrowsError(try ReceptionReportXMLParser.parse(Data("not xml".utf8)))
    }

    func test_band_comesFromTheFrequency() {
        XCTAssertEqual(reception("A", frequency: 7_075_000).band, .band40m)
        XCTAssertEqual(reception("A", frequency: 50_313_000).band, .band6m)
        XCTAssertNil(reception("A", frequency: 123).band)
        XCTAssertNil(reception("A", frequency: nil).band)
    }
}

// MARK: - Store: cache and adaptive refresh

@MainActor
final class HeardMeStoreDashboardTests: XCTestCase {

    private var defaults: UserDefaults!
    private var analytics: UsageAnalytics!
    private var cacheURL: URL!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "HeardMeStoreDashboardTests")!
        defaults.removePersistentDomain(forName: "HeardMeStoreDashboardTests")
        analytics = UsageAnalytics(logger: MockAnalyticsLogger(), isOptedIn: { true }, defaults: defaults, now: { Date() })
        cacheURL = FileManager.default.temporaryDirectory.appendingPathComponent("heardme-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: cacheURL)
        defaults.removePersistentDomain(forName: "HeardMeStoreDashboardTests")
        super.tearDown()
    }

    private func store(_ fetcher: MockReceptionReportFetcher, cache: URL? = nil, now: Date = Date()) -> HeardMeStore {
        HeardMeStore(fetcher: fetcher, defaults: defaults, analytics: analytics, cacheURL: cache, now: now)
    }

    private func recent(_ receiver: String, locator: String? = "JO62", age: TimeInterval = 60) -> ReceptionReport {
        ReceptionReport(
            receiverCallsign: receiver, receiverLocator: locator, senderCallsign: "EA4IQL",
            frequencyHz: 14_074_500, snr: -10, mode: "FT8", flowStart: Date().addingTimeInterval(-age)
        )
    }

    func test_gridlessReceivers_areInReportsButNotOnTheMapLayer() async {
        let fetcher = MockReceptionReportFetcher(result: .success([recent("DL1ABC"), recent("NOGRID", locator: nil)]))
        let s = store(fetcher)
        s.window = .twentyFourHours
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(Set(s.reports.map(\.receiverCallsign)), ["DL1ABC", "NOGRID"])
        XCTAssertEqual(s.stations.map(\.callsign), ["DL1ABC"])
        XCTAssertEqual(s.reportsCallsign, "EA4IQL")
    }

    func test_mapLayer_usesTheLatestGridWhenTheLatestReportHasNone() {
        let stations = HeardMeStore.group([
            recent("P1ABC", locator: "JN58", age: 600),
            recent("P1ABC", locator: nil, age: 30),
        ], myLocator: "IN80")
        XCTAssertEqual(stations.first?.locator, "JN58")
        XCTAssertEqual(stations.first?.lastHeard.timeIntervalSinceNow ?? 0, -30, accuracy: 2)
    }

    func test_cache_roundTripsAcrossRelaunch() async throws {
        let fetcher = MockReceptionReportFetcher(result: .success([recent("DL1ABC"), recent("G4XYZ", locator: "IO91")]))
        let first = store(fetcher, cache: cacheURL)
        await first.refresh(callsign: "EA4IQL", myLocator: "IN80")

        // The write runs off the main actor.
        for _ in 0..<50 where !FileManager.default.fileExists(atPath: cacheURL.path) {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let relaunched = store(MockReceptionReportFetcher(result: .success([])), cache: cacheURL)
        XCTAssertEqual(Set(relaunched.reports.map(\.receiverCallsign)), ["DL1ABC", "G4XYZ"])
        XCTAssertEqual(relaunched.reportsCallsign, "EA4IQL")
    }

    func test_cache_dropsReportsOlderThan24Hours() throws {
        let cache = HeardMeCache(callsign: "EA4IQL", myLocator: "IN80", fetchedAt: now, reports: [
            reception("OLD", age: 25 * 3600),
            reception("NEW", age: 60),
        ])
        cache.save(to: cacheURL)
        let loaded = try XCTUnwrap(HeardMeCache.load(from: cacheURL, now: now))
        XCTAssertEqual(loaded.reports.map(\.receiverCallsign), ["NEW"])
    }

    func test_cache_withNothingRecent_isIgnored() {
        HeardMeCache(callsign: "EA4IQL", myLocator: "IN80", fetchedAt: now, reports: [reception("OLD", age: 30 * 3600)])
            .save(to: cacheURL)
        XCTAssertNil(HeardMeCache.load(from: cacheURL, now: now))
        XCTAssertNil(HeardMeCache.load(from: cacheURL.appendingPathExtension("missing"), now: now))
    }

    func test_storeWithoutCacheURL_startsEmpty() {
        HeardMeCache(callsign: "EA4IQL", myLocator: "IN80", fetchedAt: now, reports: [reception("X")]).save(to: cacheURL)
        XCTAssertTrue(store(MockReceptionReportFetcher(result: .success([]))).reports.isEmpty)
    }

    func test_autoRefreshInterval_isShortAfterTransmitting() {
        XCTAssertEqual(HeardMeStore.autoRefreshInterval(lastTransmission: now.addingTimeInterval(-60), now: now), 5 * 60)
        XCTAssertEqual(HeardMeStore.autoRefreshInterval(lastTransmission: now.addingTimeInterval(-31 * 60), now: now), 15 * 60)
        XCTAssertEqual(HeardMeStore.autoRefreshInterval(lastTransmission: nil, now: now), 15 * 60)
    }

    func test_refreshIsDue_followsTheAdaptiveInterval() async {
        let s = store(MockReceptionReportFetcher(result: .success([])))
        XCTAssertTrue(s.isRefreshDue(callsign: "EA4IQL", lastTransmission: nil), "never fetched")
        XCTAssertFalse(s.isRefreshDue(callsign: " ", lastTransmission: nil), "no callsign")

        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        let fetched = Date()
        XCTAssertFalse(s.isRefreshDue(callsign: "EA4IQL", lastTransmission: nil, now: fetched.addingTimeInterval(60)),
                       "inside the rate limit")
        XCTAssertTrue(s.isRefreshDue(callsign: "EA4IQL", lastTransmission: fetched, now: fetched.addingTimeInterval(6 * 60)),
                      "on the air: every 5 minutes")
        XCTAssertFalse(s.isRefreshDue(callsign: "EA4IQL", lastTransmission: nil, now: fetched.addingTimeInterval(6 * 60)),
                       "idle: not before 15 minutes")
        XCTAssertTrue(s.isRefreshDue(callsign: "EA4IQL", lastTransmission: nil, now: fetched.addingTimeInterval(16 * 60)))
        XCTAssertTrue(s.isRefreshDue(callsign: "EA1XYZ", lastTransmission: nil, now: fetched.addingTimeInterval(6 * 60)),
                      "a new callsign does not wait for the interval")
    }

    func test_refreshIfDue_insideTheInterval_doesNotQuery() async {
        let fetcher = MockReceptionReportFetcher(result: .success([]))
        let s = store(fetcher, now: Date())
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        s.refreshIfDue(callsign: "EA4IQL", myLocator: "IN80", lastTransmission: Date())
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(fetcher.calls.count, 1)
    }
}

// MARK: - Grouping, sorting and filtering

final class PSKReporterDashboardStationTests: XCTestCase {

    func test_group_keepsGridlessReceiversWithoutPositionOrDistance() throws {
        let stations = PSKReporterDashboard.group([reception("NOGRID", locator: nil)], myLocator: "IN80")
        let station = try XCTUnwrap(stations.first)
        XCTAssertNil(station.locator)
        XCTAssertNil(station.coordinate)
        XCTAssertNil(station.distanceKm)
    }

    func test_group_aggregatesOneReceiver() throws {
        let stations = PSKReporterDashboard.group([
            reception("DL1ABC", locator: "JO62", snr: -20, age: 900, frequency: 7_075_000),
            reception("DL1ABC", locator: nil, snr: -4, age: 600, frequency: 14_075_000, dxcc: "Germany"),
            reception("DL1ABC", locator: "JO62QM", snr: -12, age: 60, frequency: 14_075_100, mode: "ft4"),
        ], myLocator: "IN80")
        let station = try XCTUnwrap(stations.first)
        XCTAssertEqual(stations.count, 1)
        XCTAssertEqual(station.reportCount, 3)
        XCTAssertEqual(station.bestSNR, -4)
        XCTAssertEqual(station.latestSNR, -12)
        XCTAssertEqual(station.locator, "JO62QM")
        XCTAssertEqual(station.band, .band20m)
        XCTAssertEqual(station.mode, "FT4")
        XCTAssertEqual(station.frequencyHz, 14_075_100)
        XCTAssertEqual(station.dxcc, "Germany")
        XCTAssertEqual(station.lastHeard, now.addingTimeInterval(-60))
    }

    func test_distances_matchKnownPaths() throws {
        let toUSA = try XCTUnwrap(PSKReporterDashboard.group([reception("K1ABC", locator: "FN31")], myLocator: "IN80").first?.distanceKm)
        XCTAssertEqual(toUSA, 5_705, accuracy: 60)
        let parisBerlin = try XCTUnwrap(PSKReporterDashboard.group([reception("DL1ABC", locator: "JO62")], myLocator: "JN18").first?.distanceKm)
        XCTAssertEqual(parisBerlin, 834, accuracy: 20)
    }

    func test_invalidOwnGrid_meansNoDistances() {
        let stations = PSKReporterDashboard.group([reception("DL1ABC")], myLocator: "XX")
        XCTAssertNil(stations.first?.distanceKm)
        XCTAssertNotNil(stations.first?.coordinate)
    }

    func test_window_dropsOlderReports() {
        let reports = [reception("NEW", age: 60), reception("OLD", age: 2 * 3600)]
        let lastHour = PSKReporterDashboard.stations(from: reports, myLocator: "IN80", window: .oneHour, now: now)
        XCTAssertEqual(lastHour.map(\.callsign), ["NEW"])
        let day = PSKReporterDashboard.stations(from: reports, myLocator: "IN80", window: .twentyFourHours, now: now)
        XCTAssertEqual(Set(day.map(\.callsign)), ["NEW", "OLD"])
    }

    func test_filter_byBandAndMode() {
        let reports = [
            reception("FORTY", frequency: 7_075_000),
            reception("TWENTY", frequency: 14_075_000),
            reception("TWENTYFT4", frequency: 14_081_000, mode: "FT4"),
        ]
        func calls(_ filter: PSKReporterStationFilter) -> Set<String> {
            Set(PSKReporterDashboard.stations(from: reports, myLocator: "IN80", window: .oneHour, filter: filter, now: now).map(\.callsign))
        }
        XCTAssertEqual(calls(.all), ["FORTY", "TWENTY", "TWENTYFT4"])
        XCTAssertEqual(calls(PSKReporterStationFilter(band: .band20m)), ["TWENTY", "TWENTYFT4"])
        XCTAssertEqual(calls(PSKReporterStationFilter(mode: "FT4")), ["TWENTYFT4"])
        XCTAssertEqual(calls(PSKReporterStationFilter(band: .band40m, mode: "FT4")), [])
    }

    func test_bandFilter_usesEachReportNotTheStation() {
        // Heard on 40 m earlier and 20 m later: a 40 m filter still shows it.
        let reports = [reception("DL1ABC", age: 600, frequency: 7_075_000), reception("DL1ABC", age: 60, frequency: 14_075_000)]
        let forty = PSKReporterDashboard.stations(
            from: reports, myLocator: "IN80", window: .oneHour, filter: PSKReporterStationFilter(band: .band40m), now: now
        )
        XCTAssertEqual(forty.first?.band, .band40m)
        XCTAssertEqual(forty.first?.reportCount, 1)
    }

    private var mixed: [PSKReporterHeardStation] {
        PSKReporterDashboard.group([
            reception("NEAR", locator: "IN81", snr: -20, age: 300),
            reception("FAR", locator: "FN31", snr: 5, age: 600),
            reception("NOGRID", locator: nil, snr: nil, age: 30),
            reception("MID", locator: "JO62", snr: -5, age: 120),
        ], myLocator: "IN80")
    }

    func test_sort_byDistance_putsGridlessLast() {
        XCTAssertEqual(PSKReporterDashboard.sorted(mixed, by: .distance).map(\.callsign), ["NEAR", "MID", "FAR", "NOGRID"])
    }

    func test_sort_bySNR_strongestFirstMissingLast() {
        XCTAssertEqual(PSKReporterDashboard.sorted(mixed, by: .snr).map(\.callsign), ["FAR", "MID", "NEAR", "NOGRID"])
    }

    func test_sort_byTime_newestFirst() {
        XCTAssertEqual(PSKReporterDashboard.sorted(mixed, by: .time).map(\.callsign), ["NOGRID", "MID", "NEAR", "FAR"])
    }

    func test_sort_byCallsign() {
        XCTAssertEqual(PSKReporterDashboard.sorted(mixed, by: .callsign).map(\.callsign), ["FAR", "MID", "NEAR", "NOGRID"])
    }

    func test_sort_tiesFallBackToCallsign() {
        let tied = PSKReporterDashboard.group([reception("B2B", snr: -5), reception("A1A", snr: -5)], myLocator: "IN80")
        XCTAssertEqual(PSKReporterDashboard.sorted(tied, by: .snr).map(\.callsign), ["A1A", "B2B"])
        XCTAssertEqual(PSKReporterDashboard.sorted(tied, by: .distance).map(\.callsign), ["A1A", "B2B"])
    }

    func test_filterMenus_listWhatIsPresentInOrder() {
        let reports = [
            reception("A", frequency: 14_075_000, mode: "ft8"),
            reception("B", frequency: 7_075_000, mode: "FT4"),
            reception("C", frequency: nil, mode: ""),
        ]
        XCTAssertEqual(PSKReporterDashboard.bands(in: reports), [.band40m, .band20m])
        XCTAssertEqual(PSKReporterDashboard.modes(in: reports), ["FT4", "FT8"])
    }

    func test_summary() {
        let summary = PSKReporterDashboard.summary(of: mixed)
        XCTAssertEqual(summary.stationCount, 4)
        XCTAssertEqual(summary.reportCount, 4)
        XCTAssertEqual(summary.withoutGrid, 1)
        XCTAssertEqual(summary.farthest?.callsign, "FAR")
        XCTAssertEqual(summary.bestSNR, 5)
        XCTAssertEqual(PSKReporterDashboard.summary(of: []), PSKReporterDashboard.Summary())
    }

    func test_sortRawValues_areStableAnalyticsSources() {
        XCTAssertEqual(PSKReporterStationSort.allCases.map(\.rawValue), ["distance", "snr", "time", "callsign"])
    }

    func test_mapRegion_fitsEveryPoint() throws {
        XCTAssertNil(PSKReporterFormat.region(fitting: []))
        let points = [
            CLLocationCoordinate2D(latitude: 40.5, longitude: -3),    // IN80
            CLLocationCoordinate2D(latitude: 41.5, longitude: -73),   // FN31
            CLLocationCoordinate2D(latitude: 35.5, longitude: 139),   // PM95
            CLLocationCoordinate2D(latitude: -33.5, longitude: 151),  // QF56
        ]
        for aspect in [0.5, 1, 1.6] {
            let region = try XCTUnwrap(PSKReporterFormat.region(fitting: points, aspect: aspect))
            for point in points {
                XCTAssertLessThanOrEqual(abs(point.latitude - region.center.latitude), region.span.latitudeDelta / 2, "\(point) \(aspect)")
                XCTAssertLessThanOrEqual(abs(point.longitude - region.center.longitude), region.span.longitudeDelta / 2, "\(point) \(aspect)")
            }
        }
        // A tall map gets a taller region, so MapKit keeps the full width.
        let europe = [CLLocationCoordinate2D(latitude: 40, longitude: -3), CLLocationCoordinate2D(latitude: 52, longitude: 13)]
        let wide = try XCTUnwrap(PSKReporterFormat.region(fitting: europe, aspect: 0.5))
        let tall = try XCTUnwrap(PSKReporterFormat.region(fitting: europe, aspect: 2))
        XCTAssertGreaterThan(tall.span.latitudeDelta, wide.span.latitudeDelta)
        let single = try XCTUnwrap(PSKReporterFormat.region(fitting: [CLLocationCoordinate2D(latitude: 1, longitude: 2)]))
        XCTAssertGreaterThan(single.span.latitudeDelta, 3, "a single point still gets a usable zoom")
        XCTAssertLessThan(single.span.latitudeDelta, 20)
    }
}

// MARK: - Indicator

final class PSKReporterIndicatorTests: XCTestCase {

    private func state(
        enabled: Bool = true, mode: Bool = true, receiver: Bool = true,
        lastSuccess: Date? = nil, error: String? = nil
    ) -> PSKReporterIndicatorState? {
        PSKReporterDashboard.indicatorState(
            isEnabled: enabled, reportsCurrentMode: mode, hasReceiver: receiver,
            lastSuccess: lastSuccess, lastError: error, now: now
        )
    }

    func test_states() {
        XCTAssertNil(state(enabled: false), "no chip while reporting is off")
        XCTAssertEqual(state(mode: false), .paused)
        XCTAssertEqual(state(receiver: false), .paused)
        XCTAssertEqual(state(), .waiting)
        XCTAssertEqual(state(lastSuccess: now.addingTimeInterval(-120)), .active)
        XCTAssertEqual(state(lastSuccess: now.addingTimeInterval(-11 * 60)), .waiting)
        XCTAssertEqual(state(lastSuccess: now.addingTimeInterval(-60), error: "x"), .error)
    }

    func test_reportedModes() {
        XCTAssertEqual(PSKReporterDashboard.reportedModes(ft8: true, ft4: false), "FT8")
        XCTAssertEqual(PSKReporterDashboard.reportedModes(ft8: false, ft4: true), "FT4")
        XCTAssertEqual(PSKReporterDashboard.reportedModes(ft8: true, ft4: true), String(localized: "FT8 and FT4"))
        XCTAssertEqual(PSKReporterDashboard.reportedModes(ft8: false, ft4: false), String(localized: "None"))
    }
}

// MARK: - Flag, feature state and analytics

@MainActor
final class PSKReporterDashboardAnalyticsTests: XCTestCase {

    private var defaults: UserDefaults!
    private var logger: MockAnalyticsLogger!
    private var tracker: PSKReporterDashboardAnalytics!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "PSKReporterDashboardAnalyticsTests")!
        defaults.removePersistentDomain(forName: "PSKReporterDashboardAnalyticsTests")
        logger = MockAnalyticsLogger()
        tracker = PSKReporterDashboardAnalytics(
            analytics: UsageAnalytics(logger: logger, isOptedIn: { true }, defaults: defaults, now: { Date() })
        )
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "PSKReporterDashboardAnalyticsTests")
        super.tearDown()
    }

    private var actions: [(action: String?, source: String?)] {
        logger.events(named: "feature_action")
            .filter { $0.string("feature") == "psk_reporter_dashboard" }
            .map { ($0.string("action"), $0.string("source")) }
    }

    func test_flag_usesItsRemoteConfigKeyAndIsOffInRelease() {
        XCTAssertEqual(FeatureFlag.enablePSKReporterDashboard.rawValue, "enablePSKReporterDashboard")
        #if DEBUG
        XCTAssertTrue(FeatureFlag.enablePSKReporterDashboard.defaultValue)
        #else
        XCTAssertFalse(FeatureFlag.enablePSKReporterDashboard.defaultValue)
        #endif
    }

    func test_rawValues() {
        XCTAssertEqual(AnalyticsFeature.pskReporterDashboard.rawValue, "psk_reporter_dashboard")
        XCTAssertEqual(AnalyticsScreen.pskReporterDashboard.rawValue, "psk_reporter_dashboard")
        XCTAssertNil(AnalyticsFeature.pskReporterDashboard.premiumFeature, "gated by psk_reporter, not a product of its own")
        XCTAssertEqual(PSKReporterDashboardSource.settings.rawValue, "settings")
        XCTAssertEqual(PSKReporterDashboardSource.statusChip.rawValue, "status_chip")
    }

    func test_featureState_followsFlagAndPremium() {
        func state(premium: Bool, flags: Set<FeatureFlag>) -> FeatureUsageState? {
            FeatureStateCollector.states(defaults: defaults, context: FeatureStateCollector.Context(
                isPremium: premium, isFlagEnabled: { flags.contains($0) },
                hasQRZKey: false, hasLoTWCertificate: false, hasEQSLCredentials: false
            ))[.pskReporterDashboard]
        }
        XCTAssertNil(state(premium: true, flags: []))
        XCTAssertEqual(state(premium: true, flags: [.enablePSKReporterDashboard]), .on)
        XCTAssertEqual(state(premium: false, flags: [.enablePSKReporterDashboard]), .locked)
    }

    func test_actions_sendFeatureActionWithSource() {
        tracker.opened(from: PSKReporterDashboardSource.statusChip.rawValue)
        tracker.selectedTab("map")
        tracker.selectedSort(.snr)
        tracker.filteredWindow(.sixHours)
        tracker.filtered(by: "band")
        tracker.refreshed()

        let sent = actions
        XCTAssertEqual(sent.map(\.action), ["opened", "selected", "selected", "filtered", "filtered", "started"])
        XCTAssertEqual(sent.map(\.source), ["status_chip", "map", "sort_snr", "window_6h", "band", "refresh"])
    }

    func test_sources_fitFirebaseRules() {
        let sources = PSKReporterStationSort.allCases.map { "sort_\($0.rawValue)" }
            + HeardMeWindow.allCases.map { "window_\($0.analyticsSource)" }
            + ["overview", "stations", "map", "band", "mode", "refresh", "settings", "status_chip"]
        for source in sources {
            XCTAssertNotNil(source.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), source)
        }
    }
}
