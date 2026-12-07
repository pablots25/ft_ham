//
//  BandQuickMenu.swift
//  ft_ham
//
//  Created by Pablo Turrion on 05/12/26.
//

import SwiftUI

/// Band menu pinned to the leading edge of the controls bar (flag
/// `bandButton`). It stays put while the TX/RX buttons beside it scroll.
struct BandQuickMenu: View {
    @EnvironmentObject private var viewModel: FT8ViewModel

    var body: some View {
        Menu {
            Picker(selection: bandSelection) {
                ForEach(BandQuickSelection.bands, id: \.self) { band in
                    Text(BandQuickSelection.title(for: band)).tag(band)
                }
            } label: {
                Text("Band")
            }
            .pickerStyle(.inline)
        } label: {
            Label(BandQuickSelection.title(for: viewModel.selectedBand), systemImage: "antenna.radiowaves.left.and.right")
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .fixedSize(horizontal: true, vertical: false)
        .buttonStyle(.bordered)
        .accessibilityShowsLargeContentViewer()
        .accessibilityLabel(Text("Band"))
        .accessibilityValue(Text(BandQuickSelection.title(for: viewModel.selectedBand)))
        .accessibilityIdentifier("button_bandMenu")
        .help(Text("Change band"))
    }

    private var bandSelection: Binding<FT8Message.Band> {
        Binding(
            get: { viewModel.selectedBand },
            set: { newBand in
                guard BandQuickSelection.shouldApply(newBand, current: viewModel.selectedBand) else { return }
                viewModel.selectedBand = newBand
                UsageAnalytics.shared.recordBandButtonSelection(newBand)
            }
        )
    }
}

/// What the band menu offers and shows, kept out of the view for testing.
enum BandQuickSelection {
    /// The same bands as the band picker in Quick config and Configuration.
    static var bands: [FT8Message.Band] { FT8Message.Band.validBands }

    static func title(for band: FT8Message.Band) -> String {
        band == .custom ? String(localized: "Custom") : band.rawValue
    }

    /// Picking the band already in use does nothing, so CAT is not retuned
    /// and no event is sent.
    static func shouldApply(_ band: FT8Message.Band, current: FT8Message.Band) -> Bool {
        band != current && band != .unknown
    }
}
