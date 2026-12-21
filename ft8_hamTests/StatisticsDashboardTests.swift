//
//  StatisticsDashboardTests.swift
//  ft8_hamTests
//
//  Filters, drill-down selection, background compute and analytics of the
//  tabbed Statistics dashboard (premium, flag `enableStatisticsV2`).
//

import XCTest
@testable import ft8_ham

#if canImport(FTHamPremium)
import FTHamPremium

// MARK: - Fixtures

private enum Fixture {
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    /// A UTC date `daysAgo` days before now at `hour`:00.
    static func date(daysAgo: Int, hour: Int) -> Date {
        let today = utc.startOfDay(for: Date())
        let day = utc.date(byAdding: .day, value: -daysAgo, to: today)!
        return utc.date(byAdding: .hour, value: hour, to: day)!
    }

    static func qso(
        _ call: String,
        band: String = "20m",
        mode: String = "FT8",
        grid: String = "FN31",
        daysAgo: Int = 1,
        hour: Int = 12,
        station: String? = "EA4XX",
        country: String? = "United States"
    ) -> StatisticsQSO {
        StatisticsQSO(
            id: UUID(), callsign: call, grid: grid, date: date(daysAgo: daysAgo, hour: hour),
            frequencyHz: nil, mode: mode, band: band, rstSent: "-10", rstRcvd: "-12",
            stationCallsign: station, cqModifier: nil, mySigInfo: nil, country: country, flag: nil
        )
    }

    /// 6 QSOs on two bands, two modes, two station calls and two continents.
    static let log: [StatisticsQSO] = [
        qso("K1AAA", band: "20m", mode: "FT8", grid: "FN31", daysAgo: 1, hour: 14),
        qso("K1BBB", band: "20m", mode: "FT4", grid: "FN42", daysAgo: 2, hour: 14),
        qso("DL1CCC", band: "40m", mode: "FT8", grid: "JO62", daysAgo: 3, hour: 20, country: "Germany"),
        qso("DL1DDD", band: "40m", mode: "FT8", grid: "JO40", daysAgo: 60, hour: 20, station: "EA4XX/P", country: "Germany"),
        qso("K1AAA", band: "40m", mode: "FT4", grid: "FN31", daysAgo: 400, hour: 3, station: "ea4xx"),
        qso("JA1EEE", band: "15m", mode: "FT8", grid: "PM95", daysAgo: 5, hour: 8, station: nil, country: "Japan"),
    ]
}

// MARK: - StatsFilter

final class StatsFilterTests: XCTestCase {

    func test_defaultFilter_keepsEverything() {
        let filtered = StatisticsEngine.filter(Fixture.log, filter: StatsFilter())
        XCTAssertEqual(filtered.count, Fixture.log.count)
        XCTAssertFalse(StatsFilter().hasRefinements)
    }

    func test_bandFilter_keepsOnlySelectedBands() {
        let filtered = StatisticsEngine.filter(Fixture.log, filter: StatsFilter(bands: ["40m"]))
        XCTAssertEqual(filtered.count, 3)
        XCTAssertTrue(filtered.allSatisfy { $0.band == "40m" })
    }

    func test_severalBands_areCombinedWithOr() {
        let filtered = StatisticsEngine.filter(Fixture.log, filter: StatsFilter(bands: ["20m", "15m"]))
        XCTAssertEqual(Set(filtered.map(\.band)), ["20m", "15m"])
        XCTAssertEqual(filtered.count, 3)
    }

    func test_bandAndMode_areCombinedWithAnd() {
        let filtered = StatisticsEngine.filter(Fixture.log, filter: StatsFilter(bands: ["40m"], modes: ["FT4"]))
        XCTAssertEqual(filtered.map(\.callsign), ["K1AAA"])
    }

    func test_stationFilter_isCaseInsensitive_andSkipsMissingStation() {
        let filtered = StatisticsEngine.filter(Fixture.log, filter: StatsFilter(stationCallsign: "EA4XX"))
        // "ea4xx" matches, "EA4XX/P" and nil do not.
        XCTAssertEqual(filtered.count, 4)
        XCTAssertFalse(filtered.contains { $0.callsign == "JA1EEE" })
        XCTAssertFalse(filtered.contains { $0.stationCallsign == "EA4XX/P" })
    }

