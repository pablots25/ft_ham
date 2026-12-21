//
//  QuickConfigLayoutTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 2/12/26.
//

import XCTest
@testable import ft8_ham

/// Which sections the Quick config sheet shows and how they are stored.
final class QuickConfigLayoutTests: XCTestCase {

    // MARK: - Default

    func test_default_matchesTheSheetBeforeCustomization() {
        XCTAssertEqual(QuickConfigLayout.default.sections, [.station, .band, .messages])
        XCTAssertTrue(QuickConfigLayout.default.isDefault)
    }

    func test_emptyStorage_fallsBackToDefault() {
        XCTAssertEqual(QuickConfigLayout(storage: ""), .default)
    }

    func test_unreadableStorage_fallsBackToDefault() {
        XCTAssertEqual(QuickConfigLayout(storage: "nonsense,,other"), .default)
    }

    // MARK: - Storage

    func test_storage_roundTrips() {
        let layout = QuickConfigLayout(sections: [.txFrequency, .band, .automation])
        XCTAssertEqual(layout.storage, "tx_frequency,band,automation")
        XCTAssertEqual(QuickConfigLayout(storage: layout.storage), layout)
    }

    func test_storage_dropsUnknownIds() {
        let layout = QuickConfigLayout(storage: "band,future_section,mode_cycle")
        XCTAssertEqual(layout.sections, [.band, .modeCycle])
    }

    func test_storage_removesDuplicates() {
        let layout = QuickConfigLayout(storage: "band,band,station,band")
        XCTAssertEqual(layout.sections, [.band, .station])
    }

    func test_storage_toleratesSpaces() {
        XCTAssertEqual(QuickConfigLayout(storage: " band , station ").sections, [.band, .station])
    }

    func test_storage_isCappedAtMaxSections() {
        let all = QuickConfigSection.allCases.map(\.rawValue).joined(separator: ",")
        XCTAssertEqual(QuickConfigLayout(storage: all).sections.count, QuickConfigLayout.maxSections)
    }

    /// Stored ids and analytics sources must never change.
    func test_rawValues_areStable() {
        XCTAssertEqual(QuickConfigSection.allCases.map(\.rawValue), [
            "station", "band", "messages", "mode_cycle", "tx_frequency",
            "audio_levels", "automation", "waterfall", "band_hop"
        ])
    }

    // MARK: - Editing

    func test_add_appendsAtTheEnd() {
        var layout = QuickConfigLayout.default
        XCTAssertTrue(layout.add(.audioLevels))
        XCTAssertEqual(layout.sections.last, .audioLevels)
        XCTAssertFalse(layout.isDefault)
    }

    func test_add_ignoresASectionAlreadyShown() {
        var layout = QuickConfigLayout.default
        XCTAssertFalse(layout.add(.band))
        XCTAssertEqual(layout, .default)
    }

    func test_add_stopsAtTheCap() {
        var layout = QuickConfigLayout(sections: Array(QuickConfigSection.allCases.prefix(QuickConfigLayout.maxSections)))
        XCTAssertTrue(layout.isFull)
        XCTAssertFalse(layout.add(.bandHop))
        XCTAssertEqual(layout.sections.count, QuickConfigLayout.maxSections)
    }

    func test_remove_bySection() {
        var layout = QuickConfigLayout.default
        layout.remove(.station)
        XCTAssertEqual(layout.sections, [.band, .messages])
    }

    func test_remove_atOffsets() {
        var layout = QuickConfigLayout.default
        layout.remove(atOffsets: IndexSet([0, 2]))
        XCTAssertEqual(layout.sections, [.band])
    }

    func test_remove_atOffsets_ignoresOutOfRange() {
        var layout = QuickConfigLayout.default
        layout.remove(atOffsets: IndexSet([7]))
        XCTAssertEqual(layout, .default)
    }

    func test_move_down_followsOnMoveContract() {
        var layout = QuickConfigLayout.default
        // Dragging the first row below the last one gives destination == count.
        layout.move(fromOffsets: IndexSet([0]), toOffset: 3)
        XCTAssertEqual(layout.sections, [.band, .messages, .station])
    }

    func test_move_up() {
        var layout = QuickConfigLayout.default
        layout.move(fromOffsets: IndexSet([2]), toOffset: 0)
        XCTAssertEqual(layout.sections, [.messages, .station, .band])
    }

