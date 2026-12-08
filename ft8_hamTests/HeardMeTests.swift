//
//  HeardMeTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 11/09/26.
//

import XCTest
import CoreLocation
@testable import ft8_ham

// MARK: - Mock

final class MockReceptionReportFetcher: ReceptionReportFetching, @unchecked Sendable {
    private let lock = NSLock()
    var result: Result<[ReceptionReport], Error>
    private(set) var calls: [(callsign: String, window: HeardMeWindow)] = []

    init(result: Result<[ReceptionReport], Error>) { self.result = result }

    /// What `fetch(receiverCallsign:)` answers. Defaults to `result`.
    var receiverResult: Result<[ReceptionReport], Error>?
    private(set) var receiverCalls: [(callsign: String, window: HeardMeWindow)] = []

    func fetch(senderCallsign: String, window: HeardMeWindow) async throws -> [ReceptionReport] {
        lock.lock(); calls.append((senderCallsign, window)); lock.unlock()
        return try result.get()
    }

    func fetch(receiverCallsign: String, window: HeardMeWindow) async throws -> [ReceptionReport] {
        lock.lock(); receiverCalls.append((receiverCallsign, window)); lock.unlock()
        return try (receiverResult ?? result).get()
    }
}

private func report(_ rx: String, locator: String, snr: Int? = -10, age: TimeInterval = 60, freq: Int64 = 14_074_000) -> ReceptionReport {
    ReceptionReport(
        receiverCallsign: rx, receiverLocator: locator, senderCallsign: "EA4IQL",
        frequencyHz: freq, snr: snr, mode: "FT8", flowStart: Date().addingTimeInterval(-age)
    )
}

// MARK: - XML parser

final class ReceptionReportXMLParserTests: XCTestCase {

    private let fixture = """
    <?xml version="1.0"?>
    <receptionReports currentSeconds="1757600000">
      <activeReceiver callsign="DL1ABC" locator="JO62QM" mode="FT8"/>
      <receptionReport receiverCallsign="DL1ABC" receiverLocator="JO62qm" senderCallsign="EA4IQL" senderLocator="IN80" frequency="14074123" flowStartSeconds="1757599700" mode="FT8" sNR="-12"/>
      <receptionReport receiverCallsign="g4xyz" receiverLocator="IO91" senderCallsign="EA4IQL" frequency="14074123" flowStartSeconds="1757599800" mode="FT8"/>
      <receptionReport receiverCallsign="BAD" receiverLocator="ZZ" senderCallsign="EA4IQL" frequency="1" flowStartSeconds="1" mode="FT8" sNR="0"/>
      <receptionReport receiverCallsign="NOTIME" receiverLocator="JN58" senderCallsign="EA4IQL" mode="FT8"/>
    </receptionReports>
    """

    func test_parse_readsReportsAndSkipsMalformedOnes() throws {
        let reports = try ReceptionReportXMLParser.parse(Data(fixture.utf8))
        // BAD sent an invalid grid: kept, without one. NOTIME has no time: dropped.
        XCTAssertEqual(reports.map(\.receiverCallsign), ["DL1ABC", "G4XYZ", "BAD"])
        XCTAssertNil(reports[2].receiverLocator)

        let first = reports[0]
        XCTAssertEqual(first.receiverLocator, "JO62QM")
        XCTAssertEqual(first.senderCallsign, "EA4IQL")
        XCTAssertEqual(first.frequencyHz, 14_074_123)
        XCTAssertEqual(first.snr, -12)
        XCTAssertEqual(first.mode, "FT8")
        XCTAssertEqual(first.flowStart.timeIntervalSince1970, 1_757_599_700)

        XCTAssertNil(reports[1].snr, "missing sNR must not drop the report")
    }

    func test_parse_throwsOnBrokenXML() {
        XCTAssertThrowsError(try ReceptionReportXMLParser.parse(Data("<receptionReports><receptionReport".utf8)))
    }