    func test_periodAndBand_combine() {
        let filtered = StatisticsEngine.filter(
            Fixture.log, filter: StatsFilter(period: .last30Days, bands: ["40m"])
        )
        XCTAssertEqual(filtered.map(\.callsign), ["DL1CCC"])
    }

    func test_hasRefinements_ignoresPeriod() {
        XCTAssertFalse(StatsFilter(period: .last7Days).hasRefinements)
        XCTAssertTrue(StatsFilter(modes: ["FT8"]).hasRefinements)
        XCTAssertTrue(StatsFilter(stationCallsign: "EA4XX").hasRefinements)
    }

    func test_computeWithFilter_matchesPeriodOnlyCompute() {
        let viaFilter = StatisticsEngine.compute(entries: Fixture.log, filter: StatsFilter(period: .last30Days))
        let viaPeriod = StatisticsEngine.compute(entries: Fixture.log, period: .last30Days)
        XCTAssertEqual(viaFilter.totalQSOs, viaPeriod.totalQSOs)
        XCTAssertEqual(viaFilter.uniqueCallsigns, viaPeriod.uniqueCallsigns)
        XCTAssertEqual(viaFilter.qsosByBand.map(\.key), viaPeriod.qsosByBand.map(\.key))
        XCTAssertEqual(viaFilter.longestStreak, viaPeriod.longestStreak)
    }

    func test_computeWithFilter_countsOnlyFilteredQSOs() {
        let summary = StatisticsEngine.compute(entries: Fixture.log, filter: StatsFilter(modes: ["FT4"]))
        XCTAssertEqual(summary.totalQSOs, 2)
        XCTAssertEqual(summary.qsosByMode.map(\.key), ["FT4"])
    }

    func test_options_sortBandsByWavelength_andUppercaseStations() {
        let options = StatsFilterOptions.from(Fixture.log)
        XCTAssertEqual(options.bands, ["40m", "20m", "15m"])
        XCTAssertEqual(options.modes, ["FT4", "FT8"])
        XCTAssertEqual(options.stationCallsigns, ["EA4XX", "EA4XX/P"])
    }

    func test_options_putUnknownBandsLast() {
        let log = [Fixture.qso("A", band: "23cm"), Fixture.qso("B", band: "6m"), Fixture.qso("C", band: "160m")]
        XCTAssertEqual(StatsFilterOptions.from(log).bands, ["160m", "6m", "23cm"])
    }
}

// MARK: - StatsSelection

final class StatsSelectionTests: XCTestCase {

    func test_bandAndMode_match() {
        let qso = Fixture.qso("K1AAA", band: "20m", mode: "FT4")
        XCTAssertTrue(StatsSelection.band("20m").matches(qso))
        XCTAssertFalse(StatsSelection.band("40m").matches(qso))
        XCTAssertTrue(StatsSelection.mode("FT4").matches(qso))
    }

    func test_callsign_matchesCaseInsensitively() {
        XCTAssertTrue(StatsSelection.callsign("K1AAA").matches(Fixture.qso("k1aaa")))
    }

    func test_hour_usesUTC() {
        let qso = Fixture.qso("K1AAA", hour: 14)
        XCTAssertTrue(StatsSelection.hour(14).matches(qso))
        XCTAssertFalse(StatsSelection.hour(13).matches(qso))
    }

    func test_weekday_usesUTC() {
        let qso = Fixture.qso("K1AAA", daysAgo: 3, hour: 23)
        let weekday = Fixture.utc.component(.weekday, from: qso.date)
        XCTAssertTrue(StatsSelection.weekday(weekday).matches(qso))
        XCTAssertFalse(StatsSelection.weekday(weekday % 7 + 1).matches(qso))
    }

    func test_continent_comesFromGrid() {
        XCTAssertTrue(StatsSelection.continent("NA").matches(Fixture.qso("K1AAA", grid: "FN31")))
        XCTAssertTrue(StatsSelection.continent("EU").matches(Fixture.qso("DL1CCC", grid: "JO62")))
        XCTAssertFalse(StatsSelection.continent("EU").matches(Fixture.qso("X", grid: "")))
        XCTAssertNil(StatisticsEngine.continent(of: Fixture.qso("X", grid: "")))
    }

