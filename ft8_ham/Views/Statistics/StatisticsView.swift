//
//  StatisticsView.swift
//  ft_ham
//
//  Wrapper that bridges LogEntry → StatisticsQSO and delegates
//  to FTHamPremium's Statistics screens.
//

import SwiftUI

#if canImport(FTHamPremium)
import FTHamPremium

struct StatisticsView: View {
    private let entries: [LogEntry]
    private let myGrid: String
    /// How the screen was opened, sent as `source` on the `opened` event.
    private let source: String?

    @ObservedObject private var flags = FeatureFlagManager.shared
    @State private var drillDown: StatsDrillDownRequest?
    @State private var showDrillDown = false

    init(entries: [LogEntry], myGrid: String = "", source: String? = nil) {
        self.entries = entries
        self.myGrid = myGrid
        self.source = source
    }

    var body: some View {
        content
            .onAppear { UsageAnalytics.shared.recordAction(.statistics, .opened, source: source) }
            .trackScreen(.statistics)
    }

    @ViewBuilder
    private var content: some View {
        if flags.isEnabled(.enableStatisticsV2) {
            FTHamPremium.StatisticsDashboardView(
                loadEntries: { [entries] in entries.map { $0.toStatisticsQSO() } },
                myGrid: myGrid,
                onShowQSOs: { request in
                    drillDown = request
                    showDrillDown = true
                },
                onEvent: { StatisticsAnalytics.record($0) }
            )
            .navigationDestination(isPresented: $showDrillDown) {
                if let drillDown {
                    StatisticsQSOListView(title: drillDown.title, qsoIDs: drillDown.qsoIDs)
                }
            }
        } else {
            FTHamPremium.StatisticsView(
                entries: entries.map { $0.toStatisticsQSO() },
                myGrid: myGrid
            )
        }
    }
}

/// Maps the dashboard's interactions onto the existing `feature_action`
/// event. Only kinds and tab names are sent, never the tapped value.
enum StatisticsAnalytics {
    @MainActor
    static func record(_ event: StatisticsUIEvent, analytics: UsageAnalytics? = nil) {
        let analytics = analytics ?? .shared
        switch event {
        case .tabSelected(let tab):
            analytics.recordActionOncePerSession(.statistics, .selected, source: "tab_\(tab)")
        case .periodSelected:
            analytics.recordAction(.statistics, .filtered, source: "period")
        case .filterApplied(let kind):
            analytics.recordAction(.statistics, .filtered, source: kind)
        case .filtersCleared:
            analytics.recordAction(.statistics, .cleared, source: "filters")
        case .valueSelected(let kind):
            analytics.recordActionOncePerSession(.statistics, .selected, source: kind)
        case .drillDownOpened(let kind):
            analytics.recordAction(.statistics, .used, source: "show_qsos_\(kind)")
        case .mapLayerToggled(let layer):
            analytics.recordAction(.statistics, .configured, source: "map_\(layer)")
        case .mapColorModeSelected(let mode):
            analytics.recordAction(.statistics, .configured, source: "map_color_\(mode)")
        case .summaryShared:
            analytics.recordAction(.statistics, .shared, source: "summary")
        case .chartShared(let section):
            analytics.recordAction(.statistics, .shared, source: "chart_\(section)")
        }
    }
}

extension LogEntry {
    func toStatisticsQSO() -> StatisticsQSO {
        let countryLocation = Self.statisticsCountryLocation(for: callsign)
        return StatisticsQSO(
            id: id,
            callsign: callsign,
            grid: grid,
            date: date,
            frequencyHz: frequencyHz,
            mode: mode,
            band: band,
            rstSent: rstSent,
            rstRcvd: rstRcvd,
            stationCallsign: stationCallsign,
            cqModifier: cqModifier,
            mySigInfo: mySigInfo,
            country: country,
            flag: flag,
            confirmedLoTW: lotwStatus == .confirmed,
            confirmedQRZ: qrzStatus == .confirmed,
            countryLatitude: countryLocation?.latitude,
            countryLongitude: countryLocation?.longitude
        )
    }

    /// Country (DXCC entity) location for the Statistics map, east-positive.
    /// cty.dat stores longitude west-positive; `Coordinates` already flips it.
    static func statisticsCountryLocation(for callsign: String) -> (latitude: Double, longitude: Double)? {
        guard let coordinates = CountryResolver.countryAndCoordinates(for: callsign).coordinates else { return nil }
        return (coordinates.lat, coordinates.lon)
    }
}
#else
struct StatisticsView: View {
    init(entries: [LogEntry], myGrid: String = "", source: String? = nil) {}

    var body: some View {
        StatisticsViewStub()
            .trackScreen(.statistics)
    }
}
#endif