    func test_makeURL_includesEtiquetteParameters() throws {
        let url = try XCTUnwrap(PSKReporterRetrieveClient.makeURL(senderCallsign: "ea4iql", window: .fifteenMinutes))
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let dict = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(url.host, "retrieve.pskreporter.info")
        XCTAssertEqual(dict["senderCallsign"], "EA4IQL")
        XCTAssertEqual(dict["flowStartSeconds"], "-900")
        XCTAssertEqual(dict["rronly"], "1")
        XCTAssertEqual(dict["appcontact"], PSKReporterRetrieveClient.appContact)
    }
}

// MARK: - Grid centre

final class MaidenheadGridCenterTests: XCTestCase {

    func test_center_of4CharLocator() throws {
        let c = try XCTUnwrap(MaidenheadGrid.center(for: "JN58"))
        XCTAssertEqual(c.latitude, 48.5, accuracy: 1e-9)
        XCTAssertEqual(c.longitude, 11.0, accuracy: 1e-9)
    }

    func test_center_of6CharLocatorIsInsideItsSquare() throws {
        let c = try XCTUnwrap(MaidenheadGrid.center(for: "IN80dj"))
        XCTAssertEqual(MaidenheadGrid.locator(latitude: c.latitude, longitude: c.longitude, precision: 6), "IN80dj")
    }

    func test_center_rejectsGarbage() {
        XCTAssertNil(MaidenheadGrid.center(for: "ZZ"))
        XCTAssertNil(MaidenheadGrid.center(for: ""))
    }
}

// MARK: - Store

@MainActor
final class HeardMeStoreTests: XCTestCase {

