//
//  PSKReporterIPFIXEncoderTests.swift
//  ft8_hamTests
//
//  Byte-level checks of the PSK Reporter datagrams against RFC 7011 and
//  https://pskreporter.info/pskdev.html.
//
//  Regression: the receiver template used to go out as a plain template set
//  (set ID 2). The spec sends it as an options template set (set ID 3) with
//  one scope field.
//

#if canImport(FTHamPremium)
import XCTest
@testable import FTHamPremium

final class PSKReporterIPFIXEncoderTests: XCTestCase {

    private let encoder = PSKReporterIPFIXEncoder(decoderSoftware: "Homebrew v5.6")
    private let n1dq = PSKReporterReceiver(callsign: "N1DQ", locator: "FN42hn", antenna: nil)
    private let slot = Date(timeIntervalSince1970: 1_800_000_000)

    private func reception(
        _ call: String = "K1ABC",
        locator: String? = "FN42",
        hz: UInt64 = 14_075_500,
        snr: Int? = -12,
        mode: PSKReporterMode = .ft8
    ) -> PSKReporterReception {
        PSKReporterReception(
            senderCallsign: call, senderLocator: locator, frequencyHz: hz,
            mode: mode, snr: snr, receivedAt: slot, band: "20m"
        )
    }

    private func hex(_ data: Data) -> String {
        data.map { String(format: "%02X", $0) }.joined(separator: " ")
    }

    // MARK: - Spec examples

    /// The spec's second receiver layout plus rigInformation (30351.13).
    func test_receiverTemplate_matchesSpecOptionsTemplateBytes() {
        let expected = "00 03 00 34 99 92 00 05 00 01 80 02 FF FF 00 00 76 8F 80 04 FF FF 00 00 76 8F "
            + "80 08 FF FF 00 00 76 8F 80 09 FF FF 00 00 76 8F 80 0D FF FF 00 00 76 8F 00 00"
        XCTAssertEqual(hex(PSKReporterIPFIXEncoder.receiverTemplateSet()), expected)
    }

    func test_receiverRecord_matchesSpecExample() throws {
        // The spec's N1DQ / FN42hn / "Homebrew v5.6" record. With an empty
        // antenna and rig the two extra length bytes land in what was padding.
        let expected = "99 92 00 20 04 4E 31 44 51 06 46 4E 34 32 68 6E 0D 48 6F 6D 65 62 72 65 77 20 76 35 2E 36 00 00"
        XCTAssertEqual(hex(try encoder.receiverDataSet(n1dq)), expected)
    }

    func test_receiverRecord_withAntenna() throws {
        let receiver = PSKReporterReceiver(callsign: "N1DQ", locator: "FN42", antenna: "Dipole")
        let set = try encoder.receiverDataSet(receiver)
        XCTAssertEqual(set.count % 4, 0)
        XCTAssertTrue(hex(set).contains("06 44 69 70 6F 6C 65"), "antennaInformation is a length-prefixed string")
    }

    func test_receiverRecord_withRig_comesAfterTheAntenna() throws {
        let both = PSKReporterReceiver(callsign: "N1DQ", locator: "FN42", antenna: "Dipole", rig: "IC-705")
        XCTAssertTrue(hex(try encoder.receiverDataSet(both)).contains("06 44 69 70 6F 6C 65 06 49 43 2D 37 30 35"))
        let rigOnly = PSKReporterReceiver(callsign: "N1DQ", locator: "FN42", antenna: nil, rig: "IC-705")
        let set = try encoder.receiverDataSet(rigOnly)
        XCTAssertEqual(set.count % 4, 0)
        XCTAssertTrue(hex(set).contains("35 2E 36 00 06 49 43 2D 37 30 35"), "decoder software, empty antenna, rig")
    }

    // MARK: - Sender templates

