//
//  MacDesktopTests.swift
//  ft8_hamTests
//
//  Created by Pablo Turrion on 15/11/26.
//
//  Second round of Mac ("Designed for iPad") work: App Nap, audio route
//  warnings, keyboard message selection, the waterfall pointer menu, the
//  window minimum and the platform user property.
//

import AVFoundation
import CoreLocation
import MapKit
import XCTest
@testable import ft8_ham

// MARK: - App Nap

@MainActor
final class SystemActivityAssertionTests: XCTestCase {

    private final class Token: NSObject {}

    private var begun: [(ProcessInfo.ActivityOptions, String)] = []
    private var ended = 0

    private func makeAssertion(isEnabled: Bool) -> SystemActivityAssertion {
        SystemActivityAssertion(
            isEnabled: isEnabled,
            begin: { [unowned self] options, reason in
                self.begun.append((options, reason))
                return Token()
            },
            end: { [unowned self] _ in self.ended += 1 }
        )
    }

    override func setUp() {
        super.setUp()
        begun = []
        ended = 0
    }

    func test_holdsOneActivity_whileTheRadioRuns() {
        let assertion = makeAssertion(isEnabled: true)

        assertion.update(radioActive: true)
        assertion.update(radioActive: true)

        XCTAssertTrue(assertion.isHeld)
        XCTAssertEqual(begun.count, 1, "repeated updates must not stack activities")
        XCTAssertEqual(ended, 0)
    }

    func test_endsTheActivity_whenTheRadioStops() {
        let assertion = makeAssertion(isEnabled: true)
        assertion.update(radioActive: true)

        assertion.update(radioActive: false)
        assertion.update(radioActive: false)

        XCTAssertFalse(assertion.isHeld)
        XCTAssertEqual(ended, 1)
    }

    func test_canBeHeldAgain_afterARestart() {
        let assertion = makeAssertion(isEnabled: true)
        assertion.update(radioActive: true)
        assertion.update(radioActive: false)
        assertion.update(radioActive: true)

        XCTAssertEqual(begun.count, 2)
        XCTAssertTrue(assertion.isHeld)
    }

    func test_doesNothing_onIPhoneAndIPad() {
        let assertion = makeAssertion(isEnabled: false)
        assertion.update(radioActive: true)

        XCTAssertFalse(assertion.isHeld)
        XCTAssertTrue(begun.isEmpty)
    }

    func test_optionsKeepTimersOnTimeAndTheSystemAwake() {
        let assertion = makeAssertion(isEnabled: true)
        assertion.update(radioActive: true)

        let options = begun.first?.0
        XCTAssertEqual(options?.contains(.latencyCritical), true)
        XCTAssertEqual(options?.contains(.idleSystemSleepDisabled), true)
        XCTAssertEqual(options?.contains(.userInitiated), true)
        XCTAssertFalse(begun.first?.1.isEmpty ?? true)
    }

    func test_viewModel_releasesTheActivity_whenTheSequencerStops() async {
        let viewModel = FT8ViewModel(audioManager: MockAudioManager(), engine: MockMessageDecoder())
        let assertion = makeAssertion(isEnabled: true)
        viewModel.systemActivity = assertion

        viewModel.isListening = true
        viewModel.updateScreenAlwaysOn()
        XCTAssertTrue(assertion.isHeld)

        viewModel.isListening = false
        viewModel.isTransmitting = false
        viewModel.updateScreenAlwaysOn()
        XCTAssertFalse(assertion.isHeld)
    }
}

// MARK: - Audio route

final class MacAudioRouteWarningTests: XCTestCase {

    func test_builtInMicrophone_isFlagged() {
        XCTAssertEqual(
            MacAudioRouteWarning.warnings(inputs: [.builtInMic], outputs: [.usbAudio]),
            [.builtInMicrophone]
        )
    }

    func test_builtInSpeakers_areFlagged() {
        XCTAssertEqual(
            MacAudioRouteWarning.warnings(inputs: [.usbAudio], outputs: [.builtInSpeaker]),
            [.builtInSpeakers]
        )
    }

    func test_usbInterface_raisesNothing() {
        XCTAssertTrue(MacAudioRouteWarning.warnings(inputs: [.usbAudio], outputs: [.usbAudio]).isEmpty)
        XCTAssertTrue(MacAudioRouteWarning.warnings(inputs: [], outputs: []).isEmpty)
    }

    func test_bothBuiltIn_raisesBoth_inputFirst() {
        XCTAssertEqual(
            MacAudioRouteWarning.warnings(inputs: [.builtInMic], outputs: [.builtInSpeaker]),
            [.builtInMicrophone, .builtInSpeakers]
        )
    }

    func test_everyWarning_hasCopyAndAnIcon() {
        for warning in MacAudioRouteWarning.allCases {
            XCTAssertFalse(String(localized: warning.message).isEmpty)
            XCTAssertFalse(warning.systemImage.isEmpty)
        }
    }

    func test_soundSettingsURL_targetsTheSoundPane() {
        XCTAssertEqual(MacSoundSettings.url.scheme, "x-apple.systempreferences")
        XCTAssertTrue(MacSoundSettings.url.absoluteString.contains("Sound"))
    }
}

@MainActor
final class MacInputWarningToastTests: XCTestCase {

    private var viewModel: FT8ViewModel!

    override func setUp() {
        super.setUp()
        viewModel = FT8ViewModel(audioManager: MockAudioManager(), engine: MockMessageDecoder())
        viewModel.toast = nil
    }

    override func tearDown() {
        viewModel = nil
        super.tearDown()
    }

    func test_warnsOnce_whenRXStartsOnTheBuiltInMicrophone() {
        viewModel.warnIfMacInputCannotHearRadio(inputs: [.builtInMic], isMac: true)
        XCTAssertNotNil(viewModel.toast)
        XCTAssertTrue(viewModel.hasWarnedAboutMacAudioInput)

        viewModel.toast = nil
        viewModel.warnIfMacInputCannotHearRadio(inputs: [.builtInMic], isMac: true)
        XCTAssertNil(viewModel.toast, "the warning is shown once per launch")
    }

    func test_staysQuiet_withARadioInterface() {
        viewModel.warnIfMacInputCannotHearRadio(inputs: [.usbAudio], isMac: true)
        XCTAssertNil(viewModel.toast)
        XCTAssertFalse(viewModel.hasWarnedAboutMacAudioInput)
    }

    func test_staysQuiet_onIPhoneAndIPad() {
        viewModel.warnIfMacInputCannotHearRadio(inputs: [.builtInMic], isMac: false)
        XCTAssertNil(viewModel.toast)
    }
}

// MARK: - Keyboard message selection

final class KeyboardMessageSelectionTests: XCTestCase {

