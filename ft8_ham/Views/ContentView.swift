//
//  ContentView.swift
//  ft_ham
//
//  Created by Pablo Turrion on 18/10/25.
//

import SwiftUI
import Combine

// MARK: - Main view

struct ContentView: View {
    /// Deliberately NOT observed: this view hosts all five tabs, so observing
    /// the whole view model would re-evaluate the entire app on every publish
    /// (each decoded message, each settings write, each CAT poll...). The few
    /// values it needs are read from `viewModel.rootState` instead.
    let viewModel: FT8ViewModel
    @ObservedObject private var root: RootUIState
    @EnvironmentObject private var flags: FeatureFlagManager
    @StateObject private var progressVM = ProgressViewModel()
    @ObservedObject private var prompts = InAppPrompts.shared
    @ObservedObject private var macView = MacViewSettings.shared
    @ObservedObject private var settingsBadges = SettingsNewBadgeStore.shared
    @ObservedObject private var premiumForBadges = PremiumManager.shared
    private let mapSettings = MapSettingsModel.shared

    init(viewModel: FT8ViewModel) {
        self.viewModel = viewModel
        self._root = ObservedObject(wrappedValue: viewModel.rootState)
    }
    @AppStorage("hasAcceptedTerms") private var hasAcceptedTerms: Bool = false
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding: Bool = false
    @AppStorage("hasCompletedInitialPermissionFlow") private var hasCompletedInitialPermissionFlow: Bool = false
    @AppStorage("autoRXAtStart") private var autoRXAtStart: Bool = false
    @AppStorage("hasLaunchedBefore") private var hasLaunchedBefore: Bool = false
    @AppStorage("lastSelectedTab") private var lastSelectedTab: Int = 0
    @AppStorage(MessagesGuidePrompt.seenKey) private var hasSeenMessagesGuide: Bool = false
    @AppStorage(PSKReporterOptInPrompt.shownKey) private var hasShownPSKReporterPrompt: Bool = false

