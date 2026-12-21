//
//  MessageListView.swift
//  ft_ham
//
//  Created by Pablo Turrion on 10/11/25.
//

import SwiftUI

// MARK: - MessageListView

struct MessageListView: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @ObservedObject private var rowColors = RowColorStore.shared
    let messages: [FT8Message]
    let allowReply: Bool

    @AppStorage("replyTapGesture") private var replyTapGesture: ReplyTapGesture = .single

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
        return VStack(spacing: 0) {
            // MARK: - Header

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

            ScrollViewReader { scrollProxy in
                List {
                    if filtered.isEmpty {
                        Group {
                            if MacLayoutPolicy.showsStartRXHint(
                                isMac: RunningPlatform.isMac,
                                isReceivedList: allowReply,
                                isReceiving: viewModel.isSequencerRunning
                            ) {
                                Text("Press Start RX or ⌘R to start receiving.")
                                    .multilineTextAlignment(.center)
                                    .padding(.top, 8)
                            } else {
                                Text("No messages")
                            }
                        }
                            .foregroundStyle(.gray)
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                            .id("empty")
                    } else {
                        ForEach(filtered) { msg in
                            if msg.msgType == .internalTimestamp {
                                MessageView(msg: msg)
                                    .font(.caption2)
                                    .dynamicTypeSize(.medium ... .accessibility5)
                                    .foregroundStyle(.primary)
                                    .underline()
                                    // Wraps rather than running off screen at
                                    // accessibility text sizes.
                                    .lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, minHeight: 0, alignment: .center)
                                    .listRowInsets(EdgeInsets())
                                    .listRowBackground(Color.clear)
                                    .id(msg.id)
                            } else {
                                let highlight = viewModel.rowHighlight(for: msg)
                                MessageView(
                                    msg: msg,
                                    needed: viewModel.neededBadges(for: msg),
                                    highlight: highlight,
                                    showsMode: DecodeRowLayout.showsModeSuffix(for: msg, isFT4: isFT4),
                                    isActiveQSO: DecodeRowLayout.isActiveQSO(msg, activeCallsign: activeCallsign)
                                )
                                    .font(.caption2)
                                    .dynamicTypeSize(.medium ... .accessibility5)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, minHeight: 0, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .onTapGesture(count: replyTapGesture.tapCount) {
                                        guard msg.allowsReply && allowReply else { return }
                                        Haptics.light()
                                        viewModel.reply(to: msg)
                                    }
                                    .macHoverHighlight(msg.allowsReply && allowReply)
                                    .accessibilityIdentifier("decodeRow_\(msg.callsign ?? "")")
                                    .overlay {
                                        KeyboardSelectionOutline(isSelected: msg.id == viewModel.keyboardSelectedMessageID)
                                    }
                                    .swipeActionsIfNeeded(allowReply: msg.allowsReply && allowReply) {
                                        viewModel.reply(to: msg)
                                    }
                                    .decodedMessageContextMenu(msg, allowReply: allowReply) {
                                        viewModel.reply(to: msg)
                                    }
                                    .listRowInsets(EdgeInsets())
                                    .listRowBackground(backgroundColor(for: msg, isNewCallsign: viewModel.isNewCQCallsign(msg), highlight: highlight, colors: rowColors))
                                    .id(msg.id)
                            }
                        }
                    }
                }
                .listStyle(.plain)
                .macDenseListRows()
                .scrollContentBackground(.hidden)
                // Defer the scroll to the next runloop turn: scrolling synchronously
                // while SwiftUI is still applying the List diff makes UIKit target a
                // stale index and crash with NSInternalInconsistencyException
                // ("Attempted to scroll ... out-of-bounds item").
                .onChange(of: filtered.last?.id) { lastId in
                    guard let lastId else { return }
                    DispatchQueue.main.async {
                        withAnimation {
                            scrollProxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
                .onChange(of: viewModel.keyboardSelectedMessageID) { id in
                    guard let id, filtered.contains(where: { $0.id == id }) else { return }
                    withAnimation { scrollProxy.scrollTo(id, anchor: .center) }
                }
                .onAppear {
                    if let lastId = filtered.last?.id {
                        DispatchQueue.main.async {
                            scrollProxy.scrollTo(lastId, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Conditional Swipe Modifier

private extension View {
    @ViewBuilder
    func swipeActionsIfNeeded(allowReply: Bool, action: @escaping () -> Void) -> some View {
        if allowReply {
            swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(action: action) {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
                .tint(.green)
            }
        } else {
            self
        }
    }
}
