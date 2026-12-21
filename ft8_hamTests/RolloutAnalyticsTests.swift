//
//  RolloutAnalyticsTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 04/12/26.
//

import UIKit
import XCTest
@testable import ft8_ham

/// Usage events for the Remote Config rollouts: the background toast, the
/// RX slot cut on audio time and the heard-me map layer.
@MainActor
final class RolloutAnalyticsTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var optedIn = true
    private var analytics: UsageAnalytics!
    private var defaults: UserDefaults!

    private let suiteName = "RolloutAnalyticsTests"

    override func setUp() {
        super.setUp()
        logger = MockAnalyticsLogger()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)
        optedIn = true
        analytics = UsageAnalytics(
            logger: logger,
            isOptedIn: { [unowned self] in self.optedIn },
            defaults: defaults
        )
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = nil
        defaults = nil
        logger = nil
        super.tearDown()
    }

    private var actions: [MockAnalyticsLogger.Event] {
        logger.events(named: UsageAnalyticsEvent.Name.featureAction)
    }

    private func states(flagsOn: Set<FeatureFlag>) -> [AnalyticsFeature: FeatureUsageState] {
        FeatureStateCollector.states(
            defaults: defaults,
            context: FeatureStateCollector.Context(
                isPremium: true,
                isFlagEnabled: { flagsOn.contains($0) },
                hasQRZKey: false,
                hasLoTWCertificate: false,
                hasEQSLCredentials: false
            )
        )
    }

    // MARK: - Wire values

    func test_newFeatureAndActionValues_areSnakeCase() {
        XCTAssertEqual(AnalyticsFeature.backgroundToast.rawValue, "background_toast")
        XCTAssertEqual(AnalyticsFeature.rxSlotCut.rawValue, "rx_slot_cut")
        XCTAssertEqual(FeatureAction.shown.rawValue, "shown")
        XCTAssertEqual(BackgroundRXSlotOutcome.allCases.map(\.rawValue), ["decoded", "short"])
    }

    // MARK: - feature_state

    func test_backgroundToast_isOnOnlyForTheRolloutGroup() {
        XCTAssertEqual(states(flagsOn: [.backgroundToast])[.backgroundToast], .on)
        XCTAssertNil(states(flagsOn: [])[.backgroundToast])
    }

    func test_rxSlotCut_isReportedForBothRolloutGroups() {
        XCTAssertEqual(states(flagsOn: [.rxSlotCutOnAudioTime])[.rxSlotCut], .on)
        XCTAssertEqual(states(flagsOn: [])[.rxSlotCut], .off)
    }

    func test_rolloutStates_areSentInTheSnapshot() {
        analytics.recordFeatureStates(states(flagsOn: [.backgroundToast]))

        let sent = logger.events(named: UsageAnalyticsEvent.Name.featureState)
        let byFeature = Dictionary(
            sent.map { ($0.string(AnalyticsParam.feature) ?? "", $0.string(AnalyticsParam.state) ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
        XCTAssertEqual(byFeature["background_toast"], "on")
        XCTAssertEqual(byFeature["rx_slot_cut"], "off")
    }

    // MARK: - Background toast

    func test_backgroundToastShown_sendsFeatureAction() {
        analytics.recordAction(.backgroundToast, .shown)

        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.feature), "background_toast")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "shown")
    }

    // MARK: - Background RX slots

    func test_backgroundRXSlotOutcome_countsOnlyInactiveReceiveSlots() {
        func outcome(_ state: UIApplication.State, covered: Double, tx: Bool = false) -> BackgroundRXSlotOutcome? {
            FT8ViewModel.backgroundRXSlotOutcome(
                applicationState: state, coveredSeconds: covered, requiredSeconds: 13, wasTransmitSlot: tx
            )
        }
        XCTAssertNil(outcome(.active, covered: 15))
        XCTAssertEqual(outcome(.background, covered: 15), .decoded)
        XCTAssertEqual(outcome(.inactive, covered: 13), .decoded)
        XCTAssertEqual(outcome(.background, covered: 4), .short)
        XCTAssertNil(outcome(.background, covered: 15, tx: true))
    }

    func test_backgroundRXSlots_areSentAsCountsOnFlush() {
        analytics.recordBackgroundRXSlot(.decoded)
        analytics.recordBackgroundRXSlot(.decoded)
        analytics.recordBackgroundRXSlot(.decoded)
        analytics.recordBackgroundRXSlot(.short)
        XCTAssertTrue(actions.isEmpty, "Nothing is sent per slot")

        analytics.flushBackgroundRXSlots()

        XCTAssertEqual(actions.count, 2)
        let decoded = actions.first { $0.string(AnalyticsParam.source) == "decoded" }
        let short = actions.first { $0.string(AnalyticsParam.source) == "short" }
        XCTAssertEqual(decoded?.string(AnalyticsParam.feature), "rx_slot_cut")
        XCTAssertEqual(decoded?.string(AnalyticsParam.action), "completed")
        XCTAssertEqual((decoded?.parameters[AnalyticsParam.count] as? NSNumber)?.intValue, 3)
        XCTAssertEqual((short?.parameters[AnalyticsParam.count] as? NSNumber)?.intValue, 1)
    }

    func test_backgroundRXSlots_flushStartsCountingAgain() {
        analytics.recordBackgroundRXSlot(.decoded)
        analytics.flushBackgroundRXSlots()
        analytics.flushBackgroundRXSlots()

        XCTAssertEqual(actions.count, 1)
    }

    func test_backgroundRXSlots_noSlots_sendsNothing() {
        analytics.flushBackgroundRXSlots()
        XCTAssertTrue(actions.isEmpty)
    }

    func test_backgroundRXSlots_respectOptOut() {
        optedIn = false
        analytics.recordBackgroundRXSlot(.decoded)
        optedIn = true
        analytics.flushBackgroundRXSlots()

        XCTAssertTrue(actions.isEmpty, "Slots counted while opted out are not sent later")
    }

    // MARK: - Heard-me layer

    func test_heardMeLayerShown_needsFlagLayerActiveMapAndStations() {
        XCTAssertTrue(HeardMeStore.isLayerShown(flagEnabled: true, layerOn: true, mapActive: true, stationCount: 3))
        XCTAssertFalse(HeardMeStore.isLayerShown(flagEnabled: false, layerOn: true, mapActive: true, stationCount: 3))
        XCTAssertFalse(HeardMeStore.isLayerShown(flagEnabled: true, layerOn: false, mapActive: true, stationCount: 3))
        XCTAssertFalse(HeardMeStore.isLayerShown(flagEnabled: true, layerOn: true, mapActive: false, stationCount: 3))
        XCTAssertFalse(HeardMeStore.isLayerShown(flagEnabled: true, layerOn: true, mapActive: true, stationCount: 0))
    }

    func test_heardMeShown_isSentOncePerSession() {
        analytics.recordActionOncePerSession(.heardMe, .shown)
        analytics.recordActionOncePerSession(.heardMe, .shown)
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.feature), "heard_me")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "shown")

        analytics.flush()
        analytics.recordActionOncePerSession(.heardMe, .shown)
        XCTAssertEqual(actions.count, 2, "A new session sends it again")
    }
}
