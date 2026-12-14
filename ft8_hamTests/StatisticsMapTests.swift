//
//  StatisticsMapTests.swift
//  ft8_hamTests
//
//  Map tab of the Statistics dashboard: Maidenhead square math, map data
//  aggregation, grid selection, layers, analytics and the LogEntry mapping.
//

import XCTest
@testable import ft8_ham

#if canImport(FTHamPremium)
import FTHamPremium

private func qso(
    _ call: String,
    grid: String,
    lotw: Bool = false,
    qrz: Bool = false,
    country: String? = nil,
    lat: Double? = nil,
    lon: Double? = nil,
    daysAgo: Int = 1
) -> StatisticsQSO {
    StatisticsQSO(
        id: UUID(), callsign: call, grid: grid, date: Date().addingTimeInterval(Double(-daysAgo) * 86_400),
        frequencyHz: nil, mode: "FT8", band: "20m", rstSent: "-10", rstRcvd: "-12",
        stationCallsign: nil, cqModifier: nil, mySigInfo: nil, country: country, flag: nil,
        confirmedLoTW: lotw, confirmedQRZ: qrz, countryLatitude: lat, countryLongitude: lon
    )
}

// MARK: - Maidenhead

final class StatsMaidenheadTests: XCTestCase {

    func test_square_normalizesAndValidates() {
        XCTAssertEqual(StatsMaidenhead.square(of: "jn11"), "JN11")
        XCTAssertEqual(StatsMaidenhead.square(of: "IN80dk"), "IN80")
        XCTAssertEqual(StatsMaidenhead.square(of: " FN31 "), "FN31")
        XCTAssertNil(StatsMaidenhead.square(of: ""))
        XCTAssertNil(StatsMaidenhead.square(of: "JN1"))
        XCTAssertNil(StatsMaidenhead.square(of: "ZZ11"))   // field past R
        XCTAssertEqual(StatsMaidenhead.square(of: "RR72"), "RR72")   // field R is the last valid one
        XCTAssertNil(StatsMaidenhead.square(of: "RR73"), "The FT8 sign-off is not a grid")
        XCTAssertNil(StatsMaidenhead.square(of: "rr73"))
        XCTAssertNil(StatsMaidenhead.square(of: "J1N1"))
    }

    func test_bounds_ofKnownSquare() {
        let b = StatsMaidenhead.bounds(of: "JN11")
        XCTAssertEqual(b?.west, 2)
        XCTAssertEqual(b?.south, 41)
        XCTAssertEqual(b?.width, 2)
        XCTAssertEqual(b?.height, 1)
    }

    func test_bounds_ofFirstAndLastSquare() {
        XCTAssertEqual(StatsMaidenhead.bounds(of: "AA00")?.west, -180)
        XCTAssertEqual(StatsMaidenhead.bounds(of: "AA00")?.south, -90)
        XCTAssertEqual(StatsMaidenhead.bounds(of: "RR99")?.west, 178)
        XCTAssertEqual(StatsMaidenhead.bounds(of: "RR99")?.south, 89)
    }

    func test_squareFromCoordinate_roundTripsSquareCenters() {
        for locator in ["JN11", "FN31", "PM95", "QF56", "GG66", "AA00", "RR99", "IO91"] {
            let b = StatsMaidenhead.bounds(of: locator)!
            let found = StatsMaidenhead.square(latitude: b.south + 0.5, longitude: b.west + 1)
            XCTAssertEqual(found, locator)
        }
    }

    /// Cities and their published 4-character locators, on every continent
    /// and both sides of the equator and the prime meridian.
    func test_squareFromCoordinate_matchesPublishedLocatorsOfCities() {
        let cities: [(name: String, lat: Double, lon: Double, locator: String)] = [
            ("Madrid", 40.4168, -3.7038, "IN80"),
            ("London", 51.5074, -0.1278, "IO91"),
            ("Boston", 42.3601, -71.0589, "FN42"),
            ("Tokyo", 35.6762, 139.6503, "PM95"),
            ("Sydney", -33.8688, 151.2093, "QF56"),
            ("Rio de Janeiro", -22.9068, -43.1729, "GG87"),
            ("Cape Town", -33.9249, 18.4241, "JF96"),
        ]
        for city in cities {
            XCTAssertEqual(StatsMaidenhead.square(latitude: city.lat, longitude: city.lon), city.locator, city.name)
            let b = StatsMaidenhead.bounds(of: city.locator)!
            XCTAssertTrue((b.south..<b.south + b.height).contains(city.lat), city.name)
            XCTAssertTrue((b.west..<b.west + b.width).contains(city.lon), city.name)
        }
    }

    func test_bounds_ofMadridSquare_isTwoByOneDegrees() {
        let b = StatsMaidenhead.bounds(of: "in80")
        XCTAssertEqual(b?.west, -4)
        XCTAssertEqual(b?.south, 40)
        XCTAssertEqual(b?.width, 2)
        XCTAssertEqual(b?.height, 1)
    }

