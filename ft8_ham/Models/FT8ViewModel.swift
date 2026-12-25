//
//  FT8ViewModel.swift
//  ft_ham
//
//  Created by Pablo Turrion on 10/11/25.
//

import Accelerate
import Combine
import CoreLocation
import Foundation
import SwiftUI
import os.signpost
import os.lock
import UserNotifications

// MARK: - Performance Monitoring
private let performanceLog = OSLog(subsystem: "com.ft8ham.app", category: "Performance")

// MARK: - ViewModel
@MainActor
final class FT8ViewModel: NSObject, ObservableObject, AVAudioPlayerDelegate, @preconcurrency CLLocationManagerDelegate {
    
    // MARK: - Location Manager
    private let locationManager = CLLocationManager()
    private var lastUserLocator: String?
    
    // MARK: - Constants
    internal enum Constants {
        static let sampleRate: Double = 12000
        /// Raw `audioError` when the FT8 engine returns no TX audio. Matches the
        /// `.txAudio` prefix in `AudioErrorToastText`, so the user sees a toast.
        static let audioGenerationFailedMessage = "Failed to generate audio"
        /// Microphone tap size in hardware-rate frames.
        static let waterfallFFTSize = 2048
        /// Columns of the waterfall image; the monitor's ~900 bins map onto them.
        static let waterfallImageWidth = 1024
        static let waterfallRows = 1200
        static let throttleInterval = 150
        /// Upper bound for the decoded-message list. Without it the list grows
        /// ~40 rows per FT8 slot for the whole session and every filter/body
        /// pass over it gets slower; the oldest rows are dropped past this.
        static let maxReceivedMessages = 2000
        static let modeTransitionDelay: UInt64 = 200_000_000
        static let driftThreshold = 0.01
        
        static let ft8SignalDuration: Double = 12.6
        static let ft4SignalDuration: Double = 4.5

        // Maximum allowed TX start offset (seconds) from slot start.
        // Values chosen to preserve effective SNR
        static let ft8MaxStartOffset: Double = 2.4
        static let ft4MaxStartOffset: Double = 0.8
        
        static let ft8DecodeMargin: Double = 0.2
        static let ft4DecodeMargin: Double = 0.1
        
        static let txSafetyOffset: Double = 0.05
    }
    
    // MARK: - Environment (centralized)
    private let environment: AppEnvironment
    
    // Convenience accessors for backward compatibility
    private var isPreview: Bool { environment.isPreview }
    internal var isRunningTests: Bool { environment.isUnitTest }

    
    // MARK: - Dependencies (injectable for testing)
    internal let messageComposer: FT8MessageComposer
    let audioManager: AudioManaging
    internal let slotManager: SlotManager
    internal let engine: MessageDecoding
    internal let messageProcessor: MessageProcessor
    internal let logbookManager: LogbookManaging
    internal let timeProvider: TimeProviding
    
    let waterfallVM: WaterfallViewModel
    /// Streaming spectrogram of the current slot. Fed from the audio tap; the
    /// waterfall draws its rows and the sequencer decodes it at slot end.
    let slotMonitor: FT8SlotMonitor

    /// Lightweight state observed by the app root / `ContentView` so they do not
    /// have to observe this whole object. See `RootUIState`.
    let rootState = RootUIState()
    /// State for the QSO-log confirmation alert (observed by the root modifier).
    let logPrompt = QSOLogPrompt()
    
    // MARK: - State Management
    internal var cancellables = Set<AnyCancellable>()
    
    // MARK: - Sequencer Task (Single Heartbeat)
    var sequencerTask: Task<Void, Never>?
    var isSequencerRunning = false
    // progressTimerCancellable moved to ProgressViewModel
    internal var isHarvestingRX = false

    
    var lastTransmittedSlotIndex: Int?
    /// When the last transmission started. The PSK Reporter dashboard
    /// refreshes more often for a while after it.
    var lastTransmissionDate: Date?
    var pendingTXMessageVersion: Int = 0
    var lastHandledTXMessageVersion: Int = 0
    
    private var hasLoadedLogbook = false
    
    // MARK: - TX Retry Control (Added)
    
    var currentTXRetryCount: Int = 0
    var lastTXVersionRetried: Int?
    
    // MARK: - QSO Manager
    @Published private(set) var qsoManager = QSOStatusManager()
    internal var activeTXMessage: FT8Message?
    /// Set while the audio in flight is a free-text message, so the QSO
    /// state machine is not advanced when it finishes.
    internal var activeTXIsFreeText = false
    /// The app's state, which decides whether TX audio can start and how a late
    /// slot is logged. Tests replace it because the test host's real state
    /// changes between runs.
    internal var applicationState: () -> UIApplication.State = { UIApplication.shared.applicationState }
    /// Whether TX audio may start while the app is in the background. Only a
    /// Mac keeps the audio engine running there. Tests replace it.
    internal var keepsRadioRunningInBackground: @MainActor () -> Bool = { BackgroundOperationPolicy.current }
    /// Holds off App Nap and idle sleep on a Mac while RX or TX runs.
    /// Tests replace it.
    @MainActor internal lazy var systemActivity = SystemActivityAssertion()
    /// Set once the "built-in microphone" warning has been shown.
    internal var hasWarnedAboutMacAudioInput = false

