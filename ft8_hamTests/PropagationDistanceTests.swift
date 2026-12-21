//
//  PropagationDistanceTests.swift
//  ft8_hamTests
//
//  Both sides in Propagation: who heard us (sent) and who we heard
//  (received, from our own reception reports), the distance stats and the per-band reach, the
//  receiver query and the direction filter's analytics.
//

import XCTest
import CoreLocation
@testable import ft8_ham

private let now = Date(timeIntervalSince1970: 1_800_000_000)
private let home = "IN80"

/// A station that heard us.
private func heardMe(
    _ receiver: String,
    locator: String? = "JO62",
    frequency: Int64 = 14_074_500,
    age: TimeInterval = 60,
    dxcc: String? = nil
) -> ReceptionReport {
    ReceptionReport(
        receiverCallsign: receiver, receiverLocator: locator, senderCallsign: "EA4IQL",
        frequencyHz: frequency, snr: -10, mode: "FT8", flowStart: now.addingTimeInterval(-age),
        receiverDXCC: dxcc
    )
}

/// A station we heard and reported.
private func heardByMe(
    _ sender: String,
    locator: String? = "JO62",
    frequency: Int64 = 14_074_500,
    age: TimeInterval = 60,
    dxcc: String? = nil
) -> ReceptionReport {
    ReceptionReport(
        receiverCallsign: "EA4IQL", receiverLocator: home, senderCallsign: sender,
        frequencyHz: frequency, snr: -15, mode: "FT8", flowStart: now.addingTimeInterval(-age),
        receiverDXCC: "Spain", senderLocator: locator, senderDXCC: dxcc
    )
}

// MARK: - Parser and query

final class PropagationReceivedQueryTests: XCTestCase {

    func test_parser_readsTheSenderGridAndDXCC() throws {
        let reports = try ReceptionReportXMLParser.parse(Data("""
        <?xml version="1.0"?>
        <receptionReports>
          <receptionReport receiverCallsign="EA4IQL" receiverLocator="IN80" senderCallsign="ja1abc" \
        senderLocator="pm95vq" senderDXCC="Japan" frequency="14074900" flowStartSeconds="1799999700" mode="FT8" sNR="-18"/>
          <receptionReport receiverCallsign="EA4IQL" receiverLocator="IN80" senderCallsign="NOGRID" \
        senderLocator="ZZ" frequency="14074900" flowStartSeconds="1799999701" mode="FT8"/>
        </receptionReports>
        """.utf8))
        XCTAssertEqual(reports.count, 2)
        XCTAssertEqual(reports[0].senderCallsign, "JA1ABC")
        XCTAssertEqual(reports[0].senderLocator, "PM95VQ")
        XCTAssertEqual(reports[0].senderDXCC, "Japan")
        XCTAssertNil(reports[1].senderLocator, "an invalid grid is dropped, the report kept")
        XCTAssertNil(reports[1].senderDXCC)
    }

    func test_cachedReportsWithoutSenderFields_stillDecode() throws {
        // Caches written before the sender fields existed.
        let json = """
        {"receiverCallsign":"DL1ABC","receiverLocator":"JO62","senderCallsign":"EA4IQL","frequencyHz":14074500,\
        "snr":-10,"mode":"FT8","flowStart":0}
        """
        let report = try JSONDecoder().decode(ReceptionReport.self, from: Data(json.utf8))
        XCTAssertNil(report.senderLocator)
        XCTAssertNil(report.senderDXCC)
    }

    func test_url_asksForTheRightSide() throws {
        let sent = try XCTUnwrap(PSKReporterRetrieveClient.makeURL(callsign: "ea4iql", direction: .heardMe, window: .twentyFourHours))
        let heard = try XCTUnwrap(PSKReporterRetrieveClient.makeURL(callsign: "ea4iql", direction: .heardByMe, window: .twentyFourHours))
        let items = { (url: URL) in URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? [] }
        XCTAssertTrue(items(sent).contains(URLQueryItem(name: "senderCallsign", value: "EA4IQL")))
        XCTAssertTrue(items(heard).contains(URLQueryItem(name: "receiverCallsign", value: "EA4IQL")))
        XCTAssertFalse(items(heard).contains { $0.name == "senderCallsign" })
        XCTAssertTrue(items(heard).contains(URLQueryItem(name: "flowStartSeconds", value: "-86400")))
        // The old entry point is unchanged.
        XCTAssertEqual(PSKReporterRetrieveClient.makeURL(senderCallsign: "EA4IQL", window: .oneHour),
                       PSKReporterRetrieveClient.makeURL(callsign: "EA4IQL", direction: .heardMe, window: .oneHour))
    }

