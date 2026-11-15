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