    // MARK: - Free-text TX loop
    /// Transmit `freeTextMessage` on every my-turn slot until stopped.
    @Published var freeTextLoopActive = false
    @AppStorage("freeTextMessage") var freeTextMessage: String = ""
    
    // MARK: - Loggers
    let rxLogger = AppLogger(category: "RX")
    let txLogger = AppLogger(category: "TX")
    internal let appLogger = AppLogger(category: "APP")

    /// Plays the "calling you" alerts. Replaced by a mock in tests.
    internal var callAlerter: any CallAlerting = CallAlertService()
    /// Limits watched-station alerts to one per station every few minutes.
    internal var watchAlertThrottle = WatchAlertThrottle()
    /// Parsed `watchedCallsignsStorage`, rebuilt only when the string changes.
    internal var watchListCache = (storage: "", list: WatchList())
    /// Keeps a repeating audio error from showing the same toast every slot.
    internal var audioErrorToastThrottle = RepeatThrottle(interval: 10)

    // MARK: - CAT (uses protocol-based dependency injection)
    internal let catController = PremiumFeatures.catController
    internal var catFrequencyUpdateWorkItem: DispatchWorkItem?
    internal var catPollingTimer: Timer?
    /// Tracks the in-flight poll Task so we can cancel-and-replace when a new timer tick fires
    /// before the previous getFrequency() call has returned (BUG 3).
    internal var catPollingTask: Task<Void, Never>?
    /// Set to true while applying a radio-polled frequency update to suppress re-sending it back
    internal var isCatPollingUpdate = false
    /// Timestamp of the last frequency we sent to the radio (used to suppress polling echo)
    internal var lastCatSendDate: Date?

    // MARK: - CAT status (surfaced in the UI)
    /// Live rigctld connection state, mirrored from the CAT controller.
    @Published var catConnected: Bool = false
    /// Most recent CAT error message (PTT/frequency/poll), nil when healthy.
    @Published var catLastError: String?
    /// False once a CAT operation has failed; cleared on the next success.
    @Published var catStatusOK: Bool = true
    /// Guards the one-time PTT-failure toast so it fires at most once until PTT
    /// keying next succeeds (a later break re-notifies), not on every TX slot.
    internal var catPTTFailureNotified: Bool = false


    // MARK: - Published Properties
    @Published var decodedMessage: FT8Message?
    @Published var receivedMessages: [FT8Message] = []
    /// The received message picked with the keyboard (Option-Up/Down),
    /// replied to with Command-Return. See `KeyboardMessageSelection`.
    @Published var keyboardSelectedMessageID: UUID?
    @Published var transmittedMessages: [FT8Message] = []
    @Published var qsoList: [LogEntry] = [] {
        didSet { qsoListRevision &+= 1 }
    }
    /// Changes on every change to `qsoList`, editing a QSO in place included.
    /// Views that cache a filtered copy of the logbook refresh on it. Count or
    /// first-ID checks miss an edit, which left the old values on screen.
    private(set) var qsoListRevision = 0
    @Published var audioError: String?
    @Published var adifURL: URL?
    @Published var logbookLoadError: String?
    
    @Published var isListening = false
    @Published var isTransmitting = false {
        didSet {
            guard isTransmitting != oldValue else { return }
            // The waterfall greys out the rows we spend transmitting and
            // marks the slot as ours.
            waterfallVM.setTransmitting(isTransmitting)
        }
    }
    @Published var transmitLoopActive = false
    /// Forwarded to `rootState` so only the root toast host observes it.
    var toast: ToastMessage? {
        get { rootState.toast }
        set { rootState.toast = newValue }
    }
    var wasSequencerRunningBeforeBackground = false
    @Published var wavURL: URL?
    
    @Published var isReadyForTX = false
    @MainActor
    private var readyForTXContinuation: CheckedContinuation<Void, Never>?
    
    // MARK: - Worked Locators & Countries
    internal var workedLocatorsSet: Set<String> = []
    @Published var workedLocators: [String] = [] {
        didSet { workedLocatorsSet = Set(workedLocators) }
    }
    
    internal var workedCountryPairsSet: Set<CountryPair> = []

    @Published var workedCountryPairs: [CountryPair] = [] {
        didSet { workedCountryPairsSet = Set(workedCountryPairs) }
    }

    /// Uppercased set of every callsign in the logbook, rebuilt from qsoList.
    /// Backs O(1) "have I worked this station?" lookups for new-callsign
    /// highlighting and the auto-CQ-reply check.
    @Published var workedCallsigns: Set<String> = []

