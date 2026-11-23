//
//  StatisticsQSOListView.swift
//  ft_ham
//
//  The QSOs behind a value tapped in the Statistics dashboard (a band, a
//  country, an hour…). Reads the live logbook, so an edit made here shows
//  up in the Logbook and the other way round.
//

import SwiftUI

struct StatisticsQSOListView: View {
    let title: String
    let qsoIDs: [UUID]

    @EnvironmentObject private var viewModel: FT8ViewModel
    @AppStorage("logbookTimeDisplayLocal") private var displayLocalTime: Bool = false
    @State private var expandedIDs: Set<UUID> = []
    @State private var editingEntry: LogEntry?

    var body: some View {
        let entries = Self.entries(for: qsoIDs, in: viewModel.qsoList)
        List {
            ForEach(entries) { entry in
                LogbookRowCell(
                    entry: entry,
                    isExpanded: expandedIDs.contains(entry.id),
                    displayLocalTime: displayLocalTime,
                    onTap: {
                        withAnimation(.easeInOut(duration: 0.25)) {
                            if expandedIDs.contains(entry.id) {
                                expandedIDs.remove(entry.id)
                            } else {
                                expandedIDs.insert(entry.id)
                            }
                        }
                    },
                    onEdit: { editingEntry = entry }
                )
            }
        }
        .listStyle(.plain)
        .overlay {
            if entries.isEmpty {
                Text("No QSOs")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack(spacing: 0) {
                    Text(title).font(.headline).lineLimit(1)
                    Text("\(entries.count) QSOs")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .sheet(item: $editingEntry) { entry in
            QSOEditView(entry: entry) { updated in
                if let idx = viewModel.qsoList.firstIndex(where: { $0.id == updated.id }) {
                    viewModel.qsoList[idx] = updated
                    UsageAnalytics.shared.recordAction(.qsoEdit, .completed)
                }
            }
        }
        .trackScreen(.statisticsQSOs)
    }

    /// Entries in `qsoIDs` order (newest first, as the dashboard sends them).
    /// IDs deleted from the log since the tap are skipped.
    static func entries(for ids: [UUID], in log: [LogEntry]) -> [LogEntry] {
        let byID = Dictionary(log.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }
}
