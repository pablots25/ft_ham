//
//  LogbookDetailPanel.swift
//  ft_ham
//
//  Created by Pablo Turrion on 16/11/26.
//

import MapKit
import SwiftUI

/// The panel next to the Mac logbook table: everything about the selected
/// QSO, its grid on a map, and the edit and QRZ.com buttons.
struct LogbookDetailPanel: View {
    let entry: LogEntry?
    let status: NeededStatus
    let onEdit: (LogEntry) -> Void
    let onOpenQRZ: (LogEntry) -> Void

    var body: some View {
        if let entry {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    header(entry)
                    fields(entry)
                    map(entry)
                    HStack {
                        Button("Edit") { onEdit(entry) }
                        Button("Open in QRZ.com") { onOpenQRZ(entry) }
                    }
                    .buttonStyle(.bordered)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            Text("Select a QSO to see its details")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ entry: LogEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: entry.callsign)
                .font(.title2.weight(.semibold))
                .textSelection(.enabled)
            Text(verbatim: [entry.flag, entry.country].compactMap { $0 }.joined(separator: " "))
                .foregroundStyle(.secondary)
            NeededBadgeView(status: status, style: .full)
        }
    }

    private func fields(_ entry: LogEntry) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            row("UTC", Self.dateText(entry.date, local: false))
            row("Local", Self.dateText(entry.date, local: true))
            row("Band", entry.band)
            row("Mode", entry.mode)
            row("Frequency (MHz)", LogbookTableView.frequencyText(entry.frequencyHz))
            row("RST Sent", entry.rstSent)
            row("RST Rcvd", entry.rstRcvd)
            row("Grid", entry.grid)
            row("Station Callsign", entry.stationCallsign ?? "")
            row("CQ Modifier", entry.cqModifier ?? "")
            row("Activation", entry.mySigInfo ?? "")
        }
        .font(.callout)
    }

    @ViewBuilder
    private func row(_ label: LocalizedStringKey, _ value: String) -> some View {
        if !value.trimmingCharacters(in: .whitespaces).isEmpty {
            GridRow {
                Text(label).foregroundStyle(.secondary)
                Text(verbatim: value)
                    .monospacedDigit()
                    .textSelection(.enabled)
            }
        }
    }

    private func map(_ entry: LogEntry) -> some View {
        LogbookGridMap(entry: entry, isInteractive: true)
            .frame(height: 170)
    }

    // MARK: Values

    static func dateText(_ date: Date, local: Bool) -> String {
        LogbookRowFormatters.dateString(from: date, local: local)
            + "  " + LogbookRowFormatters.timeString(from: date, local: local)
    }

    /// Whether the QSO has a grid that can be placed on a map.
    static func hasMap(_ entry: LogEntry) -> Bool {
        coordinate(of: entry.grid) != nil
    }

    /// The center of the QSO's grid, or `nil` for an empty or invalid grid.
    static func coordinate(of grid: String) -> CLLocationCoordinate2D? {
        guard let point = StatisticsEngine.gridToCoordinate(grid.trimmingCharacters(in: .whitespaces)) else { return nil }
        return CLLocationCoordinate2D(latitude: point.lat, longitude: point.lon)
    }

    /// Wide enough to place the grid in its part of the world.
    static func region(around coordinate: CLLocationCoordinate2D) -> MKCoordinateRegion {
        MKCoordinateRegion(center: coordinate, span: MKCoordinateSpan(latitudeDelta: 20, longitudeDelta: 30))
    }
}

/// The QSO's grid on a small map. Shows nothing for a QSO without a valid
/// grid, or before iOS 17. In a list row it is not interactive, so it does
/// not take the scroll and the tap away from the row.
struct LogbookGridMap: View {
    let entry: LogEntry
    let isInteractive: Bool

    var body: some View {
        if #available(iOS 17.0, *), let coordinate = LogbookDetailPanel.coordinate(of: entry.grid) {
            Map(
                initialPosition: .region(LogbookDetailPanel.region(around: coordinate)),
                interactionModes: isInteractive ? [.pan, .zoom] : []
            ) {
                Marker(entry.callsign, coordinate: coordinate)
            }
            .mapBaseStyle()
            .id(entry.id)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .allowsHitTesting(isInteractive)
            .accessibilityLabel(Text("Map"))
        }
    }
}
