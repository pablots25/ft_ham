//
//  PSKReporterIntegrationTests.swift
//  ft8_hamTests
//
//  End to end without a network: decoder messages → validator → reporting
//  engine → IPFIX encoder → mock UDP transport. Checks that the callsign,
//  grid, RF frequency, mode, SNR and reception time reach the datagram.
//

#if canImport(FTHamPremium)
import XCTest
@testable import ft8_ham
@testable import FTHamPremium

final class PSKReporterIntegrationTests: XCTestCase {

    private let slot = Date(timeIntervalSince1970: 1_800_000_000)

    private func decoded(_ text: String, offset: Double, snr: Double, realtime: Bool = true) -> FT8Message {
        FT8Message(
            text: text, mode: .ft8, isRealtime: realtime, timestamp: slot,
            measuredSNR: snr, frequency: offset, band: .band40m
        )
    }

    /// Concatenates raw bytes and ASCII strings.
    private func bytes(_ parts: Any...) -> Data {
        parts.reduce(into: Data()) { data, part in
            if let raw = part as? [Int] { data.append(contentsOf: raw.map { UInt8($0) }) }
            if let raw = part as? [UInt8] { data.append(contentsOf: raw) }
            if let text = part as? String { data.append(contentsOf: Array(text.utf8)) }
        }
    }

    /// The same mapping `PremiumFeatures` does between the two type sets.
    private func premium(_ r: ft8_ham.PSKReporterReception) -> FTHamPremium.PSKReporterReception {
        FTHamPremium.PSKReporterReception(
            senderCallsign: r.senderCallsign, senderLocator: r.senderLocator, frequencyHz: r.frequencyHz,
            mode: FTHamPremium.PSKReporterMode(rawValue: r.mode.rawValue)!, snr: r.snr,
            receivedAt: r.receivedAt, band: r.band
        )
    }

    func test_decodedSlot_reachesTheDatagram() async throws {
        let messages = [
            decoded("CQ K1ABC FN42", offset: 1_200, snr: -8),
            decoded("EA4IQL DL1ABC JO62", offset: 800, snr: .nan),
            decoded("CQ EA4IQL IN80", offset: 1_500, snr: 0),          // our own call
            decoded("TNX 73 GL", offset: 900, snr: -2),                  // free text
            decoded("CQ JA1XYZ PM95", offset: 600, snr: -1, realtime: false), // recording
        ]
        let dial = PSKReporterFrequency.dialHz(band: .band40m, mode: .ft8, customDialHz: 0)
        let receptions = PSKReporterReceptionValidator.receptions(from: messages, dialFrequencyHz: dial, ownCallsign: "EA4IQL")
        XCTAssertEqual(receptions.map(\.senderCallsign), ["K1ABC", "DL1ABC"])

        let appReceiver = try XCTUnwrap(PSKReporterReceptionValidator.receiver(callsign: "ea4iql", locator: "IN80dj", antenna: "", rig: "IC-705"))
        let receiver = FTHamPremium.PSKReporterReceiver(callsign: appReceiver.callsign, locator: appReceiver.locator, antenna: appReceiver.antenna, rig: appReceiver.rig)

        let transport = MockPSKReporterTransport()
        var timing = PSKReporterEngine.Timing()
        timing.flushInterval = 0
        let engine = PSKReporterEngine(
            transport: transport,
            testTransport: MockPSKReporterTransport(),
            encoder: PSKReporterIPFIXEncoder(decoderSoftware: "FT Ham v1.3.3"),
            dedupStore: InMemoryDedupStore(),
            timing: timing,
            now: { [slot] in slot + 300 }
        )
        await engine.submit(receptions.map(premium), receiver: receiver)
        await engine.timerFired()

        let sentDatagrams = await transport.datagrams
        let datagram = try XCTUnwrap(sentDatagrams.first)
        let sets = datagram.ipfixSets()
        XCTAssertEqual(sets.map(\.id), [3, 2, 0x9992, 0x9993, 0x9994])

        let receiverSet = try XCTUnwrap(sets.first { $0.id == 0x9992 }).content
        XCTAssertEqual(receiverSet.prefix(14), bytes([6], "EA4IQL", [6], "IN80dj"))
        let details = bytes([13], "FT Ham v1.3.3", [0], [6], "IC-705")
        XCTAssertEqual(receiverSet.dropFirst(14).prefix(details.count), details, "Software, empty antenna, rig")

        // K1ABC carried an SNR and a grid: 7 074 000 + 1 200 Hz.
        let withSNR = try XCTUnwrap(sets.first { $0.id == 0x9993 }).content
        let k1abc = bytes([5], "K1ABC", [0x00, 0x00, 0x6B, 0xF5, 0x80, 0xF8, 3], "FT8", [4], "FN42", [0x01])
        XCTAssertEqual(withSNR.prefix(k1abc.count), k1abc)
        XCTAssertEqual(withSNR.uint32(at: k1abc.count), UInt32(slot.timeIntervalSince1970))

        // DL1ABC had no SNR: the template without sNR. "EA4IQL DL1ABC JO62"
        // is DL1ABC sending its own grid, so JO62 is the sender locator.
        let withoutSNR = try XCTUnwrap(sets.first { $0.id == 0x9994 }).content
        let dl1abc = bytes([6], "DL1ABC", [0x00, 0x00, 0x6B, 0xF3, 0xF0, 3], "FT8", [4], "JO62", [0x01])
        XCTAssertEqual(withoutSNR.prefix(dl1abc.count), dl1abc)
    }

    func test_storedAntennaSetting_feedsTheReceiver() {
        let defaults = UserDefaults.standard
        let keys = ["pskReporterFT8", "pskReporterFT4", "pskReporterAntenna"]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { defaults.set(value, forKey: key) } }

        defaults.set(false, forKey: "pskReporterFT4")
        defaults.set("Vertical", forKey: "pskReporterAntenna")
        XCTAssertEqual(defaults.bool(forKey: "pskReporterFT4"), false)
        XCTAssertEqual(PSKReporterReceptionValidator.receiver(
            callsign: "EA4IQL", locator: "IN80", antenna: defaults.string(forKey: "pskReporterAntenna") ?? ""
        )?.antenna, "Vertical")
    }
}
#endif
