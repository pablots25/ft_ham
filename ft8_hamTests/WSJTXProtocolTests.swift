//
//  WSJTXProtocolTests.swift
//  ft8_hamTests
//

import XCTest
@testable import ft8_ham

/// Byte layout of the WSJT-X UDP messages (NetworkMessage.hpp), so the
/// clients written for WSJT-X read FT Ham's datagrams.
final class WSJTXProtocolTests: XCTestCase {

    /// Magic, schema 2, type, then the "FT Ham" id as a QByteArray.
    private func header(type: UInt32) -> [UInt8] {
        [0xAD, 0xBC, 0xCB, 0xDA, 0, 0, 0, 2]
            + be(type)
            + be(UInt32(6)) + Array("FT Ham".utf8)
    }

    private func be(_ value: UInt32) -> [UInt8] {
        withUnsafeBytes(of: value.bigEndian) { Array($0) }
    }

    // MARK: - Outgoing

    func test_close_isTheHeaderOnly() {
        XCTAssertEqual([UInt8](WSJTXOutgoing.close.encoded()), header(type: 6))
    }

    func test_heartbeat_carriesMaximumSchemaVersionAndRevision() {
        let bytes = [UInt8](WSJTXOutgoing.heartbeat(version: "1.4.0", revision: "12").encoded())
        let expected = header(type: 0)
            + be(3)
            + be(5) + Array("1.4.0".utf8)
            + be(2) + Array("12".utf8)
        XCTAssertEqual(bytes, expected)
    }

    func test_decode_layout() {
        let decode = WSJTXDecode(
            isNew: true, timeMilliseconds: 45_296_789, snr: -12,
            deltaTimeSeconds: 0.5, deltaFrequencyHz: 1_234,
            mode: "~", message: "CQ EA4IQL IN80"
        )
        let bytes = [UInt8](WSJTXOutgoing.decode(decode).encoded())
        var expected = header(type: 2)
        expected += [1]                                      // new
        expected += be(45_296_789)                           // QTime
        expected += [0xFF, 0xFF, 0xFF, 0xF4]                 // snr -12
        expected += [0x3F, 0xE0, 0, 0, 0, 0, 0, 0]           // 0.5
        expected += be(1_234)
        expected += be(1) + Array("~".utf8)
        expected += be(14) + Array("CQ EA4IQL IN80".utf8)
        expected += [0, 0]                                   // low confidence, off air
        XCTAssertEqual(bytes, expected)
    }

    func test_status_endsWithTheTxMessage() {
        let status = WSJTXStatus(
            dialFrequencyHz: 14_074_000, mode: "FT8", dxCall: "K1ABC", report: "-10",
            txMode: "FT8", txEnabled: true, transmitting: false, decoding: true,
            rxDF: 1500, txDF: 1500, deCall: "EA4IQL", deGrid: "IN80", dxGrid: "FN42",
            trPeriodSeconds: 15, txMessage: "K1ABC EA4IQL IN80"
        )
        let bytes = [UInt8](WSJTXOutgoing.status(status).encoded())
        XCTAssertEqual(Array(bytes.prefix(header(type: 1).count)), header(type: 1))
        // Dial frequency right after the header, as a quint64.
        let dial = bytes[header(type: 1).count..<header(type: 1).count + 8]
        XCTAssertEqual(Array(dial), [0, 0, 0, 0, 0, 0xD6, 0xC0, 0x90])
        XCTAssertEqual(Array(bytes.suffix(17)), Array("K1ABC EA4IQL IN80".utf8))
    }

