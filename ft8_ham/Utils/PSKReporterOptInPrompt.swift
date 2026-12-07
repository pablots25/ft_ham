//
//  PSKReporterOptInPrompt.swift
//  ft_ham
//
//  Offers PSK Reporter once to Premium operators who have never decided
//  about it, so more of them show up on pskreporter.info. Reporting
//  publishes the operator's callsign and grid, so it is still their choice:
//  the prompt shows the same notice as the toggle in Settings and only
//  turns reporting on when they tap "Turn On".
//

import Foundation

enum PSKReporterOptInPrompt {
    /// Set once the prompt has been shown, whatever the answer.
    static let shownKey = "hasShownPSKReporterOptInPrompt"
    /// Lets a dismissing cover, sheet or alert finish before the alert shows.
    static let presentationDelay: Duration = .milliseconds(800)

    /// - Parameters:
    ///   - flagEnabled: The `pskReporterOptInPrompt` Remote Config flag.
    ///   - hasLoadedPremiumStatus: StoreKit has answered at least once.
    ///   - isPremium: The operator has Premium.
    ///   - reportingEnabled: PSK Reporter is already on.
    ///   - privacyAccepted: The operator has seen the notice and turned
    ///     reporting on at least once. They have already decided, even if
    ///     they turned it off later, so they are not asked again.
    ///   - alreadyShown: This prompt was shown before.
    ///   - hasStation: Callsign and grid are set, without them no report
    ///     can be sent.
    ///   - isBlocked: Something else is on screen or still has to be, such
    ///     as onboarding, What's New, a tutorial or another prompt.
    static func shouldPresent(
        flagEnabled: Bool,
        hasLoadedPremiumStatus: Bool,
        isPremium: Bool,
        reportingEnabled: Bool,
        privacyAccepted: Bool,
        alreadyShown: Bool,
        hasStation: Bool,
        isBlocked: Bool
    ) -> Bool {
        flagEnabled
            && hasLoadedPremiumStatus && isPremium
            && !reportingEnabled && !privacyAccepted
            && !alreadyShown
            && hasStation
            && !isBlocked
    }
}
