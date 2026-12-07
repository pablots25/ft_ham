//
//  DecodeTuning.swift
//  ft_ham
//
//  Which band and dial frequency a slot's decodes belong to.
//
//  A band change does not discard the slot in progress, as in WSJT-X: the
//  decoder keeps running. A slot is decoded when it ends, so its decodes
//  arrive after the change even when most of its audio came from the old
//  band. WSJT-X keeps the previous frequency for decodes that arrive within
//  0.6 of a period after a band change (`m_freqNominalPeriod`), so they are
//  not spotted to PSK Reporter, or written to the log, on the new band.
//  The same rule applies here: a change in the first 40 % of a slot counts
//  for that slot, a later one only from the next slot.
//

import Foundation

/// The band and the custom dial frequency (used on the Custom band).
struct DecodeTuning: Equatable {
    var band: FT8Message.Band
    var customDialHz: Double
}

/// Holds a band change back for decodes until 0.6 of a slot has passed.
struct DecodeTuningTracker {
    /// The share of a slot after which a band change applies to decodes.
    static let delayFraction = 0.6

    /// What decodes are attributed to now.
    private(set) var settled: DecodeTuning
    /// A change not applied to decodes yet, and when it will be.
    private(set) var pending: (tuning: DecodeTuning, effectiveAt: Date)?

    init(_ tuning: DecodeTuning) {
        settled = tuning
    }

    /// Records a change made at `date`. A change back to the tuning decodes
    /// still use (a quick A → B → A) cancels the pending one.
    mutating func tuningChanged(to tuning: DecodeTuning, at date: Date, slotLength: TimeInterval) {
        settle(at: date)
        guard tuning != settled else {
            pending = nil
            return
        }
        pending = (tuning, date.addingTimeInterval(Self.delayFraction * slotLength))
    }

    /// The tuning decodes arriving at `date` belong to.
    mutating func tuning(at date: Date) -> DecodeTuning {
        settle(at: date)
        return settled
    }

    private mutating func settle(at date: Date) {
        guard let pending, date >= pending.effectiveAt else { return }
        settled = pending.tuning
        self.pending = nil
    }
}
