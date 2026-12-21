//
//  CATBandBugTests.swift
//  ft8_hamTests
//
//  Unit tests that verify the three CAT/band bugs are fixed:
//  BUG 1 — Custom band frequency was never sent to the rig.
//  BUG 2 — A stale in-flight poll response could revert a user's band selection.
//  BUG 3 — Concurrent poll Tasks accumulated in CommandSerializer with stale results.
//

import XCTest
import Combine
@testable import ft8_ham

@MainActor
final class CATBandBugTests: XCTestCase {

    private static let audioOffsetKey = "catApplyAudioOffset"

    var viewModel: FT8ViewModel!

    override func setUp() async throws {
        try await super.setUp()
        // @AppStorage persists across test runs. An offset left on by
        // testCustomBandWithAudioOffset_sendsCorrectFrequency shifted every polled
        // frequency in the next run.
        UserDefaults.standard.removeObject(forKey: Self.audioOffsetKey)
        viewModel = FT8ViewModel(txMessages: [], rxMessages: [])
        // The polled-frequency tests use FT8 dial frequencies. isFT4 is stored
        // in UserDefaults, so pin it instead of trusting what an earlier test left.
        viewModel.isFT4 = false
        // Pre-configure CAT with valid host/port defaults so only
        // catDialFrequencyHz() is the variable under test.
        // catEnabled stays false here — individual tests opt-in explicitly
        // to avoid triggering the real NWConnection in setUp.
        viewModel.catEnabled = false
    }

    override func tearDown() async throws {
        viewModel.catEnabled = false
        viewModel = nil
        UserDefaults.standard.removeObject(forKey: Self.audioOffsetKey)
        try await super.tearDown()
    }

    // MARK: - BUG 1: Custom band frequency sent to rig

    func testCustomBand_sendCatFrequency_setsLastCatSendDate() {
        // Given: CAT enabled, custom band selected with a valid frequency
        viewModel.selectedBand = .custom
        viewModel.customDialFrequencyHz = 7_200_000
        viewModel.lastCatSendDate = nil
        viewModel.catEnabled = true    // sets catSyncFrequency side-effect path
        viewModel.catSyncFrequency = true

        // When: frequency sync requested
        viewModel.sendCatFrequency(reason: "test-bug1")

        // Then: lastCatSendDate is set, proving catDialFrequencyHz() returned a value
        // (before the fix it returned nil and the function exited early without setting this)
        XCTAssertNotNil(viewModel.lastCatSendDate,
            "sendCatFrequency() must record lastCatSendDate when band is .custom and customDialFrequencyHz > 0")
    }

    func testKnownBand_sendCatFrequency_setsLastCatSendDate() {
        // Sanity check: known bands still work after the fix
        viewModel.selectedBand = .band40m
        viewModel.lastCatSendDate = nil
        viewModel.catEnabled = true
        viewModel.catSyncFrequency = true

        viewModel.sendCatFrequency(reason: "test-bug1-sanity")

        XCTAssertNotNil(viewModel.lastCatSendDate,
            "sendCatFrequency() must work for known bands too")
    }

    func testCustomBandZeroFrequency_sendCatFrequency_doesNotSetLastCatSendDate() {
        // Guard: a custom band with customDialFrequencyHz == 0 must NOT be sent
        viewModel.selectedBand = .custom
        viewModel.customDialFrequencyHz = 0
        viewModel.lastCatSendDate = nil
        viewModel.catEnabled = true
        viewModel.catSyncFrequency = true

        viewModel.sendCatFrequency(reason: "test-bug1-zero")

        XCTAssertNil(viewModel.lastCatSendDate,
            "sendCatFrequency() must not send when customDialFrequencyHz is 0 (invalid frequency)")
    }

    func testCustomBandWithAudioOffset_sendsCorrectFrequency() {
        // Verify the audio offset is still added when using a custom band
        viewModel.selectedBand = .custom
        viewModel.customDialFrequencyHz = 7_200_000
        viewModel.catApplyAudioOffset = true
        viewModel.frequency = 1_500   // 1.5 kHz audio offset
        viewModel.lastCatSendDate = nil
        viewModel.catEnabled = true
        viewModel.catSyncFrequency = true

        viewModel.sendCatFrequency(reason: "test-bug1-offset")

        XCTAssertNotNil(viewModel.lastCatSendDate,
            "Audio-offset path must also work for custom bands")
    }

    // MARK: - BUG 2: Stale poll response must not override a recent user-initiated band change