    /// Band/mode-aware lookup tables (callsign, grid, country) rebuilt from
    /// qsoList. Backs the "Needed" decode filter and the NEW GRID / NEW DXCC
    /// badges.
    @Published var workedIndex = WorkedIndex()

    
    // MARK: - QSO State (delegated to QSOStatusManager - single source of truth)
    var dxCallsign: String {
        get { qsoManager.lockedDXCallsign }
        set { qsoManager.lockedDXCallsign = newValue }
    }
    
    var dxLocator: String {
        get { qsoManager.lockedDXLocator }
        set { qsoManager.lockedDXLocator = newValue }
    }
    
    var lastReceivedSNR: Double {
        get { Double(qsoManager.lastReceivedSNR) }
        set { 
            guard newValue.isFinite else {
                appLogger.warning("Attempting to set lastReceivedSNR to non-finite value: \(newValue)")
                return
            }
            qsoManager.lastReceivedSNR = Int(newValue.rounded())
        }
    }
    
    var lastSentSNR: Double {
        get { Double(qsoManager.lastSentSNR) }
        set {
            guard newValue.isFinite else {
                appLogger.warning("Attempting to set lastSentSNR to non-finite value: \(newValue)")
                return
            }
            qsoManager.lastSentSNR = Int(newValue.rounded())
        }
    }
    
    
    @Published var allMessages: [String] = [""]
    @Published var selectedMessageIndex: Int? = 0 {
        didSet {
            if oldValue != selectedMessageIndex {
                appLogger.debug("selectedMessageIndex changed: \(String(describing: oldValue)) → \(String(describing: selectedMessageIndex))")
            }
        }
    }
    // cycleProgress moved to ProgressViewModel for CPU optimization

    // MARK: - Message Caching
    internal var cachedMessages: [String]?
    internal var lastMessageParams: MessageParams?
    private var lastGeneratedMessageParams: MessageParams?

    // MARK: - QSO Logger
    internal var logAction: ((LogEntry) -> Void)?
    // The three properties below are stored on `logPrompt` (a small
    // ObservableObject) so that the alert modifier at the app root does not have
    // to observe the whole view model. Kept as forwarders for call sites/tests.
    internal var showConfirmQSOAlert: Bool {
        get { logPrompt.showConfirmQSOAlert }
        set { logPrompt.showConfirmQSOAlert = newValue }
    }
    internal var pendingQSOToLog: LogEntry? {
        get { logPrompt.pendingQSOToLog }
        set { logPrompt.pendingQSOToLog = newValue }
    }
    /// Why the pending confirmation is shown (normal completion, timeout or
    /// manual "Log QSO"). Drives the alert's wording.
    internal var pendingLogReason: QSOLogPromptReason {
        get { logPrompt.pendingReason }
        set { logPrompt.pendingReason = newValue }
    }
    /// True when the pending confirmation is for a QSO that did not finish its
    /// handshake (timed out, or logged by hand with "Log QSO").
    internal var pendingQSOIsUnconfirmed: Bool {
        logPrompt.pendingQSOIsUnconfirmed
    }
    
    
    // MARK: - AppStorage Properties
    @AppStorage("viewType") var selectedViewMode = ViewMode.defaultMode(
        isMac: RunningPlatform.isMac
    )
    @AppStorage("autoRXAtStart") var autoRXAtStart = false
    @AppStorage("autoSequencingEnabled") var autoSequencingEnabled: Bool = true
    @AppStorage("decodeSelfTXMessages") var decodeSelfTXMessages: Bool = false
    @AppStorage("autoCQReplyEnabled") var autoCQReplyEnabled: Bool = false
    @AppStorage("autoCQReplyOnlyNewBandMode") var autoCQReplyOnlyNewBandMode: Bool = false
    @AppStorage("maxRetrySlots") var maxRetrySlots: Int = 3
    /// Pick a random caller when several stations answer our CQ in one slot.
    @AppStorage("pileupRandomCaller") var pileupRandomCaller: Bool = true
    /// …and prefer stations not yet in the logbook when doing so.
    @AppStorage("pileupPreferNewCallsigns") var pileupPreferNewCallsigns: Bool = true
    @AppStorage("autoQSOLogging") var autoQSOLogging: Bool = true
    @AppStorage("holdTXFrequency") var holdTXFrequency: Bool = false
    /// Highlight CQ calls from stations not yet in the logbook (green tint).
    @AppStorage("highlightNewCallsigns") var highlightNewCallsigns: Bool = true
    /// Show the NEW GRID badge on decoded rows (per band/mode).
    @AppStorage(NeededBadgeSettings.gridKey) var showNeededGridBadge: Bool = NeededBadgeSettings.legacyDefault()
    /// Show the NEW DXCC badge on decoded rows (per band/mode).
    @AppStorage(NeededBadgeSettings.dxccKey) var showNeededDXCCBadge: Bool = NeededBadgeSettings.legacyDefault()
    /// Tint and bold decoded rows where another station calls our callsign.
    @AppStorage("highlightMyCallsign") var highlightMyCallsign: Bool = true
    /// Alerts when a station calls us while no QSO is in progress.
    @AppStorage("callAlertSound") var callAlertSound: Bool = false
    @AppStorage("callAlertHaptic") var callAlertHaptic: Bool = false
    @AppStorage("callAlertNotification") var callAlertNotification: Bool = false
    /// Callsigns to spot in the RX list (comma-separated, see `WatchList`).
    @AppStorage("watchedCallsigns") var watchedCallsignsStorage: String = ""
    /// Raise the enabled alerts when a watched station is heard.
    @AppStorage("watchAlertEnabled") var watchAlertEnabled: Bool = true

