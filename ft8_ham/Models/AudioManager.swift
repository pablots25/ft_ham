//
//  AudioManager.swift
//  ft_ham
//
//  Created by Pablo Turrion on 15/11/25.
//

import AVFoundation
import Combine
import UIKit
import Foundation
import Accelerate
import os.lock

// MARK: - Gain limits

/// Bounds shared by `AudioManager`, `FT8ViewModel` and the settings sliders so
/// the clamp is defined once.
enum AudioGainLimits {
    /// RX floor is −40 dB. An external USB/line sound card feeds the input far
    /// hotter than the built-in mic, and the previous −20 dB floor was not
    /// enough attenuation to keep it out of clipping.
    static let minInput: Double = 0.01
    static let maxInput: Double = 2.0

    static let minOutput: Double = 0.1
    static let maxOutput: Double = 2.0
}

// MARK: - Audio Manager Errors

enum AudioManagerError: LocalizedError {
    case sessionCategoryConfiguration(underlying: Error)
    case sessionModeConfiguration(underlying: Error)
    case sessionSampleRateConfiguration(underlying: Error)
    case sessionActivationFailed(underlying: Error)
    case engineStartFailed(underlying: Error)
    case tapInstallationFailed(underlying: Error)
    case invalidInputFormat(sampleRate: Double, channels: UInt32)
    case audioGenerationFailed(message: String)
    case invalidAudioData
    
    var errorDescription: String? {
        switch self {
        case .sessionCategoryConfiguration(let error):
            return "Failed to configure audio session category: \(error.localizedDescription)"
        case .sessionModeConfiguration(let error):
            return "Failed to configure audio session mode: \(error.localizedDescription)"
        case .sessionSampleRateConfiguration(let error):
            return "Failed to set preferred sample rate: \(error.localizedDescription)"
        case .sessionActivationFailed(let error):
            return "Failed to activate audio session: \(error.localizedDescription)"
        case .engineStartFailed(let error):
            return "Failed to start audio engine: \(error.localizedDescription)"
        case .tapInstallationFailed(let error):
            return "Failed to install microphone tap: \(error.localizedDescription)"
        case .invalidInputFormat(let sr, let ch):
            return "Invalid input format (SR: \(sr), channels: \(ch))"
        case .audioGenerationFailed(let message):
            return "Failed to generate audio for: \(message)"
        case .invalidAudioData:
            return "Invalid audio data size or format"
        }
    }

    /// The text for logs and Crashlytics, with the code of the underlying error.
    /// `errorDescription` stays as it is because the toast matches on its prefix.
    /// "Session activation failed" is the same text for several session errors,
    /// so without the code the failure cannot be told apart.
    var diagnosticDescription: String {
        let description = errorDescription ?? "Unknown audio error"
        guard let underlying = underlyingError else { return description }
        return "\(description) \(Self.codeTag(for: underlying))"
    }

    /// `true` when iOS refused the session because another app with a higher
    /// audio priority holds it (a phone or FaceTime call, Siri, a navigation
    /// prompt): `AVAudioSession.ErrorCode.insufficientPriority`, `'!pri'`.
    /// That is the system's choice, not an app fault, and it clears by itself.
    var isInsufficientPriority: Bool {
        guard let underlying = underlyingError else { return false }
        let nsError = underlying as NSError
        return nsError.domain == NSOSStatusErrorDomain
            && nsError.code == AVAudioSession.ErrorCode.insufficientPriority.rawValue
    }

    private var underlyingError: Error? {
        switch self {
        case .sessionCategoryConfiguration(let error),
             .sessionModeConfiguration(let error),
             .sessionSampleRateConfiguration(let error),
             .sessionActivationFailed(let error),
             .engineStartFailed(let error),
             .tapInstallationFailed(let error):
            return error
        case .invalidInputFormat, .audioGenerationFailed, .invalidAudioData:
            return nil
        }
    }

    /// Log text for any error, wrapped or raw.
    static func diagnosticDescription(of error: Error) -> String {
        if let audioError = error as? AudioManagerError {
            return audioError.diagnosticDescription
        }
        return "\(error.localizedDescription) \(codeTag(for: error))"
    }

    /// For example `[NSOSStatusErrorDomain 561015905 '!pla']`.
    static func codeTag(for error: Error) -> String {
        let nsError = error as NSError
        var tag = "\(nsError.domain) \(nsError.code)"
        if let fourCharacterCode = fourCharacterCode(nsError.code) {
            tag += " '\(fourCharacterCode)'"
        }
        return "[\(tag)]"
    }

    /// Core Audio status codes are four printable ASCII characters. Returns `nil`
    /// for anything else, such as -10868.
    static func fourCharacterCode(_ code: Int) -> String? {
        guard let value = UInt32(exactly: code) else { return nil }
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }
        guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else { return nil }
        return String(decoding: bytes, as: UTF8.self)
    }
}

final class AudioManager: NSObject, AudioManaging {

    // MARK: - Loggers

    private let audioLogger = AppLogger(category: "AUDIO")

    // MARK: - Audio engine

    /// `var`: on a Mac the engine is built again once microphone access is
    /// decided, and when a tap stays silent (see `replaceEngine`).
    private var audioEngine = AVAudioEngine()
    private var playerNode = AVAudioPlayerNode()
    /// Set at launch on a Mac whose microphone access was never asked: the
    /// session and engine stay down until the first RX or TX, and route or
    /// recovery notifications must not bring them up early.
    private var isAwaitingMicrophoneDecision = false

    /// Whether this instance drives real audio (not tests or previews).
    private let isAudioEnabled: Bool
    /// The engine's input node. Read on demand, because the engine can be
    /// replaced on a Mac.
    private var inputNode: AVAudioInputNode? {
        isAudioEnabled ? audioEngine.inputNode : nil
    }

    /// Hardware rate of the microphone. Audio is decimated to `sampleRate`
    /// before it is published, so consumers never see this rate.
    internal private(set) var micSampleRate: Double
    /// Rate of the audio this manager publishes (`audioSamplesPublisher`) and
    /// plays back: the 12 kHz the FT8 engine is specified at.
    let sampleRate: Double
    let waterfallFFTSize: Int
    /// Converts the microphone rate to `sampleRate`; rebuilt with every tap.
    private var decimator: AudioDecimator?

    // MARK: - States

    private var environment: AppEnvironment { AppEnvironment.current }

    private(set) var isPlaying = false {
        didSet { txStatusPublisher.send(isPlaying) }
    }

    private(set) var isListening = false {
        didSet { rxStatusPublisher.send(isListening) }
    }

    /// `true` once `configureAudioSession()` has succeeded. Activation can fail
    /// at launch (a phone call or another app holds the session), so every
    /// entry point that needs audio retries the setup while this is `false`.
    private(set) var isSessionConfigured = false

    /// `true` once this failure run has recorded its non-fatal. Cleared when the
    /// session comes up, so a later failure gets its own event.
    private var hasReportedActiveSessionFailure = false

    /// `true` between `startMicInput()` and `stopMicInput()`, even when the tap
    /// could not be installed. Recovery paths use it to bring RX back.
    private(set) var wantsMicInput = false

    // MARK: - Digital input gain (Thread Safe)

    private let gainState: OSAllocatedUnfairLock<Double>

