//
//  FT8ViewModel+WSJTX.swift
//  ft_ham
//
//  Connects the view model to `WSJTXUDPService`: decodes, status and logged
//  QSOs go out in the WSJT-X UDP format, and a client's "reply to this
//  station" and "halt TX" come back in.
//

import Foundation
import Combine

extension FT8ViewModel {

    /// The link runs when the operator turned it on and the
    /// `enableUDPServer` flag allows it.
    var isUDPServerActive: Bool {
        udpServerEnabled && FeatureFlagManager.shared.isEnabled(.enableUDPServer)
    }

    /// Starts, restarts or stops the link from the current settings.
    @MainActor
    func updateUDPServerLink() {
        let service = WSJTXUDPService.shared
        guard isUDPServerActive,
              let port = UInt16(exactly: udpServerPort), port > 0 else {
            service.stop()
            return
        }
        service.onCommand = { [weak self] command in
            self?.handleWSJTXCommand(command)
        }
        service.start(host: udpServerHost, port: port)
        sendWSJTXStatus()
    }

    /// Called once from `init`.
    @MainActor
    func setupUDPServer() {
        updateUDPServerLink()

        // TX state, the station we work and the mode all show in the
        // client's status. Sent on change only (see `sendStatus`).
        $isTransmitting.map { _ in () }
            .merge(with: $transmitLoopActive.map { _ in () })
            .merge(with: qsoManager.$lockedDXCallsign.map { _ in () })
            .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.sendWSJTXStatus() }
            .store(in: &cancellables)

