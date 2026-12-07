//
//  WSJTXViewModelMappingTests.swift
//  ft8_hamTests
//

import XCTest
@testable import ft8_ham

/// How FT Ham's decodes become WSJT-X Decode messages, and how a client's
/// Reply finds the decode to answer.
@MainActor
final class WSJTXViewModelMappingTests: XCTestCase {

    private func decode(_ text: String, frequency: Double = 1_500, snr: Double = -10,
                        mode: FT8Message.FT8MessageMode = .ft8) -> FT8Message {
        FT8Message.decode(text: text, mode: mode, snr: snr, frequency: frequency, timeOffset: 0.2)
    }

    func test_decodes_carryTextSNRAndOffset() {
        let decodes = FT8ViewModel.wsjtxDecodes(from: [decode("CQ K1ABC FN42", frequency: 1_234.4, snr: -12.6)], isFT4: false)
        XCTAssertEqual(decodes.count, 1)
        XCTAssertEqual(decodes.first?.message, "CQ K1ABC FN42")
        XCTAssertEqual(decodes.first?.snr, -13)
        XCTAssertEqual(decodes.first?.deltaFrequencyHz, 1_234)
        XCTAssertEqual(decodes.first?.deltaTimeSeconds ?? 0, 0.2, accuracy: 0.0001)
        XCTAssertEqual(decodes.first?.mode, "~")
    }

    func test_ft4Decodes_useThePlusSymbol() {
        let decodes = FT8ViewModel.wsjtxDecodes(from: [decode("CQ K1ABC FN42", mode: .ft4)], isFT4: true)
        XCTAssertEqual(decodes.first?.mode, "+")
    }

    func test_ownTransmissionsAndSlotSeparators_areLeftOut() {
        let separator = FT8Message.timestamped("12:00:00", mode: .ft8, isTx: false)
        let tx = FT8Message.timestamped("CQ EA4IQL IN80", mode: .ft8, isTx: true)
        XCTAssertTrue(FT8ViewModel.wsjtxDecodes(from: [separator, tx], isFT4: false).isEmpty)
    }

    func test_nonFiniteSNR_isLeftOut() {
        XCTAssertTrue(FT8ViewModel.wsjtxDecodes(from: [decode("CQ K1ABC FN42", snr: .nan)], isFT4: false).isEmpty)
    }

    func test_reply_picksTheDecodeWithThatText() {
        let messages = [decode("CQ K1ABC FN42"), decode("CQ W1XYZ FN31")]
        let match = FT8ViewModel.messageToReply(text: "CQ W1XYZ FN31", deltaFrequency: 1_500, in: messages)
        XCTAssertEqual(match?.text, "CQ W1XYZ FN31")
    }

    /// The same text decoded twice: the one at the client's frequency wins.
    func test_reply_prefersTheClosestFrequency() {
        let messages = [decode("CQ K1ABC FN42", frequency: 600), decode("CQ K1ABC FN42", frequency: 1_810)]
        let match = FT8ViewModel.messageToReply(text: "CQ K1ABC FN42", deltaFrequency: 1_800, in: messages)
        XCTAssertEqual(match?.frequency, 1_810)
    }

    func test_reply_withNoMatchingDecode_isNil() {
        XCTAssertNil(FT8ViewModel.messageToReply(text: "CQ K1ABC FN42", deltaFrequency: 1_500, in: []))
    }
}

extension WSJTXViewModelMappingTests {
    /// A NaN or missing frequency must not trap when converted.
    func test_frequency_unknownOrNotFinite_isZero() {
        XCTAssertEqual(FT8ViewModel.wsjtxHz(nil), 0)
        XCTAssertEqual(FT8ViewModel.wsjtxHz(.nan), 0)
        XCTAssertEqual(FT8ViewModel.wsjtxHz(-5), 0)
        XCTAssertEqual(FT8ViewModel.wsjtxHz(14_074_000.4), 14_074_000)
    }
}