    @AppStorage("catEnabled") var catEnabled = false {
        didSet {
            if catEnabled {
                connectCatController()
                if catSyncFrequency {
                    startCatFrequencyPolling()
                }
            } else {
                stopCatFrequencyPolling()
                catController.disconnect()
                stopBandHopping()
            }
        }
    }
    @AppStorage("catHost") var catHost = "127.0.0.1"
    @AppStorage("catPort") var catPort = 4532
    @AppStorage("catPTTEnabled") var catPTTEnabled = true
    @AppStorage("catSyncFrequency") var catSyncFrequency = true {
        didSet {
            if catEnabled && catSyncFrequency {
                startCatFrequencyPolling()
            } else {
                stopCatFrequencyPolling()
            }
        }
    }
    @AppStorage("catApplyAudioOffset") var catApplyAudioOffset = false

    // MARK: - Band hopping (premium)
    @AppStorage("bandHopEnabled") var bandHopEnabled = false {
        didSet { reconcileBandHopping() }
    }
    /// Tells the presence map which band/mode we moved to.
    @MainActor
    internal func notifyPresenceContextChanged() {
        PresenceManager.shared.contextDidChange(
            band: effectiveBand.rawValue, mode: isFT4 ? "FT4" : "FT8", grid: locator
        )
    }

    /// Mirror of the scheduler state for the UI.
    @Published var bandHopState: BandHopState = .stopped
    internal var bandHopScheduler: any BandHopSchedulerProtocol = PremiumFeatures.bandHopScheduler
    internal var bandHopCancellables = Set<AnyCancellable>()
    internal var activeBandHopSchedule: BandHopSchedule?
    /// Feature flag + entitlement check; tests override it.
    internal var bandHopGate: () -> Bool = FT8ViewModel.defaultBandHopGate
    /// Signals that `bandHopGate` may have changed; tests override it.
    internal var bandHopGateChanges: AnyPublisher<Void, Never> = FT8ViewModel.defaultBandHopGateChanges()

    @AppStorage("pskReporterEnabled") var pskReporterEnabled: Bool = false
    /// Report FT8 / FT4 decodes. Both on by default once reporting is on.
    @AppStorage("pskReporterFT8") var pskReporterFT8: Bool = true
    @AppStorage("pskReporterFT4") var pskReporterFT4: Bool = true
    /// Optional antenna description shown on the PSK Reporter map.
    @AppStorage("pskReporterAntenna") var pskReporterAntenna: String = ""
    /// Optional radio description sent to PSK Reporter (flag `pskReporterRig`).
    @AppStorage("pskReporterRig") var pskReporterRig: String = ""
    /// The operator confirmed what reporting publishes.
    @AppStorage("pskReporterPrivacyAccepted") var pskReporterPrivacyAccepted: Bool = false
    @AppStorage("cqIncludeGrid") var cqIncludeGrid: Bool = true

    // MARK: - UDP server (WSJT-X UDP protocol: GridTracker, JTAlert, loggers)
    @AppStorage("udpServerEnabled") var udpServerEnabled: Bool = false {
        didSet { updateUDPServerLink() }
    }
    /// Where the client listens. 127.0.0.1 on a Mac running it, otherwise
    /// the computer's address on the local network.
    @AppStorage("udpServerHost") var udpServerHost: String = WSJTXProtocol.defaultHost
    @AppStorage("udpServerPort") var udpServerPort: Int = Int(WSJTXProtocol.defaultPort)

    // MARK: - QRZ Logbook Integration (Premium)
    @AppStorage("qrzAutoUpload") var qrzAutoUpload: Bool = false
    @AppStorage("qrzConfirmationIntervalHours") var qrzConfirmationIntervalHours: Int = 6

    // MARK: - LoTW Integration (Premium)
    @AppStorage("lotwAutoUpload") var lotwAutoUpload: Bool = false
    @AppStorage("lotwConfirmationIntervalHours") var lotwConfirmationIntervalHours: Int = 6

    // MARK: - Log Sync Strategy (Premium)
    @AppStorage("logSyncStrategy") var logSyncStrategyRaw: String = LogSyncStrategy.either.rawValue

    @AppStorage("callsign") var callsign = "" {
        didSet { syncSettingsLoaded() }
    }
    @AppStorage("locator") var locator = "" {
        didSet { syncSettingsLoaded() }
    }
    @AppStorage("autoLocatorFromGPS") var autoLocatorFromGPS: Bool = true

