//
//  LoTWCertificateImportTests.swift
//  ft8_hamTests
//
//  A user could not import a TQSL .p12: every failure said "Check the
//  password", the picked file was read without security-scoped access,
//  a certificate saved without a password could not be imported at all,
//  and a stray space from autofill made the right password fail.
//
//  The fixtures are throwaway self-signed EC certificates (CN=TEST0LOTW)
//  made with OpenSSL only for these tests. Password: Secret123.
//

import XCTest
import Security
#if canImport(FTHamPremium)
import FTHamPremium
#endif

final class LoTWCertificateImportTests: XCTestCase {

    #if canImport(FTHamPremium)

    private enum Fixture {
        /// OpenSSL 3+ default: AES-256-CBC, PBKDF2, SHA-256 MAC (what TQSL 2.7+ saves).
        static let modern = """
        MIIEBAIBAzCCA7IGCSqGSIb3DQEHAaCCA6MEggOfMIIDmzCCAkoGCSqGSIb3DQEHBqCCAjswggI3AgEAMIICMAYJKoZIhvcN
        AQcBMF8GCSqGSIb3DQEFDTBSMDEGCSqGSIb3DQEFDDAkBBAWtWNxKWINAbq4JdqPTCaeAgIIADAMBggqhkiG9w0CCQUAMB0G
        CWCGSAFlAwQBKgQQEnzrFWS0jwEujLca6Weio4CCAcBOPY1IzV6CziL5dNq6VW8dwcBa16zvpglmXGQTF6VQpJzvabaIwrWI
        PuBCoiKwqIi4bAUFwwiwEif65VwV/0StDCyMCD9u3huDOEn3TD59U3CtJf3mBZboD/qLjEy1XBP7nFR9LTxL9K+xSpulJ6K9
        D+MRiA2h2MbPYKHE7q0mgWbpLXhMigy/NdBNGkyiyPg09mEXt23cK4u5tUgpSmrib5kf1Jd98ORwHRaTcGiBbsX/vEfqftbm
        jV5OU3G8z4xa+SKV3Cp3h9NlZvOF1dksrxfEF6SeNfI47sO2pDXh5sYYFTlBaodwwTeleGNjtbzk+/I9EyH6B351i0AxtAmr
        HOqasqXD44FzqR3eoc5Sdumqp48gLqAMzyN6LZjXTLA9VAf0tiBh6QvDH3ona9hUgFHs4qz2mYLEopZ7DJRQXSd0zTouvmkq
        Js0dpfPFWNd30abMMv8VJoRpWinkOtiDezYPSSXqDpm/6gmZhxIc1nPHTV1C5YjdPgGDLL7V7SdhWM+5KgBc9VAtfld02UwK
        WCtuAyg+a238hO1YFMvLBGb/wOj0NMfI5FfllRX3z+U+yf3d47cEyViNtxLupuN4MIIBSQYJKoZIhvcNAQcBoIIBOgSCATYw
        ggEyMIIBLgYLKoZIhvcNAQwKAQKggfcwgfQwXwYJKoZIhvcNAQUNMFIwMQYJKoZIhvcNAQUMMCQEEBcQ0Hto7A2OkkDtlh74
        B6cCAggAMAwGCCqGSIb3DQIJBQAwHQYJYIZIAWUDBAEqBBBDnC4SX7TxLnHsR1iF9bd7BIGQjfm/f06ot9Ntz2UNAg5lkmVZ
        99GfsG4w2Q4zW9iQdCjss1/dk4Rgz+iKN4tQMdgdV1DoDVM2hmwR15bQmy8M1sXvgTYqidj3WTXtc/y0W7hRjtW8S1bW/Pql
        c1lgL8vedaUxkRi8Zp4+77TSFncMeFWQ8qe8b9qrj28ps7C3OOymZqKYiwtNivzJPC0WejaOMSUwIwYJKoZIhvcNAQkVMRYE
        FCW+ibjmh+90n98GsUiJJ9fGGhR5MEkwMTANBglghkgBZQMEAgEFAAQgAWpGx6iqNOafOWT7r+Dvk+OAi66bqkvWl3TGxGNC
        OdoEEK3he9APeFRSFl3CRZkd9kYCAggA
        """
        /// RSA-2048 like a TQSL callsign certificate, saved the way TQSL 2.7+
        /// does (OpenSSL 3 defaults: AES-256-CBC, PBKDF2, SHA-256 MAC) with a
        /// friendly name.
        static let rsaTQSL = """
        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
        """
        /// Legacy 3DES with SHA-1 MAC (older TQSL).
        static let legacy = """
        MIIDagIBAzCCAygGCSqGSIb3DQEHAaCCAxkEggMVMIIDETCCAgcGCSqGSIb3DQEHBqCCAfgwggH0AgEAMIIB7QYJKoZIhvcN
        AQcBMBwGCiqGSIb3DQEMAQYwDgQI+wJD8vC6WBACAggAgIIBwK2WAD4gFKpGbsFkv+4FFOfOhE+9qCJWeiyUFAlKHEYjdbaB
        mMkgkuWb9rbao0z9BVyVo2JJ7SYvE9OZtCV+/kckD/W5y6Ys6E67VIPusKv+/jT0S4QfLqbcH5DOohl+Uw3Idmf7MzfUwRrN
        m17j0rkDBxZ9GFcPcXnl+jvHYAA7Dgxb0HLlnI6R+rrOIvaSBzIsd5T1fU+uiEIxOzg70TeRIMwKPz605pqUxEk91ToffFq7
        9xsdwBZaiOIIiBSXMwbomJDgDvUx8A0g9E2vkbGoA0zveha9kJV8AYIBllZ9Xq9tJqbcTVsqyYHBcKMbeamW3DfuRyd1mqN2
        hadRCWrLnvvA0NLvUg//18BKh+xMsmYei/mRB1Xa93SJm568n7QlLsIRhZuetAXQtP6lmUrEtU+U3BdjvsDVEPxKn724wi/9
        vWi6JS/zxyB2BA9dMgJu06tNcLzfz8EqkH41h/vSe7PsAD7nDJLWJTIZcAn6ow9VGZpkfAuKo87mKF4on8tvOJw7P06x832g
        2nJMxXcP5KFY+ReUR11ZvKz0gBJpgFYE55N6fSl3RAQvBc6Hr9sLyhimhGbKEr9ahX4VczMwggECBgkqhkiG9w0BBwGggfQE
        gfEwge4wgesGCyqGSIb3DQEMCgECoIG0MIGxMBwGCiqGSIb3DQEMAQMwDgQI/RLJRyiAHQYCAggABIGQ6vZuEytcJg9ot477
        Gig1Gzqr6/4HujfJ0RVHZErWM0zFCxaIqe49kO79Y1o6DcyCU/GNjwej8Fw1BNkKNUNt84b5Qi9ZYcfHHu16F+6zy/BESOyU
        oowP+TA3z1hJZTnfvUaeqOMiExTQI9PY7nHSff9wFoIIlIwI9j5mgGmdzeHIV5GEAwWBU2MqeNU1r/WUMSUwIwYJKoZIhvcN
        AQkVMRYEFCW+ibjmh+90n98GsUiJJ9fGGhR5MDkwITAJBgUrDgMCGgUABBTDvjeyg8O/ocEt0IpL+yRXk5TyJgQQ+DU/HlGs
        91SzzqbmM0mfngICCAA=
        """
        /// Saved with an empty password.
        static let noPassword = """
        MIIEBAIBAzCCA7IGCSqGSIb3DQEHAaCCA6MEggOfMIIDmzCCAkoGCSqGSIb3DQEHBqCCAjswggI3AgEAMIICMAYJKoZIhvcN
        AQcBMF8GCSqGSIb3DQEFDTBSMDEGCSqGSIb3DQEFDDAkBBDJyTRI9u9LwSKpcLGyOdKlAgIIADAMBggqhkiG9w0CCQUAMB0G
        CWCGSAFlAwQBKgQQfhnVenL20mpbTsOSB2b78ICCAcABDCQ/DEQ8ItMIhJ1yUcd1uRG8qKkK+MWVnWrSkFWtOGHOGOqiJzqE
        svYj8z8Gvp7cM4hRyq2qejUmylvHAkxFrY6l37MxOextXNBVZJD7dzeqpHII52lp8MXntamqLbN1OALAhMchLm/ukQFUlkVa
        +SDBzjOs4iSD+kDWD0MywAZBDiMhLVFku5AnWxpFzH8g6A3bVdRq/WaLv4ZEsT2ZW/DlfIGCBMPpE+hOP46/QJb1fQDh60FZ
        Y4pvHfGwDI/dgXF3opOg6Hh5qIJEWXe4XRUNaaf+UEENxooel6NujIO4GaKGOzyWJWaUsP9XgLM91MWMLTA4N8rLrL6UiLYr
        P2MWePf/HkEVhELTqnLDVNKxDoMI/nXbmGykFevxbD8YuNPGlY5xAd3rut4cv5DBdnuBRvKTClmOAJaYjiQSTaUYYwL9McI9
        NyLPYGeAAOiUOPxGeQIZfjSzKKsVViK4r3XecsupxLdMfi09QuyYrxK1PVMIbPsRON5z2cgSkIbwgKDuFidtR3dquXbiHT9j
        BKOxDnhzbLuAehrhhJN0yq7oOLfqkG+Mv44JdeTZsOi4lQEteUWclJhhT/uQk6u4MIIBSQYJKoZIhvcNAQcBoIIBOgSCATYw
        ggEyMIIBLgYLKoZIhvcNAQwKAQKggfcwgfQwXwYJKoZIhvcNAQUNMFIwMQYJKoZIhvcNAQUMMCQEEMg2YP+rwGvHcAPEDdZJ
        5UoCAggAMAwGCCqGSIb3DQIJBQAwHQYJYIZIAWUDBAEqBBDVUjXGPCVaLgWbmjpsSEkOBIGQ44S4FJi4lgf/2hadDX/5tac+
        pPIQmj94EWBS5/1wC/f7uIufS1qnDbF/9OWKp2zESuTNT8mUTiKEC69jVqaGtHvLcloZ4xRVYQO2+VUT8ObFGWst+SzczEEZ
        yrbqyt4dT5Zp5Nj6QGNGv7hZzfNubSNQh2KIhvrCBb6o+s0/NO+trzRPH39BBI4GnESO5YKxMSUwIwYJKoZIhvcNAQkVMRYE
        FCW+ibjmh+90n98GsUiJJ9fGGhR5MEkwMTANBglghkgBZQMEAgEFAAQg3SFAlCW630PYlmL5t1Hzat39IhcbB8xpP8VLhhqQ
        HIEEEIqFsB+rxACl9QoaOG1Zl+gCAggA
        """
        /// Certificate only, no private key.
        static let noKey = """
        MIIClwIBAzCCAkUGCSqGSIb3DQEHAaCCAjYEggIyMIICLjCCAioGCSqGSIb3DQEHBqCCAhswggIXAgEAMIICEAYJKoZIhvcN
        AQcBMF8GCSqGSIb3DQEFDTBSMDEGCSqGSIb3DQEFDDAkBBDjMwXSHv34b4fe59U9wQsDAgIIADAMBggqhkiG9w0CCQUAMB0G
        CWCGSAFlAwQBKgQQcGMorYjO9KSbWtCPhA8tcoCCAaCZA455qEZbDymeaI1f/p9xE4qT9jEctRRzKPjXaeDwRcixo5ARYT6C
        Z55NbgnbxCDBxVMnN+mmGFG4LLATgzU0QUcRnqhCw79eRVcgOAqq0APkDQudfZkbjCIcBVQ107ZULfE9/u8yYK21/35WAKGU
        a/0uSbCEb0h5elgIstJG6IqDS9TnfAznpryY3x6h7c2L7H3gfN5jXUjvbsNwptQNphg1G9jgQENngSJ/MAUwq8aIbrR703Fv
        jn7ZBJXXEkeOHFzBo7YWO2eYZWuMXvFicZQH98MefWmFRbSsKUFA9FibRzRSAIbQF+ExasgblPXUO8ja5iCbWk19qZlndp+f
        r21g6URZw95eaudLEbxCvE/jn7CTNLk4+SVrAN9T1WEoLHjwDwuNt7cca0CYbP4x1fJDlc4BpluvnnJcqHr/XwPcXH7uMJ5V
        fKt+PaHlVwr7J698PwgcnXJ8jzSSrRArQcau61eV6lmHNnR0HHXMChrICxl4RPUnCjJUuuWZsa15UNSOK02ofMSnQxez7WJE
        /+PWRIObI+D2CQKbnWE8aDBJMDEwDQYJYIZIAWUDBAIBBQAEIDPsA2ZoI0Bk013d83MBRAE7LqbTw6JMLKwCuYlsDNj5BBDh
        FpnZkjFON7dR1Bz0qv8AAgIIAA==
        """

