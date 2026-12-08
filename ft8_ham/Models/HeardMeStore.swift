//
//  HeardMeStore.swift
//  ft_ham
//
//  Created by Pablo Turrion on 11/09/26.
//

import Foundation
import Combine
import CoreLocation

/// Holds the stations that heard us (from PSK Reporter) and enforces the
/// polling etiquette the service asks for: at most one query every five
/// minutes, doubling the wait while it answers with 429/503.
@MainActor
final class HeardMeStore: ObservableObject {
    static let shared = HeardMeStore(cacheURL: HeardMeStore.defaultCacheURL)
    /// The stations we heard, as our own reports reached PSK Reporter. Only
    /// the dashboard queries it.
    static let heardByMe = HeardMeStore(
        direction: .heardByMe,
        cacheURL: HeardMeStore.cacheURL(for: .heardByMe)
    )

    static let lastFetchKey = "heardMeLastFetch"
    static let heardByMeLastFetchKey = "heardByMeLastFetch"
    /// Our own reports arrive all the time while we receive, so this side
    /// refreshes on one steady, slower interval.
    static let heardByMeRefreshInterval: TimeInterval = 10 * 60
    static let windowKey = "heardMeWindow"
    static let maxInterval: TimeInterval = 30 * 60
    /// Keep the list usable on a 24 h query that returns thousands of rows.
    static let maxStations = 500
    /// What every query asks for. The shown window filters it.
    static let fetchWindow: HeardMeWindow = .twentyFourHours
    /// `action` of the `service_error` event when a query fails.
    static let fetchAction = "fetch"
    /// Reports kept in memory and on disk.
    static let maxReports = 3_000
    /// Automatic refresh: soon after we transmit, rarely otherwise.
    static let activeRefreshInterval: TimeInterval = 5 * 60
    static let idleRefreshInterval: TimeInterval = 15 * 60
    /// How long after a transmission the active interval applies.
    static let recentTransmissionWindow: TimeInterval = 30 * 60

    /// Where the shared store keeps the last query, so a relaunch shows it at once.
    static var defaultCacheURL: URL? { cacheURL(for: .heardMe) }