    @AppStorage("frequency") private var _frequency = 1500.0
    
    enum TXSlotPreference {
        case followClock
        case forceEven
        case forceOdd
    }
    
    @MainActor
    var txSlotPreference: TXSlotPreference = .followClock {
        didSet { evenCycle = (txSlotPreference == .forceEven) ? true : false }
    }
    
    /// TX audio offset (base tone, Hz), always inside the range the waterfall
    /// allows. The getter clamps too: an offset saved by an older build (0 Hz
    /// put the tones at 0–50 Hz, which the radio filters out, so nothing was
    /// heard) or one too high for FT4 after a mode change is corrected on read.
    var frequency: Double {
        get { Self.clampedTXFrequency(_frequency, isFT4: isFT4) }
        set {
            _frequency = Self.clampedTXFrequency(newValue, isFT4: isFT4)
            if catApplyAudioOffset {
                scheduleCatFrequencyUpdate(reason: "offset change")
            }
        }
    }
    
    /// Keeps a TX audio offset where the whole signal stays inside the
    /// decoder's passband: `WaterfallViewModel.txFrequencyRange(isFT4:)`.
    /// A non-finite value falls back to the 1500 Hz default.
    static func clampedTXFrequency(_ hz: Double, isFT4: Bool) -> Double {
        guard hz.isFinite else { return 1500 }
        return hz.clamped(to: WaterfallViewModel.txFrequencyRange(isFT4: isFT4))
    }

    @AppStorage("isFT4") var isFT4 = false {
        didSet {
            if rootState.isFT4 != isFT4 { rootState.isFT4 = isFT4 }
            waterfallVM.mode = isFT4 ? .ft4 : .ft8
            slotMonitor.reconfigureIsFT4(isFT4)
            waterfallVM.rowPeriod = Double(slotMonitor.rowPeriod)
            restartLoopsForModeChange()
            scheduleCatFrequencyUpdate(reason: "mode change")
        }
    }
    
    internal func restartLoopsForModeChange() {
        guard isSequencerRunning else { return }
        Task { @MainActor in
            await restartSequencer()
        }
    }

    @AppStorage("evenCycle") var evenCycle = true
    
    @AppStorage("band") private var selectedBandRaw = FT8Message.Band.band10m.rawValue
    var selectedBand: FT8Message.Band {
        get { FT8Message.Band(rawValue: selectedBandRaw) ?? .band10m }
        set {
            let previous = currentTuning
            selectedBandRaw = newValue.rawValue
            if newValue != previous.band { recordTuningChange(from: previous) }
            UsageAnalytics.shared.recordBandInUse(effectiveBand)
            guard !isCatPollingUpdate else { return }
            scheduleCatFrequencyUpdate(reason: "band change")
        }
    }

    /// Dial frequency in Hz used when the user selects the Custom band (default: 14.074 MHz)
    @AppStorage("customDialFrequencyHz") var customDialFrequencyHz: Double = 14_074_000 {
        didSet {
            guard selectedBand == .custom, customDialFrequencyHz != oldValue else { return }
            recordTuningChange(from: DecodeTuning(band: .custom, customDialHz: oldValue))
        }
    }

    /// Holds band changes back for decodes (see `DecodeTuningTracker`).
    /// Nil until the first change.
    internal var decodeTuningTracker: DecodeTuningTracker?

    /// The effective band for QSO logging.
    /// When Custom is selected, the band is derived from the entered dial frequency.
    var effectiveBand: FT8Message.Band {
        if selectedBand == .custom {
            return FT8Message.Band.fromFrequency(customDialFrequencyHz)
        }
        return selectedBand
    }
    
    @AppStorage("inputGain") var inputGain = 1.0 {
        didSet {
            let clamped = min(max(inputGain, AudioGainLimits.minInput), AudioGainLimits.maxInput)
            let gainToSet = clamped != inputGain ? clamped : inputGain
            if gainToSet != inputGain { inputGain = gainToSet }
            audioManager.setInputGain(gainToSet)
        }
    }

    @AppStorage("txOutputGain") var txOutputGain = 1.0 {
        didSet {
            let clamped = min(max(txOutputGain, AudioGainLimits.minOutput), AudioGainLimits.maxOutput)
            if clamped != txOutputGain { txOutputGain = clamped }
            audioManager.setOutputGain(clamped)
        }
    }
    
    // MARK: - Computed Properties
    var settingsLoaded: Bool {
        !callsign.isEmpty && isValidCallsign(callsign) &&
        !locator.isEmpty && isValidLocator(locator)
    }

    /// Mirrors `settingsLoaded` into `rootState` (only when it changes).
    private func syncSettingsLoaded() {
        let loaded = settingsLoaded
        if rootState.settingsLoaded != loaded { rootState.settingsLoaded = loaded }
    }

    /// QSOs sorted by date descending. The view reads this instead of mutating qsoList.
    var sortedQSOList: [LogEntry] {
        qsoList.sorted { $0.date > $1.date }
    }
    
