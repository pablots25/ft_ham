//
//  IpadDashboardView.swift
//  ft_ham
//
//  Created by Pablo Turrion on 2026-02-26.
//

import SwiftUI

struct IpadDashboardView: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @EnvironmentObject private var mapSettings: MapSettingsModel
    
    @State private var isSettingFrequency: Bool = false
    @ObservedObject private var viewSettings = MacViewSettings.shared
    
    var body: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height

            Group {
                if isLandscape {
                    landscapeLayout
                } else {
                    portraitLayout
                }
            }
            .padding(LayoutConstants.standardPadding)
        }
    }

    private var portraitLayout: some View {
        VStack(spacing: LayoutConstants.standardSpacing) {
            // Consolidated transmission control panel with messages
            SeparatedTransmissionDashboardView()
            
            HStack(spacing: LayoutConstants.standardSpacing) {
                dashboardSection(title: String(localized: "Waterfall")) {
                    WaterfallDashboardView()
                        .clipShape(RoundedRectangle(cornerRadius: LayoutConstants.standardCornerRadius, style: .continuous))
                }
                
                dashboardSection(title: String(localized: "Map")) {
                    mapContent
                }
            }
        }
    }

    private var landscapeLayout: some View {
        HStack(spacing: LayoutConstants.standardSpacing) {
            SeparatedTransmissionDashboardView()
                .frame(maxWidth: .infinity)

            if RunningPlatform.isMac {
                macRightColumn
                    .frame(maxWidth: .infinity)
            } else {
                rightColumn
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// Mac: the waterfall gets most of the height, and the map can be hidden
    /// from the View menu to give the waterfall all of it.
    private var macRightColumn: some View {
        GeometryReader { column in
            let heights = MacLayoutPolicy.dashboardHeights(
                total: column.size.height,
                spacing: LayoutConstants.standardSpacing,
                showsMap: viewSettings.showsDashboardMap
            )
            VStack(spacing: LayoutConstants.standardSpacing) {
                macSection(title: String(localized: "Waterfall")) {
                    WaterfallDashboardView()
                        .clipShape(RoundedRectangle(cornerRadius: LayoutConstants.standardCornerRadius, style: .continuous))
                }
                .frame(height: heights.waterfall)

                if viewSettings.showsDashboardMap {
                    macSection(title: String(localized: "Map")) {
                        mapContent
                    }
                    .frame(height: heights.map)
                }
            }
        }
    }

    /// A compact section: a small title and no inner padding, so the panels
    /// use the room the outer padding already leaves.
    private func macSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var rightColumn: some View {
        Group {
            VStack(spacing: LayoutConstants.standardSpacing) {
                dashboardSection(title: String(localized: "Waterfall")) {
                    WaterfallDashboardView()
                }

                dashboardSection(title: String(localized: "Map")) {
                    mapContent
                }
            }
        }
    }

    private var mapContent: some View {
        GridMapViewWrapper(
            locators: viewModel.workedLocators,
            countries: viewModel.workedCountryPairs,
            mapSettings: mapSettings,
            heardMe: HeardMeStore.shared,
            myCallsign: viewModel.callsign,
            myLocator: viewModel.locator,
            onUserLocator: { [weak viewModel] locator in
                viewModel?.addUserLocator(locator)
            }
        )
        .equatable()
        .clipShape(RoundedRectangle(cornerRadius: LayoutConstants.standardCornerRadius, style: .continuous))
    }

    @ViewBuilder
    private func dashboardSection<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: LayoutConstants.compactSpacing) {
            Text(title)
                .font(.headline)

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(LayoutConstants.standardPadding)
        .clipShape(RoundedRectangle(cornerRadius: LayoutConstants.standardCornerRadius, style: .continuous))
    }
}

#Preview("iPad Dashboard") {
    IpadDashboardView()
        .environmentObject(
            FT8ViewModel(
                txMessages: PreviewMocks.txMessages,
                rxMessages: PreviewMocks.rxMessages
            )
        )
        .environmentObject(MapSettingsModel.shared)
}
