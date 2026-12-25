//
//  ReportingSettingsView.swift
//  ft_ham
//
//  Created by Pablo Turrion on 14/09/26.
//

import SwiftUI

/// What the station shares with the outside world: PSK Reporter spots and
/// the operator's presence on the community map. Both are premium; the
/// row that leads here is locked for free users, so the content itself is
/// not gated.
struct ReportingSettingsContent: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @EnvironmentObject private var flags: FeatureFlagManager
    @ObservedObject private var presence = PresenceManager.shared
    @State private var activeHelp: HelpTip?
    @State private var showPSKReporter = false
    @State private var showPrivacyNotice = false
    @State private var showDashboard = false
    /// The radio when the screen opened, to tell whether it was edited.
    @State private var rigOnAppear: String?

    /// Turning reporting on the first time shows what it publishes first.
    private var reportingEnabled: Binding<Bool> {
        Binding(
            get: { viewModel.pskReporterEnabled },
            set: { newValue in
                if newValue, !viewModel.pskReporterPrivacyAccepted {
                    showPrivacyNotice = true
                } else {
                    viewModel.pskReporterEnabled = newValue
                }
            }
        )
    }

    private var pskReporterURL: URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "pskreporter.info"
        components.path = "/pskmap.html"
        components.queryItems = [
            URLQueryItem(name: "callsign", value: viewModel.callsign.trimmingCharacters(in: .whitespacesAndNewlines))
        ]
        return components.url ?? URL(string: "https://pskreporter.info/pskmap.html")!
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The screen and its settings row are already called PSK Reporter.
            // The heading only separates it from Community when that shows.
            if flags.isEnabled(.enablePresence) {
                Text("PSK Reporter")
                    .font(.headline)
            }

            ToggleRow(
                labelKey: "PSK Reporter",
                helpTip: .pskReporter,
                isOn: reportingEnabled,
                activeHelp: $activeHelp
            )
            .accessibilityIdentifier("toggle_pskReporterEnabled")

            if viewModel.pskReporterEnabled {
                Toggle("Report FT8", isOn: $viewModel.pskReporterFT8)
                    .accessibilityIdentifier("toggle_pskReporterFT8")
                Toggle("Report FT4", isOn: $viewModel.pskReporterFT4)
                    .accessibilityIdentifier("toggle_pskReporterFT4")

                VStack(alignment: .leading, spacing: 4) {
                    Text("Antenna (optional)")
                        .font(.subheadline)
                    TextField("e.g. Dipole at 10 m", text: $viewModel.pskReporterAntenna)
                        .textFieldStyle(.roundedBorder)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("field_pskReporterAntenna")
                    Text("Shown next to your station on the PSK Reporter map.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if flags.isEnabled(.pskReporterRig) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Radio (optional)")
                            .font(.subheadline)
                        TextField("e.g. Icom IC-705", text: $viewModel.pskReporterRig)
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled()
                            .accessibilityLabel(Text("Radio (optional)"))
                            .accessibilityIdentifier("field_pskReporterRig")
                        Text("Sent to PSK Reporter with your reports. Put the brand first, then the model.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if viewModel.pskReporterReceiver == nil {
                    Label("Set your callsign and grid in Settings to send reports.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    PSKReporterStatusLine()
                }
            }

            if flags.isEnabled(.enablePropagation) {
                Button {
                    showDashboard = true
                } label: {
                    Label("Propagation", systemImage: "chart.bar.doc.horizontal")
                }
                .accessibilityIdentifier("button_propagation")
            }

            Button("View on PSK Reporter →") {
                showPSKReporter = true
            }
            .foregroundColor(.blue)
            .accessibilityIdentifier("button_viewOnPSKReporter")

            if flags.isEnabled(.enablePresence) {
                Divider()

                Text("Community")
                    .font(.headline)

                ToggleRow(
                    labelKey: "Show me online on the map",
                    helpTip: .presence,
                    isOn: Binding(
                        get: { presence.optIn },
                        set: { presence.optIn = $0 }
                    ),
                    activeHelp: $activeHelp
                )
                .accessibilityIdentifier("toggle_presenceOptIn")
            }
        }
        .onAppear {
            activeHelp = nil
            rigOnAppear = viewModel.pskReporterRig
        }
        .onDisappear {
            if let before = rigOnAppear,
               let action = FeatureAction.pskReporterRigEdit(from: before, to: viewModel.pskReporterRig) {
                UsageAnalytics.shared.recordAction(.pskReporterRig, action)
            }
            rigOnAppear = nil
        }
        .sheet(isPresented: $showDashboard) {
            PropagationView(source: .settings)
                .environmentObject(viewModel)
        }
        .sheet(isPresented: $showPSKReporter) {
            SafariView(url: pskReporterURL)
                .ignoresSafeArea()
        }
        .alert("Share your receptions?", isPresented: $showPrivacyNotice) {
            Button("Turn On") {
                viewModel.pskReporterPrivacyAccepted = true
                viewModel.pskReporterEnabled = true
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("FT Ham will send the stations you decode to PSK Reporter: their callsigns, frequency, mode and signal strength, along with your callsign, grid and app version. Anyone can see these reports on pskreporter.info. You can turn this off at any time.")
        }
    }
}

/// Local counters from this launch, so the operator can see reports leave.
private struct PSKReporterStatusLine: View {
    @ObservedObject private var reporter = PSKReporterStatusSource.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let error = reporter.lastError {
                Label(error, systemImage: "xmark.octagon.fill")
                    .foregroundStyle(.red)
            } else if let last = reporter.lastSuccess {
                Label {
                    Text("Last sent \(last, style: .relative) ago, \(reporter.sent) reports this session")
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                }
            } else {
                Label("Reports are sent every 5 minutes while you receive.", systemImage: "clock")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }
}

struct ReportingSettingsView: View {
    /// The screen is named after the service it sets up. "Reporting" on its
    /// own did not say what gets reported or where.
    static let title: LocalizedStringKey = "PSK Reporter"
    static var localizedTitle: String { String(localized: "PSK Reporter") }

    var body: some View {
        SettingsScrollContainer(title: Self.title, alignment: .leading, spacing: 10) {
            ReportingSettingsContent()
        }
    }
}

#Preview {
    NavigationStack {
        ReportingSettingsView()
            .environmentObject(FT8ViewModel(
                txMessages: PreviewMocks.txMessages,
                rxMessages: PreviewMocks.rxMessages
            ))
            .environmentObject(FeatureFlagManager.shared)
    }
}