    func test_remoteFields_followTheDirection() {
        let up = heardMe("DL1ABC", locator: "JO62", dxcc: "Germany")
        XCTAssertEqual(up.remoteCallsign(.heardMe), "DL1ABC")
        XCTAssertEqual(up.remoteLocator(.heardMe), "JO62")
        XCTAssertEqual(up.remoteDXCC(.heardMe), "Germany")

        let down = heardByMe("JA1ABC", locator: "PM95", dxcc: "Japan")
        XCTAssertEqual(down.remoteCallsign(.heardByMe), "JA1ABC")
        XCTAssertEqual(down.remoteLocator(.heardByMe), "PM95")
        XCTAssertEqual(down.remoteDXCC(.heardByMe), "Japan")
    }

    func test_directionRawValues_areStable() {
        XCTAssertEqual(PropagationDirection.heardMe.rawValue, "heard_me")
        XCTAssertEqual(PropagationDirection.heardByMe.rawValue, "heard_by_me")
        XCTAssertEqual(PropagationDirectionFilter.allCases.map(\.rawValue), ["sent", "received", "both"])
        XCTAssertTrue(PropagationDirectionFilter.both.includes(.heardMe))
        XCTAssertTrue(PropagationDirectionFilter.both.includes(.heardByMe))
        XCTAssertFalse(PropagationDirectionFilter.heardMe.includes(.heardByMe))
        XCTAssertFalse(PropagationDirectionFilter.heardByMe.includes(.heardMe))
    }
}

// MARK: - Store

@MainActor
final class HeardByMeStoreTests: XCTestCase {

    private var defaults: UserDefaults!
    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "HeardByMeStoreTests")!
        defaults.removePersistentDomain(forName: "HeardByMeStoreTests")
        logger = MockAnalyticsLogger()
        analytics = UsageAnalytics(logger: logger, isOptedIn: { true }, defaults: defaults, now: { Date() })
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "HeardByMeStoreTests")
        super.tearDown()
    }

    private func store(_ fetcher: MockReceptionReportFetcher, direction: PropagationDirection) -> HeardMeStore {
        HeardMeStore(direction: direction, fetcher: fetcher, defaults: defaults, analytics: analytics)
    }

    func test_heardByMe_queriesAsReceiverAndGroupsBySender() async {
        let recent = ReceptionReport(
            receiverCallsign: "EA4IQL", receiverLocator: home, senderCallsign: "JA1ABC",
            frequencyHz: 14_074_500, snr: -15, mode: "FT8", flowStart: Date().addingTimeInterval(-60),
            senderLocator: "PM95"
        )
        let fetcher = MockReceptionReportFetcher(result: .success([]))
        fetcher.receiverResult = .success([recent])
        let store = store(fetcher, direction: .heardByMe)

        await store.refresh(callsign: "ea4iql", myLocator: home)

        XCTAssertTrue(fetcher.calls.isEmpty, "never asks who heard us")
        XCTAssertEqual(fetcher.receiverCalls.map(\.callsign), ["EA4IQL"])
        XCTAssertEqual(fetcher.receiverCalls.first?.window, .twentyFourHours)
        XCTAssertEqual(store.reports.count, 1)
        XCTAssertEqual(store.reportsCallsign, "EA4IQL")
        store.window = .twentyFourHours
        XCTAssertEqual(store.stations.map(\.callsign), ["JA1ABC"])
        XCTAssertEqual(store.stations.first?.locator, "PM95")
    }

    func test_eachSide_hasItsOwnRateLimit() async {
        let fetcher = MockReceptionReportFetcher(result: .success([]))
        let heardMe = store(fetcher, direction: .heardMe)
        let heardByMe = store(fetcher, direction: .heardByMe)

        await heardMe.refresh(callsign: "EA4IQL", myLocator: home)
        XCTAssertFalse(heardMe.canFetch)
        XCTAssertTrue(heardByMe.canFetch, "the other side was not queried")
        XCTAssertNotNil(defaults.object(forKey: HeardMeStore.lastFetchKey))
        XCTAssertNil(defaults.object(forKey: HeardMeStore.heardByMeLastFetchKey))

        await heardByMe.refresh(callsign: "EA4IQL", myLocator: home)
        XCTAssertNotNil(defaults.object(forKey: HeardMeStore.heardByMeLastFetchKey))
        XCTAssertEqual(fetcher.calls.count, 1)
        XCTAssertEqual(fetcher.receiverCalls.count, 1)
    }

    func test_heardByMe_refreshesOnASteadyInterval() async {
        let fetcher = MockReceptionReportFetcher(result: .success([]))
        let store = store(fetcher, direction: .heardByMe)
        await store.refresh(callsign: "EA4IQL", myLocator: home)
        let fetched = store.lastFetch ?? Date()

        // Transmitting does not shorten it, unlike the heard-me side.
        let soon = fetched.addingTimeInterval(HeardMeStore.activeRefreshInterval + 1)
        XCTAssertFalse(store.isRefreshDue(callsign: "EA4IQL", lastTransmission: soon, now: soon))
        let later = fetched.addingTimeInterval(HeardMeStore.heardByMeRefreshInterval + 1)
        XCTAssertTrue(store.isRefreshDue(callsign: "EA4IQL", lastTransmission: nil, now: later))
    }

    func test_heardByMeFailure_isReportedAsADashboardServiceError() async {
        let fetcher = MockReceptionReportFetcher(result: .failure(PSKReporterRetrieveError.http(500)))
        let store = store(fetcher, direction: .heardByMe)
        await store.refresh(callsign: "EA4IQL", myLocator: home)

        let errors = logger.events(named: "service_error")
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors.first?.string("feature"), "propagation")
        XCTAssertEqual(errors.first?.string("action"), HeardMeStore.fetchAction)
        XCTAssertNotNil(store.lastError)
    }

    func test_cacheFiles_differPerSide() {
        XCTAssertEqual(HeardMeStore.cacheURL(for: .heardMe)?.lastPathComponent, "heardme.json")
        XCTAssertEqual(HeardMeStore.cacheURL(for: .heardByMe)?.lastPathComponent, "heardbyme.json")
        XCTAssertEqual(HeardMeStore.defaultCacheURL, HeardMeStore.cacheURL(for: .heardMe))
    }
}

