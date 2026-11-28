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

// MARK: - Insights

/// What the logbook table derives from the entries: which QSOs were a first,
/// the summary line, and small values for its menu, drag and analytics.
enum LogbookInsights {
    /// The QSOs that were the first with their country or their grid.
    struct Firsts: Equatable {
        var dxcc: Set<UUID> = []
        var grids: Set<UUID> = []

        func status(for id: UUID) -> NeededStatus {
            var status: NeededStatus = []
            if dxcc.contains(id) { status.insert(.dxcc) }
            if grids.contains(id) { status.insert(.grid) }
            return status
        }
    }

    /// The four-character grid square, or `nil` when the entry has none.
    static func gridSquare(_ grid: String) -> String? {
        let square = grid.trimmingCharacters(in: .whitespaces).uppercased().prefix(4)
        return square.count == 4 ? String(square) : nil
    }

    /// The earliest QSO with each country and with each grid square.
    static func firsts(in entries: [LogEntry]) -> Firsts {
        var firstByCountry: [String: LogEntry] = [:]
        var firstByGrid: [String: LogEntry] = [:]
        for entry in entries {
            if let country = entry.country, !country.isEmpty,
               firstByCountry[country].map({ entry.date < $0.date }) ?? true {
                firstByCountry[country] = entry
            }
            if let square = gridSquare(entry.grid),
               firstByGrid[square].map({ entry.date < $0.date }) ?? true {
                firstByGrid[square] = entry
            }
        }
        return Firsts(
            dxcc: Set(firstByCountry.values.map(\.id)),
            grids: Set(firstByGrid.values.map(\.id))
        )
    }

    struct Summary: Equatable {
        var total = 0
        var shown = 0
        var countries = 0
        var grids = 0
        var today = 0
    }

    /// Totals for the line under the table. "Today" is the UTC day.
    static func summary(all: [LogEntry], shown: Int, now: Date = Date()) -> Summary {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return Summary(
            total: all.count,
            shown: shown,
            countries: Set(all.compactMap { $0.country?.isEmpty == false ? $0.country : nil }).count,
            grids: Set(all.compactMap { gridSquare($0.grid) }).count,
            today: all.filter { calendar.isDate($0.date, inSameDayAs: now) }.count
        )
    }

    /// The time for the table's time column. The header already says UTC
    /// or Local, so the " UTC" suffix is left out.
    static func timeText(_ date: Date, local: Bool) -> String {
        LogbookRowFormatters.timeString(from: date, local: local)
            .replacingOccurrences(of: " UTC", with: "")
    }

    /// Width of the detail panel next to the table until the operator
    /// drags its edge.
    static let defaultDetailPanelWidth: CGFloat = 420
    static let minDetailPanelWidth: CGFloat = 280

    /// Minimum widths of the table columns, in column order. The panel can
    /// only grow into the room the table does not need.
    static let tableColumnMinWidths: [CGFloat] = [104, 80, 80, 50, 50, 124, 72, 72, 70, 120, 80]
    /// Room the table needs besides its columns: cell padding, the space
    /// between columns and insets. Measured on a Mac: below this the table
    /// centers its columns and cuts the first and the last.
    static let tableChromeWidth: CGFloat = 120
    /// Width of the drag handle between the table and the panel.
    static let resizeHandleWidth: CGFloat = 11

    /// The narrowest the table can be with every column at its minimum.
    static var minTableWidth: CGFloat {
        tableColumnMinWidths.reduce(0, +) + tableChromeWidth
    }

    /// The width the table is laid out in: the room it has, or its
    /// minimum width when that is more, and then it scrolls sideways.
    static func tableContentWidth(available: CGFloat) -> CGFloat {
        max(available, minTableWidth)
    }

    /// The panel width the operator asked for, kept between its minimum and
    /// the room the table leaves at its minimum width.
    static func detailPanelWidth(_ wanted: CGFloat, available: CGFloat) -> CGFloat {
        let upper = max(minDetailPanelWidth, available - minTableWidth - resizeHandleWidth)
        return min(max(wanted, minDetailPanelWidth), upper)
    }

    /// The callsign's page on QRZ.com.
    static func qrzURL(callsign: String) -> URL? {
        let call = callsign.trimmingCharacters(in: .whitespaces).uppercased()
        var allowed = CharacterSet.alphanumerics
        allowed.insert("-")
        guard !call.isEmpty,
              let encoded = call.addingPercentEncoding(withAllowedCharacters: allowed)
        else { return nil }
        return URL(string: "https://www.qrz.com/db/" + encoded)
    }

