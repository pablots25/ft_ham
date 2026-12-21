//
//  QuickConfigSheet.swift
//  ft_ham
//
//  Created by Pablo Turrion on 2/12/26.
//

import SwiftUI

/// The Quick config sheet opened next to the TX message. The operator
/// picks which groups of controls it shows, and in what order, with Edit.
/// Every group reuses the control from its Settings screen, so both always
/// show and change the same values.
struct QuickConfigSheet: View {
    @Binding var isPresented: Bool

    @EnvironmentObject private var viewModel: FT8ViewModel
    @AppStorage(QuickConfigLayout.storageKey) private var layoutStorage = ""

    @State private var isEditing = false
    @State private var layoutBeforeEditing = QuickConfigLayout.default
    @State private var expanded: Set<QuickConfigSection> = []

    private var layout: QuickConfigLayout {
        QuickConfigLayout(storage: layoutStorage)
    }

    private func update(_ change: (inout QuickConfigLayout) -> Void) {
        var copy = layout
        change(&copy)
        layoutStorage = copy.storage
    }

    /// Hides groups whose feature cannot be used right now, both from the
    /// sheet and from the list of groups to add.
    private func isAvailable(_ section: QuickConfigSection) -> Bool {
        switch section {
        case .bandHop: return viewModel.isBandHoppingAllowed
        default: return true
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if isEditing {
                    editor
                } else {
                    content
                }
            }
            .navigationTitle("Quick config")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .onChange(of: viewModel.selectedMessageIndex) { _ in
                if !isEditing { isPresented = false }
            }
        }
        .onAppear {
            QuickConfigAnalytics.sheetOpened()
        }
        .trackScreen(.quickConfig)
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if isEditing {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { finishEditing() }
                    .accessibilityIdentifier("button_quickConfigDoneEditing")
            }
        } else {
            ToolbarItem(placement: .cancellationAction) {
                Button("Edit") { startEditing() }
                    .accessibilityIdentifier("button_quickConfigEdit")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { isPresented = false }
            }
        }
    }

    private func startEditing() {
        layoutBeforeEditing = layout
        withAnimation { isEditing = true }
    }

    private func finishEditing() {
        QuickConfigAnalytics.editingFinished(before: layoutBeforeEditing, after: layout)
        withAnimation { isEditing = false }
    }

    // MARK: - Sections

    private var content: some View {
        ScrollView {
            VStack(spacing: 16) {
                ForEach(layout.visible(isAvailable: isAvailable)) { section in
                    sectionView(section)
                    Divider()
                }

                Button {
                    isPresented = false
                    Task { @MainActor in
                        // Let the sheet finish closing before switching tab.
                        try? await Task.sleep(nanoseconds: 300_000_000)
                        NotificationCenter.default.post(name: .navigateToConfiguration, object: nil)
                    }
                } label: {
                    Label("Go to configuration", systemImage: "gearshape")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .scrollIndicators(.visible)
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private func sectionView(_ section: QuickConfigSection) -> some View {
        if section.isCollapsible {
            DisclosureGroup(isExpanded: Binding(
                get: { expanded.contains(section) },
                set: { isOpen in
                    if isOpen { expanded.insert(section) } else { expanded.remove(section) }
                }
            )) {
                sectionContent(section)
                    .padding(.top, 8)
            } label: {
                Text(section.title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("quickConfig_\(section.rawValue)")
        } else {
            sectionContent(section)
                .accessibilityIdentifier("quickConfig_\(section.rawValue)")
        }
    }

    @ViewBuilder
    private func sectionContent(_ section: QuickConfigSection) -> some View {
        switch section {
        case .station:
            StationSettingsContent()
        case .band:
            BandPickerView(
                selectedBand: $viewModel.selectedBand,
                isFT4: viewModel.isFT4,
                customDialFrequencyHz: $viewModel.customDialFrequencyHz
            )
        case .messages:
            GenMessagesView()
        case .modeCycle:
            ModeCyclePickers()
        case .txFrequency:
            AudioSettingsContent(parts: .frequency, showsHeadings: false)
        case .audioLevels:
            AudioSettingsContent(parts: .levels, showsHeadings: false)
        case .automation:
            QuickAutomationToggles()
        case .waterfall:
            WaterfallSettingsContent(parts: .level, showsHeadings: false)
        case .bandHop:
            QuickBandHopControl()
        }
    }

    // MARK: - Editor

    private var editor: some View {
        let current = layout
        let available = current.available(isAvailable: isAvailable)

        return List {
            Section {
                // Ids differ from the "More controls" rows, so a section added
                // there comes in as a new row with delete and move controls
                // instead of a row carried over from the other section.
                ForEach(current.sections, id: \.shownRowID) { section in
                    Label(section.title, systemImage: section.systemImage)
                }
                .onMove { source, destination in
                    update { $0.move(fromOffsets: source, toOffset: destination) }
                }
                .onDelete { offsets in
                    for index in offsets where current.sections.indices.contains(index) {
                        QuickConfigAnalytics.sectionRemoved(current.sections[index])
                    }
                    update { $0.remove(atOffsets: offsets) }
                }
            } header: {
                Text("Shown")
            } footer: {
                Text("Up to \(QuickConfigLayout.maxSections) sections. Drag to reorder.")
            }

            if !available.isEmpty {
                Section {
                    ForEach(available, id: \.addRowID) { section in
                        Button {
                            update { $0.add(section) }
                            QuickConfigAnalytics.sectionAdded(section)
                        } label: {
                            HStack {
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(current.isFull ? Color.secondary : Color.green)
                                    .imageScale(.large)
                                Label {
                                    Text(section.title)
                                        .foregroundStyle(current.isFull ? Color.secondary : Color.primary)
                                } icon: {
                                    Image(systemName: section.systemImage)
                                }
                            }
                        }
                        .disabled(current.isFull)
                        .accessibilityLabel(Text("Add \(section.title)"))
                        .accessibilityIdentifier("button_quickConfigAdd_\(section.rawValue)")
                    }
                } header: {
                    Text("More controls")
                }
            }

            Section {
                Button("Reset to default") {
                    update { $0.reset() }
                    QuickConfigAnalytics.layoutReset()
                }
                .disabled(current.isDefault)
                .accessibilityIdentifier("button_quickConfigReset")
            }
        }
        .environment(\.editMode, .constant(.active))
    }
}

private extension QuickConfigSection {
    var shownRowID: String { "shown_\(rawValue)" }
    var addRowID: String { "add_\(rawValue)" }
}

// MARK: - Band hopping

/// Switches band hopping on or off and shows where the rotation is.
/// The rotation itself is set up in Band Hopping settings.
struct QuickBandHopControl: View {
    @EnvironmentObject private var viewModel: FT8ViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $viewModel.bandHopEnabled) {
                HStack {
                    Text("Band Hopping")
                    if viewModel.bandHopEnabled, viewModel.bandHopState != .stopped {
                        BandHopChip()
                    }
                }
            }
            .accessibilityIdentifier("quick_toggle_bandHopEnabled")

            if viewModel.bandHopEnabled, viewModel.bandHopState != .stopped {
                Button("Next band") { viewModel.skipToNextBand() }
                    .buttonStyle(.bordered)
                    .font(.footnote)
            } else if !viewModel.catEnabled {
                Text("Automatic band hopping requires premium features and CAT control.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
