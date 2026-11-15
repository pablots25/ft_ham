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

    /// The mode used until the operator picks one. iPad and Mac (the iPad
    /// build reports the `.pad` idiom there) have room for the dashboard.
    static func defaultMode(isPadOrMac: Bool) -> ViewMode {
        isPadOrMac ? .dashboard : .vertical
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
    /// available. On a Mac the vertical view has a wide desktop layout, lists
    /// and controls side by side, so it beats the one-pane separated view.
    static func dashboardFallback(isMac: Bool) -> ViewMode {
        isMac ? .vertical : .separated
    }

    /// The iPad dashboard needs its remote flag and Premium.
    static func isDashboardAvailable(flagEnabled: Bool, premiumUnlocked: Bool) -> Bool {
        flagEnabled && premiumUnlocked
    }
}
