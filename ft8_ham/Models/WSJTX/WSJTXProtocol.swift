//
//  WSJTXProtocol.swift
//  ft_ham
//
//  The WSJT-X UDP message protocol (NetworkMessage.hpp in WSJT-X), so
//  loggers and helpers written for WSJT-X work with FT Ham: GridTracker,
//  JTAlert, Log4OM, MacLoggerDX, RUMlog, N1MM and others.
//
//  Every datagram is a Qt QDataStream (schema 2, big-endian):
//    magic 0xADBCCBDA, schema, message type, client id, then the fields.
//  This file only encodes and decodes bytes, so it is unit tested without a
//  network. `WSJTXUDPService` sends and receives the datagrams.
//

import Foundation

enum WSJTXProtocol {
    static let magic: UInt32 = 0xADBC_CBDA
    static let schema: UInt32 = 2
    /// Highest schema we understand, sent in the heartbeat.
    static let maximumSchema: UInt32 = 3
    static let defaultPort: UInt16 = 2237
    static let defaultHost = "127.0.0.1"
    /// Shown by the clients as the name of the "instance".
    static let clientID = "FT Ham"

    enum MessageType: UInt32 {
        case heartbeat = 0
        case status = 1
        case decode = 2
        case clear = 3
        case reply = 4
        case qsoLogged = 5
        case close = 6
        case replay = 7
        case haltTx = 8
        case freeText = 9
        case wsprDecode = 10
        case location = 11
        case loggedADIF = 12
        case highlightCallsign = 13
        case switchConfiguration = 14
        case configure = 15
    }

    /// The one-character mode WSJT-X puts in a Decode message.
    static func decodeModeSymbol(isFT4: Bool) -> String {
        isFT4 ? "+" : "~"
    }

    static func modeName(isFT4: Bool) -> String {
        isFT4 ? "FT4" : "FT8"
    }
}

// MARK: - Outgoing messages

struct WSJTXStatus: Equatable {
    var dialFrequencyHz: UInt64
    var mode: String
    var dxCall: String
    var report: String
    var txMode: String
    var txEnabled: Bool
    var transmitting: Bool
    var decoding: Bool
    var rxDF: UInt32
    var txDF: UInt32
    var deCall: String
    var deGrid: String
    var dxGrid: String
    var txWatchdog: Bool = false
    var subMode: String = ""
    var fastMode: Bool = false
    var specialOperationMode: UInt8 = 0
    var frequencyTolerance: UInt32 = UInt32.max
    var trPeriodSeconds: UInt32
    var configurationName: String = "Default"
    var txMessage: String
}

struct WSJTXDecode: Equatable {
    var isNew: Bool
    /// Milliseconds since 00:00 UTC.
    var timeMilliseconds: UInt32
    var snr: Int32
    var deltaTimeSeconds: Double
    var deltaFrequencyHz: UInt32
    var mode: String
    var message: String
    var lowConfidence: Bool = false
    var offAir: Bool = false
}

struct WSJTXQSOLogged: Equatable {
    var dateTimeOff: Date
    var dxCall: String
    var dxGrid: String
    var txFrequencyHz: UInt64
    var mode: String
    var reportSent: String
    var reportReceived: String
    var txPower: String = ""
    var comments: String = ""
    var name: String = ""
    var dateTimeOn: Date
    var operatorCall: String = ""
    var myCall: String
    var myGrid: String
    var exchangeSent: String = ""
    var exchangeReceived: String = ""
    var propagationMode: String = ""
}

enum WSJTXOutgoing: Equatable {
    case heartbeat(version: String, revision: String)
    case status(WSJTXStatus)
    case decode(WSJTXDecode)
    case clear
    case qsoLogged(WSJTXQSOLogged)
    case close
    case loggedADIF(String)

    var type: WSJTXProtocol.MessageType {
        switch self {
        case .heartbeat: return .heartbeat
        case .status: return .status
        case .decode: return .decode
        case .clear: return .clear
        case .qsoLogged: return .qsoLogged
        case .close: return .close
        case .loggedADIF: return .loggedADIF
        }
    }