    private let cq1 = FT8Message(text: "CQ EA4IQL IN80", mode: .ft8)
    private let cq2 = FT8Message(text: "CQ K1ABC FN42", mode: .ft8)
    private let cq3 = FT8Message(text: "CQ DL1XYZ JO62", mode: .ft8)
    private let tx = FT8Message(text: "K1ABC EA4IQL IN80", mode: .ft8, isTX: true)
    private let noReply = FT8Message(text: "CQ G4AAA IO91", mode: .ft8, allowsReply: false)

    private var messages: [FT8Message] { [cq1, tx, cq2, noReply, cq3] }

    func test_startsAtTheNewestMessage() {
        XCTAssertEqual(KeyboardMessageSelection.move(from: nil, in: messages, .previous), cq3.id)
        XCTAssertEqual(KeyboardMessageSelection.move(from: nil, in: messages, .next), cq3.id)
    }

    func test_skipsTransmittedAndNonReplyableMessages() {
        XCTAssertEqual(KeyboardMessageSelection.move(from: cq3.id, in: messages, .previous), cq2.id)
        XCTAssertEqual(KeyboardMessageSelection.move(from: cq2.id, in: messages, .previous), cq1.id)
        XCTAssertEqual(KeyboardMessageSelection.move(from: cq1.id, in: messages, .next), cq2.id)
    }

    func test_stopsAtBothEnds() {
        XCTAssertEqual(KeyboardMessageSelection.move(from: cq1.id, in: messages, .previous), cq1.id)
        XCTAssertEqual(KeyboardMessageSelection.move(from: cq3.id, in: messages, .next), cq3.id)
    }

    func test_restartsAtTheNewest_whenTheSelectionLeftTheList() {
        let gone = FT8Message(text: "CQ W1AW FN31", mode: .ft8)
        XCTAssertEqual(KeyboardMessageSelection.move(from: gone.id, in: messages, .previous), cq3.id)
    }

    func test_nothingToSelect_inAnEmptyOrTXOnlyList() {
        XCTAssertNil(KeyboardMessageSelection.move(from: nil, in: [], .next))
        XCTAssertNil(KeyboardMessageSelection.move(from: nil, in: [tx, noReply], .next))
    }

    func test_message_onlyReturnsSelectableMessages() {
        XCTAssertEqual(KeyboardMessageSelection.message(for: cq2.id, in: messages)?.id, cq2.id)
        XCTAssertNil(KeyboardMessageSelection.message(for: tx.id, in: messages))
        XCTAssertNil(KeyboardMessageSelection.message(for: nil, in: messages))
    }
}

// MARK: - Waterfall pointer

@MainActor
final class WaterfallPointerMenuTests: XCTestCase {

    func test_txFrequency_isRoundedToWholeHertz() {
        XCTAssertEqual(WaterfallPointerMenu.txFrequency(forHz: 1234.6, isFT4: false), 1235)
    }

    func test_txFrequency_staysInsideThePassband() {
        for isFT4 in [false, true] {
            let range = WaterfallViewModel.txFrequencyRange(isFT4: isFT4)
            XCTAssertEqual(WaterfallPointerMenu.txFrequency(forHz: 20, isFT4: isFT4), range.lowerBound.rounded())
            XCTAssertLessThanOrEqual(WaterfallPointerMenu.txFrequency(forHz: 2990, isFT4: isFT4), range.upperBound.rounded())
        }
    }
}

// MARK: - Window

final class MacWindowPolicyTests: XCTestCase {

    func test_minimumSize_onlyOnAMac() {
        XCTAssertEqual(MacWindowPolicy.minimumSize(isMac: true), MacWindowPolicy.minimumSize)
        XCTAssertNil(MacWindowPolicy.minimumSize(isMac: false))
    }

    func test_minimumSize_fitsTheSmallestMacWindowLayout() {
        XCTAssertGreaterThanOrEqual(MacWindowPolicy.minimumSize.width, 700)
        XCTAssertGreaterThanOrEqual(MacWindowPolicy.minimumSize.height, 500)
    }
}

// MARK: - Platform user property

@MainActor
final class AnalyticsPlatformTests: XCTestCase {

    func test_resolve_tellsAMacFromAnIPad() {
        XCTAssertEqual(AnalyticsPlatform.resolve(isMac: true, isPad: true), .mac)
        XCTAssertEqual(AnalyticsPlatform.resolve(isMac: false, isPad: true), .ipad)
        XCTAssertEqual(AnalyticsPlatform.resolve(isMac: false, isPad: false), .iphone)
    }

    func test_setPlatform_setsTheUserPropertyOnlyWhenItChanges() {
        let logger = MockAnalyticsLogger()
        let analytics = UsageAnalytics(logger: logger, isOptedIn: { true })

        analytics.setPlatform(.mac)
        XCTAssertEqual(logger.userProperties[AnalyticsUserProperty.platform], "mac")

        logger.reset()
        analytics.setPlatform(.mac)
        XCTAssertFalse(logger.userProperties.keys.contains(AnalyticsUserProperty.platform))

        analytics.setPlatform(.ipad)
        XCTAssertEqual(logger.userProperties[AnalyticsUserProperty.platform], "ipad")
        XCTAssertEqual(AnalyticsUserProperty.platform, "platform")
    }

    func test_setPlatform_respectsTheOptOut() {
        let logger = MockAnalyticsLogger()
        let analytics = UsageAnalytics(logger: logger, isOptedIn: { false })
        analytics.setPlatform(.mac)
        XCTAssertTrue(logger.userProperties.isEmpty)
    }
}

// MARK: - CAT on a Mac (premium)

#if canImport(FTHamPremium)
import FTHamPremium

final class CatSetupGuideTests: XCTestCase {

    func test_exampleCommand_usesTheMacSerialPortNames() {
        XCTAssertTrue(CatSetupGuide.exampleCommand(isMac: true).contains("/dev/cu."))
        XCTAssertTrue(CatSetupGuide.exampleCommand(isMac: false).contains("/dev/ttyUSB0"))
        XCTAssertTrue(CatSetupGuide.exampleCommand(isMac: true).hasPrefix("rigctld "))
    }

    func test_localHost_recognizesLoopbackSpellings() {
        XCTAssertEqual(CatSetupGuide.localHost, "127.0.0.1")
        for host in ["127.0.0.1", "localhost", " LOCALHOST ", "::1"] {
            XCTAssertTrue(CatSetupGuide.isLocalHost(host), host)
        }
        XCTAssertFalse(CatSetupGuide.isLocalHost("192.168.1.20"))
    }

    func test_useThisMac_isOfferedOnlyOnAMacPointingElsewhere() {
        XCTAssertTrue(CatSetupGuide.suggestsLocalHost(isMac: true, host: "192.168.1.20"))
        XCTAssertTrue(CatSetupGuide.suggestsLocalHost(isMac: true, host: ""))
        XCTAssertFalse(CatSetupGuide.suggestsLocalHost(isMac: true, host: "127.0.0.1"))
        XCTAssertFalse(CatSetupGuide.suggestsLocalHost(isMac: false, host: "192.168.1.20"))
    }

