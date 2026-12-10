//
//  OperatingHistoryTests.swift
//  ft8_hamTests
//
//  The operating history behind the Statistics "On Air" tab: aggregation
//  into daily summaries, the files, 30-day detail pruning, delete, the
//  flag and the analytics it sends.
//

import XCTest
@testable import ft8_ham
#if canImport(FTHamPremium)
@testable import FTHamPremium
#endif

@MainActor
final class OperatingHistoryTests: XCTestCase {

    private var directory: URL!
    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!
    private var enabled = true
    private var clock = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15 08:00 UTC
    private let suiteName = "OperatingHistoryTests"

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OperatingHistoryTests-\(UUID().uuidString)", isDirectory: true)
        logger = MockAnalyticsLogger()
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = UsageAnalytics(
            logger: logger,
            isOptedIn: { true },
            defaults: UserDefaults(suiteName: suiteName)!,
            now: { [unowned self] in self.clock }
        )
        enabled = true
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = nil
        logger = nil
        super.tearDown()
    }

    private func makeHistory() -> OperatingHistory {
        OperatingHistory(
            store: OperatingHistoryFileStore(directory: directory),
            isEnabled: { [unowned self] in self.enabled },
            analytics: { [unowned self] in self.analytics },
            now: { [unowned self] in self.clock }
        )
    }

    private func message(_ text: String, snr: Double = -10, offset: Double = 1200, isTX: Bool = false) -> FT8Message {
        FT8Message(text: text, mode: .ft8, isRealtime: true, timestamp: clock,
                   measuredSNR: snr, frequency: offset, isTX: isTX, band: .band20m)
    }

    private func bucket(_ history: OperatingHistory, band: String = "20m", mode: String = "FT8") -> OperatingBucket? {
        history.aggregator.days[OperatingHistoryAggregator.dayKey(for: clock)]?
            .buckets[OperatingBucket.key(band: band, mode: mode)]
    }

    // MARK: - Aggregation

    func test_recordSlot_countsSlotDecodesAndStations() async {
        let history = makeHistory()
        await history.waitUntilLoaded()
        history.recordSlot(
            [message("CQ K1ABC FN42", snr: -5), message("CQ JA1XYZ PM95", snr: -18), message("EA4XX K1ABC -12", snr: -3)],
            band: "20m", mode: "FT8", myGrid: "IN80"
        )

        let bucket = bucket(history)
        XCTAssertEqual(bucket?.rxSlots, 1)
        XCTAssertEqual(bucket?.decodes, 3)
        XCTAssertEqual(bucket?.slotsByHour[8], 1)
        XCTAssertEqual(bucket?.decodesByHour[8], 3)
        XCTAssertEqual(bucket?.stations.count, 2, "K1ABC twice counts as one station")
        XCTAssertEqual(bucket?.stations["K1ABC"]?.decodes, 2)
        XCTAssertEqual(bucket?.stations["K1ABC"]?.bestSNR, -3)
        XCTAssertEqual(bucket?.stations["K1ABC"]?.grid, "FN42")
        XCTAssertNotNil(bucket?.stations["JA1XYZ"]?.distanceKm)
        XCTAssertGreaterThan(bucket?.stations["JA1XYZ"]?.distanceKm ?? 0, 9_000)
    }

    func test_recordSlot_messageWithoutSignalData_isCountedWithoutCrashing() async {
        let history = makeHistory()
        await history.waitUntilLoaded()
        history.recordSlot(
            [message("CQ K1ABC FN42", snr: .nan, offset: .nan), message("CQ JA1XYZ PM95", snr: .infinity, offset: -.infinity)],
            band: "20m", mode: "FT8", myGrid: "IN80"
        )
        XCTAssertEqual(bucket(history)?.decodes, 2)
        XCTAssertEqual(bucket(history)?.stations.count, 2)
    }

    func test_recordTransmission_withoutFrequency_isCountedWithoutCrashing() async {
        let history = makeHistory()
        await history.waitUntilLoaded()
        history.recordTransmission(message("CQ EA4XX IN80", offset: .nan, isTX: true), band: "20m", mode: "FT8", isFreeText: false)
        XCTAssertEqual(bucket(history)?.transmissions, 1)
    }

    func test_wholeNumber_missingOrHugeValuesAreNil() {
        XCTAssertEqual(OperatingHistory.wholeNumber(-10.4), -10)
        XCTAssertEqual(OperatingHistory.wholeNumber(1_200.6), 1_201)
        XCTAssertNil(OperatingHistory.wholeNumber(.nan))
        XCTAssertNil(OperatingHistory.wholeNumber(.infinity))
        XCTAssertNil(OperatingHistory.wholeNumber(1e300))
    }

    /// IM98 and RF91 are exact opposites: the rounding error there used to
    /// make the distance NaN and crash the recording.
    func test_distance_toTheOppositeSideOfTheGlobe() throws {
        let km = try XCTUnwrap(OperatingHistory.distanceKm(from: "IM98", to: "RF91"))
        XCTAssertEqual(km, 20_015, accuracy: 1)
    }

    func test_recordSlot_skipsOwnTransmissionsAndTimestampRows() async {
        let history = makeHistory()
        await history.waitUntilLoaded()
        history.recordSlot(
            [message("CQ EA4XX IN80", isTX: true),
             FT8Message(text: "08:00:00", mode: .ft8, timestamp: clock)],
            band: "20m", mode: "FT8", myGrid: "IN80"
        )
        XCTAssertEqual(bucket(history)?.rxSlots, 1, "An empty cycle still counts as time listening")
        XCTAssertEqual(bucket(history)?.decodes, 0)
        XCTAssertTrue(bucket(history)?.stations.isEmpty ?? false)
    }

    func test_recentBuckets_countOnlyWhatWasHeardSinceTheStart() async {
        let history = makeHistory()
        await history.waitUntilLoaded()
        let start = clock
        clock = start.addingTimeInterval(-3 * 3_600)
        history.recordSlot([message("CQ K1ABC FN42"), message("CQ JA1XYZ PM95")], band: "20m", mode: "FT8", myGrid: "")
        clock = start.addingTimeInterval(-26 * 3_600) // the day before, UTC
        history.recordSlot([message("CQ VK2AA QF56")], band: "40m", mode: "FT8", myGrid: "")
        clock = start
        history.recordSlot([message("CQ K1ABC FN42")], band: "20m", mode: "FT8", myGrid: "")
        await history.waitForWrites()

        let lastHour = await history.recentBuckets(since: start.addingTimeInterval(-3_600))
        XCTAssertEqual(lastHour.map(\.bucket.decodes), [1])
        XCTAssertEqual(lastHour.first?.bucket.stations.keys.sorted(), ["K1ABC"])

        let lastDay = await history.recentBuckets(since: start.addingTimeInterval(-27 * 3_600))
        XCTAssertEqual(lastDay.map(\.bucket.decodes).reduce(0, +), 4, "Crosses into the previous UTC day")
        XCTAssertEqual(lastDay.count, 2)
    }

    func test_recordTransmission_countsCQs() async {
        let history = makeHistory()
        await history.waitUntilLoaded()
        history.recordTransmission(message("CQ EA4XX IN80", isTX: true), band: "20m", mode: "FT8", isFreeText: false)
        history.recordTransmission(message("K1ABC EA4XX IN80", isTX: true), band: "20m", mode: "FT8", isFreeText: false)
        history.recordTransmission(message("HELLO WORLD", isTX: true), band: "20m", mode: "FT8", isFreeText: true)
        XCTAssertEqual(bucket(history)?.transmissions, 3)
        XCTAssertEqual(bucket(history)?.cqCalls, 1)
    }

    func test_bandsAndModes_goToSeparateBuckets() async {
        let history = makeHistory()
        await history.waitUntilLoaded()
        history.recordSlot([message("CQ K1ABC FN42")], band: "20m", mode: "FT8", myGrid: "")
        history.recordSlot([message("CQ K1ABC FN42")], band: "40m", mode: "FT8", myGrid: "")
        history.recordSlot([message("CQ K1ABC FN42")], band: "20m", mode: "FT4", myGrid: "")
        XCTAssertEqual(history.buckets().count, 3)
        XCTAssertEqual(bucket(history, mode: "FT4")?.slotSeconds, 7.5)
        XCTAssertEqual(bucket(history)?.slotSeconds, 15)
    }

    func test_dayKey_isUTC() {
        // 2027-01-15 23:30 UTC is still the 15th in UTC whatever the device zone.
        let date = Date(timeIntervalSince1970: 1_800_055_800)
        XCTAssertEqual(OperatingHistoryAggregator.dayKey(for: date), "2027-01-15")
        XCTAssertEqual(OperatingHistoryAggregator.utcHour(date), 23)
        XCTAssertEqual(OperatingHistoryAggregator.date(forDayKey: "2027-01-15"),
                       Date(timeIntervalSince1970: 1_799_971_200))
    }

    func test_merge_addsTotalsAndKeepsBestValues() {
        var a = OperatingBucket(band: "20m", mode: "FT8")
        a.rxSlots = 2; a.decodes = 3
        a.stations["K1ABC"] = OperatingStationDay(decodes: 2, bestSNR: -10, grid: "FN42", distanceKm: 5_000, country: "United States")
        var b = OperatingBucket(band: "20m", mode: "FT8")
        b.rxSlots = 1; b.decodes = 1
        b.stations["K1ABC"] = OperatingStationDay(decodes: 1, bestSNR: -2, grid: nil, distanceKm: 5_100, country: nil)
        a.merge(b)
        XCTAssertEqual(a.rxSlots, 3)
        XCTAssertEqual(a.decodes, 4)
        XCTAssertEqual(a.stations["K1ABC"]?.decodes, 3)
        XCTAssertEqual(a.stations["K1ABC"]?.bestSNR, -2)
        XCTAssertEqual(a.stations["K1ABC"]?.grid, "FN42")
        XCTAssertEqual(a.stations["K1ABC"]?.distanceKm, 5_100)
        XCTAssertEqual(a.stations["K1ABC"]?.country, "United States")
    }

    // MARK: - Flag

    func test_flagOff_recordsNothing() async {
        enabled = false
        let history = makeHistory()
        await history.waitUntilLoaded()
        history.recordSlot([message("CQ K1ABC FN42")], band: "20m", mode: "FT8", myGrid: "")
        history.recordTransmission(message("CQ EA4XX IN80", isTX: true), band: "20m", mode: "FT8", isFreeText: false)
        XCTAssertTrue(history.isEmpty)
        XCTAssertTrue(logger.events(named: "feature_action").isEmpty)
    }

    // MARK: - Files

    func test_history_survivesARestart() async {
        let first = makeHistory()
        await first.waitUntilLoaded()
        first.recordSlot([message("CQ K1ABC FN42")], band: "20m", mode: "FT8", myGrid: "")
        first.recordTransmission(message("CQ EA4XX IN80", isTX: true), band: "20m", mode: "FT8", isFreeText: false)
        await first.waitForWrites()

        let second = makeHistory()
        await second.waitUntilLoaded()
        XCTAssertEqual(bucket(second), bucket(first))

        let events = await second.events(on: clock)
        XCTAssertEqual(events.map(\.kind), [.slot, .heard, .sent])
        XCTAssertEqual(events[1].callsign, "K1ABC")
    }

    func test_recordingBeforeLoadFinishes_isMergedNotOverwritten() async {
        let first = makeHistory()
        await first.waitUntilLoaded()
        first.recordSlot([message("CQ K1ABC FN42")], band: "20m", mode: "FT8", myGrid: "")
        await first.waitForWrites()

        let second = makeHistory()
        // Recorded before the saved day is read back.
        second.recordSlot([message("CQ K1ABC FN42")], band: "20m", mode: "FT8", myGrid: "")
        await second.waitUntilLoaded()
        await second.waitForWrites()
        XCTAssertEqual(bucket(second)?.rxSlots, 2)
        XCTAssertEqual(bucket(second)?.stations["K1ABC"]?.decodes, 2)

        let third = makeHistory()
        await third.waitUntilLoaded()
        XCTAssertEqual(bucket(third)?.rxSlots, 2)
    }

    func test_detailOlderThan30Days_isPrunedButTotalsStay() async {
        let store = OperatingHistoryFileStore(directory: directory)
        let old = clock.addingTimeInterval(-40 * 86_400)
        let recent = clock.addingTimeInterval(-5 * 86_400)
        try? await store.append([
            OperatingEvent(kind: .slot, time: old, band: "20m", mode: "FT8", count: 0),
            OperatingEvent(kind: .slot, time: recent, band: "20m", mode: "FT8", count: 0),
        ])
        var oldDay = OperatingDaySummary(day: OperatingHistoryAggregator.dayKey(for: old))
        oldDay.buckets["20m|FT8"] = OperatingBucket(band: "20m", mode: "FT8", rxSlots: 7)
        try? await store.save([oldDay])

        let history = makeHistory()
        await history.waitUntilLoaded()

        let oldEvents = await history.events(on: old)
        let recentEvents = await history.events(on: recent)
        XCTAssertTrue(oldEvents.isEmpty, "Detail older than 30 days is deleted")
        XCTAssertEqual(recentEvents.count, 1)
        XCTAssertEqual(history.aggregator.days[oldDay.day]?.buckets["20m|FT8"]?.rxSlots, 7,
                       "Daily totals are kept forever")
    }

    // MARK: - Delete

    func test_deleteAll_removesEverythingAndSendsDeleted() async {
        let history = makeHistory()
        await history.waitUntilLoaded()
        history.recordSlot([message("CQ K1ABC FN42")], band: "20m", mode: "FT8", myGrid: "")
        await history.waitForWrites()

        await history.deleteAll()
        XCTAssertTrue(history.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))

        let reopened = makeHistory()
        await reopened.waitUntilLoaded()
        XCTAssertTrue(reopened.isEmpty)

        let deleted = logger.events(named: "feature_action").filter { $0.string(AnalyticsParam.action) == "deleted" }
        XCTAssertEqual(deleted.count, 1)
        XCTAssertEqual(deleted.first?.string(AnalyticsParam.feature), "operating_history")
    }

    // MARK: - Analytics

    func test_recording_sendsUsedOncePerSession() async {
        let history = makeHistory()
        await history.waitUntilLoaded()
        history.recordSlot([message("CQ K1ABC FN42")], band: "20m", mode: "FT8", myGrid: "")
        history.recordSlot([message("CQ K1ABC FN42")], band: "20m", mode: "FT8", myGrid: "")
        let used = logger.events(named: "feature_action").filter { $0.string(AnalyticsParam.action) == "used" }
        XCTAssertEqual(used.count, 1)
        XCTAssertEqual(used.first?.string(AnalyticsParam.feature), "operating_history")
        XCTAssertEqual(used.first?.string(AnalyticsParam.source), "recording")
    }

    func test_featureState_reportsOnLockedOrNothing() {
        let defaults = UserDefaults(suiteName: suiteName)!
        func state(premium: Bool, flag: Bool) -> FeatureUsageState? {
            FeatureStateCollector.states(
                defaults: defaults,
                context: FeatureStateCollector.Context(
                    isPremium: premium,
                    isFlagEnabled: { $0 != .enableOperatingHistory || flag },
                    hasQRZKey: false, hasLoTWCertificate: false, hasEQSLCredentials: false
                )
            )[.operatingHistory]
        }
        XCTAssertEqual(state(premium: true, flag: true), .on)
        XCTAssertEqual(state(premium: false, flag: true), .locked)
        XCTAssertNil(state(premium: true, flag: false))
    }

    func test_flag_usesItsRemoteConfigKeyAndIsOnByDefault() {
        XCTAssertEqual(FeatureFlag.enableOperatingHistory.rawValue, "enableOperatingHistory")
        XCTAssertTrue(FeatureFlag.enableOperatingHistory.defaultValue)
    }

    func test_bandName_mapsCustomDialToItsBand() {
        XCTAssertEqual(OperatingHistory.bandName(for: DecodeTuning(band: .band40m, customDialHz: 0)), "40m")
        XCTAssertEqual(OperatingHistory.bandName(for: DecodeTuning(band: .custom, customDialHz: 14_080_000)), "20m")
    }

    // MARK: - Statistics "On Air" summary

    #if canImport(FTHamPremium)
    func test_onAirSummary_fromRecordedHistory() async {
        let history = makeHistory()
        await history.waitUntilLoaded()
        for _ in 0..<4 {
            history.recordSlot([message("CQ K1ABC FN42"), message("CQ JA1XYZ PM95")], band: "20m", mode: "FT8", myGrid: "IN80")
        }
        history.recordSlot([message("CQ K1ABC FN42")], band: "40m", mode: "FT8", myGrid: "IN80")
        history.recordTransmission(message("CQ EA4XX IN80", isTX: true), band: "20m", mode: "FT8", isFreeText: false)

        let buckets = history.buckets().map { OperatingHistory.statisticsBucket($0.bucket, day: $0.day) }
        let summary = StatsOnAirEngine.compute(buckets)

        XCTAssertEqual(summary.decodes, 9)
        XCTAssertEqual(summary.uniqueStations, 2)
        XCTAssertEqual(summary.transmissions, 1)
        XCTAssertEqual(summary.cqCalls, 1)
        XCTAssertEqual(summary.hoursOnAir, 5.0 * 15 / 3600, accuracy: 0.0001)
        XCTAssertEqual(summary.activeDays, 1)
        XCTAssertEqual(summary.byBand.map(\.band), ["40m", "20m"], "Long to short wavelength")
        XCTAssertEqual(summary.farthest.first?.callsign, "JA1XYZ")
        XCTAssertEqual(summary.byHour[8].decodesPerSlot, 9.0 / 5.0, accuracy: 0.0001)
        XCTAssertEqual(summary.topStations.first?.callsign, "K1ABC")

        let only40m = StatsOnAirEngine.filter(buckets, filter: StatsFilter(bands: ["40m"]))
        XCTAssertEqual(StatsOnAirEngine.compute(only40m).decodes, 1)
    }

    func test_onAirFilter_keepsDaysThatOverlapThePeriodStart() {
        let today = Calendar.current.startOfDay(for: Date())
        let old = StatsOnAirBucket(day: today.addingTimeInterval(-60 * 86_400), band: "20m", mode: "FT8",
                                   rxSlots: 1, slotSeconds: 15, decodes: 1, transmissions: 0, cqCalls: 0, callsToMe: 0,
                                   decodesByHour: [], slotsByHour: [], stations: [])
        let recent = StatsOnAirBucket(day: today, band: "20m", mode: "FT8",
                                      rxSlots: 1, slotSeconds: 15, decodes: 1, transmissions: 0, cqCalls: 0, callsToMe: 0,
                                      decodesByHour: [], slotsByHour: [], stations: [])
        let kept = StatsOnAirEngine.filter([old, recent], filter: StatsFilter(period: .last30Days))
        XCTAssertEqual(kept, [recent])
    }

    func test_dashboard_offersOnAirOnlyWithAHistorySource() async {
        let without = StatisticsDashboardViewModel(entries: [])
        XCTAssertFalse(without.availableTabs.contains(.onAir))
        XCTAssertTrue(without.logIsEmpty)

        let bucket = StatsOnAirBucket(day: Date(), band: "20m", mode: "FT8", rxSlots: 4, slotSeconds: 15,
                                      decodes: 2, transmissions: 0, cqCalls: 0, callsToMe: 0,
                                      decodesByHour: [], slotsByHour: [], stations: [])
        let with = StatisticsDashboardViewModel(entries: [], onAir: StatsOnAirSource(loadBuckets: { [bucket] }))
        XCTAssertTrue(with.availableTabs.contains(.onAir))
        XCTAssertFalse(with.logIsEmpty, "History alone is enough to show the dashboard")
        XCTAssertEqual(with.selectedTab, .onAir, "An empty logbook opens on the history")
        XCTAssertEqual(with.options.bands, ["20m"])
        await with.waitForCompute()
        XCTAssertEqual(with.onAir.decodes, 2)
    }
    #endif
}
