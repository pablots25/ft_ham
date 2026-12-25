//
//  PSKReporterReceptionValidator.swift
//  ft_ham
//
//  Decides which decodes are reported to PSK Reporter and with which RF
//  frequency. Pure functions, no I/O: everything here is unit tested.
//

import Foundation

/// Why a decode is not reported.
enum PSKReporterRejectReason: Error, Equatable {
    /// Our own transmission.
    case transmitted
    /// Decoded from a recording, not from the live receiver.
    case notLive
    /// An internal row, free text or telemetry.
    case notAStationMessage
    /// No sender callsign in the message.
    case noSender
    /// The sender was sent as a hash (`<...>` or `<CALL>`), so the decoder
    /// did not receive the full callsign in this message.
    case hashedSender
    /// The sender is not an amateur callsign.
    case invalidSender
    /// The sender is our own callsign.
    case ownCallsign
    /// The dial frequency or audio offset is missing or out of range.
    case invalidFrequency
}

/// RF frequency of a received signal.
enum PSKReporterFrequency {
    /// Audio offsets FT8/FT4 can use inside an SSB passband.
    static let audioOffsetRange: ClosedRange<Double> = 0...5_000

    /// FT Ham always works in USB, so the signal sits `audioOffsetHz` above
    /// the dial frequency. Nil when either value is missing or implausible.
    static func rfHz(dialHz: Double?, audioOffsetHz: Double) -> UInt64? {
        guard let dialHz, dialHz.isFinite, dialHz > 0,
              audioOffsetHz.isFinite, audioOffsetRange.contains(audioOffsetHz) else { return nil }
        let rf = (dialHz + audioOffsetHz).rounded()
        guard rf < Double(UInt64.max) else { return nil }
        return UInt64(rf)
    }

    /// Dial frequency of the band in use: the band plan frequency for the
    /// mode, or the operator's custom dial frequency on the Custom band.
    static func dialHz(
        band: FT8Message.Band,
        mode: FT8Message.FT8MessageMode,
        customDialHz: Double
    ) -> Double? {
        if let known = band.frequency(for: mode) { return known }
        guard band == .custom, customDialHz.isFinite, customDialHz > 0 else { return nil }
        return customDialHz
    }

    /// Band name of an RF frequency, used to tell receptions apart. Outside
    /// the band plan it falls back to the 100 kHz segment.
    static func bandName(forHz hz: UInt64) -> String {
        let band = FT8Message.Band.fromFrequency(Double(hz))
        if band != .unknown, band != .custom { return band.rawValue }
        return "\(hz / 100_000)x100kHz"
    }
}

enum PSKReporterReceptionValidator {

    /// Our station as PSK Reporter shows it, or nil when the settings are
    /// not good enough to be published (no callsign or no valid grid).
    static func receiver(callsign: String, locator: String, antenna: String, rig: String = "") -> PSKReporterReceiver? {
        let call = callsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard (3...20).contains(call.count),
              call.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "/") }),
              call.contains(where: \.isLetter),
              let grid = normalizedLocator(locator) else { return nil }
        return PSKReporterReceiver(
            callsign: call,
            locator: grid,
            antenna: stationDetail(antenna),
            rig: stationDetail(rig)
        )
    }

    /// An antenna or radio description ready to publish: trimmed, at most 60
    /// characters and 254 UTF-8 bytes (what the report format can carry).
    /// Nil when it is empty.
    static func stationDetail(_ text: String) -> String? {
        var detail = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        while detail.utf8.count > 254 { detail.removeLast() }
        return detail.isEmpty ? nil : detail
    }

    /// A 4- or 6-character Maidenhead locator written the usual way
    /// ("IN80dj"), or nil when it is not one.
    static func normalizedLocator(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count == 4 || trimmed.count == 6 else { return nil }
        let square = String(trimmed.prefix(4)).uppercased()
        guard isValidLocator(square) else { return nil }
        guard trimmed.count == 6 else { return square }
        let sub = String(trimmed.suffix(2)).lowercased()
        guard sub.allSatisfy({ ("a"..."x").contains($0) }) else { return nil }
        return square + sub
    }

    /// Validates one decode.
    static func reception(
        from message: FT8Message,
        dialFrequencyHz: Double?,
        ownCallsign: String
    ) -> Result<PSKReporterReception, PSKReporterRejectReason> {
        if message.isTX { return .failure(.transmitted) }
        if message.msgType == .internalTimestamp || message.msgType == .unknown {
            return .failure(.notAStationMessage)
        }
        if !message.isRealtime { return .failure(.notLive) }

        guard let sender = message.callsign?.uppercased(), !sender.isEmpty else {
            return .failure(.noSender)
        }
        if message.text.uppercased().contains("<\(sender)>") { return .failure(.hashedSender) }
        guard CompoundCallsign.parse(sender, freeTextStation: nil) != nil,
              !CompoundCallsign.isElevenMeterFormat(sender) else {
            return .failure(.invalidSender)
        }
        if sender == ownCallsign.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
            return .failure(.ownCallsign)
        }

        guard let rfHz = PSKReporterFrequency.rfHz(dialHz: dialFrequencyHz, audioOffsetHz: message.frequency) else {
            return .failure(.invalidFrequency)
        }

        let mode: PSKReporterMode
        switch message.mode {
        case .ft8: mode = .ft8
        case .ft4: mode = .ft4
        }

        // Only a grid the message itself carried, never a guess.
        let senderLocator = message.locator.flatMap { isValidLocator($0) ? $0.uppercased() : nil }
        let snr = message.measuredSNR.isFinite ? Int(message.measuredSNR.rounded()) : nil

        return .success(PSKReporterReception(
            senderCallsign: sender,
            senderLocator: senderLocator,
            frequencyHz: rfHz,
            mode: mode,
            snr: snr.map { min(max($0, -128), 127) },
            receivedAt: message.timestamp,
            band: PSKReporterFrequency.bandName(forHz: rfHz)
        ))
    }

    /// Validates a slot. A station decoded twice in the slot is kept once,
    /// preferring the copy that carries a grid, then the stronger one.
    static func receptions(
        from messages: [FT8Message],
        dialFrequencyHz: Double?,
        ownCallsign: String
    ) -> [PSKReporterReception] {
        var byKey: [String: PSKReporterReception] = [:]
        var order: [String] = []
        for message in messages {
            guard case let .success(reception) = reception(
                from: message, dialFrequencyHz: dialFrequencyHz, ownCallsign: ownCallsign
            ) else { continue }
            let key = "\(reception.senderCallsign)|\(reception.band)|\(reception.mode.name)"
            if let existing = byKey[key] {
                if isBetter(reception, than: existing) { byKey[key] = reception }
            } else {
                byKey[key] = reception
                order.append(key)
            }
        }
        return order.compactMap { byKey[$0] }
    }

    private static func isBetter(_ a: PSKReporterReception, than b: PSKReporterReception) -> Bool {
        if (a.senderLocator != nil) != (b.senderLocator != nil) { return a.senderLocator != nil }
        return (a.snr ?? Int.min) > (b.snr ?? Int.min)
    }
}