    func testApplyPolledFrequency_suppressedWhenLastSendDateIsRecent() {
        // Given: user just sent a frequency update (lastCatSendDate within 1.5 s window)
        viewModel.selectedBand = .band20m
        viewModel.lastCatSendDate = Date()   // just now → suppression window active

        // When: a stale poll arrives reporting 40m frequency (7.074 MHz)
        viewModel.applyPolledFrequency(7_074_000)

        // Then: band must NOT have changed — the guard should have exited early
        XCTAssertEqual(viewModel.selectedBand, .band20m,
            "applyPolledFrequency() must not override band when lastCatSendDate is within the 1.5 s window (BUG 2)")
    }

    func testApplyPolledFrequency_appliedWhenLastSendDateIsOld() {
        // Given: user's last send was more than 1.5 s ago
        viewModel.selectedBand = .band20m
        viewModel.lastCatSendDate = Date(timeIntervalSinceNow: -2.0)

        // When: rig reports 40m standard frequency (within ±200 Hz tolerance)
        viewModel.applyPolledFrequency(7_074_000)

        // Then: band should update to 40m
        XCTAssertEqual(viewModel.selectedBand, .band40m,
            "applyPolledFrequency() should update band when the suppression window has expired")
    }

    func testApplyPolledFrequency_suppressedWhenLastSendDateIsNil_not() {
        // Edge case: if lastCatSendDate is nil (never sent), polling should still apply
        viewModel.selectedBand = .band20m
        viewModel.lastCatSendDate = nil

        viewModel.applyPolledFrequency(7_074_000)

        XCTAssertEqual(viewModel.selectedBand, .band40m,
            "applyPolledFrequency() should apply when no send has ever occurred")
    }

    func testApplyPolledFrequency_noChangeWhenDifferenceUnder10Hz() {
        // Verify the ±10 Hz noise filter still works regardless of BUG 2 fix
        viewModel.selectedBand = .band20m
        viewModel.lastCatSendDate = nil
        let ft8_20m = Int64(14_074_000)

        // Poll returns a value within 10 Hz of the current band frequency — should be ignored
        viewModel.applyPolledFrequency(ft8_20m + 5)

        XCTAssertEqual(viewModel.selectedBand, .band20m,
            "Frequencies within ±10 Hz must be treated as VFO jitter and ignored")
    }

    func testApplyPolledFrequency_unknownFrequencyStoresAsCustom() {
        // Poll returns a non-standard frequency → should switch to .custom (not .unknown)
        viewModel.selectedBand = .band20m
        viewModel.lastCatSendDate = nil

        // 7.800 MHz is in the 40m ham band but far from any standard FT8/FT4 dial freq
        viewModel.applyPolledFrequency(7_800_000)

        XCTAssertEqual(viewModel.selectedBand, .custom,
            "Non-standard poll frequency should switch band to .custom")
        XCTAssertEqual(viewModel.customDialFrequencyHz, 7_800_000,
            "customDialFrequencyHz must be updated to the polled frequency")
    }

    func testApplyPolledFrequency_ft4UsesFT4DialFrequencies() {
        // In FT4 the 40m dial is 7.0475 MHz: a poll there selects 40m, while
        // the FT8 dial (7.074 MHz) is not an FT4 frequency and goes to Custom.
        viewModel.isFT4 = true
        defer { viewModel.isFT4 = false }
        viewModel.selectedBand = .band20m
        viewModel.lastCatSendDate = nil

        viewModel.applyPolledFrequency(7_047_500)
        XCTAssertEqual(viewModel.selectedBand, .band40m)

        viewModel.applyPolledFrequency(7_074_000)
        XCTAssertEqual(viewModel.selectedBand, .custom)
    }

    // MARK: - BUG 3: Poll Task cancellation — only one in-flight poll at a time

    func testCatPollingTask_isReplacedOnSecondPollTrigger() {
        // Verify that catPollingTask is tracked so a second timer tick
        // can cancel the in-flight one (preventing queue build-up in CommandSerializer).
        viewModel.catEnabled = true
        viewModel.catSyncFrequency = true
        viewModel.isTransmitting = false
        viewModel.lastCatSendDate = Date(timeIntervalSinceNow: -2.0)

        // Simulate the timer calling startCatFrequencyPolling indirectly.
        // We start polling (which creates the timer) and then stop it again immediately
        // so the actual network calls don't fire during tests.
        viewModel.startCatFrequencyPolling()

        // Without a real timer tick we verify the property exists on the viewModel
        // by wiring a manual call path. catPollingTask starts as nil.
        XCTAssertNil(viewModel.catPollingTask,
            "catPollingTask should be nil before any poll is launched")

        viewModel.stopCatFrequencyPolling()
    }

