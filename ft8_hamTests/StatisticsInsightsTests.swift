//
//  StatisticsInsightsTests.swift
//  ft8_hamTests
//
//  Best times to work, recent records, new countries, the summary card and
//  the share events of the Statistics dashboard.
//

import XCTest
@testable import ft8_ham

#if canImport(FTHamPremium)
import FTHamPremium

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}()

/// Fixed "now" so the tests do not depend on the clock: 2026-11-23 12:00 UTC.
private let now = utc.date(from: DateComponents(year: 2026, month: 11, day: 23, hour: 12))!

private func at(daysAgo: Int, hour: Int) -> Date {
    let day = utc.date(byAdding: .day, value: -daysAgo, to: utc.startOfDay(for: now))!
    return utc.date(byAdding: .hour, value: hour, to: day)!
}

private func qso(
    _ call: String = "K1AAA",
    band: String = "20m",
    grid: String = "FN31",
    daysAgo: Int = 100,
    hour: Int = 12,
    country: String? = nil
) -> StatisticsQSO {
    StatisticsQSO(
        id: UUID(), callsign: call, grid: grid, date: at(daysAgo: daysAgo, hour: hour),
        frequencyHz: nil, mode: "FT8", band: band, rstSent: "", rstRcvd: "",
        stationCallsign: nil, cqModifier: nil, mySigInfo: nil, country: country, flag: nil
    )
}

// MARK: - Best times

final class StatsBestTimesTests: XCTestCase {

    func test_findsTheBusiestFourHourWindow() {
        // 20m to North America: most QSOs 14...17 UTC.
        let hours = [14, 15, 15, 16, 17, 17, 3, 8]
        let entries = hours.map { qso(hour: $0) }
        let best = StatisticsEngine.bestTimes(entries)
        XCTAssertEqual(best.count, 1)
        XCTAssertEqual(best.first?.band, "20m")
        XCTAssertEqual(best.first?.continent, "NA")
        XCTAssertEqual(best.first?.startHour, 14)
        XCTAssertEqual(best.first?.endHour, 18)
        XCTAssertEqual(best.first?.count, 6)
        XCTAssertEqual(best.first?.total, 8)
        XCTAssertEqual(best.first?.share ?? 0, 0.75, accuracy: 0.001)
    }

    func test_windowCanWrapPastMidnight() {
        let entries = [22, 23, 23, 0, 1, 12].map { qso(grid: "PM95", hour: $0) }   // Japan, Asia
        let best = StatisticsEngine.bestTimes(entries)
        XCTAssertEqual(best.first?.continent, "AS")
        XCTAssertEqual(best.first?.startHour, 22)
        XCTAssertEqual(best.first?.endHour, 2)
        XCTAssertEqual(best.first?.count, 5)
    }

    func test_tooFewQSOs_areLeftOut() {
        let entries = (0..<4).map { qso(hour: 10 + $0) }
        XCTAssertTrue(StatisticsEngine.bestTimes(entries).isEmpty)
    }

    func test_qsosWithoutGrid_areIgnored() {
        let entries = (0..<6).map { _ in qso(grid: "") }
        XCTAssertTrue(StatisticsEngine.bestTimes(entries).isEmpty)
    }

    func test_sortedByBandThenCount() {
        let entries = (0..<5).map { _ in qso(band: "20m", grid: "JO62") }        // EU
            + (0..<7).map { _ in qso(band: "20m", grid: "FN31") }                // NA
            + (0..<5).map { _ in qso(band: "40m", grid: "FN31") }                // NA
        let best = StatisticsEngine.bestTimes(entries)
        XCTAssertEqual(best.map(\.id), ["40m|NA", "20m|NA", "20m|EU"])
    }
}

// MARK: - Recent records

final class StatsRecentRecordsTests: XCTestCase {

