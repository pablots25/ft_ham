//
//  PSKReporterDashboardView.swift
//  ft_ham
//
//  Premium dashboard for PSK Reporter: what this device reported and who
//  reported hearing us. Behind `enablePSKReporterDashboard`.
//

import SwiftUI
import MapKit

/// Where the dashboard was opened from (analytics `source`).
enum PSKReporterDashboardSource: String {
    case settings
    case statusChip = "status_chip"
}

struct PSKReporterDashboardView: View {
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

    static let windowKey = "pskDashboardWindow"
    static let sortKey = "pskDashboardSort"
    /// How often an open dashboard checks whether a refresh is due.
    static let tickInterval: UInt64 = 60

    let source: PSKReporterDashboardSource

    @EnvironmentObject private var viewModel: FT8ViewModel
    @ObservedObject private var store = HeardMeStore.shared
    @ObservedObject private var status = PSKReporterStatusSource.shared
    @ObservedObject private var premium = PremiumManager.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: Tab = .overview
    @State private var filter = PSKReporterStationFilter.all
    @State private var showPaywall = false
    @AppStorage(Self.windowKey) private var windowRaw = HeardMeWindow.oneHour.rawValue
    @AppStorage(Self.sortKey) private var sortRaw = PSKReporterStationSort.distance.rawValue

    private var analytics: PSKReporterDashboardAnalytics { PSKReporterDashboardAnalytics() }

    private var window: HeardMeWindow { HeardMeWindow(rawValue: windowRaw) ?? .oneHour }
    private var sort: PSKReporterStationSort { PSKReporterStationSort(rawValue: sortRaw) ?? .distance }
    private var myCallsign: String { viewModel.callsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }

    /// Reports for our current callsign only: the cache may hold an old one.
    private var reports: [ReceptionReport] {
        store.reportsCallsign == myCallsign ? store.reports : []
    }

    private var stations: [PSKReporterHeardStation] {
        PSKReporterDashboard.stations(
            from: reports, myLocator: viewModel.locator, window: window, filter: filter, sort: sort
        )
    }

    var body: some View {
        NavigationStack {
            Group {
                if premium.isPremiumUnlocked {
                    content
                } else {
                    locked
                }
            }
            .navigationTitle("PSK Reporter")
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
        .trackScreen(.pskReporterDashboard)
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
    }

    private func refreshIfDue() {
        guard premium.isPremiumUnlocked else { return }
        store.refreshIfDue(
            callsign: viewModel.callsign,
            myLocator: viewModel.locator,
            lastTransmission: viewModel.lastTransmissionDate
        )
    }

    // MARK: - Locked

    private var locked: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
            Text("The PSK Reporter dashboard is part of Premium.")
                .multilineTextAlignment(.center)
            Button("Become Premium") { showPaywall = true }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("button_pskDashboardPremium")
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
            .accessibilityIdentifier("picker_pskDashboardTab")

            switch tab {
            case .overview:
                PSKReporterOverviewView(
                    status: status,
                    store: store,
                    stations: stations,
                    isReporting: viewModel.pskReporterEnabled,
                    reportedModes: PSKReporterDashboard.reportedModes(
                        ft8: viewModel.pskReporterFT8, ft4: viewModel.pskReporterFT4
                    ),
                    indicator: indicatorState,
                    onRefresh: refreshNow
                )
            case .stations:
                PSKReporterStationsView(stations: stations, emptyText: emptyText)
            case .map:
                PSKReporterMapView(stations: stations, homeLocator: viewModel.locator)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if tab != .overview { filterBar }
        }
    }

    private var indicatorState: PSKReporterIndicatorState? {
        PSKReporterDashboard.indicatorState(
            isEnabled: viewModel.pskReporterEnabled,
            reportsCurrentMode: viewModel.isPSKReportingCurrentMode,
            hasReceiver: viewModel.pskReporterReceiver != nil,
            lastSuccess: status.lastSuccess,
            lastError: status.lastError
        )
    }

    private var emptyText: String {
        if store.lastFetch == nil || store.reportsCallsign != myCallsign {
            return String(localized: "Not fetched yet")
        }
        return filter.isActive
            ? String(localized: "No stations match this filter")
            : String(localized: "Nobody reported hearing you in this window")
    }

    private func refreshNow() {
        analytics.refreshed()
        Task { await store.refresh(callsign: viewModel.callsign, myLocator: viewModel.locator) }
    }

    // MARK: - Filters

