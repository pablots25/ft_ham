//
//  OperatingHistory.swift
//  ft_ham
//
//  Records what the station hears and sends, for the Statistics "On Air"
//  tab. Recorded for every operator while `enableOperatingHistory` is on,
//  so a free user who upgrades finds their history already there. Shown
//  only with Premium. Local to the device: nothing is uploaded.
//

import Foundation

@MainActor
final class OperatingHistory {
    static let shared = OperatingHistory()

    /// Days of detail kept. Daily totals are kept forever.
    static let detailDays = 30

    private(set) var aggregator = OperatingHistoryAggregator()
    private let store: OperatingHistoryFileStore
    private let isEnabled: @MainActor () -> Bool
    private let analytics: @MainActor () -> UsageAnalytics
    private let now: () -> Date

    private(set) var isLoaded = false
    private var loadTask: Task<Void, Never>?
    private var writeTask: Task<Void, Never>?
    private var pendingEvents: [OperatingEvent] = []
    private var dirtyDays: Set<String> = []

    init(
        store: OperatingHistoryFileStore = OperatingHistoryFileStore(directory: OperatingHistoryFileStore.defaultDirectory),
        isEnabled: @escaping @MainActor () -> Bool = { FeatureFlagManager.shared.isEnabled(.enableOperatingHistory) },
        analytics: @escaping @MainActor () -> UsageAnalytics = { .shared },
        now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.isEnabled = isEnabled
        self.analytics = analytics
        self.now = now
    }

    // MARK: - Loading

    /// Reads the saved summaries and prunes old detail. Safe to call often.
    func startIfNeeded() {
        guard loadTask == nil else { return }
        let store = store
        let cutoff = OperatingHistoryAggregator.dayKey(
            for: now().addingTimeInterval(-Double(Self.detailDays) * 86_400)
        )
        loadTask = Task {
            let loaded = await store.loadSummaries()
            await store.pruneDetail(before: cutoff)
            self.finishLoading(loaded)
        }
    }

    /// Waits for the saved history. For tests and for the Statistics screen.
    func waitUntilLoaded() async {
        startIfNeeded()
        await loadTask?.value
    }

    private func finishLoading(_ loaded: [OperatingDaySummary]) {
        aggregator.merge(loaded: loaded)
        isLoaded = true
        // Anything recorded while loading is written now, on top of the merge.
        scheduleWrite()
    }

    // MARK: - Recording

    /// Records one decoded receive cycle and the stations in it.
    func recordSlot(
        _ messages: [FT8Message],
        band: String,
        mode: String,
        myGrid: String,
        time: Date? = nil
    ) {
        guard isEnabled() else { return }
        startIfNeeded()
        let time = time ?? now()
        let heard = messages.filter { message in
            !message.isTX && message.msgType != .internalTimestamp
                && !(message.callsign ?? "").isEmpty
        }

        var events: [OperatingEvent] = [
            OperatingEvent(kind: .slot, time: time, band: band, mode: mode, count: heard.count)
        ]
        dirtyDays.insert(aggregator.add(events[0]))

        for message in heard {
            let event = OperatingEvent(
                kind: .heard,
                time: time,
                band: band,
                mode: mode,
                callsign: message.callsign,
                grid: message.locator,
                snr: Self.wholeNumber(message.measuredSNR),
                offsetHz: Self.wholeNumber(message.frequency),
                messageType: message.msgType.rawValue,
                toMe: message.forMe ? true : nil,
                distanceKm: Self.distanceKm(from: myGrid, to: message.locator)
            )
            dirtyDays.insert(aggregator.add(event, country: message.senderCountry.country))
            events.append(event)
        }
        pendingEvents.append(contentsOf: events)
        analytics().recordActionOncePerSession(.operatingHistory, .used, source: "recording")
        scheduleWrite()
    }

    /// Records one transmission.
    func recordTransmission(_ message: FT8Message, band: String, mode: String, isFreeText: Bool, time: Date? = nil) {
        guard isEnabled() else { return }
        startIfNeeded()
        let event = OperatingEvent(
            kind: .sent,
            time: time ?? now(),
            band: band,
            mode: mode,
            callsign: message.dxCallsign,
            offsetHz: Self.wholeNumber(message.frequency),
            messageType: isFreeText ? nil : message.msgType.rawValue,
            freeText: isFreeText ? true : nil
        )
        dirtyDays.insert(aggregator.add(event))
        pendingEvents.append(event)
        scheduleWrite()
    }