    func test_qsoIDs_areNewestFirst() {
        let ids = StatisticsEngine.qsoIDs(for: .band("40m"), in: Fixture.log)
        let expected = Fixture.log.filter { $0.band == "40m" }.sorted { $0.date > $1.date }.map(\.id)
        XCTAssertEqual(ids, expected)
    }

    func test_onlyBandAndMode_areFilterable() {
        XCTAssertTrue(StatsSelection.band("20m").isFilterable)
        XCTAssertTrue(StatsSelection.mode("FT8").isFilterable)
        XCTAssertFalse(StatsSelection.country("Japan").isFilterable)
        XCTAssertFalse(StatsSelection.hour(3).isFilterable)
    }

    func test_kind_neverCarriesTheValue() {
        XCTAssertEqual(StatsSelection.callsign("K1AAA").kind, "callsign")
        XCTAssertEqual(StatsSelection.country("Japan").kind, "country")
        XCTAssertEqual(StatsSelection.hour(14).kind, "hour")
    }
}

// MARK: - View model (background compute)

@MainActor
final class StatisticsDashboardViewModelTests: XCTestCase {

    func test_init_computesWholeLog() async {
        let vm = StatisticsDashboardViewModel(entries: Fixture.log, filter: StatsFilter())
        await vm.waitForCompute()
        XCTAssertEqual(vm.summary?.totalQSOs, Fixture.log.count)
        XCTAssertEqual(vm.filteredEntries.count, Fixture.log.count)
        XCTAssertFalse(vm.isComputing)
    }

    func test_toggleBand_recomputes_andTogglesBack() async {
        let vm = StatisticsDashboardViewModel(entries: Fixture.log, filter: StatsFilter())
        vm.toggleBand("40m")
        await vm.waitForCompute()
        XCTAssertEqual(vm.summary?.totalQSOs, 3)

        vm.toggleBand("40m")
        await vm.waitForCompute()
        XCTAssertEqual(vm.summary?.totalQSOs, Fixture.log.count)
    }

    func test_rapidChanges_endOnTheLastFilter() async {
        let vm = StatisticsDashboardViewModel(entries: Fixture.log, filter: StatsFilter())
        vm.toggleBand("40m")
        vm.toggleMode("FT4")
        vm.setPeriod(.last30Days)
        vm.toggleMode("FT4")
        await vm.waitForCompute()
        // Last state: 40m, any mode, last 30 days.
        XCTAssertEqual(vm.summary?.totalQSOs, 1)
        XCTAssertEqual(vm.filteredEntries.map(\.callsign), ["DL1CCC"])
        XCTAssertFalse(vm.isComputing)
    }

    func test_filterChange_clearsSelection() async {
        let vm = StatisticsDashboardViewModel(entries: Fixture.log, filter: StatsFilter())
        await vm.waitForCompute()
        vm.selection = .country("Japan")
        vm.toggleMode("FT8")
        XCTAssertNil(vm.selection)
    }

    func test_applySelectionAsFilter_addsBandOnce() async {
        let vm = StatisticsDashboardViewModel(entries: Fixture.log, filter: StatsFilter())
        vm.selection = .band("20m")
        vm.applySelectionAsFilter(.band("20m"))
        vm.applySelectionAsFilter(.band("20m"))
        await vm.waitForCompute()
        XCTAssertEqual(vm.filter.bands, ["20m"])
        XCTAssertNil(vm.selection)
        XCTAssertEqual(vm.summary?.totalQSOs, 2)
    }

    func test_applySelectionAsFilter_ignoresNonFilterableKinds() {
        let vm = StatisticsDashboardViewModel(entries: Fixture.log, filter: StatsFilter())
        vm.applySelectionAsFilter(.country("Japan"))
        XCTAssertFalse(vm.filter.hasRefinements)
    }