    private var filterBar: some View {
        HStack(spacing: 12) {
            Menu {
                Picker("Window", selection: Binding(
                    get: { window },
                    set: { newValue in
                        guard newValue != window else { return }
                        windowRaw = newValue.rawValue
                        analytics.filteredWindow(newValue)
                    }
                )) {
                    ForEach(HeardMeWindow.allCases) { Text($0.title).tag($0) }
                }
            } label: {
                Label { Text(window.title) } icon: { Image(systemName: "clock") }
            }
            .accessibilityIdentifier("menu_pskDashboardWindow")

            Menu {
                Picker("Band", selection: Binding(
                    get: { filter.band },
                    set: { newValue in
                        filter.band = newValue
                        analytics.filtered(by: "band")
                    }
                )) {
                    Text("All bands").tag(FT8Message.Band?.none)
                    ForEach(PSKReporterDashboard.bands(in: reports), id: \.self) { band in
                        Text(band.rawValue).tag(FT8Message.Band?.some(band))
                    }
                }
                Picker("Mode", selection: Binding(
                    get: { filter.mode },
                    set: { newValue in
                        filter.mode = newValue
                        analytics.filtered(by: "mode")
                    }
                )) {
                    Text("All modes").tag(String?.none)
                    ForEach(PSKReporterDashboard.modes(in: reports), id: \.self) { mode in
                        Text(mode).tag(String?.some(mode))
                    }
                }
            } label: {
                Label {
                    Text(filterTitle)
                } icon: {
                    Image(systemName: filter.isActive
                          ? "line.3.horizontal.decrease.circle.fill"
                          : "line.3.horizontal.decrease.circle")
                }
            }
            .accessibilityIdentifier("menu_pskDashboardFilter")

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
                        ForEach(PSKReporterStationSort.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Label { Text(sort.title) } icon: { Image(systemName: "arrow.up.arrow.down") }
                }
                .accessibilityIdentifier("menu_pskDashboardSort")
            }
        }
        .font(.subheadline)
        .lineLimit(1)
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.thinMaterial)
    }

    private var filterTitle: String {
        let parts = [filter.band?.rawValue, filter.mode].compactMap { $0 }
        return parts.isEmpty ? String(localized: "All") : parts.joined(separator: " ")
    }
}

// MARK: - Overview

private struct PSKReporterOverviewView: View {
    @ObservedObject var status: PSKReporterStatusSource
    @ObservedObject var store: HeardMeStore
    let stations: [PSKReporterHeardStation]
    let isReporting: Bool
    let reportedModes: String
    let indicator: PSKReporterIndicatorState?
    let onRefresh: () -> Void

