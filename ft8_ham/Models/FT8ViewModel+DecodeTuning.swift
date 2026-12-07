//
//  FT8ViewModel+DecodeTuning.swift
//  ft_ham
//
//  Attributes each slot's decodes to the band it was mostly received on,
//  as WSJT-X does. See `DecodeTuningTracker`.
//

import Foundation

extension FT8ViewModel {

    /// The band and custom dial frequency selected now.
    var currentTuning: DecodeTuning {
        DecodeTuning(band: selectedBand, customDialHz: customDialFrequencyHz)
    }

    /// Seconds per slot in the current mode.
    var slotLength: TimeInterval {
        isFT4 ? 7.5 : 15.0
    }

    /// Records a band (or custom dial) change. `previous` is the tuning in
    /// use before it, which decodes keep for 0.6 of a slot.
    func recordTuningChange(from previous: DecodeTuning, at date: Date = AppClock.now()) {
        var tracker = decodeTuningTracker ?? DecodeTuningTracker(previous)
        tracker.tuningChanged(to: currentTuning, at: date, slotLength: slotLength)
        decodeTuningTracker = tracker
    }

    /// The band and dial frequency decodes arriving now belong to.
    func tuningForDecodes(at date: Date = AppClock.now()) -> DecodeTuning {
        guard var tracker = decodeTuningTracker else { return currentTuning }
        let tuning = tracker.tuning(at: date)
        decodeTuningTracker = tracker
        return tuning
    }
}
