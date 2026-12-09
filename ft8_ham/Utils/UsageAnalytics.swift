//
//  UsageAnalytics.swift
//  ft_ham
//
//  Created by Pablo Turrion on 13/11/26.
//

import Combine
import Foundation
import SwiftUI

/// Records how features are used: which are switched on, what users do with
/// them and how the services behind them perform. Everything goes through
/// `log(_:)`, which drops events while the user has turned off "Share usage
/// statistics". Checking the opt-out here, and not only in `AnalyticsManager`,
/// also stops the snapshot bookkeeping, so nothing about an opted-out user is
/// even prepared for sending.
///
/// Privacy (see the Privacy Policy, "Usage Statistics"): events carry only
/// closed-set values and counts. Never callsigns, grid squares, activation
/// references, logbook content, hosts, credentials or error messages.
///
/// Volume rules: nothing is sent per FT8/FT4 cycle. Uploads and PSK Reporter
/// spots are counted and sent when the app goes to the background, and each
/// service error is sent once per session.
@MainActor
final class UsageAnalytics {

    static let shared = UsageAnalytics(
        logger: AnalyticsManager.shared,
        isOptedIn: { AnalyticsManager.shared.isAnalyticsEnabled }
    )

    /// Time between two daily `feature_state` snapshots.
    static let snapshotInterval: TimeInterval = 24 * 60 * 60
    /// CAT sessions shorter than this are not reported.
    static let minimumCATSessionSeconds = 3

    enum Keys {
        static let lastSnapshotDate = "usageAnalytics.lastSnapshotDate"
        static let lastFeatureStates = "usageAnalytics.lastFeatureStates"
    }

    private let logger: AnalyticsLogging
    private let isOptedIn: @MainActor () -> Bool
    private let defaults: UserDefaults
    private let now: () -> Date

    // Session state, reset by `flush()`.
    private var uploads: [SyncService: (succeeded: Int, failed: Int)] = [:]
    private var reportedErrors: Set<String> = []
    private var reportedActions: Set<String> = []
    private var presenceStationsSeen = 0
    // RX slots harvested while the app was not active, sent when it comes back.
    private var backgroundRXSlots: [BackgroundRXSlotOutcome: Int] = [:]

    // Long-lived counters.
    private var catConnectedAt: Date?
    private var pskBaseline: (sent: Int, failed: Int) = (0, 0)
    private var lastPremium: Bool?
    private var lastPlatform: AnalyticsPlatform?

    private var cancellables = Set<AnyCancellable>()
    private var isStarted = false

    init(
        logger: AnalyticsLogging,
        isOptedIn: @escaping @MainActor () -> Bool,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = Date.init
    ) {
        self.logger = logger
        self.isOptedIn = isOptedIn
        self.defaults = defaults
        self.now = now
    }

    // MARK: - Sending

    func log(_ event: UsageAnalyticsEvent) {
        guard isOptedIn() else { return }
        logger.logEvent(event.name, parameters: event.parameters)
    }

    // MARK: - User properties

    func setPremium(_ isPremium: Bool) {
        guard isOptedIn(), lastPremium != isPremium else { return }
        lastPremium = isPremium
        logger.setUserProperty(isPremium ? "true" : "false", forName: AnalyticsUserProperty.isPremium)
    }

    func setPlatform(_ platform: AnalyticsPlatform) {
        guard isOptedIn(), lastPlatform != platform else { return }
        lastPlatform = platform
        logger.setUserProperty(platform.rawValue, forName: AnalyticsUserProperty.platform)
    }

    // MARK: - Feature actions

    func recordAction(_ feature: AnalyticsFeature, _ action: FeatureAction, source: String? = nil, count: Int? = nil) {
        log(.featureAction(feature, action, source: source, count: count))
    }

    /// Like `recordAction`, but at most once per session for each source
    /// (e.g. CAT reconnecting on its own after a dropout).
    func recordActionOncePerSession(_ feature: AnalyticsFeature, _ action: FeatureAction, source: String? = nil) {
        let key = "\(feature.rawValue)|\(action.rawValue)|\(source ?? "")"
        guard isOptedIn(), !reportedActions.contains(key) else { return }
        reportedActions.insert(key)
        recordAction(feature, action, source: source)
    }

    // MARK: - Band

    /// Sends `feature_action` band/used once per band each session. Custom
    /// and unknown bands are not reported.
    func recordBandInUse(_ band: FT8Message.Band) {
        guard band != .custom, band != .unknown else { return }
        recordActionOncePerSession(.band, .used, source: band.rawValue)
    }

    /// Sends `feature_action` band_button/selected with the band picked from
    /// the controls bar menu. Custom is sent as "custom", never its frequency.
    func recordBandButtonSelection(_ band: FT8Message.Band) {
        guard band != .unknown else { return }
        recordAction(.bandButton, .selected, source: band == .custom ? "custom" : band.rawValue)
    }