    func test_qsoLogged_writesUTCDateTimes() {
        let date = Date(timeIntervalSince1970: 1_796_646_896.789)
        let qso = WSJTXQSOLogged(
            dateTimeOff: date, dxCall: "K1ABC", dxGrid: "FN42", txFrequencyHz: 14_074_000,
            mode: "FT8", reportSent: "-10", reportReceived: "-12", dateTimeOn: date,
            myCall: "EA4IQL", myGrid: "IN80"
        )
        let bytes = [UInt8](WSJTXOutgoing.qsoLogged(qso).encoded())
        let start = header(type: 5).count
        // Julian day 2461382 (2026-12-07), 12:34:56.789 UTC, spec 1 (UTC).
        XCTAssertEqual(Array(bytes[start..<start + 8]), [0, 0, 0, 0, 0, 0x25, 0x8E, 0xC6])
        XCTAssertEqual(Array(bytes[start + 8..<start + 12]), be(45_296_789))
        XCTAssertEqual(bytes[start + 12], 1)
    }

    func test_julianDay_ofTheUnixEpoch() {
        let (day, ms) = QDataStreamWriter.julianDayAndMilliseconds(for: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(day, 2_440_588)
        XCTAssertEqual(ms, 0)
    }

    func test_julianDay_beforeTheEpoch_staysOnTheRightDay() {
        let (day, ms) = QDataStreamWriter.julianDayAndMilliseconds(for: Date(timeIntervalSince1970: -1))
        XCTAssertEqual(day, 2_440_587)
        XCTAssertEqual(ms, 86_399_000)
    }

    // MARK: - Incoming

    private func incoming(type: UInt32, schema: UInt32 = 2, _ body: (inout QDataStreamWriter) -> Void) -> Data {
        var w = QDataStreamWriter()
        w.write(WSJTXProtocol.magic)
        w.write(schema)
        w.write(type)
        w.write(utf8: "GridTracker")
        body(&w)
        return w.data
    }

    func test_reply_isDecoded() {
        let data = incoming(type: 4, schema: 3) { w in
            w.write(UInt32(45_296_789))
            w.write(Int32(-7))
            w.write(0.3)
            w.write(UInt32(1_830))
            w.write(utf8: "~")
            w.write(utf8: "CQ K1ABC FN42")
            w.write(false)
            w.write(UInt8(0))
        }
        XCTAssertEqual(
            WSJTXIncoming.decode(data),
            .reply(time: 45_296_789, snr: -7, deltaTime: 0.3, deltaFrequency: 1_830,
                   mode: "~", message: "CQ K1ABC FN42", lowConfidence: false, modifiers: 0)
        )
    }

    /// Schema 2 clients stop after the low-confidence flag.
    func test_reply_withoutModifiers_isDecoded() {
        let data = incoming(type: 4) { w in
            w.write(UInt32(0)); w.write(Int32(0)); w.write(0.0); w.write(UInt32(900))
            w.write(utf8: "~"); w.write(utf8: "CQ K1ABC FN42"); w.write(false)
        }
        guard case .reply(_, _, _, 900, _, "CQ K1ABC FN42", false, 0)? = WSJTXIncoming.decode(data) else {
            return XCTFail("reply not decoded")
        }
    }

    func test_haltTx_isDecoded() {
        let data = incoming(type: 8) { $0.write(true) }
        XCTAssertEqual(WSJTXIncoming.decode(data), .haltTx(autoTxOnly: true))
    }

    func test_truncatedDatagram_isIgnored() {
        let data = incoming(type: 4) { $0.write(UInt32(1)) }
        XCTAssertNil(WSJTXIncoming.decode(data))
    }

    func test_wrongMagic_isIgnored() {
        var bytes = [UInt8](incoming(type: 8) { $0.write(false) })
        bytes[0] = 0
        XCTAssertNil(WSJTXIncoming.decode(Data(bytes)))
    }

    func test_nullByteArray_readsAsEmpty() {
        var w = QDataStreamWriter()
        w.write(UInt32.max)
        var r = QDataStreamReader(w.data)
        XCTAssertEqual(r.readUTF8(), "")
    }

    func test_byteArrayLongerThanTheDatagram_isRejected() {
        var w = QDataStreamWriter()
        w.write(UInt32(50))
        w.write(utf8: "x")
        var r = QDataStreamReader(w.data)
        XCTAssertNil(r.readUTF8())
    }
}
