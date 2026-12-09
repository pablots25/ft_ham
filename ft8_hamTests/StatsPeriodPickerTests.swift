//
//  StatsPeriodPickerTests.swift
//  ft8_hamTests
//
//  Statistics time periods: the hour periods, the order of the picker,
//  24 hours by default, the quick ranges and exact On Air data per hour.
//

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

    func test_dashboard_opensOnTheLast24Hours() {
        let vm = StatisticsDashboardViewModel(entries: [])
        XCTAssertEqual(vm.filter.period, .last24Hours)
        XCTAssertFalse(vm.isRangeActive)
    }

    func test_last24Hours_keepsOnlyRecentQSOs() async {
        func qso(_ call: String, hoursAgo: Double) -> StatisticsQSO {
            StatisticsQSO(id: UUID(), callsign: call, grid: "", date: Date().addingTimeInterval(-hoursAgo * 3_600),
                          frequencyHz: nil, mode: "FT8", band: "20m", rstSent: "", rstRcvd: "",
                          stationCallsign: nil, cqModifier: nil, mySigInfo: nil, country: nil, flag: nil)
        }
        let vm = StatisticsDashboardViewModel(entries: [qso("A", hoursAgo: 2), qso("B", hoursAgo: 30)])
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