    /// Opens the callsign's page on QRZ.com.
    @MainActor
    static func openQRZ(callsign: String) {
        guard let url = qrzURL(callsign: callsign) else { return }
        UsageAnalytics.shared.recordAction(.logbook, .opened, source: UsageSource.qrz)
        UIApplication.shared.open(url)
    }

    /// The QSOs a drag carries: the whole selection when the dragged row is
    /// part of it, only that row otherwise.
    static func dragEntries(dragged: LogEntry, selection: Set<UUID>, entries: [LogEntry]) -> [LogEntry] {
        guard selection.contains(dragged.id), selection.count > 1 else { return [dragged] }
        return entries.filter { selection.contains($0.id) }
    }

    /// `source` values of the table's usage events.
    enum UsageSource {
        static let qrz = "qrz"
        static let dragExport = "drag_export"
        static let callsignFilter = "callsign"
        static func time(local: Bool) -> String { local ? "time_local" : "time_utc" }
        static func details(shown: Bool) -> String { shown ? "details_shown" : "details_hidden" }
    }
}

// MARK: - Table

/// The logbook as a desktop table on a Mac: sortable columns, multiple
/// selection, a context menu, keyboard shortcuts, drag
/// to export, a summary line and a detail panel. iPhone and iPad keep the
/// expandable list.
struct LogbookTableView: View {
    /// The QSOs shown, after search and filters.
    let entries: [LogEntry]
    /// The whole logbook, for the summary.
    let allEntries: [LogEntry]
    /// The "first" badges, worked out by the logbook with its filtered list.
    let firsts: LogbookInsights.Firsts
    @Binding var displayLocalTime: Bool
    @Binding var selection: Set<UUID>
    let onEdit: (LogEntry) -> Void
    let onDelete: (LogEntry) -> Void
    let onDeleteSelection: () -> Void
    let onExportSelection: () -> Void
    let onActivationTap: (String) -> Void
    /// Shows every QSO with this callsign.
    let onShowCallsign: (String) -> Void
    /// Moves the keyboard to the search field.
    let onFocusSearch: () -> Void
    /// Writes the QSOs to an ADIF file for a drag.
    let adifFile: ([LogEntry]) -> URL?

    @State private var sortOrder = [KeyPathComparator(\LogEntry.date, order: .reverse)]
    @AppStorage("macLogbookShowsDetails") private var showsDetails = true
    @AppStorage("macLogbookDetailWidth") private var detailWidth = Double(LogbookInsights.defaultDetailPanelWidth)
    /// The panel width when a drag of its edge began.
    @State private var dragStartWidth: CGFloat?
    @State private var isHoveringHandle = false

    var body: some View {
        let sorted = entries.sorted(using: sortOrder)

        VStack(spacing: 0) {
            GeometryReader { geometry in
                HStack(spacing: 0) {
                    horizontallyScrolling(table(sorted, firsts: firsts))
                    if showsDetails {
                        resizeHandle(available: geometry.size.width)
                        LogbookDetailPanel(
                            entry: selectedEntry,
                            status: selectedEntry.map { firsts.status(for: $0.id) } ?? [],
                            onEdit: onEdit,
                            onOpenQRZ: openQRZ
                        )
                        .frame(width: LogbookInsights.detailPanelWidth(detailWidth, available: geometry.size.width))
                    }
                }
            }
            Divider()
            summaryBar
        }
        .background(keyboardShortcuts)
        .onAppear {
            UsageAnalytics.shared.recordActionOncePerSession(.macLogbookTable, .opened)
        }
    }

