//
//  Propagation.swift
//  ft_ham
//
//  The logic behind Propagation: who heard us and who we heard (grouped
//  from reception reports), distance stats, sorting and filtering, and the
//  state of the main-screen indicator. Pure, so the views stay thin and it can be tested.
//

import Foundation
import CoreLocation

/// A station on the other side of our reports, aggregated over them in the
/// current window and filter: a receiver that heard us, or a sender we
/// heard. Unlike the map layer's `HeardMeStation`, a station without a grid
/// is kept: it has no position or distance.
struct PropagationStation: Identifiable, Hashable, Sendable {
    var direction: PropagationDirection = .heardMe
    let callsign: String
    let locator: String?
    let latitude: Double?
    let longitude: Double?
    let bestSNR: Int?
    /// SNR of the most recent report.
    let latestSNR: Int?
    let lastHeard: Date
    /// Great-circle distance from our grid, in km. Nil when either grid is unknown.
    let distanceKm: Double?
    let reportCount: Int
    /// Band, mode and frequency of the most recent report.
    let band: FT8Message.Band?
    let mode: String
    let frequencyHz: Int64?
    let dxcc: String?

    /// The same station can hear us and be heard by us.
    var id: String { "\(direction.rawValue)|\(callsign)" }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// How the station list is ordered.
enum PropagationSort: String, CaseIterable, Identifiable {
    // Raw values are stored in UserDefaults and sent as analytics `source`.
    case distance
    case snr
    case time
    case callsign

    var id: String { rawValue }

    var title: String {
        switch self {
        case .distance: return String(localized: "Distance")
        case .snr: return String(localized: "Signal")
        case .time: return String(localized: "Most recent")
        case .callsign: return String(localized: "Callsign")
        }
    }
}

/// Which side the screen shows: what we sent (who heard us), what we
/// received (who we heard), or both.
enum PropagationDirectionFilter: String, CaseIterable, Identifiable, Sendable {
    // Raw values are stored in UserDefaults and sent as analytics `source`.
    case heardMe = "sent"
    case heardByMe = "received"
    case both

    var id: String { rawValue }

    var title: String {
        switch self {
        case .heardMe: return String(localized: "Sent")
        case .heardByMe: return String(localized: "Received")
        case .both: return String(localized: "Both")
        }
    }

    func includes(_ direction: PropagationDirection) -> Bool {
        switch self {
        case .heardMe: return direction == .heardMe
        case .heardByMe: return direction == .heardByMe
        case .both: return true
        }
    }
}

/// Band and mode filter. An empty set means every band or mode.
struct PropagationFilter: Equatable, Sendable {
    var bands: Set<FT8Message.Band> = []
    /// Upper-cased mode names.
    var modes: Set<String> = []

    static let all = PropagationFilter()

    init(bands: Set<FT8Message.Band> = [], modes: Set<String> = []) {
        self.bands = bands
        self.modes = Set(modes.map { $0.uppercased() })
    }

    /// One band and one mode, nil for all.
    init(band: FT8Message.Band?, mode: String? = nil) {
        self.init(bands: band.map { [$0] } ?? [], modes: mode.map { [$0] } ?? [])
    }

    var isActive: Bool { !bands.isEmpty || !modes.isEmpty }

    func matches(_ report: ReceptionReport) -> Bool {
        if !bands.isEmpty {
            guard let band = report.band, bands.contains(band) else { return false }
        }
        if !modes.isEmpty, !modes.contains(report.mode.uppercased()) { return false }
        return true
    }

    // MARK: Storage

    /// Band raw values, comma separated, in band-plan order. Empty for all.
    var bandsStorage: String {
        FT8Message.Band.allCases.filter(bands.contains).map(\.rawValue).joined(separator: ",")
    }

    /// Modes, comma separated and sorted. Empty for all.
    var modesStorage: String { modes.sorted().joined(separator: ",") }