    func test_squareFromCoordinate_handlesEdges() {
        XCTAssertEqual(StatsMaidenhead.square(latitude: 90, longitude: 180), "AR09")   // wraps east edge, clamps the pole
        XCTAssertEqual(StatsMaidenhead.square(latitude: -90, longitude: -180), "AA00")
        XCTAssertEqual(StatsMaidenhead.square(latitude: 41.5, longitude: 363), "JN11") // 363° = 3°
    }
}

// MARK: - Map data

final class StatsMapDataTests: XCTestCase {

    func test_squares_countQSOs_andAreConfirmedWhenAnyQSOIs() {
        let data = StatisticsEngine.mapData(entries: [
            qso("A", grid: "JN11"),
            qso("B", grid: "jn11aa", lotw: true),
            qso("C", grid: "FN31"),
            qso("D", grid: "FN31", qrz: true),
            qso("E", grid: "IO91"),
            qso("F", grid: ""),          // no grid: not a square
        ], myGrid: "")
        let byLocator = Dictionary(uniqueKeysWithValues: data.squares.map { ($0.locator, $0) })
        XCTAssertEqual(Set(byLocator.keys), ["JN11", "FN31", "IO91"])
        XCTAssertEqual(byLocator["JN11"]?.count, 2)
        XCTAssertEqual(byLocator["JN11"]?.confirmed, true)
        XCTAssertEqual(byLocator["FN31"]?.confirmed, true)
        XCTAssertEqual(byLocator["IO91"]?.confirmed, false)
        XCTAssertEqual(data.maxSquareCount, 2)
    }

    func test_countries_needALocation() {
        let data = StatisticsEngine.mapData(entries: [
            qso("JA1A", grid: "", country: "Japan", lat: 36, lon: 138),
            qso("JA1B", grid: "", lotw: true, country: "Japan", lat: 36, lon: 138),
            qso("X", grid: "", country: "Nowhere"),   // no location
        ], myGrid: "")
        XCTAssertEqual(data.countries.map(\.country), ["Japan"])
        XCTAssertEqual(data.countries.first?.count, 2)
        XCTAssertEqual(data.countries.first?.confirmed, true)
        XCTAssertEqual(data.countries.first?.longitude, 138)
        XCTAssertFalse(data.isEmpty)
    }

    func test_paths_areLongestFirst_andCapped() {
        let entries = ["JN11", "FN31", "PM95", "QF56", "IN80"].map { qso($0, grid: $0) }
        let data = StatisticsEngine.mapData(entries: entries, myGrid: "IN80", pathLimit: 3)
        XCTAssertEqual(data.paths.count, 3)
        XCTAssertEqual(data.paths.map(\.distanceKm), data.paths.map(\.distanceKm).sorted(by: >))
        XCTAssertFalse(data.paths.contains { $0.locator == "IN80" })   // the home square is the shortest
        XCTAssertNotNil(data.home)
    }

    func test_noHomeGrid_noPaths() {
        let data = StatisticsEngine.mapData(entries: [qso("A", grid: "JN11")], myGrid: "")
        XCTAssertTrue(data.paths.isEmpty)
        XCTAssertNil(data.home)
    }

    func test_emptyLog_isEmpty() {
        XCTAssertTrue(StatisticsEngine.mapData(entries: [], myGrid: "IN80").isEmpty)
    }

    func test_eachComputation_hasANewVersion() {
        let a = StatisticsEngine.mapData(entries: [], myGrid: "")
        let b = StatisticsEngine.mapData(entries: [], myGrid: "")
        XCTAssertNotEqual(a.version, b.version)
    }

    func test_gridSelection_matchesFourCharacterSquare() {
        XCTAssertTrue(StatsSelection.grid("JN11").matches(qso("A", grid: "jn11ab")))
        XCTAssertFalse(StatsSelection.grid("JN11").matches(qso("A", grid: "JN12")))
        XCTAssertFalse(StatsSelection.grid("JN11").matches(qso("A", grid: "")))
        XCTAssertEqual(StatsSelection.grid("JN11").kind, "grid")
        XCTAssertFalse(StatsSelection.grid("JN11").isFilterable)
    }

    func test_isConfirmed_anyService() {
        XCTAssertFalse(qso("A", grid: "").isConfirmed)
        XCTAssertTrue(qso("A", grid: "", lotw: true).isConfirmed)
        XCTAssertTrue(qso("A", grid: "", qrz: true).isConfirmed)
    }
}

// MARK: - View model

@MainActor
final class StatisticsMapViewModelTests: XCTestCase {

