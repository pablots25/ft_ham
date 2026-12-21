//
//  eQSLUploadTests.swift
//  ft8_hamTests
//
//  eQSL uploads could not succeed: the login went in fields eQSL does not
//  know (eQSLUser / eQSLPwd), the ADIF in a multipart field it only reads
//  from the URL, and success was looked for as "accepted" while eQSL
//  answers "Result: x out of y records added". A duplicate stayed pending
//  forever. Checked against https://www.eqsl.cc/qslcard/ImportADIF.txt.
//

import XCTest
#if canImport(FTHamPremium)
import FTHamPremium
#endif

final class eQSLUploadTests: XCTestCase {

    #if canImport(FTHamPremium)

    private let record = "<CALL:5>EA4XX <QSO_DATE:8>20261221 <TIME_ON:6>120000 <MODE:3>FT8 <BAND:3>20m <EOR>"

    /// The reply page wraps its lines in HTML, as eQSL's does.
    private func page(_ lines: String...) -> String {
        """
        <HTML><HEAD><TITLE>eQSL.cc ADIF Import</TITLE></HEAD><BODY>
        <!-- Reply form eQSL.cc ADIF Real-time Interface -->
        \(lines.joined(separator: "<BR>\n"))
        </BODY></HTML>
        """
    }

    // MARK: - Request

    func testLoginGoesInTheADIFHeaderWithByteLengths() {
        let file = eQSLUploadRequest.adifFile(records: record, callsign: "EA4IQL", password: "pässword")
        XCTAssertTrue(file.contains("<EQSL_USER:6>EA4IQL "), file)
        XCTAssertTrue(file.contains("<EQSL_PSWD:9>pässword "), file)
        XCTAssertFalse(file.hasPrefix("<"), "An ADIF header must not start with a tag")
        let header = try? XCTUnwrap(file.range(of: "<EOH>"))
        let recordStart = try? XCTUnwrap(file.range(of: "<CALL:"))
        if let header, let recordStart {
            XCTAssertLessThan(header.lowerBound, recordStart.lowerBound)
        }
        XCTAssertTrue(file.hasSuffix(record))
    }

    func testBodyUsesTheDocumentedFilenameField() {
        let body = eQSLUploadRequest.body(adifFile: "ADIF", boundary: "B")
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(text.contains("name=\"Filename\"; filename="), text)
        XCTAssertTrue(text.hasPrefix("--B\r\n"))
        XCTAssertTrue(text.hasSuffix("\r\n--B--\r\n"))
        XCTAssertFalse(text.contains("eQSLUser"))
        XCTAssertFalse(text.contains("eQSLPwd"))
        XCTAssertFalse(text.contains("name=\"ADIFData\""))
    }

    // MARK: - Reply

    func testAllRecordsAddedIsSuccess() {
        let reply = eQSLReply.parse(page(
            "Result: 1 out of 1 records added",
            "Information: From: EA4IQL To: EA4XX Date: 20261221 Time: 1200 Band: 20M Mode: FT8 RST: -10"))
        XCTAssertEqual(reply, .added)
        XCTAssertTrue(reply.isSuccess)
    }

    func testDuplicateIsDone() {
        let reply = eQSLReply.parse(page(
            "Warning: Y=2026 M=12 D=21 Bad record: Duplicate",
            "Result: 0 out of 1 records added"))
        XCTAssertEqual(reply, .duplicate)
        XCTAssertTrue(reply.isSuccess)
    }

    func testWrongLogin() {
        XCTAssertEqual(eQSLReply.parse(page("Error: No match on eQSL_User/eQSL_Pswd")), .wrongLogin)
        XCTAssertEqual(eQSLReply.parse(page("Error: No match on eQSL_User/eQSL_Pswd for date 20261221 12:00")), .wrongLogin)
        XCTAssertEqual(eQSLReply.parse(page("Error: Multiple accounts match eQSL_User/eQSL_Pswd for date 20261221 12:00")), .wrongLogin)
        XCTAssertEqual(eQSLReply.parse(page("Error: Missing eQSL_User")), .wrongLogin)
        XCTAssertFalse(eQSLReply.wrongLogin.isSuccess)
    }

    func testServiceDown() {
        XCTAssertEqual(eQSLReply.parse(page("Error: The system is down until 1300 UTC")), .serviceDown)
    }

    func testRejectedRecordKeepsEQSLMessage() {
        let reply = eQSLReply.parse(page(
            "Error: Y=2026 M=12 D=21 Bad record: Invalid Band",
            "Result: 0 out of 1 records added"))
        guard case .rejected(let message) = reply else { return XCTFail("\(reply)") }
        XCTAssertTrue(message.contains("Invalid Band"), message)
        XCTAssertFalse(message.contains("<"), message)
    }

    func testErrorInTheMiddleOfALineIsFound() {
        let reply = eQSLReply.parse("<HTML><BODY><P>Upload <B>Error: Bad ADIF</B></BODY></HTML>")
        guard case .rejected(let message) = reply else { return XCTFail("\(reply)") }
        XCTAssertEqual(message, "Error: Bad ADIF")
    }

    /// The old check took any page with "accepted" as success.
    func testUnknownPageIsNotSuccess() {
        XCTAssertEqual(eQSLReply.parse("<HTML><BODY>Cookies accepted</BODY></HTML>"), .unexpected)
        XCTAssertEqual(eQSLReply.parse(""), .unexpected)
    }

    func testResultCountsAreCaseAndSpaceTolerant() {
        XCTAssertEqual(eQSLReply.parse(page("RESULT:  2 out of 2 records added")), .added)
    }

    // MARK: - Telemetry

    func testNewTelemetryCodes() {
        XCTAssertEqual(PremiumTelemetryErrorCode.loginFailed, "login_failed")
        XCTAssertEqual(PremiumTelemetryErrorCode.serviceDown, "service_down")
    }

    #endif
}