    func test_macInstallCommands_installHamlibAndListPorts() {
        XCTAssertTrue(CatSetupGuide.macInstallCommands.contains("brew install hamlib"))
        XCTAssertTrue(CatSetupGuide.macInstallCommands.contains("ls /dev/cu."))
    }
}
#endif

// MARK: - Slot loop and mic input fixes found on Mac

final class SlotLoopEarlyWakeTests: XCTestCase {

    private func slot(_ index: Int) -> SlotInfo {
        SlotInfo(
            startTime: Date(timeIntervalSince1970: Double(index) * 15),
            slotIndex: index,
            isEven: index % 2 == 0,
            isFT4: false
        )
    }

    func testNewSlotIsKept() {
        XCTAssertNil(SlotManager.slot(after: 10, ifNotPast: slot(11)))
    }

    func testSameSlotMovesToTheNextOne() {
        XCTAssertEqual(SlotManager.slot(after: 10, ifNotPast: slot(10)), 11)
    }

    func testOlderSlotMovesToTheNextOne() {
        XCTAssertEqual(SlotManager.slot(after: 10, ifNotPast: slot(9)), 11)
    }

    func testSlotInfoForIndexMatchesBoundary() async {
        let manager = SlotManager()
        let ft8 = await manager.slotInfo(forIndex: 7, isFT4: false)
        XCTAssertEqual(ft8.startTime.timeIntervalSince1970, 105, accuracy: 0.0001)
        XCTAssertFalse(ft8.isEven)
        let ft4 = await manager.slotInfo(forIndex: 8, isFT4: true)
        XCTAssertEqual(ft4.startTime.timeIntervalSince1970, 60, accuracy: 0.0001)
        XCTAssertTrue(ft4.isEven)
    }

    func testSlotInfoForIndexAgreesWithSlotInfoAtDate() async {
        let manager = SlotManager()
        let date = Date(timeIntervalSince1970: 1_794_742_230.2)
        let atDate = await manager.getSlotInfo(at: date, isFT4: false)
        let byIndex = await manager.slotInfo(forIndex: atDate.slotIndex, isFT4: false)
        XCTAssertEqual(atDate.startTime, byIndex.startTime)
        XCTAssertEqual(atDate.isEven, byIndex.isEven)
    }

    /// The wait must never return before the wall-clock target, otherwise the
    /// sequencer computes the same slot again and spins at the boundary.
    func testWaitDoesNotReturnBeforeTarget() async throws {
        let manager = SlotManager()
        let target = AppClock.now().addingTimeInterval(0.2)
        try await manager.wait(until: target)
        XCTAssertGreaterThanOrEqual(AppClock.now(), target)
    }
}

final class MicInputEngineRestartTests: XCTestCase {

    func testValidFormatsNeedNoRestart() {
        XCTAssertFalse(AudioManager.inputNeedsEngineRestart(
            input: (1, 48_000), output: (1, 48_000)
        ))
    }

    func testZeroChannelOutputNeedsRestart() {
        // The log showed "1 ch, 48000 Hz to 0 ch, 0 Hz" when the engine
        // started before microphone access.
        XCTAssertTrue(AudioManager.inputNeedsEngineRestart(
            input: (1, 48_000), output: (0, 0)
        ))
    }

    func testZeroChannelInputNeedsRestart() {
        XCTAssertTrue(AudioManager.inputNeedsEngineRestart(
            input: (0, 48_000), output: (1, 48_000)
        ))
    }

    func testZeroSampleRateNeedsRestart() {
        XCTAssertTrue(AudioManager.inputNeedsEngineRestart(
            input: (1, 0), output: (1, 48_000)
        ))
    }
}

final class AutoLocatorAuthorizationTests: XCTestCase {

    func testRequestsWhenNotDetermined() {
        XCTAssertTrue(FT8ViewModel.shouldRequestLocationAuthorization(autoLocator: true, status: .notDetermined))
    }

    func testDoesNotRequestWhenSwitchIsOff() {
        XCTAssertFalse(FT8ViewModel.shouldRequestLocationAuthorization(autoLocator: false, status: .notDetermined))
    }

    func testDoesNotRequestOnceDecided() {
        for status: CLAuthorizationStatus in [.denied, .restricted, .authorizedWhenInUse, .authorizedAlways] {
            XCTAssertFalse(FT8ViewModel.shouldRequestLocationAuthorization(autoLocator: true, status: status))
        }
    }
}

#if canImport(FTHamPremium)
import Network

final class CatConnectionStuckTests: XCTestCase {

    func testReadyConnects() {
        XCTAssertEqual(FTHamPremium.CatRigController.connectOutcome(for: .ready), true)
    }

    /// No rigctld listening: Network.framework reports `.waiting`, which used
    /// to leave the command and the whole CAT queue waiting forever.
    func testWaitingCountsAsFailure() {
        XCTAssertEqual(FTHamPremium.CatRigController.connectOutcome(for: .waiting(.posix(.ECONNREFUSED))), false)
    }

    func testFailedAndCancelledCountAsFailure() {
        XCTAssertEqual(FTHamPremium.CatRigController.connectOutcome(for: .failed(.posix(.EHOSTUNREACH))), false)
        XCTAssertEqual(FTHamPremium.CatRigController.connectOutcome(for: .cancelled), false)
    }

    /// The app stopped polling the rig while disconnected, so the backoff
    /// alone brings CAT back after rigctld restarts. It used to grow to 60 s.
    func testReconnectBackoffIsCappedAtTenSeconds() {
        let delays = (0..<8).map { FTHamPremium.CatRigController.reconnectDelay(afterAttempts: $0) }
        XCTAssertEqual(delays, [2, 4, 8, 10, 10, 10, 10, 10])
        XCTAssertEqual(FTHamPremium.CatRigController.maxReconnectDelay, 10)
    }

    func testReconnectBackoffClampsNegativeAttempts() {
        XCTAssertEqual(FTHamPremium.CatRigController.reconnectDelay(afterAttempts: -3), 2)
    }

    func testInProgressStatesKeepWaiting() {
        XCTAssertNil(FTHamPremium.CatRigController.connectOutcome(for: .setup))
        XCTAssertNil(FTHamPremium.CatRigController.connectOutcome(for: .preparing))
    }

    /// Nothing listens on port 1 of the loopback address, so the command must
    /// come back with an error instead of hanging. Offline, local only.
    func testCommandToClosedPortReturns() async {
        let started = Date()
        let response = await FTHamPremium.CatRigController.shared.getFrequency(host: "127.0.0.1", port: 1)
        XCTAssertFalse(response.success)
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }
}

final class CatPortFormatTests: XCTestCase {

    func testPortHasNoGroupingSeparator() {
        for id in ["en_US", "es_ES", "de_DE", "fr_FR", "it_IT"] {
            let text = CatPortFormat.style.locale(Locale(identifier: id)).format(4532)
            XCTAssertEqual(text, "4532", id)
        }
    }

    func testLargePortHasNoGroupingSeparator() {
        XCTAssertEqual(CatPortFormat.style.locale(Locale(identifier: "es_ES")).format(65_535), "65535")
    }
}
#endif