    func test_newLongestQSOOnBand_isARecord() {
        let entries = [
            qso("W1A", grid: "FN31", daysAgo: 200),     // ~5,500 km from IN80
            qso("JA1A", grid: "PM95", daysAgo: 3),      // ~10,800 km, recent
        ]
        let records = StatisticsEngine.recentRecords(entries, myGrid: "IN80", now: now)
        let distance = records.first { if case .longestQSO = $0.kind { return true } else { return false } }
        XCTAssertEqual(distance?.kind, .longestQSO(band: "20m"))
        XCTAssertEqual(distance?.callsign, "JA1A")
        XCTAssertGreaterThan(distance?.value ?? 0, 10_000)
    }

    func test_oldLongestQSO_isNotRecent() {
        let entries = [
            qso("JA1A", grid: "PM95", daysAgo: 200),
            qso("W1A", grid: "FN31", daysAgo: 3),
        ]
        let records = StatisticsEngine.recentRecords(entries, myGrid: "IN80", now: now)
        XCTAssertFalse(records.contains { $0.kind == .longestQSO(band: "20m") })
    }

    func test_firstQSOOnABand_isNotARecord() {
        let records = StatisticsEngine.recentRecords([qso(daysAgo: 1)], myGrid: "IN80", now: now)
        XCTAssertTrue(records.isEmpty)
    }

    func test_noHomeGrid_noDistanceRecords() {
        let entries = [qso(grid: "FN31", daysAgo: 200), qso(grid: "PM95", daysAgo: 3)]
        let records = StatisticsEngine.recentRecords(entries, myGrid: "", now: now)
        XCTAssertFalse(records.contains { if case .longestQSO = $0.kind { return true } else { return false } })
    }

    func test_busiestDayRecentlyBeaten() {
        let entries = (0..<2).map { _ in qso(daysAgo: 100) } + (0..<4).map { _ in qso(daysAgo: 2) }
        let records = StatisticsEngine.recentRecords(entries, myGrid: "", now: now)
        let busiest = records.first { $0.kind == .busiestDay }
        XCTAssertEqual(busiest?.value, 4)
        XCTAssertEqual(busiest?.date, utc.startOfDay(for: at(daysAgo: 2, hour: 0)))
    }

    func test_busiestDayLongAgo_isNotRecent() {
        let entries = (0..<4).map { _ in qso(daysAgo: 100) } + [qso(daysAgo: 2)]
        let records = StatisticsEngine.recentRecords(entries, myGrid: "", now: now)
        XCTAssertFalse(records.contains { $0.kind == .busiestDay })
    }

    func test_newestFirst() {
        let entries = [
            qso("W1A", grid: "FN31", daysAgo: 200), qso("JA1A", grid: "PM95", daysAgo: 10),
        ] + (0..<3).map { _ in qso(grid: "", daysAgo: 1) }
        let records = StatisticsEngine.recentRecords(entries, myGrid: "IN80", now: now)
        XCTAssertEqual(records.map(\.date), records.map(\.date).sorted(by: >))
        XCTAssertEqual(records.first?.kind, .busiestDay)
    }
}

// MARK: - New countries and summary card

final class StatsRecapTests: XCTestCase {

    func test_newCountries_countsFirstEverQSOsInsideTheFilter() {
        let oldJapan = qso(daysAgo: 400, country: "Japan")
        let newJapan = qso(daysAgo: 5, country: "Japan")
        let newBrazil = qso(daysAgo: 5, country: "Brazil")
        let all = [oldJapan, newJapan, newBrazil]
        XCTAssertEqual(StatisticsEngine.newCountries(filtered: [newJapan, newBrazil], all: all), 1)
        XCTAssertEqual(StatisticsEngine.newCountries(filtered: all, all: all), 2)
        XCTAssertEqual(StatisticsEngine.newCountries(filtered: [], all: all), 0)
    }