    // MARK: - UDP server

    /// `udp_server` started or stopped from Settings.
    func recordUDPServerSwitched(on isOn: Bool) {
        recordAction(.udpServer, isOn ? .started : .stopped, source: UDPServerAnalyticsSource.settings.rawValue)
    }

    /// `udp_server` / `connected` once a session, the first time a client
    /// (GridTracker, JTAlert, a logger) sends anything back.
    func recordUDPServerClientHeard() {
        recordActionOncePerSession(.udpServer, .connected)
    }

    /// A Reply or Halt Tx command FT Ham acted on.
    func recordUDPServerCommand(_ source: UDPServerAnalyticsSource) {
        switch source {
        case .reply: recordAction(.udpServer, .selected, source: source.rawValue)
        case .haltTX, .haltAutoTX: recordAction(.udpServer, .stopped, source: source.rawValue)
        case .qsoLogged: recordAction(.udpServer, .completed, source: source.rawValue)
        case .settings: break
        }
    }

    // MARK: - Presence

    /// Remembers the most operators seen at once; sent by `flush()`.
    func presenceStationsSeen(_ count: Int) {
        presenceStationsSeen = max(presenceStationsSeen, count)
    }

    // MARK: - Background RX

    /// Counts an RX slot the sequencer harvested while the app was not
    /// active. Nothing is sent per slot: `flushBackgroundRXSlots()` sends the
    /// totals when the app is back in the foreground.
    func recordBackgroundRXSlot(_ outcome: BackgroundRXSlotOutcome) {
        guard isOptedIn() else { return }
        backgroundRXSlots[outcome, default: 0] += 1
    }

    /// Sends one `rx_slot_cut` / `completed` per outcome with its count, and
    /// starts counting again.
    func flushBackgroundRXSlots() {
        for outcome in BackgroundRXSlotOutcome.allCases {
            guard let count = backgroundRXSlots[outcome], count > 0 else { continue }
            recordAction(.rxSlotCut, .completed, source: outcome.rawValue, count: count)
        }
        backgroundRXSlots.removeAll()
    }

    // MARK: - Service errors

    /// Sends `service_error` once per feature, action and code each session.
    func recordServiceError(_ feature: AnalyticsFeature, action: String, errorCode: String) {
        let key = "\(feature.rawValue)|\(action)|\(errorCode)"
        guard isOptedIn(), !reportedErrors.contains(key) else { return }
        reportedErrors.insert(key)
        log(.serviceError(feature, action: action, errorCode: errorCode))
    }

    func recordServiceError(_ feature: AnalyticsFeature, action: String, error: Error) {
        recordServiceError(feature, action: action, errorCode: UsageErrorCode.code(for: error))
    }

    /// Something a premium service reported through `PremiumFeatures.installTelemetry`.
    func handle(_ event: PremiumServiceEvent) {
        if let errorCode = event.errorCode {
            recordServiceError(event.service.feature, action: event.action.rawValue, errorCode: errorCode)
            return
        }
        switch event.action {
        case .saveCredentials, .importCertificate:
            recordAction(event.service.feature, .configured)
        case .deleteCredentials, .deleteCertificate:
            recordAction(event.service.feature, .cleared)
        case .connect, .upload, .fetchConfirmations, .send:
            // Successes are counted elsewhere (sync_upload, cat_session, psk_report_batch).
            break
        }
    }

    // MARK: - Sync uploads

    func recordUpload(_ service: SyncService, success: Bool, count: Int = 1) {
        guard count > 0 else { return }
        var totals = uploads[service] ?? (0, 0)
        if success {
            totals.succeeded += count
        } else {
            totals.failed += count
        }
        uploads[service] = totals
    }

    // MARK: - CAT

    func catConnectionChanged(_ connected: Bool) {
        if connected {
            guard catConnectedAt == nil else { return }
            catConnectedAt = now()
            recordActionOncePerSession(.catControl, .connected)
        } else {
            endCATSession()
        }
    }

    private func endCATSession(continuing: Bool = false) {
        guard let start = catConnectedAt else { return }
        let end = now()
        catConnectedAt = continuing ? end : nil
        let seconds = Int(end.timeIntervalSince(start))
        guard seconds >= Self.minimumCATSessionSeconds else { return }
        log(.catSession(durationSec: seconds))
    }

    // MARK: - PSK Reporter

    /// Sends the spots reported since the last call. `sent` and `failed` are
    /// the reporter's running totals for this launch.
    func flushPSKReporter(sent: Int, failed: Int) {
        // The reporter's counters start again at zero on each launch.
        if sent < pskBaseline.sent || failed < pskBaseline.failed {
            pskBaseline = (0, 0)
        }
        let newSent = sent - pskBaseline.sent
        let newFailed = failed - pskBaseline.failed
        pskBaseline = (sent, failed)
        guard newSent > 0 || newFailed > 0 else { return }
        log(.pskReportBatch(sent: newSent, failed: newFailed))
    }