        static func data(_ base64: String) throws -> Data {
            try XCTUnwrap(Data(base64Encoded: base64, options: .ignoreUnknownCharacters))
        }
    }

    private let password = "Secret123"

    // MARK: - Password candidates

    func testCandidatesTryTypedThenTrimmedThenEmpty() {
        XCTAssertEqual(LoTWCertificateImport.passwordCandidates(for: " Secret123\n"),
                       [" Secret123\n", "Secret123", ""])
    }

    func testCandidatesHaveNoDuplicates() {
        XCTAssertEqual(LoTWCertificateImport.passwordCandidates(for: "Secret123"), ["Secret123", ""])
        XCTAssertEqual(LoTWCertificateImport.passwordCandidates(for: ""), [""])
        XCTAssertEqual(LoTWCertificateImport.passwordCandidates(for: "   "), ["   ", ""])
    }

    // MARK: - Opening the file

    func testModernFileOpensWithItsPassword() throws {
        let checked = try LoTWCertificateImport.check(Fixture.data(Fixture.modern), typedPassword: password)
        XCTAssertEqual(checked.password, password)
    }

    /// The kind of file DS1VDP imported: an RSA key that LoTW signing
    /// (RSA PKCS#1 v1.5 SHA-256) can use.
    func testTQSLStyleRSAFileOpensAndCanSign() throws {
        let data = try Fixture.data(Fixture.rsaTQSL)
        let checked = try LoTWCertificateImport.check(data, typedPassword: password)
        XCTAssertEqual(checked.password, password)

        // The stored password must reopen the file and give a signing key.
        var items: CFArray?
        let status = SecPKCS12Import(data as CFData, [kSecImportExportPassphrase: checked.password] as CFDictionary, &items)
        XCTAssertEqual(status, errSecSuccess)
        let entry = try XCTUnwrap((items as? [[CFString: Any]])?.first)
        let identity = try XCTUnwrap(entry[kSecImportItemIdentity])
        var key: SecKey?
        XCTAssertEqual(SecIdentityCopyPrivateKey(identity as! SecIdentity, &key), errSecSuccess)
        let privateKey = try XCTUnwrap(key)
        XCTAssertTrue(SecKeyIsAlgorithmSupported(privateKey, .sign, .rsaSignatureMessagePKCS1v15SHA256))
    }

