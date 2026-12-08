//
//  CondensedMsgListView.swift
//  ft_ham
//
//  Created by Pablo Turrion on 10/11/25.
//

import SwiftUI

// MARK: - CondensedMsgListView

struct CondensedMsgListView: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @ObservedObject private var rowColors = RowColorStore.shared
    let messages: [FT8Message]
    let allowReply: Bool

    @State private var dragOffset: [UUID: CGFloat] = [:]
    @State private var didTriggerHaptic: [UUID: Bool] = [:]
    @State private var userDragging: Bool = false

    @Binding var filterMode: Int

    private var filteredMessages: [FT8Message] {
        RXFilterMode(storage: filterMode).apply(messages, isNeeded: viewModel.isNeeded)
    }

    var body: some View {
        // Filter once per body pass (this used to be evaluated three times).
        let filtered = filteredMessages
        // Read once per body pass. FT8ViewModel forwards lockedDXCallsign
        // changes through objectWillChange, so rows never observe qsoManager.
        let activeCallsign = DecodeRowLayout.activeCallsign(from: viewModel.qsoManager.lockedDXCallsign)
        let isFT4 = viewModel.isFT4
        return VStack(alignment: .leading, spacing: 0) {
            MessageListHeaderView(
                allowReply: allowReply
            )
            .dynamicTypeSize(.medium ... .accessibility5)

            Divider()
                .padding(.vertical, 2)

            // Reply gesture and watch list tips (iOS 17, flag
            // `settingsDiscoverability`), on the RX list only.
            if allowReply && FeatureFlagManager.shared.isEnabled(.settingsDiscoverability) {
                DecodeListTips()
            }

            // MARK: - Messages
            ScrollViewReader { proxy in
                ScrollView {
                    // Lazy: only the visible rows are built. The list is bounded
                    // but still holds up to a couple of thousand rows.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if filtered.isEmpty {
                            Text("No messages")
                                .foregroundStyle(.gray)
                                .frame(maxWidth: .infinity, alignment: .center)
                                .padding(.vertical, 10)
                                .id("empty")
                        } else {
                            ForEach(filtered) { msg in
                                if msg.msgType == .internalTimestamp {
                                    CondensedMsgView(msg: msg)
                                        .font(.caption2)
                                        .dynamicTypeSize(.medium ... .accessibility5)
                                        .foregroundStyle(.secondary)
                                        .underline()
                                        .lineLimit(1)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 2)
                                        .id(msg.id)
                                } else {
                                    let highlight = viewModel.rowHighlight(for: msg)
                                    CondensedMsgView(
                                        msg: msg,
                                        needed: viewModel.neededBadges(for: msg),
                                        highlight: highlight,
                                        showsMode: DecodeRowLayout.showsModeSuffix(for: msg, isFT4: isFT4),
                                        isActiveQSO: DecodeRowLayout.isActiveQSO(msg, activeCallsign: activeCallsign)
                                    )
                                        .font(.body)
                                        .dynamicTypeSize(.medium ... .accessibility5)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .background(backgroundColor(for: msg, isNewCallsign: viewModel.isNewCQCallsign(msg), highlight: highlight, colors: rowColors))
                                        .overlay {
                                            KeyboardSelectionOutline(isSelected: msg.id == viewModel.keyboardSelectedMessageID)
                                        }
                                        .swipeToReply(
                                            allowReply: allowReply && msg.allowsReply,
                                            messageID: msg.id,
                                            dragOffset: $dragOffset,
                                            didTriggerHaptic: $didTriggerHaptic,
                                            userDragging: $userDragging,
                                            onTap: { viewModel.reply(to: msg) }
                                        ) {
                                            viewModel.reply(to: msg)
                                        }
                                        .decodedMessageContextMenu(msg, allowReply: allowReply) {
                                            viewModel.reply(to: msg)
                                        }
                                        .accessibilityIdentifier("decodeRow_\(msg.callsign ?? "")")
                                        .id(msg.id)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
                // Scroll to last message when a new one is appended
                .onChange(of: filtered.last?.id) { lastID in
                    guard let lastID else { return }
                    guard !userDragging else { return }

                    DispatchQueue.main.async {
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo(lastID, anchor: .bottom)
                        }
                    }
                }
                // Keep the keyboard selection in view
                .onChange(of: viewModel.keyboardSelectedMessageID) { id in
                    guard let id, filtered.contains(where: { $0.id == id }) else { return }
                    withAnimation(.easeOut(duration: 0.25)) { proxy.scrollTo(id, anchor: .center) }
                }
                // Scroll to last message on appear
                .onAppear {
                    if let lastID = filtered.last?.id {
                        DispatchQueue.main.async {
                            withAnimation(.easeOut(duration: 0.25)) {
                                proxy.scrollTo(lastID, anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
    }
}
