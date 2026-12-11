//
//  GridMapViewWrapper.swift
//  ft_ham
//
//  Created by Pablo Turrion on 13/03/26.
//

import MapKit
import SwiftUI
import CoreLocation
#if canImport(FTHamPremium)
import FTHamPremium
#endif

struct GridMapViewWrapper: View {
    // Plain values (not bindings) so SwiftUI can compare them and skip this
    // body when nothing map-related changed.
    let locators: [String]
    let countries: [CountryPair]
    var routePoints: [CLLocationCoordinate2D] = []
    @ObservedObject var mapSettings: MapSettingsModel
    /// Stations that heard us (PSK Reporter). Omit to hide the feature.
    @ObservedObject var heardMe: HeardMeStore = .shared
    @ObservedObject var presence: PresenceManager = .shared
    @ObservedObject private var premiumManager = PremiumManager.shared
    @EnvironmentObject private var flags: FeatureFlagManager
    var myCallsign: String = ""
    var myLocator: String = ""
    /// False while the map's tab is not selected: data changes are held back
    /// and applied once it is shown again.
    var isActive: Bool = true
    /// Called when the device location resolves to a grid square not yet shown.
    var onUserLocator: ((String) -> Void)? = nil
    @State private var userTrackingMode: MKUserTrackingMode = .none
    @State private var isControlsExpanded: Bool = false
    @State private var showMapLegend: Bool = false
    @State private var showHeardMeList: Bool = false
    @State private var showLocationAccessAlert: Bool = false
    @State private var showOnAirPaywall: Bool = false
    @State private var zoomStep: MapZoomStep?
    /// The operating history is read from disk after launch. Until then the
    /// On Air map would show it empty.
    @State private var isHistoryLoaded = OperatingHistory.shared.isLoaded
    @Environment(\.openURL) private var openURL