    private let minGain: Double = AudioGainLimits.minInput
    private let maxGain: Double = AudioGainLimits.maxInput

    // MARK: - TX output gain (Thread Safe)

    private let outputGainState: OSAllocatedUnfairLock<Double>

    private let minOutputGain: Double = AudioGainLimits.minOutput
    private let maxOutputGain: Double = AudioGainLimits.maxOutput

    // MARK: - Publishers

    let audioSamplesPublisher = PassthroughSubject<[Float], Never>()
    let txStatusPublisher = PassthroughSubject<Bool, Never>()
    let rxStatusPublisher = PassthroughSubject<Bool, Never>()
    let audioErrorPublisher = PassthroughSubject<String, Never>()
    let clippingPublisher = PassthroughSubject<Bool, Never>()

    // MARK: - Pre-allocated buffers for audio processing (avoids allocations in hot path)
    
    private let micBufferState: OSAllocatedUnfairLock<[Float]>
    private let clippingThreshold: Float = 0.99

    // MARK: - Engine failure tracking (reduces Crashlytics noise)

    // MARK: - Route-change re-entrancy guard

    /// `true` while `reconfigureEngineAfterRouteChange()` is executing.
    /// Prevents the feedback loop where `configureAudioSession()` triggers
    /// `.categoryChange` / `.override` route-change notifications that would
    /// re-enter the same reconfiguration path.
    /// `internal(set)` so unit tests can seed the flag.
    var isReconfiguring = false

    /// Minimum interval between successive reconfigurations to debounce
    /// rapid-fire route change notifications from the OS.
    private let routeChangeDebounceInterval: TimeInterval = 0.5
    /// Timestamp of the last successful reconfiguration entry.
    /// `internal(set)` so unit tests can seed the date.
    var lastRouteChangeDate: Date = .distantPast

    /// Date of the first engine-start failure in the current failure run.
    /// `nil` means no active failure run. Only reset after a full successful playback,
    /// not just after a transient engine start (which avoids re-logging on every TX slot).
    /// `internal` so unit tests can seed the date without hitting AVAudioEngine.
    var engineStartFirstFailureDate: Date?
    private let engineStartErrorCooldown: TimeInterval = 5 * 60   // 5 min

    /// Returns `true` when a new Crashlytics non-fatal should be recorded for an
    /// engine-start failure. `false` means the error is within the suppression window.
    /// Exposed as `internal` for deterministic unit testing.
    func shouldRecordEngineStartError(at date: Date = Date()) -> Bool {
        guard let firstFailure = engineStartFirstFailureDate,
              date.timeIntervalSince(firstFailure) < engineStartErrorCooldown
        else {
            return true
        }
        return false
    }

    // MARK: - Preview Task

    private var fakeSamplesTask: Task<Void, Never>?

    // MARK: - Mic Tap Retry

    /// Waits between mic tap attempts after a route change. The hardware rate
    /// can take a moment to settle, and the attempts run outside the user's
    /// control, so the total stays under one FT4 slot.
    static let micTapRetryDelays: [Duration] = [.milliseconds(250), .seconds(1), .seconds(2)]

    /// Waits between attempts to bring the session and the engine back after
    /// they failed with the app active. The engine failed with -50 right after
    /// activation in 1.3.0 build 23 and nothing retried it, so RX stayed silent
    /// for minutes. The route or another app's hold on the mic usually settles
    /// within seconds.
    static let audioRecoveryRetryDelays: [Duration] = [.seconds(1), .seconds(3), .seconds(10)]

    /// `true` while the audio setup is still incomplete: the session never came
    /// up, or RX is wanted and the tap is missing.
    static func needsAudioRecovery(isSessionConfigured: Bool, wantsMicInput: Bool, isListening: Bool) -> Bool {
        !isSessionConfigured || (wantsMicInput && !isListening)
    }

    /// `true` when an audio failure should reach the user as a toast. On iOS
    /// the session cannot be activated in the background, so a failure there
    /// (or during the trip back to the foreground) is expected: the toast set
    /// then would only show up when the operator returns, after the recovery
    /// on activation already fixed it. A Mac keeps the radio running hidden.
    /// Exposed as `internal` for deterministic unit testing.
    static func shouldSurfaceAudioError(appState: UIApplication.State, isMac: Bool) -> Bool {
        isMac || appState == .active
    }

    /// Sends `message` to the toast when `shouldSurfaceAudioError` allows it,
    /// otherwise only logs it. The recovery on activation retries the setup.
    @MainActor
    private func publishAudioErrorIfActive(_ message: String) {
        guard Self.shouldSurfaceAudioError(
            appState: UIApplication.shared.applicationState,
            isMac: RunningPlatform.isMac
        ) else {
            audioLogger.log(.info, "Audio error with the app not active, not shown: \(message)")
            return
        }
        audioErrorPublisher.send(message)
    }

    /// `true` when iOS refuses the session because the app is not in front
    /// (background, or still on its way back). Reconfiguring then fails for
    /// sure, so it waits for `recoverAudioIfNeeded()` on activation.
    /// Exposed as `internal` for deterministic unit testing.
    static func shouldDeferSessionWork(appState: UIApplication.State, isMac: Bool) -> Bool {
        !isMac && appState == .background
    }

    private var micTapRetryTask: Task<Void, Never>?
    /// Buffers the input tap delivered since it was last installed. Written
    /// on the audio thread, read by the silent-tap watchdog.
    private let tapBufferCount = OSAllocatedUnfairLock(initialState: 0)
    /// Loudest sample the tap saw since it was installed, before gain. Zero
    /// with buffers arriving means the system feeds silence, which is what
    /// macOS does when microphone access is off for the app.
    private let tapPeakLevel = OSAllocatedUnfairLock<Float>(initialState: 0)
    private var silentTapWatchdog: Task<Void, Never>?

    // MARK: - Init

    init(waterfallFFTSize: Int = 1024,
         sampleRate: Double = 12000,
         initialGain: Double = 0.3,
         initialOutputGain: Double = 1.0,
         isTestMode: Bool = false) {

        self.sampleRate = sampleRate
        self.waterfallFFTSize = waterfallFFTSize
        self.gainState = OSAllocatedUnfairLock(
            initialState: min(max(initialGain, minGain), maxGain)
        )
        self.outputGainState = OSAllocatedUnfairLock(
            initialState: min(max(initialOutputGain, minOutputGain), maxOutputGain)
        )
        
        // Pre-allocate mic buffer (always, to satisfy Swift init requirements)
        self.micBufferState = OSAllocatedUnfairLock(
            initialState: [Float](repeating: 0, count: waterfallFFTSize)
        )

        // Test mode skips all audio initialization
        if isTestMode {
            self.isAudioEnabled = false
            self.micSampleRate = 44100
            super.init()
            audioLogger.log(.info, "Test mode - AudioEngine disabled")
            return
        }
        
        // Use static environment check before super.init()
        let currentEnv = AppEnvironment.current
        
        if currentEnv.shouldDisableAudio {
            self.isAudioEnabled = false
            self.micSampleRate = 44100
            super.init()
            audioLogger.log(.info, "\(currentEnv) mode - AudioEngine disabled")
            return
        }

        self.isAudioEnabled = true
        self.micSampleRate = 0

        super.init()

        // The playback chain and the observers must exist even when the session
        // cannot be activated yet. Bailing out here left the player node
        // unattached (stereo by default), and the first TX then crashed in
        // scheduleBuffer on a channel count mismatch.
        do {
            if Self.deferAudioUntilMicrophoneDecision(
                isMac: RunningPlatform.isMac,
                permission: MicrophonePermission.current
            ) {
                // Nothing touches the engine until the first RX or TX, which
                // builds a fresh one (finishMicrophoneDeferral).
                isAwaitingMicrophoneDecision = true
                audioLogger.log(.info, "Mac without microphone access yet: audio starts after the permission prompt")
            } else {
                attachPlaybackChain()
                // The input node must exist before the engine starts. On
                // iPhone and iPad a node first read on a running engine has
                // no valid format, and the mic tap is then refused.
                _ = audioEngine.inputNode
                try configureSessionIfNeeded()
                try startEngineIfNeeded()
            }
        } catch {
            audioLogger.log(.warning, "Audio not ready during init (will retry): \(AudioManagerError.diagnosticDescription(of: error))")
            audioErrorPublisher.send(error.localizedDescription)
        }

        observeAudioSessionInterruptions()
        observeAudioSessionRouteChanges()
        observeEngineConfigurationChanges()
        observeAppDidBecomeActive()

        audioLogger.log(
            .info,
            "AudioManager initialized with FFT size \(waterfallFFTSize), playback SR \(sampleRate)"
        )
    }