// MARK: - Mac layout

final class MacLayoutPolicyTests: XCTestCase {

    func testSidebarOnlyOnMac() {
        XCTAssertTrue(MacLayoutPolicy.usesSidebar(isMac: true))
        XCTAssertFalse(MacLayoutPolicy.usesSidebar(isMac: false))
    }

    func testDenseRowsOnlyOnMac() {
        XCTAssertEqual(MacLayoutPolicy.minListRowHeight(isMac: true), 24)
        XCTAssertNil(MacLayoutPolicy.minListRowHeight(isMac: false))
    }

    func testSidebarListsEveryTabInOrder() {
        XCTAssertEqual(AppTab.allCases.map(\.rawValue), [0, 1, 2, 3, 4])
        XCTAssertEqual(Set(AppTab.allCases.map(\.systemImage)).count, AppTab.allCases.count)
    }
}

@MainActor
final class MacTextSizeTests: XCTestCase {

    private var defaults: UserDefaults!
    private let suite = "MacTextSizeTests"

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
    }

    func testStartsAtSystemDefault() {
        let model = MacTextSize(defaults: defaults)
        XCTAssertEqual(model.size, .large)
        XCTAssertTrue(model.isDefault)
    }

    func testEnlargeShrinkAndReset() {
        let model = MacTextSize(defaults: defaults)
        model.enlarge()
        XCTAssertEqual(model.size, .xLarge)
        model.shrink(); model.shrink()
        XCTAssertEqual(model.size, .medium)
        model.reset()
        XCTAssertEqual(model.size, .large)
    }

    func testStopsAtBothEnds() {
        let model = MacTextSize(defaults: defaults)
        for _ in 0..<20 { model.enlarge() }
        XCTAssertEqual(model.size, MacTextSize.steps.last)
        XCTAssertFalse(model.canEnlarge)
        for _ in 0..<20 { model.shrink() }
        XCTAssertEqual(model.size, MacTextSize.steps.first)
        XCTAssertFalse(model.canShrink)
    }

    func testChoiceIsRemembered() {
        MacTextSize(defaults: defaults).enlarge()
        XCTAssertEqual(MacTextSize(defaults: defaults).size, .xLarge)
    }

    func testOutOfRangeStoredValueIsClamped() {
        defaults.set(99, forKey: MacTextSize.storageKey)
        XCTAssertEqual(MacTextSize(defaults: defaults).size, MacTextSize.steps.last)
    }

    // An iPad app on a Mac ignores Dynamic Type, so the size is a window
    // zoom. These failed silently before: the step changed, the text did not.

    func testEveryStepHasAZoom() {
        XCTAssertEqual(MacTextSize.scales.count, MacTextSize.steps.count)
    }

    func testDefaultStepDoesNotZoom() {
        XCTAssertEqual(MacTextSize(defaults: defaults).scale, 1)
        XCTAssertEqual(MacTextSize.scales[MacTextSize.defaultIndex], 1)
    }

    func testZoomGrowsWithEachStep() {
        for (smaller, larger) in zip(MacTextSize.scales, MacTextSize.scales.dropFirst()) {
            XCTAssertLessThan(smaller, larger)
        }
    }

    func testEnlargeZoomsIn() {
        let model = MacTextSize(defaults: defaults)
        model.enlarge()
        XCTAssertGreaterThan(model.scale, 1)
        model.reset(); model.shrink()
        XCTAssertLessThan(model.scale, 1)
    }
}

final class MacWindowZoomTests: XCTestCase {

    func testZoomedWindowLaysOutInASmallerSize() {
        let size = MacWindowZoom.layoutSize(windowSize: CGSize(width: 1300, height: 1000), scale: 1.3)
        XCTAssertEqual(size.width, 1000, accuracy: 0.01)
        XCTAssertEqual(size.height, 1000 / 1.3, accuracy: 0.01)
    }

    func testNoZoomKeepsTheWindowSize() {
        let window = CGSize(width: 1330, height: 998)
        XCTAssertEqual(MacWindowZoom.layoutSize(windowSize: window, scale: 1), window)
        XCTAssertEqual(MacWindowZoom.layoutSize(windowSize: window, scale: 0), window)
    }

    @MainActor
    func testApplyFillsTheWindowFrame() {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 1200, height: 800))
        MacWindowZoom.apply(1.2, to: window, windowSize: CGSize(width: 1200, height: 800))
        XCTAssertEqual(window.bounds.width, 1000, accuracy: 0.01)
        XCTAssertEqual(window.frame.width, 1200, accuracy: 0.01)
        XCTAssertEqual(window.frame.height, 800, accuracy: 0.01)
        XCTAssertEqual(window.frame.minX, 0, accuracy: 0.01)

        MacWindowZoom.apply(1, to: window, windowSize: CGSize(width: 1200, height: 800))
        XCTAssertEqual(window.transform, .identity)
        XCTAssertEqual(window.bounds.size, CGSize(width: 1200, height: 800))
    }
}

final class MacDetailColumnTests: XCTestCase {
    /// The detail column is set in from the sidebar's edge, so its lists and
    /// tables do not extend under the sidebar.
    func testDetailIsSetInFromTheSidebar() {
        XCTAssertGreaterThan(MacLayoutPolicy.detailLeadingInset, 0)
        XCTAssertLessThanOrEqual(MacLayoutPolicy.detailLeadingInset, 1)
    }
}

final class DefaultViewModeTests: XCTestCase {

    func testMacDefaultsToDashboard() {
        XCTAssertEqual(ViewMode.defaultMode(isMac: true), .dashboard)
    }

    /// iPhone and iPad keep the vertical default. A dashboard default on an
    /// iPad without Premium fell back to the separated view, so free iPad
    /// users who never picked a view saw a new layout after updating.
    func testIPhoneAndIPadKeepVertical() {
        XCTAssertEqual(ViewMode.defaultMode(isMac: false), .vertical)
    }
}

// MARK: - Mac round 2: dashboard, logbook table, window title

final class MacDashboardLayoutTests: XCTestCase {

    func testWaterfallGetsMostOfTheColumn() {
        let heights = MacLayoutPolicy.dashboardHeights(total: 810, spacing: 10, showsMap: true)
        XCTAssertEqual(heights.waterfall, 520)
        XCTAssertEqual(heights.map, 280)
        XCTAssertEqual(heights.waterfall + heights.map + 10, 810)
    }

    func testWithoutMapTheWaterfallTakesEverything() {
        let heights = MacLayoutPolicy.dashboardHeights(total: 600, spacing: 10, showsMap: false)
        XCTAssertEqual(heights.waterfall, 600)
        XCTAssertEqual(heights.map, 0)
    }

    func testNegativeOrTinyHeightsNeverGoBelowZero() {
        let heights = MacLayoutPolicy.dashboardHeights(total: 4, spacing: 10, showsMap: true)
        XCTAssertGreaterThanOrEqual(heights.waterfall, 0)
        XCTAssertGreaterThanOrEqual(heights.map, 0)
    }