    @ViewBuilder
    var body: some View {
        if #available(iOS 18.0, *) {
            mapContent
                .toolbarVisibility(.visible, for: .tabBar)
                .toolbarBackground(.visible, for: .tabBar)
        } else {
            mapContent
        }
    }

    private var mapContent: some View {
        mapStack
            .alert("Location access is off", isPresented: $showLocationAccessAlert) {
                Button("Open Settings") {
                    if let url = MapLocationAccess.settingsURL(isMac: RunningPlatform.isMac) {
                        openURL(url)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Turn on location access for FT Ham to show your position on the map.")
            }
    }

    private var mapStack: some View {
        ZStack {
            // Kept under On Air so it comes back where it was left.
            lastDecodeMap
                .opacity(source == .lastDecode ? 1 : 0)
                .allowsHitTesting(source == .lastDecode)
                .accessibilityHidden(source != .lastDecode)
            #if canImport(FTHamPremium)
            if source == .onAir {
                StatsOnAirMapScreen(
                    source: { OperatingHistory.shared.statisticsSource() },
                    myGrid: myLocator,
                    isActive: isActive,
                    onEvent: { OnAirMapAnalytics.record($0) }
                )
                // A new home grid needs new paths and distances, and the
                // history read from disk needs a fresh read.
                .id(Self.onAirMapID(myLocator: myLocator, isHistoryLoaded: isHistoryLoaded))
                .task {
                    guard !isHistoryLoaded else { return }
                    await OperatingHistory.shared.waitUntilLoaded()
                    isHistoryLoaded = true
                }
            }
            #endif
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if sourcePolicy.showsPicker {
                sourcePicker
            }
        }
        .sheet(isPresented: $showOnAirPaywall) {
            PremiumPaywallView(source: .feature(.statistics))
        }
        .onChange(of: source) { newSource in
            if newSource == .onAir { userTrackingMode = .none }
            recordHeardMeLayerShown()
        }
        .onAppear {
            if isHeardMeEnabled {
                heardMe.refreshIfAllowed(callsign: myCallsign, myLocator: myLocator)
            }
            presence.mapDidAppear()
            recordHeardMeLayerShown()
        }
        .onChange(of: heardMe.stations.count) { _ in recordHeardMeLayerShown() }
        .onChange(of: isActive) { _ in recordHeardMeLayerShown() }
        .onChange(of: mapSettings.showHeardMe) { _ in recordHeardMeLayerShown() }
        .onDisappear {
            presence.mapDidDisappear()
        }
        .sheet(isPresented: $showHeardMeList) {
            HeardMeListView(store: heardMe, myCallsign: myCallsign, myLocator: myLocator)
                .onAppear { UsageAnalytics.shared.recordAction(.heardMe, .opened) }
        }
    }

    // MARK: - Last decode

    private var lastDecodeMap: some View {
        ZStack(alignment: .topTrailing) {
            GridMapView(
                locators: locators,
                countries: countries,
                routePoints: routePoints,
                heardMeStations: heardMe.stations,
                presenceStations: presence.visibleStations,
                showGrids: mapSettings.showGrids,
                showCountryCircles: mapSettings.showCountryCircles,
                showGeodesics: mapSettings.showGeodesics,
                showAnnotations: mapSettings.showAnnotations,
                showHeardMe: isHeardMeEnabled && mapSettings.showHeardMe,
                showPresence: mapSettings.showPresence,
                isActive: isActive && source == .lastDecode,
                homeLocator: myLocator,
                userTrackingMode: $userTrackingMode,
                zoomStep: zoomStep,
                onUserLocator: onUserLocator
            )
            .modifier(MapSafeAreaModifier())

            mapControlBar
                .padding(10)
        }
        .overlay(alignment: .bottomTrailing) {
            if RunningPlatform.isMac {
                zoomButtons
                    .padding(10)
            }
        }
    }

    // MARK: - Last decode or On Air

    /// Identity of the On Air map: it is built again for a new home grid and
    /// once the saved history has loaded.
    static func onAirMapID(myLocator: String, isHistoryLoaded: Bool) -> String {
        "\(myLocator)|\(isHistoryLoaded)"
    }

    private var sourcePolicy: MapSourcePolicy {
        #if canImport(FTHamPremium)
        let isOnAirAvailable = flags.isEnabled(.enableOperatingHistory)
        #else
        let isOnAirAvailable = false
        #endif
        return MapSourcePolicy(isOnAirAvailable: isOnAirAvailable, isPremium: premiumManager.isPremiumUnlocked)
    }

    /// The map on screen.
    private var source: MapSource {
        sourcePolicy.source(saved: mapSettings.source)
    }

    private var sourcePicker: some View {
        Picker("Map", selection: Binding(
            get: { source },
            set: { newSource in
                if sourcePolicy.opensPaywall(selecting: newSource) {
                    showOnAirPaywall = true
                    return
                }
                mapSettings.source = newSource
                if newSource == .onAir {
                    UsageAnalytics.shared.recordAction(.operatingHistory, .opened, source: "map")
                }
            }
        )) {
            ForEach(MapSource.allCases) { source in
                Text(source.title).tag(source)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .overlay {
            // A segment shows only text, so the lock sits on top of it.
            if sourcePolicy.isOnAirLocked {
                HStack(spacing: 0) {
                    Color.clear
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 12)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .background(.thickMaterial, in: Self.sourcePickerShape)
        .frame(maxWidth: 420)
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .accessibilityIdentifier("picker_mapSource")
    }

    /// The outline of a segmented control: a capsule since iOS 26.
    private static var sourcePickerShape: AnyShape {
        if #available(iOS 26.0, *) { return AnyShape(Capsule()) }
        return AnyShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    // MARK: - Floating Map Controls

    private var isHeardMeEnabled: Bool {
        flags.isEnabled(.enableHeardMe)
    }

    /// Sends `heard_me` / `shown` once per session when the layer has
    /// stations on a visible map. The list sheet sends `opened` on its own.
    private func recordHeardMeLayerShown() {
        guard HeardMeStore.isLayerShown(
            flagEnabled: isHeardMeEnabled,
            layerOn: mapSettings.showHeardMe,
            mapActive: isActive && source == .lastDecode,
            stationCount: heardMe.stations.count
        ) else { return }
        UsageAnalytics.shared.recordActionOncePerSession(.heardMe, .shown)
    }

    private var trackingModeIcon: String {
        switch userTrackingMode {
        case .follow: return "location.fill"
        case .followWithHeading: return "location.north.fill"
        default: return "location"
        }
    }

    /// Tap: open the list. Long press: toggle the markers.
    private var heardMeButton: some View {
        Button {
            showHeardMeList = true
        } label: {
            HStack(spacing: 2) {
                Image(systemName: mapSettings.showHeardMe ? "ear.fill" : "ear")
                if mapSettings.showHeardMe, !heardMe.stations.isEmpty {
                    Text("\(heardMe.stations.count)")
                        .font(.caption2.monospacedDigit())
                }
            }
            .foregroundStyle(mapSettings.showHeardMe ? .orange : .primary)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button {
                mapSettings.showHeardMe.toggle()
            } label: {
                Label(mapSettings.showHeardMe ? "Hide stations that heard me" : "Show stations that heard me",
                      systemImage: mapSettings.showHeardMe ? "eye.slash" : "eye")
            }
            Picker(selection: Binding(
                get: { heardMe.window },
                set: { heardMe.window = $0 }
            )) {
                ForEach(HeardMeWindow.allCases) { window in
                    Text(window.title).tag(window)
                }
            } label: {
                Label("Window", systemImage: "clock")
            }
            .pickerStyle(.menu)
        }
        .accessibilityLabel("Stations that heard you")
        .accessibilityIdentifier("button_heardMe")
    }

    /// Cyan marker toggle plus a count of operators currently on the air.
    private var presenceButton: some View {
        Button {
            mapSettings.showPresence.toggle()
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "person.2.fill")
                if mapSettings.showPresence, !presence.visibleStations.isEmpty {
                    Text("\(presence.visibleStations.count)")
                        .font(.caption2.monospacedDigit())
                }
            }
            .foregroundStyle(mapSettings.showPresence ? .cyan : .primary)
        }
        .contentShape(Rectangle())
        .accessibilityLabel("Operators Online")
        .accessibilityIdentifier("button_presence")
    }

    /// Zoom buttons on a Mac, as in Maps. A mouse has no pinch.
    private var zoomButtons: some View {
        VStack(spacing: 0) {
            Button {
                zoomStep = MapZoomStep(zoomIn: true)
            } label: {
                Image(systemName: "plus")
                    .frame(width: 30, height: 28)
            }
            .help(Text("Zoom In"))
            .accessibilityLabel(Text("Zoom In"))
            Divider().frame(width: 20)
            Button {
                zoomStep = MapZoomStep(zoomIn: false)
            } label: {
                Image(systemName: "minus")
                    .frame(width: 30, height: 28)
            }
            .help(Text("Zoom Out"))
            .accessibilityLabel(Text("Zoom Out"))
        }
        .buttonStyle(.borderless)
        .font(.body.weight(.semibold))
        .foregroundStyle(.primary)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
    }

    private var mapControlBar: some View {
        HStack(spacing: 12) {
            Button {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.7, blendDuration: 0.3)) {
                    isControlsExpanded.toggle()
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(isControlsExpanded ? .green : .primary)
            }
            .frame(height: 30)

            if isControlsExpanded {
                Divider()

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        mapSettings.showGrids.toggle()
                    }
                } label: {
                    Image(systemName: mapSettings.showGrids ? "square.grid.3x3.fill" : "square.grid.3x3")
                        .foregroundStyle(mapSettings.showGrids ? .blue : .primary)
                }

                Divider()

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        mapSettings.showCountryCircles.toggle()
                    }
                } label: {
                    Image(systemName: mapSettings.showCountryCircles ? "circle.dotted" : "circle")
                        .foregroundStyle(mapSettings.showCountryCircles ? .blue : .primary)
                }

                Divider()

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        mapSettings.showGeodesics.toggle()
                    }
                } label: {
                    Image(systemName: mapSettings.showGeodesics ? "point.bottomleft.forward.to.point.topright.scurvepath.fill" : "point.bottomleft.forward.to.point.topright.scurvepath")
                        .foregroundStyle(mapSettings.showGeodesics ? .blue : .primary)
                }

                Divider()

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        mapSettings.showAnnotations.toggle()
                    }
                } label: {
                    Image(systemName: mapSettings.showAnnotations ? "tag.fill" : "tag")
                        .foregroundStyle(mapSettings.showAnnotations ? .blue : .primary)
                }
            }

            Divider()

            Button {
                // With location access off the button did nothing, so the
                // position never showed and nothing said why.
                if MapLocationAccess.needsSettings(CLLocationManager().authorizationStatus) {
                    showLocationAccessAlert = true
                    return
                }
                userTrackingMode = MapLocationAccess.nextTrackingMode(
                    after: userTrackingMode,
                    hasCompass: !RunningPlatform.isMac
                )
            } label: {
                Image(systemName: trackingModeIcon)
                    .foregroundStyle(userTrackingMode == .none ? Color.secondary : Color.blue)
            }

            if isHeardMeEnabled {
                Divider()

                heardMeButton
            }

            if presence.isActive {
                Divider()

                presenceButton
            }

            Divider()

            Button {
                showMapLegend.toggle()
            } label: {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
            }
            .sheet(isPresented: $showMapLegend) {
                MapLegendView(showsHeardMe: isHeardMeEnabled)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 25, style: .continuous)
                .fill(.thickMaterial)
                .shadow(color: .black.opacity(0.15), radius: 5, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 25, style: .continuous)
                .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
        )
        .frame(height: 40)
        .animation(.spring(response: 0.4, dampingFraction: 0.75, blendDuration: 0.3), value: isControlsExpanded)
    }
}

