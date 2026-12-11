//
//  OnAirMapTests.swift
//  ft8_hamTests
//
//  The On Air map: grid squares heard per band, the greyline, and the
//  analytics its interactions send.
//

import MapKit
import XCTest
@testable import ft8_ham
#if canImport(FTHamPremium)
@testable import FTHamPremium

@MainActor
final class OnAirMapTests: XCTestCase {

    private func station(_ call: String, grid: String?, decodes: Int = 1, snr: Int = -10, km: Double? = nil) -> StatsHeardStation {
        StatsHeardStation(callsign: call, decodes: decodes, bestSNR: snr, grid: grid, distanceKm: km, country: nil)
    }

    private func bucket(band: String, _ stations: [StatsHeardStation]) -> StatsOnAirBucket {
        StatsOnAirBucket(
            day: Date(timeIntervalSince1970: 1_799_971_200), band: band, mode: "FT8",
            rxSlots: 1, slotSeconds: 15, decodes: stations.map(\.decodes).reduce(0, +),
            transmissions: 0, cqCalls: 0, callsToMe: 0, decodesByHour: [], slotsByHour: [],
            stations: stations
        )
    }

    // MARK: - Squares

    func test_squares_groupStationsByFourCharacterSquareAndBand() {
        let summary = StatsOnAirEngine.compute([
            bucket(band: "20m", [station("K1ABC", grid: "FN42ab", decodes: 5, snr: -3, km: 5_600),
                                 station("W1XYZ", grid: "fn42", decodes: 2, snr: -12, km: 5_500)]),
            bucket(band: "40m", [station("K1ABC", grid: "FN42", decodes: 1, snr: 2, km: 5_600)]),
        ])
        XCTAssertEqual(summary.squares.count, 1)
        let square = summary.squares[0]
        XCTAssertEqual(square.locator, "FN42")
        XCTAssertEqual(square.decodesByBand, ["20m": 7, "40m": 1])
        XCTAssertEqual(square.decodes, 8)
        XCTAssertEqual(square.stations, 2)
        XCTAssertEqual(square.mainBand, "20m")
        XCTAssertEqual(square.bands, ["40m", "20m"], "Long to short wavelength")
        XCTAssertEqual(square.bestSNR, 2)
        XCTAssertEqual(square.distanceKm, 5_600)
        XCTAssertEqual(square.topCallsigns, ["K1ABC", "W1XYZ"])
    }

    func test_squares_skipStationsWithoutAValidGrid() {
        let summary = StatsOnAirEngine.compute([
            bucket(band: "20m", [station("K1ABC", grid: nil), station("R1ABC", grid: "RR73"), station("X1", grid: "ZZ99")]),
        ])
        XCTAssertTrue(summary.squares.isEmpty)
        XCTAssertEqual(summary.uniqueStations, 3, "They still count as stations heard")
    }

    func test_mapBands_areTheSquaresMainBands() {
        let summary = StatsOnAirEngine.compute([
            bucket(band: "10m", [station("A1", grid: "IN80")]),
            bucket(band: "40m", [station("B1", grid: "JN18", decodes: 3)]),
            bucket(band: "20m", [station("B1", grid: "JN18", decodes: 1)]),
        ])
        XCTAssertEqual(summary.mapBands, ["40m", "10m"])
    }

    func test_squares_followTheBandFilter() {
        let buckets = [
            bucket(band: "20m", [station("A1", grid: "IN80")]),
            bucket(band: "40m", [station("B1", grid: "JN18")]),
        ]
        let filtered = StatsOnAirEngine.filter(buckets, filter: StatsFilter(bands: ["40m"]))
        XCTAssertEqual(StatsOnAirEngine.compute(filtered).squares.map(\.locator), ["JN18"])
    }

    func test_mainBand_tieGoesToTheFirstBandAlphabetically() {
        let square = StatsOnAirSummary.SquareRow(
            locator: "IN80", decodesByBand: ["40m": 2, "20m": 2], stations: 1,
            bestSNR: 0, distanceKm: nil, topCallsigns: []
        )
        XCTAssertEqual(square.mainBand, "20m")
    }

    // MARK: - Greyline