    /// Reads what `bandsStorage` and `modesStorage` wrote. Unknown values are dropped.
    init(bandsStorage: String, modesStorage: String) {
        let bands = bandsStorage.split(separator: ",").compactMap { FT8Message.Band(rawValue: String($0)) }
        let modes = modesStorage.split(separator: ",").map(String.init).filter { !$0.isEmpty }
        self.init(bands: Set(bands), modes: Set(modes))
    }
}

/// What the main-screen chip shows. There is no chip while reporting is off.
enum PropagationIndicatorState: String, Equatable, Sendable {
    /// On, but the current mode is not reported (or the station is not set up).
    case paused
    /// On, nothing sent recently.
    case waiting
    /// A datagram went out in the last few minutes.
    case active
    /// The last attempt failed.
    case error
}

enum Propagation {
    /// A send newer than this keeps the chip green. Reports go out every
    /// 5 minutes, so this allows one late flush.
    static let activeWindow: TimeInterval = 10 * 60

    // MARK: Stations

    /// Groups the reports inside `window` that pass `filter`, one station per
    /// receiver, in `sort` order.
    static func stations(
        from reports: [ReceptionReport],
        myLocator: String,
        window: HeardMeWindow,
        direction: PropagationDirection = .heardMe,
        filter: PropagationFilter = .all,
        sort: PropagationSort = .distance,
        now: Date = Date()
    ) -> [PropagationStation] {
        sorted(group(visible(reports, window: window, filter: filter, now: now), myLocator: myLocator, direction: direction), by: sort)
    }

    /// The reports inside `window` that pass `filter`.
    static func visible(
        _ reports: [ReceptionReport],
        window: HeardMeWindow,
        filter: PropagationFilter = .all,
        now: Date = Date()
    ) -> [ReceptionReport] {
        let cutoff = now.addingTimeInterval(-window.seconds)
        return reports.filter { $0.flowStart >= cutoff && filter.matches($0) }
    }

    /// One station per remote callsign: best SNR, latest band and mode, and
    /// the most recent grid known for it (portable stations move).
    static func group(
        _ reports: [ReceptionReport],
        myLocator: String,
        direction: PropagationDirection = .heardMe
    ) -> [PropagationStation] {
        let home = MaidenheadGrid.center(for: myLocator)
        let byRemote = Dictionary(grouping: reports) { $0.remoteCallsign(direction) }
        return byRemote.compactMap { callsign, rows in
            guard let latest = rows.max(by: { $0.flowStart < $1.flowStart }) else { return nil }
            let locator = rows
                .filter { $0.remoteLocator(direction) != nil }
                .max(by: { $0.flowStart < $1.flowStart })?
                .remoteLocator(direction)
            let center = locator.flatMap(MaidenheadGrid.center(for:))
            let distance: Double? = {
                guard let home, let center else { return nil }
                return distanceBetween(home, center) / 1000
            }()
            return PropagationStation(
                direction: direction,
                callsign: callsign,
                locator: center == nil ? nil : locator,
                latitude: center?.latitude,
                longitude: center?.longitude,
                bestSNR: rows.compactMap(\.snr).max(),
                latestSNR: latest.snr,
                lastHeard: latest.flowStart,
                distanceKm: distance,
                reportCount: rows.count,
                band: latest.band,
                mode: latest.mode.uppercased(),
                frequencyHz: latest.frequencyHz,
                dxcc: rows.compactMap { $0.remoteDXCC(direction) }.first
            )
        }
    }

    /// Missing values (no grid, no SNR) always go last. Ties fall back to
    /// the callsign so the order is stable.
    static func sorted(_ stations: [PropagationStation], by sort: PropagationSort) -> [PropagationStation] {
        func optional<T: Comparable>(_ a: T?, _ b: T?, ascending: Bool) -> Bool? {
            switch (a, b) {
            case let (x?, y?) where x != y: return ascending ? x < y : x > y
            case (nil, _?): return false
            case (_?, nil): return true
            default: return nil
            }
        }
        return stations.sorted { a, b in
            let decided: Bool?
            switch sort {
            case .distance: decided = optional(a.distanceKm, b.distanceKm, ascending: true)
            case .snr: decided = optional(a.bestSNR, b.bestSNR, ascending: false)
            case .time: decided = a.lastHeard == b.lastHeard ? nil : a.lastHeard > b.lastHeard
            case .callsign: decided = nil
            }
            return decided ?? (a.callsign < b.callsign)
        }
    }

