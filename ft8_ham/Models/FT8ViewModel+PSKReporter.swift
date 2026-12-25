//
//  FT8ViewModel+PSKReporter.swift
//  ft_ham
//
//  Hands each slot's decodes to PSK Reporter. Validation is pure and cheap,
//  so it runs here; batching, encoding and the network run in the premium
//  engine, never on the main actor.
//

import Foundation

extension FT8ViewModel {

    /// Our station as reported, from the global callsign and grid settings.
    /// Nil when either is not good enough to publish.
    var pskReporterReceiver: PSKReporterReceiver? {
        PSKReporterReceptionValidator.receiver(
            callsign: callsign,
            locator: locator,
            antenna: pskReporterAntenna,
            rig: FeatureFlagManager.shared.isEnabled(.pskReporterRig) ? pskReporterRig : ""
        )
    }

    /// Dial frequency of the band in use, in Hz. Nil when it is not known
    /// (an unknown band, or a Custom band without a dial frequency).
    var effectiveDialFrequencyHz: Double? {
        dialFrequencyHz(for: currentTuning)
    }

    /// Dial frequency in Hz for a band and custom dial frequency, in the
    /// current mode. Nil when it is not known.
    func dialFrequencyHz(for tuning: DecodeTuning) -> Double? {
        PSKReporterFrequency.dialHz(
            band: tuning.band,
            mode: isFT4 ? .ft4 : .ft8,
            customDialHz: tuning.customDialHz
        )
    }

    /// Whether decodes in the current mode are reported.
    var isPSKReportingCurrentMode: Bool {
        isFT4 ? pskReporterFT4 : pskReporterFT8
    }

    /// - Parameter tuning: the band and dial frequency the slot was received
    ///   on, which can be the previous band just after a change.
    func reportToPSKReporter(_ messages: [FT8Message], tuning: DecodeTuning? = nil) {
        guard pskReporterEnabled, isPSKReportingCurrentMode,
              !PremiumManager.shared.blocksPremiumFeatures,
              let receiver = pskReporterReceiver else { return }
        let receptions = PSKReporterReceptionValidator.receptions(
            from: messages,
            dialFrequencyHz: dialFrequencyHz(for: tuning ?? currentTuning),
            ownCallsign: receiver.callsign
        )
        guard !receptions.isEmpty else { return }
        PremiumFeatures.pskReporter.submit(receptions, receiver: receiver)
    }
}
