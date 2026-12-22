//
//  AnalyticsRadioModeTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 22/12/26.
//
//  GA4 could not tell which mode people use: decodes, RX/TX time,
//  transmissions and QSOs carried no mode. These tests check that each of
//  those events now sends `radio_mode`.
//

import XCTest
@testable import ft8_ham

final class AnalyticsRadioModeTests: XCTestCase {

    private typealias Name = RadioActivityTracker.EventName

    private var logger: MockAnalyticsLogger!
    private var clock: Date!
    private var mode: AnalyticsRadioMode!
    private var tracker: RadioActivityTracker!

    override func setUp() {
        super.setUp()
        logger = MockAnalyticsLogger()
        clock = Date(timeIntervalSince1970: 1_000_000)
        mode = .ft8
        tracker = RadioActivityTracker(
            logger: logger,
            mode: { [unowned self] in self.mode },
            now: { [unowned self] in self.clock }
        )
    }

    override func tearDown() {
        tracker = nil
        logger = nil
        clock = nil
        mode = nil
        super.tearDown()
    }

    private func advance(_ seconds: TimeInterval) {
        clock = clock.addingTimeInterval(seconds)
    }

    // MARK: - Mode value

    func testModeFromIsFT4() {
        XCTAssertEqual(AnalyticsRadioMode(isFT4: false), .ft8)
        XCTAssertEqual(AnalyticsRadioMode(isFT4: true), .ft4)
        XCTAssertEqual(AnalyticsRadioMode.ft8.rawValue, "ft8")
        XCTAssertEqual(AnalyticsRadioMode.ft4.rawValue, "ft4")
    }

    func testCurrentModeReadsTheStoredSetting() throws {
        let suiteName = "AnalyticsRadioModeTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        XCTAssertEqual(AnalyticsRadioMode.current(defaults: defaults), .ft8)
        defaults.set(true, forKey: AnalyticsRadioMode.storageKey)
        XCTAssertEqual(AnalyticsRadioMode.current(defaults: defaults), .ft4)
    }

    // MARK: - Per-mode counter

    func testCounterSendsOneEventPerMode() {
        var counter = PerModeCounter()
        counter.add(3, mode: .ft8)
        counter.add(2, mode: .ft4)
        counter.add(4, mode: .ft8)

        counter.flush(event: "messages_decoded", to: logger)

        let events = logger.events(named: "messages_decoded")
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.map { $0.string(AnalyticsParam.radioMode) }, ["ft8", "ft4"])
        XCTAssertEqual(events.map { $0.int(AnalyticsParam.count) }, [7, 2])
    }

    func testCounterSkipsModesWithNothingCounted() {
        var counter = PerModeCounter()
        counter.add(1, mode: .ft4)
        counter.add(0, mode: .ft8)

        counter.flush(event: "qso_logged", to: logger)

        let events = logger.events(named: "qso_logged")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.string(AnalyticsParam.radioMode), "ft4")
        XCTAssertEqual(events.first?.int(AnalyticsParam.count), 1)
    }

    func testEmptyCounterSendsNothing() {
        var counter = PerModeCounter()
        XCTAssertTrue(counter.isEmpty)

        counter.flush(event: "qso_logged", to: logger)

        XCTAssertTrue(logger.events.isEmpty)
    }

    func testCounterStartsAgainAfterFlush() {
        var counter = PerModeCounter()
        counter.add(5, mode: .ft8)
        counter.flush(event: "qso_logged", to: logger)
        XCTAssertTrue(counter.isEmpty)

        counter.add(1, mode: .ft8)
        counter.flush(event: "qso_logged", to: logger)

        XCTAssertEqual(logger.events(named: "qso_logged").map { $0.int(AnalyticsParam.count) }, [5, 1])
    }

    func testCounterCapsEachMode() {
        var counter = PerModeCounter(limit: 10)
        counter.add(8, mode: .ft8)
        counter.add(8, mode: .ft8)
        counter.add(4, mode: .ft4)

        XCTAssertEqual(counter.counts[.ft8], 10)
        XCTAssertEqual(counter.counts[.ft4], 4)
    }

    // MARK: - RX / TX

    func testRXUsageCarriesMode() {
        mode = .ft4
        tracker.start(.rx)
        advance(60)
        tracker.stop()

        let usage = logger.events(named: Name.radioActivityUsage)
        XCTAssertEqual(usage.count, 1)
        XCTAssertEqual(usage.first?.string(AnalyticsParam.activity), "rx")
        XCTAssertEqual(usage.first?.string(AnalyticsParam.radioMode), "ft4")
    }

    func testTransmissionEventsCarryMode() {
        mode = .ft8
        tracker.start(.tx)
        advance(13)
        tracker.stop(outcome: .completed)

        XCTAssertEqual(logger.events(named: Name.transmissionStarted).first?.string(AnalyticsParam.radioMode), "ft8")
        XCTAssertEqual(logger.events(named: Name.transmissionSuccess).first?.string(AnalyticsParam.radioMode), "ft8")
        XCTAssertEqual(logger.events(named: Name.radioActivityUsage).first?.string(AnalyticsParam.radioMode), "ft8")
    }

    func testFailedTransmissionCarriesModeAndReason() {
        mode = .ft4
        tracker.start(.tx)
        advance(3)
        tracker.interruptTransmission(.userStopped)

        let failed = logger.events(named: Name.transmissionFailed)
        XCTAssertEqual(failed.count, 1)
        XCTAssertEqual(failed.first?.string(AnalyticsParam.reason), "user_stopped")
        XCTAssertEqual(failed.first?.string(AnalyticsParam.radioMode), "ft4")
    }

    /// The mode is read when the activity starts: a later change belongs to
    /// the next activity, not this one.
    func testActivityKeepsTheModeItStartedIn() {
        mode = .ft8
        tracker.start(.rx)
        advance(30)
        mode = .ft4
        tracker.stop()

        XCTAssertEqual(logger.events(named: Name.radioActivityUsage).first?.string(AnalyticsParam.radioMode), "ft8")
    }

    func testEachActivityReadsItsOwnMode() {
        mode = .ft8
        tracker.start(.rx)
        advance(30)
        tracker.stop()

        mode = .ft4
        tracker.start(.rx)
        advance(30)
        tracker.stop()

        let modes = logger.events(named: Name.radioActivityUsage).map { $0.string(AnalyticsParam.radioMode) }
        XCTAssertEqual(modes, ["ft8", "ft4"])
    }
}
