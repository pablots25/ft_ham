//
//  PropagationView.swift
//  ft_ham
//
//  Propagation (Premium): how far our signal went, what we heard, on a
//  map and per band. Behind `enablePropagation`.
//

import SwiftUI
import MapKit

/// Where the dashboard was opened from (analytics `source`).
enum PropagationSource: String {
    case settings
    case statusChip = "status_chip"
}

struct PropagationView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case overview, stations, map
        var id: String { rawValue }
        var title: String {
            switch self {
            case .overview: return String(localized: "Overview")
            case .stations: return String(localized: "Stations")
            case .map: return String(localized: "Map")
            }
        }
    }

    static let windowKey = "propagationWindow"
    static let sortKey = "propagationSort"
    static let directionKey = "propagationDirection"
    static let bandsKey = "propagationBands"
    static let modesKey = "propagationModes"
    /// How often an open dashboard checks whether a refresh is due.
    static let tickInterval: UInt64 = 60

    let source: PropagationSource

    @EnvironmentObject private var viewModel: FT8ViewModel
    @ObservedObject private var store = HeardMeStore.shared
    /// The stations we heard, from our own reports.
    @ObservedObject private var heardStore = HeardMeStore.heardByMe
    @ObservedObject private var status = PSKReporterStatusSource.shared
    @ObservedObject private var premium = PremiumManager.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: Tab = .overview
    @State private var showPaywall = false
    @State private var showFilters = false
    @AppStorage(Self.windowKey) private var windowRaw = HeardMeWindow.twentyFourHours.rawValue
    @AppStorage(Self.sortKey) private var sortRaw = PropagationSort.distance.rawValue
    @AppStorage(Self.directionKey) private var directionRaw = PropagationDirectionFilter.both.rawValue
    @AppStorage(Self.bandsKey) private var bandsRaw = ""
    @AppStorage(Self.modesKey) private var modesRaw = ""

    private var analytics: PropagationAnalytics { PropagationAnalytics() }

    private var window: HeardMeWindow { HeardMeWindow(rawValue: windowRaw) ?? .twentyFourHours }
    private var direction: PropagationDirectionFilter { PropagationDirectionFilter(rawValue: directionRaw) ?? .both }
    private var sort: PropagationSort { PropagationSort(rawValue: sortRaw) ?? .distance }
    private var filter: PropagationFilter { PropagationFilter(bandsStorage: bandsRaw, modesStorage: modesRaw) }
    private var myCallsign: String { viewModel.callsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }

    /// Reports for our current callsign only: the cache may hold an old one.
    private var reports: [ReceptionReport] {
        store.reportsCallsign == myCallsign ? store.reports : []
    }

    /// Reception reports we sent, for our current callsign.
    private var heardReports: [ReceptionReport] {
        heardStore.reportsCallsign == myCallsign ? heardStore.reports : []
    }

    private func reports(for direction: PropagationDirection) -> [ReceptionReport] {
        direction == .heardMe ? reports : heardReports
    }

    /// Stations that heard us, for the overview.
    private var heardMeStations: [PropagationStation] {
        Propagation.stations(
            from: reports, myLocator: viewModel.locator, window: window, filter: filter, sort: sort
        )
    }

    /// The stations list and map: one or both sides.
    private var stations: [PropagationStation] {
        let sides = PropagationDirection.allCases.filter(direction.includes)
        let all = sides.flatMap { side in
            Propagation.stations(
                from: reports(for: side), myLocator: viewModel.locator, window: window,
                direction: side, filter: filter, sort: sort
            )
        }
        return sides.count > 1 ? Propagation.sorted(all, by: sort) : all
    }

    /// Only the sides the direction filter shows.
    private var distanceStats: Propagation.DistanceStats {
        Propagation.distanceStats(
            heardMe: direction.includes(.heardMe) ? Propagation.visible(reports, window: window, filter: filter) : [],
            heardByMe: direction.includes(.heardByMe) ? Propagation.visible(heardReports, window: window, filter: filter) : [],
            myLocator: viewModel.locator
        )
    }

    /// Both sides, for the band and mode menus.
    private var allReports: [ReceptionReport] { reports + heardReports }

    var body: some View {
        NavigationStack {
            Group {
                if premium.isPremiumUnlocked {
                    content
                } else {
                    locked
                }
            }
            .navigationTitle("Propagation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    CloseButton()
                }
            }
        }
        // Presented from the status bar, which limits text to one scaled line
        // and caps Dynamic Type. A full screen gets the defaults back.
        .lineLimit(nil)
        .minimumScaleFactor(1)
        .font(.body)
        .dynamicTypeSize(DynamicTypeSize.xSmall...DynamicTypeSize.accessibility5)
        .trackScreen(.propagation)
        .onAppear {
            analytics.opened(from: source.rawValue)
            refreshIfDue()
        }
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshIfDue() }
        }
        .task {
            // While open, follow the adaptive interval without a timer.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: Self.tickInterval * 1_000_000_000)
                refreshIfDue()
            }
        }
        .sheet(isPresented: $showPaywall) {
            PremiumPaywallView(source: .feature(.pskReporter))
                .environmentObject(PremiumManager.shared)
        }
        .sheet(isPresented: $showFilters) {
            PropagationFiltersView(
                window: Binding(get: { window }, set: { newValue in
                    guard newValue != window else { return }
                    windowRaw = newValue.rawValue
                    analytics.filteredWindow(newValue)
                }),
                direction: Binding(get: { direction }, set: { newValue in
                    guard newValue != direction else { return }
                    directionRaw = newValue.rawValue
                    analytics.filteredDirection(newValue)
                }),
                filter: Binding(get: { filter }, set: { newValue in
                    let old = filter
                    guard newValue != old else { return }
                    bandsRaw = newValue.bandsStorage
                    modesRaw = newValue.modesStorage
                    if newValue.bands != old.bands { analytics.filtered(by: "band") }
                    if newValue.modes != old.modes { analytics.filtered(by: "mode") }
                }),
                bands: Propagation.bandOptions(present: Propagation.bands(in: allReports), selected: filter.bands),
                modes: Propagation.modeOptions(present: Propagation.modes(in: allReports), selected: filter.modes),
                onReset: resetFilters
            )
        }
    }

    private func resetFilters() {
        windowRaw = HeardMeWindow.twentyFourHours.rawValue
        directionRaw = PropagationDirectionFilter.both.rawValue
        bandsRaw = ""
        modesRaw = ""
        analytics.filtered(by: "reset")
    }

    private func refreshIfDue() {
        guard premium.isPremiumUnlocked else { return }
        for store in [store, heardStore] {
            store.refreshIfDue(
                callsign: viewModel.callsign,
                myLocator: viewModel.locator,
                lastTransmission: viewModel.lastTransmissionDate
            )
        }
    }

    // MARK: - Locked

    private var locked: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("Propagation is part of Premium.")
                .multilineTextAlignment(.center)
            Button("Become Premium") { showPaywall = true }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("button_propagationPremium")
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Content

    private var content: some View {
        VStack(spacing: 0) {
            Picker("View", selection: Binding(
                get: { tab },
                set: { newTab in
                    guard newTab != tab else { return }
                    tab = newTab
                    analytics.selectedTab(newTab.rawValue)
                }
            )) {
                ForEach(Tab.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .accessibilityIdentifier("picker_propagationTab")

            switch tab {
            case .overview:
                PropagationOverviewView(
                    status: status,
                    store: store,
                    heardStore: heardStore,
                    stations: heardMeStations,
                    distance: distanceStats,
                    direction: direction,
                    isReporting: viewModel.pskReporterEnabled,
                    reportedModes: Propagation.reportedModes(
                        ft8: viewModel.pskReporterFT8, ft4: viewModel.pskReporterFT4
                    ),
                    indicator: indicatorState,
                    onRefresh: refreshNow
                )
            case .stations:
                PropagationStationsView(stations: stations, emptyText: emptyText)
            case .map:
                PropagationMapView(stations: stations, homeLocator: viewModel.locator)
            }
        }
        .safeAreaInset(edge: .bottom) { filterBar }
    }

    private var indicatorState: PropagationIndicatorState? {
        Propagation.indicatorState(
            isEnabled: viewModel.pskReporterEnabled,
            reportsCurrentMode: viewModel.isPSKReportingCurrentMode,
            hasReceiver: viewModel.pskReporterReceiver != nil,
            lastSuccess: status.lastSuccess,
            lastError: status.lastError
        )
    }

    private var emptyText: String {
        let fetched = { (store: HeardMeStore) in store.lastFetch != nil && store.reportsCallsign == myCallsign }
        let sides = PropagationDirection.allCases.filter(direction.includes)
        if !sides.contains(where: { fetched($0 == .heardMe ? store : heardStore) }) {
            return String(localized: "Not fetched yet")
        }
        if filter.isActive { return String(localized: "No stations match this filter") }
        switch direction {
        case .heardMe: return String(localized: "Nobody reported hearing you in this window")
        case .heardByMe: return String(localized: "You heard no stations in this window")
        case .both: return String(localized: "No reports in this window")
        }
    }

    private func refreshNow() {
        analytics.refreshed()
        Task {
            await store.refresh(callsign: viewModel.callsign, myLocator: viewModel.locator)
            await heardStore.refresh(callsign: viewModel.callsign, myLocator: viewModel.locator)
        }
    }

    // MARK: - Filters

    /// The current settings in one line, a button to change them and, on
    /// the station list, the sort order.
    private var filterBar: some View {
        HStack(spacing: 12) {
            Button {
                showFilters = true
                analytics.openedFilters()
            } label: {
                Label {
                    Text(filterSummary)
                } icon: {
                    Image(systemName: "slider.horizontal.3")
                }
            }
            .accessibilityIdentifier("button_propagationFilters")

            Spacer()

            if tab == .stations {
                Menu {
                    Picker("Sort by", selection: Binding(
                        get: { sort },
                        set: { newValue in
                            guard newValue != sort else { return }
                            sortRaw = newValue.rawValue
                            analytics.selectedSort(newValue)
                        }
                    )) {
                        ForEach(PropagationSort.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label { Text(sort.title) } icon: { Image(systemName: "arrow.up.arrow.down") }
                }
                .accessibilityIdentifier("menu_propagationSort")
            }
        }
        .font(.subheadline)
        .lineLimit(1)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.thinMaterial)
    }

    /// "24 h · Both · 20m, 40m · FT8"
    private var filterSummary: String {
        PropagationFormat.summary(window: window, direction: direction, filter: filter)
    }
}

// MARK: - Overview

private struct PropagationOverviewView: View {
    @ObservedObject var status: PSKReporterStatusSource
    @ObservedObject var store: HeardMeStore
    @ObservedObject var heardStore: HeardMeStore
    let stations: [PropagationStation]
    let distance: Propagation.DistanceStats
    let direction: PropagationDirectionFilter
    let isReporting: Bool
    let reportedModes: String
    let indicator: PropagationIndicatorState?
    let onRefresh: () -> Void

    var body: some View {
        let summary = Propagation.summary(of: stations)
        List {
            // How far we got and how far we heard come first: it is what
            // most people open the dashboard for.
            PropagationDistanceSections(
                distance: distance, direction: direction, heardStore: heardStore, isReporting: isReporting
            )

            Section {
                LabeledContent("Status") {
                    PropagationIndicatorLabel(state: indicator)
                }
                LabeledContent("Modes reported", value: isReporting ? reportedModes : String(localized: "None"))
                LabeledContent("Reports sent", value: "\(status.stats.successful)")
                LabeledContent("Stations reported", value: "\(status.stats.uniqueStations)")
                LabeledContent("Waiting to send", value: "\(status.stats.queued)")
                LabeledContent("Last report") {
                    if let last = status.lastSuccess {
                        Text(last, format: PropagationFormat.ago)
                    } else {
                        Text("Not yet")
                    }
                }
                if let error = status.lastError {
                    Label(error, systemImage: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                        .font(.caption)
                }
            } header: {
                Text("Reporting")
            } footer: {
                Text("Counted since FT Ham was opened. Reports are sent every 5 minutes while you receive.")
            }

            if direction.includes(.heardMe) {
            Section {
                LabeledContent("Stations hearing you", value: "\(summary.stationCount)")
                LabeledContent("Reception reports", value: "\(summary.reportCount)")
                if let farthest = summary.farthest, let km = farthest.distanceKm {
                    LabeledContent("Farthest") {
                        Text(verbatim: "\(farthest.callsign), \(PropagationFormat.distance(km))")
                    }
                }
                if let best = summary.bestSNR {
                    LabeledContent("Best signal", value: PropagationFormat.snr(best))
                }
                if summary.withoutGrid > 0 {
                    LabeledContent("Without a grid", value: "\(summary.withoutGrid)")
                }
                LabeledContent("Last query") {
                    if let date = store.lastFetch {
                        Text(date, format: PropagationFormat.ago)
                    } else {
                        Text("Not yet")
                    }
                }
                if let error = store.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                refreshButton
            } header: {
                Text("Your signal")
            } footer: {
                Text("Stations report what they decode, so you only appear here after transmitting.")
            }
            }

            Section {
            } footer: {
                // Credit for the data, once, at the end.
                Text(verbatim: String(format: String(localized: "Data: %@"), "pskreporter.info"))
            }

        }
        .listStyle(.insetGrouped)
    }

    private var refreshButton: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let wait = store.secondsUntilNextFetch
            Button(action: onRefresh) {
                if store.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if wait > 0 {
                    Text(String(format: String(localized: "Next refresh in %@"), HeardMeStore.format(wait)))
                        .frame(maxWidth: .infinity)
                } else {
                    Label("Refresh", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity)
                }
            }
            .disabled(store.isLoading || wait > 0)
            .accessibilityIdentifier("button_propagationRefresh")
        }
    }
}

// MARK: - Distance

/// How far our signal went and how far we listened, overall and per band.
private struct PropagationDistanceSections: View {
    let distance: Propagation.DistanceStats
    let direction: PropagationDirectionFilter
    @ObservedObject var heardStore: HeardMeStore
    let isReporting: Bool

    private var showsSent: Bool { direction.includes(.heardMe) }
    private var showsReceived: Bool { direction.includes(.heardByMe) }

    var body: some View {
        Section {
            if showsSent {
                farthestRow("Your signal reached", station: distance.reached, symbol: "arrow.up.right")
            }
            if showsReceived {
                farthestRow("Farthest station you heard", station: distance.heard, symbol: "arrow.down.left")
            }
            if showsSent, let km = distance.medianReachedKm {
                LabeledContent("Typical reach", value: PropagationFormat.distance(km))
            }
            if showsReceived, let km = distance.medianHeardKm {
                LabeledContent("Typical listening distance", value: PropagationFormat.distance(km))
            }
            if showsSent, distance.reached != nil {
                LabeledContent("DX stations that heard you", value: "\(distance.reachedDX)")
            }
            if showsReceived, distance.heard != nil {
                LabeledContent("DX stations you heard", value: "\(distance.heardDX)")
            }
            if showsSent, distance.reachedCountries > 0 {
                LabeledContent("Countries that heard you", value: "\(distance.reachedCountries)")
            }
            if showsReceived, distance.heardCountries > 0 {
                LabeledContent("Countries you heard", value: "\(distance.heardCountries)")
            }
            if showsReceived {
            LabeledContent("Last query") {
                if let date = heardStore.lastFetch {
                    Text(date, format: PropagationFormat.ago)
                } else {
                    Text("Not yet")
                }
            }
            if let error = heardStore.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            }
        } header: {
            Text("Distance")
        } footer: {
            Text(footer)
        }

        if !distance.bands.isEmpty {
            Section {
                ForEach(distance.bands) { PropagationBandReachRow(reach: $0, direction: direction) }
            } header: {
                Text("Farthest by band")
            } footer: {
                Text(bandFooter)
            }
        }
    }

    private var bandFooter: String {
        switch direction {
        case .heardMe: return String(localized: "How far your signal reached ↗, with the number of stations.")
        case .heardByMe: return String(localized: "How far you heard ↙, with the number of stations.")
        case .both: return String(localized: "Your signal reached ↗ and you heard ↙, with the number of stations.")
        }
    }

    private var footer: String {
        let dx = PropagationFormat.distance(Propagation.dxThresholdKm)
        guard showsReceived else {
            return String(format: String(localized: "DX means %@ or more."), dx)
        }
        var text = String(
            format: String(localized: "The stations you heard come from the reception reports this app sends. DX means %@ or more."),
            dx
        )
        if !isReporting {
            text += " " + String(localized: "Turn on reception reports in Reporting to see the stations you hear.")
        }
        return text
    }

    private func farthestRow(_ title: LocalizedStringKey, station: PropagationStation?, symbol: String) -> some View {
        LabeledContent {
            if let station, let km = station.distanceKm {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(PropagationFormat.distance(km))
                        .font(.body.monospacedDigit())
                    Text(verbatim: [station.callsign, station.band?.rawValue].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("None yet")
            }
        } label: {
            Label(title, systemImage: symbol)
        }
    }
}

/// One band: the farthest station that heard us and the farthest we heard.
private struct PropagationBandReachRow: View {
    let reach: Propagation.BandReach
    let direction: PropagationDirectionFilter

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle()
                .fill(PropagationFormat.color(for: reach.band))
                .frame(width: 10, height: 10)
            Text(reach.band.rawValue)
                .font(.body.monospaced())
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if direction.includes(.heardMe) {
                    side(reach.reached, count: reach.heardMeCount, symbol: "arrow.up.right")
                }
                if direction.includes(.heardByMe) {
                    side(reach.heard, count: reach.heardByMeCount, symbol: "arrow.down.left")
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func side(_ station: PropagationStation?, count: Int, symbol: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
            if let station, let km = station.distanceKm {
                Text(verbatim: "\(station.callsign) \(PropagationFormat.distance(km))")
            } else {
                Text(verbatim: "-")
            }
            Text(verbatim: "(\(count))")
                .foregroundStyle(.secondary)
        }
        .font(.caption.monospacedDigit())
    }
}

// MARK: - Stations

private struct PropagationStationsView: View {
    let stations: [PropagationStation]
    let emptyText: String

    var body: some View {
        List {
            if stations.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(stations) { PropagationStationRow(station: $0) }
                } header: {
                    HStack {
                        Text("Stations")
                        Spacer()
                        Text("\(stations.count)").monospacedDigit()
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}

struct PropagationStationRow: View {
    let station: PropagationStation

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: station.direction == .heardMe ? "arrow.up.right" : "arrow.down.left")
                .font(.caption.weight(.semibold))
                .foregroundStyle(station.band.map(PropagationFormat.color(for:)) ?? .secondary)
                .frame(width: 16)
                .accessibilityLabel(Text(station.direction == .heardMe ? "Sent" : "Received"))
            VStack(alignment: .leading, spacing: 2) {
                Text(station.callsign)
                    .font(.body.monospaced())
                Text(details)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                if let km = station.distanceKm {
                    Text(PropagationFormat.distance(km))
                        .font(.body.monospacedDigit())
                }
                HStack(spacing: 6) {
                    if let snr = station.bestSNR {
                        Text(PropagationFormat.snr(snr))
                            .foregroundStyle(snr >= 0 ? .green : .secondary)
                    }
                    Text(station.lastHeard, format: PropagationFormat.ago)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var details: String {
        [station.locator ?? String(localized: "No grid"), station.band?.rawValue, station.mode.isEmpty ? nil : station.mode]
            .compactMap { $0 }
            .joined(separator: " · ")
    }
}

// MARK: - Map

/// One marker: our own grid, or a station on either side.
private struct PropagationMapPin: Identifiable {
    enum Kind {
        case home
        case station(PropagationStation)
    }

    let id: String
    let coordinate: CLLocationCoordinate2D
    let kind: Kind
}

/// A map of the stations in the window, colored by band: circles heard
/// us (sent), squares were heard by us (received).
private struct PropagationMapView: View {
    let stations: [PropagationStation]
    let homeLocator: String

    @State private var selected: PropagationStation?

    private var placed: [PropagationStation] { stations.filter { $0.coordinate != nil } }

    private var pins: [PropagationMapPin] {
        var pins = placed.compactMap { station in
            station.coordinate.map { PropagationMapPin(id: station.id, coordinate: $0, kind: .station(station)) }
        }
        if let home = MaidenheadGrid.center(for: homeLocator) {
            pins.append(PropagationMapPin(id: "home", coordinate: home, kind: .home))
        }
        return pins
    }

    /// Bands on the map, in band-plan order, for the legend.
    private var bands: [FT8Message.Band] {
        let present = Set(placed.compactMap(\.band))
        return FT8Message.Band.allCases.filter(present.contains)
    }

    var body: some View {
        GeometryReader { proxy in
            // MapKit honours the region a map starts with but can ignore later
            // changes, so a new set of stations starts a new map, framed on them.
            PropagationStationMap(
                pins: pins,
                initialRegion: region(for: proxy.size),
                selected: $selected
            )
            .id(placed.map(\.id).joined(separator: ","))
        }
        .overlay(alignment: .top) {
            VStack(spacing: 6) {
                let missing = stations.count - placed.count
                if missing > 0 {
                    Text(String(format: String(localized: "Without a grid, not on the map: %lld"), missing))
                        .font(.caption)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.thinMaterial, in: Capsule())
                }
                if !placed.isEmpty {
                    PropagationMapLegend(bands: bands, directions: Set(placed.map(\.direction)))
                }
            }
            .padding(.top, 8)
            .padding(.horizontal)
        }
        .overlay(alignment: .bottom) {
            if let selected {
                PropagationStationRow(station: selected)
                    .padding()
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                    .padding(.bottom, 8)
                    .onTapGesture { self.selected = nil }
            }
        }
        .onChange(of: placed.map(\.id)) { ids in
            if let current = selected, !ids.contains(current.id) { selected = nil }
        }
    }

    /// Frames every station and our own grid; the whole world without any.
    private func region(for size: CGSize) -> MKCoordinateRegion {
        let points = pins.map(\.coordinate)
        let aspect = size.width > 0 ? Double(size.height / size.width) : 1
        return PropagationFormat.region(fitting: points, aspect: aspect)
            ?? MKCoordinateRegion(.world)
    }
}

/// Band colors and marker shapes, in one scrollable line.
private struct PropagationMapLegend: View {
    let bands: [FT8Message.Band]
    let directions: Set<PropagationDirection>

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(bands, id: \.self) { band in
                    HStack(spacing: 4) {
                        Circle()
                            .fill(PropagationFormat.color(for: band))
                            .frame(width: 8, height: 8)
                        Text(verbatim: band.rawValue)
                    }
                }
                if directions.count > 1 {
                    Divider().frame(height: 12)
                    HStack(spacing: 4) {
                        PropagationMarkerShape(direction: .heardMe, color: .secondary, size: 8)
                        Text("Sent")
                    }
                    HStack(spacing: 4) {
                        PropagationMarkerShape(direction: .heardByMe, color: .secondary, size: 8)
                        Text("Received")
                    }
                }
            }
            .font(.caption2)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(.thinMaterial, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Legend"))
    }
}

/// A circle for a station that heard us, a square for one we heard.
private struct PropagationMarkerShape: View {
    let direction: PropagationDirection
    let color: Color
    var size: CGFloat = 14
    var outlined = false

    var body: some View {
        Group {
            if direction == .heardMe {
                Circle()
                    .fill(color)
                    .overlay(Circle().stroke(.white, lineWidth: outlined ? 2 : 0))
            } else {
                RoundedRectangle(cornerRadius: size * 0.15)
                    .fill(color)
                    .overlay(RoundedRectangle(cornerRadius: size * 0.15).stroke(.white, lineWidth: outlined ? 2 : 0))
            }
        }
        .frame(width: size, height: size)
    }
}

/// The map itself. It keeps its own region so the user can pan and zoom.
private struct PropagationStationMap: View {
    let pins: [PropagationMapPin]
    @Binding var selected: PropagationStation?
    @State private var region: MKCoordinateRegion

    init(pins: [PropagationMapPin], initialRegion: MKCoordinateRegion, selected: Binding<PropagationStation?>) {
        self.pins = pins
        _selected = selected
        _region = State(initialValue: initialRegion)
    }

    var body: some View {
        Map(coordinateRegion: $region, annotationItems: pins) { pin in
            MapAnnotation(coordinate: pin.coordinate) {
                switch pin.kind {
                case .home:
                    Image(systemName: "house.fill")
                        .font(.caption2)
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color.blue))
                        .overlay(Circle().stroke(.white, lineWidth: 2))
                        .accessibilityLabel(Text("Your station"))
                case .station(let station):
                    // A tap gesture, not a Button: the map swallows button taps
                    // inside annotations.
                    PropagationMarkerShape(
                        direction: station.direction,
                        color: selected?.id == station.id
                            ? Color.accentColor
                            : station.band.map(PropagationFormat.color(for:)) ?? .gray,
                        size: selected?.id == station.id ? 18 : 14,
                        outlined: true
                    )
                    .padding(10)
                    .contentShape(Rectangle())
                    .onTapGesture { selected = station }
                    .accessibilityElement()
                    .accessibilityLabel(Text(station.callsign))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { selected = station }
                }
            }
        }
        .mapBaseStyle()
    }
}

// MARK: - Indicator

/// A dot and a word for the reporting state.
struct PropagationIndicatorLabel: View {
    let state: PropagationIndicatorState?

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(PropagationFormat.color(for: state))
                .frame(width: 8, height: 8)
            Text(PropagationFormat.title(for: state))
        }
    }
}