    func testTQSLStyleRSAFileWithWrongPasswordSaysWrongPassword() throws {
        XCTAssertThrowsError(try LoTWCertificateImport.check(Fixture.data(Fixture.rsaTQSL), typedPassword: "Secret124")) { error in
            guard case LoTWError.wrongPassword = error else { return XCTFail("\(error)") }
        }
    }

    func testLegacyFileOpensWithItsPassword() throws {
        let checked = try LoTWCertificateImport.check(Fixture.data(Fixture.legacy), typedPassword: password)
        XCTAssertEqual(checked.password, password)
    }

    /// Autofill or pasting can add spaces or a line break. The trimmed
    /// password is the one stored, so signing works later.
    func testSurroundingWhitespaceIsForgiven() throws {
        let checked = try LoTWCertificateImport.check(Fixture.data(Fixture.modern), typedPassword: " Secret123 \n")
        XCTAssertEqual(checked.password, password)
    }

    /// TQSL lets users save a certificate without a password.
    func testFileWithoutPasswordOpensWithBlankField() throws {
        let checked = try LoTWCertificateImport.check(Fixture.data(Fixture.noPassword), typedPassword: "")
        XCTAssertEqual(checked.password, "")
    }

    /// Users often type their LoTW account password for such a file.
    func testFileWithoutPasswordOpensWhateverWasTyped() throws {
        let checked = try LoTWCertificateImport.check(Fixture.data(Fixture.noPassword), typedPassword: "MyLoTWPassword")
        XCTAssertEqual(checked.password, "")
    }

