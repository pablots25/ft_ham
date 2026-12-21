//
//  OperatingHistoryModels.swift
//  ft_ham
//
//  What the app records about its time on the air: every station decoded,
//  every transmission and every receive cycle. Full detail is kept for
//  `OperatingHistory.detailDays` days, daily totals (one summary per UTC
//  day, band and mode) are kept forever. Everything stays on the device.
//

import Foundation

// MARK: - Detail events (one JSON line each)

/// One line of a day's detail file. Short keys keep the files small: a
/// busy band decodes thousands of stations an hour.
struct OperatingEvent: Codable, Equatable {
    enum Kind: String, Codable {
        /// A receive cycle was decoded. `n` holds the number of decodes.
        case slot
        /// A station was decoded.
        case heard
        /// This station transmitted.
        case sent
    }

    var kind: Kind
    var time: Date
    var band: String
    var mode: String
    /// heard: sender. sent: the station called, if any.
    var callsign: String?
    var grid: String?
    var snr: Int?
    /// Audio offset in Hz.
    var offsetHz: Int?
    /// heard and sent: the message type (`FT8MessageType` raw value).
    var messageType: String?
    /// slot: decodes in the cycle.
    var count: Int?
    /// heard: addressed to this station.
    var toMe: Bool?
    var distanceKm: Int?
    /// sent: free text instead of a standard message.
    var freeText: Bool?

    enum CodingKeys: String, CodingKey {
        case kind = "k", time = "t", band = "b", mode = "m", callsign = "c", grid = "g"
        case snr = "s", offsetHz = "f", messageType = "y", count = "n", toMe = "me"
        case distanceKm = "d", freeText = "x"
    }
}

// MARK: - Daily summary (kept forever)

/// One station heard during a day on one band and mode.
struct OperatingStationDay: Codable, Equatable {
    var decodes: Int
    var bestSNR: Int
    var grid: String?
    var distanceKm: Int?
    var country: String?
}

/// Totals for one UTC day on one band and mode.
struct OperatingBucket: Codable, Equatable {
    var band: String
    var mode: String
    var rxSlots = 0
    var decodes = 0
    var transmissions = 0
    var cqCalls = 0
    var callsToMe = 0
    var decodesByHour = [Int](repeating: 0, count: 24)
    var slotsByHour = [Int](repeating: 0, count: 24)
    var stations: [String: OperatingStationDay] = [:]

    var key: String { OperatingBucket.key(band: band, mode: mode) }
    static func key(band: String, mode: String) -> String { "\(band)|\(mode)" }

    /// Seconds in one receive cycle of this mode.
    var slotSeconds: Double { mode == "FT4" ? 7.5 : 15 }

    /// Adds another bucket's totals, for history loaded after recording started.
    mutating func merge(_ other: OperatingBucket) {
        rxSlots += other.rxSlots
        decodes += other.decodes
        transmissions += other.transmissions
        cqCalls += other.cqCalls
        callsToMe += other.callsToMe
        for hour in 0..<24 {
            decodesByHour[hour] += other.decodesByHour[safe: hour] ?? 0
            slotsByHour[hour] += other.slotsByHour[safe: hour] ?? 0
        }
        for (call, theirs) in other.stations {
            guard var mine = stations[call] else {
                stations[call] = theirs
                continue
            }
            mine.decodes += theirs.decodes
            mine.bestSNR = max(mine.bestSNR, theirs.bestSNR)
            mine.grid = mine.grid ?? theirs.grid
            mine.country = mine.country ?? theirs.country
            if let km = theirs.distanceKm, km > (mine.distanceKm ?? -1) { mine.distanceKm = km }
            stations[call] = mine
        }
    }
}

struct OperatingDaySummary: Codable, Equatable {
    /// UTC day, "yyyy-MM-dd".
    var day: String
    var buckets: [String: OperatingBucket] = [:]

    mutating func merge(_ other: OperatingDaySummary) {
        for (key, bucket) in other.buckets {
            if var mine = buckets[key] {
                mine.merge(bucket)
                buckets[key] = mine
            } else {
                buckets[key] = bucket
            }
        }
    }
}

// MARK: - Aggregation

/// Turns events into daily summaries. A value type, so it is easy to test
/// and the store can keep it on the main actor without locks.
struct OperatingHistoryAggregator: Equatable {
    private(set) var days: [String: OperatingDaySummary] = [:]

    init(days: [String: OperatingDaySummary] = [:]) {
        self.days = days
    }

    static let utcCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    static func dayKey(for date: Date) -> String {
        let parts = utcCalendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(forDayKey key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return utcCalendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func utcHour(_ date: Date) -> Int {
        utcCalendar.component(.hour, from: date)
    }

    /// Applies one event. Returns the day key it touched.
    @discardableResult
    mutating func add(_ event: OperatingEvent, country: String? = nil) -> String {
        let dayKey = Self.dayKey(for: event.time)
        let hour = Self.utcHour(event.time)
        var day = days[dayKey] ?? OperatingDaySummary(day: dayKey)
        let key = OperatingBucket.key(band: event.band, mode: event.mode)
        var bucket = day.buckets[key] ?? OperatingBucket(band: event.band, mode: event.mode)

        switch event.kind {
        case .slot:
            bucket.rxSlots += 1
            bucket.slotsByHour[hour] += 1
        case .heard:
            bucket.decodes += 1
            bucket.decodesByHour[hour] += 1
            if event.toMe == true { bucket.callsToMe += 1 }
            if let call = event.callsign, !call.isEmpty {
                let snr = event.snr ?? -30
                var station = bucket.stations[call]
                    ?? OperatingStationDay(decodes: 0, bestSNR: snr, grid: nil, distanceKm: nil, country: nil)
                station.decodes += 1
                station.bestSNR = max(station.bestSNR, snr)
                if let grid = event.grid, !grid.isEmpty { station.grid = grid }
                if let km = event.distanceKm, km > (station.distanceKm ?? -1) { station.distanceKm = km }
                if station.country == nil { station.country = country }
                bucket.stations[call] = station
            }
        case .sent:
            bucket.transmissions += 1
            if event.messageType == FT8MessageType.cq.rawValue { bucket.cqCalls += 1 }
        }

        day.buckets[key] = bucket
        days[dayKey] = day
        return dayKey
    }

    /// Merges summaries read from disk into what was recorded meanwhile.
    mutating func merge(loaded: [OperatingDaySummary]) {
        for summary in loaded {
            if var mine = days[summary.day] {
                mine.merge(summary)
                days[summary.day] = mine
            } else {
                days[summary.day] = summary
            }
        }
    }

    mutating func removeAll() {
        days = [:]
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
