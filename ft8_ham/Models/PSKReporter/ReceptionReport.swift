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
struct ReceptionReport: Identifiable, Hashable, Sendable {
    let receiverCallsign: String
    let receiverLocator: String
    let senderCallsign: String
    let frequencyHz: Int64
    let snr: Int?
    let mode: String
    let flowStart: Date

    var id: String { "\(receiverCallsign)|\(frequencyHz)|\(Int(flowStart.timeIntervalSince1970))" }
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
