//
//  PSKReporterReceptionValidatorTests.swift
//  ft8_hamTests
//
//  Which decodes are reported to PSK Reporter, and with which RF frequency.
//
//  Regression: the old code converted a NaN SNR or audio offset with
//  `Int(...)` / `UInt64(...)`, which traps, and reported the bare audio
//  offset as the RF frequency on the Custom band (dial frequency 0).
//

import XCTest
@testable import ft8_ham

final class PSKReporterReceptionValidatorTests: XCTestCase {

    private let slot = Date(timeIntervalSince1970: 1_800_000_000)
    private let dial20m = 14_074_000.0

    private func message(
        _ text: String,
        mode: FT8Message.FT8MessageMode = .ft8,
        realtime: Bool = true,
        snr: Double = -12,
        offset: Double = 1_500,
        isTX: Bool = false
    ) -> FT8Message {
        FT8Message(
            text: text,
            mode: mode,
            isRealtime: realtime,
            timestamp: slot,
            measuredSNR: snr,
            frequency: offset,
            isTX: isTX,
            band: .band20m
        )
    }

    private func validate(_ message: FT8Message, dial: Double? = 14_074_000) -> Result<PSKReporterReception, PSKReporterRejectReason> {
        PSKReporterReceptionValidator.reception(from: message, dialFrequencyHz: dial, ownCallsign: "EA4IQL")
    }

    // MARK: - Valid receptions

    func test_validFT8CQ_isReportedWithGridAndRFFrequency() throws {
        let reception = try validate(message("CQ K1ABC FN42")).get()
        XCTAssertEqual(reception.senderCallsign, "K1ABC")
        XCTAssertEqual(reception.senderLocator, "FN42")
        XCTAssertEqual(reception.frequencyHz, 14_075_500)
        XCTAssertEqual(reception.mode, .ft8)
        XCTAssertEqual(reception.snr, -12)
        XCTAssertEqual(reception.receivedAt, slot, "flowStartSeconds must be the reception time")
        XCTAssertEqual(reception.band, "20m")
    }

    func test_validFT4Report_isReportedAsFT4WithoutGrid() throws {
        let reception = try validate(message("EA4IQL DL1ABC -07", mode: .ft4), dial: 14_080_000).get()
        XCTAssertEqual(reception.senderCallsign, "DL1ABC")
        XCTAssertNil(reception.senderLocator, "A report message carries no grid of the sender")
        XCTAssertEqual(reception.mode, .ft4)
        XCTAssertEqual(reception.frequencyHz, 14_081_500)
    }

    func test_compoundCallsign_isAccepted() throws {
        let reception = try validate(message("CQ EA8/DL1ABC")).get()
        XCTAssertEqual(reception.senderCallsign, "EA8/DL1ABC")
    }

    func test_rr73_isNotTakenAsAGrid() throws {
        let reception = try validate(message("EA4IQL K1ABC RR73")).get()
        XCTAssertNil(reception.senderLocator)
    }

    // MARK: - Missing values

    func test_nanSNR_isReportedWithoutSNR_andDoesNotCrash() throws {
        let reception = try validate(message("CQ K1ABC FN42", snr: .nan)).get()
        XCTAssertNil(reception.snr)
    }

    func test_extremeSNR_isClampedToOneByte() throws {
        XCTAssertEqual(try validate(message("CQ K1ABC FN42", snr: 500)).get().snr, 127)
        XCTAssertEqual(try validate(message("CQ K1ABC FN42", snr: -500)).get().snr, -128)
    }

    func test_missingLocator_isReportedWithoutLocator() throws {
        XCTAssertNil(try validate(message("CQ K1ABC")).get().senderLocator)
    }

    // MARK: - Rejections

    func test_transmittedMessage_isRejected() {
        XCTAssertEqual(validate(message("CQ EA4IQL IN80", isTX: true)), .failure(.transmitted))
    }

    func test_offlineRecording_isRejected() {
        XCTAssertEqual(validate(message("CQ K1ABC FN42", realtime: false)), .failure(.notLive))
    }

