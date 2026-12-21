//
//  TXFrequencyClampTests.swift
//  ft8_hamTests
//
//  The TX audio offset must keep the whole signal inside the passband. A 0 Hz
//  offset used to be accepted from Settings: the tones then sat at 0–50 Hz,
//  which the radio filters out, so nothing was transmitted.
//

import XCTest
@testable import ft8_ham

@MainActor
final class TXFrequencyClampTests: XCTestCase {

    private static let frequencyKey = "frequency"
    private static let modeKey = "isFT4"

    private var viewModel: FT8ViewModel!
    private var savedFrequency: Any?
    private var savedMode: Any?

    override func setUp() async throws {
        try await super.setUp()
        savedFrequency = UserDefaults.standard.object(forKey: Self.frequencyKey)
        savedMode = UserDefaults.standard.object(forKey: Self.modeKey)
        viewModel = FT8ViewModel(txMessages: [], rxMessages: [])
        viewModel.isFT4 = false
    }

    override func tearDown() async throws {
        viewModel = nil
        restore(savedFrequency, forKey: Self.frequencyKey)
        restore(savedMode, forKey: Self.modeKey)
        try await super.tearDown()
    }

    private func restore(_ value: Any?, forKey key: String) {
        if let value {
            UserDefaults.standard.set(value, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - Pure clamp

    func testClamp_zeroRisesToTheLowestUsableTone() {
        XCTAssertEqual(FT8ViewModel.clampedTXFrequency(0, isFT4: false), 200)
        XCTAssertEqual(FT8ViewModel.clampedTXFrequency(0, isFT4: true), 200)
    }

    func testClamp_tooHighStopsBelowTheTopOfThePassband() {
        let ft8Top = WaterfallViewModel.txFrequencyRange(isFT4: false).upperBound
        let ft4Top = WaterfallViewModel.txFrequencyRange(isFT4: true).upperBound
        XCTAssertEqual(FT8ViewModel.clampedTXFrequency(5000, isFT4: false), ft8Top)
        XCTAssertEqual(FT8ViewModel.clampedTXFrequency(5000, isFT4: true), ft4Top)
        // A value fine for FT8 is too high for FT4's wider signal.
        XCTAssertEqual(FT8ViewModel.clampedTXFrequency(ft8Top, isFT4: true), ft4Top)
    }

    func testClamp_valueInRangeIsKept() {
        XCTAssertEqual(FT8ViewModel.clampedTXFrequency(1500, isFT4: false), 1500)
        XCTAssertEqual(FT8ViewModel.clampedTXFrequency(1500, isFT4: true), 1500)
    }

    func testClamp_nonFiniteFallsBackToTheDefault() {
        XCTAssertEqual(FT8ViewModel.clampedTXFrequency(.nan, isFT4: false), 1500)
        XCTAssertEqual(FT8ViewModel.clampedTXFrequency(.infinity, isFT4: false), 1500)
    }

    // MARK: - View model

    func testSettingZeroStoresTheLowestUsableTone() {
        viewModel.frequency = 0
        XCTAssertEqual(viewModel.frequency, 200)
    }

    func testOffsetSavedAsZeroByAnOlderBuildIsCorrectedOnRead() {
        UserDefaults.standard.set(0.0, forKey: Self.frequencyKey)
        XCTAssertEqual(viewModel.frequency, 200)
    }

    func testSwitchingToFT4KeepsTheSignalInsideThePassband() {
        viewModel.frequency = 2950
        viewModel.isFT4 = true
        XCTAssertEqual(viewModel.frequency, WaterfallViewModel.txFrequencyRange(isFT4: true).upperBound)
    }
}