    /// On a Mac that never asked for microphone access, the session and the
    /// engine wait for the first RX or TX. RX asks for access first, and the
    /// engine is then built with the input already allowed. An engine built
    /// before that keeps an input with no channels.
    nonisolated static func deferAudioUntilMicrophoneDecision(
        isMac: Bool,
        permission: MicrophonePermission.State
    ) -> Bool {
        isMac && permission == .undetermined
    }

    // MARK: - Audio Session

    /// Category, mode and options the app runs the session with.
    static let sessionCategory: AVAudioSession.Category = .playAndRecord
    static let sessionMode: AVAudioSession.Mode = .measurement
    static let sessionCategoryOptions: AVAudioSession.CategoryOptions = [
        .defaultToSpeaker,
        .allowBluetoothHFP,
        .allowBluetoothA2DP,
        .allowAirPlay
    ]
    static let preferredSessionSampleRate: Double = 44100

    /// `true` when the session's category or options differ from what the app
    /// needs. `setCategory` is a synchronous call into the media server that can
    /// block for seconds while a Bluetooth route settles, so it is only issued
    /// when something actually has to change (route changes used to call it on
    /// the main thread every time, which caused multi-second hangs).
    static func sessionCategoryNeedsUpdate(
        category: AVAudioSession.Category,
        options: AVAudioSession.CategoryOptions
    ) -> Bool {
        category != sessionCategory || !options.isSuperset(of: sessionCategoryOptions)
    }

    /// `true` when the session's mode differs from the app's.
    static func sessionModeNeedsUpdate(mode: AVAudioSession.Mode) -> Bool {
        mode != sessionMode
    }

    /// Largest absolute sample value in `samples[0..<count]`, or 0 when empty.
    /// Returned as a value so the tap block captures an immutable `let`.
    static func peakMagnitude(of samples: UnsafePointer<Float>, count: Int) -> Float {
        guard count > 0 else { return 0 }
        var peak: Float = 0
        vDSP_maxmgv(samples, 1, &peak, vDSP_Length(count))
        return peak
    }

    /// `true` when the preferred sample rate differs from the app's.
    static func sessionSampleRateNeedsUpdate(preferredSampleRate: Double) -> Bool {
        preferredSampleRate != preferredSessionSampleRate
    }

    private func configureAudioSession() throws {
        isSessionConfigured = false
        let session = AVAudioSession.sharedInstance()

        if Self.sessionCategoryNeedsUpdate(category: session.category, options: session.categoryOptions) {
            do {
                try session.setCategory(Self.sessionCategory, options: Self.sessionCategoryOptions)
            } catch {
                throw AudioManagerError.sessionCategoryConfiguration(underlying: error)
            }
        }

        if Self.sessionModeNeedsUpdate(mode: session.mode) {
            do {
                try session.setMode(Self.sessionMode)
            } catch {
                throw AudioManagerError.sessionModeConfiguration(underlying: error)
            }
        }

        if Self.sessionSampleRateNeedsUpdate(preferredSampleRate: session.preferredSampleRate) {
            do {
                try session.setPreferredSampleRate(Self.preferredSessionSampleRate)
            } catch {
                throw AudioManagerError.sessionSampleRateConfiguration(underlying: error)
            }
        }

        do {
            try session.setActive(true)
        } catch {
            throw AudioManagerError.sessionActivationFailed(underlying: error)
        }

        // The input the operator picked in Audio settings, if plugged in.
        AudioInputPreference.apply(to: session)

        isSessionConfigured = true
        hasReportedActiveSessionFailure = false
        audioLogger.log(
            .info,
            "AVAudioSession active. HW SR: \(session.sampleRate)"
        )
    }

    /// Configures the session only when an earlier attempt failed or none ran.
    /// A failure here is an expected OS condition (call in progress, another
    /// app owns the session), so it is a warning rather than a non-fatal.
    private func configureSessionIfNeeded() throws {
        guard !isSessionConfigured else { return }
        do {
            try configureAudioSession()
        } catch {
            audioLogger.log(.warning, "Audio session not available: \(AudioManagerError.diagnosticDescription(of: error))")
            throw error
        }
    }

    /// Brings the session and the engine up, whichever of them is missing.
    private func ensureSessionAndEngine() throws {
        try configureSessionIfNeeded()
        try startEngineIfNeeded()
    }

    // MARK: - Playback Chain