    func testWrongPasswordSaysSo() throws {
        XCTAssertThrowsError(try LoTWCertificateImport.check(Fixture.data(Fixture.modern), typedPassword: "secret123")) { error in
            guard case LoTWError.wrongPassword = error else { return XCTFail("\(error)") }
        }
    }

    func testInnerSpacesAreNotRemoved() throws {
        XCTAssertThrowsError(try LoTWCertificateImport.check(Fixture.data(Fixture.modern), typedPassword: "Secret 123")) { error in
            guard case LoTWError.wrongPassword = error else { return XCTFail("\(error)") }
        }
    }

    func testFileThatIsNotACertificateIsNotCalledAPasswordProblem() {
        let notP12 = Data("<ADIF_VER:5>3.1.4 <EOH>".utf8)
        XCTAssertThrowsError(try LoTWCertificateImport.check(notP12, typedPassword: password)) { error in
            guard case LoTWError.unreadableCertificate = error else { return XCTFail("\(error)") }
        }
    }

    func testEmptyFileIsUnreadable() {
        XCTAssertThrowsError(try LoTWCertificateImport.check(Data(), typedPassword: password)) { error in
            guard case LoTWError.unreadableCertificate = error else { return XCTFail("\(error)") }
        }
    }

    func testCertificateWithoutPrivateKeyIsRejected() throws {
        XCTAssertThrowsError(try LoTWCertificateImport.check(Fixture.data(Fixture.noKey), typedPassword: password)) { error in
            guard case LoTWError.noPrivateKey = error else { return XCTFail("\(error)") }
        }
    }

