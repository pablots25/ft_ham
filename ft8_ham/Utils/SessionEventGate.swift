//
//  SessionEventGate.swift
//  ft_ham
//
//  Created by Pablo Turrion on 04/12/26.
//

import Foundation

/// Lets an analytics event through once per key until `reset()`.
///
/// Some events fire on every transmission or every settings change, so a
/// single user could send them more than a hundred times. The gate keeps one
/// event per key, which is enough to know how many users hit each case.
struct SessionEventGate {

    private var seenKeys: Set<String> = []

    /// `true` the first time `key` is seen since the last reset.
    mutating func allows(_ key: String) -> Bool {
        seenKeys.insert(key).inserted
    }

    /// Forgets every key, so each one is let through again.
    mutating func reset() {
        seenKeys.removeAll()
    }
}

/// The station or audio setting behind a `configuration_saved` event. It only
/// keys the once-per-session gate and is not sent as a parameter.
enum ConfigurationSetting: String, CaseIterable {
    case callsign
    case locator
    case audioFrequency
}

extension AnalyticsLogging {

    /// Sends `configuration_saved` once per setting each session. Without
    /// the gate, dragging the frequency slider or a GPS locator update sent
    /// one event per change.
    func logConfigurationSaved(_ setting: ConfigurationSetting, gate: inout SessionEventGate) {
        guard gate.allows(setting.rawValue) else { return }
        logEvent(AnalyticsEventName.configurationSaved, parameters: nil)
    }

    /// Sends `donation_prompt_skipped`. A skip after the probability roll is
    /// a real decision and always goes out. Every other reason goes out once
    /// per trigger and reason each session, since it repeats on every TX.
    func logDonationPromptSkipped(
        triggerSource: String,
        reason: String,
        appLaunches: Int,
        roll: Int? = nil,
        gate: inout SessionEventGate
    ) {
        if roll == nil {
            guard gate.allows("donation|\(triggerSource)|\(reason)") else { return }
        }

        var parameters: [String: Any] = [
            AnalyticsParam.triggerSource: triggerSource,
            AnalyticsParam.reason: reason,
            AnalyticsParam.appLaunches: NSNumber(value: appLaunches)
        ]
        if let roll {
            parameters[AnalyticsParam.roll] = NSNumber(value: roll)
        }
        logEvent(AnalyticsEventName.donationPromptSkipped, parameters: parameters)
    }

    /// Sends `premium_moment_skipped` with the same rule as the donation
    /// skip: rolls always, other reasons once per moment and reason.
    func logPremiumMomentSkipped(
        _ moment: PremiumMoment,
        reason: PremiumMomentSkipReason,
        appLaunches: Int,
        roll: Int? = nil,
        gate: inout SessionEventGate
    ) {
        if roll == nil {
            guard gate.allows("premium|\(moment.rawValue)|\(reason.rawValue)") else { return }
        }
        logPremiumMomentSkipped(moment, reason: reason, appLaunches: appLaunches, roll: roll)
    }
}