    func test_freeText_isRejected() {
        XCTAssertEqual(validate(message("TNX BOB 73 GL")), .failure(.notAStationMessage))
    }

    func test_hashedSender_isRejected() {
        XCTAssertEqual(validate(message("EA4IQL <PJ4/K1ABC> -10")), .failure(.hashedSender))
    }

    func test_unresolvedHashSender_isRejected() {
        if case .success = validate(message("EA4IQL <...> -10")) {
            XCTFail("An unresolved hash must not be reported")
        }
    }

    func test_ownCallsign_isRejected() {
        XCTAssertEqual(validate(message("CQ EA4IQL IN80")), .failure(.ownCallsign))
    }

    func test_nanAudioOffset_isRejected_andDoesNotCrash() {
        XCTAssertEqual(validate(message("CQ K1ABC FN42", offset: .nan)), .failure(.invalidFrequency))
    }

    func test_negativeOrHugeAudioOffset_isRejected() {
        XCTAssertEqual(validate(message("CQ K1ABC FN42", offset: -20)), .failure(.invalidFrequency))
        XCTAssertEqual(validate(message("CQ K1ABC FN42", offset: 9_000)), .failure(.invalidFrequency))
    }

    func test_unknownDialFrequency_isRejected() {
        XCTAssertEqual(validate(message("CQ K1ABC FN42"), dial: nil), .failure(.invalidFrequency))
        XCTAssertEqual(validate(message("CQ K1ABC FN42"), dial: 0), .failure(.invalidFrequency))
    }

    // MARK: - Batch

    func test_slotBatch_keepsEachStationOnce_preferringTheCopyWithGrid() {
        let messages = [
            message("EA4IQL K1ABC -05", snr: -5),
            message("CQ K1ABC FN42", snr: -15),
            message("CQ DL1ABC JO62", snr: -3),
            message("TNX 73"),
        ]
        let receptions = PSKReporterReceptionValidator.receptions(
            from: messages, dialFrequencyHz: dial20m, ownCallsign: "EA4IQL"
        )
        XCTAssertEqual(receptions.map(\.senderCallsign), ["K1ABC", "DL1ABC"])
        XCTAssertEqual(receptions.first?.senderLocator, "FN42")
    }

    // MARK: - Frequency

    func test_rfFrequency_isDialPlusOffset_onSeveralBands() {
        XCTAssertEqual(PSKReporterFrequency.rfHz(dialHz: 7_074_000, audioOffsetHz: 1_234.4), 7_075_234)
        XCTAssertEqual(PSKReporterFrequency.rfHz(dialHz: 14_074_000, audioOffsetHz: 2_500.6), 14_076_501)
        XCTAssertEqual(PSKReporterFrequency.rfHz(dialHz: 50_313_000, audioOffsetHz: 0), 50_313_000)
        XCTAssertEqual(PSKReporterFrequency.rfHz(dialHz: 1_296_174_000, audioOffsetHz: 1_000), 1_296_175_000)
    }

    func test_dialFrequency_usesBandPlan_orCustomDial() {
        XCTAssertEqual(PSKReporterFrequency.dialHz(band: .band40m, mode: .ft8, customDialHz: 0), 7_074_000)
        XCTAssertEqual(PSKReporterFrequency.dialHz(band: .band40m, mode: .ft4, customDialHz: 0), 7_047_500)
        XCTAssertEqual(PSKReporterFrequency.dialHz(band: .custom, mode: .ft8, customDialHz: 10_131_000), 10_131_000)
        XCTAssertNil(PSKReporterFrequency.dialHz(band: .custom, mode: .ft8, customDialHz: 0))
        XCTAssertNil(PSKReporterFrequency.dialHz(band: .unknown, mode: .ft8, customDialHz: 14_074_000))
    }

    func test_customBand_reportsRFNotJustTheAudioOffset() throws {
        let dial = PSKReporterFrequency.dialHz(band: .custom, mode: .ft8, customDialHz: 10_131_000)
        let reception = try validate(message("CQ K1ABC FN42", offset: 1_000), dial: dial).get()
        XCTAssertEqual(reception.frequencyHz, 10_132_000)
        XCTAssertEqual(reception.band, "30m")
    }

