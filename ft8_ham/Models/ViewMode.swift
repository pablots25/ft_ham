//
//  ViewMode.swift
//  ft_ham
//
//  Created by Pablo Turrion on 13/03/26.
//

import SwiftUI

enum ViewMode: String, Codable, CaseIterable, Identifiable {
    case vertical = "Vertical"
    case separated = "TX/RX Separated"
    case condensed = "Condensed"
    case dashboard = "Dashboard"

    var id: String { rawValue }

    var textKey: LocalizedStringKey { LocalizedStringKey(rawValue) }

    /// The mode used until the operator picks one. A Mac window has room for
    /// the dashboard. iPhone and iPad keep the vertical view they always had:
    /// on an iPad without Premium (or with the flag off) a dashboard default
    /// would fall back to the separated view, changing the layout on update.
    static func defaultMode(isMac: Bool) -> ViewMode {
        isMac ? .dashboard : .vertical
    }

    var isIPadOnly: Bool {
        #if DEBUG
        return false
        #else
        return self == .dashboard
        #endif
    }

    /// The Premium feature a mode needs, if any. Picking it without Premium
    /// opens the paywall instead of switching.
    var premiumFeature: PremiumFeature? {
        self == .dashboard ? .iPadDashboard : nil
    }

    /// Whether the operator may switch to this mode right now.
    func canSelect(premiumUnlocked: Bool) -> Bool {
        premiumFeature == nil || premiumUnlocked
    }

    /// What shows when Dashboard is chosen (or is the default) but not
    /// available. A Mac window is wide enough to show both lists of the
    /// vertical view at once, so it beats the one-pane separated view.
    static func dashboardFallback(isMac: Bool) -> ViewMode {
        isMac ? .vertical : .separated
    }

    /// The iPad dashboard needs its remote flag and Premium.
    static func isDashboardAvailable(flagEnabled: Bool, premiumUnlocked: Bool) -> Bool {
        flagEnabled && premiumUnlocked
    }
}