    func test_senderTemplates_areOneTemplateSetWithBothTemplates() {
        let set = PSKReporterIPFIXEncoder.senderTemplateSet()
        XCTAssertEqual(set.uint16(at: 0), 2, "Sender templates are a template set")
        XCTAssertEqual(Int(set.uint16(at: 2)), set.count)
        // 0x9993: 7 fields (6 enterprise x 8 bytes + flowStartSeconds 4) + 4 header.
        XCTAssertEqual(set.uint16(at: 4), 0x9993)
        XCTAssertEqual(set.uint16(at: 6), 7)
        // 0x9994 follows at 4 + 56.
        XCTAssertEqual(set.uint16(at: 60), 0x9994)
        XCTAssertEqual(set.uint16(at: 62), 6)
        XCTAssertEqual(set.count, 4 + 56 + 48)
    }

    func test_senderTemplateWithSNR_fieldOrderAndLengths() {
        let record = PSKReporterIPFIXEncoder.senderTemplateRecord(id: 0x9993, includeSNR: true)
        let expected = "99 93 00 07 "
            + "80 01 FF FF 00 00 76 8F "   // senderCallsign, variable
            + "80 05 00 05 00 00 76 8F "   // frequency, 5 bytes
            + "80 06 00 01 00 00 76 8F "   // sNR, 1 byte
            + "80 0A FF FF 00 00 76 8F "   // mode, variable
            + "80 03 FF FF 00 00 76 8F "   // senderLocator, variable
            + "80 0B 00 01 00 00 76 8F "   // informationSource, 1 byte
            + "00 96 00 04"                // flowStartSeconds (IANA 150), 4 bytes
        XCTAssertEqual(hex(record), expected)
    }

    func test_senderTemplateWithoutSNR_hasNoSNRField() {
        let record = PSKReporterIPFIXEncoder.senderTemplateRecord(id: 0x9994, includeSNR: false)
        XCTAssertFalse(hex(record).contains("80 06 00 01"))
        XCTAssertEqual(record.uint16(at: 2), 6)
    }

    // MARK: - Sender records

    func test_senderRecord_bytes_bigEndian() throws {
        let record = try PSKReporterIPFIXEncoder.senderRecord(reception(), informationSource: 1)
        let expected = "05 4B 31 41 42 43 "   // K1ABC
            + "00 00 D6 C6 6C "             // 14 075 500 Hz in 5 bytes
            + "F4 "                         // -12 dB
            + "03 46 54 38 "                // FT8
            + "04 46 4E 34 32 "             // FN42
            + "01 "                         // automatic
            + "6B 49 D2 00"                 // reception time, not send time
        XCTAssertEqual(hex(record), expected)
    }

    func test_senderRecord_missingLocator_isEmptyString() throws {
        let record = try PSKReporterIPFIXEncoder.senderRecord(reception(locator: nil), informationSource: 1)
        XCTAssertTrue(hex(record).contains("03 46 54 38 00 01"), "mode, then an empty locator, then informationSource")
    }

    func test_senderRecord_rejectsBadValues() {
        XCTAssertThrowsError(try PSKReporterIPFIXEncoder.senderRecord(reception(""), informationSource: 1)) {
            XCTAssertEqual($0 as? PSKReporterEncodingError, .emptyField(field: "senderCallsign"))
        }
        XCTAssertThrowsError(try PSKReporterIPFIXEncoder.senderRecord(reception(hz: 0), informationSource: 1))
        XCTAssertThrowsError(try PSKReporterIPFIXEncoder.senderRecord(reception(hz: 1 << 41), informationSource: 1))
        XCTAssertThrowsError(try PSKReporterIPFIXEncoder.senderRecord(
            reception(String(repeating: "A", count: 255)), informationSource: 1)) {
            XCTAssertEqual($0 as? PSKReporterEncodingError, .stringTooLong(field: "senderCallsign"))
        }
    }

    func test_emptyReceiverCallsign_throws() {
        let receiver = PSKReporterReceiver(callsign: "", locator: "FN42", antenna: nil)
        XCTAssertThrowsError(try encoder.receiverDataSet(receiver))
    }

    // MARK: - Whole datagram

