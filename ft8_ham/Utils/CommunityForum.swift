//
//  CommunityForum.swift
//  ft_ham
//

import UIKit

/// The public forum (GitHub Discussions), behind flag `communityLink`.
enum CommunityForum {
    static let url = URL(string: "https://github.com/pablots25/ft_ham/discussions")!

    /// Opens the forum in the browser.
    @MainActor
    static func open(analytics: UsageAnalytics = .shared, openURL: (URL) -> Void = { UIApplication.shared.open($0) }) {
        SettingsAnalytics.recordOpened("community", analytics: analytics)
        openURL(url)
    }
}
