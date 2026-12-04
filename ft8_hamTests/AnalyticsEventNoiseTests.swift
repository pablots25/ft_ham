//
//  AnalyticsEventNoiseTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 04/12/26.
//
//  GA4 showed donation_prompt_skipped at 145 events per user,
//  premium_moment_skipped at 53 and configuration_saved at 32: the skips
//  fired on every TX and the setting on every slider step or GPS update.
//  Each now goes out once per key each session.
//

import XCTest
@testable import ft8_ham

final class AnalyticsEventNoiseTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var gate: SessionEventGate!

    override func setUp() {
        super.setUp()
        logger = MockAnalyticsLogger()
        gate = SessionEventGate()
    }

    override func tearDown() {
        logger = nil
        gate = nil
        super.tearDown()
    }

    // MARK: - SessionEventGate

    func test_gate_allowsEachKeyOnce() {
        XCTAssertTrue(gate.allows("a"))
        XCTAssertFalse(gate.allows("a"))
        XCTAssertTrue(gate.allows("b"))
        XCTAssertFalse(gate.allows("b"))
    }

    func test_gate_reset_allowsKeysAgain() {
        XCTAssertTrue(gate.allows("a"))
        gate.reset()
        XCTAssertTrue(gate.allows("a"))
    }

    // MARK: - configuration_saved

    func test_configurationSaved_sendsOncePerSetting() {
        for _ in 0..<20 {
            logger.logConfigurationSaved(.audioFrequency, gate: &gate)
        }
        logger.logConfigurationSaved(.callsign, gate: &gate)
        logger.logConfigurationSaved(.callsign, gate: &gate)
        logger.logConfigurationSaved(.locator, gate: &gate)

        XCTAssertEqual(logger.events(named: "configuration_saved").count, 3)
    }

    func test_configurationSaved_keepsTheEventNameAndSendsNoParameters() {
        logger.logConfigurationSaved(.locator, gate: &gate)

        XCTAssertEqual(logger.lastEvent?.name, "configuration_saved")
        XCTAssertTrue(logger.lastEvent?.parameters.isEmpty ?? false)
    }

    // MARK: - donation_prompt_skipped

    func test_donationSkip_sameTriggerAndReason_sendsOnce() {
        for launches in 1...50 {
            logger.logDonationPromptSkipped(
                triggerSource: "tx_started",
                reason: "prompt_presented_this_session",
                appLaunches: launches,
                gate: &gate
            )
        }

        let events = logger.events(named: "donation_prompt_skipped")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.string(AnalyticsParam.triggerSource), "tx_started")
        XCTAssertEqual(events.first?.string(AnalyticsParam.reason), "prompt_presented_this_session")
        XCTAssertEqual(events.first?.int(AnalyticsParam.appLaunches), 1)
    }

    func test_donationSkip_differentTriggerOrReason_sendsEach() {
        logger.logDonationPromptSkipped(triggerSource: "tx_started", reason: "cooldown", appLaunches: 3, gate: &gate)
        logger.logDonationPromptSkipped(triggerSource: "qso_logged", reason: "cooldown", appLaunches: 3, gate: &gate)
        logger.logDonationPromptSkipped(triggerSource: "tx_started", reason: "share_sheet_active", appLaunches: 3, gate: &gate)

        XCTAssertEqual(logger.events(named: "donation_prompt_skipped").count, 3)
    }

    func test_donationSkip_probabilityRoll_alwaysSends() {
        logger.logDonationPromptSkipped(triggerSource: "qso_logged", reason: "probability_roll", appLaunches: 4, roll: 80, gate: &gate)
        logger.logDonationPromptSkipped(triggerSource: "qso_logged", reason: "probability_roll", appLaunches: 4, roll: 91, gate: &gate)

        let events = logger.events(named: "donation_prompt_skipped")
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events.map { $0.int(AnalyticsParam.roll) }, [80, 91])
    }

    // MARK: - premium_moment_skipped

    func test_premiumSkip_sameMomentAndReason_sendsOnce() throws {
        let moment = try XCTUnwrap(PremiumMoment.allCases.first)
        for _ in 0..<30 {
            logger.logPremiumMomentSkipped(moment, reason: .cooldown, appLaunches: 2, gate: &gate)
        }

        let events = logger.events(named: "premium_moment_skipped")
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events.first?.string(AnalyticsParam.reason), PremiumMomentSkipReason.cooldown.rawValue)
        XCTAssertEqual(events.first?.string(AnalyticsParam.triggerSource), moment.rawValue)
    }

    func test_premiumSkip_probabilityRoll_alwaysSends() throws {
        let moment = try XCTUnwrap(PremiumMoment.allCases.first)
        logger.logPremiumMomentSkipped(moment, reason: .probabilityRoll, appLaunches: 2, roll: 70, gate: &gate)
        logger.logPremiumMomentSkipped(moment, reason: .probabilityRoll, appLaunches: 2, roll: 99, gate: &gate)

        XCTAssertEqual(logger.events(named: "premium_moment_skipped").count, 2)
    }

    func test_premiumAndDonationSkips_doNotShareKeys() throws {
        let moment = try XCTUnwrap(PremiumMoment.allCases.first)
        logger.logPremiumMomentSkipped(moment, reason: .cooldown, appLaunches: 1, gate: &gate)
        logger.logDonationPromptSkipped(triggerSource: moment.rawValue, reason: "cooldown", appLaunches: 1, gate: &gate)

        XCTAssertEqual(logger.events(named: "premium_moment_skipped").count, 1)
        XCTAssertEqual(logger.events(named: "donation_prompt_skipped").count, 1)
    }

    func test_newSession_sendsTheSkipAgain() {
        logger.logDonationPromptSkipped(triggerSource: "tx_started", reason: "cooldown", appLaunches: 1, gate: &gate)
        gate.reset()
        logger.logDonationPromptSkipped(triggerSource: "tx_started", reason: "cooldown", appLaunches: 2, gate: &gate)

        XCTAssertEqual(logger.events(named: "donation_prompt_skipped").count, 2)
    }
}