    /// Bands present in the reports, in band-plan order, for the filter menu.
    static func bands(in reports: [ReceptionReport]) -> [FT8Message.Band] {
        let present = Set(reports.compactMap(\.band))
        return FT8Message.Band.allCases.filter(present.contains)
    }

    /// Bands offered in the filter: the usual FT8/FT4 bands, plus any band
    /// in the reports or already selected, in band-plan order.
    static func bandOptions(present: [FT8Message.Band], selected: Set<FT8Message.Band>) -> [FT8Message.Band] {
        let usual: Set<FT8Message.Band> = [.band160m, .band80m, .band60m, .band40m, .band30m, .band20m,
                                           .band17m, .band15m, .band12m, .band10m, .band6m]
        let offered = usual.union(present).union(selected)
        return FT8Message.Band.allCases.filter(offered.contains)
    }

    /// Modes offered in the filter: FT8 and FT4, plus any in the reports or selected.
    static func modeOptions(present: [String], selected: Set<String>) -> [String] {
        Array(Set(["FT8", "FT4"]).union(present).union(selected)).sorted()
    }

    /// Modes present in the reports, for the filter menu.
    static func modes(in reports: [ReceptionReport]) -> [String] {
        Array(Set(reports.map { $0.mode.uppercased() }.filter { !$0.isEmpty })).sorted()
    }

    // MARK: Summary

    struct Summary: Equatable {
        var stationCount = 0
        var reportCount = 0
        var withoutGrid = 0
        var farthest: PropagationStation?
        var bestSNR: Int?
    }

    static func summary(of stations: [PropagationStation]) -> Summary {
        Summary(
            stationCount: stations.count,
            reportCount: stations.reduce(0) { $0 + $1.reportCount },
            withoutGrid: stations.filter { $0.coordinate == nil }.count,
            farthest: stations.filter { $0.distanceKm != nil }.max { ($0.distanceKm ?? 0) < ($1.distanceKm ?? 0) },
            bestSNR: stations.compactMap(\.bestSNR).max()
        )
    }

    // MARK: Distance

    /// The farthest station on one band, each way.
    struct BandReach: Equatable, Identifiable {
        let band: FT8Message.Band
        /// Farthest station that heard us on this band.
        var reached: PropagationStation?
        /// Farthest station we heard on this band.
        var heard: PropagationStation?
        var heardMeCount = 0
        var heardByMeCount = 0

        var id: String { band.rawValue }
    }

    /// How far our signal went and how far we listened, like the totals on
    /// the PSK Reporter map.
    struct DistanceStats: Equatable {
        /// Farthest station that heard us.
        var reached: PropagationStation?
        /// Farthest station we heard.
        var heard: PropagationStation?
        /// Median distance of the stations that heard us, in km.
        var medianReachedKm: Double?
        /// Median distance of the stations we heard, in km.
        var medianHeardKm: Double?
        /// Stations with a known distance at or beyond `dxThresholdKm`.
        var reachedDX = 0
        var heardDX = 0
        /// DXCC entities on each side, when PSK Reporter names them.
        var reachedCountries = 0
        var heardCountries = 0
        /// Per band, in band-plan order. Only bands with a station on either side.
        var bands: [BandReach] = []

        var isEmpty: Bool { reached == nil && heard == nil && bands.isEmpty }
    }

    /// Distance counted as DX in the stats.
    static let dxThresholdKm: Double = 3_000

