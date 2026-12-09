//
//  UDPServerAnalyticsTests.swift
//  ft8_hamTests
//

import XCTest
@testable import ft8_ham

/// The `udp_server` usage events: its state, the switch in Settings, a
/// client answering, the commands FT Ham acts on and logged QSOs.
@MainActor
final class UDPServerAnalyticsTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var optedIn = true
    private var analytics: UsageAnalytics!
    private var defaults: UserDefaults!

    private let suiteName = "UDPServerAnalyticsTests"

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

    private func states(flagOn: Bool) -> [AnalyticsFeature: FeatureUsageState] {
        FeatureStateCollector.states(
            defaults: defaults,
            context: FeatureStateCollector.Context(
                isPremium: false,
                isFlagEnabled: { $0 == .enableUDPServer ? flagOn : false },
                hasQRZKey: false,
                hasLoTWCertificate: false,
                hasEQSLCredentials: false
            )
        )
    }

    // MARK: - Wire values

    func test_featureAndSources_areSnakeCase() {
        XCTAssertEqual(AnalyticsFeature.udpServer.rawValue, "udp_server")
        XCTAssertEqual(
            UDPServerAnalyticsSource.allCases.map(\.rawValue),
            ["settings", "reply", "halt_tx", "halt_auto_tx", "qso_logged"]
        )
    }

    func test_stateKey_matchesTheViewModelSetting() {
        XCTAssertEqual(FeatureStateCollector.Keys.udpServerEnabled, "udpServerEnabled")
    }

    // MARK: - feature_state

    func test_state_isNotReported_whileTheFlagIsOff() {
        defaults.set(true, forKey: FeatureStateCollector.Keys.udpServerEnabled)
        XCTAssertNil(states(flagOn: false)[.udpServer])
    }

    func test_state_isOffByDefault() {
        XCTAssertEqual(states(flagOn: true)[.udpServer], .off)
    }

    /// Free for everyone, so never `locked`.
    func test_state_isOn_withoutPremium() {
        defaults.set(true, forKey: FeatureStateCollector.Keys.udpServerEnabled)
        XCTAssertEqual(states(flagOn: true)[.udpServer], .on)
    }

    // MARK: - feature_action

    func test_switchedOn_sendsStartedFromSettings() {
        analytics.recordUDPServerSwitched(on: true)
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].string(AnalyticsParam.feature), "udp_server")
        XCTAssertEqual(actions[0].string(AnalyticsParam.action), "started")
        XCTAssertEqual(actions[0].string(AnalyticsParam.source), "settings")
    }

    func test_switchedOff_sendsStopped() {
        analytics.recordUDPServerSwitched(on: false)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "stopped")
    }

    func test_clientHeard_sendsConnectedOncePerSession() {
        analytics.recordUDPServerClientHeard()
        analytics.recordUDPServerClientHeard()
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions[0].string(AnalyticsParam.action), "connected")
    }

    func test_reply_sendsSelected() {
        analytics.recordUDPServerCommand(.reply)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "selected")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.source), "reply")
    }

    func test_halt_sendsStoppedWithItsKind() {
        analytics.recordUDPServerCommand(.haltTX)
        analytics.recordUDPServerCommand(.haltAutoTX)
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.action) }, ["stopped", "stopped"])
        XCTAssertEqual(actions.map { $0.string(AnalyticsParam.source) }, ["halt_tx", "halt_auto_tx"])
    }

    func test_qsoLogged_sendsCompleted() {
        analytics.recordUDPServerCommand(.qsoLogged)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "completed")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.source), "qso_logged")
    }

    /// The switch has its own call: passing `.settings` here sends nothing.
    func test_settingsSource_isNotACommand() {
        analytics.recordUDPServerCommand(.settings)
        XCTAssertTrue(actions.isEmpty)
    }

    func test_connectionError_sendsServiceErrorOnce() {
        analytics.recordServiceError(.udpServer, action: "connect", errorCode: UsageErrorCode.network)
        analytics.recordServiceError(.udpServer, action: "connect", errorCode: UsageErrorCode.network)
        let errors = logger.events(named: UsageAnalyticsEvent.Name.serviceError)
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual(errors[0].string(AnalyticsParam.feature), "udp_server")
        XCTAssertEqual(errors[0].string(AnalyticsParam.errorCode), "network")
    }

    func test_optedOut_sendsNothing() {
        optedIn = false
        analytics.recordUDPServerSwitched(on: true)
        analytics.recordUDPServerClientHeard()
        analytics.recordUDPServerCommand(.reply)
        XCTAssertTrue(logger.events.isEmpty)
    }
}
