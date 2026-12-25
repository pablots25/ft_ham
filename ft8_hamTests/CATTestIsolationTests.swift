//
//  CATTestIsolationTests.swift
//  ft8_hamTests
//
//  The unit tests used to send real PTT and frequency commands to any rigctld
//  on the Mac's port 4532, which would key a connected radio.
//

import XCTest
@testable import ft8_ham

@MainActor
final class CATTestIsolationTests: XCTestCase {

    func test_sharedController_isTheStubDuringTests() {
        XCTAssertTrue(PremiumFeatures.catController is CATControlStub,
                      "Tests must never get the controller that talks to a radio")
    }

    func test_viewModel_usesTheStubDuringTests() {
        let viewModel = FT8ViewModel(audioManager: MockAudioManager(), engine: MockMessageDecoder())
        XCTAssertTrue(viewModel.catController is CATControlStub)
    }

    func test_onlyProductionReachesTheRadio() {
        for environment in [AppEnvironment.unitTest, .uiTest, .preview] {
            XCTAssertTrue(PremiumFeatures.makeCATController(for: environment) is CATControlStub,
                          "\(environment) must not reach a radio")
        }
    }

    #if canImport(FTHamPremium)
    /// Creating the controller opens no connection, so this is safe with a radio attached.
    func test_production_keepsTheRealController() {
        XCTAssertFalse(PremiumFeatures.makeCATController(for: .production) is CATControlStub)
    }
    #endif
}
