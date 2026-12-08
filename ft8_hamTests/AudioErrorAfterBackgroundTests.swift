// AudioErrorAfterBackgroundTests.swift
// ft8_hamTests
//
// Coming back from the background showed "Couldn't set up audio" every
// time: the session failed while the app was not in front (or on its way
// back) and the error went straight to the toast, although the recovery on
// activation fixed it a moment later. These tests pin the rules that keep
// those expected failures out of the toast.

import XCTest
import UIKit
@testable import ft8_ham

final class AudioErrorAfterBackgroundTests: XCTestCase {

    // MARK: - shouldSurfaceAudioError

    func test_surface_activeApp_onIPhone_showsTheError() {
        XCTAssertTrue(AudioManager.shouldSurfaceAudioError(appState: .active, isMac: false))
    }

    func test_surface_backgroundApp_onIPhone_hidesTheError() {
        XCTAssertFalse(AudioManager.shouldSurfaceAudioError(appState: .background, isMac: false))
    }

    func test_surface_inactiveApp_onIPhone_hidesTheError() {
        // The state while returning from the background.
        XCTAssertFalse(AudioManager.shouldSurfaceAudioError(appState: .inactive, isMac: false))
    }

    func test_surface_onMac_alwaysShowsTheError() {
        // A Mac keeps the radio running while hidden, so a failure there is real.
        XCTAssertTrue(AudioManager.shouldSurfaceAudioError(appState: .background, isMac: true))
        XCTAssertTrue(AudioManager.shouldSurfaceAudioError(appState: .inactive, isMac: true))
    }

    // MARK: - shouldDeferSessionWork

    func test_defer_backgroundApp_onIPhone_waitsForActivation() {
        XCTAssertTrue(AudioManager.shouldDeferSessionWork(appState: .background, isMac: false))
    }

    func test_defer_activeOrInactiveApp_onIPhone_reconfiguresNow() {
        XCTAssertFalse(AudioManager.shouldDeferSessionWork(appState: .active, isMac: false))
        XCTAssertFalse(AudioManager.shouldDeferSessionWork(appState: .inactive, isMac: false))
    }

    func test_defer_onMac_neverWaits() {
        XCTAssertFalse(AudioManager.shouldDeferSessionWork(appState: .background, isMac: true))
    }

}