    static func cacheURL(for direction: PropagationDirection) -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(direction == .heardMe ? "heardme.json" : "heardbyme.json")
    }

    /// Which reports this store asks for.
    let direction: PropagationDirection

    @Published private(set) var stations: [HeardMeStation] = []
    /// Every report from the last 24 h, newest first, receivers without a
    /// grid included. The dashboard filters and groups these itself.
    @Published private(set) var reports: [ReceptionReport] = []
    /// The callsign `reports` belong to.
    @Published private(set) var reportsCallsign: String?
    @Published private(set) var isLoading = false
    @Published private(set) var lastFetch: Date?
    @Published private(set) var lastError: String?
    /// Earliest time another query is allowed.
    @Published private(set) var nextAllowedFetch: Date?

    var window: HeardMeWindow {
        get { HeardMeWindow(rawValue: defaults.integer(forKey: Self.windowKey)) ?? .fifteenMinutes }
        set {
            let changed = newValue != window
            objectWillChange.send()
            defaults.set(newValue.rawValue, forKey: Self.windowKey)
            if changed {
                analytics.recordAction(.heardMe, .selected, source: newValue.analyticsSource)
            }
            // Every query covers 24 h, so any window is a filter over what we have.
            stations = Self.filter(allStations, window: newValue, now: Date())
        }
    }

    private let fetcher: any ReceptionReportFetching
    private let defaults: UserDefaults
    private let analytics: UsageAnalytics
    private let cacheURL: URL?
    private let baseInterval: TimeInterval
    private var currentInterval: TimeInterval
    /// Everything from the last successful fetch, before the window filter.
    private var allStations: [HeardMeStation] = []

    init(
        direction: PropagationDirection = .heardMe,
        fetcher: any ReceptionReportFetching = PSKReporterRetrieveClient(),
        defaults: UserDefaults = .standard,
        minInterval: TimeInterval = 5 * 60,
        analytics: UsageAnalytics = .shared,
        cacheURL: URL? = nil,
        now: Date = Date()
    ) {
        self.direction = direction
        self.fetcher = fetcher
        self.cacheURL = cacheURL
        self.defaults = defaults
        self.analytics = analytics
        self.baseInterval = minInterval
        self.currentInterval = minInterval
        // Survive relaunches so a restart cannot bypass the rate limit.
        if let last = defaults.object(forKey: Self.lastFetchKey(for: direction)) as? Date {
            lastFetch = last
            nextAllowedFetch = last.addingTimeInterval(minInterval)
        }
        if let cacheURL, let cache = HeardMeCache.load(from: cacheURL, now: now) {
            apply(cache.reports, callsign: cache.callsign, myLocator: cache.myLocator, now: now)
        }
    }

    static func lastFetchKey(for direction: PropagationDirection) -> String {
        direction == .heardMe ? lastFetchKey : heardByMeLastFetchKey
    }

    var canFetch: Bool {
        guard let next = nextAllowedFetch else { return true }
        return Date() >= next
    }

    /// Seconds until the next query is allowed (0 when allowed now).
    var secondsUntilNextFetch: TimeInterval {
        guard let next = nextAllowedFetch else { return 0 }
        return max(0, next.timeIntervalSince(Date()))
    }

    /// Fetches only if the rate limit allows it; silent otherwise.
    func refreshIfAllowed(callsign: String, myLocator: String) {
        guard canFetch, !isLoading else { return }
        Task { await refresh(callsign: callsign, myLocator: myLocator) }
    }

    /// The automatic refresh interval: short while we are on the air.
    static func autoRefreshInterval(lastTransmission: Date?, now: Date) -> TimeInterval {
        if let tx = lastTransmission, now.timeIntervalSince(tx) < recentTransmissionWindow {
            return activeRefreshInterval
        }
        return idleRefreshInterval
    }

    /// Whether an automatic refresh should run now: never inside the rate
    /// limit, at once for a new callsign, otherwise after the interval.
    func isRefreshDue(callsign: String, lastTransmission: Date?, now: Date = Date()) -> Bool {
        if let next = nextAllowedFetch, now < next { return false }
        let call = callsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !call.isEmpty else { return false }
        guard let last = lastFetch, reportsCallsign == call else { return true }
        let interval = direction == .heardMe
            ? Self.autoRefreshInterval(lastTransmission: lastTransmission, now: now)
            : Self.heardByMeRefreshInterval
        return now.timeIntervalSince(last) >= interval
    }

    /// Fetches when an automatic refresh is due (screen shown, app back in
    /// the foreground, or a periodic tick while the dashboard is open).
    func refreshIfDue(callsign: String, myLocator: String, lastTransmission: Date?) {
        guard !isLoading, isRefreshDue(callsign: callsign, lastTransmission: lastTransmission) else { return }
        Task { await refresh(callsign: callsign, myLocator: myLocator) }
    }

    /// Fetches now. Still refuses inside the rate-limit window and reports
    /// how long to wait in `lastError`.
    func refresh(callsign: String, myLocator: String) async {
        let call = callsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !call.isEmpty else {
            lastError = Self.message(for: PSKReporterRetrieveError.noCallsign)
            return
        }
        guard canFetch else {
            lastError = String(format: String(localized: "Next refresh in %@"), Self.format(secondsUntilNextFetch))
            return
        }
        guard !isLoading else { return }

        isLoading = true
        defer { isLoading = false }

        let now = Date()
        lastFetch = now
        defaults.set(now, forKey: Self.lastFetchKey(for: direction))

        do {
            // Always ask for the widest window: switching windows is then a
            // client-side filter, and widening never waits for the rate limit.
            let reports = try await fetcher.fetch(callsign: call, direction: direction, window: Self.fetchWindow)
            currentInterval = baseInterval
            apply(reports, callsign: call, myLocator: myLocator, now: now)
            lastError = nil
            if let cacheURL {
                let cache = HeardMeCache(callsign: call, myLocator: myLocator, fetchedAt: now, reports: self.reports)
                Task.detached(priority: .utility) { cache.save(to: cacheURL) }
            }
        } catch {
            if case PSKReporterRetrieveError.rateLimited = error {
                currentInterval = min(currentInterval * 2, Self.maxInterval)
            }
            lastError = Self.message(for: error)
            // The heard-by-me side only exists in the dashboard.
            let feature: AnalyticsFeature = direction == .heardMe ? .heardMe : .propagation
            analytics.recordServiceError(feature, action: Self.fetchAction, error: error)
        }
        nextAllowedFetch = now.addingTimeInterval(currentInterval)
    }

    private func apply(_ newReports: [ReceptionReport], callsign: String, myLocator: String, now: Date) {
        let cutoff = now.addingTimeInterval(-Self.fetchWindow.seconds)
        reports = Array(newReports
            .filter { $0.flowStart >= cutoff }
            .sorted { $0.flowStart > $1.flowStart }
            .prefix(Self.maxReports))
        reportsCallsign = callsign
        allStations = Self.group(reports, myLocator: myLocator, direction: direction, now: now)
        stations = Self.filter(allStations, window: window, now: now)
    }

    // MARK: - Pure helpers

    /// Groups reports by the other station (the receiver when they heard
    /// us, the sender when we heard them): best SNR, latest time, distance.
    static func group(
        _ reports: [ReceptionReport],
        myLocator: String,
        direction: PropagationDirection = .heardMe,
        now: Date = Date()
    ) -> [HeardMeStation] {
        let myCoordinate = MaidenheadGrid.center(for: myLocator)
        var byReceiver: [String: [ReceptionReport]] = [:]
        for report in reports {
            byReceiver[report.remoteCallsign(direction), default: []].append(report)
        }

        var stations: [HeardMeStation] = []
        stations.reserveCapacity(byReceiver.count)
        for (callsign, rows) in byReceiver {
            // Use the most recent grid (portable receivers move). A receiver
            // that never sent one cannot go on the map.
            guard let latest = rows.max(by: { $0.flowStart < $1.flowStart }),
                  let located = rows.filter({ $0.remoteLocator(direction) != nil }).max(by: { $0.flowStart < $1.flowStart }),
                  let locator = located.remoteLocator(direction),
                  let center = MaidenheadGrid.center(for: locator) else { continue }
            let distance = myCoordinate.map { distanceBetween($0, center) / 1000 }
            stations.append(HeardMeStation(
                callsign: callsign,
                locator: locator,
                latitude: center.latitude,
                longitude: center.longitude,
                bestSNR: rows.compactMap(\.snr).max(),
                lastHeard: latest.flowStart,
                distanceKm: distance,
                reportCount: rows.count
            ))
        }

        stations.sort { a, b in
            switch (a.distanceKm, b.distanceKm) {
            case let (da?, db?) where da != db: return da < db
            case (nil, _?): return false
            case (_?, nil): return true
            default: return a.callsign < b.callsign
            }
        }
        return Array(stations.prefix(maxStations))
    }

    /// Whether the map is showing the heard-me layer with stations on it,
    /// which is when `heard_me` / `shown` is sent (once per session).
    nonisolated static func isLayerShown(
        flagEnabled: Bool,
        layerOn: Bool,
        mapActive: Bool,
        stationCount: Int
    ) -> Bool {
        flagEnabled && layerOn && mapActive && stationCount > 0
    }

    static func filter(_ stations: [HeardMeStation], window: HeardMeWindow, now: Date) -> [HeardMeStation] {
        let cutoff = now.addingTimeInterval(-window.seconds)
        return stations.filter { $0.lastHeard >= cutoff }
    }

    /// What the list shows when a query fails. Never the raw error text.
    static func message(for error: Error) -> String {
        switch error {
        case PSKReporterRetrieveError.rateLimited:
            return String(localized: "PSK Reporter is busy, trying again later")
        case PSKReporterRetrieveError.noCallsign:
            return String(localized: "Set your callsign to see who hears you")
        case let urlError as URLError where Self.offlineCodes.contains(urlError.code):
            return String(localized: "No internet connection")
        default:
            return String(localized: "Could not reach PSK Reporter, try again later")
        }
    }

    private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff,
    ]

    static func format(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// The last successful query, kept in Caches so a relaunch shows it at once.
struct HeardMeCache: Codable, Equatable, Sendable {
    var callsign: String
    var myLocator: String
    var fetchedAt: Date
    var reports: [ReceptionReport]

    /// Reads the cache, dropping reports older than the query window. Nil
    /// when there is none, it cannot be read, or nothing in it is recent.
    static func load(from url: URL, now: Date) -> HeardMeCache? {
        guard let data = try? Data(contentsOf: url),
              var cache = try? JSONDecoder().decode(HeardMeCache.self, from: data) else { return nil }
        let cutoff = now.addingTimeInterval(-HeardMeWindow.twentyFourHours.seconds)
        cache.reports.removeAll { $0.flowStart < cutoff }
        return cache.reports.isEmpty ? nil : cache
    }

    func save(to url: URL) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
