//
//  SeparatedTransmissionDashboardView.swift
//  ft_ham
//
//  Created by Pablo Turrion on 26/02/26.
//

import SwiftUI

/// Consolidated dashboard view combining all transmission controls and messages
/// Designed for use within the iPad Dashboard layout
struct SeparatedTransmissionDashboardView: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @AppStorage("rxFilterModeSeparated") private var filterMode: Int = 0
    @State private var showLegend: Bool = false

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
            TransmissionButtonsBar()

            messagesRow

            footerRow
        }
    }

    private var landscapeLayout: some View {
        VStack(spacing: LayoutConstants.standardSpacing) {
            TransmissionButtonsBar()
            
            messagesRow

            if RunningPlatform.isMac {
                macFooter
            } else {
                HStack(spacing: LayoutConstants.standardSpacing) {
                    QSOStatusView()
                    MessageSelector()
                }
            }
        }
    }

    /// Mac: a bar of its own under the lists. The QSO status on the left and
    /// the next message, the one about to go out, large in the rest.
    private var macFooter: some View {
        HStack(spacing: LayoutConstants.standardSpacing) {
            QSOStatusView()
                .frame(maxWidth: 360, alignment: .leading)
            Divider()
                .frame(height: 36)
            MessageSelector()
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: LayoutConstants.standardCornerRadius, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
    }

    private var messagesRow: some View {
        HStack(alignment: .top, spacing: LayoutConstants.standardSpacing) {
            messagesColumn(
                title: String(localized: "Received"),
                messages: viewModel.receivedMessages,
                clearAction: viewModel.clearReceived,
                showFilter: true
            )

            Divider()

            messagesColumn(
                title: String(localized: "Transmitted"),
                messages: viewModel.transmittedMessages,
                clearAction: viewModel.clearTransmitted,
                showFilter: false
            )
        }
    }

    private var footerRow: some View {
        HStack {
            QSOStatusView()

            MessageSelector()
        }
    }
    
    @ViewBuilder
    private func messagesColumn(
        title: String,
        messages: [FT8Message],
        clearAction: @escaping () -> Void,
        showFilter: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.headline)
                    .minimumScaleFactor(0.8)
                    .lineLimit(1)
                Button(String(localized: "Clear"), action: clearAction)
                    .disabled(messages.isEmpty)

                Spacer()

                if showFilter {
                    RXFilterButton(filterMode: $filterMode)
                }

                if !showFilter {
                    Button {
                        showLegend.toggle()
                    } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .sheet(isPresented: $showLegend) {
                        MessageColorLegendView()
                    }
                }
            }
            .padding(.horizontal, LayoutConstants.compactPadding)
            .padding(.vertical, 4)
            
            CondensedMsgListView(
                messages: messages,
                allowReply: showFilter,
                filterMode: $filterMode
            )
        }
        .frame(maxWidth: .infinity)
    }
}

#Preview {
    let viewModel = FT8ViewModel(
        txMessages: PreviewMocks.txMessages,
        rxMessages: PreviewMocks.rxMessages
    )
    
    viewModel.callsign = "EA4IQL"
    viewModel.locator = "IN80"
    
    return SeparatedTransmissionDashboardView()
        .environmentObject(viewModel)
        .padding()
}
