//
//  PSKReporterSettingsTitleTests.swift
//  ft8_hamTests
//
//  The PSK Reporter settings screen used to be called "Reporting", which did
//  not say what gets reported or where.
//

import XCTest
@testable import ft8_ham

@MainActor
final class PSKReporterSettingsTitleTests: XCTestCase {

    func test_settingsScreen_isNamedAfterPSKReporter() {
        XCTAssertEqual(ReportingSettingsView.localizedTitle, "PSK Reporter")
        XCTAssertNotEqual(ReportingSettingsView.localizedTitle, "Reporting")
    }

    func test_title_staysPSKReporterInEveryLanguage() throws {
        let languages = ["de", "es", "fr", "it"]
        let appBundle = Bundle(for: FT8ViewModel.self)
        for language in languages {
            let path = try XCTUnwrap(
                appBundle.path(forResource: language, ofType: "lproj"),
                "no \(language).lproj in the app bundle"
            )
            let bundle = try XCTUnwrap(Bundle(path: path))
            XCTAssertEqual(
                bundle.localizedString(forKey: "PSK Reporter", value: nil, table: nil),
                "PSK Reporter",
                "the service name is not translated (\(language))"
            )
        }
    }
}
