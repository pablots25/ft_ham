//
//  StatisticsView.swift
//  ft_ham
//
//  Wrapper that bridges LogEntry → StatisticsQSO and delegates
//  to FTHamPremium.StatisticsView.
//

import SwiftUI

#if canImport(FTHamPremium)
import FTHamPremium

struct StatisticsView: View {
    private let entries: [LogEntry]
    private let myGrid: String
    /// How the screen was opened, sent as `source` on the `opened` event.
    private let source: String?

    init(entries: [LogEntry], myGrid: String = "", source: String? = nil) {
        self.entries = entries
        self.myGrid = myGrid
        self.source = source
    }

    var body: some View {
        FTHamPremium.StatisticsView(
            entries: entries.map { $0.toStatisticsQSO() },
            myGrid: myGrid
        )
        .onAppear { UsageAnalytics.shared.recordAction(.statistics, .opened, source: source) }
        .trackScreen(.statistics)
    }
}

private extension LogEntry {
    func toStatisticsQSO() -> StatisticsQSO {
        StatisticsQSO(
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
            flag: flag
        )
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
