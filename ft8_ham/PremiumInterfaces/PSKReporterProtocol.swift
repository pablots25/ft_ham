//
//  PSKReporterProtocol.swift
//  ft_ham
//
//  Created by Pablo Turrion on 01/03/26.
//
//

import Foundation
import Combine

// MARK: - Data Structures

/// Local counters for this launch. They describe what this device sent,
/// not what the PSK Reporter server accepted or shows.
public struct PSKReporterStats: Sendable, Equatable {
    /// Reception records handed to the network.
    public var sent: Int
    /// Reception records whose datagram the network stack accepted.
    public var successful: Int
    /// Receptions dropped as duplicates (same station, band and mode).
    public var heldBack: Int
    /// Reception records lost to a send or encoding failure.
    public var errors: Int
    /// Datagrams sent.
    public var datagrams: Int
    /// Receptions waiting for the next datagram.
    public var queued: Int
    /// Distinct stations reported this launch.
    public var uniqueStations: Int
    /// When a datagram last left the device without an error.
    public var lastSuccess: Date?

    public var totalReports: Int { sent }
    public var successfulReports: Int { successful }
    public var failedReports: Int { errors }
    public var pendingReports: Int { queued }

    public init(
        sent: Int = 0,
        successful: Int = 0,
        heldBack: Int = 0,
        errors: Int = 0,
        datagrams: Int = 0,
        queued: Int = 0,
        uniqueStations: Int = 0,
        lastSuccess: Date? = nil
    ) {
        self.sent = sent
        self.successful = successful
        self.heldBack = heldBack
        self.errors = errors
        self.datagrams = datagrams
        self.queued = queued
        self.uniqueStations = uniqueStations
        self.lastSuccess = lastSuccess
    }
}

/// The last reception record sent, for display in the debug screen.
public struct PSKReporterReport: Sendable, Equatable {
    public let receiverCallsign: String
    public let senderCallsign: String
    public let receiverLocator: String
    public let frequencyHz: UInt64
    public let mode: PSKReporterMode
    /// Nil when the decoder could not measure it.
    public let snr: Int?

    public init(
        receiverCallsign: String,
        senderCallsign: String,
        receiverLocator: String,
        frequencyHz: UInt64,
        mode: PSKReporterMode,
        snr: Int?
    ) {
        self.receiverCallsign = receiverCallsign
        self.senderCallsign = senderCallsign
        self.receiverLocator = receiverLocator
        self.frequencyHz = frequencyHz
        self.mode = mode
        self.snr = snr
    }
}

public enum PSKReporterMode: Int, Sendable, CaseIterable {
    case ft8 = 0
    case ft4 = 1

    /// The mode name PSK Reporter expects.
    public var name: String {
        switch self {
        case .ft8: return "FT8"
        case .ft4: return "FT4"
        }
    }
}

/// Our own station, as PSK Reporter shows it. Built from the app's global
/// callsign and grid settings, never stored separately.
public struct PSKReporterReceiver: Sendable, Equatable {
    public let callsign: String
    public let locator: String
    /// Free-form antenna description, nil when the operator left it empty.
    public let antenna: String?
    /// Free-form radio description, nil when the operator left it empty.
    public let rig: String?

    public init(callsign: String, locator: String, antenna: String?, rig: String? = nil) {
        self.callsign = callsign
        self.locator = locator
        self.antenna = antenna
        self.rig = rig
    }
}

/// One validated decode, ready to be reported.
public struct PSKReporterReception: Sendable, Equatable {
    public let senderCallsign: String
    /// Only when the message itself carried the sender's grid.
    public let senderLocator: String?
    /// RF frequency of the signal: dial frequency plus audio offset (USB).
    public let frequencyHz: UInt64
    public let mode: PSKReporterMode
    /// Nil when the decoder could not measure it.
    public let snr: Int?
    /// When the signal was received (the slot time), not when it is sent.
    public let receivedAt: Date
    /// Band name used to tell receptions apart, e.g. "20m".
    public let band: String

    public init(
        senderCallsign: String,
        senderLocator: String?,
        frequencyHz: UInt64,
        mode: PSKReporterMode,
        snr: Int?,
        receivedAt: Date,
        band: String
    ) {
        self.senderCallsign = senderCallsign
        self.senderLocator = senderLocator
        self.frequencyHz = frequencyHz
        self.mode = mode
        self.snr = snr
        self.receivedAt = receivedAt
        self.band = band
    }
}

// MARK: - Protocol

/// Public protocol for PSK Reporter integration
/// Premium implementation provides real reporting to pskreporter.info
/// Stub implementation provides NO-OP methods for public-only builds
public protocol PSKReporterProtocol: ObservableObject, Sendable {
    /// Current statistics
    var stats: PSKReporterStats { get }

    /// Debug log entries
    var debugLog: [String] { get }

    /// Last error message
    var lastError: String? { get }

    /// Last sent packet data
    var lastPacket: Data? { get }

    /// Last report that was sent
    var lastReport: PSKReporterReport? { get }

    /// Whether the last datagram went to the test listener
    var isTestMode: Bool { get }

    /// The software identifier string sent to PSK Reporter (e.g. "FT Ham v1.2.3").
    var decoderSoftware: String { get }

    /// Queues the receptions of one slot. They are batched, deduplicated and
    /// sent at most once every five minutes, never on the caller's thread.
    func submit(_ receptions: [PSKReporterReception], receiver: PSKReporterReceiver)

    /// Sends what is queued now (app going to the background).
    func flushPendingReports()

    /// Sends one record flagged as a test to the PSK Reporter test listener.
    func sendTestPacket(receiver: PSKReporterReceiver)
}