    func testStatusMapping() {
        guard case .wrongPassword = LoTWCertificateImport.error(for: errSecAuthFailed) else { return XCTFail() }
        guard case .unreadableCertificate(errSecDecode) = LoTWCertificateImport.error(for: errSecDecode) else { return XCTFail() }
    }

    // MARK: - Reading the picked file

    func testReadFileReturnsContents() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lotw-test-\(UUID().uuidString).p12")
        let data = try Fixture.data(Fixture.modern)
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try LoTWCertificateImport.readFile(at: url), data)
    }

    func testMissingFileIsFileUnreadable() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).p12")
        XCTAssertThrowsError(try LoTWCertificateImport.readFile(at: url)) { error in
            guard case LoTWError.fileUnreadable = error else { return XCTFail("\(error)") }
        }
    }

    // MARK: - Messages and analytics

    func testEachFailureHasItsOwnMessage() {
        let errors: [LoTWError] = [.wrongPassword, .unreadableCertificate(errSecDecode), .noPrivateKey, .fileUnreadable]
        let messages = errors.compactMap(\.errorDescription)
        XCTAssertEqual(messages.count, errors.count)
        XCTAssertEqual(Set(messages).count, messages.count)
        for message in messages {
            XCTAssertFalse(message.contains("—"), message)
            XCTAssertFalse(message.contains(";"), message)
        }
        XCTAssertTrue(messages[1].contains(String(errSecDecode)), messages[1])
        // Only a real password failure talks about the password.
        XCTAssertFalse(messages[1].localizedCaseInsensitiveContains("password"), messages[1])
    }

    func testFailuresHaveTheirOwnTelemetryCodes() {
        XCTAssertEqual(PremiumTelemetryErrorCode.code(for: LoTWError.wrongPassword), "wrong_password")
        XCTAssertEqual(PremiumTelemetryErrorCode.code(for: LoTWError.unreadableCertificate(errSecDecode)), "unreadable_certificate")
        XCTAssertEqual(PremiumTelemetryErrorCode.code(for: LoTWError.noPrivateKey), "no_private_key")
        XCTAssertEqual(PremiumTelemetryErrorCode.code(for: LoTWError.fileUnreadable), "file_unreadable")
        XCTAssertEqual(PremiumTelemetryErrorCode.code(for: LoTWError.invalidCertificate(-1)), "invalid_certificate")
    }

    #endif
}