// MARK: - Distance stats

final class PropagationDistanceStatsTests: XCTestCase {

    func test_group_heardByMe_usesTheSenderSide() throws {
        let stations = Propagation.group(
            [heardByMe("JA1ABC", locator: "PM95", dxcc: "Japan"), heardByMe("JA1ABC", locator: "PM95", age: 600)],
            myLocator: home,
            direction: .heardByMe
        )
        let station = try XCTUnwrap(stations.first)
        XCTAssertEqual(stations.count, 1)
        XCTAssertEqual(station.callsign, "JA1ABC")
        XCTAssertEqual(station.locator, "PM95")
        XCTAssertEqual(station.dxcc, "Japan")
        XCTAssertEqual(station.reportCount, 2)
        XCTAssertEqual(station.direction, .heardByMe)
        XCTAssertEqual(station.id, "heard_by_me|JA1ABC")
        XCTAssertGreaterThan(try XCTUnwrap(station.distanceKm), 10_000)
    }

    func test_sameCallsignOnBothSides_isTwoStations() {
        let up = Propagation.group([heardMe("DL1ABC")], myLocator: home, direction: .heardMe)
        let down = Propagation.group([heardByMe("DL1ABC")], myLocator: home, direction: .heardByMe)
        XCTAssertNotEqual(up.first?.id, down.first?.id)
    }

