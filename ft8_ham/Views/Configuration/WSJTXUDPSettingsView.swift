//
//  WSJTXUDPSettingsView.swift
//  ft_ham
//
//  Settings for the WSJT-X UDP link: on/off and where the client listens.
//

import SwiftUI

struct WSJTXUDPSettingsView: View {
    static let title: LocalizedStringKey = "WSJT-X UDP"
    static var localizedTitle: String { String(localized: "WSJT-X UDP") }

    var body: some View {
        SettingsScrollContainer(title: Self.title, alignment: .leading, spacing: 10) {
            WSJTXUDPSettingsContent()
        }
    }
}

private struct WSJTXUDPSettingsContent: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @State private var host = ""
    @State private var port = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Send to WSJT-X apps", isOn: Binding(
                get: { viewModel.wsjtxUDPEnabled },
                set: { isOn in
                    guard isOn != viewModel.wsjtxUDPEnabled else { return }
                    viewModel.wsjtxUDPEnabled = isOn
                    UsageAnalytics.shared.recordWSJTXUDPSwitched(on: isOn)
                }
            ))
                .accessibilityIdentifier("toggle_wsjtxUDPEnabled")

            Text("Sends your decodes, status and logged QSOs the way WSJT-X does, so GridTracker, JTAlert, Log4OM, MacLoggerDX, RUMlog and N1MM work with FT Ham. Double-click a station in those apps to answer it.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                Text("Address")
                    .font(.subheadline)
                TextField(WSJTXProtocol.defaultHost, text: $host)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numbersAndPunctuation)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit(apply)
                    .accessibilityIdentifier("field_wsjtxUDPHost")
                Text("127.0.0.1 when the app runs on this Mac. Otherwise the address of the computer that runs it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Port")
                    .font(.subheadline)
                TextField(String(WSJTXProtocol.defaultPort), text: $port)
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(.numberPad)
                    .onSubmit(apply)
                    .accessibilityIdentifier("field_wsjtxUDPPort")
            }

            Button("Apply", action: apply)
                .disabled(!hasChanges)
                .accessibilityIdentifier("button_wsjtxUDPApply")
        }
        .onAppear {
            host = viewModel.wsjtxUDPHost
            port = String(viewModel.wsjtxUDPPort)
        }
    }

    private var hasChanges: Bool {
        host.trimmingCharacters(in: .whitespaces) != viewModel.wsjtxUDPHost
            || Int(port) != viewModel.wsjtxUDPPort
    }

    private func apply() {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        viewModel.wsjtxUDPHost = trimmed.isEmpty ? WSJTXProtocol.defaultHost : trimmed
        if let value = Int(port), (1...65_535).contains(value) {
            viewModel.wsjtxUDPPort = value
        }
        host = viewModel.wsjtxUDPHost
        port = String(viewModel.wsjtxUDPPort)
        viewModel.updateWSJTXUDPLink()
    }
}

#Preview {
    NavigationStack {
        WSJTXUDPSettingsView()
            .environmentObject(FT8ViewModel(
                txMessages: PreviewMocks.txMessages,
                rxMessages: PreviewMocks.rxMessages
            ))
    }
}