    func testStartRXHintOnlyOnEmptyMacReceivedListWhileStopped() {
        XCTAssertTrue(MacLayoutPolicy.showsStartRXHint(isMac: true, isReceivedList: true, isReceiving: false))
        XCTAssertFalse(MacLayoutPolicy.showsStartRXHint(isMac: true, isReceivedList: true, isReceiving: true))
        XCTAssertFalse(MacLayoutPolicy.showsStartRXHint(isMac: true, isReceivedList: false, isReceiving: false))
        XCTAssertFalse(MacLayoutPolicy.showsStartRXHint(isMac: false, isReceivedList: true, isReceiving: false))
    }

    func testTXMarkerLabel() {
        XCTAssertEqual(MacLayoutPolicy.txMarkerLabel(hz: 1500, isMac: true), "TX 1500 Hz")
        XCTAssertEqual(MacLayoutPolicy.txMarkerLabel(hz: 1500, isMac: false), "1500 Hz")
    }
}

@MainActor
final class MacViewSettingsTests: XCTestCase {

    func testMapShownByDefaultAndRemembered() {
        let suite = "MacViewSettingsTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = MacViewSettings(defaults: defaults)
        XCTAssertTrue(settings.showsDashboardMap)
        settings.showsDashboardMap = false
        XCTAssertFalse(MacViewSettings(defaults: defaults).showsDashboardMap)
    }
}

final class MacWindowTitleTests: XCTestCase {

    func testBandModeAndFrequency() {
        XCTAssertEqual(
            MacWindowTitle.title(band: .band20m, isFT4: false, dialHz: 14_074_000),
            "FT Ham · 20m FT8 · 14.074 MHz"
        )
        XCTAssertEqual(
            MacWindowTitle.title(band: .band40m, isFT4: true, dialHz: 7_047_500),
            "FT Ham · 40m FT4 · 7.048 MHz"
        )
    }

    func testCustomBandShowsOnlyModeAndFrequency() {
        XCTAssertEqual(
            MacWindowTitle.title(band: .custom, isFT4: false, dialHz: 14_080_000),
            "FT Ham · FT8 · 14.080 MHz"
        )
    }

    func testNoFrequency() {
        XCTAssertEqual(MacWindowTitle.title(band: .band10m, isFT4: false, dialHz: nil), "FT Ham · 10m FT8")
    }
}

final class LogbookTableSortTests: XCTestCase {

    func testBandsSortByWavelength() {
        let bands = ["10m", "160m", "20m", "70cm", "2m", "6m", "1.25m", "CB/11m"]
        let sorted = bands.sorted { LogEntry.wavelengthMeters($0) < LogEntry.wavelengthMeters($1) }
        XCTAssertEqual(sorted, ["70cm", "1.25m", "2m", "6m", "10m", "20m", "160m", "CB/11m"])
    }

    func testFrequencyText() {
        XCTAssertEqual(LogbookTableView.frequencyText(14_075_500), "14.075500")
        XCTAssertEqual(LogbookTableView.frequencyText(nil), "–")
        XCTAssertEqual(LogbookTableView.frequencyText(0), "–")
    }
}

final class KeyboardSelectionLazyIndexTests: XCTestCase {

    /// The previous message must be the previous selectable one, not the row
    /// just above it in the full list (a TX or no-reply message).
    func testPreviousSkipsRowsThatCannotBeSelected() {
        let a = FT8Message(text: "CQ EA4IQL IN80", mode: .ft8)
        let tx = FT8Message(text: "K1ABC EA4IQL IN80", mode: .ft8, isTX: true)
        let b = FT8Message(text: "CQ K1ABC FN42", mode: .ft8)
        XCTAssertEqual(KeyboardMessageSelection.move(from: b.id, in: [a, tx, b], .previous), a.id)
        XCTAssertEqual(KeyboardMessageSelection.move(from: a.id, in: [a, tx, b], .next), b.id)
    }
}

final class DashboardFallbackTests: XCTestCase {

    func testMacFallsBackToTheWideVerticalView() {
        XCTAssertEqual(ViewMode.dashboardFallback(isMac: true), .vertical)
    }

    func testIPadKeepsTheSeparatedFallback() {
        XCTAssertEqual(ViewMode.dashboardFallback(isMac: false), .separated)
    }
}

// MARK: - Sidebar, waterfall safe area, silent mic tap

final class MacSidebarVisibilityTests: XCTestCase {

    func testStoredChoiceMapsToSplitVisibility() {
        XCTAssertEqual(MacLayoutPolicy.splitVisibility(showsSidebar: true), .all)
        XCTAssertEqual(MacLayoutPolicy.splitVisibility(showsSidebar: false), .detailOnly)
    }

    func testCollapsingTheSidebarIsStored() {
        XCTAssertFalse(MacLayoutPolicy.showsSidebar(for: .detailOnly))
        XCTAssertTrue(MacLayoutPolicy.showsSidebar(for: .all))
        XCTAssertTrue(MacLayoutPolicy.showsSidebar(for: .doubleColumn))
    }

    @MainActor
    func testSidebarShownByDefaultAndRemembered() {
        let suite = "MacSidebarVisibilityTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = MacViewSettings(defaults: defaults)
        XCTAssertTrue(settings.showsSidebar)
        settings.showsSidebar = false
        XCTAssertFalse(MacViewSettings(defaults: defaults).showsSidebar)
    }
}

final class MacWaterfallSafeAreaTests: XCTestCase {

    /// The waterfall ran under the floating sidebar on a Mac.
    func testMacKeepsTheWaterfallInsideTheSafeArea() {
        XCTAssertEqual(FullScreenWaterfallView.waterfallEdges(isLandscape: true, isMac: true), [])
        XCTAssertEqual(FullScreenWaterfallView.waterfallEdges(isLandscape: false, isMac: true), [])
    }

    func testIPhoneAndIPadKeepEdgeToEdgeWaterfall() {
        XCTAssertEqual(FullScreenWaterfallView.waterfallEdges(isLandscape: true), [.top, .leading, .trailing])
        XCTAssertEqual(FullScreenWaterfallView.waterfallEdges(isLandscape: false), [.leading, .trailing])
    }
}

final class SilentMicTapTests: XCTestCase {

    /// The waterfall stayed black: the tap was installed but no buffer came.
    func testSilentTapWhileListeningNeedsRestart() {
        XCTAssertTrue(AudioManager.silentTapNeedsRestart(isListening: true, wantsMicInput: true, buffers: 0))
    }

    func testTapThatDeliversAudioIsLeftAlone() {
        XCTAssertFalse(AudioManager.silentTapNeedsRestart(isListening: true, wantsMicInput: true, buffers: 5))
    }