    func test_stats_farthestEachWay() throws {
        let stats = Propagation.distanceStats(
            heardMe: [heardMe("DL1ABC", locator: "JO62"), heardMe("K1ABC", locator: "FN31")],
            heardByMe: [heardByMe("F1ABC", locator: "JN18"), heardByMe("JA1ABC", locator: "PM95")],
            myLocator: home
        )
        XCTAssertEqual(stats.reached?.callsign, "K1ABC")
        XCTAssertEqual(stats.heard?.callsign, "JA1ABC")
        XCTAssertEqual(stats.reached?.direction, .heardMe)
        XCTAssertEqual(stats.heard?.direction, .heardByMe)
        XCTAssertFalse(stats.isEmpty)

        // K1ABC (~5,800 km) is DX, DL1ABC (~1,900 km) is not.
        XCTAssertEqual(stats.reachedDX, 1)
        XCTAssertEqual(stats.heardDX, 1)

        let reachedMedian = try XCTUnwrap(stats.medianReachedKm)
        let near = try XCTUnwrap(Propagation.group([heardMe("DL1ABC")], myLocator: home).first?.distanceKm)
        let far = try XCTUnwrap(Propagation.group([heardMe("K1ABC", locator: "FN31")], myLocator: home).first?.distanceKm)
        XCTAssertEqual(reachedMedian, (near + far) / 2, accuracy: 0.001)
    }

    func test_stats_countCountriesPerSide() {
        let stats = Propagation.distanceStats(
            heardMe: [heardMe("DL1ABC", dxcc: "Germany"), heardMe("DL2ABC", dxcc: "Germany"), heardMe("G4ABC", locator: "IO91", dxcc: "England")],
            heardByMe: [heardByMe("JA1ABC", locator: "PM95", dxcc: "Japan"), heardByMe("NODXCC")],
            myLocator: home
        )
        XCTAssertEqual(stats.reachedCountries, 2)
        XCTAssertEqual(stats.heardCountries, 1)
    }

    func test_stats_gridlessStationsHaveNoDistance() {
        let stats = Propagation.distanceStats(
            heardMe: [heardMe("NOGRID", locator: nil)],
            heardByMe: [],
            myLocator: home
        )
        XCTAssertNil(stats.reached)
        XCTAssertNil(stats.medianReachedKm)
        XCTAssertEqual(stats.reachedDX, 0)
        XCTAssertEqual(stats.bands.map(\.band), [.band20m], "it still counts on its band")
        XCTAssertEqual(stats.bands.first?.heardMeCount, 1)
        XCTAssertNil(stats.bands.first?.reached)
    }

    func test_stats_empty() {
        let stats = Propagation.distanceStats(heardMe: [], heardByMe: [], myLocator: home)
        XCTAssertTrue(stats.isEmpty)
        XCTAssertNil(stats.medianHeardKm)
        XCTAssertTrue(stats.bands.isEmpty)
    }

    func test_stats_withoutOwnGrid_haveNoDistances() {
        let stats = Propagation.distanceStats(
            heardMe: [heardMe("DL1ABC")], heardByMe: [heardByMe("JA1ABC", locator: "PM95")], myLocator: ""
        )
        XCTAssertNil(stats.reached)
        XCTAssertNil(stats.heard)
        XCTAssertEqual(stats.bands.count, 1)
    }

    func test_bandReach_isPerBandInBandPlanOrder() throws {
        let stats = Propagation.distanceStats(
            heardMe: [
                heardMe("K1ABC", locator: "FN31", frequency: 14_074_500),
                heardMe("DL1ABC", locator: "JO62", frequency: 14_074_500),
                // K1ABC also heard us on 40m, but only close stations did there.
                heardMe("F1ABC", locator: "JN18", frequency: 7_074_500),
            ],
            heardByMe: [
                heardByMe("JA1ABC", locator: "PM95", frequency: 28_074_500),
                heardByMe("DL1ABC", locator: "JO62", frequency: 7_074_500),
            ],
            myLocator: home
        )
        XCTAssertEqual(stats.bands.map(\.band), [.band40m, .band20m, .band10m])

        let forty = try XCTUnwrap(stats.bands.first { $0.band == .band40m })
        XCTAssertEqual(forty.reached?.callsign, "F1ABC")
        XCTAssertEqual(forty.heard?.callsign, "DL1ABC")
        XCTAssertEqual(forty.heardMeCount, 1)
        XCTAssertEqual(forty.heardByMeCount, 1)

        let twenty = try XCTUnwrap(stats.bands.first { $0.band == .band20m })
        XCTAssertEqual(twenty.reached?.callsign, "K1ABC")
        XCTAssertNil(twenty.heard)
        XCTAssertEqual(twenty.heardMeCount, 2)
        XCTAssertEqual(twenty.heardByMeCount, 0)

        let ten = try XCTUnwrap(stats.bands.first { $0.band == .band10m })
        XCTAssertNil(ten.reached)
        XCTAssertEqual(ten.heard?.callsign, "JA1ABC")
    }

