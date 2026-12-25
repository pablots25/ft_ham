//
//  DebugSettingsView.swift
//  ft_ham
//
//  Created by Pablo Turrion on 13/03/26.
//

import SwiftUI
#if canImport(FTHamPremium)
import FTHamPremium
#endif

#if DEBUG
struct DebugSettingsView: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @EnvironmentObject private var flags: FeatureFlagManager
    @State private var showWhatsNew = false
    @State private var showPaywall = false
    @EnvironmentObject private var premiumManager: PremiumManager
    @State private var showMockDataLoaded = false
    @State private var eqslTestStatus: String?
    @State private var isEQSLTestRunning = false
    @State private var eqslTestEntry: LogEntry?

    /// Sends the latest logbook QSO to eQSL, to check the upload without a
    /// QSO on the air.
    private var eqslTestUpload: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                guard let entry = LogSyncManager.latestEntry(in: viewModel.qsoList) else {
                    eqslTestStatus = "The logbook is empty."
                    return
                }
                // It goes to the real eQSL account: show which QSO first,
                // since mock data (Load Mock Data) holds made-up QSOs.
                eqslTestEntry = entry
            } label: {
                Label("Upload Latest QSO to eQSL", systemImage: "arrow.up.doc")
            }
            .disabled(isEQSLTestRunning || viewModel.qsoList.isEmpty)
            .confirmationDialog("Upload this QSO to your eQSL account?",
                                isPresented: Binding(get: { eqslTestEntry != nil },
                                                     set: { if !$0 { eqslTestEntry = nil } }),
                                titleVisibility: .visible,
                                presenting: eqslTestEntry) { entry in
                Button("Upload \(entry.callsign)") { uploadToEQSL(entry) }
                Button("Cancel", role: .cancel) {}
            } message: { entry in
                Text(Self.eqslTestSummary(entry))
            }

            if let eqslTestStatus {
                Text(eqslTestStatus)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }

    private func uploadToEQSL(_ entry: LogEntry) {
        isEQSLTestRunning = true
        eqslTestStatus = "Uploading \(entry.callsign)... eQSL can take up to 2 minutes."
        Task {
            let result = await LogSyncManager.shared.uploadToEQSLNow(entry)
            eqslTestStatus = result.success
                ? "eQSL accepted \(entry.callsign) (added, or already on eQSL)."
                : "eQSL upload of \(entry.callsign) failed: \(result.errorMessage ?? "unknown error")"
            isEQSLTestRunning = false
        }
    }

    /// "EA1ABC, 20m FT8, 2026-12-21 12:00 UTC" for the confirmation.
    static func eqslTestSummary(_ entry: LogEntry) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let band = entry.band.isEmpty ? "" : "\(entry.band) "
        return "\(entry.callsign), \(band)\(entry.mode), \(formatter.string(from: entry.date)) UTC"
    }

    var body: some View {
        SettingsScrollContainer(title: "Debug", alignment: .leading, spacing: 20) {
                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.newConfigView) },
                    set: { flags.setOverride(.newConfigView, value: $0) }
                )) {
                    Label("New Config View", systemImage: "rectangle.3.group")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.donationsEnabled) },
                    set: { flags.setOverride(.donationsEnabled, value: $0) }
                )) {
                    Label("Donations Enabled", systemImage: "heart")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.enableFreeText) },
                    set: { flags.setOverride(.enableFreeText, value: $0) }
                )) {
                    Label("Free Text TX", systemImage: "text.bubble")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.waterfallSlotContext) },
                    set: { flags.setOverride(.waterfallSlotContext, value: $0) }
                )) {
                    Label("Waterfall Slot Context", systemImage: "waveform.path.ecg.rectangle")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.rxSlotCutOnAudioTime) },
                    set: { flags.setOverride(.rxSlotCutOnAudioTime, value: $0) }
                )) {
                    Label("RX Slot Cut on Audio Time", systemImage: "scissors")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.enableStatisticsV2) },
                    set: { flags.setOverride(.enableStatisticsV2, value: $0) }
                )) {
                    Label("Statistics Dashboard", systemImage: "chart.bar.xaxis")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.logbookStatsCard) },
                    set: { flags.setOverride(.logbookStatsCard, value: $0) }
                )) {
                    Label("Logbook Stats Card", systemImage: "chart.bar.xaxis")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.enableUDPServer) },
                    set: { flags.setOverride(.enableUDPServer, value: $0) }
                )) {
                    Label("UDP Server", systemImage: "point.3.connected.trianglepath.dotted")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.enableOperatingHistory) },
                    set: { flags.setOverride(.enableOperatingHistory, value: $0) }
                )) {
                    Label("Operating History", systemImage: "ear")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.pskReporterOptInPrompt) },
                    set: { flags.setOverride(.pskReporterOptInPrompt, value: $0) }
                )) {
                    Label("PSK Reporter Opt-In Prompt", systemImage: "antenna.radiowaves.left.and.right")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.pskReporterRig) },
                    set: { flags.setOverride(.pskReporterRig, value: $0) }
                )) {
                    Label("PSK Reporter Radio", systemImage: "radio")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.settingsDiscoverability) },
                    set: { flags.setOverride(.settingsDiscoverability, value: $0) }
                )) {
                    Label("Settings Discoverability", systemImage: "sparkle.magnifyingglass")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.communityLink) },
                    set: { flags.setOverride(.communityLink, value: $0) }
                )) {
                    Label("Community Link", systemImage: "bubble.left.and.bubble.right")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.communityInvite) },
                    set: { flags.setOverride(.communityInvite, value: $0) }
                )) {
                    Label("Community Invite", systemImage: "person.2.badge.plus")
                }

                Button("Show Settings \"New\" Badges Again") {
                    SettingsNewBadgeStore.shared.resetForTesting()
                }

                eqslTestUpload

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.enableBandHopping) },
                    set: { flags.setOverride(.enableBandHopping, value: $0) }
                )) {
                    Label("Band Hopping", systemImage: "arrow.triangle.2.circlepath")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.enableICloudSync) },
                    set: { flags.setOverride(.enableICloudSync, value: $0) }
                )) {
                    Label("iCloud Sync", systemImage: "icloud")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.enablePresence) },
                    set: { flags.setOverride(.enablePresence, value: $0) }
                )) {
                    Label("Presence Map", systemImage: "person.2.wave.2")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.enableHeardMe) },
                    set: { flags.setOverride(.enableHeardMe, value: $0) }
                )) {
                    Label("Heard Me Map Layer", systemImage: "ear")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.enablePropagation) },
                    set: { flags.setOverride(.enablePropagation, value: $0) }
                )) {
                    Label("Propagation", systemImage: "chart.bar.doc.horizontal")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.controlsSheet) },
                    set: { flags.setOverride(.controlsSheet, value: $0) }
                )) {
                    Label("Quick Config Sheet", systemImage: "list.bullet")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.premiumMoments) },
                    set: { flags.setOverride(.premiumMoments, value: $0) }
                )) {
                    Label("Premium Moments", systemImage: "star.circle")
                }

                Toggle(isOn: Binding(
                    get: { flags.isEnabled(.rateAfterQSO) },
                    set: { flags.setOverride(.rateAfterQSO, value: $0) }
                )) {
                    Label("Rate After QSO", systemImage: "star.bubble")
                }

                Button {
                    flags.resetOverrides()
                } label: {
                    Label("Reset flags to debug defaults", systemImage: "arrow.counterclockwise")
                }

                Text("In debug builds these switches are the source of truth: Remote Config values are fetched but never applied to feature flags.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Divider()

                Toggle(isOn: Binding(
                    get: { premiumManager.debugPremiumEnabled },
                    set: { premiumManager.setDebugPremium(enabled: $0) }
                )) {
                    Label("Premium Enabled", systemImage: "star.fill")
                }

                Divider()

                Button {
                    viewModel.loadMockData()
                    showMockDataLoaded = true
                } label: {
                    Label("Load Mock Data", systemImage: "tray.and.arrow.down.fill")
                }

                Divider()

                Button {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        InAppPrompts.shared.requestRate(trigger: .debug)
                    }
                } label: {
                    Label("Test Rate Prompt", systemImage: "star.fill")
                }

                Button {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        InAppPrompts.shared.showPreShareAlert = true
                    }
                } label: {
                    Label("Test Share Prompt", systemImage: "square.and.arrow.up")
                }

                Button {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        InAppPrompts.shared.showDonationAlert = true
                    }
                } label: {
                    Label("Test Donation Prompt", systemImage: "heart.fill")
                }

                Button {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        InAppPrompts.shared.showCommunityInvite = true
                    }
                } label: {
                    Label("Test Community Invite", systemImage: "person.2.badge.plus")
                }

                Button {
                    showWhatsNew = true
                } label: {
                    Label("What's New", systemImage: "sparkles")
                }

                Button {
                    showPaywall = true
                } label: {
                    Label("Show Paywall", systemImage: "star.circle.fill")
                }

                Button(role: .destructive) {
                    fatalError("Intentional debug crash for testing crash reporting")
                } label: {
                    Label("Crash reporter test", systemImage: "exclamationmark.triangle")
                }

                Divider()

                NavigationLink {
                    LogsView()
                } label: {
                    Label("View app logs", systemImage: "doc.text")
                }

                Divider()

                Text("PSK Reporter")
                    .font(.headline)

                #if canImport(FTHamPremium)
                PSKReporterDebugView(
                    isEnabled: viewModel.pskReporterEnabled,
                    callsign: viewModel.callsign,
                    receiver: viewModel.pskReporterReceiver.map(PremiumFeatures.premiumReceiver)
                )
                #else
                PSKReporterDebugViewStub()
                #endif

                Divider()

                Text("CAT Control")
                    .font(.headline)

                #if canImport(FTHamPremium)
                CatDebugView()
                #else
                CatDebugViewStub()
                #endif
        }
        .sheet(isPresented: $showWhatsNew) {
            WhatsNewView()
        }
        .sheet(isPresented: $showPaywall) {
            PremiumPaywallView(source: .screen("debug"))
        }
        .alert("Mock Data Loaded", isPresented: $showMockDataLoaded) {
            Button("OK", role: .cancel) { }
        } message: {
            Text("RX messages, TX messages, and QSO log have been populated with sample data.")
        }
    }
}

#Preview {
    NavigationStack {
        DebugSettingsView()
            .environmentObject(FeatureFlagManager.shared)
    }
}
#endif
