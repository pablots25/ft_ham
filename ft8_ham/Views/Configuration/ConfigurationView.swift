//
//  ConfigurationView.swift
//  ft_ham
//
//  Created by Pablo Turrion on 10/11/25.
//

import SwiftUI

// MARK: - Configuration View

struct ConfigurationView: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @EnvironmentObject private var premiumManager: PremiumManager
    @EnvironmentObject private var flags: FeatureFlagManager
    @Binding var shouldScrollToDonations: Bool

    @State private var showHelp = false
    @State private var showSupport = false
    @State private var showPremium = false
    @State private var showWhatsNew = false
    @State private var showFeatureTour = false
    @State private var showPSKDashboard = false
    @ObservedObject private var badgeStore = SettingsNewBadgeStore.shared
    /// Feature whose locked row opened the paywall, for analytics attribution.
    @State private var paywallFeature: PremiumFeature?
    @State private var searchText = ""
    /// Log service and iCloud states for the row summaries.
    @State private var syncStates: [AnalyticsFeature: FeatureUsageState] = [:]
    /// The screen shown next to the list on a Mac.
    @State private var macSelection: SettingsDestination = .station

    private var isMacLayout: Bool { RunningPlatform.isMac }

    /// Flag `settingsDiscoverability`.
    private var isDiscoverable: Bool { flags.isEnabled(.settingsDiscoverability) }

    private var catalog: SettingsCatalog {
        SettingsCatalog(isDiscoverabilityEnabled: isDiscoverable)
    }

    var body: some View {
        Group {
            if isMacLayout {
                // Mac: the list on the left and the selected screen on the
                // right, as in System Settings, instead of pushing screens.
                HStack(spacing: 0) {
                    settingsList
                        .frame(width: 300)
                    Divider()
                    destination(for: macSelection)
                        .id(macSelection)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .trackScreen(macSelection.analyticsScreen)
                }
                // Both columns start under the status bar: the same inset on
                // the list and the screen, inside their scroll views, so the
                // first rows line up and still scroll up to the edge.
                .macSettingsTopInset()
            } else {
                settingsList
            }
        }
        .sheet(isPresented: $showSupport) {
            NavigationStack {
                SupportView()
                    .navigationTitle("Support FT HAM")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            CloseButton()
                        }
                    }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showPremium) {
            // The paywall brings its own navigation bar and close button.
            PremiumPaywallView(source: paywallFeature.map(PaywallSource.feature) ?? .screen("configuration"))
        }
        .sheet(isPresented: $showWhatsNew) {
            WhatsNewView()
                .trackScreen(.whatsNew)
        }
        .sheet(isPresented: $showFeatureTour) {
            FeatureTourView()
        }
        .sheet(isPresented: $showPSKDashboard) {
            PSKReporterDashboardView(source: .settings)
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $showHelp) {
            SafariView(url: URL(string: "https://ftham.turrion.dev/#getting-started")!)
                .ignoresSafeArea()
        }
        .onChange(of: shouldScrollToDonations) { shouldScroll in
            if shouldScroll {
                showSupport = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    shouldScrollToDonations = false
                }
            }
        }
    }

    private var settingsList: some View {
        List {
            if searchText.isEmpty {
                sectionedList
            } else {
                searchResultsList
            }
        }
        .listStyle(.plain)
        // Also runs on the way back from a pushed screen.
        .onAppear(perform: refreshSyncStates)
        // On a Mac the list stays on screen while a setting changes.
        .onReceive(
            NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
                .debounce(for: .seconds(0.5), scheduler: RunLoop.main)
        ) { _ in
            if isMacLayout { refreshSyncStates() }
        }
        .onChange(of: macSelection) { _ in refreshSyncStates() }
        .searchable(text: $searchText, prompt: "Search settings…")
        .onChange(of: searchText) { text in
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            SettingsAnalytics.recordSearch()
            SettingsListTip.searchUsed()
        }
    }

    /// Highlights the row of the screen shown on the right, on a Mac.
    private func macRowBackground(_ destination: SettingsDestination) -> Color? {
        isMacLayout && macSelection == destination ? Color.accentColor.opacity(0.18) : nil
    }

    // MARK: - Sectioned List (default state)

    @ViewBuilder
    private var sectionedList: some View {
        Group {
            Section {
                accountRow
            }

            if isDiscoverable {
                Section {
                    SettingsListTip(hasNewRows: !shownBadges.isEmpty)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            }

            // Sections are laid out one by one rather than through a
            // ForEach over `groups`: a List with a ForEach of Sections jumps
            // to the bottom when a flag flips and a row disappears.
            section(for: catalog.radioGroup)
            section(for: catalog.operatingGroup) {
                whoHearsMeRow
            }
            #if canImport(FTHamPremium)
            section(for: catalog.logbookGroup)
            #endif

            if !premiumManager.isPremiumUnlocked {
                premiumSection
            }

            // MARK: Help
            Section {
                Button {
                    showHelp = true
                } label: {
                    ExternalActionRow(title: "Getting Started", systemImage: "book")
                }

                if isDiscoverable {
                    if AppVersionManager.shared.whatsNewContent != nil {
                        Button {
                            SettingsAnalytics.recordOpened("whats_new")
                            showWhatsNew = true
                        } label: {
                            Label("What's New", systemImage: "sparkles")
                        }
                        .accessibilityIdentifier("button_whatsNew")
                    }

                    Button {
                        SettingsAnalytics.recordOpened("feature_tour")
                        showFeatureTour = true
                    } label: {
                        Label("onb_feature_tour", systemImage: "rectangle.stack")
                    }
                    .accessibilityIdentifier("button_featureTour")
                }

                row(for: catalog.tutorialsItem)

                if flags.isEnabled(.communityLink) {
                    Button {
                        CommunityForum.open()
                    } label: {
                        ExternalActionRow(title: "Community", systemImage: "bubble.left.and.bubble.right")
                    }
                    .accessibilityIdentifier("button_community")
                }

                Button {
                    if let url = URL(string: "mailto:ftham@turrion.dev?subject=FT8%20Ham%20App%20Feedback") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    ExternalActionRow(title: "Send Feedback", systemImage: "envelope")
                }

                if flags.isEnabled(.donationsEnabled) {
                    Button {
                        showSupport = true
                    } label: {
                        ExternalActionRow(title: "Support FT HAM", systemImage: "heart")
                    }
                }
            } header: {
                Text("Help")
            }

            // MARK: About
            Section {
                row(for: catalog.legalItem)
            } header: {
                Text("About")
            } footer: {
                versionFooter
            }

            #if DEBUG
            Section {
                row(for: catalog.debugItem)
            } header: {
                Text("Debug")
            }
            #endif
        }
        .padding(.horizontal)
    }

    /// Account-style row at the top, in the manner of the Apple Account row
    /// in Settings: who is operating, from where, and on which tier. Leads
    /// to the Station screen, where those details are edited.
    private var accountRow: some View {
        let callsign = viewModel.callsign.trimmingCharacters(in: .whitespacesAndNewlines)
        let locator = viewModel.locator.trimmingCharacters(in: .whitespacesAndNewlines)
        let tier = premiumManager.isPremiumUnlocked
            ? String(localized: "Premium")
            : String(localized: "Free")
        let details = [locator, tier].filter { !$0.isEmpty }.joined(separator: " · ")

        return settingsLink(to: .station) {
            HStack(spacing: 14) {
                ZStack {
                    Circle()
                        .fill(Color.accentColor.gradient)
                    Image(systemName: "antenna.radiowaves.left.and.right")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 2) {
                    if callsign.isEmpty {
                        Text("Set up your station")
                            .font(.title3.weight(.semibold))
                        Text("Callsign and locator")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(callsign)
                            .font(.title3.weight(.semibold))
                        Text(details)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(macRowBackground(.station))
        .listRowSeparator(.hidden, edges: .top)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("row_account")
    }

    /// Entry point for free users. The paywall it opens also restores a
    /// purchase made on another device or before a reinstall.
    private var premiumSection: some View {
        Section {
            Button {
                paywallFeature = nil
                showPremium = true
            } label: {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Become Premium")
                        if isDiscoverable {
                            Text("CAT control, PSK Reporter, logbook sync and more")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } icon: {
                    Image(systemName: "star")
                }
            }
            .accessibilityIdentifier("button_become_premium")
        } header: {
            Text("Premium")
        }
    }

    // MARK: - Rows

    /// A locked row for gated features, a navigation link otherwise. The
    /// subtitle names the row's group in search results.
    @ViewBuilder
    private func row(
        for item: SettingsItem,
        title: String? = nil,
        subtitle: String? = nil,
        onOpen: (() -> Void)? = nil
    ) -> some View {
        if let feature = item.premiumFeature, !premiumManager.isPremiumUnlocked {
            PremiumLockedRow(feature: feature, title: title ?? item.title, systemImage: item.systemImage) {
                onOpen?()
                presentPaywall(for: feature)
            }
        } else {
            settingsLink(to: item.destination, onOpen: onOpen) {
                HStack {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title ?? item.title)
                            if let subtitle {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } icon: {
                        Image(systemName: item.systemImage)
                    }
                    // Search rows keep their two lines only: the summary and
                    // badge belong to the list.
                    if subtitle == nil && isDiscoverable {
                        Spacer(minLength: 8)
                        if let badge = newBadge(for: item.destination) {
                            SettingsNewBadgeLabel()
                                .accessibilityIdentifier("badge_new_\(badge.rawValue)")
                        }
                        if let summary = SettingsRowSummary.text(for: item.destination, snapshot: rowSnapshot) {
                            Text(summary)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .listRowBackground(macRowBackground(item.destination))
        }
    }

    /// Pushes the screen on iPhone and iPad. On a Mac it selects the screen
    /// shown next to the list.
    @ViewBuilder
    private func settingsLink<Label: View>(
        to destination: SettingsDestination,
        onOpen: (() -> Void)? = nil,
        @ViewBuilder label: () -> Label
    ) -> some View {
        if isMacLayout {
            Button {
                onOpen?()
                markBadgeSeen(for: destination)
                macSelection = destination
            } label: {
                label()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink {
                self.destination(for: destination)
                    .trackScreen(destination.analyticsScreen)
                    .onAppear {
                        onOpen?()
                        markBadgeSeen(for: destination)
                    }
            } label: {
                label()
            }
        }
    }

    private func presentPaywall(for feature: PremiumFeature) {
        paywallFeature = feature
        showPremium = true
    }

    private func section<Extra: View>(
        for group: SettingsGroup,
        @ViewBuilder extra: () -> Extra = { EmptyView() }
    ) -> some View {
        Section {
            ForEach(visibleItems(in: group)) { item in
                row(for: item)
            }
            extra()
        } header: {
            Text(group.title)
        }
    }

    private func visibleItems(in group: SettingsGroup) -> [SettingsItem] {
        group.items.filter { item in
            item.flag.map { flags.isEnabled($0) } ?? true
        }
    }

    /// The PSK Reporter dashboard, one tap from the list for Premium
    /// operators instead of a button at the bottom of PSK Reporter.
    @ViewBuilder
    private var whoHearsMeRow: some View {
        if isDiscoverable
            && flags.isEnabled(.enablePSKReporterDashboard)
            && premiumManager.isPremiumUnlocked {
            Button {
                if badgeStore.markSeen(.whoHearsMe, isPremium: true, isEnabled: flags.isEnabled) {
                    SettingsAnalytics.recordNewBadgeOpened(.whoHearsMe)
                }
                refreshNewRowsTip()
                SettingsAnalytics.recordOpened("who_hears_me")
                showPSKDashboard = true
            } label: {
                HStack {
                    Label("Who hears me", systemImage: "chart.bar.doc.horizontal")
                    Spacer(minLength: 8)
                    if isBadgeShown(.whoHearsMe) {
                        SettingsNewBadgeLabel()
                    }
                }
            }
            .accessibilityIdentifier("row_whoHearsMe")
        }
    }

    // MARK: - "New" badges

    private var shownBadges: [SettingsNewBadge] {
        badgeStore.shownBadges(isPremium: premiumManager.isPremiumUnlocked, isEnabled: flags.isEnabled)
    }

    private func isBadgeShown(_ badge: SettingsNewBadge) -> Bool {
        badgeStore.isShown(badge, isPremium: premiumManager.isPremiumUnlocked, isEnabled: flags.isEnabled)
    }

    private func newBadge(for destination: SettingsDestination) -> SettingsNewBadge? {
        SettingsNewBadge.allCases.first { $0.destination == destination && isBadgeShown($0) }
    }

    private func markBadgeSeen(for destination: SettingsDestination) {
        guard let badge = SettingsNewBadge.allCases.first(where: { $0.destination == destination }) else { return }
        if badgeStore.markSeen(badge, isPremium: premiumManager.isPremiumUnlocked, isEnabled: flags.isEnabled) {
            SettingsAnalytics.recordNewBadgeOpened(badge)
        }
        refreshNewRowsTip()
    }

    private func refreshNewRowsTip() {
        if shownBadges.isEmpty { SettingsListTip.newRowsSeen() }
    }

    // MARK: - Row summaries

    private var rowSnapshot: SettingsRowSnapshot {
        let band = viewModel.effectiveBand
        let automation = [
            viewModel.autoRXAtStart,
            viewModel.autoCQReplyEnabled,
            viewModel.autoSequencingEnabled,
            viewModel.autoQSOLogging,
            viewModel.holdTXFrequency,
        ]
        let watchesStations = !viewModel.watchedCallsignsStorage
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return SettingsRowSnapshot(
            isFT4: viewModel.isFT4,
            band: band == .custom || band == .unknown ? nil : band.rawValue,
            automationTogglesOn: automation.filter { $0 }.count,
            alertsOn: viewModel.callAlertSound || viewModel.callAlertHaptic
                || viewModel.callAlertNotification
                || (watchesStations && viewModel.watchAlertEnabled),
            pskReporterOn: viewModel.pskReporterEnabled,
            udpServerOn: viewModel.udpServerEnabled,
            syncStates: syncStates
        )
    }

    private func refreshSyncStates() {
        guard isDiscoverable else { return }
        let states = FeatureStateCollector.current()
        if states != syncStates { syncStates = states }
    }

    // MARK: - Search Results

    @ViewBuilder
    private var searchResultsList: some View {
        if filteredItems.isEmpty {
            Section {
                Text("No results for \"\(searchText)\"")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .listRowBackground(Color.clear)
            }
        } else {
            Section("Results") {
                ForEach(filteredItems) { match in
                    row(for: match.item, title: match.title, subtitle: match.subtitle) {
                        SettingsAnalytics.recordSearchResultOpened(match)
                    }
                }
            }
            .padding(.horizontal)
        }
    }

    private var filteredItems: [SettingsSearchMatch] {
        SettingsSearch.results(
            for: searchText,
            in: catalog.searchableGroups,
            includeEntries: true,
            isEnabled: flags.isEnabled
        )
    }

    /// Bands with an FT8 dial frequency, as offered by the band-hop editor.
    static var bandHopBands: [String] {
        FT8Message.Band.allCases
            .filter { $0.frequency(for: .ft8) != nil && $0 != .custom && $0 != .unknown }
            .map(\.rawValue)
    }

    // MARK: - Navigation Destinations

    @ViewBuilder
    private func destination(for dest: SettingsDestination) -> some View {
        switch dest {
        case .station:
            StationSettingsView().padding(.horizontal)
        case .radio:
            RadioSettingsView().padding(.horizontal)
        case .audio:
            AudioSettingsView().padding(.horizontal)
        case .automation:
            AutomationSettingsView(title: isDiscoverable ? "Automation" : "Behavior")
                .padding(.horizontal)
        case .display:
            DisplaySettingsView(includesAlerts: !isDiscoverable).padding(.horizontal)
        case .alerts:
            AlertsSettingsView().padding(.horizontal)
        case .waterfall:
            WaterfallSettingsView().padding(.horizontal)
        case .reporting:
            ReportingSettingsView().padding(.horizontal)
        case .udpServer:
            UDPServerSettingsView().padding(.horizontal)
        #if canImport(FTHamPremium)
        case .catControl:
            CatSettingsView(initialFrequencyMHz: viewModel.catDialFrequencyMHz)
                .padding(.horizontal)
        case .bandHopping:
            BandHopSettingsView(allowedBands: Self.bandHopBands)
        case .iCloudSync:
            ICloudSyncSettingsView()
        case .qrzLogbook:
            ScrollView {
                QRZSettingsView()
                    .padding(.horizontal)
                    .padding(.bottom, 20)
            }
            .navigationTitle("QRZ Logbook")
            .navigationBarTitleDisplayMode(.inline)
        case .loTW:
            ScrollView {
                LoTWSettingsView()
                    .padding(.horizontal)
                    .padding(.bottom, 20)
            }
            .navigationTitle("LoTW")
            .navigationBarTitleDisplayMode(.inline)
        case .eQSL:
            ScrollView {
                eQSLSettingsView()
                    .padding(.horizontal)
                    .padding(.bottom, 20)
            }
            .navigationTitle("eQSL")
            .navigationBarTitleDisplayMode(.inline)
        #endif
        case .tutorials:
            TutorialsSettingsView().padding(.horizontal)
        #if DEBUG
        case .debug:
            DebugSettingsView().padding(.horizontal)
        #endif
        case .legal:
            LegalAndPrivacyView().padding(.horizontal)
        }
    }

    // MARK: - Version Footer

    private var versionFooter: some View {
        VStack(spacing: 4) {
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
               let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
                Text(String(format: String(localized: "Version %@ (Build %@)"), version, build))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .multilineTextAlignment(.center)
        .padding(.top, 8)
    }
}

/// The "New" capsule on a settings row added in this update.
private struct SettingsNewBadgeLabel: View {
    var body: some View {
        Text("New")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.accentColor))
            .accessibilityLabel(Text("New"))
    }
}

private struct ExternalActionRow: View {
    let title: LocalizedStringKey
    let systemImage: String

    var body: some View {
        HStack {
            Label(title, systemImage: systemImage)
            Spacer()
            Image(systemName: "arrow.up.right")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
    }
}

#Preview("ConfigurationView") {
    NavigationStack {
        ConfigurationView(shouldScrollToDonations: .constant(false))
            .navigationTitle("Configuration")
            .navigationBarTitleDisplayMode(.inline)
    }
    .environmentObject(
        FT8ViewModel(
            txMessages: PreviewMocks.txMessages,
            rxMessages: PreviewMocks.rxMessages
        )
    )
    .environmentObject(FeatureFlagManager.shared)
}