    func testStoppedInputIsLeftAlone() {
        XCTAssertFalse(AudioManager.silentTapNeedsRestart(isListening: false, wantsMicInput: true, buffers: 0))
        XCTAssertFalse(AudioManager.silentTapNeedsRestart(isListening: true, wantsMicInput: false, buffers: 0))
    }
}

final class WaterfallButtonBarPaddingTests: XCTestCase {

    func testMacGivesTheButtonsRoomAboveAndBelow() {
        let padding = MacLayoutPolicy.buttonBarPadding(isMac: true)
        XCTAssertEqual(padding.top, 12)
        XCTAssertEqual(padding.bottom, 12)
    }

    func testIPhoneAndIPadKeepTheirPadding() {
        let padding = MacLayoutPolicy.buttonBarPadding(isMac: false)
        XCTAssertEqual(padding.top, 0)
        XCTAssertEqual(padding.bottom, 4)
    }
}

// MARK: - Audio input choice, mic tap check, map location access

final class AudioInputPreferenceTests: XCTestCase {

    func testStoredInputIsUsedWhenPluggedIn() {
        XCTAssertEqual(AudioInputPreference.resolve(stored: "usb-1", available: ["mic", "usb-1"]), "usb-1")
    }

    func testUnpluggedInputFallsBackToTheSystemChoice() {
        XCTAssertNil(AudioInputPreference.resolve(stored: "usb-1", available: ["mic"]))
    }

    func testNoChoiceMeansTheSystemChoice() {
        XCTAssertNil(AudioInputPreference.resolve(stored: nil, available: ["mic"]))
    }

    func testChoiceIsStoredAndCleared() {
        let suite = "AudioInputPreferenceTests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        AudioInputPreference.store("usb-1", defaults: defaults)
        XCTAssertEqual(AudioInputPreference.storedUID(defaults: defaults), "usb-1")
        AudioInputPreference.store(nil, defaults: defaults)
        XCTAssertNil(AudioInputPreference.storedUID(defaults: defaults))
    }
}

final class MicTapHealthTests: XCTestCase {

    func testNoBuffers() {
        let text = AudioManager.tapHealthDescription(buffers: 0, peak: 0, recordPermission: "granted", inputName: "MacBook Pro Microphone")
        XCTAssertTrue(text.contains("no buffers"), text)
    }

    /// macOS feeds zeros when microphone access is off for the app.
    func testOnlySilence() {
        let text = AudioManager.tapHealthDescription(buffers: 40, peak: 0, recordPermission: "denied", inputName: nil)
        XCTAssertTrue(text.contains("only silence"), text)
        XCTAssertTrue(text.contains("input none"), text)
    }

    func testAudioArriving() {
        let text = AudioManager.tapHealthDescription(buffers: 40, peak: 0.02, recordPermission: "granted", inputName: "USB Audio CODEC")
        XCTAssertTrue(text.contains("audio arriving"), text)
        XCTAssertTrue(text.contains("USB Audio CODEC"), text)
    }
}

final class MapLocationAccessTests: XCTestCase {

    func testDeniedAndRestrictedNeedSettings() {
        XCTAssertTrue(MapLocationAccess.needsSettings(.denied))
        XCTAssertTrue(MapLocationAccess.needsSettings(.restricted))
        XCTAssertFalse(MapLocationAccess.needsSettings(.notDetermined))
        XCTAssertFalse(MapLocationAccess.needsSettings(.authorizedWhenInUse))
    }

    func testMacSkipsHeadingMode() {
        XCTAssertEqual(MapLocationAccess.nextTrackingMode(after: .none, hasCompass: false), .follow)
        XCTAssertEqual(MapLocationAccess.nextTrackingMode(after: .follow, hasCompass: false), .none)
    }

    func testIPhoneCyclesThroughHeading() {
        XCTAssertEqual(MapLocationAccess.nextTrackingMode(after: .follow, hasCompass: true), .followWithHeading)
        XCTAssertEqual(MapLocationAccess.nextTrackingMode(after: .followWithHeading, hasCompass: true), .none)
    }

    func testSettingsURLs() {
        XCTAssertEqual(MapLocationAccess.settingsURL(isMac: true)?.scheme, "x-apple.systempreferences")
        XCTAssertEqual(MapLocationAccess.settingsURL(isMac: false)?.absoluteString, UIApplication.openSettingsURLString)
    }
}

// MARK: - Microphone access at RX start

final class MicrophonePermissionTests: XCTestCase {

    /// The Mac log showed "mic permission undetermined": nothing had asked,
    /// so the input stayed silent and the waterfall black.
    func testUndeterminedAsks() {
        XCTAssertEqual(MicrophonePermission.action(for: .undetermined), .ask)
    }

    func testDeniedExplainsSettings() {
        XCTAssertEqual(MicrophonePermission.action(for: .denied), .explainSettings)
    }

    func testGrantedProceeds() {
        XCTAssertEqual(MicrophonePermission.action(for: .granted), .proceed)
    }

    func testSettingsURLs() {
        XCTAssertEqual(MicrophonePermission.settingsURL(isMac: true)?.absoluteString,
                       "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        XCTAssertEqual(MicrophonePermission.settingsURL(isMac: false)?.absoluteString, UIApplication.openSettingsURLString)
    }

    func testHelpMenuOpensGettingStarted() {
        XCTAssertEqual(MacViewCommands.helpURL.host, "ftham.turrion.dev")
    }
}

final class DeferredMacAudioTests: XCTestCase {

    /// Opening the input before asking made macOS refuse without a prompt.
    func testMacWaitsForTheMicrophoneDecision() {
        XCTAssertTrue(AudioManager.deferAudioUntilMicrophoneDecision(isMac: true, permission: .undetermined))
    }

    func testMacStartsAtLaunchOnceDecided() {
        XCTAssertFalse(AudioManager.deferAudioUntilMicrophoneDecision(isMac: true, permission: .granted))
        XCTAssertFalse(AudioManager.deferAudioUntilMicrophoneDecision(isMac: true, permission: .denied))
    }

    func testIPhoneAndIPadKeepStartingAtLaunch() {
        XCTAssertFalse(AudioManager.deferAudioUntilMicrophoneDecision(isMac: false, permission: .undetermined))
    }
}

// MARK: - Mic tap order

/// On a Mac the mic tap must be on the input node before the engine starts.
/// A tap added to a running engine installed and never got a buffer, so the
/// waterfall stayed on "Waiting for audio data".
final class MacMicTapOrderTests: XCTestCase {
    func testMacInstallsTapBeforeEngineStart() {
        XCTAssertTrue(AudioManager.installsTapBeforeEngineStart(isMac: true))
    }

    func testIPhoneAndIPadKeepStartingTheEngineFirst() {
        XCTAssertFalse(AudioManager.installsTapBeforeEngineStart(isMac: false))
    }
}

// MARK: - CAT polling while disconnected

/// A frequency poll every 2 s with no connection only opened more failing
/// connections. The controller reconnects by itself.
final class CatPollingPolicyTests: XCTestCase {
    private func shouldPoll(enabled: Bool = true, sync: Bool = true, tx: Bool = false, connected: Bool = true) -> Bool {
        FT8ViewModel.shouldPollCatFrequency(
            isEnabled: enabled, syncsFrequency: sync, isTransmitting: tx, isConnected: connected
        )
    }

