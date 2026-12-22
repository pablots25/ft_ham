//
//  WhatsNew135FlagTests.swift
//  ft8_hamTests
//
//  1.3.5 is a patch version, so What's New does not open on its own. Its
//  items carry the `whatsNew135` flag: on in every build, unknown to 1.3.4
//  and older, so only updated users see them, once.
//

import XCTest
@testable import ft8_ham

final class WhatsNew135FlagTests: XCTestCase {

    private typealias Item = WhatsNewConfig.WhatsNewSettings.WhatsNewItem

    func test_rawValueMatchesTheRemoteConfigKey() {
        XCTAssertEqual(FeatureFlag.whatsNew135.rawValue, "whatsNew135")
    }

    func test_isOnByDefaultInEveryBuild() {
        XCTAssertTrue(FeatureFlag.whatsNew135.defaultValue)
    }

    func test_isInTheRemoteConfigDefaults() {
        let defaults = RemoteConfigProvider.remoteConfigDefaults()
        XCTAssertEqual(defaults["whatsNew135"] as? Bool, true)
    }

    func test_itemWithTheFlagIsVisibleWhenTheFlagIsOn() {
        let item = Item(id: "log_sync_135", title: "T", description: "D", flag: "whatsNew135")
        let settings = WhatsNewConfig.WhatsNewSettings(
            enabled: true, features: [], improvements: [item], bugFixes: []
        )
        let visible = WhatsNewPolicy.visible(settings, isEnabled: { $0 == .whatsNew135 })
        XCTAssertEqual(visible.improvements.map(\.id), ["log_sync_135"])
    }

    func test_itemWithTheFlagIsHiddenWhenRemoteConfigTurnsItOff() {
        let item = Item(id: "log_sync_135", title: "T", description: "D", flag: "whatsNew135")
        let settings = WhatsNewConfig.WhatsNewSettings(
            enabled: true, features: [], improvements: [item], bugFixes: []
        )
        let visible = WhatsNewPolicy.visible(settings, isEnabled: { _ in false })
        XCTAssertTrue(visible.improvements.isEmpty)
    }
}
