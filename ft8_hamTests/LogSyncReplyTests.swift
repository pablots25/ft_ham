//
//  LogSyncReplyTests.swift
//  ft8_hamTests
//
//  Three small log sync bugs fixed for 1.3.5:
//  - A QRZ duplicate on retry was a failure, so the QSO stayed pending forever.
//  - A wrong or revoked QRZ key looked like "nothing new", and a wrong LoTW
//    login (HTTP 200 with an HTML page) looked like an empty report, so
//    neither told the user.
//  - A QRZ key or LoTW password pasted with a trailing space or line break
//    was stored as typed and refused.
//

import XCTest
#if canImport(FTHamPremium)
import FTHamPremium
#endif

final class LogSyncReplyTests: XCTestCase {

    #if canImport(FTHamPremium)

    // MARK: - QRZ replies

    func testQRZOkWithLogID() {
        XCTAssertEqual(QRZReply.parse("RESULT=OK&LOGID=123456&COUNT=1"), .ok(logID: 123456))
        XCTAssertTrue(QRZReply.parse("RESULT=OK&LOGID=1").isUploaded)
    }

    func testQRZOkWithoutLogID() {
        XCTAssertEqual(QRZReply.parse("RESULT=OK&COUNT=0"), .ok(logID: nil))
    }

    func testQRZDuplicateCountsAsUploaded() {
        let reply = QRZReply.parse("RESULT=FAIL&REASON=Unable+to+add+QSO+to+database%3A+duplicate&EXTENDED=")
        XCTAssertEqual(reply, .duplicate)
        XCTAssertTrue(reply.isUploaded, "A duplicate means QRZ already has the QSO")
    }

    func testQRZAuthResult() {
        let reply = QRZReply.parse("RESULT=AUTH&REASON=invalid+api+key")
        XCTAssertEqual(reply, .authFailed)
        XCTAssertFalse(reply.isUploaded)
    }

    func testQRZKeyReasonIsAuthFailure() {
        XCTAssertEqual(QRZReply.parse("RESULT=FAIL&REASON=invalid api key 1234-ABCD"), .authFailed)
        XCTAssertEqual(QRZReply.parse("RESULT=FAIL&REASON=Access+denied"), .authFailed)
    }

    func testQRZOtherFailureKeepsReason() {
        let reply = QRZReply.parse("RESULT=FAIL&REASON=wrong+station_callsign+for+this+logbook")
        XCTAssertEqual(reply, .rejected(reason: "wrong station_callsign for this logbook"))
        XCTAssertFalse(reply.isUploaded)
    }

    func testQRZEmptyFetchIsNotAnAuthFailure() {
        // FETCH with nothing new confirmed answers RESULT=FAIL with COUNT=0.
        let reply = QRZReply.parse("RESULT=FAIL&COUNT=0")
        XCTAssertEqual(reply, .rejected(reason: nil))
        XCTAssertNotEqual(reply, .authFailed)
    }

    func testQRZResultIsReadCaseInsensitively() {
        XCTAssertEqual(QRZReply.parse("RESULT=ok\n"), .ok(logID: nil))
    }

    // MARK: - LoTW report replies

    func testLoTWReport() {
        let body = """
        ARRL Logbook of the World Status Report
        Generated at 2026-12-22 10:00:00
        <PROGRAMID:4>LoTW
        <APP_LoTW_LASTQSL:19>2026-12-21 08:00:00
        <eoh>
        <APP_LoTW_EOF>
        """
        XCTAssertEqual(LoTWReportReply.parse(body), .report)
    }

    func testLoTWEmptyReportStillCounts() {
        XCTAssertEqual(LoTWReportReply.parse("ARRL Logbook of the World Status Report\n<EOH>\n"), .report)
    }

    func testLoTWWrongLoginPage() {
        let page = "<html><body><p>Username/password incorrect</p></body></html>"
        XCTAssertEqual(LoTWReportReply.parse(page), .wrongLogin)
    }

    func testLoTWOtherHTMLIsUnexpected() {
        let page = "<html><body>LoTW is down for maintenance</body></html>"
        XCTAssertEqual(LoTWReportReply.parse(page), .unexpected)
    }

    // MARK: - Credentials

    func testCredentialTrimsSpacesAndLineBreaks() {
        XCTAssertEqual(LogSyncCredential.cleaned("  ABCD-1234-EFGH-5678 \n"), "ABCD-1234-EFGH-5678")
        XCTAssertEqual(LogSyncCredential.cleaned("secret\t\r\n"), "secret")
    }

    func testCredentialKeepsInnerSpaces() {
        XCTAssertEqual(LogSyncCredential.cleaned(" my pass word "), "my pass word")
    }

    func testCallsignIsCleanedAndUppercased() {
        XCTAssertEqual(LogSyncCredential.cleanedCallsign(" ea4iql\n"), "EA4IQL")
    }

    #endif
}