    func encoded(id: String = WSJTXProtocol.clientID) -> Data {
        var w = QDataStreamWriter()
        w.write(WSJTXProtocol.magic)
        w.write(WSJTXProtocol.schema)
        w.write(type.rawValue)
        w.write(utf8: id)

        switch self {
        case let .heartbeat(version, revision):
            w.write(WSJTXProtocol.maximumSchema)
            w.write(utf8: version)
            w.write(utf8: revision)

        case let .status(s):
            w.write(s.dialFrequencyHz)
            w.write(utf8: s.mode)
            w.write(utf8: s.dxCall)
            w.write(utf8: s.report)
            w.write(utf8: s.txMode)
            w.write(s.txEnabled)
            w.write(s.transmitting)
            w.write(s.decoding)
            w.write(s.rxDF)
            w.write(s.txDF)
            w.write(utf8: s.deCall)
            w.write(utf8: s.deGrid)
            w.write(utf8: s.dxGrid)
            w.write(s.txWatchdog)
            w.write(utf8: s.subMode)
            w.write(s.fastMode)
            w.write(s.specialOperationMode)
            w.write(s.frequencyTolerance)
            w.write(s.trPeriodSeconds)
            w.write(utf8: s.configurationName)
            w.write(utf8: s.txMessage)

        case let .decode(d):
            w.write(d.isNew)
            w.write(d.timeMilliseconds)
            w.write(d.snr)
            w.write(d.deltaTimeSeconds)
            w.write(d.deltaFrequencyHz)
            w.write(utf8: d.mode)
            w.write(utf8: d.message)
            w.write(d.lowConfidence)
            w.write(d.offAir)

        case .clear, .close:
            break

        case let .qsoLogged(q):
            w.write(dateTime: q.dateTimeOff)
            w.write(utf8: q.dxCall)
            w.write(utf8: q.dxGrid)
            w.write(q.txFrequencyHz)
            w.write(utf8: q.mode)
            w.write(utf8: q.reportSent)
            w.write(utf8: q.reportReceived)
            w.write(utf8: q.txPower)
            w.write(utf8: q.comments)
            w.write(utf8: q.name)
            w.write(dateTime: q.dateTimeOn)
            w.write(utf8: q.operatorCall)
            w.write(utf8: q.myCall)
            w.write(utf8: q.myGrid)
            w.write(utf8: q.exchangeSent)
            w.write(utf8: q.exchangeReceived)
            w.write(utf8: q.propagationMode)

        case let .loggedADIF(adif):
            w.write(utf8: adif)
        }
        return w.data
    }
}

// MARK: - Incoming messages

/// What a client asks FT Ham to do. Messages we do not act on are dropped
/// by `WSJTXIncoming.decode(_:)`.
enum WSJTXIncoming: Equatable {
    /// Double-click on a decode in the client: answer that station.
    case reply(time: UInt32, snr: Int32, deltaTime: Double, deltaFrequency: UInt32,
               mode: String, message: String, lowConfidence: Bool, modifiers: UInt8)
    /// Stop transmitting. `autoTxOnly` only turns auto TX off and lets the
    /// current transmission finish.
    case haltTx(autoTxOnly: Bool)
    /// The client asks every server to identify itself.
    case heartbeat
    /// Clears the band activity (window 0), the Rx frequency (1) or both (2).
    case clear(window: UInt8)

    static func decode(_ data: Data) -> WSJTXIncoming? {
        var r = QDataStreamReader(data)
        guard let magic = r.readUInt32(), magic == WSJTXProtocol.magic,
              let schema = r.readUInt32(), schema >= 2,
              let rawType = r.readUInt32(),
              let type = WSJTXProtocol.MessageType(rawValue: rawType),
              r.readUTF8() != nil
        else { return nil }

        switch type {
        case .reply:
            guard let time = r.readUInt32(),
                  let snr = r.readInt32(),
                  let dt = r.readDouble(),
                  let df = r.readUInt32(),
                  let mode = r.readUTF8(),
                  let message = r.readUTF8(),
                  let lowConfidence = r.readBool()
            else { return nil }
            // Added in schema 3. Older clients stop at low confidence.
            let modifiers = r.readUInt8() ?? 0
            return .reply(time: time, snr: snr, deltaTime: dt, deltaFrequency: df,
                          mode: mode, message: message, lowConfidence: lowConfidence,
                          modifiers: modifiers)
        case .haltTx:
            guard let autoTxOnly = r.readBool() else { return nil }
            return .haltTx(autoTxOnly: autoTxOnly)
        case .heartbeat:
            return .heartbeat
        case .clear:
            return .clear(window: r.readUInt8() ?? 0)
        default:
            return nil
        }
    }
}