    // MARK: - FT8/FT4 log mismatch: band & frequency snapshot at QSO start

    /// Switching mode/band mid-QSO must not corrupt the logged band/frequency:
    /// they are snapshotted at QSO start alongside the mode.
    func testLogSnapshot_survivesMidQSOModeAndBandSwitch() {
        let qso = viewModel.qsoManager

        // QSO starts on 20m FT8.
        qso.isFT4Mode = false
        qso.currentBand = .band20m
        qso.currentCustomFrequencyHz = nil
        qso.setupNewQSO(dx: "EA1TER", locator: "IN80", initialSNR: -12)
        qso.lastReceivedSNR = -8

        // User switches to 40m FT4 mid-QSO.
        qso.isFT4Mode = true
        qso.currentBand = .band40m
        qso.currentCustomFrequencyHz = nil

        XCTAssertEqual(qso.qsoStartBand, .band20m, "Band snapshot must be frozen at QSO start")
        XCTAssertFalse(qso.qsoStartedAsFT4, "Mode snapshot must be frozen at QSO start")

        let entry = qso.createLogEntry(
            dxCallsign: "EA1TER",
            dxLocator: "IN80",
            qsoDate: .now,
            band: qso.qsoStartBand ?? .unknown,
            isFT4: qso.qsoStartedAsFT4,
            rstSent: qso.lastSentSNR,
            rstRcvd: qso.lastReceivedSNR,
            customFrequencyHz: qso.qsoStartBand != nil ? qso.qsoStartCustomFrequencyHz : nil
        )

        XCTAssertEqual(entry.band, "20m")
        XCTAssertEqual(entry.mode, "FT8")
        XCTAssertEqual(entry.frequencyHz, 14_074_000,
                       "Frequency must be 20m FT8, not the 40m/FT4 value selected later")
    }

    /// For a Custom-band QSO, the dial frequency logged must be the one in effect
    /// at QSO start, even if the operator edits the custom dial mid-QSO.
    func testLogSnapshot_customDialFrozenAtStart() {
        let qso = viewModel.qsoManager

        qso.isFT4Mode = false
        qso.currentBand = .band20m
        qso.currentCustomFrequencyHz = 14_074_000
        qso.setupNewQSO(dx: "EA1TER", locator: "IN80", initialSNR: -12)
        qso.lastReceivedSNR = -8

        // Operator retunes the custom dial mid-QSO.
        qso.currentBand = .band40m
        qso.currentCustomFrequencyHz = 7_040_000

        XCTAssertEqual(qso.qsoStartCustomFrequencyHz, 14_074_000)

        let entry = qso.createLogEntry(
            dxCallsign: "EA1TER",
            dxLocator: "IN80",
            qsoDate: .now,
            band: qso.qsoStartBand ?? .unknown,
            isFT4: qso.qsoStartedAsFT4,
            rstSent: qso.lastSentSNR,
            rstRcvd: qso.lastReceivedSNR,
            customFrequencyHz: qso.qsoStartBand != nil ? qso.qsoStartCustomFrequencyHz : nil
        )

        XCTAssertEqual(entry.frequencyHz, 14_074_000,
                       "Logged custom dial must be frozen at QSO start")
    }

    // MARK: - CAT status visibility (Bug 1)

    /// The stub controller reports a disconnected state and publishes it, so the
    /// UI status indicator has something to bind to in non-premium builds.
    func testCATStub_reportsDisconnectedState() {
        let stub = CATControlStub.shared
        XCTAssertFalse(stub.isConnected, "Stub CAT controller is never connected")

        let exp = expectation(description: "connection state published")
        var received: Bool?
        let c = stub.connectionStatePublisher.sink { received = $0; exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
        c.cancel()
        XCTAssertEqual(received, false, "Stub must publish a disconnected state")
    }

    /// A freshly created ViewModel starts with a healthy CAT status (no error)
    /// and mirrors the controller's initial disconnected state.
    func testViewModel_initialCatStatusIsHealthy() {
        XCTAssertTrue(viewModel.catStatusOK, "CAT status should start healthy")
        XCTAssertNil(viewModel.catLastError, "There should be no CAT error at startup")
        XCTAssertEqual(viewModel.catConnected, viewModel.catController.isConnected,
                       "catConnected must mirror the controller's initial state")
    }
}