    func testPollsWhenConnected() {
        XCTAssertTrue(shouldPoll())
    }

    func testDoesNotPollWhileDisconnected() {
        XCTAssertFalse(shouldPoll(connected: false))
    }

    func testDoesNotPollWhenOffOrTransmitting() {
        XCTAssertFalse(shouldPoll(enabled: false))
        XCTAssertFalse(shouldPoll(sync: false))
        XCTAssertFalse(shouldPoll(tx: true))
    }
}

// MARK: - Usage analytics for the Mac options and the audio input

@MainActor
final class MacUsageAnalyticsTests: XCTestCase {
    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!
    private var defaults: UserDefaults!
    private let suiteName = "MacUsageAnalyticsTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suiteName)
        defaults = UserDefaults(suiteName: suiteName)!
        logger = MockAnalyticsLogger()
        analytics = UsageAnalytics(logger: logger, isOptedIn: { true }, defaults: defaults)
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = nil
        logger = nil
        defaults = nil
        super.tearDown()
    }

    private func context(isMac: Bool) -> FeatureStateCollector.Context {
        FeatureStateCollector.Context(
            isPremium: true,
            isFlagEnabled: { _ in true },
            hasQRZKey: false,
            hasLoTWCertificate: false,
            hasEQSLCredentials: false,
            isMac: isMac
        )
    }

    func testSourcesAreClosedSets() {
        XCTAssertEqual(MacUsageSource.visibility(true), "shown")
        XCTAssertEqual(MacUsageSource.visibility(false), "hidden")
        XCTAssertEqual(MacUsageSource.textSize(index: 3), "step_3")
        XCTAssertEqual(MacUsageSource.textSize(index: 99), "step_9")
        XCTAssertEqual(MacUsageSource.audioInput(uid: nil), "automatic")
    }

    func testAudioInputSourceNeverCarriesTheDeviceIdentifier() {
        XCTAssertEqual(MacUsageSource.audioInput(uid: "AppleUSBAudioEngine:Vendor:Radio:1234"), "chosen")
    }

    func testActionsAreSentWithFeatureAndSource() {
        analytics.recordAction(.macSidebar, .selected, source: MacUsageSource.visibility(false))
        analytics.recordAction(.macTextSize, .selected, source: MacUsageSource.textSize(index: 5))
        analytics.recordAction(.audioInput, .selected, source: MacUsageSource.audioInput(uid: "x"))
        analytics.recordActionOncePerSession(.macLogbookTable, .opened)
        analytics.recordActionOncePerSession(.macLogbookTable, .opened)

        let actions = logger.events(named: UsageAnalyticsEvent.Name.featureAction)
        XCTAssertEqual(actions.count, 4)
        XCTAssertEqual(actions[0].string(AnalyticsParam.feature), "mac_sidebar")
        XCTAssertEqual(actions[0].string(AnalyticsParam.source), "hidden")
        XCTAssertEqual(actions[1].string(AnalyticsParam.feature), "mac_text_size")
        XCTAssertEqual(actions[2].string(AnalyticsParam.source), "chosen")
        XCTAssertEqual(actions[3].string(AnalyticsParam.feature), "mac_logbook_table")
    }

    func testMacWindowStatesAreReportedOnlyOnAMac() {
        let onMac = FeatureStateCollector.states(defaults: defaults, context: context(isMac: true))
        XCTAssertEqual(onMac[.macSidebar], .on)
        XCTAssertEqual(onMac[.macDashboardMap], .on)

        let elsewhere = FeatureStateCollector.states(defaults: defaults, context: context(isMac: false))
        XCTAssertNil(elsewhere[.macSidebar])
        XCTAssertNil(elsewhere[.macDashboardMap])
    }

    func testHiddenSidebarIsReportedOff() {
        defaults.set(false, forKey: MacViewSettings.showsSidebarKey)
        let states = FeatureStateCollector.states(defaults: defaults, context: context(isMac: true))
        XCTAssertEqual(states[.macSidebar], .off)
    }

    func testAudioInputStateFollowsTheStoredChoice() {
        XCTAssertEqual(FeatureStateCollector.states(defaults: defaults, context: context(isMac: false))[.audioInput], .off)
        defaults.set("some-uid", forKey: AudioInputPreference.storageKey)
        XCTAssertEqual(FeatureStateCollector.states(defaults: defaults, context: context(isMac: false))[.audioInput], .on)
    }
}

// MARK: - Logbook table insights

final class LogbookInsightsTests: XCTestCase {
    private func entry(
        _ callsign: String,
        grid: String = "",
        country: String? = nil,
        daysAgo: Double = 0,
        now: Date = LogbookInsightsTests.now
    ) -> LogEntry {
        LogEntry(
            callsign: callsign, grid: grid, date: now.addingTimeInterval(-daysAgo * 86_400),
            frequencyHz: 14_074_000, mode: "FT8", band: "20m", rstSent: "-05", rstRcvd: "-10",
            stationCallsign: nil, cqModifier: nil, mySigInfo: nil, country: country, flag: nil
        )
    }

    /// Noon UTC, so "today" does not flip with the time zone of the test run.
    static let now = Date(timeIntervalSince1970: 1_794_830_400)

    func testFirstsMarkTheEarliestQSOOfEachCountryAndGrid() {
        let old = entry("K1ABC", grid: "FN31", country: "United States", daysAgo: 3)
        let later = entry("W2XYZ", grid: "FN31pr", country: "United States", daysAgo: 1)
        let other = entry("JA1HIJ", grid: "PM95", country: "Japan", daysAgo: 2)

        let firsts = LogbookInsights.firsts(in: [later, other, old])

        XCTAssertEqual(firsts.dxcc, [old.id, other.id])
        XCTAssertEqual(firsts.grids, [old.id, other.id])
        XCTAssertEqual(firsts.status(for: old.id), [.dxcc, .grid])
        XCTAssertEqual(firsts.status(for: later.id), [])
    }

    func testFirstsIgnoreMissingCountryAndGrid() {
        let bare = entry("EA4IQL", grid: "", country: nil)
        let firsts = LogbookInsights.firsts(in: [bare])
        XCTAssertTrue(firsts.dxcc.isEmpty)
        XCTAssertTrue(firsts.grids.isEmpty)
    }

    func testGridSquareUsesFourCharacters() {
        XCTAssertEqual(LogbookInsights.gridSquare("in70wr"), "IN70")
        XCTAssertEqual(LogbookInsights.gridSquare(" JN48 "), "JN48")
        XCTAssertNil(LogbookInsights.gridSquare("IN"))
        XCTAssertNil(LogbookInsights.gridSquare(""))
    }