    private func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func test_subsolarPoint_juneSolsticeNoonUTC() {
        let sun = StatsGreyline.subsolarPoint(at: utc(2027, 6, 21, 12))
        XCTAssertEqual(sun.latitude, 23.44, accuracy: 0.5)
        XCTAssertEqual(sun.longitude, 0, accuracy: 2)
    }

    func test_subsolarPoint_decemberMidnightUTC() {
        let sun = StatsGreyline.subsolarPoint(at: utc(2027, 12, 21, 0))
        XCTAssertEqual(sun.latitude, -23.44, accuracy: 0.5)
        XCTAssertEqual(abs(sun.longitude), 180, accuracy: 2)
    }

    func test_isNight_dependsOnTheHour() {
        let noon = utc(2027, 3, 21, 12)
        XCTAssertFalse(StatsGreyline.isNight(latitude: 40.4, longitude: -3.7, at: noon), "Madrid at noon UTC")
        XCTAssertTrue(StatsGreyline.isNight(latitude: -33.9, longitude: 151.2, at: noon), "Sydney at 22:00 local")
    }

    func test_nightPolygon_closesOverTheDarkPole() {
        let june = StatsGreyline.nightPolygon(at: utc(2027, 6, 21, 12))
        XCTAssertEqual(june.first?.longitude, -180)
        XCTAssertEqual(june.suffix(2).map(\.latitude), [-85, -85], "Southern winter: the south pole is dark")
        XCTAssertTrue(june.allSatisfy { (-85...85).contains($0.latitude) })

        let december = StatsGreyline.nightPolygon(at: utc(2027, 12, 21, 12))
        XCTAssertEqual(december.suffix(2).map(\.latitude), [85, 85])
    }

    // Regression: one ring spanning -180...180 wrapped round the world and
    // drew a dark wedge across Asia.
    func test_nightStrips_areNarrowerThanHalfTheWorldAndCoverIt() {
        let strips = StatsGreyline.nightStrips(at: utc(2027, 12, 9, 10))
        XCTAssertEqual(strips.count, 12)
        XCTAssertEqual(strips.first?.first?.longitude, -180)
        XCTAssertEqual(strips.last?.suffix(2).first?.longitude, 180)
        for (index, strip) in strips.enumerated() {
            let longitudes = strip.map(\.longitude)
            XCTAssertLessThan(longitudes.max()! - longitudes.min()!, 180, "Strip \(index) would wrap")
            XCTAssertEqual(strip.suffix(2).map(\.latitude), [85, 85], "December: the north pole is dark")
            if index > 0 {
                XCTAssertEqual(strip.first?.longitude, strips[index - 1].suffix(2).first?.longitude, "Strips touch")
            }
        }
    }

    func test_terminator_isNinetyDegreesFromTheSun() {
        let sun = StatsGreyline.subsolarPoint(at: utc(2027, 6, 21, 12))
        // On the sun's meridian the terminator sits 90° from the subsolar point.
        let latitude = StatsGreyline.terminatorLatitude(longitude: sun.longitude, subsolar: sun)
        XCTAssertEqual(latitude, sun.latitude - 90, accuracy: 0.5)
    }

    // MARK: - Overlays (regression: the map crashed when opening On Air)

    func test_overlays_arePlainMapKitShapesTaggedByTitle() {
        let squares = StatsOnAirEngine.compute([
            bucket(band: "20m", [station("K1ABC", grid: "FN42", km: 5_600)]),
            bucket(band: "40m", [station("JA1XX", grid: "PM95", km: 10_700)]),
        ]).squares
        let overlays = StatsOnAirMapView.overlays(
            squares: squares, home: (40.4, -3.7), layers: Set(StatsOnAirMapLayer.allCases),
            date: Date(timeIntervalSince1970: 1_799_971_200)
        )
        let titles = overlays.compactMap { ($0 as? MKShape)?.title }
        XCTAssertEqual(overlays.count, 12 + 4, "Twelve night strips, two paths, two squares")
        XCTAssertEqual(titles.prefix(12).allSatisfy { $0 == StatsOnAirMapView.OverlayKind.night }, true)
        XCTAssertEqual(titles.filter { $0.hasPrefix("path:") }.sorted(), ["path:20m", "path:40m"])
        XCTAssertEqual(titles.filter { $0.hasPrefix("square:") }.sorted(), ["square:FN42", "square:PM95"])
        // MapKit's initializers return the base classes: the map must not rely on subclasses.
        XCTAssertTrue(overlays.contains { type(of: $0) == MKGeodesicPolyline.self })
    }