    /// The stats for the stations that heard us and the ones we heard. Band
    /// reach is computed per band from the reports, so a station heard on
    /// two bands counts on both.
    static func distanceStats(
        heardMe: [ReceptionReport],
        heardByMe: [ReceptionReport],
        myLocator: String
    ) -> DistanceStats {
        let reached = group(heardMe, myLocator: myLocator, direction: .heardMe)
        let heard = group(heardByMe, myLocator: myLocator, direction: .heardByMe)

        var stats = DistanceStats()
        stats.reached = farthest(reached)
        stats.heard = farthest(heard)
        stats.medianReachedKm = median(reached.compactMap(\.distanceKm))
        stats.medianHeardKm = median(heard.compactMap(\.distanceKm))
        stats.reachedDX = reached.filter { ($0.distanceKm ?? 0) >= dxThresholdKm }.count
        stats.heardDX = heard.filter { ($0.distanceKm ?? 0) >= dxThresholdKm }.count
        stats.reachedCountries = Set(reached.compactMap(\.dxcc)).count
        stats.heardCountries = Set(heard.compactMap(\.dxcc)).count

        let reachedByBand = Dictionary(grouping: heardMe.filter { $0.band != nil }) { $0.band! }
        let heardByBand = Dictionary(grouping: heardByMe.filter { $0.band != nil }) { $0.band! }
        stats.bands = FT8Message.Band.allCases.compactMap { band in
            let up = group(reachedByBand[band] ?? [], myLocator: myLocator, direction: .heardMe)
            let down = group(heardByBand[band] ?? [], myLocator: myLocator, direction: .heardByMe)
            guard !up.isEmpty || !down.isEmpty else { return nil }
            return BandReach(
                band: band,
                reached: farthest(up),
                heard: farthest(down),
                heardMeCount: up.count,
                heardByMeCount: down.count
            )
        }
        return stats
    }

    /// The station with the greatest known distance; ties go to the callsign.
    static func farthest(_ stations: [PropagationStation]) -> PropagationStation? {
        stations.filter { $0.distanceKm != nil }.max { a, b in
            if a.distanceKm != b.distanceKm { return (a.distanceKm ?? 0) < (b.distanceKm ?? 0) }
            return a.callsign > b.callsign
        }
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? (sorted[mid - 1] + sorted[mid]) / 2 : sorted[mid]
    }

    // MARK: Indicator

    /// The chip's state, or nil when there is no chip (reporting off).
    static func indicatorState(
        isEnabled: Bool,
        reportsCurrentMode: Bool,
        hasReceiver: Bool,
        lastSuccess: Date?,
        lastError: String?,
        now: Date = Date()
    ) -> PropagationIndicatorState? {
        guard isEnabled else { return nil }
        guard reportsCurrentMode, hasReceiver else { return .paused }
        if lastError != nil { return .error }
        if let lastSuccess, now.timeIntervalSince(lastSuccess) < activeWindow { return .active }
        return .waiting
    }

    /// Which modes are reported, for the overview.
    static func reportedModes(ft8: Bool, ft4: Bool) -> String {
        switch (ft8, ft4) {
        case (true, true): return String(localized: "FT8 and FT4")
        case (true, false): return "FT8"
        case (false, true): return "FT4"
        case (false, false): return String(localized: "None")
        }
    }
}

/// The dashboard's `feature_action` events, in one place so they can be tested.
@MainActor
struct PropagationAnalytics {
    var analytics: UsageAnalytics = .shared

    private var feature: AnalyticsFeature { .propagation }

    /// `source`: where it was opened from (`settings`, `status_chip`).
    func opened(from source: String) {
        analytics.recordAction(feature, .opened, source: source)
    }

    /// The filters sheet was opened. `source`: `filters`.
    func openedFilters() {
        analytics.recordAction(feature, .opened, source: "filters")
    }

    /// `source`: `overview`, `stations` or `map`.
    func selectedTab(_ tab: String) {
        analytics.recordAction(feature, .selected, source: tab)
    }

    /// `source`: `sort_distance`, `sort_snr`, `sort_time` or `sort_callsign`.
    func selectedSort(_ sort: PropagationSort) {
        analytics.recordAction(feature, .selected, source: "sort_\(sort.rawValue)")
    }

    /// `source`: `window_15m` … `window_24h`.
    func filteredWindow(_ window: HeardMeWindow) {
        analytics.recordAction(feature, .filtered, source: "window_\(window.analyticsSource)")
    }

    /// `source`: `direction_sent`, `direction_received` or `direction_both`.
    func filteredDirection(_ direction: PropagationDirectionFilter) {
        analytics.recordAction(feature, .filtered, source: "direction_\(direction.rawValue)")
    }

    /// `source`: `band`, `mode` or `reset`. The value itself is not sent.
    func filtered(by dimension: String) {
        analytics.recordAction(feature, .filtered, source: dimension)
    }

    /// `source`: `refresh`.
    func refreshed() {
        analytics.recordAction(feature, .started, source: "refresh")
    }
}
