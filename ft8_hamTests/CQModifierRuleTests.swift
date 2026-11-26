//
//  CQModifierRuleTests.swift
//  ft8_hamTests
//

import XCTest
@testable import ft8_ham

/// Regression: Crashlytics "Failed to generate audio for: CQ 5B <call>/P <grid>".
/// The custom CQ modifier accepted any 1 to 4 letters, digits or slashes, but
/// FT8/FT4 can only carry 1 to 4 letters A to Z or exactly 3 digits. The
/// encoder rejected the whole CQ, so the operator could not call CQ at all.
/// Correcting the value did not help either, because the message cache only
/// saw the "OTHER" selection and never regenerated the CQ.
final class CQModifierRuleTests: XCTestCase {

    private let callsign = "EA4ABC"
    private let locator = "IN80"

    override func setUp() {
        super.setUp()
        UserDefaults.standard.set("NONE", forKey: "cqModifier")
        UserDefaults.standard.removeObject(forKey: "cqModifierOther")
    }

    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: "cqModifier")
        UserDefaults.standard.removeObject(forKey: "cqModifierOther")
        super.tearDown()
    }

    private func composedCQ(selection: String, custom: String = "", callsign: String? = nil) -> String {
        UserDefaults.standard.set(selection, forKey: "cqModifier")
        UserDefaults.standard.set(custom, forKey: "cqModifierOther")
        return FT8MessageComposer().generateMessages(
            callsign: callsign ?? self.callsign, locator: locator,
            dxCallsign: "", dxLocator: "",
            snrToSend: 0
        )[0]
    }

    /// What receivers decode when `message` is transmitted, or nil when the
    /// encoder refuses it.
    private func decodedOnTheAir(_ message: String) -> [String]? {
        let engine = ft8_Engine()
        guard let audio = engine.generateFT8(message, frequency: 1400, isFT4: false, toFile: nil) else {
            return nil
        }
        return engine.decodeAudioBuffer(audio, sampleRate: 12_000, isFT4: false)
            .compactMap { $0["text"] as? String }
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// True when `message` goes on the air and receivers read it unchanged.
    private func encodes(_ message: String) -> Bool {
        decodedOnTheAir(message)?.contains(message) ?? false
    }

    // MARK: - The protocol rule

    func test_encodable_acceptsOneToFourLetters() {
        for value in ["A", "DX", "ANT", "POTA", "TEST", "dx", " eu "] {
            XCTAssertEqual(CQModifierRule.encodable(value), value.uppercased().trimmingCharacters(in: .whitespaces), value)
        }
    }

    func test_encodable_acceptsExactlyThreeDigits() {
        for value in ["000", "290", "999"] {
            XCTAssertEqual(CQModifierRule.encodable(value), value, value)
        }
    }

    func test_encodable_rejectsWhatTheProtocolCannotCarry() {
        for value in ["", "5B", "DX1", "A1", "1", "12", "1234", "ABCDE", "A/B", "D-X", "Ñ", "ÉU"] {
            XCTAssertNil(CQModifierRule.encodable(value), "'\(value)' should not be encodable")
        }
    }

    /// The rule matches the air: everything it accepts is decoded unchanged,
    /// everything it rejects either fails to encode ("5B", "DX1", "12",
    /// "1234") or goes out as a different message. "A/B" and "ABCDE" are
    /// taken for the caller's own (compound) callsign, so the real call is lost.
    func test_rule_matchesWhatReceiversDecode() {
        for value in ["DX", "POTA", "TEST", "290", "000"] {
            XCTAssertTrue(encodes("CQ \(value) \(callsign) \(locator)"), "'\(value)' should survive the air")
        }
        for value in ["5B", "DX1", "12", "1234"] {
            XCTAssertNil(decodedOnTheAir("CQ \(value) \(callsign) \(locator)"), "'\(value)' should be refused by the encoder")
        }
        for value in ["ABCDE", "A/B"] {
            let message = "CQ \(value) \(callsign) \(locator)"
            let decoded = decodedOnTheAir(message) ?? []
            XCTAssertFalse(decoded.contains(message), "'\(value)' should not survive the air, decoded \(decoded)")
            XCTAssertFalse(decoded.contains { $0.contains(callsign) }, "'\(value)' replaces the caller's call, decoded \(decoded)")
        }
    }

    // MARK: - Typing a custom modifier

    func test_sanitizedInput_keepsOnlyAsciiLettersAndDigits() {
        XCTAssertEqual(CQModifierRule.sanitizedInput("a/b"), "AB")
        XCTAssertEqual(CQModifierRule.sanitizedInput("d-x"), "DX")
        XCTAssertEqual(CQModifierRule.sanitizedInput("ñu"), "U")
        XCTAssertEqual(CQModifierRule.sanitizedInput("potas"), "POTA")
        XCTAssertEqual(CQModifierRule.sanitizedInput("5b"), "5B")
    }

    func test_needsFormatHint_onlyForNonEmptyInvalidValues() {
        XCTAssertFalse(CQModifierRule.needsFormatHint(""))
        XCTAssertFalse(CQModifierRule.needsFormatHint("WWA"))
        XCTAssertFalse(CQModifierRule.needsFormatHint("290"))
        XCTAssertTrue(CQModifierRule.needsFormatHint("5B"))
        XCTAssertTrue(CQModifierRule.needsFormatHint("12"))
    }

    // MARK: - Resolving the stored selection

    func test_resolve_presetsAreAllValid() {
        for modifier in CQModifier.allCases where modifier != .none && modifier != .other {
            XCTAssertEqual(
                CQModifierRule.resolve(selection: modifier.rawValue, custom: ""),
                .valid(modifier.rawValue),
                modifier.rawValue
            )
        }
    }

    func test_resolve_noneAndEmptyOther() {
        XCTAssertEqual(CQModifierRule.resolve(selection: "NONE", custom: "DX"), .none)
        XCTAssertEqual(CQModifierRule.resolve(selection: "OTHER", custom: "  "), .none)
    }

    func test_resolve_otherUsesTheCustomValue() {
        XCTAssertEqual(CQModifierRule.resolve(selection: "OTHER", custom: "wwa"), .valid("WWA"))
        XCTAssertEqual(CQModifierRule.resolve(selection: "OTHER", custom: "5B"), .invalid("5B"))
        XCTAssertNil(CQModifierRule.Resolution.invalid("5B").outbound)
    }

    // MARK: - Composer

    /// The CQ from the Crashlytics report is now sent plain and encodes.
    func test_invalidCustomModifier_sendsPlainCQThatEncodes() {
        let cq = composedCQ(selection: "OTHER", custom: "5B", callsign: "EA4ABC/P")
        XCTAssertEqual(cq, "CQ EA4ABC/P IN80")
        XCTAssertTrue(encodes(cq), "'\(cq)' should encode")
    }

    func test_invalidCustomModifiers_neverReachTheMessage() {
        for custom in ["DX1", "12", "1234", "A/B"] {
            let cq = composedCQ(selection: "OTHER", custom: custom)
            XCTAssertEqual(cq, "CQ \(callsign) \(locator)", custom)
            XCTAssertTrue(encodes(cq), "'\(cq)' should encode")
        }
    }

    func test_validCustomModifiers_areSentAndEncode() {
        for custom in ["WWA", "290"] {
            let cq = composedCQ(selection: "OTHER", custom: custom)
            XCTAssertEqual(cq, "CQ \(custom) \(callsign) \(locator)")
            XCTAssertTrue(encodes(cq), "'\(cq)' should encode")
        }
    }

    // MARK: - Message refresh

    /// Editing the custom text while "OTHER" stays selected must change the
    /// cache key, or the old CQ keeps going out.
    func test_cacheKey_changesWithTheCustomValue() {
        let keys = ["5B", "DX", "WWA", ""].map {
            CQModifierRule.resolve(selection: "OTHER", custom: $0).cacheKey
        }
        XCTAssertEqual(Set(keys).count, keys.count, "keys: \(keys)")
    }

    func test_messageParams_differWhenOnlyTheCustomValueChanges() {
        func params(custom: String) -> MessageParams {
            MessageParams(
                callsign: callsign, locator: locator,
                dxCallsign: "", dxLocator: "",
                snrToSend: 0,
                cqModifier: CQModifierRule.resolve(selection: "OTHER", custom: custom).cacheKey,
                cqIncludeGrid: true
            )
        }
        XCTAssertNotEqual(params(custom: "5B"), params(custom: "DX"))
        XCTAssertEqual(params(custom: "DX"), params(custom: "dx"))
    }

    func test_resolveFromDefaults_readsBothKeys() {
        UserDefaults.standard.set("OTHER", forKey: "cqModifier")
        UserDefaults.standard.set("DX", forKey: "cqModifierOther")
        XCTAssertEqual(CQModifierRule.resolve(), .valid("DX"))
        UserDefaults.standard.set("5B", forKey: "cqModifierOther")
        XCTAssertEqual(CQModifierRule.resolve(), .invalid("5B"))
    }
}
