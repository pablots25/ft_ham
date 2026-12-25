//
//  CommunityInvite.swift
//  ft_ham
//

import Foundation

/// A one-time invitation to share the station setup with other operators,
/// shown after a number of logged QSOs (flag `communityInvite`). By then the
/// operator has a setup that works, which is what the next one needs.
///
/// Pure decisions and links, kept out of `InAppPrompts` so they can be unit
/// tested without UserDefaults or UI.
enum CommunityInvite {

    /// UserDefaults key set once the invitation was on screen. It never shows
    /// again after that, whatever the answer.
    static let shownKey = "hasShownCommunityInvite"
    /// UserDefaults key counting logged QSOs. Kept apart from the rating
    /// counter, which starts over in every version.
    static let qsoCountKey = "communityInviteQSOCount"

    /// QSOs to log before inviting. Well above the rating threshold, so the
    /// two never compete for the same QSO on a new install.
    static let qsoThreshold = 10

    /// The "What radio and interface do you use with FT Ham?" thread.
    static let setupThreadURL = URL(string: "https://github.com/pablots25/ft_ham/discussions/23")!

    static let emailAddress = "ftham@turrion.dev"

    /// A message with the questions of the forum thread, for operators
    /// without a GitHub account. It asks for permission to post the answer.
    static var emailURL: URL? {
        emailURL(
            subject: String(localized: "My FT Ham setup"),
            body: String(localized: "Radio:\niPhone, iPad or Mac model:\nAudio interface:\nTX (VOX, CAT or other):\nTips:\n\nCan we post this on the FT Ham forum? (yes or no):\nCallsign to show, if any:")
        )
    }

    static func emailURL(subject: String, body: String) -> URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = emailAddress
        components.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body),
        ]
        return components.url
    }

    /// Whether logging the QSO number `qsoCount` should raise the invitation.
    /// If another prompt took the session, a later QSO raises it.
    static func shouldPresent(
        flagEnabled: Bool,
        alreadyShown: Bool,
        presentedThisSession: Bool,
        qsoCount: Int,
        threshold: Int = qsoThreshold
    ) -> Bool {
        flagEnabled && !alreadyShown && !presentedThisSession && qsoCount >= threshold
    }
}

/// How the operator answered the invitation.
enum CommunityInviteAnswer: CaseIterable {
    case forum
    case email
    case notNow
}

/// Usage events of the invitation: `community` with `shown`, `opened` or
/// `declined`. The setup itself is never sent.
@MainActor
enum CommunityInviteAnalytics {
    static let shownSource = "setup_invite"

    static func shown(analytics: UsageAnalytics? = nil) {
        (analytics ?? .shared).recordAction(.community, .shown, source: shownSource)
    }

    static func answered(_ answer: CommunityInviteAnswer, analytics: UsageAnalytics? = nil) {
        let analytics = analytics ?? .shared
        switch answer {
        case .forum: analytics.recordAction(.community, .opened, source: "\(shownSource)_forum")
        case .email: analytics.recordAction(.community, .opened, source: "\(shownSource)_email")
        case .notNow: analytics.recordAction(.community, .declined, source: shownSource)
        }
    }
}
