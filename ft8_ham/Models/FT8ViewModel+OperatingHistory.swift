//
//  FT8ViewModel+OperatingHistory.swift
//  ft_ham
//
//  Feeds decoded cycles and transmissions to `OperatingHistory`.
//

import Foundation

extension FT8ViewModel {
    var operatingHistoryMode: String { isFT4 ? "FT4" : "FT8" }

    /// - Parameter tuning: the band the cycle was received on.
    func recordOperatingSlot(_ messages: [FT8Message], tuning: DecodeTuning) {
        OperatingHistory.shared.recordSlot(
            messages,
            band: OperatingHistory.bandName(for: tuning),
            mode: operatingHistoryMode,
            myGrid: locator
        )
    }

    func recordOperatingTransmission(_ message: FT8Message, isFreeText: Bool) {
        OperatingHistory.shared.recordTransmission(
            message,
            band: OperatingHistory.bandName(for: currentTuning),
            mode: operatingHistoryMode,
            isFreeText: isFreeText
        )
    }
}
