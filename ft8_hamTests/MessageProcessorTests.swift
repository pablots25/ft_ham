//
//  MessageProcessorTests.swift
//  ft_hamTests
//
//  Created by Pablo Turrion on 13/1/26.
//

import XCTest
@testable import ft8_ham

final class MessageProcessorTests: XCTestCase {
    
    var processor: MessageProcessor!
    var txMessage: FT8Message!
    
    override func setUp() {
        super.setUp()
        processor = MessageProcessor()
        txMessage = FT8Message(text: "CQ EA1ABC IN83", mode: .ft8, isTX: true)
    }
    
    func testTimestampMarkerIsAdded() async {
        let batch: [[String: Any]] = []
        let result = await processor.process(
            batch,
            isFT4: false,
            selectedBand: .band40m,
            isTX: false,
            txMessage: txMessage,
            existingLocators: [],
            decodeSelfTXMessages: false
        )
        
        XCTAssertEqual(result.messages.count, 1)
        XCTAssertEqual(result.messages.first?.msgType, .internalTimestamp)
        XCTAssertTrue(result.messages.first?.text.contains(" - 40m") ?? false)
    }
    
    func testPartialSlotAddsTheDataLossRow() async {
        let result = await processor.process(
            [["text": "Partial slot"]],
            isFT4: false,
            selectedBand: .band40m,
            isTX: false,
            txMessage: txMessage,
            existingLocators: [],
            decodeSelfTXMessages: false
        )

        // [Timestamp, Partial data loss]
        XCTAssertEqual(result.messages.count, 2)
        XCTAssertEqual(result.messages[0].msgType, .internalTimestamp)
        XCTAssertEqual(result.messages[1].text, "Partial data loss")
        XCTAssertFalse(result.messages[1].allowsReply)
    }

    /// A short slot is reported every time, not only when RX starts: the
    /// processor keeps no state between slots.
    func testEveryShortSlotIsReported() async {
        for _ in 0..<3 {
            let result = await processor.process(
                [["text": "Partial slot"]],
                isFT4: false,
                selectedBand: .band20m,
                isTX: false,
                txMessage: txMessage,
                existingLocators: [],
                decodeSelfTXMessages: false
            )
            XCTAssertEqual(result.messages.map(\.text).last, "Partial data loss")
            XCTAssertFalse(result.messages.contains { $0.text == "Partial slot" },
                           "the engine's marker must never show as a decode")
        }
    }

    func testMixedBatchProcessing() async {
        let batch: [[String: Any]] = [
            ["text": "Partial slot"],
            ["text": "CQ DX EA1ABC IN83", "snr": -10.0, "frequency": 1500.0]
        ]

        let result = await processor.process(
            batch,
            isFT4: false,
            selectedBand: .band20m,
            isTX: false,
            txMessage: txMessage,
            existingLocators: [],
            decodeSelfTXMessages: false
        )

        // [Timestamp, Partial data loss, CQ Message]
        XCTAssertEqual(result.messages.count, 3)
        XCTAssertEqual(result.messages[1].text, "Partial data loss")
        XCTAssertEqual(result.messages[2].msgType, .cq)
    }
}