    func test_visible_appliesWindowAndFilter() {
        let reports = [
            heardByMe("RECENT", age: 60),
            heardByMe("OLD", age: HeardMeWindow.oneHour.seconds + 60),
            heardByMe("FORTY", frequency: 7_074_500),
        ]
        let visible = Propagation.visible(
            reports, window: .oneHour, filter: PropagationFilter(band: .band20m), now: now
        )
        XCTAssertEqual(visible.map(\.senderCallsign), ["RECENT"])
    }

    func test_farthest_tiesGoToTheCallsign() {
        let a = PropagationStation(callsign: "B1B", locator: nil, latitude: nil, longitude: nil, bestSNR: nil,
                                        latestSNR: nil, lastHeard: now, distanceKm: 1_000, reportCount: 1,
                                        band: nil, mode: "FT8", frequencyHz: nil, dxcc: nil)
        let b = PropagationStation(callsign: "A1A", locator: nil, latitude: nil, longitude: nil, bestSNR: nil,
                                        latestSNR: nil, lastHeard: now, distanceKm: 1_000, reportCount: 1,
                                        band: nil, mode: "FT8", frequencyHz: nil, dxcc: nil)
        XCTAssertEqual(Propagation.farthest([a, b])?.callsign, "A1A")
        XCTAssertEqual(Propagation.farthest([b, a])?.callsign, "A1A")
    }

    func test_median() {
        XCTAssertNil(Propagation.median([]))
        XCTAssertEqual(Propagation.median([5]), 5)
        XCTAssertEqual(Propagation.median([9, 1, 5]), 5)
        XCTAssertEqual(Propagation.median([4, 1, 3, 2]), 2.5)
    }

    func test_everyBand_hasAColor() {
        // A distinct color for each HF band, so the map legend can tell them apart.
        let hf: [FT8Message.Band] = [.band160m, .band80m, .band60m, .band40m, .band30m, .band20m,
                                     .band17m, .band15m, .band12m, .band10m, .band6m]
        XCTAssertEqual(Set(hf.map { PropagationFormat.color(for: $0).description }).count, hf.count)
    }
}

// MARK: - Filters

final class PropagationFilterTests: XCTestCase {

    func test_severalBands_matchAnyOfThem() {
        let filter = PropagationFilter(bands: [.band20m, .band40m])
        XCTAssertTrue(filter.matches(heardMe("A", frequency: 14_074_500)))
        XCTAssertTrue(filter.matches(heardMe("B", frequency: 7_074_500)))
        XCTAssertFalse(filter.matches(heardMe("C", frequency: 21_074_500)))
        XCTAssertTrue(filter.isActive)
    }

    func test_reportWithoutBand_failsABandFilterOnly() {
        let noFrequency = ReceptionReport(
            receiverCallsign: "A", receiverLocator: "JO62", senderCallsign: "EA4IQL",
            frequencyHz: nil, snr: nil, mode: "FT8", flowStart: now
        )
        XCTAssertTrue(PropagationFilter.all.matches(noFrequency))
        XCTAssertFalse(PropagationFilter(bands: [.band20m]).matches(noFrequency))
        XCTAssertTrue(PropagationFilter(modes: ["ft8"]).matches(noFrequency), "modes are compared upper-cased")
    }

    func test_severalModes() {
        let filter = PropagationFilter(modes: ["FT8", "FT4"])
        XCTAssertTrue(filter.matches(heardMe("A")))
        let wspr = ReceptionReport(
            receiverCallsign: "A", receiverLocator: "JO62", senderCallsign: "EA4IQL",
            frequencyHz: 14_097_100, snr: -20, mode: "WSPR", flowStart: now
        )
        XCTAssertFalse(filter.matches(wspr))
    }

    func test_storage_roundTripsInBandPlanOrder() {
        let filter = PropagationFilter(bands: [.band10m, .band40m, .band20m], modes: ["FT4", "FT8"])
        XCTAssertEqual(filter.bandsStorage, "40m,20m,10m")
        XCTAssertEqual(filter.modesStorage, "FT4,FT8")
        XCTAssertEqual(PropagationFilter(bandsStorage: filter.bandsStorage, modesStorage: filter.modesStorage), filter)
    }

