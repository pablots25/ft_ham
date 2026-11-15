//
//  InAppPromptsSuppressionTests.swift
//  ft_ham
//
//  UI tests relaunch the app many times on the same simulator. Once the
//  launch counter crossed the rating threshold, the system "Enjoying FT Ham?"
//  sheet covered the screen and broke AutomationSettingsUITests and
//  PremiumGatingUITests on iOS 18. Prompts are now off under --uitesting only.
//

import XCTest
@testable import ft8_ham

@MainActor
final class InAppPromptsSuppressionTests: XCTestCase {

    func testPromptsAreSuppressedWhileUITesting() {
        XCTAssertTrue(InAppPrompts.arePromptsSuppressed(in: .uiTest))
    }

    func testPromptsStayOnInProduction() {
        XCTAssertFalse(InAppPrompts.arePromptsSuppressed(in: .production))
    }

    func testPromptsAreNotSuppressedByUnitTestsOrPreviews() {
        // Unit tests drive prompt logic directly, so only UI tests opt out.
        XCTAssertFalse(InAppPrompts.arePromptsSuppressed(in: .unitTest))
        XCTAssertFalse(InAppPrompts.arePromptsSuppressed(in: .preview))
    }
}
