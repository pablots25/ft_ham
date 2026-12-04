//
//  FT8ViewModel+CAT.swift
//  ft_ham
//
//  Created by Pablo Turrion on 26/02/26.
//

import Foundation
import Combine

extension FT8ViewModel {

    // MARK: - CAT Status Observation

    /// Subscribes to the CAT controller's connection-state stream so the UI can
    /// show a live status indicator. Safe to call for the stub build (emits false).
    @MainActor
    func setupCatStatusObserver() {
        catConnected = catController.isConnected
        catController.connectionStatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] connected in
                guard let self else { return }
                UsageAnalytics.shared.catConnectionChanged(connected)
                if self.catConnected != connected { self.catConnected = connected }
                // A restored connection clears a stale error state.
                if connected, !self.catStatusOK { self.catStatusOK = true }
            }
            .store(in: &cancellables)
    }

    /// Records a CAT failure for the status UI. On a PTT failure it also raises a
    /// one-time banner (until the next successful key) so the operator is told to
    /// check rigctld / rely on VOX, without spamming a banner every TX slot.
    @MainActor
    private func recordCatFailure(_ message: String, isPTT: Bool) {
        UsageAnalytics.shared.recordServiceError(
            .catControl,
            action: isPTT ? "ptt" : "command",
            errorCode: UsageErrorCode.commandFailed
        )
        catStatusOK = false
        catLastError = message
        catConnected = catController.isConnected
        if isPTT, !catPTTFailureNotified {
            catPTTFailureNotified = true
            toast = .warning(String(localized: "cat_ptt_failed_toast"))
        }
    }

    /// Clears CAT error state after a successful operation.
    @MainActor
    private func recordCatSuccess(isPTT: Bool) {
        catStatusOK = true
        catLastError = nil
        catConnected = catController.isConnected
        if isPTT { catPTTFailureNotified = false }
    }

    @MainActor
    func setCatPTT(_ enabled: Bool, reason: String) {
        guard catEnabled, catPTTEnabled else { return }
        let host = catHost.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        guard let port = catPortValue(), !host.isEmpty else { return }

        Task { @MainActor in
            let response = await catController.setPTT(enabled: enabled, host: host, port: port)
            if response.success {
                recordCatSuccess(isPTT: true)
            } else {
                let message = response.errorMessage ?? "unknown"
                appLogger.warning("CAT PTT failed (\(reason)): \(message)")
                recordCatFailure(message, isPTT: true)
            }
        }
    }

    @MainActor
    func sendCatFrequency(reason: String) {
        guard catEnabled, catSyncFrequency else { return }
        let host = catHost.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines)
        guard let port = catPortValue(), !host.isEmpty else { return }
        guard let dialHz = catDialFrequencyHz() else { return }
        // Record send time before the async call so polling is suppressed immediately
        lastCatSendDate = Date()
        Task { @MainActor in
            let response = await catController.setFrequency(frequency: dialHz, host: host, port: port)
            if response.success {
                recordCatSuccess(isPTT: false)
            } else {
                let message = response.errorMessage ?? "unknown"
                appLogger.warning("CAT frequency failed (\(reason)): \(message)")
                recordCatFailure(message, isPTT: false)
            }
        }
    }

    @MainActor
    func scheduleCatFrequencyUpdate(reason: String) {
        guard catEnabled, catSyncFrequency else { return }
        catFrequencyUpdateWorkItem?.cancel()

        let workItem = DispatchWorkItem { [weak self] in
            self?.sendCatFrequency(reason: reason)
        }
        catFrequencyUpdateWorkItem = workItem

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: workItem)
    }

    @MainActor
    var catDialFrequencyMHz: Double? {
        guard let hz = catDialFrequencyHz() else { return nil }
        return Double(hz) / 1_000_000.0
    }

    @MainActor
    private func catDialFrequencyHz() -> Int64? {
        let mode: FT8Message.FT8MessageMode = isFT4 ? .ft4 : .ft8
        let baseHz: Double
        if let known = selectedBand.frequency(for: mode) {
            baseHz = known
        } else {
            // .custom or .unknown — use the stored custom dial frequency directly
            guard customDialFrequencyHz > 0 else { return nil }
            baseHz = customDialFrequencyHz
        }
        let offset = catApplyAudioOffset ? frequency : 0
        return Int64((baseHz + offset).rounded())
    }

    private func catPortValue() -> UInt16? {
        guard catPort > 0, catPort <= 65_535 else { return nil }
        return UInt16(catPort)
    }

    // MARK: - Frequency Polling (Radio → App)

    /// Called once during app init to kick off polling and pre-warm the connection if already configured.
    @MainActor
    func startCatFrequencyPollingIfNeeded() {
        guard catEnabled else { return }
        connectCatController()
        if catSyncFrequency {
            startCatFrequencyPolling()
        }
    }

    /// Opens the persistent CAT connection using the current host/port settings.
    @MainActor
    func connectCatController() {
        guard !PremiumManager.shared.blocksPremiumFeatures else { return }
        let host = catHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = catPortValue(), !host.isEmpty else { return }
        catController.connect(host: host, port: port)
    }

    /// Starts a 2-second repeating timer that polls the rig frequency and syncs the app.
    @MainActor
    func startCatFrequencyPolling() {
        stopCatFrequencyPolling()
        guard catEnabled, catSyncFrequency, !PremiumManager.shared.blocksPremiumFeatures else { return }
        catPollingTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.pollCatFrequency() }
        }
        appLogger.debug("CAT frequency polling started (2s interval)")
    }

    /// Writes the three CAT status properties only when they actually change,
    /// so the periodic poll does not publish `objectWillChange` needlessly.
    @MainActor
    internal func setCatStatus(connected: Bool, ok: Bool, error: String?) {
        if catConnected != connected { catConnected = connected }
        if catStatusOK != ok { catStatusOK = ok }
        if catLastError != error { catLastError = error }
    }

    @MainActor
    func stopCatFrequencyPolling() {
        catPollingTimer?.invalidate()
        catPollingTimer = nil
    }

    /// Whether a frequency poll goes out now. Not while disconnected: the
    /// controller reconnects by itself with backoff, and a poll every 2 s on
    /// top of that only opened more failing connections and filled the log.
    nonisolated static func shouldPollCatFrequency(
        isEnabled: Bool,
        syncsFrequency: Bool,
        isTransmitting: Bool,
        isConnected: Bool
    ) -> Bool {
        isEnabled && syncsFrequency && !isTransmitting && isConnected
    }

    /// Queries the rig frequency and updates the app if the radio was tuned externally.
    @MainActor
    private func pollCatFrequency() {
        guard Self.shouldPollCatFrequency(
            isEnabled: catEnabled,
            syncsFrequency: catSyncFrequency,
            isTransmitting: isTransmitting,
            isConnected: catController.isConnected
        ) else { return }
        // Suppress poll for 1.5 s after the app sent a frequency to avoid echoing it back
        if let sendDate = lastCatSendDate, Date().timeIntervalSince(sendDate) < 1.5 { return }

        let host = catHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let port = catPortValue(), !host.isEmpty else { return }

        catPollingTask?.cancel()
        catPollingTask = Task {
            let response = await catController.getFrequency(host: host, port: port)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self else { return }
                // Keep the status indicator current from the poll result. Only
                // write when the value changes: this runs every 2 s and each
                // @Published write invalidates every view observing the VM.
                self.setCatStatus(
                    connected: self.catController.isConnected,
                    ok: response.success,
                    error: response.success ? nil : (response.errorMessage ?? "unknown")
                )
                if !response.success { return }
                if let polledHz = Int64(response.response.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    self.applyPolledFrequency(polledHz)
                }
            }
        }
    }

    /// Applies a frequency polled from the rig to the app's band/frequency state.
    /// `internal` (not private) so unit tests can exercise this path directly.
    @MainActor
    func applyPolledFrequency(_ polledHz: Int64) {
        if let sendDate = lastCatSendDate, Date().timeIntervalSince(sendDate) < 1.5 { return }

        // Remove audio offset if it was added on send, to get the true dial frequency
        let audioOffsetHz: Int64 = catApplyAudioOffset ? Int64(frequency.rounded()) : 0
        let baseDialHz = polledHz - audioOffsetHz

        // Determine current known dial Hz for comparison
        let mode: FT8Message.FT8MessageMode = isFT4 ? .ft4 : .ft8
        let currentDialHz: Int64
        if selectedBand == .custom {
            currentDialHz = Int64(customDialFrequencyHz.rounded())
        } else if let known = selectedBand.frequency(for: mode) {
            currentDialHz = Int64(known.rounded())
        } else {
            currentDialHz = Int64(customDialFrequencyHz.rounded())
        }

        // Only react when the rig has moved by more than 10 Hz (filters VFO noise / rounding)
        guard abs(baseDialHz - currentDialHz) > 10 else { return }

        appLogger.info("CAT poll: rig=\(polledHz) Hz, app=\(currentDialHz) Hz — updating app")

        // Guard so updating selectedBand/customDialFrequencyHz doesn't re-send to the rig
        isCatPollingUpdate = true
        defer { isCatPollingUpdate = false }

        let detectedBand = FT8Message.Band.fromFrequency(Double(baseDialHz))
        if detectedBand != .unknown,
           let bandFreq = detectedBand.frequency(for: mode),
           abs(Int64(bandFreq.rounded()) - baseDialHz) < 200 {
            // Radio is at a standard FT8/FT4 dial frequency — switch to that band
            selectedBand = detectedBand
        } else {
            // Non-standard or unknown band — remember exact frequency via Custom
            customDialFrequencyHz = Double(baseDialHz)
            selectedBand = .custom
        }
    }
}