    /// Attaches the player node (if needed) and connects it in mono to the
    /// main mixer. Safe to call again to repair a broken chain.
    private func attachPlaybackChain() {
        guard let monoFormat = AVAudioFormat(
            standardFormatWithSampleRate: sampleRate,
            channels: 1
        ) else { return }

        if playerNode.engine == nil {
            audioEngine.attach(playerNode)
        }
        audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: monoFormat)
    }

    /// `true` when scheduling a buffer on the player would raise an
    /// NSException: the node is not in the engine, or its output channel
    /// count differs from the buffer's.
    static func playbackChainNeedsRepair(
        isAttached: Bool,
        playerChannels: AVAudioChannelCount,
        bufferChannels: AVAudioChannelCount
    ) -> Bool {
        !isAttached || playerChannels != bufferChannels
    }

    // MARK: - Engine Control

    private func startEngineIfNeeded() throws {
        guard !audioEngine.isRunning else { return }

        do {
            try audioEngine.start()
            audioLogger.log(.info, "AudioEngine started")
            // Do NOT clear engineStartFirstFailureDate here — a transient start during
            // interruption recovery should not re-arm the Crashlytics gate. It is cleared
            // only after a complete successful playback (see playAudio).
        } catch {
            let firstError = AudioManagerError.engineStartFailed(underlying: error)
            let context = engineStartContext()
            audioLogger.log(.warning, "Engine start failed, resetting the engine: \(firstError.diagnosticDescription) \(context)")

            guard let resetError = restartEngineAfterReset() else {
                audioLogger.log(.info, "AudioEngine started after a reset")
                return
            }

            let wrappedError = AudioManagerError.engineStartFailed(underlying: resetError)
            audioErrorPublisher.send(wrappedError.localizedDescription)

            if shouldRecordEngineStartError() {
                // First failure (or cooldown expired) — record to Crashlytics once.
                // The localized text comes first so the issue keeps its title.
                audioLogger.log(.error, "\(wrappedError.localizedDescription) \(AudioManagerError.codeTag(for: resetError)) \(context)")
                engineStartFirstFailureDate = Date()
            } else {
                // Within cooldown window — suppress Crashlytics, log locally only
                audioLogger.log(.warning, "Engine start still failing: \(wrappedError.diagnosticDescription)")
            }

            throw wrappedError
        }
    }

    /// Rebuilds the graph and starts the engine again. Starting the same graph
    /// again keeps failing when a node holds a format from before a hardware or
    /// permission change. Returns the error of the second start, or `nil` when
    /// the engine runs. A tap that was in place is installed again.
    private func restartEngineAfterReset() -> Error? {
        let hadTap = isListening
        inputNode?.removeTap(onBus: 0)
        if hadTap { isListening = false }
        playerNode.stop()
        audioEngine.stop()
        audioEngine.reset()
        attachPlaybackChain()

        // The callers schedule the retry. Scheduling here would restart the
        // retry sequence from inside each of its own attempts.
        do {
            try audioEngine.start()
        } catch {
            return error
        }

        if hadTap, let inputNode {
            isListening = installMicTap(on: inputNode, isFinalAttempt: false)
            if !isListening { scheduleAudioRetry(delays: Self.micTapRetryDelays) }
        }
        return nil
    }

    /// State that tells the causes of an engine start failure apart: mic
    /// permission, input availability, the route, the formats and the app state.
    private func engineStartContext() -> String {
        let session = AVAudioSession.sharedInstance()
        let route = session.currentRoute
        let inputFormat = inputNode?.inputFormat(forBus: 0)
        return Self.engineStartDiagnostics(
            recordPermission: Self.recordPermissionDescription(),
            isInputAvailable: session.isInputAvailable,
            hardwareSampleRate: session.sampleRate,
            inputChannels: session.inputNumberOfChannels,
            inputFormat: inputFormat.map { ($0.sampleRate, $0.channelCount) },
            inputPorts: route.inputs.map(\.portType.rawValue),
            outputPorts: route.outputs.map(\.portType.rawValue),
            appState: Self.currentAppStateDescription()
        )
    }

    /// Exposed as `internal` for deterministic unit testing.
    static func engineStartDiagnostics(
        recordPermission: String,
        isInputAvailable: Bool,
        hardwareSampleRate: Double,
        inputChannels: Int,
        inputFormat: (sampleRate: Double, channels: AVAudioChannelCount)?,
        inputPorts: [String],
        outputPorts: [String],
        appState: String
    ) -> String {
        let format = inputFormat.map { "\(Int($0.sampleRate)) Hz \($0.channels) ch" } ?? "none"
        let inputs = inputPorts.isEmpty ? "none" : inputPorts.joined(separator: ",")
        let outputs = outputPorts.isEmpty ? "none" : outputPorts.joined(separator: ",")
        return "(mic: \(recordPermission), input available: \(isInputAvailable), "
            + "HW: \(Int(hardwareSampleRate)) Hz \(inputChannels) ch, input node: \(format), "
            + "route: \(inputs) -> \(outputs), app: \(appState))"
    }

    private static func recordPermissionDescription() -> String {
        if #available(iOS 17, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return "granted"
            case .denied: return "denied"
            case .undetermined: return "undetermined"
            @unknown default: return "unknown"
            }
        }
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted: return "granted"
        case .denied: return "denied"
        case .undetermined: return "undetermined"
        @unknown default: return "unknown"
        }
    }

    /// The app state, read only on the main thread. The init path runs elsewhere.
    private static func currentAppStateDescription() -> String {
        guard Thread.isMainThread else { return "unknown" }
        let state = MainActor.assumeIsolated { UIApplication.shared.applicationState }
        switch state {
        case .active: return "active"
        case .inactive: return "inactive"
        case .background: return "background"
        @unknown default: return "unknown"
        }
    }

    // MARK: - Mic Input

    @MainActor
    func startMicInput() {
        audioLogger.log(.info, "startMicInput called")
        guard !environment.shouldDisableAudio, isAudioEnabled else {
            generateFakeSamples()
            isListening = true
            return
        }

        wantsMicInput = true
        micTapRetryTask?.cancel()

        if Self.installsTapBeforeEngineStart(isMac: RunningPlatform.isMac) {
            let needsFreshEngine = isAwaitingMicrophoneDecision
            isAwaitingMicrophoneDecision = false
            isListening = startEngineWithMicTap(freshEngine: needsFreshEngine, isFinalAttempt: true)
            if isListening {
                audioLogger.log(.info, "Mic input tap installed successfully")
                armSilentTapWatchdog()
            }
            return
        }

        guard let inputNode else { return }

        // Ensure session and engine are up BEFORE attempting to tap
        do {
            try ensureSessionAndEngine()
        } catch {
            // Coming back from the background the session often needs a moment.
            // The retries report the error only if the last one fails too.
            audioLogger.log(.warning, "Audio setup failed on RX start, retrying: \(AudioManagerError.diagnosticDescription(of: error))")
            scheduleAudioRetry(delays: Self.audioRecoveryRetryDelays)
            return
        }

        // An engine started before microphone access was granted (the Mac
        // asks on first RX, after launch) keeps an input unit with no
        // channels: the tap installs but never receives a buffer. Rebuild the
        // engine so the input picks up the granted device.
        let input = inputNode.inputFormat(forBus: 0)
        let output = inputNode.outputFormat(forBus: 0)
        if Self.inputNeedsEngineRestart(
            input: (input.channelCount, input.sampleRate),
            output: (output.channelCount, output.sampleRate)
        ) {
            audioLogger.log(.warning, "Mic input has no channels, restarting the audio engine")
            if let error = restartEngineAfterReset() {
                audioLogger.log(.error, "Engine restart for mic input failed: \(error.localizedDescription)")
            }
        }

        // Remove any existing tap
        inputNode.removeTap(onBus: 0)

        guard installMicTap(on: inputNode) else {
            isListening = false
            return
        }
        isListening = true
        audioLogger.log(.info, "Mic input tap installed successfully")
        armSilentTapWatchdog()
    }

    /// How long a freshly installed tap may stay silent before the engine is
    /// rebuilt.
    static let silentTapTimeout: Duration = .seconds(2)

    /// One log line on the mic tap two seconds after it was installed: how
    /// many buffers came, how loud they were and what the system says about
    /// microphone access, so a black waterfall can be told apart from a
    /// silent input or a refused permission.
    nonisolated static func tapHealthDescription(
        buffers: Int,
        peak: Float,
        recordPermission: String,
        inputName: String?
    ) -> String {
        let state: String
        if buffers == 0 {
            state = "no buffers"
        } else if peak == 0 {
            state = "only silence (microphone access off for the app?)"
        } else {
            state = "audio arriving"
        }
        return "Mic tap check: \(state), \(buffers) buffers, peak \(String(format: "%.5f", peak)), "
            + "mic permission \(recordPermission), input \(inputName ?? "none")"
    }

    /// Whether a tap that delivered `buffers` since it was installed needs the
    /// engine rebuilt: it is meant to be listening and nothing arrived.
    static func silentTapNeedsRestart(isListening: Bool, wantsMicInput: Bool, buffers: Int) -> Bool {
        isListening && wantsMicInput && buffers == 0
    }

    /// Logs how the tap is doing shortly after it is installed. On a Mac, a
    /// tap that got no buffer at all has the engine rebuilt once, as a safety
    /// net. iPhone and iPad only log.
    private func armSilentTapWatchdog(allowsRebuild: Bool = true) {
        tapBufferCount.withLock { $0 = 0 }
        tapPeakLevel.withLock { $0 = 0 }
        silentTapWatchdog?.cancel()
        silentTapWatchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.silentTapTimeout)
            guard let self, !Task.isCancelled else { return }
            let buffers = self.tapBufferCount.withLock { $0 }
            let peak = self.tapPeakLevel.withLock { $0 }
            self.audioLogger.log(.info, Self.tapHealthDescription(
                buffers: buffers,
                peak: peak,
                recordPermission: Self.recordPermissionDescription(),
                inputName: AVAudioSession.sharedInstance().currentRoute.inputs.first?.portName
            ))
            guard Self.silentTapNeedsRestart(
                isListening: self.isListening,
                wantsMicInput: self.wantsMicInput,
                buffers: buffers
            ) else { return }
            guard allowsRebuild, RunningPlatform.isMac else { return }
            self.audioLogger.log(.warning, "Mic tap delivered no audio in \(Self.silentTapTimeout), rebuilding the audio engine")
            self.restartWithFreshEngine()
            // One more check, log only, so the outcome of the rebuild shows.
            if self.isListening { self.armSilentTapWatchdog(allowsRebuild: false) }
        }
    }

    // MARK: - Fresh engine (Mac)

    /// Ends the launch deferral: builds the engine now that microphone
    /// access has been asked.
    private func finishMicrophoneDeferral() {
        guard isAwaitingMicrophoneDecision else { return }
        isAwaitingMicrophoneDecision = false
        // The session comes first: an engine built under the default
        // category gets an input unit with no channels.
        try? configureSessionIfNeeded()
        replaceEngine()
    }

    /// On a Mac the mic tap goes on the input node before the engine starts.
    /// An engine that starts with only the playback chain never opens the
    /// microphone there: a tap added afterwards installs and stays silent.
    /// iPhone and iPad keep starting the engine first.
    nonisolated static func installsTapBeforeEngineStart(isMac: Bool) -> Bool {
        isMac
    }

    /// The Mac start order: session, engine (a new one if asked), tap, start.
    /// Returns `true` when the tap is in place and the engine runs.
    private func startEngineWithMicTap(freshEngine: Bool, isFinalAttempt: Bool) -> Bool {
        do {
            try configureSessionIfNeeded()
        } catch {
            // The retries report the error only if the last one fails too.
            scheduleAudioRetry(delays: Self.audioRecoveryRetryDelays)
            return false
        }

        if freshEngine {
            replaceEngine()
        } else {
            audioEngine.inputNode.removeTap(onBus: 0)
            if audioEngine.isRunning {
                playerNode.stop()
                audioEngine.stop()
            }
        }

        guard installMicTap(on: audioEngine.inputNode, isFinalAttempt: isFinalAttempt) else {
            if !isFinalAttempt { scheduleAudioRetry(delays: Self.micTapRetryDelays) }
            return false
        }
        // So a reset inside the start puts the tap back.
        isListening = true
        do {
            try startEngineIfNeeded()
        } catch {
            audioEngine.inputNode.removeTap(onBus: 0)
            isListening = false
            scheduleAudioRetry(delays: Self.audioRecoveryRetryDelays)
            return false
        }
        audioLogger.log(.info, "Mic tap installed before engine start")
        return isListening
    }

    /// Swaps in a new `AVAudioEngine` and player node.
    private func replaceEngine() {
        NotificationCenter.default.removeObserver(
            self, name: NSNotification.Name.AVAudioEngineConfigurationChange, object: audioEngine
        )
        if audioEngine.isRunning {
            playerNode.stop()
            audioEngine.stop()
        }
        audioEngine = AVAudioEngine()
        playerNode = AVAudioPlayerNode()
        attachPlaybackChain()
        observeEngineConfigurationChanges()
        audioLogger.log(.info, "Audio engine replaced with a fresh one")
    }

    /// Replaces the engine, starts it and puts the mic tap back.
    private func restartWithFreshEngine() {
        inputNode?.removeTap(onBus: 0)
        isListening = false
        guard wantsMicInput else {
            replaceEngine()
            return
        }
        isListening = startEngineWithMicTap(freshEngine: true, isFinalAttempt: false)
    }

    /// True when either side of the input node has no channels or no sample
    /// rate, which is how the node looks when the engine started before
    /// microphone access was granted.
    static func inputNeedsEngineRestart(
        input: (channels: AVAudioChannelCount, sampleRate: Double),
        output: (channels: AVAudioChannelCount, sampleRate: Double)
    ) -> Bool {
        input.channels == 0 || output.channels == 0
            || input.sampleRate <= 0 || output.sampleRate <= 0
    }

    /// Formats to try for the input tap, in order. AVFoundation requires the
    /// tap rate to equal the hardware input rate, so the hardware-side
    /// `inputFormat` goes first. After a route change the node's
    /// `outputFormat` can keep the old rate for a while, and tapping with it
    /// failed with "format.sampleRate == inputHWFormat.sampleRate" (1.3.0 build
    /// 15). It stays as a second attempt for the case where the input side is
    /// rejected instead. Both sides of the node can be stale at once (1.3.0
    /// build 23), so the rate the audio session reports is the last attempt.
    /// Invalid (0 Hz / 0 channel) formats and duplicates are dropped.
    static func tapFormatCandidates(
        input: AVAudioFormat,
        output: AVAudioFormat,
        hardwareSampleRate: Double = 0
    ) -> [AVAudioFormat] {
        var formats = [input, output]
        let channels = input.channelCount > 0 ? input.channelCount : max(output.channelCount, 1)
        if hardwareSampleRate > 0,
           let hardware = AVAudioFormat(standardFormatWithSampleRate: hardwareSampleRate, channels: channels) {
            formats.append(hardware)
        }

        var candidates: [AVAudioFormat] = []
        for format in formats where format.sampleRate > 0 && format.channelCount > 0 {
            let isDuplicate = candidates.contains {
                $0.sampleRate == format.sampleRate && $0.channelCount == format.channelCount
            }
            if !isDuplicate { candidates.append(format) }
        }
        return candidates
    }

    /// Installs the mic tap with the first candidate format the node accepts.
    /// Returns `false` when none worked. The error is logged and published only
    /// on a final attempt. An attempt that will be retried logs a warning.
    private func installMicTap(on inputNode: AVAudioInputNode, isFinalAttempt: Bool = true) -> Bool {
        let input = inputNode.inputFormat(forBus: 0)
        let candidates = Self.tapFormatCandidates(
            input: input,
            output: inputNode.outputFormat(forBus: 0),
            hardwareSampleRate: AVAudioSession.sharedInstance().sampleRate
        )

        guard !candidates.isEmpty else {
            let error = AudioManagerError.invalidInputFormat(
                sampleRate: input.sampleRate,
                channels: input.channelCount
            )
            reportMicTapFailure(error.localizedDescription, isFinalAttempt: isFinalAttempt)
            return false
        }

        var lastError: Error = AudioManagerError.invalidInputFormat(
            sampleRate: input.sampleRate,
            channels: input.channelCount
        )
        for format in candidates {
            do {
                try installInputTap(on: inputNode, format: format)
                micSampleRate = format.sampleRate
                audioLogger.log(.info, "Mic tap installed at \(format.sampleRate) Hz")
                return true
            } catch {
                lastError = error
                audioLogger.log(.warning, "Mic tap rejected at \(format.sampleRate) Hz: \(error.localizedDescription)")
            }
        }

        let wrapped = AudioManagerError.tapInstallationFailed(underlying: lastError)
        reportMicTapFailure(wrapped.localizedDescription, isFinalAttempt: isFinalAttempt)
        return false
    }

    private func reportMicTapFailure(_ message: String, isFinalAttempt: Bool) {
        guard isFinalAttempt else {
            audioLogger.log(.warning, "Mic tap attempt failed, will retry: \(message)")
            return
        }
        audioLogger.log(.error, message)
        audioErrorPublisher.send(message)
    }

    /// Runs `attempt` after each delay until it succeeds. Stops early when a
    /// wait is cancelled. `attempt` receives `true` on the last try, so only that
    /// one reports the failure. Exposed as `internal` for deterministic unit testing.
    @MainActor
    static func retryMicTap(
        delays: [Duration],
        sleep: (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        attempt: (_ isFinalAttempt: Bool) -> Bool
    ) async -> Bool {
        for (index, delay) in delays.enumerated() {
            do {
                try await sleep(delay)
            } catch {
                return false
            }
            if attempt(index == delays.count - 1) { return true }
        }
        return false
    }

    /// Retries the session, the engine and the tap without waiting for the next
    /// activation. With the app already active, `recoverAudioIfNeeded()` does not
    /// fire again, so nothing else would bring them back. A new schedule
    /// replaces the one in flight.
    private func scheduleAudioRetry(delays: [Duration]) {
        micTapRetryTask?.cancel()
        micTapRetryTask = Task { @MainActor [weak self] in
            _ = await AudioManager.retryMicTap(delays: delays) { isFinalAttempt in
                self?.retryAudioSetup(isFinalAttempt: isFinalAttempt) ?? true
            }
        }
    }

    /// Returns `true` when no further attempt is needed.
    @MainActor
    private func retryAudioSetup(isFinalAttempt: Bool) -> Bool {
        guard Self.needsAudioRecovery(
            isSessionConfigured: isSessionConfigured,
            wantsMicInput: wantsMicInput,
            isListening: isListening
        ) else { return true }

        do {
            try ensureSessionAndEngine()
        } catch {
            if isFinalAttempt {
                publishAudioErrorIfActive(error.localizedDescription)
            }
            return false
        }

        guard wantsMicInput, !isListening, let inputNode else {
            audioLogger.log(.info, "Audio setup recovered on retry")
            return true
        }

        inputNode.removeTap(onBus: 0)
        isListening = installMicTap(on: inputNode, isFinalAttempt: isFinalAttempt)
        if isListening {
            audioLogger.log(.info, "Mic tap reinstalled on retry")
        }
        return isListening
    }

    /// Installs the mic tap with `format`, or throws without touching the
    /// current decimator.
    private func installInputTap(on inputNode: AVAudioInputNode, format: AVAudioFormat) throws {
        // Identity rates need no converter; anything else goes through one.
        let decimator = format.sampleRate == sampleRate
            ? nil
            : AudioDecimator(inputRate: format.sampleRate, outputRate: sampleRate)
        if format.sampleRate != sampleRate && decimator == nil {
            throw AudioManagerError.invalidInputFormat(
                sampleRate: format.sampleRate,
                channels: format.channelCount
            )
        }

        // installTap raises an NSException (e.g. -10868, or a sample rate that
        // does not match the hardware). Swift cannot catch it, so route it
        // through the catcher.
        try ObjCExceptionCatcher.catchException {
            self.installTapBlock(on: inputNode, format: format, decimator: decimator)
        }
        self.decimator = decimator
    }

    private func installTapBlock(
        on inputNode: AVAudioInputNode,
        format: AVAudioFormat,
        decimator: AudioDecimator?
    ) {
        inputNode.installTap(
            onBus: 0,
            bufferSize: AVAudioFrameCount(waterfallFFTSize),
            format: format
        ) { [weak self] buffer, _ in
                guard
                    let self,
                    let ptr = buffer.floatChannelData
                else { return }
                self.tapBufferCount.withLock { $0 &+= 1 }
                let rawPeak = Self.peakMagnitude(of: ptr[0], count: Int(buffer.frameLength))
                self.tapPeakLevel.withLock { $0 = max($0, rawPeak) }

                let frameLength = Int(buffer.frameLength)
                let inputPtr = ptr[0]
                let gain = Float(self.gainState.withLock { $0 })
                
                // Use pre-allocated buffer, resizing only if needed
                let output: [Float] = self.micBufferState.withLock { buffer in
                    // Resize buffer if frame size changed (rare)
                    if buffer.count < frameLength {
                        buffer = [Float](repeating: 0, count: frameLength)
                    }
                    
                    // Apply gain using vDSP (in-place style with pre-allocated buffer)
                    var mutableGain = gain
                    vDSP_vsmul(
                        inputPtr,
                        1,
                        &mutableGain,
                        &buffer,
                        1,
                        vDSP_Length(frameLength)
                    )
                    
                    // Return slice of buffer matching actual frame length
                    return Array(buffer.prefix(frameLength))
                }

                // Optimized clipping detection using vDSP
                var maxVal: Float = 0
                vDSP_maxmgv(output, 1, &maxVal, vDSP_Length(frameLength))
                if maxVal >= self.clippingThreshold {
                    self.clippingPublisher.send(true)
                }

                // Publish at `sampleRate`: decimate unless the mic already runs there.
                if let decimator {
                    let resampled = output.withUnsafeBufferPointer { decimator.process($0) }
                    if !resampled.isEmpty {
                        self.audioSamplesPublisher.send(resampled)
                    }
                } else {
                    self.audioSamplesPublisher.send(output)
                }
            }
    }

    @MainActor
    func stopMicInput() {
        audioLogger.log(.info, "stopMicInput called")
        wantsMicInput = false
        micTapRetryTask?.cancel()
        silentTapWatchdog?.cancel()

        if !environment.shouldDisableAudio {
            inputNode?.removeTap(onBus: 0)
        } else {
            fakeSamplesTask?.cancel()
            fakeSamplesTask = nil
        }

        isListening = false
    }

    // MARK: - Gain API

    func setInputGain(_ newValue: Double) {
        let clamped = min(max(newValue, minGain), maxGain)
        gainState.withLock { $0 = clamped }
        audioLogger.log(.info, "Input gain updated to \(clamped)")
    }

    func getCurrentInputGain() -> Double {
        gainState.withLock { $0 }
    }

    func setOutputGain(_ newValue: Double) {
        let clamped = min(max(newValue, minOutputGain), maxOutputGain)
        outputGainState.withLock { $0 = clamped }
        audioLogger.log(.info, "TX output gain updated to \(clamped)")
    }

    func getCurrentOutputGain() -> Double {
        outputGainState.withLock { $0 }
    }

// MARK: - Playback

    /// Play raw Float audioData. Audio data must be floats in native-endian IEEE754 order
    /// at the sample rate matching `self.sampleRate` (the generator/sampleRate used to configure this manager).
    func playAudio(_ audioData: Data) {
        guard !environment.shouldDisableAudio, !isPlaying else { return }
        finishMicrophoneDeferral()

        let nSamples = audioData.count / MemoryLayout<Float>.size
        guard nSamples > 0, audioData.count % MemoryLayout<Float>.size == 0 else {
            let error = AudioManagerError.invalidAudioData
            audioLogger.log(.error, error.localizedDescription)
            audioErrorPublisher.send(error.localizedDescription)
            return
        }

        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(nSamples))
        else { return }

        buffer.frameLength = AVAudioFrameCount(nSamples)

        _ = audioData.withUnsafeBytes {
            memcpy(buffer.floatChannelData![0], $0.baseAddress!, audioData.count)
        }

        var gain = Float(outputGainState.withLock { min(max($0, minOutputGain), maxOutputGain) })
        vDSP_vsmul(buffer.floatChannelData![0], 1, &gain, buffer.floatChannelData![0], 1, vDSP_Length(nSamples))

        // Reactivate session before engine start — recovers from interruptions
        // where the session became inactive between slots. This fails while the
        // app is backgrounded; in that case the engine has no IO cycle and
        // -[AVAudioPlayerNode play] would throw, so abort instead of crashing.
        do {
            try configureSessionIfNeeded()
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            audioLogger.log(.warning, "Audio session activation failed, skipping playback: \(AudioManagerError.diagnosticDescription(of: error))")
            audioErrorPublisher.send(error.localizedDescription)
            return
        }

        do {
            try startEngineIfNeeded()
        } catch {
            audioErrorPublisher.send(error.localizedDescription)
            return
        }

        guard audioEngine.isRunning else {
            let message = "Audio engine not running after start, skipping playback"
            audioLogger.log(.error, message)
            audioErrorPublisher.send(message)
            return
        }

        if Self.playbackChainNeedsRepair(
            isAttached: playerNode.engine != nil,
            playerChannels: playerNode.outputFormat(forBus: 0).channelCount,
            bufferChannels: buffer.format.channelCount
        ) {
            audioLogger.log(.warning, "Playback chain not ready, reattaching the player node")
            attachPlaybackChain()
        }

        // scheduleBuffer raises an NSException on a channel count mismatch or a
        // detached node. Catch it so a broken chain skips this TX instead of
        // crashing the app.
        do {
            try ObjCExceptionCatcher.catchException {
                self.playerNode.scheduleBuffer(buffer) { [weak self] in
                    DispatchQueue.main.async {
                        self?.isPlaying = false
                        // Playback completed successfully — reset the failure gate so a future
                        // genuine engine failure gets a fresh Crashlytics event.
                        self?.engineStartFirstFailureDate = nil
                    }
                }
            }
        } catch {
            audioLogger.log(.error, "playerNode.scheduleBuffer threw: \(error.localizedDescription)")
            audioErrorPublisher.send(error.localizedDescription)
            return
        }

        // play() raises an NSException ("player did not see an IO cycle") when the
        // engine is not actually rendering — e.g. started while backgrounded. Swift
        // cannot catch NSExceptions, so route the call through ObjCExceptionCatcher.
        do {
            try ObjCExceptionCatcher.catchException { self.playerNode.play() }
            isPlaying = true
            audioLogger.log(.info, "Playback started, isPlaying: \(isPlaying)")
        } catch {
            playerNode.stop()
            isPlaying = false
            audioLogger.log(.error, "playerNode.play() threw: \(error.localizedDescription)")
            audioErrorPublisher.send(error.localizedDescription)
        }
    }

    func stopPlayback() {
        playerNode.stop()
        isPlaying = false
        audioLogger.log(.info, "Playback stopped")
    }

    // MARK: - Preview Samples

    private func generateFakeSamples() {
        fakeSamplesTask = Task { [weak self] in
            guard let self else { return }
            while self.isListening {
                let gain = Float(self.gainState.withLock { $0 })
                let samples = (0..<self.waterfallFFTSize).map {_ in 
                    Float.random(in: -0.01...0.01) * gain
                }
                self.audioSamplesPublisher.send(samples)
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }
    }

    // MARK: - Audio Route Change Recovery

    private func observeAudioSessionRouteChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioSessionRouteChange(_:)),
            name: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    /// Exposed as `internal` for deterministic unit testing. Do not call from app code.
    @objc func handleAudioSessionRouteChange(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue)
        else { return }

        // Dispatch to main actor to safely access isListening and other mutable state.
        Task { @MainActor [weak self] in
            self?.handleRouteChange(reason: reason)
        }
    }

    /// Exposed as `internal` for deterministic unit testing. Do not call from app code.
    @MainActor
    func handleRouteChange(reason: AVAudioSession.RouteChangeReason) {
        switch reason {
        case .newDeviceAvailable:
            reconfigureEngineAfterRouteChange(reason: "new device available")
        case .oldDeviceUnavailable:
            reconfigureEngineAfterRouteChange(reason: "device removed")
        case .wakeFromSleep:
            reconfigureEngineAfterRouteChange(reason: "wake from sleep")
        case .categoryChange, .override:
            reconfigureEngineAfterRouteChange(reason: "category/override change")
        case .noSuitableRouteForCategory:
            audioLogger.log(.warning, "Audio route: no suitable route for current session category")
            audioErrorPublisher.send("No audio output available. Check your audio device connection.")
        default:
            audioLogger.log(.debug, "Audio route changed (reason: \(reason.rawValue)) — ignored")
        }
    }

    /// Stops the mic tap, reconfigures the session, and restarts the engine,
    /// then reinstalls the tap using the new hardware format. Called after any
    /// route change or AVAudioEngine I/O configuration change.
    /// Exposed as `internal` for deterministic unit testing. Do not call from app code.
    @MainActor
    func reconfigureEngineAfterRouteChange(reason: String = "unknown") {
        guard !isAwaitingMicrophoneDecision else { return }
        guard !environment.shouldDisableAudio, inputNode != nil else { return }

        // iOS sends engine and route changes as the app goes to the background
        // and comes back. The session cannot be activated then, so leave it for
        // the recovery that runs when the app is active again.
        if Self.shouldDeferSessionWork(
            appState: UIApplication.shared.applicationState,
            isMac: RunningPlatform.isMac
        ) {
            audioLogger.log(.info, "Audio route: \(reason) — app in background, reconfiguring on activation")
            isSessionConfigured = false
            return
        }

        // Prevent re-entrant calls: configureAudioSession() sets category/mode/active
        // which fires new .categoryChange/.override route-change notifications.
        guard !isReconfiguring else {
            audioLogger.log(.debug, "Audio route: \(reason) — skipped (reconfiguration in progress)")
            return
        }

        // Debounce rapid-fire notifications from the OS.
        let now = Date()
        guard now.timeIntervalSince(lastRouteChangeDate) >= routeChangeDebounceInterval else {
            audioLogger.log(.debug, "Audio route: \(reason) — debounced")
            return
        }
        lastRouteChangeDate = now

        micTapRetryTask?.cancel()
        isReconfiguring = true
        defer { isReconfiguring = false }

        audioLogger.log(.info, "Audio route: \(reason) — reconfiguring engine")

        let wasListening = isListening || wantsMicInput

        if wasListening, Self.installsTapBeforeEngineStart(isMac: RunningPlatform.isMac) {
            isSessionConfigured = false
            audioLogger.log(.info, "Restarting the engine with the mic tap after route change")
            isListening = startEngineWithMicTap(freshEngine: false, isFinalAttempt: false)
            if isListening { armSilentTapWatchdog() }
            return
        }

        if wasListening {
            inputNode?.removeTap(onBus: 0)
        }

        do {
            try configureAudioSession()
            try startEngineIfNeeded()
        } catch {
            audioLogger.log(.warning, "Failed to reconfigure after route change: \(AudioManagerError.diagnosticDescription(of: error))")
            // The tap is gone. Retry shortly instead of waiting for the next
            // activation, which may never come with the app already active.
            // The last retry reports the error if it still fails.
            if wasListening {
                isListening = false
                scheduleAudioRetry(delays: Self.audioRecoveryRetryDelays)
            } else {
                publishAudioErrorIfActive(error.localizedDescription)
            }
            return
        }

        guard wasListening, let inputNode else { return }

        audioLogger.log(.info, "Reinstalling mic tap after route change")
        isListening = installMicTap(on: inputNode, isFinalAttempt: false)
        if !isListening {
            scheduleAudioRetry(delays: Self.micTapRetryDelays)
        }
    }

    // MARK: - App Lifecycle Recovery

    private func observeAppDidBecomeActive() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidBecomeActive(_:)),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @objc private func handleAppDidBecomeActive(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.recoverAudioIfNeeded()
        }
    }

    /// Retries the audio setup when the app comes back to the foreground after
    /// the session could not be activated (typically a call at launch), and
    /// brings RX back if it was requested in the meantime.
    /// Exposed as `internal` for deterministic unit testing. Do not call from app code.
    @MainActor
    func recoverAudioIfNeeded() {
        guard !isAwaitingMicrophoneDecision else { return }
        guard !environment.shouldDisableAudio, inputNode != nil else { return }
        guard Self.needsAudioRecovery(
            isSessionConfigured: isSessionConfigured,
            wantsMicInput: wantsMicInput,
            isListening: isListening
        ) else { return }

        audioLogger.log(.info, "App active, retrying audio setup")
        do {
            try ensureSessionAndEngine()
        } catch {
            reportActiveSessionFailureIfNeeded(error)
            scheduleAudioRetry(delays: Self.audioRecoveryRetryDelays)
            return
        }

        if wantsMicInput && !isListening {
            startMicInput()
        }
    }

    /// A session that fails at launch is expected and only logs a warning. Failing
    /// again with the app active is what the user notices, so it records one
    /// non-fatal per failure run. An engine start failure has its own non-fatal.
    /// A call or Siri holding the audio (`'!pri'`), or the app already back in
    /// the background, is the system's doing: those only leave a warning and do
    /// not use up the run's one report.
    @MainActor
    private func reportActiveSessionFailureIfNeeded(_ error: Error) {
        guard Self.shouldReportActiveSessionFailure(
            isSessionConfigured: isSessionConfigured,
            alreadyReported: hasReportedActiveSessionFailure
        ) else { return }

        let level = Self.activeSessionFailureLevel(
            for: error,
            isAppActive: UIApplication.shared.applicationState == .active
        )
        if level == .error {
            hasReportedActiveSessionFailure = true
        }
        audioLogger.log(
            level,
            "Audio session still unavailable with the app active: \(AudioManagerError.diagnosticDescription(of: error))"
        )
    }

    /// Exposed as `internal` for deterministic unit testing.
    static func activeSessionFailureLevel(for error: Error, isAppActive: Bool) -> LogLevel {
        guard isAppActive else { return .warning }
        if let audioError = error as? AudioManagerError, audioError.isInsufficientPriority {
            return .warning
        }
        return .error
    }

    /// Exposed as `internal` for deterministic unit testing.
    static func shouldReportActiveSessionFailure(isSessionConfigured: Bool, alreadyReported: Bool) -> Bool {
        !isSessionConfigured && !alreadyReported
    }

    // MARK: - Engine Configuration Change Recovery

    private func observeEngineConfigurationChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleEngineConfigurationChange(_:)),
            name: NSNotification.Name.AVAudioEngineConfigurationChange,
            object: audioEngine
        )
    }

    @objc private func handleEngineConfigurationChange(_ notification: Notification) {
        Task { @MainActor [weak self] in
            self?.reconfigureEngineAfterRouteChange(reason: "engine hardware config change")
        }
    }

    // MARK: - Audio Session Interruption Recovery

    private func observeAudioSessionInterruptions() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAudioSessionInterruption(_:)),
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance()
        )
    }

    /// Exposed as `internal` for deterministic unit testing. Do not call from app code.
    @objc func handleAudioSessionInterruption(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue)
        else { return }

        switch type {
        case .began:
            if #available(iOS 14.5, *) {
                if let reasonValue = userInfo[AVAudioSessionInterruptionReasonKey] as? UInt,
                   let reason = AVAudioSession.InterruptionReason(rawValue: reasonValue),
                   reason == .builtInMicMuted {
                    audioLogger.log(.info, "Audio session interrupted — built-in microphone muted by hardware switch")
                    return
                }
            }
            audioLogger.log(.info, "Audio session interrupted")
        case .ended:
            let shouldResume = (userInfo[AVAudioSessionInterruptionOptionKey] as? UInt)
                .map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false

            if shouldResume {
                audioLogger.log(.info, "Audio session interruption ended — resuming engine")
                do {
                    try configureAudioSession()
                    try startEngineIfNeeded()
                } catch {
                    audioLogger.log(.warning, "Failed to recover from interruption: \(AudioManagerError.diagnosticDescription(of: error))")
                    // Often delivered while the app is still on its way back
                    // to the foreground. Retry, and let the activation
                    // recovery or the last retry report a real failure.
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        if UIApplication.shared.applicationState == .active || RunningPlatform.isMac {
                            self.scheduleAudioRetry(delays: Self.audioRecoveryRetryDelays)
                        }
                    }
                }
            } else {
                audioLogger.log(.info, "Audio session interruption ended — not resuming")
            }
        @unknown default:
            break
        }
    }

    // MARK: - Cleanup

    func cleanup() {
        fakeSamplesTask?.cancel()
        micTapRetryTask?.cancel()
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.interruptionNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.removeObserver(self, name: NSNotification.Name.AVAudioEngineConfigurationChange, object: nil)
        NotificationCenter.default.removeObserver(self, name: UIApplication.didBecomeActiveNotification, object: nil)
        inputNode?.removeTap(onBus: 0)
        playerNode.stop()
        audioEngine.stop()
        isPlaying = false
        isListening = false
    }

    deinit {
        cleanup()
    }
}
