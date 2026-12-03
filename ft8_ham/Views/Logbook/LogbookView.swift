//
//  LogbookView.swift
//  ft_ham
//
//  Created by Pablo Turrion on 1/1/26.
//

import SwiftUI

// MARK: - LogbookView

struct LogbookView: View {
    @EnvironmentObject var viewModel: FT8ViewModel
    @EnvironmentObject private var premiumManager: PremiumManager
    @ObservedObject private var flags = FeatureFlagManager.shared

    @AppStorage("logbookTimeDisplayLocal") private var displayLocalTime: Bool = false
    @State private var showingImportSheet = false
    @State private var searchText = ""
    /// Cmd-F in the Mac table moves the keyboard to the search field.
    @State private var isSearchPresented = false
    @State private var filteredQSOs: [LogEntry] = []
    @State private var editingEntry: LogEntry?
    @State private var lastImportResult: ImportResult?
    @State private var showImportResultAlert = false
    @State private var expandedIDs: Set<UUID> = []
    @State private var searchTask: Task<Void, Never>?

    // Delete confirmation
    @State private var pendingDeleteOffsets: IndexSet?
    @State private var showDeleteConfirmation = false

    // Undo
    @State private var recentlyDeletedEntries: [(entry: LogEntry, index: Int)] = []
    @State private var showUndoBanner = false
    @State private var undoDismissTask: Task<Void, Never>?

    // Date range filter
    @State private var filterStartDate: Date?
    @State private var filterEndDate: Date?
    @State private var showDateFilter = false

    // Batch selection
    @State private var isSelecting = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var showBatchDeleteConfirmation = false

    // Export & Clear
    @State private var showExportOptions = false
    @State private var showSelectionExport = false
    @State private var showClearLogbookAlert = false

    // Activation filter
    @State private var activationFilter: String? = nil
    /// `availableActivations` scans the whole logbook; cache it and refresh it
    /// together with the filtered list instead of computing it in `body`.
    @State private var cachedActivations: [(modifier: String, reference: String)] = []
    /// The "first DXCC / first grid" QSOs, worked out with the filtered list.
    /// Computing them in `body` walked the whole logbook every time the view
    /// model published, which it does on every decode.
    @State private var cachedFirsts = LogbookInsights.Firsts()

    // Statistics / Premium
    @State private var showStatistics = false
    @State private var showPremiumPaywall = false
    /// Totals for the statistics card, refreshed with the filtered list.
    @State private var cachedSummary = LogbookInsights.Summary()
    /// Attribution of the paywall sheet: the card or the overflow menu.
    @State private var paywallSource: PaywallSource = .feature(.statistics)

    // MARK: - Filtering

    private func applyFilter() {
        cachedActivations = availableActivations
        cachedFirsts = LogbookInsights.firsts(in: viewModel.qsoList)
        cachedSummary = LogbookInsights.summary(all: viewModel.qsoList, shown: viewModel.qsoList.count)
        var source = viewModel.sortedQSOList

        // Date range filter
        if let start = filterStartDate {
            source = source.filter { $0.date >= start }
        }
        if let end = filterEndDate {
            let endOfDay = Calendar.current.date(byAdding: .day, value: 1, to: end) ?? end
            source = source.filter { $0.date < endOfDay }
        }

        // Activation filter
        if let activation = activationFilter, !activation.isEmpty {
            source = source.filter { entry in
                guard let ref = entry.mySigInfo, !ref.isEmpty else { return false }
                return ref.uppercased() == activation.uppercased()
            }
        }

        guard !searchText.isEmpty else {
            filteredQSOs = source
            return
        }
        let q = searchText.lowercased()
        filteredQSOs = source.filter { matches($0, query: q) }
    }

    /// All unique activation references present in the logbook, sorted alphabetically.
    private var availableActivations: [(modifier: String, reference: String)] {
        var seen = Set<String>()
        var result: [(String, String)] = []
        for entry in viewModel.qsoList {
            guard let mod = entry.cqModifier, !mod.isEmpty,
                  let ref = entry.mySigInfo, !ref.isEmpty else { continue }
            let key = "\(mod):\(ref)"
            if seen.insert(key).inserted {
                result.append((mod, ref))
            }
        }
        return result.sorted { $0.0 + $0.1 < $1.0 + $1.1 }
    }