    func test_storage_emptyMeansAllAndUnknownValuesAreDropped() {
        XCTAssertEqual(PropagationFilter(bandsStorage: "", modesStorage: ""), .all)
        XCTAssertFalse(PropagationFilter.all.isActive)
        let filter = PropagationFilter(bandsStorage: "20m,99m,,", modesStorage: "FT8,,")
        XCTAssertEqual(filter.bands, [.band20m])
        XCTAssertEqual(filter.modes, ["FT8"])
        // "CB/11m" has a slash, not a comma, so it survives storage.
        XCTAssertEqual(PropagationFilter(bandsStorage: PropagationFilter(bands: [.band11m]).bandsStorage, modesStorage: "").bands, [.band11m])
    }

    func test_bandOptions_usualBandsPlusPresentAndSelected() {
        let options = Propagation.bandOptions(present: [.band2m], selected: [.band70cm])
        XCTAssertEqual(options.first, .band160m)
        XCTAssertTrue(options.contains(.band20m))
        XCTAssertTrue(options.contains(.band2m))
        XCTAssertTrue(options.contains(.band70cm))
        XCTAssertFalse(options.contains(.band11m))
        XCTAssertFalse(options.contains(.custom))
        XCTAssertEqual(options, FT8Message.Band.allCases.filter(options.contains), "band-plan order")
    }

    func test_modeOptions_alwaysOfferFT8AndFT4() {
        XCTAssertEqual(Propagation.modeOptions(present: [], selected: []), ["FT4", "FT8"])
        XCTAssertEqual(Propagation.modeOptions(present: ["WSPR"], selected: ["JT65"]), ["FT4", "FT8", "JT65", "WSPR"])
    }

    func test_summary_namesWindowDirectionBandsAndModes() {
        let all = PropagationFormat.summary(window: .twentyFourHours, direction: .both, filter: .all)
        XCTAssertEqual(all.components(separatedBy: " · ").count, 3)
        let some = PropagationFormat.summary(
            window: .oneHour, direction: .heardMe,
            filter: PropagationFilter(bands: [.band20m, .band40m], modes: ["FT8"])
        )
        XCTAssertTrue(some.hasSuffix("40m, 20m · FT8"), some)
    }
}

// MARK: - Analytics

@MainActor
final class PropagationDirectionAnalyticsTests: XCTestCase {

    func test_directionFilter_sendsFilteredWithSource() {
        let defaults = UserDefaults(suiteName: "PropagationDirectionAnalyticsTests")!
        defaults.removePersistentDomain(forName: "PropagationDirectionAnalyticsTests")
        defer { defaults.removePersistentDomain(forName: "PropagationDirectionAnalyticsTests") }
        let logger = MockAnalyticsLogger()
        let tracker = PropagationAnalytics(
            analytics: UsageAnalytics(logger: logger, isOptedIn: { true }, defaults: defaults, now: { Date() })
        )

        PropagationDirectionFilter.allCases.forEach(tracker.filteredDirection)

        let sent = logger.events(named: "feature_action").filter { $0.string("feature") == "propagation" }
        XCTAssertEqual(sent.map { $0.string("action") }, ["filtered", "filtered", "filtered"])
        XCTAssertEqual(sent.map { $0.string("source") }, ["direction_sent", "direction_received", "direction_both"])
        for source in sent.compactMap({ $0.string("source") }) {
            XCTAssertNotNil(source.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression), source)
        }
    }

    func test_filtersSheetAndReset_sendFeatureAction() {
        let defaults = UserDefaults(suiteName: "PropagationFiltersAnalyticsTests")!
        defaults.removePersistentDomain(forName: "PropagationFiltersAnalyticsTests")
        defer { defaults.removePersistentDomain(forName: "PropagationFiltersAnalyticsTests") }
        let logger = MockAnalyticsLogger()
        let tracker = PropagationAnalytics(
            analytics: UsageAnalytics(logger: logger, isOptedIn: { true }, defaults: defaults, now: { Date() })
        )

        tracker.openedFilters()
        tracker.filtered(by: "band")
        tracker.filtered(by: "reset")

        let sent = logger.events(named: "feature_action").filter { $0.string("feature") == "propagation" }
        XCTAssertEqual(sent.map { $0.string("action") }, ["opened", "filtered", "filtered"])
        XCTAssertEqual(sent.map { $0.string("source") }, ["filters", "band", "reset"])
    }
}