    func test_datagram_header_andSetLengthsAddUp() throws {
        let datagram = try encoder.encode(
            receiver: n1dq,
            receptions: [reception(), reception("DL1ABC", locator: nil, snr: nil), reception("W1AW", mode: .ft4)],
            includeTemplates: true,
            sequenceNumber: 41,
            observationDomainID: 0xCAFEBABE,
            exportTime: 1_800_000_100
        )
        let data = datagram.data
        XCTAssertEqual(data.uint16(at: 0), 10, "IPFIX version 10")
        XCTAssertEqual(Int(data.uint16(at: 2)), data.count, "Message length")
        XCTAssertEqual(data.uint32(at: 4), 1_800_000_100, "Export time")
        XCTAssertEqual(data.uint32(at: 8), 41, "Sequence number")
        XCTAssertEqual(data.uint32(at: 12), 0xCAFEBABE, "Observation domain")
        XCTAssertEqual(datagram.encodedCount, 3)
        XCTAssertEqual(datagram.dataRecordCount, 4, "Receiver record plus three senders")

        let sets = data.ipfixSets()
        XCTAssertEqual(sets.map(\.id), [3, 2, 0x9992, 0x9993, 0x9994])
        XCTAssertEqual(16 + sets.map(\.length).reduce(0, +), data.count)
        XCTAssertTrue(sets.allSatisfy { $0.length % 4 == 0 })
    }

    func test_datagram_withoutTemplates_hasOnlyDataSets() throws {
        let datagram = try encoder.encode(
            receiver: n1dq, receptions: [reception()], includeTemplates: false,
            sequenceNumber: 0, observationDomainID: 1, exportTime: 0
        )
        XCTAssertEqual(datagram.data.ipfixSets().map(\.id), [0x9992, 0x9993])
    }

    func test_datagram_fillsUpAndReportsWhatDidNotFit() throws {
        let many = (0..<200).map { reception(String(format: "K%dABC", $0 % 10) + String($0)) }
        let datagram = try encoder.encode(
            receiver: n1dq, receptions: many, includeTemplates: true,
            sequenceNumber: 0, observationDomainID: 1, exportTime: 0
        )
        XCTAssertLessThan(datagram.encodedCount, many.count)
        XCTAssertGreaterThan(datagram.encodedCount, 20)
        XCTAssertLessThanOrEqual(datagram.data.count, PSKReporterIPFIXEncoder.defaultMaxDatagramSize)
        XCTAssertEqual(Int(datagram.data.uint16(at: 2)), datagram.data.count)
    }

    func test_softwareIdentification_isFTHamWithVersion() throws {
        XCTAssertEqual(PSKReporterReporter.decoderSoftware(bundle: .main).prefix(8), "FT Ham v")
        let ftHam = PSKReporterIPFIXEncoder(decoderSoftware: "FT Ham v1.3.3")
        let set = try ftHam.receiverDataSet(n1dq)
        XCTAssertTrue(hex(set).contains("0D 46 54 20 48 61 6D 20 76 31 2E 33 2E 33"))
    }
}

// MARK: - IPFIX reading helpers

struct IPFIXSet: Equatable {
    let id: UInt16
    let length: Int
    let content: Data
}

extension Data {
    func uint16(at offset: Int) -> UInt16 {
        let i = startIndex + offset
        return UInt16(self[i]) << 8 | UInt16(self[i + 1])
    }

    func uint32(at offset: Int) -> UInt32 {
        UInt32(uint16(at: offset)) << 16 | UInt32(uint16(at: offset + 2))
    }

    /// Walks the sets after the 16-byte message header.
    func ipfixSets() -> [IPFIXSet] {
        var sets: [IPFIXSet] = []
        var offset = 16
        while offset + 4 <= count {
            let id = uint16(at: offset)
            let length = Int(uint16(at: offset + 2))
            guard length >= 4, offset + length <= count else { break }
            let start = startIndex + offset + 4
            sets.append(IPFIXSet(id: id, length: length, content: self[start..<(startIndex + offset + length)]))
            offset += length
        }
        return sets
    }
}
#endif
