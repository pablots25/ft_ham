//
//  SettingsTips.swift
//  ft_ham
//
//  Created by Pablo Turrion on 07/12/26.
//

import SwiftUI
import TipKit

// Tips that point at settings people miss (flag `settingsDiscoverability`).
// TipKit needs iOS 17: the wrappers below draw nothing on iOS 16.

// MARK: - Settings list

/// The tip at the top of the settings list: what is new when a row carries
/// a "New" badge, how to search otherwise.
struct SettingsListTip: View {
    /// Rows with a "New" badge right now.
    let hasNewRows: Bool

    var body: some View {
        if #available(iOS 17.0, *) {
            if hasNewRows {
                TrackedTipView(tip: NewInSettingsTip(), analyticsID: NewInSettingsTip.analyticsID)
            } else {
                TrackedTipView(tip: SettingsSearchTip(), analyticsID: SettingsSearchTip.analyticsID)
            }
        }
    }

    /// The search box was used: the search tip has done its job.
    static func searchUsed() {
        if #available(iOS 17.0, *) {
            SettingsSearchTip().invalidate(reason: .actionPerformed)
        }
    }

    /// Every badge was opened: nothing new is left to point at.
    static func newRowsSeen() {
        if #available(iOS 17.0, *) {
            NewInSettingsTip().invalidate(reason: .actionPerformed)
        }
    }
}

@available(iOS 17.0, *)
struct SettingsSearchTip: Tip {
    static let analyticsID = "settings_search"

    var title: Text { Text("Find any setting") }
    var message: Text? {
        Text("Search for alerts, antenna or reply gesture to jump straight to the control.")
    }
    var image: Image? { Image(systemName: "magnifyingglass") }
}

@available(iOS 17.0, *)
struct NewInSettingsTip: Tip {
    static let analyticsID = "new_in_settings"

    var title: Text { Text("New settings") }
    var message: Text? {
        Text("Rows marked New were added in this update. Alerts and watched stations now have their own row.")
    }
    var image: Image? { Image(systemName: "sparkles") }
}

// MARK: - Decode list

/// Tips above the RX list: the reply gesture first, then the watch list.
///
/// The RX list is the first screen, and loading TipKit is slow enough to show
/// in the launch time. So the tips wait until the app has started, and once
/// both are done the list no longer loads them at all.
struct DecodeListTips: View {
    @AppStorage(DecodeListTipsPolicy.doneKey) private var isDone = false
    @State private var isReady = false

    var body: some View {
        if #available(iOS 17.0, *), !isDone {
            ZStack {
                if isReady {
                    DecodeListTipsContent { isDone = true }
                }
            }
            .task {
                try? await Task.sleep(for: DecodeListTipsPolicy.remainingDelay())
                guard !Task.isCancelled else { return }
                isReady = true
            }
        }
    }
}

/// When the RX list tips may load.
enum DecodeListTipsPolicy {
    /// Set once the last tip is closed or used.
    static let doneKey = "decodeListTipsDone"
    /// Time left for the app to start, counted from the first RX list.
    static let launchDelay: TimeInterval = 5

    private static let firstListUptime = ProcessInfo.processInfo.systemUptime

    static func remainingDelay() -> Duration {
        let first = firstListUptime
        return remainingDelay(sinceFirstList: ProcessInfo.processInfo.systemUptime - first)
    }

    static func remainingDelay(sinceFirstList elapsed: TimeInterval) -> Duration {
        .seconds(max(0, launchDelay - max(0, elapsed)))
    }

    /// The RX list tips that may be on screen.
    enum Slot: Equatable {
        case reply
        case watch
    }

    /// Which tip the RX list may show: the watch list tip only once the
    /// reply tip is gone. TipKit's own rule for that reads a stored
    /// parameter, which can say "done" while the reply tip is still up, and
    /// two tips in the narrow RX column push the TX/RX controls off screen
    /// on iOS 18.
    static func slot(replyTipInvalidated: Bool) -> Slot {
        replyTipInvalidated ? .watch : .reply
    }
}