    // MARK: - Feature state

    /// Sends every state once a day, and in between only the ones that
    /// changed since the last send.
    func recordFeatureStates(_ states: [AnalyticsFeature: FeatureUsageState]) {
        guard isOptedIn() else { return }

        let previous = defaults.dictionary(forKey: Keys.lastFeatureStates) as? [String: String] ?? [:]
        let lastSnapshot = defaults.object(forKey: Keys.lastSnapshotDate) as? Date
        let current = now()
        let isDue = lastSnapshot.map { current.timeIntervalSince($0) >= Self.snapshotInterval } ?? true

        for feature in AnalyticsFeature.allCases {
            guard let state = states[feature] else { continue }
            if isDue {
                log(.featureState(feature, state, trigger: .daily))
            } else if let old = previous[feature.rawValue], old != state.rawValue {
                log(.featureState(feature, state, trigger: .changed))
            } else if previous[feature.rawValue] == nil {
                // A feature that became reachable since the last snapshot.
                log(.featureState(feature, state, trigger: .changed))
            }
        }

        defaults.set(
            Dictionary(uniqueKeysWithValues: states.map { ($0.key.rawValue, $0.value.rawValue) }),
            forKey: Keys.lastFeatureStates
        )
        if isDue {
            defaults.set(current, forKey: Keys.lastSnapshotDate)
        }
    }

    // MARK: - Flush

    /// Sends the session's counters. Called when the app leaves the foreground.
    func flush() {
        for service in SyncService.allCases {
            guard let totals = uploads[service], totals.succeeded + totals.failed > 0 else { continue }
            log(.syncUpload(service, succeeded: totals.succeeded, failed: totals.failed))
        }
        uploads.removeAll()
        if presenceStationsSeen > 0 {
            log(.featureAction(.presence, .seen, count: presenceStationsSeen))
            presenceStationsSeen = 0
        }
        // A CAT link that stays up in the background is reported in pieces.
        endCATSession(continuing: true)
        reportedErrors.removeAll()
        reportedActions.removeAll()
    }
}

// MARK: - App wiring

extension UsageAnalytics {

    /// Hooks premium telemetry and the Premium entitlement. Safe to call
    /// more than once.
    func start() {
        guard !isStarted else { return }
        isStarted = true

        PremiumFeatures.installTelemetry { [weak self] event in
            self?.handle(event)
        }
        PremiumManager.shared.$isPremiumUnlocked
            .removeDuplicates()
            .sink { [weak self] isPremium in self?.setPremium(isPremium) }
            .store(in: &cancellables)
        // The snapshot taken when the app opens waits for the entitlement
        // check. Taken earlier, a Premium user's features read as `locked`.
        // A purchase or a revocation later on sends the changed states.
        PremiumManager.shared.$hasLoadedPremiumStatus
            .combineLatest(PremiumManager.shared.$isPremiumUnlocked)
            .filter { hasLoaded, _ in hasLoaded }
            .map { _, isPremium in isPremium }
            .removeDuplicates()
            .sink { [weak self] _ in
                self?.recordFeatureStatesIfPremiumStatusKnown(
                    hasLoadedPremiumStatus: true,
                    states: FeatureStateCollector.current
                )
            }
            .store(in: &cancellables)
    }

    /// Sends the `feature_state` snapshot only once the Premium status is
    /// known, so Premium features are not reported as `locked` while
    /// StoreKit is still answering.
    func recordFeatureStatesIfPremiumStatusKnown(
        hasLoadedPremiumStatus: Bool,
        states: @MainActor () -> [AnalyticsFeature: FeatureUsageState]
    ) {
        guard hasLoadedPremiumStatus else { return }
        recordFeatureStates(states())
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            start()
            setPremium(PremiumManager.shared.isPremiumUnlocked)
            setPlatform(.resolve(
                isMac: RunningPlatform.isMac,
                isPad: UIDevice.current.userInterfaceIdiom == .pad
            ))
            recordFeatureStatesIfPremiumStatusKnown(
                hasLoadedPremiumStatus: PremiumManager.shared.hasLoadedPremiumStatus,
                states: FeatureStateCollector.current
            )
            recordBandInUse(FeatureStateCollector.currentBand(defaults: .standard))
            flushBackgroundRXSlots()
        case .background:
            recordFeatureStatesIfPremiumStatusKnown(
                hasLoadedPremiumStatus: PremiumManager.shared.hasLoadedPremiumStatus,
                states: FeatureStateCollector.current
            )
            let stats = PremiumFeatures.pskReporter.stats
            flushPSKReporter(sent: stats.sent, failed: stats.errors)
            flush()
        default:
            break
        }
    }
}
