//
//  LogbookTableView.swift
//  ft_ham
//
//  Created by Pablo Turrion on 15/11/26.
//

import SwiftUI

// MARK: - Sort keys

/// Values the logbook table sorts by. `KeyPathComparator` needs a
/// `Comparable` value, so optionals get a plain fallback here.
extension LogEntry {
    var countrySortKey: String { country ?? "" }
    var frequencySortKey: Double { frequencyHz ?? 0 }
    var activationSortKey: String { mySigInfo ?? "" }

    /// Band by wavelength, so 160m sorts after 10m and 70cm before 2m,
    /// instead of the alphabetical "10m, 160m, 20m".
    var bandSortKey: Double { Self.wavelengthMeters(band) }

    static func wavelengthMeters(_ band: String) -> Double {
        let lower = band.lowercased().trimmingCharacters(in: .whitespaces)
        let digits = lower.prefix { $0.isNumber || $0 == "." }
        guard let value = Double(digits) else { return .greatestFiniteMagnitude }
        if lower.hasSuffix("mm") { return value / 1000 }
        if lower.hasSuffix("cm") { return value / 100 }
        return value
    }
}

// MARK: - Table

/// The logbook as a desktop table on a Mac: sortable columns, multiple
/// selection, double-click to edit and a context menu. iPhone and iPad keep
/// the expandable list.
struct LogbookTableView: View {
    let entries: [LogEntry]
    let displayLocalTime: Bool
    @Binding var selection: Set<UUID>
    let onEdit: (LogEntry) -> Void
    let onDelete: (LogEntry) -> Void
    let onDeleteSelection: () -> Void
    let onExportSelection: () -> Void
    let onActivationTap: (String) -> Void

    @State private var sortOrder = [KeyPathComparator(\LogEntry.date, order: .reverse)]

    var body: some View {
        Table(entries.sorted(using: sortOrder), selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Date", value: \.date) { entry in
                Text(verbatim: LogbookRowFormatters.dateString(from: entry.date, local: displayLocalTime)
                     + "  " + LogbookRowFormatters.timeString(from: entry.date, local: displayLocalTime))
                    .monospacedDigit()
            }
            .width(min: 150, ideal: 190)

            TableColumn("Callsign", value: \.callsign) { entry in
                Text(verbatim: entry.callsign)
                    .fontWeight(.semibold)
            }
            .width(min: 80, ideal: 100)

            TableColumn("Band", value: \.bandSortKey) { entry in
                Text(verbatim: entry.band)
            }
            .width(min: 44, ideal: 56)

            TableColumn("Mode", value: \.mode) { entry in
                Text(verbatim: entry.mode)
            }
            .width(min: 44, ideal: 56)

            TableColumn("Frequency (MHz)", value: \.frequencySortKey) { entry in
                Text(verbatim: Self.frequencyText(entry.frequencyHz))
                    .monospacedDigit()
            }
            .width(min: 80, ideal: 110)

            TableColumn("RST Sent", value: \.rstSent) { entry in
                Text(verbatim: entry.rstSent).monospacedDigit()
            }
            .width(min: 44, ideal: 64)

            TableColumn("RST Rcvd", value: \.rstRcvd) { entry in
                Text(verbatim: entry.rstRcvd).monospacedDigit()
            }
            .width(min: 44, ideal: 64)

            TableColumn("Grid", value: \.grid) { entry in
                Text(verbatim: entry.grid)
            }
            .width(min: 50, ideal: 64)

            TableColumn("Country", value: \.countrySortKey) { entry in
                Text(verbatim: [entry.flag, entry.country].compactMap { $0 }.joined(separator: " "))
                    .lineLimit(1)
            }
            .width(min: 90, ideal: 160)

            TableColumn("Activation", value: \.activationSortKey) { entry in
                if let reference = entry.mySigInfo, !reference.isEmpty {
                    Button {
                        onActivationTap(reference)
                    } label: {
                        Text(verbatim: reference)
                    }
                    .buttonStyle(.borderless)
                    .help(Text("Show only this activation"))
                }
            }
            .width(min: 70, ideal: 100)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            menu(for: ids)
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first, let entry = entry(id) {
                onEdit(entry)
            }
        }
        .onAppear {
            UsageAnalytics.shared.recordActionOncePerSession(.macLogbookTable, .opened)
        }
    }

    @ViewBuilder
    private func menu(for ids: Set<UUID>) -> some View {
        if ids.count == 1, let id = ids.first, let entry = entry(id) {
            Button {
                onEdit(entry)
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            Divider()
            Button(role: .destructive) {
                onDelete(entry)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        } else if ids.count > 1 {
            Button {
                selection = ids
                onExportSelection()
            } label: {
                Label("Export Selection", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive) {
                selection = ids
                onDeleteSelection()
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func entry(_ id: UUID) -> LogEntry? {
        entries.first { $0.id == id }
    }

    /// "14.074000" style, or a dash when the QSO has no frequency.
    static func frequencyText(_ hertz: Double?) -> String {
        guard let hertz, hertz > 0 else { return "–" }
        return String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), hertz / 1_000_000)
    }
}