    @State private var selectedTab: Int = 0
    @State private var showConfigAlert = false
    @State private var shouldNavigateToConfiguration = false
    @State private var shouldScrollToDonations = false
    @State private var isPresentingOnboarding = false
    @State private var isPresentingLicense = false
    @State private var isPresentingWhatsNew = false
    @State private var isPresentingRevocationAlert = false
    @State private var isPresentingMessagesGuide = false
    @State private var isPresentingPSKReporterPrompt = false
    /// Set when the operator taps "Start receiving" on the last onboarding
    /// step. RX then starts once every launch prompt is out of the way.
    @State private var startRXAfterOnboarding = false
    /// Bumped when the app becomes active so the slot bar resyncs at once.
    @State private var progressResyncToken = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    var body: some View {
        mainLayout
            .toast($root.toast)
            // 1) Onboarding first
            .fullScreenCover(isPresented: $isPresentingOnboarding) {
                OnboardingView { exit in
                    startRXAfterOnboarding = exit == .startReceiving
                }
                    .interactiveDismissDisabled(true)
                    .onAppear { AnalyticsManager.shared.trackScreen(.onboarding) }
            }
            // 2) License/Terms second
            .fullScreenCover(isPresented: $isPresentingLicense) {
                TermsSheet(hasAcceptedTerms: $hasAcceptedTerms)
                    .interactiveDismissDisabled(true)
                    .onAppear { AnalyticsManager.shared.trackScreen(.terms) }
            }
            // 3) What's New third
            .fullScreenCover(isPresented: $isPresentingWhatsNew) {
                WhatsNewView()
                    .onAppear { AnalyticsManager.shared.trackScreen(.whatsNew) }
            }
            // Messages Guide, once, the first time TX/RX is shown
            .sheet(isPresented: $isPresentingMessagesGuide) {
                MessageColorLegendView()
            }
            // 4) Premium revocation alert
            .alert("Microphone access is off", isPresented: $root.showMicrophoneAccessAlert) {
                Button("Open Settings") {
                    if let url = MicrophonePermission.settingsURL(isMac: RunningPlatform.isMac) {
                        UIApplication.shared.open(url)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("FT Ham needs the microphone to hear your radio. Turn on microphone access for FT Ham in Settings.")
            }
            .alert("Premium Access Removed", isPresented: $isPresentingRevocationAlert) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your premium access has been removed. If this is unexpected, please contact Apple Support.")
            }
            .onReceive(NotificationCenter.default.publisher(for: .premiumRevoked)) { _ in
                isPresentingRevocationAlert = true
            }
            // Same notice as the toggle in Settings: reporting only starts
            // when the operator taps "Turn On".
            .alert("Share your receptions?", isPresented: $isPresentingPSKReporterPrompt) {
                Button("Turn On") {
                    viewModel.pskReporterPrivacyAccepted = true
                    viewModel.pskReporterEnabled = true
                    PSKReporterOptInPromptAnalytics.answered(turnedOn: true)
                }
                Button("Not now", role: .cancel) {
                    PSKReporterOptInPromptAnalytics.answered(turnedOn: false)
                }
            } message: {
                Text("FT Ham will send the stations you decode to PSK Reporter: their callsigns, frequency, mode and signal strength, along with your callsign, grid and app version. Anyone can see these reports on pskreporter.info. You can turn this off at any time.")
            }
            // Premium can be confirmed by StoreKit after launch, or bought
            // later in the session.
            .onReceive(
                PremiumManager.shared.$hasLoadedPremiumStatus
                    .combineLatest(PremiumManager.shared.$isPremiumUnlocked)
                    .removeDuplicates { $0 == $1 }
                    .receive(on: RunLoop.main)
            ) { _ in
                presentPSKReporterPromptIfNeeded()
            }
            .onReceive(GuidanceCoordinator.shared.$activeTutorial.receive(on: RunLoop.main)) { tutorial in
                if tutorial == nil { presentPSKReporterPromptIfNeeded() }
            }
            .task {
                // Set initial tab on first launch: TX/RX after the onboarding,
                // Configuration when onboarding was already done. Otherwise
                // the last used tab.
                let initialTab = selectedTab
                if !hasLaunchedBefore {
                    selectedTab = hasCompletedOnboarding
                        ? AppTab.configuration.rawValue
                        : AppTab.transmissions.rawValue
                    hasLaunchedBefore = true
                } else {
                    selectedTab = lastSelectedTab
                }
                // A changed tab is logged by `onChange(of: selectedTab)`.
                if selectedTab == initialTab { trackSelectedTab() }
                // Users who completed onboarding before the permission flow existed
                // are grandfathered in — their OS dialogs were triggered by the old code.
                if hasCompletedOnboarding && !hasCompletedInitialPermissionFlow {
                    hasCompletedInitialPermissionFlow = true
                }
                // Decide which prompt to show at launch
                // Skip all full-screen covers in UI tests — the onboarding / terms
                // covers would block every interaction target on a fresh simulator.
                if !AppEnvironment.current.isUITest {
                    if !hasCompletedOnboarding {
                        isPresentingOnboarding = true
                    } else if !hasAcceptedTerms {
                        isPresentingLicense = true
                    } else if AppVersionManager.shared.shouldShowWhatsNew {
                        isPresentingWhatsNew = true
                    } else if !root.settingsLoaded {
                        showConfigAlert = true
                        shouldNavigateToConfiguration = true
                    }
                }
                // After the decision above: on a fresh install this stores the
                // version What's New compares against on the next update.
                // Before What's New stores its baseline: a fresh install
                // has none yet, so no "New" badge shows in Settings.
                SettingsNewBadgeStore.shared.recordBaselineIfNeeded()
                AppVersionManager.shared.recordInstallBaselineIfNeeded()
                // Once UI is ready, evaluate RX start
                evaluateAutoRX()
                presentMessagesGuideIfNeeded()
                GuidanceCoordinator.shared.setBlocked(isGuidanceBlocked)
                presentPSKReporterPromptIfNeeded()
            }
            .onChange(of: hasCompletedOnboarding) { completed in
                if completed {
                    isPresentingOnboarding = false
                    // Both ways out of the onboarding land on TX/RX.
                    selectedTab = AppTab.transmissions.rawValue
                    presentMessagesGuideIfNeeded()
                    if !hasAcceptedTerms {
                        isPresentingLicense = true
                    } else if AppVersionManager.shared.shouldShowWhatsNew {
                        isPresentingWhatsNew = true
                    } else {
                        scheduleSettingsCheckIfNeeded()
                        evaluateAutoRX()
                    }
                } else {
                    // If onboarding was reset (e.g. from ConfigurationView), show it immediately
                    isPresentingOnboarding = true
                }
            }
            .onChange(of: hasAcceptedTerms) { accepted in
                if accepted {
                    if AppVersionManager.shared.shouldShowWhatsNew {
                        isPresentingWhatsNew = true
                    } else {
                        scheduleSettingsCheckIfNeeded()
                        evaluateAutoRX()
                    }
                }
            }
            .onChange(of: isPresentingWhatsNew) { isPresented in
                if !isPresented {
                    scheduleSettingsCheckIfNeeded()
                    evaluateAutoRX()
                    presentMessagesGuideIfNeeded()
                }
            }
            .onChange(of: showConfigAlert) { isShowing in
                if !isShowing { presentMessagesGuideIfNeeded() }
            }
            // Tutorials wait for every launch prompt, alert and sheet above.
            .onChange(of: isGuidanceBlocked) { blocked in
                GuidanceCoordinator.shared.setBlocked(blocked)
                if !blocked { presentPSKReporterPromptIfNeeded() }
            }
            .onChange(of: autoRXAtStart) { enabled in
                if enabled {
                    evaluateAutoRX()
                } else {
                    // Stop RX immediately if user disables toggle
                    Task { @MainActor in
                        await viewModel.stopSequencer()
                    }
                }
            }
            .onChange(of: selectedTab) { newTab in
                lastSelectedTab = newTab
                trackSelectedTab()
                presentMessagesGuideIfNeeded()
            }
            .onChange(of: root.settingsLoaded) { loaded in
                if loaded && autoRXAtStart {
                    evaluateAutoRX()
                }
                if loaded { presentPSKReporterPromptIfNeeded() }
            }
            .onChange(of: prompts.shouldNavigateToDonations) { shouldNavigate in
                if shouldNavigate {
                    selectedTab = 4 // Navigate to Configuration tab
                    prompts.shouldNavigateToDonations = false
                    // Both old and new config views observe shouldScrollToDonations:
                    // - Old view scrolls to the donations section
                    // - New view presents the Support sheet
                    shouldScrollToDonations = true
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .navigateToConfiguration)) { _ in
                selectedTab = 4
            }
            // Deferred a run loop turn: `@Published` emits before the value is
            // stored, so `consume()` would still read the old one.
            .onReceive(TabRouter.shared.$pendingTab.compactMap { $0 }.receive(on: RunLoop.main)) { _ in
                if let tab = TabRouter.shared.consume() { selectedTab = tab.rawValue }
            }
    }

    /// Settings rows with a "New" badge, shown on the Settings tab (flag
    /// `settingsDiscoverability`; the store checks the flags).
    private var newSettingsRowCount: Int {
        settingsBadges.shownBadges(
            isPremium: premiumForBadges.isPremiumUnlocked,
            isEnabled: flags.isEnabled
        ).count
    }

    /// Logs the `screen_view` of the selected tab. Driven by `selectedTab`
    /// rather than each tab's `onAppear`: at launch the TabView renders the
    /// first tab before the saved one is restored, which would log a TX/RX
    /// view nobody saw.
    private func trackSelectedTab() {
        guard let tab = AppTab(rawValue: selectedTab) else { return }
        let showsDashboard = viewModel.selectedViewMode == .dashboard
            && DashboardRootView.isDashboardEnabled(flags: flags, premiumManager: .shared)
        AnalyticsManager.shared.trackScreen(.forTab(tab, showsDashboard: showsDashboard))
    }

    // MARK: - Main Layout
    
    private var mainLayout: some View {
        GeometryReader { geo in
            let isIPad = UIDevice.current.userInterfaceIdiom == .pad
            // Not width > height: the keyboard shortens the layout, and on a
            // small iPhone in portrait that could pass for landscape.
            let isPhoneLandscape = !isIPad && verticalSizeClass == .compact

            Group {
                if MacLayoutPolicy.usesSidebar(isMac: RunningPlatform.isMac) {
                    // On a Mac: a sidebar instead of the tab bar, with the
                    // header above the selected section only.
                    // The sidebar collapses with its own toggle, the View
                    // menu (Ctrl-Cmd-S) or the header button, and the detail
                    // column takes the full width. The detail navigation bar
                    // stays hidden to give the header and dashboard the full
                    // height, so the header offers the way back.
                    NavigationSplitView(columnVisibility: sidebarVisibility) {
                        List(AppTab.allCases, selection: sidebarSelection) { tab in
                            Label(tab.title, systemImage: tab.systemImage)
                                .tag(tab)
                        }
                        .navigationTitle("FT Ham")
                        .navigationSplitViewColumnWidth(min: 170, ideal: 200, max: 260)
                    } detail: {
                        // The header is a bar the content scrolls under, as
                        // a toolbar is. Stacked above it, scrolled rows were
                        // cut flat at its edge.
                        tabContent(AppTab(rawValue: selectedTab) ?? .transmissions)
                            .safeAreaInset(edge: .top, spacing: 0) {
                                headerMac
                                    .background(.bar)
                            }
                            .toolbar(.hidden, for: .navigationBar)
                            .macDetailBesideSidebar()
                    }
                    .navigationSplitViewStyle(.balanced)
                } else {
                    VStack(spacing: 0) {
                        // MARK: - Header

                        // The header sits outside the TabView, so it gets the
                        // system background itself. Without it, whatever is
                        // behind shows through, black in light mode too.
                        Group {
                            if isIPad {
                                headerIPad
                            } else if isPhoneLandscape {
                                headerLandscape
                            } else {
                                headerPortrait(geo: geo)
                            }
                        }
                        .background(Color(.systemBackground).ignoresSafeArea(edges: [.top, .horizontal]))
                        // Above the tabs: in landscape the navigation bars
                        // reach up behind it (see LandscapeNavigationBar).
                        .zIndex(1)

                        // MARK: - TabView
                        // Note: Not all tabs need NavigationStack. Only tabs with navigation bars,
                        // toolbar items, or deep navigation (Logbook, Configuration) are wrapped.
                        // Tabs 0-2 use direct views without navigation chrome.

                        TabView(selection: $selectedTab) {
                            ForEach(AppTab.allCases) { tab in
                                tabContent(tab, isPhoneLandscape: isPhoneLandscape)
                                    .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                                    .badge(tab == .configuration ? newSettingsRowCount : 0)
                                    .tag(tab.rawValue)
                            }
                        }
                    }
                }
            }
            .alert("Callsign and Locator not configured", isPresented: $showConfigAlert) {
                Button("OK") {
                    if shouldNavigateToConfiguration {
                        selectedTab = 4
                        shouldNavigateToConfiguration = false
                    }
                }
            } message: {
                Text("Please fill in your callsign and locator in the Configuration tab to start using the app")
            }
            .onAppear {
                // Rating, sharing and donation prompts come last: never over a
                // launch prompt or a first-run tutorial.
                if hasCompletedOnboarding && hasAcceptedTerms && hasCompletedInitialPermissionFlow && root.settingsLoaded
                    && !isGuidanceBlocked && GuidanceCoordinator.shared.isIdle {
                    InAppPrompts.shared.checkPrompts()
                }
            }
            .sheet(isPresented: $root.showFreeTextSheet) {
                FreeTextTXView()
                    .environmentObject(viewModel)
            }
        }
    }
    
    /// The Mac sidebar's visibility, kept in `MacViewSettings` so the View
    /// menu can toggle it and the choice survives a relaunch.
    private var sidebarVisibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { MacLayoutPolicy.splitVisibility(showsSidebar: macView.showsSidebar) },
            set: { macView.showsSidebar = MacLayoutPolicy.showsSidebar(for: $0) }
        )
    }

    /// The sidebar selection, stored as the same tab index the tab bar uses.
    private var sidebarSelection: Binding<AppTab?> {
        Binding(
            get: { AppTab(rawValue: selectedTab) },
            set: { if let tab = $0 { selectedTab = tab.rawValue } }
        )
    }

    /// One section of the app, shared by the tab bar and the Mac sidebar.
    /// Its `screen_view` comes from `trackSelectedTab`, driven by
    /// `selectedTab` (the sidebar sets it too), not from each section's
    /// `onAppear`.
    @ViewBuilder
    private func tabContent(_ tab: AppTab, isPhoneLandscape: Bool = false) -> some View {
        switch tab {
        case .transmissions:
            TransmissionRootView()
                .environmentObject(mapSettings)
        case .waterfall:
            FullScreenWaterfallView()
        case .map:
            MapTabView(isSelected: selectedTab == AppTab.map.rawValue)
        case .logbook:
            NavigationStack {
                LogbookView()
            }
            .padding(.top, -LandscapeNavigationBar.emptyGap(isPhoneLandscape: isPhoneLandscape))
        case .configuration:
            NavigationStack {
                if flags.isEnabled(.newConfigView) {
                    ConfigurationView(shouldScrollToDonations: $shouldScrollToDonations)
                        .navigationTitle("Configuration")
                        .navigationBarTitleDisplayMode(.inline)
                } else {
                    LegacyConfigurationView(shouldScrollToDonations: $shouldScrollToDonations)
                        .navigationTitle("Configuration")
                        .navigationBarTitleDisplayMode(.inline)
                }
            }
            .padding(.top, -LandscapeNavigationBar.emptyGap(isPhoneLandscape: isPhoneLandscape))
        }
    }

    // MARK: - Prompt sequencing helpers
    /// Anything on screen, or due, that a first-run tutorial must not cover:
    /// launch covers, the settings alert, the Messages Guide (shown or still
    /// owed on TX/RX), the revocation alert and in-app prompts. UI tests skip
    /// the launch flow, so tutorials keep their old behaviour there.
    private var isGuidanceBlocked: Bool {
        guard !AppEnvironment.current.isUITest else { return false }
        let messagesGuideOwed = !hasSeenMessagesGuide && AppTab(rawValue: selectedTab) == .transmissions
        return !hasCompletedOnboarding || !hasAcceptedTerms
            || isPresentingOnboarding || isPresentingLicense || isPresentingWhatsNew
            || showConfigAlert || isPresentingMessagesGuide || isPresentingRevocationAlert
            || messagesGuideOwed || prompts.isPresentingPrompt
            || isPresentingPSKReporterPrompt
    }

    /// Offers PSK Reporter once to Premium operators who never decided about
    /// it. Waits for every launch prompt, tutorial and in-app prompt, then
    /// checks again after a moment in case something took the screen.
    private func presentPSKReporterPromptIfNeeded() {
        guard shouldPresentPSKReporterPrompt else { return }
        Task { @MainActor in
            try? await Task.sleep(for: PSKReporterOptInPrompt.presentationDelay)
            guard shouldPresentPSKReporterPrompt else { return }
            hasShownPSKReporterPrompt = true
            isPresentingPSKReporterPrompt = true
            PSKReporterOptInPromptAnalytics.shown()
        }
    }

    private var shouldPresentPSKReporterPrompt: Bool {
        let premium = PremiumManager.shared
        let isBlocked = AppEnvironment.current.isUITest
            || isGuidanceBlocked || !GuidanceCoordinator.shared.isIdle
            || !hasCompletedInitialPermissionFlow
        return PSKReporterOptInPrompt.shouldPresent(
            flagEnabled: flags.isEnabled(.pskReporterOptInPrompt),
            hasLoadedPremiumStatus: premium.hasLoadedPremiumStatus,
            isPremium: premium.isPremiumUnlocked,
            reportingEnabled: viewModel.pskReporterEnabled,
            privacyAccepted: viewModel.pskReporterPrivacyAccepted,
            alreadyShown: hasShownPSKReporterPrompt,
            hasStation: root.settingsLoaded
                && !viewModel.callsign.trimmingCharacters(in: .whitespaces).isEmpty
                && !viewModel.locator.trimmingCharacters(in: .whitespaces).isEmpty,
            isBlocked: isBlocked
        )
    }

    /// Anything on screen, or still to come, that the guide must not cover.
    private var isMessagesGuideBlocked: Bool {
        AppEnvironment.current.isUITest
            || !hasCompletedOnboarding || !hasAcceptedTerms
            || isPresentingOnboarding || isPresentingLicense || isPresentingWhatsNew
            || showConfigAlert || isPresentingMessagesGuide
            || !GuidanceCoordinator.shared.isIdle
    }

    /// Shows the Messages Guide the first time the TX/RX tab is on screen.
    /// Waits a moment so a dismissing cover or tab switch can finish, then
    /// checks again in case something else took the screen meanwhile.
    private func presentMessagesGuideIfNeeded() {
        guard MessagesGuidePrompt.shouldPresent(
            tab: AppTab(rawValue: selectedTab),
            hasSeen: hasSeenMessagesGuide,
            isBlocked: isMessagesGuideBlocked
        ) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: MessagesGuidePrompt.presentationDelay)
            guard MessagesGuidePrompt.shouldPresent(
                tab: AppTab(rawValue: selectedTab),
                hasSeen: hasSeenMessagesGuide,
                isBlocked: isMessagesGuideBlocked
            ) else { return }
            hasSeenMessagesGuide = true
            isPresentingMessagesGuide = true
        }
    }

    private func scheduleSettingsCheckIfNeeded() {
        // Avoid showing settings alert while a full-screen cover is presented
        guard !isPresentingOnboarding,
              !isPresentingLicense,
              !isPresentingWhatsNew else { return }
        if !root.settingsLoaded {
            showConfigAlert = true
            shouldNavigateToConfiguration = true
        }
    }
    
    // MARK: - Auto RX orchestration
    private func evaluateAutoRX() {
        // Gates: onboarding complete, terms accepted, permissions flow done, settings valid, and autoRX enabled
        guard hasCompletedOnboarding,
              hasAcceptedTerms,
              hasCompletedInitialPermissionFlow,
              root.settingsLoaded,
              autoRXAtStart || startRXAfterOnboarding else {
            return
        }
        // Do not start during full-screen overlays
        guard !isPresentingOnboarding,
              !isPresentingLicense,
              !isPresentingWhatsNew else { return }
        // The onboarding request is used once, whether or not RX was running.
        startRXAfterOnboarding = false
        // Prevent double start
        guard !viewModel.isSequencerRunning else { return }
        // Start RX
        viewModel.startSequencer()
    }
    
    /// Map tab. Observes the view model here (not in `ContentView`) so only
    /// this subtree is re-evaluated when worked locators/countries change.
    struct MapTabView: View {
        @EnvironmentObject private var viewModel: FT8ViewModel
        /// The tab bar builds every tab's view up front, which would create
        /// the MapKit view (and start loading tiles) at launch. The map is
        /// only built once this tab has been shown, and kept from then on.
        let isSelected: Bool
        @State private var hasBeenSelected = false

        var body: some View {
            Group {
                if hasBeenSelected || isSelected {
                    map
                } else {
                    Color.clear
                }
            }
            .onChange(of: isSelected) { selected in
                if selected { hasBeenSelected = true }
            }
            .onAppear {
                if isSelected { hasBeenSelected = true }
            }
        }

        private var map: some View {
            GridMapViewWrapper(
                locators: viewModel.workedLocators,
                countries: viewModel.workedCountryPairs,
                mapSettings: MapSettingsModel.shared,
                heardMe: HeardMeStore.shared,
                myCallsign: viewModel.callsign,
                myLocator: viewModel.locator,
                isActive: isSelected,
                onUserLocator: { [weak viewModel] locator in
                    viewModel?.addUserLocator(locator)
                }
            )
            .equatable()
        }
    }

    struct TransmissionRootView: View {
        @EnvironmentObject private var viewModel: FT8ViewModel

        var body: some View {
            transmissionContent
                .transition(.opacity)
                .animation(.easeInOut, value: viewModel.selectedViewMode)

        }
        
        
        // MARK: - Transmission Mode Router
        
        @ViewBuilder
        private var transmissionContent: some View {
            switch viewModel.selectedViewMode {
            case .vertical:
                TransmissionView()

            case .separated:
                SeparatedTransmissionRootView()

            case .condensed:
                CondensedTransmissionView()
                
            case .dashboard:
                DashboardRootView()
            }
        }
    }
    
    struct DashboardRootView: View {
        @EnvironmentObject private var mapSettings: MapSettingsModel
        @EnvironmentObject private var flags: FeatureFlagManager
        @ObservedObject private var premiumManager = PremiumManager.shared

        /// Without Premium (never bought, refunded) a saved Dashboard choice
        /// falls back to the separated view, as when the flag is off. Debug
        /// builds skip the flag but still need Premium (debug Premium toggle).
        private var isDashboardEnabled: Bool {
            Self.isDashboardEnabled(flags: flags, premiumManager: premiumManager)
        }

        static func isDashboardEnabled(
            flags: FeatureFlagManager,
            premiumManager: PremiumManager
        ) -> Bool {
            #if DEBUG
            let flagEnabled = true
            #else
            let flagEnabled = flags.isEnabled(.enableIpadDashboard)
            #endif
            return ViewMode.isDashboardAvailable(
                flagEnabled: flagEnabled,
                premiumUnlocked: premiumManager.isPremiumUnlocked
            )
        }
        
        var body: some View {
            Group {
                if isDashboardEnabled {
                    // Its screen_view comes from the tab (`trackSelectedTab`).
                    IpadDashboardView()
                        .environmentObject(mapSettings)
                } else if ViewMode.dashboardFallback(isMac: RunningPlatform.isMac) == .vertical {
                    // Mac without Premium (or with the flag off): the wide
                    // vertical layout.
                    TransmissionView()
                } else {
                    // Fallback to separated view if dashboard is disabled
                    SeparatedTransmissionRootView()
                }
            }
        }
    }
    
    
    struct SeparatedTransmissionRootView: View {
        @State private var selectedPane: Pane = .received
        @Environment(\.horizontalSizeClass) private var horizontalSizeClass

        enum Pane {
            case received
            case transmitted
        }

        var body: some View {

            VStack {
                if horizontalSizeClass == .regular {
                    panePicker
                        .padding()
                }

                if selectedPane == .received {
                    SeparatedTransmissionView(section: .received, allowReply: true)
                } else {
                    SeparatedTransmissionView(section: .transmitted, allowReply: false)
                }

                if horizontalSizeClass != .regular {
                    panePicker
                }
            }
        }

        // MARK: - Pane Picker
        // The message-color legend is reachable from the column header inside
        // SeparatedTransmissionView, so no info button is repeated here.
        private var panePicker: some View {
            Picker("Pane", selection: $selectedPane) {
                Text(String(localized: "Received"))
                    .tag(Pane.received)

                Text(String(localized: "Transmitted"))
                    .tag(Pane.transmitted)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 25)
            .padding(.bottom, 10)
        }
    }

    // MARK: - Progress bar subview

    private var progressBar: some View {
        // Once a second: the seconds counter changes no faster, and the bar
        // animates itself between checks (see CycleProgressBar).
        TimelineView(.periodic(from: .now, by: 1.0)) { _ in
            let cycleLength = ProgressViewModel.cycleLengthForMode(isFT4: root.isFT4)
            let progress = progressVM.cycleProgress(isFT4: root.isFT4)
            let seconds = min(Int(progress * cycleLength), Int(cycleLength))

            HStack {
                Text("\(seconds)/\(Int(cycleLength))")
                    .font(.caption)
                    .foregroundStyle(.gray)
                CycleProgressBar(progress: progress, cycleLength: cycleLength, resyncToken: progressResyncToken)
                    .frame(height: CycleProgressBarView.height)
            }
        }
        .onChange(of: scenePhase) { newPhase in
            if newPhase == .active { progressResyncToken &+= 1 }
        }
    }

    // MARK: - Headers
    //
    // Every layout shows the same status bar (see AppStatusBar): app name,
    // RX/TX state, band, CAT, PSK Reporter, band hopping and UTC, with the
    // slot progress across the full width. Only the padding differs.

    private func headerPortrait(geo: GeometryProxy) -> some View {
        AppStatusBar { progressBar }
            .padding(.horizontal, LayoutConstants.standardPadding)
            .padding(.top, 4)
            .padding(.bottom, 8)
    }

    private var headerLandscape: some View {
        // One row: the height is scarce, the width is not.
        AppStatusBar(progressPlacement: .inline) { progressBar }
            .padding(.horizontal, LayoutConstants.largePadding)
            .padding(.vertical, 8)
    }

    /// The Mac header: no app name (the window title and the sidebar
    /// already show it), and the way back to a hidden sidebar.
    private var headerMac: some View {
        AppStatusBar(showsAppName: false, leading: macSidebarButton) { progressBar }
            .padding(.horizontal, LayoutConstants.largePadding)
            .padding(.vertical, 10)
    }

    private var macSidebarButton: AnyView? {
        guard !macView.showsSidebar else { return nil }
        return AnyView(
            Button {
                withAnimation { macView.showsSidebar = true }
            } label: {
                Image(systemName: "sidebar.left")
            }
            .buttonStyle(.borderless)
            .help(Text("Show Sidebar"))
            .accessibilityLabel(Text("Show Sidebar"))
        )
    }

    private var headerIPad: some View {
        AppStatusBar { progressBar }
            .padding(.horizontal, LayoutConstants.ipadPadding)
            .padding(.vertical, 12)
    }
}