/// The main-screen chip, next to the RX/TX status. Opens the dashboard.
struct PropagationStatusChip: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @ObservedObject private var status = PSKReporterStatusSource.shared
    @State private var showDashboard = false
    /// The status bar drops the title when it runs out of room.
    var iconOnly = false

    var body: some View {
        // Re-evaluated every 30 s so "active" turns back to "waiting".
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let state = Propagation.indicatorState(
                isEnabled: viewModel.pskReporterEnabled,
                reportsCurrentMode: viewModel.isPSKReportingCurrentMode,
                hasReceiver: viewModel.pskReporterReceiver != nil,
                lastSuccess: status.lastSuccess,
                lastError: status.lastError,
                now: context.date
            ) {
                Button {
                    showDashboard = true
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "dot.radiowaves.up.forward")
                            .font(.caption2)
                        if !iconOnly {
                            Text("Propagation")
                                .font(.caption2)
                        }
                    }
                    .foregroundStyle(PropagationFormat.color(for: state))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .help(Text(PropagationFormat.title(for: state)))
                .accessibilityLabel(Text("Propagation: \(PropagationFormat.title(for: state))"))
                .accessibilityIdentifier("chip_propagation")
            }
        }
        .sheet(isPresented: $showDashboard) {
            PropagationView(source: .statusChip)
                .environmentObject(viewModel)
        }
    }
}