    // MARK: - Writing

    /// Writes events and touched days after any write in flight.
    private func scheduleWrite() {
        guard isLoaded, !pendingEvents.isEmpty || !dirtyDays.isEmpty else { return }
        let events = pendingEvents
        let summaries = dirtyDays.compactMap { aggregator.days[$0] }
        pendingEvents = []
        dirtyDays = []
        let previous = writeTask
        let store = store
        writeTask = Task {
            await previous?.value
            do {
                try await store.append(events)
                try await store.save(summaries)
            } catch {
                self.analytics().recordServiceError(.operatingHistory, action: "write", error: error)
            }
        }
    }

    /// Waits for writes in flight. For tests.
    func waitForWrites() async {
        await writeTask?.value
    }

    // MARK: - Reading

    /// Every day, band and mode recorded, for Statistics.
    func buckets() -> [(day: Date, bucket: OperatingBucket)] {
        aggregator.days.values
            .sorted { $0.day < $1.day }
            .flatMap { summary -> [(day: Date, bucket: OperatingBucket)] in
                guard let date = OperatingHistoryAggregator.date(forDayKey: summary.day) else { return [] }
                return summary.buckets.values
                    .sorted { $0.key < $1.key }
                    .map { (date, $0) }
            }
    }

    var isEmpty: Bool { aggregator.days.isEmpty }

    /// The detail of one UTC day, for the last `detailDays` days.
    func events(on date: Date) async -> [OperatingEvent] {
        await writeTask?.value
        return await store.events(onDay: OperatingHistoryAggregator.dayKey(for: date))
    }

    /// Buckets of only what was recorded since `since`, rebuilt from the
    /// detail of the UTC days it covers. For the Statistics hour periods.
    /// Countries come from the daily summaries, since events do not keep them.
    func recentBuckets(since: Date) async -> [(day: Date, bucket: OperatingBucket)] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var day = calendar.startOfDay(for: since)
        let end = now()
        var recent = OperatingHistoryAggregator()
        while day <= end {
            let dayKey = OperatingHistoryAggregator.dayKey(for: day)
            for event in await events(on: day) where event.time >= since && event.time <= end {
                let country = event.callsign.flatMap { country(of: $0, onDay: dayKey) }
                _ = recent.add(event, country: country)
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return recent.days.values
            .sorted { $0.day < $1.day }
            .flatMap { summary -> [(day: Date, bucket: OperatingBucket)] in
                guard let date = OperatingHistoryAggregator.date(forDayKey: summary.day) else { return [] }
                return summary.buckets.values.sorted { $0.key < $1.key }.map { (date, $0) }
            }
    }

    private func country(of callsign: String, onDay dayKey: String) -> String? {
        aggregator.days[dayKey]?.buckets.values.lazy.compactMap { $0.stations[callsign]?.country }.first
    }

    // MARK: - Delete

    func deleteAll() async {
        await loadTask?.value
        await writeTask?.value
        aggregator.removeAll()
        pendingEvents = []
        dirtyDays = []
        do {
            try await store.deleteAll()
        } catch {
            analytics().recordServiceError(.operatingHistory, action: "delete", error: error)
        }
        analytics().recordAction(.operatingHistory, .deleted)
    }

    // MARK: - Helpers

    /// Great-circle distance between two grids, whole kilometres.
    static func distanceKm(from myGrid: String, to grid: String?) -> Int? {
        guard let grid, !grid.isEmpty,
              let mine = StatisticsEngine.gridToCoordinate(myGrid),
              let theirs = StatisticsEngine.gridToCoordinate(grid) else { return nil }
        return wholeNumber(StatisticsEngine.haversineKm(lat1: mine.lat, lon1: mine.lon, lat2: theirs.lat, lon2: theirs.lon))
    }

    /// The nearest whole number, `nil` when the value is missing (NaN) or
    /// does not fit: converting those to `Int` would crash.
    static func wholeNumber(_ value: Double) -> Int? {
        Int(exactly: value.rounded())
    }

    /// The band name recorded for a tuning: a custom dial frequency is
    /// stored as the band it falls in.
    static func bandName(for tuning: DecodeTuning) -> String {
        tuning.band == .custom
            ? FT8Message.Band.fromFrequency(tuning.customDialHz).rawValue
            : tuning.band.rawValue
    }
}