// MARK: - Landscape navigation bar

/// iOS 26 leaves 24 empty points over a navigation bar with no top safe area
/// above it, which is every one under the status bar on an iPhone in
/// landscape. Those tabs move up behind the header by most of that gap.
enum LandscapeNavigationBar {
    static func emptyGap(isPhoneLandscape: Bool) -> CGFloat {
        guard isPhoneLandscape, #available(iOS 26.0, *) else { return 0 }
        return 20
    }
}

// MARK: - Terms & Conditions View

struct TermsSheet: View {
    @Binding var hasAcceptedTerms: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var showTermsSafari = false
    @State private var showPrivacySafari = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text(String(localized: "onb_title_welcome"))
                    .font(.largeTitle)
                    .bold()

                ScrollView {
                    VStack(alignment: .leading, spacing: 15) {
                        Text("By using this app, you agree to the Terms of Use and End-User License Agreement (EULA).")
                        
                    Text("Please review the full documents:")
                        .font(.headline)
                    
                    VStack(alignment: .leading, spacing: 10) {
                        Button("Terms of Use") { showTermsSafari = true }
                        Button("Privacy Policy") { showPrivacySafari = true }
                    }
                    .font(.body)
                        .foregroundStyle(.blue)

                        Divider()
                        
                    Text("FT Ham collects anonymous usage statistics with Firebase Analytics to improve the app. You can turn this off in Configuration, under Legal & Licenses. Optional services such as QRZ, LoTW, eQSL and PSK Reporter only receive data after you turn them on.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                
                Spacer()
                
                Button(action: {
                    AnalyticsManager.shared.grantAnalyticsConsent()
                    AnalyticsManager.shared.logTermsAccepted()
                    hasAcceptedTerms = true
                    dismiss()
                }) {
                    Text("I Accept")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Color.blue)
                        .foregroundStyle(.white)
                        .cornerRadius(12)
                }
            }
            .padding()
            .navigationBarTitle("Terms & Privacy", displayMode: .inline)
            .sheet(isPresented: $showTermsSafari) {
                SafariView(url: URL(string: "https://ftham.turrion.dev/terms")!)
                    .ignoresSafeArea()
            }
            .sheet(isPresented: $showPrivacySafari) {
                SafariView(url: URL(string: "https://ftham.turrion.dev/privacy")!)
                    .ignoresSafeArea()
            }
        }
    }
}


#Preview("ContentView – EN") {
    let viewModel = FT8ViewModel(
        txMessages: PreviewMocks.txMessages,
        rxMessages: PreviewMocks.rxMessages
    )
    
    viewModel.callsign = "EA4IQL"
    viewModel.locator = "IN80"
    
    return ContentView(viewModel: viewModel)
            .environmentObject(viewModel)
            .environmentObject(FeatureFlagManager.shared)
            .environmentObject(PremiumManager.shared)
            .environment(\.locale, .init(identifier: "en"))
}

#Preview("ContentView – ES") {
    let viewModel = FT8ViewModel(
        txMessages: PreviewMocks.txMessages,
        rxMessages: PreviewMocks.rxMessages
    )
    
    viewModel.callsign = "EA4IQL"
    viewModel.locator = "IN80"
    
    return ContentView(viewModel: viewModel)
        .environmentObject(viewModel)
        .environmentObject(FeatureFlagManager.shared)
        .environmentObject(PremiumManager.shared)
        .environment(\.locale, .init(identifier: "es"))
}