// MARK: - QDataStream

/// Writes Qt 5 QDataStream values, big-endian.
struct QDataStreamWriter {
    private(set) var data = Data()

    mutating func write(_ value: UInt8) { data.append(value) }
    mutating func write(_ value: Bool) { data.append(value ? 1 : 0) }
    mutating func write(_ value: UInt32) { append(value.bigEndian) }
    mutating func write(_ value: Int32) { append(value.bigEndian) }
    mutating func write(_ value: UInt64) { append(value.bigEndian) }
    mutating func write(_ value: Int64) { append(value.bigEndian) }
    mutating func write(_ value: Double) { append(value.bitPattern.bigEndian) }

    /// A QByteArray holding UTF-8: a 32-bit length, then the bytes. An empty
    /// string is written as an empty array, which every client accepts.
    mutating func write(utf8 string: String) {
        let bytes = Data(string.utf8)
        write(UInt32(bytes.count))
        data.append(bytes)
    }

    /// A QDateTime in UTC: Julian day (qint64), milliseconds since midnight
    /// (quint32), then time spec 1 (UTC).
    mutating func write(dateTime date: Date) {
        let (julianDay, milliseconds) = QDataStreamWriter.julianDayAndMilliseconds(for: date)
        write(julianDay)
        write(milliseconds)
        write(UInt8(1))
    }

    /// Julian day number and milliseconds since 00:00 UTC of `date`.
    static func julianDayAndMilliseconds(for date: Date) -> (Int64, UInt32) {
        // 1970-01-01 is Julian day 2440588.
        let totalMilliseconds = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
        let msPerDay: Int64 = 86_400_000
        var days = totalMilliseconds / msPerDay
        var remainder = totalMilliseconds % msPerDay
        if remainder < 0 {
            days -= 1
            remainder += msPerDay
        }
        return (2_440_588 + days, UInt32(remainder))
    }

    /// Milliseconds since 00:00 UTC, the QTime of a Decode message.
    static func millisecondsSinceMidnightUTC(_ date: Date) -> UInt32 {
        julianDayAndMilliseconds(for: date).1
    }

    private mutating func append<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value) { data.append(contentsOf: $0) }
    }
}

/// Reads Qt 5 QDataStream values, big-endian. Every read returns nil past the
/// end of the datagram instead of trapping.
struct QDataStreamReader {
    private let bytes: [UInt8]
    private var offset = 0

    init(_ data: Data) { bytes = [UInt8](data) }

    mutating func readUInt8() -> UInt8? {
        guard offset < bytes.count else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func readBool() -> Bool? { readUInt8().map { $0 != 0 } }

    mutating func readUInt32() -> UInt32? { readInteger() }
    mutating func readInt32() -> Int32? { readInteger() }
    mutating func readUInt64() -> UInt64? { readInteger() }

    mutating func readDouble() -> Double? {
        readUInt64().map { Double(bitPattern: $0) }
    }

    /// A QByteArray: 0xFFFFFFFF is a null array, read as "".
    mutating func readUTF8() -> String? {
        guard let length = readUInt32() else { return nil }
        if length == UInt32.max { return "" }
        let count = Int(length)
        guard count <= bytes.count - offset else { return nil }
        defer { offset += count }
        return String(decoding: bytes[offset..<offset + count], as: UTF8.self)
    }

    private mutating func readInteger<T: FixedWidthInteger>() -> T? {
        let size = MemoryLayout<T>.size
        guard size <= bytes.count - offset else { return nil }
        var value: T = 0
        for byte in bytes[offset..<offset + size] {
            value = (value << 8) | T(byte)
        }
        offset += size
        return value
    }
}
