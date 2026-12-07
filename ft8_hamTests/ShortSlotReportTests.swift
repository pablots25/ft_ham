//
//  ShortSlotReportTests.swift
//  ft8_hamTests
//
//  Every slot with too little audio to decode shows "Partial data loss",
//  and only that: nothing was heard, so the QSO's retry count is untouched.
//

import XCTest
@testable import ft8_ham

@MainActor
final class ShortSlotReportTests: XCTestCase {

    private var viewModel: FT8ViewModel!

    override func setUp() async throws {
        try await super.setUp()
        viewModel = FT8ViewModel(txMessages: [], rxMessages: [])
        viewModel.receivedMessages = []
    }

    override func tearDown() async throws {
        viewModel = nil
        try await super.tearDown()
    }

    func testEveryShortSlotShowsItsTimestampAndTheDataLossRow() async {
        await viewModel.reportShortSlot()
        await viewModel.reportShortSlot()

        let rows = viewModel.receivedMessages
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.filter { $0.msgType == .internalTimestamp }.count, 2)
        XCTAssertEqual(rows.filter { $0.text == "Partial data loss" }.count, 2)
    }

    func testAShortSlotDoesNotCountAsASlotWithoutAnAnswer() async {
        viewModel.qsoManager.retryCounter = 1

        for _ in 0..<5 {
            await viewModel.reportShortSlot()
        }

        XCTAssertEqual(viewModel.qsoManager.retryCounter, 1)
    }
}