    func test_mapData_followsTheFilter() async {
        let entries = [
            qso("A", grid: "JN11"),
            StatisticsQSO(id: UUID(), callsign: "B", grid: "FN31", date: Date(), frequencyHz: nil,
                          mode: "FT4", band: "40m", rstSent: "", rstRcvd: "", stationCallsign: nil,
                          cqModifier: nil, mySigInfo: nil, country: nil, flag: nil),
        ]
        let vm = StatisticsDashboardViewModel(entries: entries, myGrid: "IN80", filter: StatsFilter())
        await vm.waitForCompute()
        XCTAssertEqual(Set(vm.mapData.squares.map(\.locator)), ["JN11", "FN31"])

        vm.toggleMode("FT4")
        await vm.waitForCompute()
        XCTAssertEqual(vm.mapData.squares.map(\.locator), ["FN31"])
    }

    func test_pathsAndRings_needAHomeGrid() async {
        let withHome = StatisticsDashboardViewModel(entries: [qso("A", grid: "JN11")], myGrid: "IN80")
        await withHome.waitForCompute()
        XCTAssertEqual(withHome.availableMapLayers, [.grids, .countries, .paths, .rings])

        let noHome = StatisticsDashboardViewModel(entries: [qso("A", grid: "JN11")], myGrid: "")
        await noHome.waitForCompute()
        XCTAssertEqual(noHome.availableMapLayers, [.grids, .countries])
    }

    func test_toggleMapLayer() {
        let vm = StatisticsDashboardViewModel(entries: [])
        XCTAssertTrue(vm.mapLayers.contains(.grids))
        vm.toggleMapLayer(.grids)
        XCTAssertFalse(vm.mapLayers.contains(.grids))
        vm.toggleMapLayer(.paths)
        XCTAssertTrue(vm.mapLayers.contains(.paths))
    }

    func test_mapTab_isSecond() {
        XCTAssertEqual(StatsTab.allCases, [.overview, .map, .bandsAndTime, .dx, .onAir])
        XCTAssertEqual(StatsTab.map.rawValue, "map")
    }
}

// MARK: - Analytics

@MainActor
final class StatisticsMapAnalyticsTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!
    private let suiteName = "StatisticsMapAnalyticsTests"

    override func setUp() {
        super.setUp()
        logger = MockAnalyticsLogger()
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = UsageAnalytics(logger: logger, isOptedIn: { true }, defaults: UserDefaults(suiteName: suiteName)!)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = nil
        logger = nil
        super.tearDown()
    }

    func test_mapEvents_areSentAsConfigured() {
        StatisticsAnalytics.record(.mapLayerToggled("paths"), analytics: analytics)
        StatisticsAnalytics.record(.mapColorModeSelected("confirmation"), analytics: analytics)
        let actions = logger.events(named: UsageAnalyticsEvent.Name.featureAction)
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.action) }, ["configured", "configured"])
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.source) }, ["map_paths", "map_color_confirmation"])
        XCTAssertTrue(actions.allSatisfy { $0.string(AnalyticsParam.feature) == "statistics" })
    }

    func test_gridSelection_sendsOnlyTheKind() {
        StatisticsAnalytics.record(.valueSelected(StatsSelection.grid("JN11").kind), analytics: analytics)
        let source = logger.events(named: UsageAnalyticsEvent.Name.featureAction).first?.string(AnalyticsParam.source)
        XCTAssertEqual(source, "grid")
    }
}

// MARK: - LogEntry → StatisticsQSO

final class StatisticsQSOMappingTests: XCTestCase {

    private func entry(_ call: String, lotw: LogSyncStatus = .notUploaded, qrz: LogSyncStatus = .notUploaded) -> LogEntry {
        LogEntry(
            callsign: call, grid: "FN31", date: Date(), frequencyHz: nil, mode: "FT8", band: "20m",
            rstSent: "", rstRcvd: "", stationCallsign: nil, cqModifier: nil, mySigInfo: nil,
            country: nil, flag: nil, qrzStatus: qrz, lotwStatus: lotw
        )
    }

    func test_onlyConfirmedStatus_countsAsConfirmed() {
        XCTAssertTrue(entry("K1A", lotw: .confirmed).toStatisticsQSO().confirmedLoTW)
        XCTAssertTrue(entry("K1A", qrz: .confirmed).toStatisticsQSO().confirmedQRZ)
        XCTAssertFalse(entry("K1A", lotw: .uploaded, qrz: .pending).toStatisticsQSO().isConfirmed)
    }

    /// cty.dat stores west-positive longitudes; the map needs east-positive.
    func test_countryLocation_isEastPositive() throws {
        let usa = try XCTUnwrap(LogEntry.statisticsCountryLocation(for: "K1ABC"))
        XCTAssertLessThan(usa.longitude, -60)       // western hemisphere
        let japan = try XCTUnwrap(LogEntry.statisticsCountryLocation(for: "JA1ABC"))
        XCTAssertGreaterThan(japan.longitude, 120)  // eastern hemisphere
        let germany = try XCTUnwrap(LogEntry.statisticsCountryLocation(for: "DL1ABC"))
        XCTAssertGreaterThan(germany.longitude, 0)
    }
}
#endif