    func test_clearRefinements_keepsPeriod() async {
        let vm = StatisticsDashboardViewModel(entries: Fixture.log, filter: StatsFilter())
        vm.setPeriod(.last30Days)
        vm.toggleBand("20m")
        vm.setStationCallsign("EA4XX")
        vm.clearRefinements()
        await vm.waitForCompute()
        XCTAssertEqual(vm.filter, StatsFilter(period: .last30Days))
    }

    func test_drillDownRequest_usesFilteredLog() async {
        let vm = StatisticsDashboardViewModel(entries: Fixture.log, filter: StatsFilter())
        vm.toggleMode("FT8")
        await vm.waitForCompute()
        let request = vm.drillDownRequest(for: .callsign("K1AAA"), title: "K1AAA")
        // K1AAA has an FT8 and an FT4 QSO; only the FT8 one is in the filter.
        XCTAssertEqual(request.qsoIDs.count, 1)
        XCTAssertEqual(request.title, "K1AAA")
        XCTAssertEqual(request.selection, .callsign("K1AAA"))
    }

    func test_emptyLog() async {
        let vm = StatisticsDashboardViewModel(entries: [])
        await vm.waitForCompute()
        XCTAssertTrue(vm.logIsEmpty)
        XCTAssertEqual(vm.summary?.totalQSOs, 0)
    }
}

// MARK: - Analytics

@MainActor
final class StatisticsAnalyticsTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!
    private let suiteName = "StatisticsAnalyticsTests"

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

    private func record(_ event: StatisticsUIEvent) {
        StatisticsAnalytics.record(event, analytics: analytics)
    }

    func test_tabSelected_isSentOncePerSessionPerTab() {
        record(.tabSelected("dx"))
        record(.tabSelected("dx"))
        record(.tabSelected("overview"))
        XCTAssertEqual(actions.count, 2)
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.action) }, ["selected", "selected"])
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.source) }, ["tab_dx", "tab_overview"])
        XCTAssertTrue(actions.allSatisfy { $0.string(AnalyticsParam.feature) == "statistics" })
    }

    func test_filters_areSentAsFiltered() {
        record(.periodSelected("last30Days"))
        record(.filterApplied("band"))
        record(.filterApplied("station"))
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.action) }, ["filtered", "filtered", "filtered"])
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.source) }, ["period", "band", "station"])
    }

    func test_filtersCleared_isSentAsCleared() {
        record(.filtersCleared)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "cleared")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.source), "filters")
    }

    func test_valueSelected_sendsOnlyTheKind_oncePerSession() {
        record(.valueSelected("callsign"))
        record(.valueSelected("callsign"))
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.source), "callsign")
    }

    func test_drillDown_isSentAsUsed() {
        record(.drillDownOpened("country"))
        record(.drillDownOpened("country"))
        XCTAssertEqual(actions.count, 2)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "used")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.source), "show_qsos_country")
    }

    func test_nothingIsSent_whenOptedOut() {
        analytics = UsageAnalytics(
            logger: logger,
            isOptedIn: { false },
            defaults: UserDefaults(suiteName: suiteName)!
        )
        record(.filterApplied("band"))
        record(.tabSelected("dx"))
        XCTAssertTrue(actions.isEmpty)
    }
}
#endif

// MARK: - Drill-down list

final class StatisticsQSOListViewTests: XCTestCase {

    private func entry(_ call: String) -> LogEntry {
        LogEntry(
            callsign: call, grid: "FN31", date: Date(), frequencyHz: nil, mode: "FT8", band: "20m",
            rstSent: "-10", rstRcvd: "-12", stationCallsign: nil, cqModifier: nil, mySigInfo: nil,
            country: nil, flag: nil
        )
    }

    func test_entries_followIDOrder_andSkipDeleted() {
        let a = entry("A"), b = entry("B"), c = entry("C")
        let result = StatisticsQSOListView.entries(for: [c.id, UUID(), a.id], in: [a, b, c])
        XCTAssertEqual(result.map(\.callsign), ["C", "A"])
    }

    func test_entries_emptyWhenNothingMatches() {
        XCTAssertTrue(StatisticsQSOListView.entries(for: [UUID()], in: [entry("A")]).isEmpty)
    }
}