// MARK: - Formatting

enum PropagationFormat {
    /// "5 min ago", updated whenever the view redraws (new data, a new query).
    static let ago = Date.RelativeFormatStyle(presentation: .named, unitsStyle: .abbreviated)

    static func distance(_ km: Double) -> String {
        let measurement = Measurement(value: km.rounded(), unit: UnitLength.kilometers)
        return measurement.formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    /// A color per band, so the map and the band list read the same way.
    static func color(for band: FT8Message.Band) -> Color {
        switch band {
        case .band160m: return .brown
        case .band80m: return .purple
        case .band60m: return .indigo
        case .band40m: return .blue
        case .band30m: return .cyan
        case .band20m: return .green
        case .band17m: return .mint
        case .band15m: return .yellow
        case .band12m: return .orange
        case .band11m: return .gray
        case .band10m: return .red
        case .band6m: return .pink
        case .band2m, .band125m, .band70cm, .band33cm, .band23cm: return .teal
        case .custom, .unknown: return .gray
        }
    }

    /// One line for the filter bar, such as "Last 24 h · Both · 20m, 40m · FT8".
    static func summary(window: HeardMeWindow, direction: PropagationDirectionFilter, filter: PropagationFilter) -> String {
        var parts = [window.text, direction.title]
        parts.append(filter.bands.isEmpty
            ? String(localized: "All bands")
            : FT8Message.Band.allCases.filter(filter.bands.contains).map(\.rawValue).joined(separator: ", "))
        if !filter.modes.isEmpty { parts.append(filter.modes.sorted().joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    static func symbol(for direction: PropagationDirectionFilter) -> String {
        switch direction {
        case .heardMe: return "arrow.up.right"
        case .heardByMe: return "arrow.down.left"
        case .both: return "arrow.up.right.and.arrow.down.left"
        }
    }

    static func snr(_ snr: Int) -> String {
        String(format: "%+d dB", snr)
    }

    static func title(for state: PropagationIndicatorState?) -> String {
        switch state {
        case nil: return String(localized: "Off")
        case .paused: return String(localized: "Paused")
        case .waiting: return String(localized: "Idle")
        case .active: return String(localized: "Sending reports")
        case .error: return String(localized: "Error")
        }
    }

    static func color(for state: PropagationIndicatorState?) -> Color {
        switch state {
        case nil, .paused: return .gray
        case .waiting: return .orange
        case .active: return .green
        case .error: return .red
        }
    }

    /// A region showing every point with a margin. Nil without points.
    /// Built from Mercator map rects, as MapKit draws them, so a spread
    /// across continents is not cut down to one of them.
    /// `aspect` is the map's height over its width: MapKit fits the
    /// latitude span, so the rect is grown to that shape first.
    static func region(fitting points: [CLLocationCoordinate2D], aspect: Double = 1) -> MKCoordinateRegion? {
        guard !points.isEmpty else { return nil }
        var rect = points.reduce(MKMapRect.null) { rect, point in
            rect.union(MKMapRect(origin: MKMapPoint(point), size: MKMapSize(width: 0, height: 0)))
        }
        // At least a few hundred km across, plus a 20% margin on each side.
        let minimum = MKMapPointsPerMeterAtLatitude(rect.midY.latitudeHint) * 600_000
        let width = max(rect.width, minimum), height = max(rect.height, minimum)
        var paddedWidth = width * 1.4, paddedHeight = height * 1.4
        if aspect > 0 {
            if paddedHeight < paddedWidth * aspect {
                paddedHeight = paddedWidth * aspect
            } else {
                paddedWidth = paddedHeight / aspect
            }
        }
        rect = MKMapRect(x: rect.midX - paddedWidth / 2, y: rect.midY - paddedHeight / 2, width: paddedWidth, height: paddedHeight)
        rect = rect.intersection(MKMapRect.world)
        var region = MKCoordinateRegion(rect)
        region.span.latitudeDelta = min(region.span.latitudeDelta, 170)
        region.span.longitudeDelta = min(region.span.longitudeDelta, 360)
        return region
    }

}

private extension Double {
    /// The latitude at a Mercator y, for scaling a minimum size in metres.
    var latitudeHint: CLLocationDegrees {
        MKMapPoint(x: 0, y: self).coordinate.latitude
    }
}
