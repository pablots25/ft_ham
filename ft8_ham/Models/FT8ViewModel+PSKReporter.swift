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
            antenna: pskReporterAntenna
        )
    }

    /// Dial frequency of the band in use, in Hz. Nil when it is not known
    /// (an unknown band, or a Custom band without a dial frequency).
    var effectiveDialFrequencyHz: Double? {
        PSKReporterFrequency.dialHz(
            band: selectedBand,
            mode: isFT4 ? .ft4 : .ft8,
            customDialHz: customDialFrequencyHz
        )
    }

    /// Whether decodes in the current mode are reported.
    var isPSKReportingCurrentMode: Bool {
        isFT4 ? pskReporterFT4 : pskReporterFT8
    }

    func reportToPSKReporter(_ messages: [FT8Message]) {
        guard pskReporterEnabled, isPSKReportingCurrentMode,
              !PremiumManager.shared.blocksPremiumFeatures,
              let receiver = pskReporterReceiver else { return }
        let receptions = PSKReporterReceptionValidator.receptions(
            from: messages,
            dialFrequencyHz: effectiveDialFrequencyHz,
            ownCallsign: receiver.callsign
        )
        guard !receptions.isEmpty else { return }
        PremiumFeatures.pskReporter.submit(receptions, receiver: receiver)
    }
}