    func testSummaryCountsTotalsAndToday() {
        let all = [
            entry("K1ABC", grid: "FN31", country: "United States", daysAgo: 0),
            entry("W2XYZ", grid: "FN31", country: "United States", daysAgo: 2),
            entry("JA1HIJ", grid: "PM95", country: "Japan", daysAgo: 5),
            entry("EA4IQL", grid: "", country: nil, daysAgo: 0)
        ]
        let summary = LogbookInsights.summary(all: all, shown: 2, now: Self.now)
        XCTAssertEqual(summary, .init(total: 4, shown: 2, countries: 2, grids: 2, today: 2))
    }

    func testQRZURLEncodesTheCallsign() {
        XCTAssertEqual(LogbookInsights.qrzURL(callsign: "ea4iql")?.absoluteString, "https://www.qrz.com/db/EA4IQL")
        XCTAssertEqual(LogbookInsights.qrzURL(callsign: "EA4IQL/P")?.absoluteString, "https://www.qrz.com/db/EA4IQL%2FP")
        XCTAssertNil(LogbookInsights.qrzURL(callsign: "  "))
    }

    func testDragCarriesTheSelectionOnlyWhenTheRowIsPartOfIt() {
        let a = entry("K1ABC"), b = entry("W2XYZ"), c = entry("JA1HIJ")
        let entries = [a, b, c]

        XCTAssertEqual(
            LogbookInsights.dragEntries(dragged: a, selection: [a.id, b.id], entries: entries).map(\.id),
            [a.id, b.id]
        )
        XCTAssertEqual(
            LogbookInsights.dragEntries(dragged: c, selection: [a.id, b.id], entries: entries).map(\.id),
            [c.id]
        )
        XCTAssertEqual(LogbookInsights.dragEntries(dragged: a, selection: [], entries: entries).map(\.id), [a.id])
    }

    func testUsageSourcesAreClosedSets() {
        XCTAssertEqual(LogbookInsights.UsageSource.time(local: true), "time_local")
        XCTAssertEqual(LogbookInsights.UsageSource.time(local: false), "time_utc")
        XCTAssertEqual(LogbookInsights.UsageSource.details(shown: true), "details_shown")
        XCTAssertEqual(LogbookInsights.UsageSource.details(shown: false), "details_hidden")
    }

    func testTableDateLeavesOutTheUTCSuffix() {
        let date = Date(timeIntervalSince1970: 1_794_830_400)
        XCTAssertEqual(LogbookInsights.timeText(date, local: false), "12:00:00")
        XCTAssertFalse(LogbookInsights.timeText(date, local: true).contains("UTC"))
    }

    /// The expanded row on iPhone and iPad shows the map only for a QSO
    /// with a grid that can be placed.
    func testMapIsOfferedOnlyForAValidGrid() {
        XCTAssertTrue(LogbookDetailPanel.hasMap(entry("K1ABC", grid: "FN31")))
        XCTAssertFalse(LogbookDetailPanel.hasMap(entry("K1ABC", grid: "")))
        XCTAssertFalse(LogbookDetailPanel.hasMap(entry("K1ABC", grid: "ZZ")))
    }

    func testDetailPanelWidthStaysInsideItsLimits() {
        XCTAssertEqual(LogbookInsights.detailPanelWidth(420, available: 1600), 420)
        XCTAssertEqual(LogbookInsights.detailPanelWidth(100, available: 1600), LogbookInsights.minDetailPanelWidth)
        // A narrow window still gets the minimum.
        XCTAssertEqual(LogbookInsights.detailPanelWidth(420, available: 300), LogbookInsights.minDetailPanelWidth)
    }

    /// The panel stops where the table would go below the minimum width of
    /// its columns.
    func testDetailPanelNeverSqueezesTheTableBelowItsMinimum() {
        let available: CGFloat = 1600
        let widest = LogbookInsights.detailPanelWidth(5000, available: available)
        XCTAssertEqual(
            available - widest - LogbookInsights.resizeHandleWidth,
            LogbookInsights.minTableWidth,
            accuracy: 0.5
        )
        XCTAssertEqual(LogbookInsights.minTableWidth, 1022)
    }

    /// A narrow table keeps its columns' minimum width and scrolls
    /// sideways. It was cut on both sides before.
    func testNarrowTableScrollsInsteadOfBeingCut() {
        XCTAssertEqual(LogbookInsights.tableContentWidth(available: 700), LogbookInsights.minTableWidth)
    }

    func testWideTableFillsTheRoom() {
        XCTAssertEqual(LogbookInsights.tableContentWidth(available: 1400), 1400)
    }

    func testDetailPanelPlacesAValidGridOnTheMap() {
        let coordinate = LogbookDetailPanel.coordinate(of: "IN70")
        XCTAssertNotNil(coordinate)
        XCTAssertEqual(coordinate?.latitude ?? 0, 40.5, accuracy: 0.6)
        XCTAssertNil(LogbookDetailPanel.coordinate(of: ""))
    }
}


// MARK: - Mouse wheel zoom on the map

final class MapWheelZoomTests: XCTestCase {
    func testWheelUpZoomsIn() {
        XCTAssertLessThan(GridMapView.wheelZoomDistance(1_000_000, wheelDelta: 20), 1_000_000)
    }

    func testWheelDownZoomsOut() {
        XCTAssertGreaterThan(GridMapView.wheelZoomDistance(1_000_000, wheelDelta: -20), 1_000_000)
    }

    func testZoomButtonsHalveOrDoubleTheDistance() {
        XCTAssertEqual(GridMapView.steppedZoomDistance(1_000_000, zoomIn: true), 500_000)
        XCTAssertEqual(GridMapView.steppedZoomDistance(1_000_000, zoomIn: false), 2_000_000)
        XCTAssertEqual(GridMapView.steppedZoomDistance(30_000_000, zoomIn: false), 40_000_000)
    }

    func testOptionDragTurnsTheHeadingWithinACircle() {
        XCTAssertEqual(GridMapView.rotatedHeading(10, dragDelta: 40), 350)
        XCTAssertEqual(GridMapView.rotatedHeading(350, dragDelta: -40), 10)
        XCTAssertEqual(GridMapView.rotatedHeading(90, dragDelta: 0), 90)
    }

    func testEachZoomPressIsNew() {
        XCTAssertNotEqual(MapZoomStep(zoomIn: true), MapZoomStep(zoomIn: true))
    }

    /// A Magic Mouse and a trackpad scroll continuously. Only the mouse
    /// wheel zoomed before.
    func testEveryKindOfScrollingZooms() {
        XCTAssertTrue(GridMapView.zoomScrollTypes.contains(.discrete))
        XCTAssertTrue(GridMapView.zoomScrollTypes.contains(.continuous))
    }

    func testZoomStaysBetweenStreetAndWholeEarth() {
        XCTAssertEqual(GridMapView.wheelZoomDistance(600, wheelDelta: 10_000), 500)
        XCTAssertEqual(GridMapView.wheelZoomDistance(30_000_000, wheelDelta: -10_000), 40_000_000)
    }
}
