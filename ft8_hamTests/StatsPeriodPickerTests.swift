//
//  StatsPeriodPickerTests.swift
//  ft8_hamTests
//
//  Statistics time periods: the hour periods, the order of the picker,
//  24 hours by default, the quick ranges and exact On Air data per hour.
//

import MapKit
import XCTest
@testable import ft8_ham
#if canImport(FTHamPremium)
@testable import FTHamPremium

@MainActor
final class StatsPeriodPickerTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func test_hourPeriods_startThatManyHoursAgo() {
        XCTAssertEqual(StatsPeriod.lastHour.startDate(now: now), now.addingTimeInterval(-3_600))
        XCTAssertEqual(StatsPeriod.last6Hours.startDate(now: now), now.addingTimeInterval(-6 * 3_600))
        XCTAssertEqual(StatsPeriod.last12Hours.startDate(now: now), now.addingTimeInterval(-12 * 3_600))
        XCTAssertEqual(StatsPeriod.last24Hours.startDate(now: now), now.addingTimeInterval(-24 * 3_600))
        XCTAssertNil(StatsPeriod.last24Hours.endDate())
        XCTAssertNil(StatsPeriod.thisMonth.hours)
    }

    func test_picker_goesFromShortestToLongest_withoutSevenAndThirtyDays() {
        XCTAssertEqual(StatisticsDashboardViewModel.presetPeriods,
                       [.lastHour, .last6Hours, .last12Hours, .last24Hours, .thisMonth, .thisYear, .allTime])
        XCTAssertEqual(StatisticsDashboardViewModel.quickRanges, [.last7Days, .last30Days])
        XCTAssertTrue(Set(StatisticsDashboardViewModel.presetPeriods.map(\.id)).isDisjoint(with: ["last7Days", "last30Days"]))
    }

    func test_periodIDs_areStableForAnalytics() {
        XCTAssertEqual(StatisticsDashboardViewModel.presetPeriods.map(\.id),
                       ["lastHour", "last6Hours", "last12Hours", "last24Hours", "thisMonth", "thisYear", "allTime"])
    }

    // QSOs open on the whole log (24 hours often left them empty), On Air
    // on the last day.
    func test_qsos_openOnAllTime() {
        let vm = StatisticsDashboardViewModel(entries: [])
        XCTAssertEqual(vm.filter.period, .allTime)
        XCTAssertFalse(vm.isRangeActive)
    }

    func test_onAir_opensOnTheLast24Hours() {
        let vm = StatisticsDashboardViewModel(entries: [], onAir: StatsOnAirSource(loadBuckets: { [self.bucket(decodes: 1)] }))
        XCTAssertEqual(vm.section, .onAir)
        XCTAssertEqual(vm.filter.period, .last24Hours)
    }

    func test_last24Hours_keepsOnlyRecentQSOs() async {
        func qso(_ call: String, hoursAgo: Double) -> StatisticsQSO {
            StatisticsQSO(id: UUID(), callsign: call, grid: "", date: Date().addingTimeInterval(-hoursAgo * 3_600),
                          frequencyHz: nil, mode: "FT8", band: "20m", rstSent: "", rstRcvd: "",
                          stationCallsign: nil, cqModifier: nil, mySigInfo: nil, country: nil, flag: nil)
        }
        let vm = StatisticsDashboardViewModel(entries: [qso("A", hoursAgo: 2), qso("B", hoursAgo: 30)])
        vm.setPeriod(.last24Hours)
        await vm.waitForCompute()
        XCTAssertEqual(vm.filteredEntries.map(\.callsign), ["A"])

        vm.setPeriod(.lastHour)
        await vm.waitForCompute()
        XCTAssertTrue(vm.filteredEntries.isEmpty)
    }

    func test_quickRange_closesTheSheetAndMarksTheRangeActive() async {
        let vm = StatisticsDashboardViewModel(entries: [])
        vm.editCustomRange()
        XCTAssertTrue(vm.showCustomDatePicker)
        vm.selectQuickRange(.last7Days)
        XCTAssertFalse(vm.showCustomDatePicker)
        XCTAssertEqual(vm.filter.period, .last7Days)
        XCTAssertTrue(vm.isRangeActive)
    }

    func test_editCustomRange_startsFromTheCurrentRange() {
        let vm = StatisticsDashboardViewModel(entries: [])
        let start = now.addingTimeInterval(-10 * 86_400)
        vm.setPeriod(.custom(start, now))
        vm.editCustomRange()
        XCTAssertEqual(vm.customStartDate, start)
        XCTAssertEqual(vm.customEndDate, now)
    }

    func test_onAir_hourPeriodsUseTheExactRecentHistory() async {
        let today = Date()
        func bucket(decodes: Int) -> StatsOnAirBucket {
            StatsOnAirBucket(day: today, band: "20m", mode: "FT8", rxSlots: 1, slotSeconds: 15,
                             decodes: decodes, transmissions: 0, cqCalls: 0, callsToMe: 0,
                             decodesByHour: [], slotsByHour: [], stations: [])
        }
        var asked: [Date] = []
        let source = StatsOnAirSource(
            loadBuckets: { [bucket(decodes: 100)] },
            loadRecent: { since in
                asked.append(since)
                return [bucket(decodes: 7)]
            }
        )
        let vm = StatisticsDashboardViewModel(entries: [], onAir: source)
        await vm.waitForRecentOnAir()
        await vm.waitForCompute()
        XCTAssertEqual(vm.onAir.decodes, 7, "24 hours, not the whole day")
        XCTAssertEqual(asked.count, 1)
        XCTAssertEqual(asked[0].timeIntervalSinceNow, -24 * 3_600, accuracy: 60)

        vm.setPeriod(.thisMonth)
        await vm.waitForCompute()
        XCTAssertEqual(vm.onAir.decodes, 100, "Longer periods use the daily totals")
        XCTAssertEqual(asked.count, 1)
    }

    func test_bandAndModeMenus_showWithASingleValue() {
        let qso = StatisticsQSO(id: UUID(), callsign: "A", grid: "", date: Date(), frequencyHz: nil,
                                mode: "FT8", band: "20m", rstSent: "", rstRcvd: "", stationCallsign: nil,
                                cqModifier: nil, mySigInfo: nil, country: nil, flag: nil)
        let vm = StatisticsDashboardViewModel(entries: [qso])
        XCTAssertTrue(vm.showsBandFilter)
        XCTAssertTrue(vm.showsModeFilter, "Only FT8 in the log still shows the Mode menu")

        let empty = StatisticsDashboardViewModel(entries: [])
        XCTAssertFalse(empty.showsBandFilter)
        XCTAssertFalse(empty.showsModeFilter)
    }

    // MARK: - QSOs and On Air apart

    func test_sections_splitQSOTabsFromOnAir() {
        let source = StatsOnAirSource(loadBuckets: { [] })
        let vm = StatisticsDashboardViewModel(entries: [], onAir: source)
        XCTAssertTrue(vm.showsSectionPicker)
        XCTAssertEqual(vm.qsoTabs, [.overview, .map, .bandsAndTime, .dx], "On Air is not a QSO tab")

        vm.selectedTab = .dx
        XCTAssertEqual(vm.section, .qsos)
        vm.selection = .band("20m")
        vm.selectSection(.onAir)
        XCTAssertEqual(vm.selectedTab, .onAir)
        XCTAssertEqual(vm.section, .onAir)
        XCTAssertNil(vm.selection)

        vm.selectSection(.qsos)
        XCTAssertEqual(vm.selectedTab, .dx, "Back to the last QSO tab")
    }

    func test_sectionPicker_hiddenWithoutHistory() {
        let vm = StatisticsDashboardViewModel(entries: [])
        XCTAssertFalse(vm.showsSectionPicker)
        XCTAssertEqual(vm.section, .qsos)
    }

    func test_sectionRawValues_matchTheTabAnalytics() {
        XCTAssertEqual(StatsSection.onAir.rawValue, StatsTab.onAir.rawValue)
    }

    // MARK: - Period per section

    private func bucket(decodes: Int, band: String = "20m") -> StatsOnAirBucket {
        StatsOnAirBucket(day: Date(), band: band, mode: "FT8", rxSlots: 1, slotSeconds: 15,
                         decodes: decodes, transmissions: 0, cqCalls: 0, callsToMe: 0,
                         decodesByHour: [], slotsByHour: [], stations: [])
    }

    private func isolatedStore(_ name: String = #function) -> (StatsPeriodStore, UserDefaults) {
        let suite = "StatsPeriodPickerTests.\(name)"
        UserDefaults().removePersistentDomain(forName: suite)
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let defaults = UserDefaults(suiteName: suite)!
        return (StatsPeriodStore(defaults: defaults), defaults)
    }

    func test_eachSectionKeepsItsOwnPeriod() {
        let vm = StatisticsDashboardViewModel(entries: [], onAir: StatsOnAirSource(loadBuckets: { [] }))
        XCTAssertEqual(vm.section, .qsos, "Without history the dashboard opens on QSOs")
        vm.setPeriod(.thisYear)

        vm.selectSection(.onAir)
        XCTAssertEqual(vm.filter.period, .last24Hours, "On Air's own default")
        vm.setPeriod(.lastHour)

        vm.selectSection(.qsos)
        XCTAssertEqual(vm.filter.period, .thisYear)
        vm.selectSection(.onAir)
        XCTAssertEqual(vm.filter.period, .lastHour)
    }

    func test_periodStore_remembersEachSectionAcrossLaunches() {
        let (store, _) = isolatedStore()
        let first = StatisticsDashboardViewModel(entries: [], onAir: StatsOnAirSource(loadBuckets: { [] }), periodStore: store)
        first.setPeriod(.last30Days)
        first.selectSection(.onAir)
        first.setPeriod(.last6Hours)

        let second = StatisticsDashboardViewModel(entries: [], onAir: StatsOnAirSource(loadBuckets: { [] }), periodStore: store)
        XCTAssertEqual(second.filter.period, .last30Days)
        second.selectSection(.onAir)
        XCTAssertEqual(second.filter.period, .last6Hours)
    }

    func test_periodStore_roundTripsEveryPeriod() {
        let (store, defaults) = isolatedStore()
        let custom = FTHamPremium.StatsPeriod.custom(now.addingTimeInterval(-86_400 * 3), now)
        for period in StatisticsDashboardViewModel.presetPeriods + StatisticsDashboardViewModel.quickRanges + [custom] {
            store.save(period, for: .qsos)
            XCTAssertEqual(store.period(for: .qsos), period)
        }
        defaults.set("garbage", forKey: "stats.period.qsos")
        XCTAssertNil(store.period(for: .qsos), "Unknown values fall back to the default")
    }

    func test_withoutAStore_nothingIsWritten() {
        let key = "stats.period.qsos"
        let before = UserDefaults.standard.object(forKey: key) as? String
        let vm = StatisticsDashboardViewModel(entries: [])
        vm.setPeriod(.last12Hours)
        XCTAssertEqual(UserDefaults.standard.object(forKey: key) as? String, before, "Tests must not leak into the app's defaults")
    }

    // MARK: - Live On Air

    func test_refreshOnAir_picksUpNewHistory() async {
        var buckets = [bucket(decodes: 3)]
        let vm = StatisticsDashboardViewModel(entries: [], onAir: StatsOnAirSource(loadBuckets: { buckets }))
        vm.setPeriod(.thisMonth)
        await vm.waitForCompute()
        XCTAssertEqual(vm.onAir.decodes, 3)

        buckets = [bucket(decodes: 3), bucket(decodes: 4, band: "40m")]
        vm.refreshOnAir()
        await vm.waitForOnAirCompute()
        XCTAssertEqual(vm.onAir.decodes, 7)
        XCTAssertEqual(vm.options.bands, ["40m", "20m"], "A new band appears in the filter")
    }

    func test_refreshOnAir_keepsTheSelectionAndSkipsUnchangedHistory() async {
        let vm = StatisticsDashboardViewModel(entries: [], onAir: StatsOnAirSource(loadBuckets: { [self.bucket(decodes: 3)] }))
        vm.setPeriod(.thisMonth)
        await vm.waitForCompute()
        vm.selection = .band("20m")
        vm.refreshOnAir()
        await vm.waitForOnAirCompute()
        XCTAssertEqual(vm.selection, .band("20m"))
        XCTAssertEqual(vm.onAir.decodes, 3)
    }

    func test_refreshInterval_isOneFT8Cycle() {
        XCTAssertEqual(StatisticsDashboardView.onAirRefreshNanoseconds, 15_000_000_000)
    }

    // MARK: - Sharing On Air

    func test_onAirPeriodLabel_leavesOutTheStation() {
        let qso = StatisticsQSO(id: UUID(), callsign: "A", grid: "", date: Date(), frequencyHz: nil,
                                mode: "FT8", band: "20m", rstSent: "", rstRcvd: "", stationCallsign: "EA4XX",
                                cqModifier: nil, mySigInfo: nil, country: nil, flag: nil)
        let vm = StatisticsDashboardViewModel(entries: [qso, qso], filter: StatsFilter())
        vm.toggleBand("20m")
        vm.setStationCallsign("EA4XX")
        XCTAssertTrue(vm.recapPeriodLabel.contains("EA4XX"))
        XCTAssertFalse(vm.onAirPeriodLabel.contains("EA4XX"))
        XCTAssertTrue(vm.onAirPeriodLabel.contains("20m"))
    }

    private func square(_ locator: String) -> StatsOnAirSummary.SquareRow {
        StatsOnAirSummary.SquareRow(locator: locator, decodesByBand: ["20m": 1], stations: 1,
                                    bestSNR: 0, distanceKm: nil, topCallsigns: [])
    }

    func test_shareSnapshotRect_framesTheSquaresAndHome() throws {
        XCTAssertNil(StatsOnAirSnapshot.mapRect(squares: [], home: (40.4, -3.7)))
        let rect = try XCTUnwrap(StatsOnAirSnapshot.mapRect(squares: [square("FN42")], home: (40.4, -3.7)))
        XCTAssertTrue(rect.contains(MKMapPoint(CLLocationCoordinate2D(latitude: 42.5, longitude: -71))))
        XCTAssertTrue(rect.contains(MKMapPoint(CLLocationCoordinate2D(latitude: 40.4, longitude: -3.7))))
        XCTAssertLessThan(rect.width, MKMapRect.world.width / 2)
    }

    /// Stations from Alaska to New Zealand used to recenter the card's map
    /// on the Pacific and cut Europe off.
    func test_shareSnapshotRect_worldwide_keepsEverySquareInsideTheWorld() throws {
        let locators = ["BP51", "RF70", "FN42", "PM95", "IP03", "GF05"]
        let rect = try XCTUnwrap(StatsOnAirSnapshot.mapRect(squares: locators.map(square), home: (40.4, -3.7)))
        XCTAssertTrue(MKMapRect.world.contains(rect))
        for locator in locators {
            XCTAssertTrue(rect.contains(try XCTUnwrap(StatsOnAirSnapshot.squareRect(locator))), locator)
        }
    }

    func test_shareSnapshotSquare_atTheDateLine_staysNarrow() throws {
        let rect = try XCTUnwrap(StatsOnAirSnapshot.squareRect("RF90"))
        XCTAssertEqual(rect.width, MKMapRect.world.width * 2 / 360, accuracy: 1)
        XCTAssertGreaterThan(rect.minX, MKMapRect.world.width / 2)
        XCTAssertNil(StatsOnAirSnapshot.squareRect("AA00"), "The pole is off the map")
    }

    func test_dailyChart_readsItsDaysInUTC() {
        // 2027-01-15 00:00 UTC is still the 14th in the Americas.
        let day = Date(timeIntervalSince1970: 1_799_971_200)
        XCTAssertTrue(day.formatted(StatsOnAirTab.dayFormat).contains("15"))
        XCTAssertEqual(StatsOnAirTab.utcCalendar.component(.day, from: day), 15)
    }

    func test_periodSelection_reusesThePeriodEvent() {
        let logger = MockAnalyticsLogger()
        let suite = "StatsPeriodPickerTests"
        UserDefaults().removePersistentDomain(forName: suite)
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let analytics = UsageAnalytics(logger: logger, isOptedIn: { true },
                                       defaults: UserDefaults(suiteName: suite)!, now: Date.init)
        StatisticsAnalytics.record(.periodSelected("last6Hours"), analytics: analytics)
        let actions = logger.events(named: "feature_action")
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.feature), "statistics")
    }
}
#endif