    func test_recap_usesSummaryAndInsights() {
        let entries = [
            qso("JA1A", band: "20m", grid: "PM95", daysAgo: 5, country: "Japan"),
            qso("W1A", band: "20m", grid: "FN31", daysAgo: 5, country: "United States"),
            qso("DL1A", band: "40m", grid: "JO62", daysAgo: 4, country: "Germany"),
        ]
        let summary = StatisticsEngine.compute(entries: entries, period: .allTime, myGrid: "IN80")
        let insights = StatisticsEngine.insights(filtered: entries, all: entries, myGrid: "IN80", now: now)
        let recap = StatisticsEngine.recap(summary: summary, insights: insights, periodLabel: "All Time")
        XCTAssertEqual(recap.totalQSOs, 3)
        XCTAssertEqual(recap.countries, 3)
        XCTAssertEqual(recap.newCountries, 3)
        XCTAssertEqual(recap.favoriteBand, "20m")
        XCTAssertEqual(recap.favoriteMode, "FT8")
        XCTAssertEqual(recap.longestQSO?.callsign, "JA1A")
        XCTAssertEqual(recap.periodLabel, "All Time")

        let allTime = StatisticsEngine.recap(summary: summary, insights: insights, periodLabel: "All Time", includeNewCountries: false)
        XCTAssertEqual(allTime.newCountries, 0)
    }

    @MainActor
    func test_periodLabel_addsBandModeAndStation() async {
        let entries = [qso(band: "20m"), qso(band: "40m")]
        let vm = StatisticsDashboardViewModel(entries: entries, filter: StatsFilter())
        vm.toggleBand("20m")
        vm.toggleMode("FT8")
        vm.setStationCallsign("EA4XX")
        await vm.waitForCompute()
        XCTAssertEqual(vm.recapPeriodLabel, "\(FTHamPremium.StatsPeriod.allTime.label) · 20m · FT8 · EA4XX")
        XCTAssertNotNil(vm.recap)
    }
}

// MARK: - Stable order for ties

/// Equal counts used to come out in dictionary order, so bars and list rows
/// swapped places between computations. Ties are now ordered by name.
final class StatsTieOrderTests: XCTestCase {

    func test_equalCounts_areOrderedByName_everyTime() {
        let entries = [
            qso("W1A", band: "40m", grid: "FN31", country: "United States"),
            qso("JA1A", band: "15m", grid: "PM95", country: "Japan"),
            qso("DL1A", band: "10m", grid: "JO62", country: "Germany"),
            qso("PY1A", band: "17m", grid: "GG66", country: "Brazil"),
            qso("VK2A", band: "12m", grid: "QF56", country: "Australia"),
        ]
        for _ in 0..<20 {
            let summary = StatisticsEngine.compute(entries: entries.shuffled(), period: .allTime)
            XCTAssertEqual(summary.qsosByBand.map(\.key), ["10m", "12m", "15m", "17m", "40m"])
            XCTAssertEqual(summary.qsosByCountry.map(\.country), ["Australia", "Brazil", "Germany", "Japan", "United States"])
            XCTAssertEqual(summary.topCallsigns.map(\.callsign), ["DL1A", "JA1A", "PY1A", "VK2A", "W1A"])
            XCTAssertEqual(summary.qsosByContinent.map(\.continent), ["AS", "EU", "NA", "OC", "SA"])
        }
    }

    func test_higherCounts_stillComeFirst() {
        let entries = [qso(band: "40m"), qso(band: "10m"), qso(band: "10m")]
        let summary = StatisticsEngine.compute(entries: entries, period: .allTime)
        XCTAssertEqual(summary.qsosByBand.map(\.key), ["10m", "40m"])
    }
}

// MARK: - Share analytics

@MainActor
final class StatisticsShareAnalyticsTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!
    private let suiteName = "StatisticsShareAnalyticsTests"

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

    func test_shareEvents_areSentAsShared() {
        StatisticsAnalytics.record(.summaryShared, analytics: analytics)
        StatisticsAnalytics.record(.chartShared("best_times"), analytics: analytics)
        let actions = logger.events(named: UsageAnalyticsEvent.Name.featureAction)
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.action) }, ["shared", "shared"])
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.source) }, ["summary", "chart_best_times"])
        XCTAssertTrue(actions.allSatisfy { $0.string(AnalyticsParam.feature) == "statistics" })
    }
}
#endif