    private func table(_ sorted: [LogEntry], firsts: LogbookInsights.Firsts) -> some View {
        Table(of: LogEntry.self, selection: $selection, sortOrder: $sortOrder) {
            // Only minimum widths: the table shares the room left by the
            // detail panel evenly between the columns.
            // More than ten columns need groups.
            Group {
                // Date and time in their own columns: together they were cut
                // whenever the columns were narrow.
                TableColumn("Date", value: \LogEntry.date) { entry in
                    Text(verbatim: LogbookRowFormatters.dateString(from: entry.date, local: displayLocalTime))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .width(min: LogbookInsights.tableColumnMinWidths[0])

                TableColumn(displayLocalTime ? "Time (Local)" : "Time (UTC)", value: \LogEntry.date) { entry in
                    Text(verbatim: LogbookInsights.timeText(entry.date, local: displayLocalTime))
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .width(min: LogbookInsights.tableColumnMinWidths[1])

                TableColumn("Callsign", value: \LogEntry.callsign) { entry in
                    Text(verbatim: entry.callsign)
                        .fontWeight(.semibold)
                }
                .width(min: LogbookInsights.tableColumnMinWidths[2])

                TableColumn("Band", value: \LogEntry.bandSortKey) { entry in
                    Text(verbatim: entry.band)
                }
                .width(min: LogbookInsights.tableColumnMinWidths[3])

                TableColumn("Mode", value: \LogEntry.mode) { entry in
                    Text(verbatim: entry.mode)
                }
                .width(min: LogbookInsights.tableColumnMinWidths[4])
            }

            Group {
                TableColumn("Frequency (MHz)", value: \LogEntry.frequencySortKey) { entry in
                    Text(verbatim: Self.frequencyText(entry.frequencyHz))
                        .monospacedDigit()
                }
                .width(min: LogbookInsights.tableColumnMinWidths[5])

                TableColumn("RST Sent", value: \LogEntry.rstSent) { entry in
                    Text(verbatim: entry.rstSent).monospacedDigit()
                }
                .width(min: LogbookInsights.tableColumnMinWidths[6])

                TableColumn("RST Rcvd", value: \LogEntry.rstRcvd) { entry in
                    Text(verbatim: entry.rstRcvd).monospacedDigit()
                }
                .width(min: LogbookInsights.tableColumnMinWidths[7])

                TableColumn("Grid", value: \LogEntry.grid) { entry in
                    HStack(spacing: 4) {
                        Text(verbatim: entry.grid)
                        if firsts.grids.contains(entry.id) {
                            NeededBadgeView(status: .grid, style: .initial)
                                .fixedSize()
                        }
                    }
                }
                .width(min: LogbookInsights.tableColumnMinWidths[8])

                TableColumn("Country", value: \LogEntry.countrySortKey) { entry in
                    HStack(spacing: 4) {
                        Text(verbatim: [entry.flag, entry.country].compactMap { $0 }.joined(separator: " "))
                            .lineLimit(1)
                        if firsts.dxcc.contains(entry.id) {
                            NeededBadgeView(status: .dxcc, style: .initial)
                                .fixedSize()
                        }
                    }
                }
                .width(min: LogbookInsights.tableColumnMinWidths[9])

                TableColumn("Activation", value: \LogEntry.activationSortKey) { entry in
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
                .width(min: LogbookInsights.tableColumnMinWidths[10])
            }
        } rows: {
            ForEach(sorted) { entry in
                TableRow(entry)
                    .itemProvider { dragProvider(for: entry) }
            }
        }
        // No primary action: in an iPad app on a Mac it fires on a single
        // click, which opened the editor instead of selecting the row.
        // Editing is Return, the context menu or the detail panel.
        .contextMenu(forSelectionType: UUID.self) { ids in
            menu(for: ids)
        }
    }

    /// Scrolls the table sideways when its columns do not fit, instead of
    /// cutting the first and last columns. When they fit, the columns share
    /// the width and nothing scrolls.
    private func horizontallyScrolling<Content: View>(_ table: Content) -> some View {
        GeometryReader { proxy in
            ScrollView(.horizontal) {
                table
                    .frame(
                        width: LogbookInsights.tableContentWidth(available: proxy.size.width),
                        height: proxy.size.height
                    )
            }
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        }
    }

    /// The edge between the table and the detail panel. Dragging it
    /// resizes the panel, and the width is kept.
    private func resizeHandle(available: CGFloat) -> some View {
        Rectangle()
            .fill(isHoveringHandle || dragStartWidth != nil ? Color.accentColor : Color(.separator))
            .frame(width: isHoveringHandle || dragStartWidth != nil ? 3 : 1)
            .frame(width: LogbookInsights.resizeHandleWidth)
            .contentShape(Rectangle())
            .onHover { isHoveringHandle = $0 }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { value in
                        let start = dragStartWidth
                            ?? LogbookInsights.detailPanelWidth(detailWidth, available: available)
                        dragStartWidth = start
                        detailWidth = LogbookInsights.detailPanelWidth(
                            start - value.translation.width, available: available
                        )
                    }
                    .onEnded { _ in dragStartWidth = nil }
            )
            .accessibilityHidden(true)
    }

    // MARK: Summary

    private var summaryBar: some View {
        let summary = LogbookInsights.summary(all: allEntries, shown: entries.count)
        return HStack(spacing: 14) {
            Text("QSOs: \(summary.total)")
            if summary.shown != summary.total {
                Text("Shown: \(summary.shown)")
            }
            Text("DXCC: \(summary.countries)")
            Text("Grids: \(summary.grids)")
            Text("Today: \(summary.today)")
            Spacer()
            Picker("Time", selection: Binding(
                get: { displayLocalTime },
                set: { newValue in
                    displayLocalTime = newValue
                    UsageAnalytics.shared.recordAction(
                        .macLogbookTable, .selected, source: LogbookInsights.UsageSource.time(local: newValue)
                    )
                }
            )) {
                Text("UTC").tag(false)
                Text("Local").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button {
                showsDetails.toggle()
                UsageAnalytics.shared.recordAction(
                    .macLogbookTable, .selected, source: LogbookInsights.UsageSource.details(shown: showsDetails)
                )
            } label: {
                Image(systemName: "sidebar.right")
            }
            .buttonStyle(.borderless)
            .help(Text(showsDetails ? "Hide Details" : "Show Details"))
            .accessibilityLabel(Text(showsDetails ? "Hide Details" : "Show Details"))
        }
        .font(.footnote)
        .monospacedDigit()
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    // MARK: Keyboard

    /// Delete, Return, Cmd-A and Cmd-F. They have no visible button, so they
    /// sit behind the table.
    private var keyboardShortcuts: some View {
        Group {
            Button("Delete") { deleteSelection() }
                .keyboardShortcut(.delete, modifiers: [])
                .disabled(selection.isEmpty)
            Button("Edit") { if let selectedEntry { onEdit(selectedEntry) } }
                .keyboardShortcut(.return, modifiers: [])
                .disabled(selectedEntry == nil)
            Button("Select All") { selection = Set(entries.map(\.id)) }
                .keyboardShortcut("a", modifiers: .command)
            Button("Search") { onFocusSearch() }
                .keyboardShortcut("f", modifiers: .command)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private func deleteSelection() {
        if let selectedEntry {
            onDelete(selectedEntry)
        } else if !selection.isEmpty {
            onDeleteSelection()
        }
    }

    // MARK: Menu

    @ViewBuilder
    private func menu(for ids: Set<UUID>) -> some View {
        if ids.count == 1, let id = ids.first, let entry = entry(id) {
            Button {
                onEdit(entry)
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            Divider()
            Button {
                openQRZ(entry)
            } label: {
                Label("Open in QRZ.com", systemImage: "safari")
            }
            Button {
                UIPasteboard.general.string = entry.callsign
            } label: {
                Label("Copy Callsign", systemImage: "doc.on.doc")
            }
            Button {
                UsageAnalytics.shared.recordAction(
                    .logbook, .filtered, source: LogbookInsights.UsageSource.callsignFilter
                )
                onShowCallsign(entry.callsign)
            } label: {
                Label("Show All QSOs with \(entry.callsign)", systemImage: "line.3.horizontal.decrease.circle")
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

    // MARK: Helpers

    private var selectedEntry: LogEntry? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return entry(id)
    }

    private func entry(_ id: UUID) -> LogEntry? {
        entries.first { $0.id == id }
    }

    private func openQRZ(_ entry: LogEntry) {
        LogbookInsights.openQRZ(callsign: entry.callsign)
    }

    /// The ADIF file for the dragged row, or for the selection it is part of.
    private func dragProvider(for entry: LogEntry) -> NSItemProvider? {
        let dragged = LogbookInsights.dragEntries(dragged: entry, selection: selection, entries: entries)
        guard let url = adifFile(dragged) else { return nil }
        UsageAnalytics.shared.recordAction(
            .macLogbookTable, .started, source: LogbookInsights.UsageSource.dragExport, count: dragged.count
        )
        return NSItemProvider(contentsOf: url)
    }

    /// "14.074000" style, or a dash when the QSO has no frequency.
    static func frequencyText(_ hertz: Double?) -> String {
        guard let hertz, hertz > 0 else { return "–" }
        return String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), hertz / 1_000_000)
    }
}