    func test_nightAndDataOverlays_areSeparate() {
        let squares = StatsOnAirEngine.compute([bucket(band: "20m", [station("K1ABC", grid: "FN42")])]).squares
        let night = StatsOnAirMapView.nightOverlays(at: Date())
        XCTAssertEqual(night.count, 12)
        XCTAssertTrue(night.allSatisfy(StatsOnAirMapView.isNight))
        let data = StatsOnAirMapView.dataOverlays(squares: squares, home: nil, layers: Set(StatsOnAirMapLayer.allCases))
        XCTAssertFalse(data.contains(where: StatsOnAirMapView.isNight), "The minute tick only touches the night layer")
    }

    func test_nightShade_isStrongerInDarkMode() {
        var light: CGFloat = 0, dark: CGFloat = 0, white: CGFloat = 0
        StatsOnAirMapColors.night.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)).getWhite(&white, alpha: &light)
        StatsOnAirMapColors.night.resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark)).getWhite(&white, alpha: &dark)
        XCTAssertGreaterThan(dark, light)
    }

    func test_overlays_withoutHomeHaveNoPaths() {
        let squares = StatsOnAirEngine.compute([bucket(band: "20m", [station("K1ABC", grid: "FN42")])]).squares
        let overlays = StatsOnAirMapView.overlays(squares: squares, home: nil, layers: [.grids, .paths], date: Date())
        XCTAssertEqual(overlays.compactMap { ($0 as? MKShape)?.title }, ["square:FN42"])
    }

    // MARK: - Analytics

    func test_mapInteractions_reuseTheStatisticsEvents() {
        let logger = MockAnalyticsLogger()
        let suite = "OnAirMapTests"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let analytics = UsageAnalytics(logger: logger, isOptedIn: { true },
                                       defaults: UserDefaults(suiteName: suite)!, now: Date.init)

        StatisticsAnalytics.record(.valueSelected("on_air_map"), analytics: analytics)
        StatisticsAnalytics.record(.mapLayerToggled("on_air_greyline"), analytics: analytics)

        let actions = logger.events(named: "feature_action")
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.feature) }, ["statistics", "statistics"])
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.action) }, ["selected", "configured"])
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.source) }, ["on_air_map", "map_on_air_greyline"])
    }

    // MARK: - Square size on screen

    func test_gridCell_keepsItsRealSize_whileSmallOnScreen() {
        let cell = MKMapRect(x: 1_000, y: 2_000, width: 400, height: 200)
        // 400 map points at 0.01 points each: 4 points on screen.
        let drawn = StatsGridCellRenderer.drawnRect(cell: cell, zoomScale: 0.01)
        XCTAssertEqual(drawn.origin.x, cell.origin.x, accuracy: 0.001)
        XCTAssertEqual(drawn.origin.y, cell.origin.y, accuracy: 0.001)
        XCTAssertEqual(drawn.size.width, cell.size.width, accuracy: 0.001)
        XCTAssertEqual(drawn.size.height, cell.size.height, accuracy: 0.001)
    }

    func test_gridCell_stopsGrowing_whenZoomedIn_andStaysCentered() {
        let cell = MKMapRect(x: 1_000, y: 2_000, width: 400, height: 200)
        // 400 map points at 1 point each: 400 points, capped at 20.
        let drawn = StatsGridCellRenderer.drawnRect(cell: cell, zoomScale: 1, maxSide: 20)
        XCTAssertEqual(drawn.size.width, 20, accuracy: 0.001)
        XCTAssertEqual(drawn.size.height, 10, accuracy: 0.001)
        XCTAssertEqual(drawn.midX, cell.midX, accuracy: 0.001)
        XCTAssertEqual(drawn.midY, cell.midY, accuracy: 0.001)
    }

    func test_gridCell_withNoSize_isDrawnAsIs() {
        let cell = MKMapRect(x: 5, y: 5, width: 0, height: 0)
        let drawn = StatsGridCellRenderer.drawnRect(cell: cell, zoomScale: 1)
        XCTAssertEqual(drawn.origin.x, 5)
        XCTAssertEqual(drawn.size.width, 0)
    }
}
#endif
