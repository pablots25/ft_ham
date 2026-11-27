//
//  PSKReporterDashboard.swift
//  ft_ham
//
//  The logic behind the PSK Reporter dashboard: who heard us (grouped from
//  the retrieve API's reports), sorting and filtering, and the state of the
//  main-screen indicator. Pure, so the views stay thin and it can be tested.
//

import Foundation
import CoreLocation

/// A receiver that heard us, aggregated over its reports in the current
/// window and filter. Unlike the map layer's `HeardMeStation`, a receiver
/// without a grid is kept: it has no position or distance.
struct PSKReporterHeardStation: Identifiable, Hashable, Sendable {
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

    var id: String { callsign }

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

/// How the station list is ordered.
enum PSKReporterStationSort: String, CaseIterable, Identifiable {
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

/// Band and mode filter. Nil means every band or mode.
struct PSKReporterStationFilter: Equatable, Sendable {
    var band: FT8Message.Band?
    var mode: String?

    static let all = PSKReporterStationFilter()

    var isActive: Bool { band != nil || mode != nil }

    func matches(_ report: ReceptionReport) -> Bool {
        if let band, report.band != band { return false }
        if let mode, report.mode.uppercased() != mode { return false }
        return true
    }
}

/// What the main-screen chip shows. There is no chip while reporting is off.
enum PSKReporterIndicatorState: String, Equatable, Sendable {
    /// On, but the current mode is not reported (or the station is not set up).
    case paused
    /// On, nothing sent recently.
    case waiting
    /// A datagram went out in the last few minutes.
    case active
    /// The last attempt failed.
    case error
}

enum PSKReporterDashboard {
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
        filter: PSKReporterStationFilter = .all,
        sort: PSKReporterStationSort = .distance,
        now: Date = Date()
    ) -> [PSKReporterHeardStation] {
        let cutoff = now.addingTimeInterval(-window.seconds)
        let visible = reports.filter { $0.flowStart >= cutoff && filter.matches($0) }
        return sorted(group(visible, myLocator: myLocator), by: sort)
    }

    /// One station per receiver: best SNR, latest band and mode, and the most
    /// recent grid it sent (portable receivers move).
    static func group(_ reports: [ReceptionReport], myLocator: String) -> [PSKReporterHeardStation] {
        let home = MaidenheadGrid.center(for: myLocator)
        let byReceiver = Dictionary(grouping: reports, by: \.receiverCallsign)
        return byReceiver.compactMap { callsign, rows in
            guard let latest = rows.max(by: { $0.flowStart < $1.flowStart }) else { return nil }
            let locator = rows
                .filter { $0.receiverLocator != nil }
                .max(by: { $0.flowStart < $1.flowStart })?
                .receiverLocator
            let center = locator.flatMap(MaidenheadGrid.center(for:))
            let distance: Double? = {
                guard let home, let center else { return nil }
                return distanceBetween(home, center) / 1000
            }()
            return PSKReporterHeardStation(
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
                dxcc: rows.compactMap(\.receiverDXCC).first
            )
        }
    }

    /// Missing values (no grid, no SNR) always go last. Ties fall back to
    /// the callsign so the order is stable.
    static func sorted(_ stations: [PSKReporterHeardStation], by sort: PSKReporterStationSort) -> [PSKReporterHeardStation] {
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

    /// Modes present in the reports, for the filter menu.
    static func modes(in reports: [ReceptionReport]) -> [String] {
        Array(Set(reports.map { $0.mode.uppercased() }.filter { !$0.isEmpty })).sorted()
    }

    // MARK: Summary

    struct Summary: Equatable {
        var stationCount = 0
        var reportCount = 0
        var withoutGrid = 0
        var farthest: PSKReporterHeardStation?
        var bestSNR: Int?
    }

    static func summary(of stations: [PSKReporterHeardStation]) -> Summary {
        Summary(
            stationCount: stations.count,
            reportCount: stations.reduce(0) { $0 + $1.reportCount },
            withoutGrid: stations.filter { $0.coordinate == nil }.count,
            farthest: stations.filter { $0.distanceKm != nil }.max { ($0.distanceKm ?? 0) < ($1.distanceKm ?? 0) },
            bestSNR: stations.compactMap(\.bestSNR).max()
        )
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
    ) -> PSKReporterIndicatorState? {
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
struct PSKReporterDashboardAnalytics {
    var analytics: UsageAnalytics = .shared

    private var feature: AnalyticsFeature { .pskReporterDashboard }

    /// `source`: where it was opened from (`settings`, `status_chip`).
    func opened(from source: String) {
        analytics.recordAction(feature, .opened, source: source)
    }

    /// `source`: `overview`, `stations` or `map`.
    func selectedTab(_ tab: String) {
        analytics.recordAction(feature, .selected, source: tab)
    }

    /// `source`: `sort_distance`, `sort_snr`, `sort_time` or `sort_callsign`.
    func selectedSort(_ sort: PSKReporterStationSort) {
        analytics.recordAction(feature, .selected, source: "sort_\(sort.rawValue)")
    }

    /// `source`: `window_15m` … `window_24h`.
    func filteredWindow(_ window: HeardMeWindow) {
        analytics.recordAction(feature, .filtered, source: "window_\(window.analyticsSource)")
    }

    /// `source`: `band` or `mode`. The value itself is not sent.
    func filtered(by dimension: String) {
        analytics.recordAction(feature, .filtered, source: dimension)
    }

    /// `source`: `refresh`.
    func refreshed() {
        analytics.recordAction(feature, .started, source: "refresh")
    }
}