    // MARK: - Initialization
    
    /// Full initializer with dependency injection support for testing.
    /// - Parameters:
    ///   - txMessages: Pre-populated TX messages (for testing/preview)
    ///   - rxMessages: Pre-populated RX messages (for testing/preview)
    ///   - audioManager: Custom audio manager (defaults to real AudioManager)
    ///   - engine: Custom message decoder (defaults to ft8_Engine)
    ///   - logbookManager: Custom logbook manager (defaults to LogbookManager)
    ///   - timeProvider: Custom time provider for deterministic tests
    ///   - environment: App environment (defaults to current)
    init(
        txMessages: [FT8Message] = [],
        rxMessages: [FT8Message] = [],
        audioManager: AudioManaging? = nil,
        engine: MessageDecoding? = nil,
        logbookManager: LogbookManaging? = nil,
        timeProvider: TimeProviding? = nil,
        environment: AppEnvironment = .current
    ) {
        self.environment = environment
        self.timeProvider = timeProvider ?? DependencyContainer.shared.timeProvider
        self.messageComposer = FT8MessageComposer()
        self.slotManager = SlotManager()
        self.messageProcessor = MessageProcessor()
        
        let savedGain = UserDefaults.standard.value(forKey: "inputGain") as? Double ?? 1.0
        let savedOutputGain = UserDefaults.standard.value(forKey: "txOutputGain") as? Double ?? 1.0

        // Inject or create default dependencies
        // For AudioManager, if not injected, create one with test mode enabled for unit tests
        self.audioManager = audioManager ?? AudioManager(
            waterfallFFTSize: Constants.waterfallFFTSize,
            sampleRate: Constants.sampleRate,
            initialGain: savedGain,
            initialOutputGain: savedOutputGain,
            isTestMode: environment.isUnitTest
        )
        
        self.engine = engine ?? ft8_Engine()
        self.logbookManager = logbookManager ?? LogbookManager()
        
        let savedBandRaw = UserDefaults.standard.string(forKey: "band") ?? FT8Message.Band.band10m.rawValue
        let storedIsFT4 = UserDefaults.standard.bool(forKey: "isFT4")
        
        waterfallVM = WaterfallViewModel(
            imageWidth: Constants.waterfallImageWidth,
            waterfallRows: Constants.waterfallRows,
            isFT4: storedIsFT4
        )
        slotMonitor = FT8SlotMonitor(sampleRate: Int32(self.audioManager.sampleRate), isFT4: storedIsFT4)
        waterfallVM.rowPeriod = Double(slotMonitor.rowPeriod)
        
        super.init()
        
        self.selectedBand = FT8Message.Band(rawValue: savedBandRaw) ?? .band10m
        self.isFT4 = storedIsFT4
        syncSettingsLoaded()
        // Note: lastReceivedSNR is now a computed property delegating to qsoManager
        
        setupLogbook()
        setupAudioSubscriptions()
        setupAudioErrorSubscription()
        setupQSOSubscriptions()
        setupMessageRefreshSubscriptions()
        setupPreviewData()
        configureLocationManager()
        setupCatStatusObserver()
        startCatFrequencyPollingIfNeeded()
        setupPremiumRevocationObserver()
        setupUDPServer()

        refreshMessagesIfNeeded(reason: "initial load")
    }
    
    @MainActor
    private func setupLogbook() {
        if !hasLoadedLogbook {
            do {
                self.qsoList = try logbookManager.loadEntries()
                // Just resolve the file URL (creating an empty log if needed).
                // Rewriting the whole file plus a backup copy right after
                // reading it added nothing and ran on the main thread at launch.
                self.adifURL = logbookManager.getEmptyADIFURL()
            } catch {
                self.logbookLoadError = "Your logbook could not be read. It may be corrupted. (\(error.localizedDescription))"
                appLogger.error("setupLogbook: failed to load entries: \(error.localizedDescription)")
                // Do NOT overwrite the corrupted file — preserve it for potential manual recovery
                self.adifURL = logbookManager.getEmptyADIFURL()
            }
            hasLoadedLogbook = true
        }

        // Persist off the main thread: this rewrites the whole ADIF file and
        // copies a backup of it, which is not something to do on the UI thread.
        let manager = logbookManager
        $qsoList
            .dropFirst()
            .debounce(for: .seconds(1), scheduler: DispatchQueue.global(qos: .utility))
            .sink { list in
                _ = manager.saveInternalLog(list)
            }
            .store(in: &cancellables)

        // Keep the worked-callsign set current (no debounce so a just-logged
        // call is reflected immediately in new-callsign highlighting).
        $qsoList
            .sink { [weak self] list in
                guard let self else { return }
                let index = WorkedIndex.build(from: list)
                self.workedCallsigns = index.callsigns
                self.workedIndex = index
            }
            .store(in: &cancellables)

        workedLocators = []

        CloudLogbookSyncManager.shared.viewModel = self
        Task { await CloudLogbookSyncManager.shared.pull() }

        setupClockSyncObserver()
        ClockSyncManager.shared.start()
        setupBandHopObserver()
        reconcileBandHopping()
    }
    