        // Remote Config can turn the flag on or off after launch. Starting
        // again with the same destination does nothing.
        FeatureFlagManager.shared.$values
            .map { _ in () }
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateUDPServerLink() }
            .store(in: &cancellables)
    }

    // MARK: - Outgoing

    /// Sends one slot's decodes. Our own transmissions and the slot
    /// separators are left out.
    @MainActor
    func sendWSJTXDecodes(_ messages: [FT8Message]) {
        guard isUDPServerActive else { return }
        let service = WSJTXUDPService.shared
        for decode in Self.wsjtxDecodes(from: messages, isFT4: isFT4) {
            service.send(.decode(decode))
        }
        sendWSJTXStatus()
    }

    /// The Decode messages for `messages`. Pure, for unit tests.
    nonisolated static func wsjtxDecodes(from messages: [FT8Message], isFT4: Bool) -> [WSJTXDecode] {
        messages.compactMap { message in
            guard !message.isTX, message.msgType != .internalTimestamp,
                  message.measuredSNR.isFinite, message.timeOffset.isFinite,
                  message.frequency.isFinite, message.frequency >= 0 else { return nil }
            return WSJTXDecode(
                isNew: true,
                timeMilliseconds: QDataStreamWriter.millisecondsSinceMidnightUTC(message.timestamp),
                snr: Int32(clamping: Int(message.measuredSNR.rounded())),
                deltaTimeSeconds: message.timeOffset,
                deltaFrequencyHz: UInt32(clamping: Int(message.frequency.rounded())),
                mode: WSJTXProtocol.decodeModeSymbol(isFT4: message.mode == .ft4),
                message: message.text
            )
        }
    }

    @MainActor
    func sendWSJTXStatus() {
        guard isUDPServerActive else { return }
        let mode = WSJTXProtocol.modeName(isFT4: isFT4)
        let snr = qsoManager.lastReceivedSNR
        let report = snr == Int.min ? "" : String(format: "%+03ld", snr)
        let status = WSJTXStatus(
            dialFrequencyHz: Self.wsjtxHz(effectiveDialFrequencyHz),
            mode: mode,
            dxCall: dxCallsign,
            report: report,
            txMode: mode,
            txEnabled: transmitLoopActive,
            transmitting: isTransmitting,
            decoding: isListening,
            rxDF: UInt32(clamping: Self.wsjtxHz(frequency)),
            txDF: UInt32(clamping: Self.wsjtxHz(frequency)),
            deCall: callsign,
            deGrid: locator,
            dxGrid: dxLocator,
            trPeriodSeconds: isFT4 ? 7 : 15,
            txMessage: activeTXMessage?.text ?? ""
        )
        WSJTXUDPService.shared.sendStatus(status)
    }

    /// Sends a logged QSO both ways WSJT-X does: the QSO Logged message for
    /// helpers such as GridTracker, and the ADIF record for loggers.
    @MainActor
    func sendWSJTXLoggedQSO(_ entry: LogEntry) {
        guard isUDPServerActive else { return }
        let service = WSJTXUDPService.shared
        service.send(.qsoLogged(Self.wsjtxQSOLogged(from: entry, myCall: callsign, myGrid: locator)))
        let adif = LogSyncManager.shared.buildSingleEntryADIF(entry)
        service.send(.loggedADIF("<adif_ver:5>3.1.0\n<programid:6>FT Ham\n<EOH>\n" + adif))
        UsageAnalytics.shared.recordUDPServerCommand(.qsoLogged)
    }

    nonisolated static func wsjtxQSOLogged(from entry: LogEntry, myCall: String, myGrid: String) -> WSJTXQSOLogged {
        WSJTXQSOLogged(
            dateTimeOff: entry.date,
            dxCall: entry.callsign,
            dxGrid: entry.grid,
            txFrequencyHz: wsjtxHz(entry.frequencyHz),
            mode: entry.mode,
            reportSent: entry.rstSent,
            reportReceived: entry.rstRcvd,
            dateTimeOn: entry.date,
            myCall: entry.stationCallsign ?? myCall,
            myGrid: myGrid
        )
    }

    /// A frequency in whole hertz. Unknown, negative or non-finite is 0.
    nonisolated static func wsjtxHz(_ hz: Double?) -> UInt64 {
        guard let hz, hz.isFinite, hz > 0, hz < Double(UInt64.max) else { return 0 }
        return UInt64(hz.rounded())
    }

    // MARK: - Incoming

    @MainActor
    func handleWSJTXCommand(_ command: WSJTXIncoming) {
        switch command {
        case let .reply(_, _, _, deltaFrequency, _, text, _, _):
            // The client sends back a decode it got from us: answer the
            // most recent one with the same text.
            guard let message = Self.messageToReply(
                text: text, deltaFrequency: deltaFrequency, in: receivedMessages
            ) else {
                appLogger.info("WSJT-X reply ignored: no decode matches '\(text)'")
                return
            }
            appLogger.info("WSJT-X client asked to reply to \(message.callsign ?? "?")")
            reply(to: message)
            UsageAnalytics.shared.recordUDPServerCommand(.reply)
        case .haltTx(let autoTxOnly):
            appLogger.info("WSJT-X client asked to halt TX (auto TX only: \(autoTxOnly))")
            UsageAnalytics.shared.recordUDPServerCommand(autoTxOnly ? .haltAutoTX : .haltTX)
            if autoTxOnly {
                if transmitLoopActive { toggleTransmit() }
            } else {
                stopCurrentTX()
            }
        case .heartbeat, .clear:
            break
        }
    }

    /// The newest received decode with `text`, preferring one near
    /// `deltaFrequency` when the same text was decoded twice.
    nonisolated static func messageToReply(
        text: String, deltaFrequency: UInt32, in messages: [FT8Message]
    ) -> FT8Message? {
        let wanted = text.trimmingCharacters(in: .whitespaces)
        let candidates = messages.filter {
            !$0.isTX && $0.allowsReply
                && $0.text.trimmingCharacters(in: .whitespaces) == wanted
        }
        return candidates.min { lhs, rhs in
            let l = abs(lhs.frequency - Double(deltaFrequency))
            let r = abs(rhs.frequency - Double(deltaFrequency))
            return l == r ? lhs.timestamp > rhs.timestamp : l < r
        }
    }
}