    func test_move_matchesArrayMove() {
        let sections: [QuickConfigSection] = [.station, .band, .messages, .automation, .waterfall]
        for from in sections.indices {
            for to in 0...sections.count {
                var layout = QuickConfigLayout(sections: sections)
                layout.move(fromOffsets: IndexSet([from]), toOffset: to)

                var expected = sections
                let item = expected.remove(at: from)
                expected.insert(item, at: to > from ? to - 1 : to)
                XCTAssertEqual(layout.sections, expected, "from \(from) to \(to)")
            }
        }
    }

    func test_reset_restoresDefault() {
        var layout = QuickConfigLayout(sections: [.automation])
        layout.reset()
        XCTAssertEqual(layout, .default)
    }

    // MARK: - Availability

    func test_available_excludesShownSections() {
        let available = QuickConfigLayout.default.available()
        XCTAssertFalse(available.contains(.station))
        XCTAssertFalse(available.contains(.band))
        XCTAssertFalse(available.contains(.messages))
        XCTAssertEqual(available.first, .modeCycle)
    }

    func test_available_hidesUnreachableSections() {
        let available = QuickConfigLayout.default.available { $0 != .bandHop }
        XCTAssertFalse(available.contains(.bandHop))
    }

    func test_visible_skipsUnreachableSections_butKeepsThemStored() {
        let layout = QuickConfigLayout(sections: [.band, .bandHop])
        XCTAssertEqual(layout.visible { $0 != .bandHop }, [.band])
        XCTAssertEqual(layout.sections, [.band, .bandHop])
    }

    // MARK: - Every section has a title and an icon

    func test_everySection_hasTitleAndIcon() {
        for section in QuickConfigSection.allCases {
            XCTAssertFalse(section.title.isEmpty, section.rawValue)
            XCTAssertFalse(section.systemImage.isEmpty, section.rawValue)
        }
    }
}

/// The `quick_config` usage events.
@MainActor
final class QuickConfigAnalyticsTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var optedIn = true
    private var analytics: UsageAnalytics!
    private let suiteName = "QuickConfigAnalyticsTests"

    override func setUp() {
        super.setUp()
        logger = MockAnalyticsLogger()
        UserDefaults().removePersistentDomain(forName: suiteName)
        optedIn = true
        analytics = UsageAnalytics(
            logger: logger,
            isOptedIn: { [unowned self] in self.optedIn },
            defaults: UserDefaults(suiteName: suiteName)!
        )
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = nil
        logger = nil
        super.tearDown()
    }

    private var actions: [MockAnalyticsLogger.Event] {
        logger.events(named: UsageAnalyticsEvent.Name.featureAction)
    }

    func test_featureRawValue() {
        XCTAssertEqual(AnalyticsFeature.quickConfig.rawValue, "quick_config")
        XCTAssertEqual(AnalyticsScreen.quickConfig.rawValue, "quick_config")
    }

    func test_sheetOpened_isSentOncePerSession() {
        QuickConfigAnalytics.sheetOpened(analytics: analytics)
        QuickConfigAnalytics.sheetOpened(analytics: analytics)

        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].string(AnalyticsParam.feature), "quick_config")
        XCTAssertEqual(actions[0].string(AnalyticsParam.action), "opened")
    }

    func test_sectionAdded_sendsSectionAsSource() {
        QuickConfigAnalytics.sectionAdded(.txFrequency, analytics: analytics)

        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].string(AnalyticsParam.action), "selected")
        XCTAssertEqual(actions[0].string(AnalyticsParam.source), "tx_frequency")
    }

    func test_sectionRemoved_sendsSectionAsSource() {
        QuickConfigAnalytics.sectionRemoved(.station, analytics: analytics)

        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].string(AnalyticsParam.action), "cleared")
        XCTAssertEqual(actions[0].string(AnalyticsParam.source), "station")
    }

    func test_layoutReset_isSent() {
        QuickConfigAnalytics.layoutReset(analytics: analytics)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "reset")
    }

    func test_editingFinished_withChanges_sendsConfiguredWithCount() {
        var after = QuickConfigLayout.default
        after.add(.automation)
        QuickConfigAnalytics.editingFinished(before: .default, after: after, analytics: analytics)

        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].string(AnalyticsParam.action), "configured")
        XCTAssertEqual(actions[0].int(AnalyticsParam.count), 4)
    }

    func test_editingFinished_withoutChanges_sendsNothing() {
        QuickConfigAnalytics.editingFinished(before: .default, after: .default, analytics: analytics)
        XCTAssertTrue(actions.isEmpty)
    }

    func test_nothingIsSent_whenOptedOut() {
        optedIn = false
        QuickConfigAnalytics.sectionAdded(.band, analytics: analytics)
        XCTAssertTrue(actions.isEmpty)
    }
}
