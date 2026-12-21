//
//  ActivationMilestones.swift
//  ft_ham
//
//  Created by Pablo Turrion on 05/12/26.
//

import Foundation

/// The first steps of a new install, in order. Each is sent once per install
/// as `feature_action` with feature `activation`, action `completed` and the
/// milestone in `source`. Together with `first_open` they give the activation
/// funnel: install, first listen, first decode, first QSO.
enum ActivationMilestone: String, CaseIterable {
    /// RX started for the first time.
    case firstListen = "first_listen"
    /// The first message decoded from the air.
    case firstDecode = "first_decode"
    /// The first QSO written to the logbook.
    case firstQSO = "first_qso"
}

/// Remembers which milestones an install has reached.
///
/// Installs that existed before milestones were tracked have already
/// listened, decoded and logged, so `prepare(defaults:)` marks every
/// milestone as reached for them without sending anything. Otherwise the
/// first update would report every existing user as a new one.
enum ActivationMilestones {

    enum Keys {
        static let prepared = "activation.prepared"
        static let hasAcceptedTerms = "hasAcceptedTerms"

        static func reached(_ milestone: ActivationMilestone) -> String {
            "activation.reached.\(milestone.rawValue)"
        }
    }

    /// Call at launch, before any milestone can be reached. Runs once per
    /// install: an install whose terms were already accepted is an existing
    /// one, and all its milestones count as reached.
    static func prepare(defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: Keys.prepared) else { return }
        defaults.set(true, forKey: Keys.prepared)

        guard defaults.bool(forKey: Keys.hasAcceptedTerms) else { return }
        for milestone in ActivationMilestone.allCases {
            defaults.set(true, forKey: Keys.reached(milestone))
        }
    }

    /// Marks `milestone` as reached. `true` only the first time, which is
    /// when it should be sent.
    static func markReached(_ milestone: ActivationMilestone, defaults: UserDefaults = .standard) -> Bool {
        prepare(defaults: defaults)
        let key = Keys.reached(milestone)
        guard !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        return true
    }
}

extension UsageAnalytics {

    /// Sends `feature_action` activation/completed with the milestone in
    /// `source`, the first time this install reaches it. A milestone reached
    /// while usage statistics are off is still remembered, so it is never
    /// sent late.
    func recordActivation(_ milestone: ActivationMilestone, defaults: UserDefaults = .standard) {
        guard ActivationMilestones.markReached(milestone, defaults: defaults) else { return }
        recordAction(.activation, .completed, source: milestone.rawValue)
    }
}