@available(iOS 17.0, *)
private struct DecodeListTipsContent: View {
    /// The watch list tip, the last one, was closed or used.
    let onDone: () -> Void

    private let replyTip = ReplyGestureTip()
    private let watchTip = WatchListTip()
    /// Seen from the reply tip's own status, not from a stored parameter.
    @State private var replyTipInvalidated = false

    var body: some View {
        // One tip at a time: two of them in the narrow RX column do not fit.
        Group {
            switch DecodeListTipsPolicy.slot(replyTipInvalidated: replyTipInvalidated) {
            case .reply:
                TrackedTipView(tip: replyTip, analyticsID: ReplyGestureTip.analyticsID, action: openSettings)
            case .watch:
                TrackedTipView(tip: watchTip, analyticsID: WatchListTip.analyticsID, action: openSettings)
            }
        }
        .padding(.horizontal, DecodeRowMetrics.horizontalPadding)
        .task {
            await DecodeListTipRules.listShown.donate()
        }
        .task {
            // The watch list tip waits for the reply tip to be closed, so
            // the list never carries two tips at once.
            for await status in replyTip.statusUpdates {
                if case .invalidated = status {
                    WatchListTip.replyTipDone = true
                    replyTipInvalidated = true
                }
            }
        }
        .task {
            for await status in watchTip.statusUpdates {
                if case .invalidated = status { onDone() }
            }
        }
    }

    private func openSettings(_ action: Tip.Action, analyticsID: String) {
        SettingsAnalytics.recordOpened("tip_\(analyticsID)")
        TabRouter.shared.open(.configuration)
    }
}

@available(iOS 17.0, *)
enum DecodeListTipRules {
    /// The RX list was on screen. Tips wait for a few visits so they do not
    /// pile onto the first launch.
    static let listShown = Tips.Event(id: "decodeListShown")
}

@available(iOS 17.0, *)
struct ReplyGestureTip: Tip {
    static let analyticsID = "reply_gesture"

    var title: Text { Text("Answer with a tap") }
    var message: Text? {
        Text("Tap a caller to reply. To avoid accidental replies, switch to double tap in Configuration > Display.")
    }
    var image: Image? { Image(systemName: "hand.tap") }
    var actions: [Action] {
        [Action(id: "open_settings", title: String(localized: "Go to Configuration"))]
    }
    var rules: [Rule] {
        [#Rule(DecodeListTipRules.listShown) { $0.donations.count >= 3 }]
    }
}

@available(iOS 17.0, *)
struct WatchListTip: Tip {
    static let analyticsID = "watch_list"

    @Parameter
    static var replyTipDone: Bool = false

    var title: Text { Text("Watch for a DXpedition") }
    var message: Text? {
        Text("Add stations in Configuration > Alerts. They get a star in the RX list and can play a sound when heard.")
    }
    var image: Image? { Image(systemName: "star") }
    var actions: [Action] {
        [Action(id: "open_settings", title: String(localized: "Go to Configuration"))]
    }
    var rules: [Rule] {
        [
            #Rule(Self.$replyTipDone) { $0 == true },
            #Rule(DecodeListTipRules.listShown) { $0.donations.count >= 6 },
        ]
    }
}

// MARK: - Tracking

/// A `TipView` that records `settings` / `shown` the first time the tip
/// becomes available in a session, and `dismissed` when its X closes it.
@available(iOS 17.0, *)
private struct TrackedTipView<T: Tip>: View {
    let tip: T
    let analyticsID: String
    var action: ((Tip.Action, String) -> Void)?

    var body: some View {
        TipView(tip) { tipAction in
            action?(tipAction, analyticsID)
        }
        .task {
            var wasShown = false
            for await status in tip.statusUpdates {
                switch status {
                case .available:
                    wasShown = true
                    SettingsAnalytics.recordTipShown(analyticsID)
                case .invalidated(.tipClosed) where wasShown:
                    // Only a close seen here: a tip closed in an earlier
                    // session also starts out invalidated.
                    SettingsAnalytics.recordTipDismissed(analyticsID)
                default:
                    break
                }
            }
        }
    }
}