    func test_bandName_outsideBandPlan_fallsBackToSegment() {
        XCTAssertEqual(PSKReporterFrequency.bandName(forHz: 14_075_000), "20m")
        XCTAssertEqual(PSKReporterFrequency.bandName(forHz: 26_000_000), "260x100kHz")
    }

    // MARK: - Receiver

    func test_receiver_comesFromGlobalSettings_andNormalizesGrid() {
        let receiver = PSKReporterReceptionValidator.receiver(callsign: " ea4iql ", locator: "in80DJ", antenna: "  Dipole ")
        XCTAssertEqual(receiver, PSKReporterReceiver(callsign: "EA4IQL", locator: "IN80dj", antenna: "Dipole"))
    }

    func test_receiver_withoutCallsignOrValidGrid_isNil() {
        XCTAssertNil(PSKReporterReceptionValidator.receiver(callsign: "", locator: "IN80", antenna: ""))
        XCTAssertNil(PSKReporterReceptionValidator.receiver(callsign: "EA4IQL", locator: "", antenna: ""))
        XCTAssertNil(PSKReporterReceptionValidator.receiver(callsign: "EA4IQL", locator: "ZZ99", antenna: ""))
        XCTAssertNil(PSKReporterReceptionValidator.receiver(callsign: "EA4IQL", locator: "IN80d", antenna: ""))
        XCTAssertNil(PSKReporterReceptionValidator.receiver(callsign: "EA 4IQL", locator: "IN80", antenna: ""))
    }

    func test_receiver_emptyAntenna_isNil_andLongAntennaIsTrimmed() {
        XCTAssertNil(PSKReporterReceptionValidator.receiver(callsign: "EA4IQL", locator: "IN80", antenna: "  ")?.antenna)
        let long = String(repeating: "A", count: 300)
        XCTAssertEqual(PSKReporterReceptionValidator.receiver(callsign: "EA4IQL", locator: "IN80", antenna: long)?.antenna?.count, 60)
    }

    func test_receiver_rig_isTrimmed_andNilWhenEmpty() {
        func rig(_ text: String) -> String? {
            PSKReporterReceptionValidator.receiver(callsign: "EA4IQL", locator: "IN80", antenna: "", rig: text)?.rig
        }
        XCTAssertEqual(rig("  Icom IC-705 "), "Icom IC-705")
        XCTAssertNil(rig("  "))
        XCTAssertEqual(rig(String(repeating: "A", count: 300))?.count, 60)
    }

    /// The report format holds 254 bytes: a longer text would stop every report.
    func test_stationDetail_neverExceedsTheReportFormat() throws {
        let detail = try XCTUnwrap(PSKReporterReceptionValidator.stationDetail(String(repeating: "\u{1F1EA}\u{1F1F8}", count: 60)))
        XCTAssertLessThanOrEqual(detail.utf8.count, 254)
        XCTAssertFalse(detail.isEmpty)
    }

    func test_rigEdit_analyticsAction() {
        XCTAssertNil(FeatureAction.pskReporterRigEdit(from: "IC-705", to: " IC-705 "))
        XCTAssertNil(FeatureAction.pskReporterRigEdit(from: "", to: " "))
        XCTAssertEqual(FeatureAction.pskReporterRigEdit(from: "", to: "IC-705"), .configured)
        XCTAssertEqual(FeatureAction.pskReporterRigEdit(from: "IC-705", to: "FT-891"), .configured)
        XCTAssertEqual(FeatureAction.pskReporterRigEdit(from: "IC-705", to: ""), .cleared)
    }

    func test_rigFlag_isOffInRelease() {
        XCTAssertEqual(FeatureFlag.pskReporterRig.rawValue, "pskReporterRig")
        #if DEBUG
        XCTAssertTrue(FeatureFlag.pskReporterRig.defaultValue)
        #else
        XCTAssertFalse(FeatureFlag.pskReporterRig.defaultValue)
        #endif
    }
}
