//
//  AnalyticsRadioMode.swift
//  ft_ham
//
//  Created by Pablo Turrion on 22/12/26.
//

import Foundation

/// The digital mode sent as `radio_mode` on usage events, so GA4 can split
/// listening, transmitting, decodes and QSOs by mode.
enum AnalyticsRadioMode: String, CaseIterable {
    case ft8
    case ft4

    /// The `@AppStorage` key `FT8ViewModel.isFT4` is stored under.
    static let storageKey = "isFT4"

    init(isFT4: Bool) {
        self = isFT4 ? .ft4 : .ft8
    }

    /// The mode the app runs in now, read from its stored setting.
    static func current(defaults: UserDefaults = .standard) -> AnalyticsRadioMode {
        AnalyticsRadioMode(isFT4: defaults.bool(forKey: storageKey))
    }
}

/// Counts something per mode during a session and sends one event per mode
/// when flushed, with `count` and `radio_mode`. Used for `messages_decoded`
/// and `qso_logged`, which are sent in batches when the app leaves the
/// foreground: the operator may have used both modes in between.
struct PerModeCounter {
    /// Upper bound per mode, or `nil` for none.
    let limit: Int?
    private(set) var counts: [AnalyticsRadioMode: Int] = [:]

    init(limit: Int? = nil) {
        self.limit = limit
    }

    var isEmpty: Bool { counts.isEmpty }

    mutating func add(_ count: Int, mode: AnalyticsRadioMode) {
        guard count > 0 else { return }
        let total = (counts[mode] ?? 0) + count
        counts[mode] = limit.map { min(total, $0) } ?? total
    }

    /// Sends one `event` per mode with a count, in a stable order, then
    /// starts again from zero.
    mutating func flush(event: String, to logger: AnalyticsLogging) {
        for mode in AnalyticsRadioMode.allCases {
            guard let count = counts[mode], count > 0 else { continue }
            logger.logEvent(event, parameters: [
                AnalyticsParam.count: NSNumber(value: count),
                AnalyticsParam.radioMode: mode.rawValue
            ])
        }
        counts.removeAll()
    }
}
