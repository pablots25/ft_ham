//
//  ReceptionReport.swift
//  ft_ham
//
//  Created by Pablo Turrion on 11/09/26.
//

import Foundation
import CoreLocation
import SwiftUI

/// One `<receptionReport>` row from PSK Reporter: `receiverCallsign` heard
/// `senderCallsign` at `frequencyHz` with `snr`.
///
/// A receiver that sends no valid grid is kept: it still heard us, it just
/// cannot be placed on the map or given a distance.
struct ReceptionReport: Identifiable, Hashable, Sendable, Codable {
    let receiverCallsign: String
    /// Upper-cased; nil when the receiver sent no valid grid.
    let receiverLocator: String?
    let senderCallsign: String
    /// RF frequency; nil when the report carries none.
    let frequencyHz: Int64?
    let snr: Int?
    let mode: String
    let flowStart: Date
    /// The receiver's DXCC entity name, when PSK Reporter sends it.
    var receiverDXCC: String? = nil
    /// Upper-cased; nil when PSK Reporter knows no valid grid for the sender.
    var senderLocator: String? = nil
    /// The sender's DXCC entity name, when PSK Reporter sends it.
    var senderDXCC: String? = nil

    var id: String { "\(receiverCallsign)|\(frequencyHz ?? 0)|\(Int(flowStart.timeIntervalSince1970))" }

    /// The band the report was heard on, from its frequency.
    var band: FT8Message.Band? {
        guard let hz = frequencyHz, hz > 0 else { return nil }
        let band = FT8Message.Band.fromFrequency(Double(hz))
        return band == .unknown || band == .custom ? nil : band
    }

    /// The other station: the receiver of a report about us, the sender of
    /// a report we made.
    func remoteCallsign(_ direction: PropagationDirection) -> String {
        direction == .heardMe ? receiverCallsign : senderCallsign
    }

    func remoteLocator(_ direction: PropagationDirection) -> String? {
        direction == .heardMe ? receiverLocator : senderLocator
    }

    func remoteDXCC(_ direction: PropagationDirection) -> String? {
        direction == .heardMe ? receiverDXCC : senderDXCC
    }
}

/// Which side of a reception report we are on.
enum PropagationDirection: String, CaseIterable, Identifiable, Codable, Sendable {
    // Raw values are sent as analytics `source` and used in cache keys.
    /// Others heard us: we are the sender.
    case heardMe = "heard_me"
    /// We heard others: we are the receiver.
    case heardByMe = "heard_by_me"

    var id: String { rawValue }
}

/// How far back to ask PSK Reporter.
enum HeardMeWindow: Int, CaseIterable, Identifiable {
    // Raw values are seconds and are stored in UserDefaults: never renumber.
    case fifteenMinutes = 900
    case thirtyMinutes = 1_800
    case oneHour = 3_600
    case threeHours = 10_800
    case sixHours = 21_600
    case twelveHours = 43_200
    case twentyFourHours = 86_400

    var id: Int { rawValue }
    var seconds: TimeInterval { TimeInterval(rawValue) }

    var title: LocalizedStringKey {
        switch self {
        case .fifteenMinutes: return "Last 15 min"
        case .thirtyMinutes: return "Last 30 min"
        case .oneHour: return "Last hour"
        case .threeHours: return "Last 3 h"
        case .sixHours: return "Last 6 h"
        case .twelveHours: return "Last 12 h"
        case .twentyFourHours: return "Last 24 h"
        }
    }

    /// `title` as a plain string, for summaries built in code.
    var text: String {
        switch self {
        case .fifteenMinutes: return String(localized: "Last 15 min")
        case .thirtyMinutes: return String(localized: "Last 30 min")
        case .oneHour: return String(localized: "Last hour")
        case .threeHours: return String(localized: "Last 3 h")
        case .sixHours: return String(localized: "Last 6 h")
        case .twelveHours: return String(localized: "Last 12 h")
        case .twentyFourHours: return String(localized: "Last 24 h")
        }
    }

    /// Coarse label for analytics (`source` of `feature_action`).
    var analyticsSource: String {
        switch self {
        case .fifteenMinutes: return "15m"
        case .thirtyMinutes: return "30m"
        case .oneHour: return "1h"
        case .threeHours: return "3h"
        case .sixHours: return "6h"
        case .twelveHours: return "12h"
        case .twentyFourHours: return "24h"
        }
    }
}

/// A receiver that heard us, aggregated over its reports.
struct HeardMeStation: Identifiable, Hashable, Sendable {
    let callsign: String
    let locator: String
    let latitude: Double
    let longitude: Double
    let bestSNR: Int?
    let lastHeard: Date
    /// Great-circle distance from our grid, in km; nil when our grid is unknown.
    let distanceKm: Double?
    let reportCount: Int

    var id: String { callsign }
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