/// Compares the inputs that come from the parent so `.equatable()` can skip
/// this body when an unrelated `FT8ViewModel` property publishes. The stores
/// are still observed directly, and `onUserLocator` always forwards to the
/// same view model, so it is left out.
extension GridMapViewWrapper: Equatable {
    static func == (lhs: GridMapViewWrapper, rhs: GridMapViewWrapper) -> Bool {
        lhs.isActive == rhs.isActive
            && lhs.locators == rhs.locators
            && lhs.countries == rhs.countries
            && lhs.routePoints.count == rhs.routePoints.count
            && lhs.myCallsign == rhs.myCallsign
            && lhs.myLocator == rhs.myLocator
            && lhs.mapSettings === rhs.mapSettings
            && lhs.heardMe === rhs.heardMe
            && lhs.presence === rhs.presence
    }
}

#if canImport(FTHamPremium)
/// The On Air map's interactions, as `operating_history` actions: the
/// `statistics` ones are for the Statistics screen. Never the value tapped.
enum OnAirMapAnalytics {
    @MainActor
    static func record(_ event: StatisticsUIEvent, analytics: UsageAnalytics? = nil) {
        let analytics = analytics ?? .shared
        switch event {
        case .periodSelected:
            analytics.recordAction(.operatingHistory, .filtered, source: "period")
        case .filterApplied(let kind):
            analytics.recordAction(.operatingHistory, .filtered, source: kind)
        case .filtersCleared:
            analytics.recordAction(.operatingHistory, .cleared, source: "filters")
        case .valueSelected(let kind):
            analytics.recordActionOncePerSession(.operatingHistory, .selected, source: kind)
        case .mapLayerToggled(let layer):
            analytics.recordAction(.operatingHistory, .configured, source: "map_\(layer)")
        default:
            break
        }
    }
}
#endif

// MARK: - Location access

/// Location rules for the map's position button.
enum MapLocationAccess {
    /// Access was refused or is blocked, so only Settings can turn it on.
    static func needsSettings(_ status: CLAuthorizationStatus) -> Bool {
        status == .denied || status == .restricted
    }

    /// Off, follow, follow with heading, off. A Mac has no compass, so
    /// heading mode is skipped there.
    static func nextTrackingMode(after mode: MKUserTrackingMode, hasCompass: Bool) -> MKUserTrackingMode {
        switch mode {
        case .none: return .follow
        case .follow: return hasCompass ? .followWithHeading : .none
        default: return .none
        }
    }

    /// Where location access is turned on: the app's page in Settings, or
    /// Location Services in System Settings on a Mac.
    static func settingsURL(isMac: Bool) -> URL? {
        isMac
            ? URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
            : URL(string: UIApplication.openSettingsURLString)
    }
}