    @MainActor
    private func setupPreviewData() {
        #if DEBUG
        // `--mock-data` fills the lists at launch, for UI checks in the simulator.
        if isPreview || ProcessInfo.processInfo.arguments.contains("--mock-data") {
            loadMockData()
        }
        #endif
    }

    #if DEBUG
    @MainActor
    func loadMockData() {
        receivedMessages = PreviewMocks.rxMessages
        transmittedMessages = PreviewMocks.txMessages
        extractWorkedLocators(from: PreviewMocks.rxMessages)
        extractWorkedCountryPairs(from: PreviewMocks.rxMessages)
        qsoList = PreviewMocks.qsoList
    }
    #endif
    
    @MainActor
    private func setupMessageRefreshSubscriptions() {
        let userDefaultsChanges = NotificationCenter.default
            .publisher(for: UserDefaults.didChangeNotification)
            .map { _ in () }
            .eraseToAnyPublisher()

        // Use qsoManager's published properties since dxCallsign/dxLocator/lastSentSNR
        // are now computed properties delegating to qsoManager
        let dxCallsignChanges = qsoManager.$lockedDXCallsign
            .map { _ in () }
            .eraseToAnyPublisher()

        let dxLocatorChanges = qsoManager.$lockedDXLocator
            .map { _ in () }
            .eraseToAnyPublisher()

        let lastSentSNRChanges = qsoManager.$lastSentSNR
            .map { _ in () }
            .eraseToAnyPublisher()

        Publishers.MergeMany([
            userDefaultsChanges,
            dxCallsignChanges,
            dxLocatorChanges,
            lastSentSNRChanges
        ])
        .debounce(for: .milliseconds(100), scheduler: DispatchQueue.main)
        .sink { [weak self] _ in
            // Onboarding writes the callsign and locator straight to
            // UserDefaults, which skips the property observers above.
            self?.syncSettingsLoaded()
            self?.refreshMessagesIfNeeded(reason: "message-relevant state changed")
        }
        .store(in: &cancellables)
    }
    
    // MARK: - Premium Revocation

    private func setupPremiumRevocationObserver() {
        NotificationCenter.default.publisher(for: .premiumRevoked)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.catEnabled { self.catEnabled = false }
                if self.pskReporterEnabled { self.pskReporterEnabled = false }
                self.stopBandHopping()
            }
            .store(in: &cancellables)