    private var defaults: UserDefaults!
    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "HeardMeStoreTests")!
        defaults.removePersistentDomain(forName: "HeardMeStoreTests")
        logger = MockAnalyticsLogger()
        analytics = UsageAnalytics(logger: logger, isOptedIn: { true }, defaults: defaults, now: { Date() })
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "HeardMeStoreTests")
        analytics = nil
        logger = nil
        super.tearDown()
    }

    private func store(_ fetcher: MockReceptionReportFetcher, minInterval: TimeInterval = 300) -> HeardMeStore {
        HeardMeStore(fetcher: fetcher, defaults: defaults, minInterval: minInterval, analytics: analytics)
    }

    private var serviceErrors: [MockAnalyticsLogger.Event] {
        logger.events(named: "service_error")
    }

    func test_group_aggregatesByReceiverSortedByDistance() {
        let reports = [
            report("DL1ABC", locator: "JO62", snr: -15, age: 600),
            report("DL1ABC", locator: "JO62", snr: -3, age: 60),      // best SNR, latest
            report("G4XYZ", locator: "IO91", snr: -20, age: 120),
            report("EA1AAA", locator: "IN73", snr: nil, age: 30),
        ]
        let stations = HeardMeStore.group(reports, myLocator: "IN80")

        XCTAssertEqual(stations.map(\.callsign), ["EA1AAA", "G4XYZ", "DL1ABC"], "nearest first")
        let dl = stations[2]
        XCTAssertEqual(dl.bestSNR, -3)
        XCTAssertEqual(dl.reportCount, 2)
        XCTAssertEqual(dl.lastHeard.timeIntervalSinceNow, -60, accuracy: 2)
        XCTAssertNil(stations[0].bestSNR)

        // Madrid (IN80) → Berlin (JO62) is roughly 1 850 km.
        let km = try! XCTUnwrap(dl.distanceKm)
        XCTAssertEqual(km, 1850, accuracy: 100)
    }

    func test_group_withoutMyLocator_hasNoDistanceButKeepsStations() {
        let stations = HeardMeStore.group([report("DL1ABC", locator: "JO62")], myLocator: "")
        XCTAssertEqual(stations.count, 1)
        XCTAssertNil(stations[0].distanceKm)
    }

    func test_refresh_fetchesGroupsAndArmsRateLimit() async {
        let fetcher = MockReceptionReportFetcher(result: .success([report("DL1ABC", locator: "JO62")]))
        let s = store(fetcher)

        await s.refresh(callsign: "ea4iql", myLocator: "IN80")

        XCTAssertEqual(s.stations.map(\.callsign), ["DL1ABC"])
        XCTAssertEqual(fetcher.calls.first?.callsign, "EA4IQL")
        XCTAssertNil(s.lastError)
        XCTAssertFalse(s.canFetch)
        XCTAssertEqual(s.secondsUntilNextFetch, 300, accuracy: 2)
        XCTAssertNotNil(defaults.object(forKey: HeardMeStore.lastFetchKey))
    }

    func test_refresh_insideRateLimit_isRefused() async {
        let fetcher = MockReceptionReportFetcher(result: .success([]))
        let s = store(fetcher)
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(fetcher.calls.count, 1)
        XCTAssertNotNil(s.lastError)
        s.refreshIfAllowed(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(fetcher.calls.count, 1)
    }

    func test_rateLimit_survivesRelaunch() async {
        let fetcher = MockReceptionReportFetcher(result: .success([]))
        await store(fetcher).refresh(callsign: "EA4IQL", myLocator: "IN80")
        let relaunched = store(fetcher)
        XCTAssertFalse(relaunched.canFetch)
    }

    func test_refresh_emptyCallsign_doesNotQuery() async {
        let fetcher = MockReceptionReportFetcher(result: .success([]))
        let s = store(fetcher)
        await s.refresh(callsign: "  ", myLocator: "IN80")
        XCTAssertTrue(fetcher.calls.isEmpty)
        XCTAssertNotNil(s.lastError)
        XCTAssertTrue(s.canFetch)
    }

    func test_rateLimited_doublesBackoffUpToCap() async {
        let fetcher = MockReceptionReportFetcher(result: .failure(PSKReporterRetrieveError.rateLimited))
        let s = store(fetcher, minInterval: 1)
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(s.secondsUntilNextFetch, 2, accuracy: 0.5)
        XCTAssertNotNil(s.lastError)
    }

    func test_window_filtersClientSideWithoutRefetch() async {
        let fetcher = MockReceptionReportFetcher(result: .success([
            report("OLD", locator: "JO62", age: 3600),
            report("NEW", locator: "IO91", age: 60),
        ]))
        let s = store(fetcher)
        s.window = .twentyFourHours
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(Set(s.stations.map(\.callsign)), ["OLD", "NEW"])

        s.window = .fifteenMinutes
        XCTAssertEqual(s.stations.map(\.callsign), ["NEW"])
        XCTAssertEqual(fetcher.calls.count, 1)
        XCTAssertEqual(defaults.integer(forKey: HeardMeStore.windowKey), HeardMeWindow.fifteenMinutes.rawValue)
    }

    // MARK: - Window always fetched at 24 h

    func test_refresh_alwaysAsksForTheWidestWindow() async {
        let fetcher = MockReceptionReportFetcher(result: .success([]))
        let s = store(fetcher)
        s.window = .fifteenMinutes
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(fetcher.calls.map(\.window), [.twentyFourHours])
    }

    func test_widenWindowAfterNarrowFetch_showsOlderStationsWithoutRefetch() async {
        let fetcher = MockReceptionReportFetcher(result: .success([
            report("OLD", locator: "JO62", age: 3600),
            report("NEW", locator: "IO91", age: 60),
        ]))
        let s = store(fetcher)
        s.window = .fifteenMinutes
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(s.stations.map(\.callsign), ["NEW"])

        s.window = .twentyFourHours
        XCTAssertEqual(Set(s.stations.map(\.callsign)), ["OLD", "NEW"])
        XCTAssertEqual(fetcher.calls.count, 1, "widening must not need another query")
    }

    // MARK: - Adjustable window

    func test_windows_areOrderedAndWithin24Hours() {
        let seconds = HeardMeWindow.allCases.map(\.rawValue)
        XCTAssertEqual(seconds, seconds.sorted(), "menu order is shortest first")
        XCTAssertEqual(HeardMeWindow.allCases.last, HeardMeStore.fetchWindow, "the fetch covers every window")
        XCTAssertEqual(seconds, [900, 1_800, 3_600, 10_800, 21_600, 43_200, 86_400])
    }

    func test_storedWindowsFromOlderVersions_stillLoad() {
        XCTAssertEqual(HeardMeWindow(rawValue: 900), .fifteenMinutes)
        XCTAssertEqual(HeardMeWindow(rawValue: 86_400), .twentyFourHours)
    }

    func test_unknownStoredWindow_fallsBackTo15Minutes() {
        defaults.set(1234, forKey: HeardMeStore.windowKey)
        XCTAssertEqual(store(MockReceptionReportFetcher(result: .success([]))).window, .fifteenMinutes)
    }

    func test_eachWindow_filtersByItsOwnCutoff() async {
        let fetcher = MockReceptionReportFetcher(result: .success([
            report("M20", locator: "JO62", age: 20 * 60),
            report("H2", locator: "IO91", age: 2 * 3600),
            report("H10", locator: "JN58", age: 10 * 3600),
            report("H20", locator: "IN73", age: 20 * 3600),
        ]))
        let s = store(fetcher)
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")

        let expected: [HeardMeWindow: Set<String>] = [
            .fifteenMinutes: [],
            .thirtyMinutes: ["M20"],
            .oneHour: ["M20"],
            .threeHours: ["M20", "H2"],
            .sixHours: ["M20", "H2"],
            .twelveHours: ["M20", "H2", "H10"],
            .twentyFourHours: ["M20", "H2", "H10", "H20"],
        ]
        for window in HeardMeWindow.allCases {
            s.window = window
            XCTAssertEqual(Set(s.stations.map(\.callsign)), expected[window], "\(window)")
        }
        XCTAssertEqual(fetcher.calls.count, 1)
    }

    func test_window_persists() {
        let s = store(MockReceptionReportFetcher(result: .success([])))
        s.window = .sixHours
        XCTAssertEqual(store(MockReceptionReportFetcher(result: .success([]))).window, .sixHours)
    }

    func test_changingWindow_sendsSelectedAction() {
        let s = store(MockReceptionReportFetcher(result: .success([])))
        s.window = .threeHours

        let actions = logger.events(named: "feature_action")
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions.first?.string("feature"), AnalyticsFeature.heardMe.rawValue)
        XCTAssertEqual(actions.first?.string("action"), FeatureAction.selected.rawValue)
        XCTAssertEqual(actions.first?.string("source"), "3h")
    }

    func test_pickingTheSameWindow_sendsNothing() {
        let s = store(MockReceptionReportFetcher(result: .success([])))
        s.window = .fifteenMinutes
        XCTAssertTrue(logger.events(named: "feature_action").isEmpty)
    }

    func test_analyticsSources_areUniqueAndShort() {
        let sources = HeardMeWindow.allCases.map(\.analyticsSource)
        XCTAssertEqual(Set(sources).count, sources.count)
        XCTAssertTrue(sources.allSatisfy { $0.count <= 3 })
    }

    // MARK: - Error messages

    func test_httpError_showsFriendlyMessageNotRawError() async {
        let fetcher = MockReceptionReportFetcher(result: .failure(PSKReporterRetrieveError.http(500)))
        let s = store(fetcher)
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(s.lastError, String(localized: "Could not reach PSK Reporter, try again later"))
        XCTAssertFalse(s.lastError?.contains("http") ?? true)
    }

    func test_offline_showsNoInternetMessage() async {
        let fetcher = MockReceptionReportFetcher(result: .failure(URLError(.notConnectedToInternet)))
        let s = store(fetcher)
        await s.refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(s.lastError, String(localized: "No internet connection"))
    }

    func test_message_mapsEveryErrorToCopy() {
        XCTAssertEqual(HeardMeStore.message(for: PSKReporterRetrieveError.rateLimited),
                       String(localized: "PSK Reporter is busy, trying again later"))
        XCTAssertEqual(HeardMeStore.message(for: PSKReporterRetrieveError.noCallsign),
                       String(localized: "Set your callsign to see who hears you"))
        let generic = String(localized: "Could not reach PSK Reporter, try again later")
        XCTAssertEqual(HeardMeStore.message(for: PSKReporterRetrieveError.parse), generic)
        XCTAssertEqual(HeardMeStore.message(for: URLError(.timedOut)), generic)
        XCTAssertEqual(HeardMeStore.message(for: NSError(domain: "x", code: 1)), generic)
        XCTAssertEqual(HeardMeStore.message(for: URLError(.networkConnectionLost)),
                       String(localized: "No internet connection"))
    }

    // MARK: - Service error telemetry

    func test_failedFetch_sendsServiceError() async {
        let fetcher = MockReceptionReportFetcher(result: .failure(PSKReporterRetrieveError.http(502)))
        await store(fetcher).refresh(callsign: "EA4IQL", myLocator: "IN80")

        XCTAssertEqual(serviceErrors.count, 1)
        let event = serviceErrors.first
        XCTAssertEqual(event?.string("feature"), AnalyticsFeature.heardMe.rawValue)
        XCTAssertEqual(event?.string("action"), HeardMeStore.fetchAction)
        XCTAssertEqual(event?.string("error_code"), UsageErrorCode.server)
    }

    func test_rateLimitedFetch_sendsRateLimitedCode() async {
        let fetcher = MockReceptionReportFetcher(result: .failure(PSKReporterRetrieveError.rateLimited))
        await store(fetcher).refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(serviceErrors.first?.string("error_code"), UsageErrorCode.rateLimited)
    }

    func test_networkFailure_sendsNetworkCode() async {
        let fetcher = MockReceptionReportFetcher(result: .failure(URLError(.timedOut)))
        await store(fetcher).refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertEqual(serviceErrors.first?.string("error_code"), UsageErrorCode.network)
    }

    func test_successfulFetch_sendsNoServiceError() async {
        let fetcher = MockReceptionReportFetcher(result: .success([report("DL1ABC", locator: "JO62")]))
        await store(fetcher).refresh(callsign: "EA4IQL", myLocator: "IN80")
        XCTAssertTrue(serviceErrors.isEmpty)
    }

    func test_emptyCallsign_sendsNoServiceError() async {
        let fetcher = MockReceptionReportFetcher(result: .success([]))
        await store(fetcher).refresh(callsign: " ", myLocator: "IN80")
        XCTAssertTrue(serviceErrors.isEmpty)
    }

    func test_errorCodes_forRetrieveErrors() {
        XCTAssertEqual(UsageErrorCode.code(for: PSKReporterRetrieveError.noCallsign as Error), UsageErrorCode.notConfigured)
        XCTAssertEqual(UsageErrorCode.code(for: PSKReporterRetrieveError.http(404) as Error), UsageErrorCode.server)
        XCTAssertEqual(UsageErrorCode.code(for: PSKReporterRetrieveError.rateLimited as Error), UsageErrorCode.rateLimited)
        XCTAssertEqual(UsageErrorCode.code(for: PSKReporterRetrieveError.parse as Error), UsageErrorCode.invalidResponse)
    }

    func test_format_isMinutesAndSeconds() {
        XCTAssertEqual(HeardMeStore.format(0), "0:00")
        XCTAssertEqual(HeardMeStore.format(299.2), "5:00")
        XCTAssertEqual(HeardMeStore.format(61), "1:01")
    }
}
