//
//  PropagationFiltersView.swift
//  ft_ham
//
//  What Propagation shows: the time range, sent, received or both, and
//  which bands and modes. Every choice is kept between launches.
//

import SwiftUI

struct PropagationFiltersView: View {
    @Binding var window: HeardMeWindow
    @Binding var direction: PropagationDirectionFilter
    @Binding var filter: PropagationFilter
    /// Bands and modes to offer, in display order.
    let bands: [FT8Message.Band]
    let modes: [String]
    let onReset: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Show", selection: $direction) {
                        ForEach(PropagationDirectionFilter.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("picker_propagationDirection")
                } header: {
                    Text("Show")
                } footer: {
                    Text("Sent shows the stations that heard you. Received shows the stations you heard.")
                }

                Section {
                    Picker("Time range", selection: $window) {
                        ForEach(HeardMeWindow.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("picker_propagationWindow")
                } footer: {
                    Text("Up to the last 24 hours.")
                }

                Section {
                    allRow(isAll: filter.bands.isEmpty, title: "All bands") { filter.bands = [] }
                    ForEach(bands, id: \.self) { band in
                        toggleRow(isOn: filter.bands.contains(band)) {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(PropagationFormat.color(for: band))
                                    .frame(width: 10, height: 10)
                                Text(verbatim: band.rawValue)
                            }
                        } action: {
                            filter.bands.formSymmetricDifference([band])
                        }
                    }
                } header: {
                    Text("Bands")
                }

                Section {
                    allRow(isAll: filter.modes.isEmpty, title: "All modes") { filter.modes = [] }
                    ForEach(modes, id: \.self) { mode in
                        toggleRow(isOn: filter.modes.contains(mode)) {
                            Text(verbatim: mode)
                        } action: {
                            filter.modes.formSymmetricDifference([mode])
                        }
                    }
                } header: {
                    Text("Modes")
                }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Reset", action: onReset)
                        .accessibilityIdentifier("button_propagationFiltersReset")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func allRow(isAll: Bool, title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        toggleRow(isOn: isAll) { Text(title) } action: { action() }
    }

    /// A row that toggles a checkmark, as in Settings.
    private func toggleRow<Label: View>(
        isOn: Bool,
        @ViewBuilder label: () -> Label,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack {
                label()
                    .foregroundStyle(Color.primary)
                Spacer()
                if isOn {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
