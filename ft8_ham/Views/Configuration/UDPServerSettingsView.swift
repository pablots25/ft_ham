//
//  UDPServerSettingsView.swift
//  ft_ham
//
//  Settings for the UDP server (WSJT-X UDP protocol): on/off and
//  where the client listens.
//

import SwiftUI

struct UDPServerSettingsView: View {
    static let title: LocalizedStringKey = "UDP Server"
    static var localizedTitle: String { String(localized: "UDP Server") }

    var body: some View {
        SettingsScrollContainer(title: Self.title, alignment: .leading, spacing: 10) {
            UDPServerSettingsContent()
        }
    }
}

private struct UDPServerSettingsContent: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @State private var host = ""
    @State private var port = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Send to loggers and apps", isOn: Binding(
                get: { viewModel.udpServerEnabled },
                set: { isOn in
                    guard isOn != viewModel.udpServerEnabled else { return }
                    viewModel.udpServerEnabled = isOn
                    UsageAnalytics.shared.recordUDPServerSwitched(on: isOn)
                }
            ))
                .accessibilityIdentifier("toggle_udpServerEnabled")

            Text("Sends your decodes, status and logged QSOs over the network, so loggers and helper apps such as GridTracker, JTAlert, Log4OM, MacLoggerDX, RUMlog and N1MM work with FT Ham. Double-click a station in those apps to answer it.")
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
                    .accessibilityIdentifier("field_udpServerHost")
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
                    .accessibilityIdentifier("field_udpServerPort")
            }

            Button("Apply", action: apply)
                .disabled(!hasChanges)
                .accessibilityIdentifier("button_udpServerApply")
        }
        .onAppear {
            host = viewModel.udpServerHost
            port = String(viewModel.udpServerPort)
        }
    }

    private var hasChanges: Bool {
        host.trimmingCharacters(in: .whitespaces) != viewModel.udpServerHost
            || Int(port) != viewModel.udpServerPort
    }

    private func apply() {
        let trimmed = host.trimmingCharacters(in: .whitespaces)
        viewModel.udpServerHost = trimmed.isEmpty ? WSJTXProtocol.defaultHost : trimmed
        if let value = Int(port), (1...65_535).contains(value) {
            viewModel.udpServerPort = value
        }
        host = viewModel.udpServerHost
        port = String(viewModel.udpServerPort)
        viewModel.updateUDPServerLink()
    }
}

#Preview {
    NavigationStack {
        UDPServerSettingsView()
            .environmentObject(FT8ViewModel(
                txMessages: PreviewMocks.txMessages,
                rxMessages: PreviewMocks.rxMessages
            ))
    }
}
