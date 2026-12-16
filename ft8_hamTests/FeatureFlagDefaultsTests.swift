//
//  FeatureFlagDefaultsTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 26/10/26.
//

import XCTest
@testable import ft8_ham

/// Features that ship dark must default to off, so a key missing from
/// Remote Config keeps them hidden.
final class FeatureFlagDefaultsTests: XCTestCase {

    func test_heardMeMapLayer_isOffByDefault() {
        XCTAssertFalse(FeatureFlag.enableHeardMe.defaultValue)
    }

    func test_quickConfigSheet_isOffByDefault() {
        XCTAssertFalse(FeatureFlag.controlsSheet.defaultValue)
    }

    /// The new Configuration screen is live for everyone, so it must not depend
    /// on Remote Config being reachable to show up.
    func test_newConfigView_isOnByDefault() {
        XCTAssertTrue(FeatureFlag.newConfigView.defaultValue)
    }

    /// The Statistics dashboard ships enabled with the update, in every build,
    /// so a device that never reaches Remote Config still gets it.
    func test_statisticsDashboard_isOnByDefault() {
        XCTAssertTrue(FeatureFlag.enableStatisticsV2.defaultValue)
        XCTAssertEqual(FeatureFlag.enableStatisticsV2.rawValue, "enableStatisticsV2")
    }

    func test_heardMeFlag_usesItsRemoteConfigKey() {
        XCTAssertEqual(FeatureFlag.enableHeardMe.rawValue, "enableHeardMe")
        XCTAssertEqual(FeatureFlag.controlsSheet.rawValue, "controlsSheet")
    }

    /// The Remote Config key the 1.3.2 rollout uses.
    func test_rxSlotCutFlag_usesItsRemoteConfigKey() {
        XCTAssertEqual(FeatureFlag.rxSlotCutOnAudioTime.rawValue, "rxSlotCutOnAudioTime")
    }

    /// Tests build in debug, where the flag is on for device testing. The
    /// release default (off) is checked by `#if DEBUG` in FeatureFlag.swift.
    func test_rxSlotCutFlag_isOnInDebugBuilds() {
        #if DEBUG
        XCTAssertTrue(FeatureFlag.rxSlotCutOnAudioTime.defaultValue)
        #else
        XCTAssertFalse(FeatureFlag.rxSlotCutOnAudioTime.defaultValue)
        #endif
    }

    // MARK: - Remote Config defaults

    /// Firebase keeps only the last set of defaults, so flags and JSON configs
    /// must travel together. A flag left out reads as off in Release even when
    /// its default is on (found in 1.3.4 with On Air and Settings search).
    func test_remoteConfigDefaults_includeEveryFlagWithItsDefault() {
        let defaults = RemoteConfigProvider.remoteConfigDefaults()

        for flag in FeatureFlag.allCases {
            XCTAssertEqual(
                defaults[flag.rawValue] as? Bool,
                flag.defaultValue,
                "\(flag.rawValue) has no Remote Config default"
            )
        }
    }

    func test_remoteConfigDefaults_includeDecodableJSONConfigs() throws {
        let defaults = RemoteConfigProvider.remoteConfigDefaults()
        let prompts = try XCTUnwrap(defaults["prompt_config"] as? String)
        let whatsNew = try XCTUnwrap(defaults["whats_new_config"] as? String)

        XCTAssertNoThrow(try JSONDecoder().decode(PromptConfig.self, from: Data(prompts.utf8)))
        let config = try JSONDecoder().decode(WhatsNewConfig.self, from: Data(whatsNew.utf8))
        XCTAssertFalse(config.whatsNew.enabled)
    }
}