    private func matches(_ entry: LogEntry, query q: String) -> Bool {
        if entry.callsign.lowercased().contains(q) { return true }
        if entry.grid.lowercased().contains(q) { return true }
        if entry.country?.lowercased().contains(q) == true { return true }
        if entry.mode.lowercased().contains(q) { return true }
        if entry.band.lowercased().contains(q) { return true }
        return false
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                if RunningPlatform.isMac {
                    macTable
                } else {
                    entriesList
                }
            }
            .logbookSearchable(text: $searchText, isPresented: $isSearchPresented)
            .refreshable { applyFilter() }
            .onChange(of: searchText) { text in
                if !text.isEmpty {
                    UsageAnalytics.shared.recordActionOncePerSession(.logbook, .searched)
                }
                searchTask?.cancel()
                searchTask = Task {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    guard !Task.isCancelled else { return }
                    applyFilter()
                }
            }
            .onChange(of: viewModel.qsoList.count) { _ in applyFilter() }
            .onChange(of: viewModel.qsoList.first?.id) { _ in applyFilter() }
            .onAppear { applyFilter() }
            .overlay {
                if filteredQSOs.isEmpty {
                    if activationFilter != nil, !viewModel.qsoList.isEmpty {
                        VStack(spacing: 12) {
                            Spacer()
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 48))
                                .foregroundStyle(.secondary)
                            Text("No contacts for this activation")
                                .font(.title3)
                                .fontWeight(.medium)
                                .foregroundStyle(.secondary)
                            Button("Clear Filter") {
                                activationFilter = nil
                                applyFilter()
                            }
                            .buttonStyle(.bordered)
                            Spacer()
                        }
                        .padding()
                    } else if viewModel.qsoList.isEmpty {
                    VStack(spacing: 16) {
                        Spacer()
                        Image(systemName: "book.closed")
                            .font(.system(size: 48))
                            .foregroundStyle(.secondary)
                        Text("Empty Logbook")
                            .font(.title3)
                            .fontWeight(.medium)
                            .foregroundStyle(.secondary)
                        Text("Completed QSOs will appear here.\nYou can also import from an ADIF file.")
                            .font(.subheadline)
                            .foregroundStyle(.tertiary)
                            .multilineTextAlignment(.center)
                        Button {
                            showingImportSheet = true
                        } label: {
                            Label("Import ADIF", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.bordered)
                        Spacer()
                    }
                    .padding()
                    }
                }
            }
            .navigationTitle(isSelecting ? selectionTitle : "Logbook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if isSelecting {
                        HStack(spacing: 16) {
                            Button("Done") {
                                isSelecting = false
                                selectedIDs.removeAll()
                            }

                            Button {
                                if selectedIDs.count == filteredQSOs.count {
                                    selectedIDs.removeAll()
                                } else {
                                    selectedIDs = Set(filteredQSOs.map(\.id))
                                }
                            } label: {
                                Text(selectedIDs.count == filteredQSOs.count ? "Deselect All" : "Select All")
                                    .font(.subheadline)
                            }
                        }
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    if isSelecting {
                        Button {
                            showSelectionExport = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .disabled(selectedIDs.isEmpty)
                        .accessibilityLabel(Text("Export Selection"))
                    } else {
                        #if canImport(FTHamPremium)
                        if premiumManager.isPremiumUnlocked {
                            NavigationLink(destination: StatisticsView(
                                entries: viewModel.qsoList,
                                myGrid: viewModel.locator,
                                source: LogbookStatsCardPolicy.UsageSource.toolbar
                            )) {
                                Image(systemName: "chart.bar.xaxis")
                            }
                        }
                        #endif
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    if isSelecting {
                        EmptyView()
                    } else {
                        Button {
                            showExportOptions = true
                        } label: {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .disabled(viewModel.qsoList.isEmpty)
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    if isSelecting {
                        Button(role: .destructive) {
                            showBatchDeleteConfirmation = true
                        } label: {
                            Image(systemName: "trash")
                        }
                        .disabled(selectedIDs.isEmpty)
                    } else {
                        Button {
                            isSelecting = true
                        } label: {
                            Image(systemName: "checkmark.circle")
                        }
                        .disabled(viewModel.qsoList.isEmpty)
                    }
                }

                ToolbarItem(placement: .topBarTrailing) {
                    if isSelecting {
                        EmptyView()
                    } else {
                        Menu {
                            Button {
                                showingImportSheet = true
                            } label: {
                                Label("Import ADIF", systemImage: "square.and.arrow.down")
                            }

                            Divider()

                            Button {
                                displayLocalTime.toggle()
                            } label: {
                                Label(
                                    displayLocalTime ? "Switch to UTC" : "Switch to Local Time",
                                    systemImage: "clock"
                                )
                            }

                            Button {
                                showDateFilter = true
                            } label: {
                                Label("Filter by Date", systemImage: "calendar")
                            }

                            if !cachedActivations.isEmpty {
                                Menu {
                                    Button {
                                        activationFilter = nil
                                        applyFilter()
                                    } label: {
                                        Label("All contacts", systemImage: "list.bullet")
                                    }
                                    Divider()
                                    ForEach(cachedActivations, id: \.reference) { item in
                                        Button {
                                            activationFilter = item.reference
                                            applyFilter()
                                        } label: {
                                            Label(
                                                "\(item.modifier): \(item.reference)",
                                                systemImage: activationFilter == item.reference ? "checkmark" : "antenna.radiowaves.left.and.right"
                                            )
                                        }
                                    }
                                } label: {
                                    Label(
                                        "Filter by Activation",
                                        systemImage: activationFilter != nil ? "antenna.radiowaves.left.and.right.circle.fill" : "antenna.radiowaves.left.and.right.circle"
                                    )
                                }
                            }

                            #if canImport(FTHamPremium)
                            if !premiumManager.isPremiumUnlocked {
                                Divider()

                                Button {
                                    paywallSource = .feature(.statistics)
                                    showPremiumPaywall = true
                                } label: {
                                    Label("Statistics", systemImage: "chart.bar.xaxis")
                                }
                                .foregroundStyle(.secondary)
                            }
                            #endif

                            Divider()

                            Button(role: .destructive) {
                                showClearLogbookAlert = true
                            } label: {
                                Label("Clear Logbook", systemImage: "trash")
                            }
                            .disabled(viewModel.qsoList.isEmpty)
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }

            // Undo banner
            if showUndoBanner, !recentlyDeletedEntries.isEmpty {
                undoBanner
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .padding(.horizontal)
                    .padding(.bottom, 8)
            }
        }
        .sheet(
            isPresented: $showingImportSheet,
            onDismiss: { if lastImportResult != nil { showImportResultAlert = true } },
            content: {
                LogbookImportView(lastImportResult: $lastImportResult)
                    .environmentObject(viewModel)
            }
        )
        .sheet(item: $editingEntry) { entry in
            QSOEditView(entry: entry) { updated in
                if let idx = viewModel.qsoList.firstIndex(where: { $0.id == updated.id }) {
                    viewModel.qsoList[idx] = updated
                    UsageAnalytics.shared.recordAction(.qsoEdit, .completed)
                }
            }
        }
        .sheet(isPresented: $showDateFilter) {
            DateRangeFilterView(
                startDate: $filterStartDate,
                endDate: $filterEndDate,
                onApply: {
                    if filterStartDate != nil || filterEndDate != nil {
                        UsageAnalytics.shared.recordAction(.logbook, .filtered, source: "date")
                    }
                    applyFilter()
                }
            )
        }
        .alert("Import Complete", isPresented: $showImportResultAlert) {
            Button("OK") { lastImportResult = nil }
        } message: {
            if let result = lastImportResult {
                Text("\(result.imported) QSO(s) imported, \(result.skipped) skipped (duplicates).")
            }
        }
        .alert("Logbook Error", isPresented: Binding(
            get: { viewModel.logbookLoadError != nil },
            set: { if !$0 { viewModel.logbookLoadError = nil } }
        )) {
            if viewModel.logbookManager.hasBackup {
                Button("Restore Backup") { viewModel.restoreLogbookFromBackup() }
            }
            Button("Clear & Start Over", role: .destructive) { viewModel.clearLogbookAfterError() }
            Button("Cancel", role: .cancel) { viewModel.logbookLoadError = nil }
        } message: {
            Text(viewModel.logbookLoadError ?? "")
        }
        .alert("Delete QSO?", isPresented: $showDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                if let offsets = pendingDeleteOffsets {
                    deleteQSOs(at: offsets)
                    pendingDeleteOffsets = nil
                }
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteOffsets = nil
            }
        } message: {
            if let offsets = pendingDeleteOffsets {
                let count = offsets.count
                Text(count == 1
                     ? "This QSO will be permanently deleted."
                     : "\(count) QSOs will be permanently deleted.")
            }
        }
        .alert("Delete \(selectedIDs.count) QSO\(selectedIDs.count == 1 ? "" : "s")?", isPresented: $showBatchDeleteConfirmation) {
            Button("Delete", role: .destructive) { batchDelete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This action cannot be undone.")
        }
        .sheet(isPresented: $showPremiumPaywall) {
            PremiumPaywallView(source: paywallSource)
                .environmentObject(premiumManager)
        }
        .navigationDestination(isPresented: $showStatistics) {
            StatisticsView(
                entries: viewModel.qsoList,
                myGrid: viewModel.locator,
                source: LogbookStatsCardPolicy.UsageSource.card
            )
        }
        .sheet(isPresented: $showExportOptions) {
            ExportOptionsView()
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $showSelectionExport) {
            ExportOptionsView(preselectedEntries: selectedEntries)
                .environmentObject(viewModel)
        }
        .alert("Clear logbook?", isPresented: $showClearLogbookAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) {
                viewModel.clearLogbookConfirmed()
            }
        } message: {
            Text("This will permanently delete all QSOs.")
        }
    }

    // MARK: - Undo Banner

    private var undoBanner: some View {
        let count = recentlyDeletedEntries.count
        return HStack {
            Text(count == 1 ? "QSO deleted" : "\(count) QSOs deleted")
                .font(.subheadline)
            Spacer()
            Button("Undo") {
                undoDelete()
            }
            .fontWeight(.semibold)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Delete Confirmation

    private func confirmAndDeleteSingle(_ entry: LogEntry) {
        if let idx = filteredQSOs.firstIndex(where: { $0.id == entry.id }) {
            pendingDeleteOffsets = IndexSet(integer: idx)
            showDeleteConfirmation = true
        }
    }

    // MARK: - Delete Handler

    private func deleteQSOs(at offsets: IndexSet) {
        undoDismissTask?.cancel()
        var deleted: [(entry: LogEntry, index: Int)] = []

        let idsToDelete = offsets.map { filteredQSOs[$0].id }
        for id in idsToDelete {
            if let idx = viewModel.qsoList.firstIndex(where: { $0.id == id }) {
                let entry = viewModel.qsoList[idx]
                deleted.append((entry: entry, index: idx))
                viewModel.appLogger.log(
                    .info,
                    "Deleted QSO: \(entry.callsign) \(entry.grid)"
                )
                viewModel.qsoList.remove(at: idx)
            }
        }

        Haptics.success()

        if !deleted.isEmpty {
            UsageAnalytics.shared.recordAction(.logbook, .deleted, count: deleted.count)
            recentlyDeletedEntries = deleted
            withAnimation { showUndoBanner = true }
            undoDismissTask = Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                withAnimation {
                    showUndoBanner = false
                    recentlyDeletedEntries.removeAll()
                }
            }
        }
    }

    // MARK: - Undo

    private func undoDelete() {
        undoDismissTask?.cancel()
        UsageAnalytics.shared.recordAction(.logbook, .restored, count: recentlyDeletedEntries.count)
        for item in recentlyDeletedEntries.reversed() {
            let safeIndex = min(item.index, viewModel.qsoList.count)
            viewModel.qsoList.insert(item.entry, at: safeIndex)
        }
        Haptics.success()
        withAnimation {
            showUndoBanner = false
            recentlyDeletedEntries.removeAll()
        }
    }

    // MARK: - Entries

    /// iPhone and iPad: the expandable list.
    private var entriesList: some View {
        let firsts = cachedFirsts
        return List(selection: isSelecting ? $selectedIDs : nil) {
            if LogbookStatsCardPolicy.isVisible(
                flagEnabled: flags.isEnabled(.logbookStatsCard),
                isSelecting: isSelecting,
                hasEntries: !viewModel.qsoList.isEmpty
            ) {
                LogbookStatsCard(
                    summary: cachedSummary,
                    isLocked: !premiumManager.isPremiumUnlocked,
                    onTap: openStatisticsFromCard
                )
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
            }

            filterBanners

            ForEach(filteredQSOs) { entry in
                LogbookRowCell(
                    entry: entry,
                    isExpanded: expandedIDs.contains(entry.id),
                    displayLocalTime: displayLocalTime,
                    onTap: {
                        guard !isSelecting else { return }
                        withAnimation(LogbookRowCell.disclosureAnimation) {
                            if expandedIDs.contains(entry.id) {
                                expandedIDs.remove(entry.id)
                            } else {
                                expandedIDs.insert(entry.id)
                            }
                        }
                    },
                    onEdit: { editingEntry = entry },
                    onDelete: {
                        confirmAndDeleteSingle(entry)
                    },
                    onActivationTap: { reference in
                        activationFilter = activationFilter == reference ? nil : reference
                        if activationFilter != nil {
                            UsageAnalytics.shared.recordAction(.logbook, .filtered, source: "activation")
                        }
                        applyFilter()
                    },
                    status: firsts.status(for: entry.id)
                )
                .tag(entry.id)
            }
        }
        .listStyle(.plain)
        .macDenseListRows()
        .environment(\.editMode, isSelecting ? .constant(.active) : .constant(.inactive))
    }

    /// Opens Statistics for Premium users and the paywall for free users.
    private func openStatisticsFromCard() {
        switch LogbookStatsCardPolicy.destination(isPremium: premiumManager.isPremiumUnlocked) {
        case .statistics:
            showStatistics = true
        case .paywall:
            paywallSource = LogbookStatsCardPolicy.paywallSource
            showPremiumPaywall = true
        }
    }

    /// Mac: a sortable table, with the filter banners above it.
    private var macTable: some View {
        VStack(spacing: 0) {
            if filterStartDate != nil || filterEndDate != nil || activationFilter != nil {
                List { filterBanners }
                    .listStyle(.plain)
                    .macDenseListRows()
                    .frame(height: (filterStartDate != nil || filterEndDate != nil) && activationFilter != nil ? 64 : 34)
                    .scrollDisabled(true)
            }
            LogbookTableView(
                entries: filteredQSOs,
                allEntries: viewModel.qsoList,
                firsts: cachedFirsts,
                displayLocalTime: $displayLocalTime,
                selection: $selectedIDs,
                onEdit: { editingEntry = $0 },
                onDelete: { confirmAndDeleteSingle($0) },
                onDeleteSelection: { showBatchDeleteConfirmation = true },
                onExportSelection: { showSelectionExport = true },
                onActivationTap: { reference in
                    activationFilter = activationFilter == reference ? nil : reference
                    if activationFilter != nil {
                        UsageAnalytics.shared.recordAction(.logbook, .filtered, source: "activation")
                    }
                    applyFilter()
                },
                onShowCallsign: { callsign in
                    searchText = callsign
                    applyFilter()
                },
                onFocusSearch: { isSearchPresented = true },
                adifFile: { Self.dragFile(for: $0, manager: viewModel.logbookManager) }
            )
        }
    }

    /// Writes the QSOs to an ADIF file in the temporary folder, so a drag
    /// does not leave export files in Documents.
    static func dragFile(for entries: [LogEntry], manager: LogbookManaging) -> URL? {
        guard !entries.isEmpty, let exported = manager.exportToADIF(entries) else { return nil }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(exported.lastPathComponent)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.moveItem(at: exported, to: target)
            return target
        } catch {
            return exported
        }
    }

    /// The date range and activation filter banners.
    @ViewBuilder
    private var filterBanners: some View {
        // Date range filter banner
        if filterStartDate != nil || filterEndDate != nil {
            HStack {
                Image(systemName: "line.3.horizontal.decrease.circle.fill")
                    .foregroundStyle(.blue)
                if let start = filterStartDate, let end = filterEndDate {
                    Text("\(start, format: .dateTime.day().month().year()) – \(end, format: .dateTime.day().month().year())")
                        .font(.caption)
                } else if let start = filterStartDate {
                    Text("From \(start, format: .dateTime.day().month().year())")
                        .font(.caption)
                } else if let end = filterEndDate {
                    Text("Until \(end, format: .dateTime.day().month().year())")
                        .font(.caption)
                }
                Spacer()
                Button {
                    filterStartDate = nil
                    filterEndDate = nil
                    applyFilter()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear Filter"))
            }
            .listRowBackground(Color.blue.opacity(0.08))
        }

        // Activation filter banner
        if let filter = activationFilter {
            HStack {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .foregroundStyle(.orange)
                Text("Activation: \(filter)")
                    .font(.caption)
                Spacer()
                Button {
                    activationFilter = nil
                    applyFilter()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear Filter"))
            }
            .listRowBackground(Color.orange.opacity(0.08))
        }
    }

    // MARK: - Selection Title

    private var selectionTitle: String {
        selectedIDs.isEmpty
            ? String(localized: "Select Items")
            : String(localized: "\(selectedIDs.count) Selected")
    }

    // MARK: - Batch Delete

    private var selectedEntries: [LogEntry] {
        viewModel.qsoList.filter { selectedIDs.contains($0.id) }
    }

    private func batchDelete() {
        undoDismissTask?.cancel()
        var deleted: [(entry: LogEntry, index: Int)] = []

        for id in selectedIDs {
            if let idx = viewModel.qsoList.firstIndex(where: { $0.id == id }) {
                let entry = viewModel.qsoList[idx]
                deleted.append((entry: entry, index: idx))
            }
        }
        // Sort by descending index so removal doesn't shift subsequent indices
        deleted.sort { $0.index > $1.index }
        for item in deleted {
            viewModel.qsoList.remove(at: item.index)
        }

        Haptics.success()

        selectedIDs.removeAll()
        isSelecting = false

        if !deleted.isEmpty {
            UsageAnalytics.shared.recordAction(.logbook, .deleted, count: deleted.count)
            recentlyDeletedEntries = deleted
            withAnimation { showUndoBanner = true }
            undoDismissTask = Task {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard !Task.isCancelled else { return }
                withAnimation {
                    showUndoBanner = false
                    recentlyDeletedEntries.removeAll()
                }
            }
        }
    }
}

// MARK: - Date Range Filter Sheet

struct DateRangeFilterView: View {
    @Binding var startDate: Date?
    @Binding var endDate: Date?
    let onApply: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var localStart: Date = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var localEnd: Date = Date()

    var body: some View {
        screenContent.trackScreen(.logbookDateFilter)
    }

    @ViewBuilder
    private var screenContent: some View {
        NavigationStack {
            Form {
                Section("Date Range") {
                    DatePicker("From", selection: $localStart, in: ...localEnd, displayedComponents: .date)
                    DatePicker("To", selection: $localEnd, in: localStart...Date(), displayedComponents: .date)
                }
            }
            .navigationTitle("Filter by Date")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    CloseButton()
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        startDate = localStart
                        endDate = localEnd
                        onApply()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if let s = startDate { localStart = s }
                if let e = endDate { localEnd = e }
            }
        }
    }
}

// MARK: - Preview

#Preview("LogbookView") {
    let vm = FT8ViewModel()
    vm.qsoList = PreviewMocks.qsoList
    return LogbookView()
        .environmentObject(vm)
}


private extension View {
    /// The logbook search field. From iOS 17 it can be given the keyboard
    /// focus, which the Mac table uses for Cmd-F.
    @ViewBuilder
    func logbookSearchable(text: Binding<String>, isPresented: Binding<Bool>) -> some View {
        if #available(iOS 17.0, *) {
            searchable(text: text, isPresented: isPresented, prompt: "Callsign, grid, country, mode, band…")
        } else {
            searchable(text: text, prompt: "Callsign, grid, country, mode, band…")
        }
    }
}