    var body: some View {
        let summary = PSKReporterDashboard.summary(of: stations)
        List {
            Section {
                LabeledContent("Status") {
                    PSKReporterIndicatorLabel(state: indicator)
                }
                LabeledContent("Modes reported", value: isReporting ? reportedModes : String(localized: "None"))
                LabeledContent("Reports sent", value: "\(status.stats.successful)")
                LabeledContent("Stations reported", value: "\(status.stats.uniqueStations)")
                LabeledContent("Waiting to send", value: "\(status.stats.queued)")
                LabeledContent("Last report") {
                    if let last = status.lastSuccess {
                        Text(last, format: PSKReporterFormat.ago)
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
                Text("This device")
            } footer: {
                Text("Counted since FT Ham was opened. Reports are sent every 5 minutes while you receive.")
            }

            Section {
                LabeledContent("Stations hearing you", value: "\(summary.stationCount)")
                LabeledContent("Reception reports", value: "\(summary.reportCount)")
                if let farthest = summary.farthest, let km = farthest.distanceKm {
                    LabeledContent("Farthest") {
                        Text(verbatim: "\(farthest.callsign), \(PSKReporterFormat.distance(km))")
                    }
                }
                if let best = summary.bestSNR {
                    LabeledContent("Best signal", value: PSKReporterFormat.snr(best))
                }
                if summary.withoutGrid > 0 {
                    LabeledContent("Without a grid", value: "\(summary.withoutGrid)")
                }
                LabeledContent("Last query") {
                    if let date = store.lastFetch {
                        Text(date, format: PSKReporterFormat.ago)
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
                Text("From PSK Reporter")
            } footer: {
                Text("Stations report what they decode, so you only appear here after transmitting. Data from pskreporter.info.")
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
            .accessibilityIdentifier("button_pskDashboardRefresh")
        }
    }
}

// MARK: - Stations

private struct PSKReporterStationsView: View {
    let stations: [PSKReporterHeardStation]
    let emptyText: String

    var body: some View {
        List {
            if stations.isEmpty {
                Text(emptyText)
                    .foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(stations) { PSKReporterStationRow(station: $0) }
                } header: {
                    HStack {
                        Text("Stations that heard you")
                        Spacer()
                        Text("\(stations.count)").monospacedDigit()
                    }
                }
            }
        }
        .listStyle(.plain)
    }
}

struct PSKReporterStationRow: View {
    let station: PSKReporterHeardStation

    var body: some View {
        HStack(spacing: 10) {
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
                    Text(PSKReporterFormat.distance(km))
                        .font(.body.monospacedDigit())
                }
                HStack(spacing: 6) {
                    if let snr = station.bestSNR {
                        Text(PSKReporterFormat.snr(snr))
                            .foregroundStyle(snr >= 0 ? .green : .secondary)
                    }
                    Text(station.lastHeard, format: PSKReporterFormat.ago)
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

private struct PSKReporterMapView: View {
    let stations: [PSKReporterHeardStation]
    let homeLocator: String

    @State private var selected: PSKReporterHeardStation?

    private var placed: [PSKReporterHeardStation] { stations.filter { $0.coordinate != nil } }

    var body: some View {
        GeometryReader { proxy in
            // MapKit honours the region a map starts with but can ignore later
            // changes, so a new set of stations starts a new map, framed on them.
            PSKReporterStationMap(
                stations: placed,
                initialRegion: region(for: proxy.size),
                selected: $selected
            )
            .id(placed.map(\.id).joined(separator: ","))
        }
        .overlay(alignment: .top) {
            let missing = stations.count - placed.count
            if missing > 0 {
                Text(String(format: String(localized: "Without a grid, not on the map: %lld"), missing))
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 8)
            }
        }
        .overlay(alignment: .bottom) {
            if let selected {
                PSKReporterStationRow(station: selected)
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
        var points = placed.compactMap(\.coordinate)
        if let home = MaidenheadGrid.center(for: homeLocator) { points.append(home) }
        let aspect = size.width > 0 ? Double(size.height / size.width) : 1
        return PSKReporterFormat.region(fitting: points, aspect: aspect)
            ?? MKCoordinateRegion(.world)
    }
}

/// The map itself. It keeps its own region so the user can pan and zoom.
private struct PSKReporterStationMap: View {
    let stations: [PSKReporterHeardStation]
    @Binding var selected: PSKReporterHeardStation?
    @State private var region: MKCoordinateRegion

    init(stations: [PSKReporterHeardStation], initialRegion: MKCoordinateRegion, selected: Binding<PSKReporterHeardStation?>) {
        self.stations = stations
        _selected = selected
        _region = State(initialValue: initialRegion)
    }

    var body: some View {
        Map(coordinateRegion: $region, annotationItems: stations) { station in
            MapAnnotation(coordinate: station.coordinate ?? region.center) {
                // A tap gesture, not a Button: the map swallows button taps
                // inside annotations.
                Circle()
                    .fill(selected?.id == station.id ? Color.accentColor : Color.orange)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(.white, lineWidth: 2))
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
}

// MARK: - Indicator

/// A dot and a word for the reporting state.
struct PSKReporterIndicatorLabel: View {
    let state: PSKReporterIndicatorState?

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(PSKReporterFormat.color(for: state))
                .frame(width: 8, height: 8)
            Text(PSKReporterFormat.title(for: state))
        }
    }
}

/// The main-screen chip, next to the RX/TX status. Opens the dashboard.
struct PSKReporterStatusChip: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @ObservedObject private var status = PSKReporterStatusSource.shared
    @State private var showDashboard = false
    /// The status bar drops "PSK" when it runs out of room.
    var iconOnly = false

    var body: some View {
        // Re-evaluated every 30 s so "active" turns back to "waiting".
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let state = PSKReporterDashboard.indicatorState(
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
                            Text("PSK")
                                .font(.caption2)
                        }
                    }
                    .foregroundStyle(PSKReporterFormat.color(for: state))
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(.plain)
                .help(Text(PSKReporterFormat.title(for: state)))
                .accessibilityLabel(Text("PSK Reporter: \(PSKReporterFormat.title(for: state))"))
                .accessibilityIdentifier("chip_pskReporter")
            }
        }
        .sheet(isPresented: $showDashboard) {
            PSKReporterDashboardView(source: .statusChip)
                .environmentObject(viewModel)
        }
    }
}

// MARK: - Formatting

enum PSKReporterFormat {
    /// "5 min ago", updated whenever the view redraws (new data, a new query).
    static let ago = Date.RelativeFormatStyle(presentation: .named, unitsStyle: .abbreviated)

    static func distance(_ km: Double) -> String {
        let measurement = Measurement(value: km.rounded(), unit: UnitLength.kilometers)
        return measurement.formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0))))
    }

    static func snr(_ snr: Int) -> String {
        String(format: "%+d dB", snr)
    }

    static func title(for state: PSKReporterIndicatorState?) -> String {
        switch state {
        case nil: return String(localized: "Off")
        case .paused: return String(localized: "Paused")
        case .waiting: return String(localized: "Idle")
        case .active: return String(localized: "Sending reports")
        case .error: return String(localized: "Error")
        }
    }

    static func color(for state: PSKReporterIndicatorState?) -> Color {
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
