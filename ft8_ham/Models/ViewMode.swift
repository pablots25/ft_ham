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
}
