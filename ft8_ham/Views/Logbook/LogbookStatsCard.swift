//
//  LogbookStatsCard.swift
//  ft_ham
//
//  Created by Pablo Turrion on 28/11/26.
//

import SwiftUI

// MARK: - Policy

/// The decisions behind the statistics card at the top of the logbook, kept
/// out of the view so they can be unit tested.
enum LogbookStatsCardPolicy {

    /// Where a tap on the card leads.
    enum Destination: Equatable {
        /// The Statistics screen.
        case statistics
        /// The Premium paywall, for free users.
        case paywall
    }

    /// `source` of the Statistics `opened` event for each way in.
    enum UsageSource {
        static let card = "logbook_card"
        static let toolbar = "toolbar"
    }

    /// Paywall attribution for a free user's tap on the card, kept apart
    /// from the paywall the overflow menu opens.
    static let paywallSource = PaywallSource.screen("statistics_card")

    /// The card shows when the flag is on and there are QSOs to summarize.
    /// It steps aside while the operator selects rows.
    static func isVisible(flagEnabled: Bool, isSelecting: Bool, hasEntries: Bool) -> Bool {
        flagEnabled && !isSelecting && hasEntries
    }

    static func destination(isPremium: Bool) -> Destination {
        isPremium ? .statistics : .paywall
    }
}

// MARK: - View

/// A compact summary of the whole logbook (QSOs, DXCC, grids, today) that
/// opens Statistics. Free users see the same numbers with a Premium badge,
/// so they learn that Statistics exist.
struct LogbookStatsCard: View {
    let summary: LogbookInsights.Summary
    let isLocked: Bool
    let onTap: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 10) {
                header
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    metric(value: summary.total, label: "QSOs")
                    metric(value: summary.countries, label: "DXCC")
                    metric(value: summary.grids, label: "Grids")
                    metric(value: summary.today, label: "Today")
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(uiColor: .secondarySystemBackground))
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Statistics"))
        .accessibilityValue(Text("\(summary.total) QSOs, \(summary.countries) DXCC, \(summary.grids) grids, \(summary.today) today"))
        .accessibilityHint(Text(isLocked ? "Statistics require Premium" : "Opens Statistics"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("logbook_stats_card")
    }

    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 2 : 4
        return Array(repeating: GridItem(.flexible(), alignment: .leading), count: count)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Label("Statistics", systemImage: "chart.bar.xaxis")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Spacer(minLength: 8)
            if isLocked {
                Label("Premium", systemImage: "lock.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else {
                Text("See All")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
    }

    private func metric(value: Int, label: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value, format: .number)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}

#Preview("Stats card") {
    VStack(spacing: 16) {
        LogbookStatsCard(
            summary: .init(total: 1_284, shown: 1_284, countries: 97, grids: 412, today: 6),
            isLocked: false,
            onTap: {}
        )
        LogbookStatsCard(
            summary: .init(total: 42, shown: 42, countries: 12, grids: 30, today: 0),
            isLocked: true,
            onTap: {}
        )
    }
    .padding()
    .background(Color(uiColor: .systemBackground))
}
