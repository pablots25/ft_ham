//
//  DecodeTuningTests.swift
//  ft8_hamTests
//
//  A band change keeps the slot in progress, as in WSJT-X, and its decodes
//  go to the band most of its audio came from: the previous band for 0.6
//  of a slot after the change.
//

import XCTest
@testable import ft8_ham

final class DecodeTuningTrackerTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let ft8Slot: TimeInterval = 15
    private let band20 = DecodeTuning(band: .band20m, customDialHz: 14_074_000)
    private let band40 = DecodeTuning(band: .band40m, customDialHz: 14_074_000)
    private let band15 = DecodeTuning(band: .band15m, customDialHz: 14_074_000)

    func testDecodesKeepThePreviousBandFor60PercentOfASlot() {
        var tracker = DecodeTuningTracker(band20)
        tracker.tuningChanged(to: band40, at: t0, slotLength: ft8Slot)

        XCTAssertEqual(tracker.tuning(at: t0), band20)
        XCTAssertEqual(tracker.tuning(at: t0.addingTimeInterval(8.9)), band20)
        XCTAssertEqual(tracker.tuning(at: t0.addingTimeInterval(9)), band40)
        XCTAssertEqual(tracker.tuning(at: t0.addingTimeInterval(60)), band40)
    }

    func testFT4UsesItsShorterSlot() {
        var tracker = DecodeTuningTracker(band20)
        tracker.tuningChanged(to: band40, at: t0, slotLength: 7.5)

        XCTAssertEqual(tracker.tuning(at: t0.addingTimeInterval(4.4)), band20)
        XCTAssertEqual(tracker.tuning(at: t0.addingTimeInterval(4.5)), band40)
    }

    func testChangingBackCancelsThePendingChange() {
        var tracker = DecodeTuningTracker(band20)
        tracker.tuningChanged(to: band40, at: t0, slotLength: ft8Slot)
        tracker.tuningChanged(to: band20, at: t0.addingTimeInterval(2), slotLength: ft8Slot)

        XCTAssertNil(tracker.pending)
        XCTAssertEqual(tracker.tuning(at: t0.addingTimeInterval(30)), band20)
    }

    /// A → B → C in quick succession: decodes stay on A until 0.6 of a slot
    /// after the last change, then go to C.
    func testQuickSuccessiveChangesApplyFromTheLastOne() {
        var tracker = DecodeTuningTracker(band20)
        tracker.tuningChanged(to: band40, at: t0, slotLength: ft8Slot)
        tracker.tuningChanged(to: band15, at: t0.addingTimeInterval(3), slotLength: ft8Slot)

        XCTAssertEqual(tracker.tuning(at: t0.addingTimeInterval(10)), band20)
        XCTAssertEqual(tracker.tuning(at: t0.addingTimeInterval(12)), band15)
    }

    func testAChangeAfterTheLastOneSettledStartsFromTheNewBand() {
        var tracker = DecodeTuningTracker(band20)
        tracker.tuningChanged(to: band40, at: t0, slotLength: ft8Slot)
        let later = t0.addingTimeInterval(20)
        tracker.tuningChanged(to: band15, at: later, slotLength: ft8Slot)

        XCTAssertEqual(tracker.tuning(at: later.addingTimeInterval(1)), band40)
        XCTAssertEqual(tracker.tuning(at: later.addingTimeInterval(9)), band15)
    }

    func testACustomDialChangeIsTrackedLikeABandChange() {
        let custom1 = DecodeTuning(band: .custom, customDialHz: 14_074_000)
        let custom2 = DecodeTuning(band: .custom, customDialHz: 7_074_000)
        var tracker = DecodeTuningTracker(custom1)
        tracker.tuningChanged(to: custom2, at: t0, slotLength: ft8Slot)

        XCTAssertEqual(tracker.tuning(at: t0.addingTimeInterval(1)), custom1)
        XCTAssertEqual(tracker.tuning(at: t0.addingTimeInterval(10)), custom2)
    }
}

@MainActor
final class FT8ViewModelDecodeTuningTests: XCTestCase {

    private var viewModel: FT8ViewModel!
    private var savedBand: Any?
    private var savedMode: Any?

    override func setUp() async throws {
        try await super.setUp()
        savedBand = UserDefaults.standard.object(forKey: "band")
        savedMode = UserDefaults.standard.object(forKey: "isFT4")
        viewModel = FT8ViewModel(txMessages: [], rxMessages: [])
        viewModel.catEnabled = false
        viewModel.isFT4 = false
        viewModel.selectedBand = .band20m
        viewModel.decodeTuningTracker = nil
    }

    override func tearDown() async throws {
        viewModel = nil
        for (key, value) in [("band", savedBand), ("isFT4", savedMode)] {
            if let value { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        try await super.tearDown()
    }

    func testWithoutAChangeDecodesUseTheSelectedBand() {
        XCTAssertEqual(viewModel.tuningForDecodes().band, .band20m)
    }

    func testDecodesRightAfterABandChangeStayOnThePreviousBand() {
        viewModel.selectedBand = .band40m

        XCTAssertEqual(viewModel.selectedBand, .band40m)
        XCTAssertEqual(viewModel.tuningForDecodes().band, .band20m)
        XCTAssertEqual(viewModel.tuningForDecodes(at: AppClock.now().addingTimeInterval(10)).band, .band40m)
    }

    func testSettingTheSameBandRecordsNoChange() {
        viewModel.selectedBand = .band20m
        XCTAssertNil(viewModel.decodeTuningTracker)
    }

    /// PSK Reporter must spot a late decode on the band it was heard on.
    func testDialFrequencyForDecodesFollowsTheAttributedBand() throws {
        viewModel.selectedBand = .band40m
        let tuning = viewModel.tuningForDecodes()
        XCTAssertEqual(
            viewModel.dialFrequencyHz(for: tuning),
            try XCTUnwrap(FT8Message.Band.band20m.frequency(for: .ft8))
        )
    }
}