        // Premium lost while the app was closed never posts `premiumRevoked`,
        // so the CAT link opened at launch is closed once StoreKit answers.
        // The settings stay as they are and come back with Premium.
        PremiumManager.shared.$hasLoadedPremiumStatus
            .combineLatest(PremiumManager.shared.$isPremiumUnlocked)
            .map { PremiumManager.blocksPremiumFeatures(hasLoadedStatus: $0, isPremium: $1) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] isBlocked in
                guard let self else { return }
                if isBlocked {
                    self.stopCatFrequencyPolling()
                    self.catController.disconnect()
                    self.stopBandHopping()
                } else {
                    self.startCatFrequencyPollingIfNeeded()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Private Helper for Message Refresh
    private func refreshMessagesIfNeeded(reason: String) {
        guard settingsLoaded else {
            appLogger.info("Skipping message refresh due to invalid settings")
            return
        }

        let currentParams = MessageParams(
            callsign: callsign,
            locator: locator,
            dxCallsign: dxCallsign,
            dxLocator: dxLocator,
            snrToSend: lastSentSNR,
            cqModifier: CQModifierRule.resolve().cacheKey,
            cqIncludeGrid: UserDefaults.standard.object(forKey: "cqIncludeGrid") as? Bool ?? true
        )

        if let lastParams = lastGeneratedMessageParams, lastParams == currentParams {
            return
        }

        appLogger.info("Regenerating messages due to: \(reason)")
        allMessages = generateMessages()
        // Only reset message index if we're not in an active QSO
        // During QSO, regeneration happens (e.g., power updates) but we should preserve
        // the selected message that was chosen for the current transmission
        if qsoManager.qsoState.lockedCallsign == nil {
            selectedMessageIndex = 0
        }
        lastGeneratedMessageParams = currentParams
    }


    @MainActor
    internal func handleTXDidFinishFromAudioManager() {
        guard let txMessage = activeTXMessage else {
            txLogger.debug("TX finished but no active TX message tracked")
            setCatPTT(false, reason: "tx finished (no message)")
            return
        }

        activeTXMessage = nil  
        setCatPTT(false, reason: "tx finished")

        txLogger.info("TX finished (AudioManager): \(txMessage.text)")
        // A manual or sequencer stop has already reported the TX as failed,
        // so this only counts when the audio really played to the end.
        AnalyticsManager.shared.stopRadioActivity(outcome: .completed)

        // Free text is not part of a QSO: nothing to advance.
        if activeTXIsFreeText {
            activeTXIsFreeText = false
            return
        }

        if let action = qsoManager.advanceStateOnTX(
            message: txMessage,
            frequency: frequency,
            band: selectedBand,
            isFT4: isFT4
        ) {
            handleRXAction(action)
        }
    }

    // MARK: - Logbook Clearing
    @MainActor
    func clearLogbookConfirmed() {
        appLogger.info("User confirmed logbook clear")
        
        qsoList.removeAll()
        logbookManager.clearLogbook()
        adifURL = logbookManager.saveInternalLog([])
    }

    @MainActor
    func clearLogbookAfterError() {
        logbookLoadError = nil
        clearLogbookConfirmed()
    }

    @MainActor
    func restoreLogbookFromBackup() {
        do {
            let restored = try logbookManager.restoreFromBackup()
            // QSOs logged (or pulled from iCloud) since the log failed to load
            // are only in memory. Keep them on top of the restored backup.
            qsoList = Self.mergeRestoredLogbook(restored, keeping: qsoList)
            adifURL = logbookManager.getEmptyADIFURL()
            logbookLoadError = nil
            appLogger.info("Logbook restored from backup: \(restored.count) entries")
        } catch {
            logbookLoadError = "Could not restore backup: \(error.localizedDescription)"
        }
    }

    /// The restored backup plus the in-memory QSOs it does not hold, matched
    /// by `dedupKey`.
    nonisolated static func mergeRestoredLogbook(
        _ restored: [LogEntry],
        keeping current: [LogEntry]
    ) -> [LogEntry] {
        let restoredKeys = Set(restored.map(\.dedupKey))
        return restored + current.filter { !restoredKeys.contains($0.dedupKey) }
    }

    // MARK: - Location Manager Setup
    @MainActor
    func configureLocationManager() {
        guard autoLocatorFromGPS else {
            locationManager.stopUpdatingLocation()
            appLogger.info("Auto locator from GPS disabled, stopping location updates")
            return
        }

        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
        
        // Check current authorization status
        let status = locationManager.authorizationStatus
        
        switch status {
        case .notDetermined:
            appLogger.info("Location authorization not determined yet; waiting for guided permission flow")
        case .authorizedWhenInUse, .authorizedAlways:
            // Already authorized, start updates
            locationManager.startUpdatingLocation()
            appLogger.info("Location services authorized, starting updates")
        case .denied, .restricted:
            appLogger.warning("Location services not authorized: \(status.rawValue)")
        @unknown default:
            appLogger.warning("Unknown location authorization status")
        }
    }

    @MainActor
    func setAutoLocatorFromGPS(_ enabled: Bool) {
        autoLocatorFromGPS = enabled

        if enabled {
            configureLocationManager()
            // Turning the switch on is the user asking for their location, so
            // ask for access here. Before, nothing asked unless onboarding had.
            if Self.shouldRequestLocationAuthorization(
                autoLocator: enabled,
                status: locationManager.authorizationStatus
            ) {
                appLogger.info("Requesting location authorization for auto locator")
                locationManager.requestWhenInUseAuthorization()
            }
        } else {
            locationManager.stopUpdatingLocation()
            appLogger.info("Switched locator source to manual")
        }
    }

    nonisolated static func shouldRequestLocationAuthorization(
        autoLocator: Bool,
        status: CLAuthorizationStatus
    ) -> Bool {
        autoLocator && status == .notDetermined
    }

    // MARK: - CLLocationManagerDelegate
    @MainActor
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        appLogger.info("Location authorization changed to: \(status.rawValue)")
        
        switch status {
        case .authorizedWhenInUse, .authorizedAlways:
            locationManager.startUpdatingLocation()
            appLogger.info("Starting location updates after authorization")
        case .denied, .restricted:
            appLogger.warning("Location access denied or restricted")
        case .notDetermined:
            break
        @unknown default:
            break
        }
    }
    
    @MainActor
    func locationManager(_ manager: CLLocationManager,
                         didUpdateLocations locations: [CLLocation]) {
        guard autoLocatorFromGPS else { return }
        guard let location = locations.last else { return }

        let newLocator = MaidenheadGrid.locator(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            precision: 4
        )

        // Avoid unnecessary updates
        guard newLocator != lastUserLocator else { return }
        lastUserLocator = newLocator

        // Update the stored locator
        if self.locator != newLocator {
            self.locator = newLocator
            appLogger.info("Updated locator to: \(newLocator) from GPS location: \(location.coordinate.latitude), \(location.coordinate.longitude)")
        }
    }

    @MainActor
    func locationManager(_ manager: CLLocationManager,
                         didFailWithError error: Error) {
        appLogger.warning("Location manager error: \(error.localizedDescription)")
    }

    // MARK: - Deinitialization
    deinit {
        sequencerTask?.cancel()
        cancellables.removeAll()
        audioManager.cleanup()
        locationManager.stopUpdatingLocation()
        Task { @MainActor in
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

}

