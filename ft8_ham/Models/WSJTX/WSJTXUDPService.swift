//
//  WSJTXUDPService.swift
//  ft_ham
//
//  Sends FT Ham's decodes, status and logged QSOs to a WSJT-X UDP client
//  (GridTracker, JTAlert, a logger...) and passes back the commands it sends:
//  reply to a station, halt TX.
//
//  WSJT-X clients answer to the address and port the datagrams come from,
//  so one connected UDP socket both sends and receives.
//

import Foundation
import Network

@MainActor
final class WSJTXUDPService {

    static let shared = WSJTXUDPService()

    /// WSJT-X sends a heartbeat every 15 s, and clients drop an instance
    /// they have not heard from for a while.
    static let heartbeatInterval: Duration = .seconds(15)

    /// Called on the main actor for each command a client sends.
    var onCommand: ((WSJTXIncoming) -> Void)?

    private let logger = AppLogger(category: "WSJTX")
    private let queue = DispatchQueue(label: "pts.ft8-ham.wsjtx-udp")
    private var connection: NWConnection?
    private var endpoint: (host: String, port: UInt16)?
    private var heartbeatTask: Task<Void, Never>?
    private var lastStatus: WSJTXStatus?

    private(set) var isRunning = false
    /// The operator wants the link on. A failed socket is retried only then.
    private var wantsRunning = false

    private init() {}

    // MARK: - Lifecycle

    /// Opens the socket to `host:port` and starts the heartbeat. Calling it
    /// again with another destination reconnects.
    func start(host: String, port: UInt16) {
        let host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, port != 0 else {
            logger.warning("WSJT-X UDP not started: missing host or port")
            return
        }
        if isRunning, let endpoint, endpoint.host == host, endpoint.port == port { return }
        stop()
        wantsRunning = true

        guard let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .udp)
        conn.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in self?.handle(state: state) }
        }
        connection = conn
        endpoint = (host, port)
        isRunning = true
        conn.start(queue: queue)
        receive(on: conn)
        logger.info("WSJT-X UDP sending to \(host):\(port)")

        sendHeartbeat()
        heartbeatTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.heartbeatInterval)
                guard !Task.isCancelled else { return }
                self?.sendHeartbeat()
                // Clients that start after us learn the state from here.
                if let status = self?.lastStatus { self?.send(.status(status)) }
            }
        }
    }

    /// Tells the clients FT Ham is going away, then closes the socket.
    func stop() {
        wantsRunning = false
        guard isRunning else { return }
        send(.close)
        heartbeatTask?.cancel()
        heartbeatTask = nil
        connection?.cancel()
        connection = nil
        endpoint = nil
        lastStatus = nil
        isRunning = false
        logger.info("WSJT-X UDP stopped")
    }

    // MARK: - Sending

    /// Sends a status only when something in it changed, as WSJT-X does.
    func sendStatus(_ status: WSJTXStatus) {
        guard status != lastStatus else { return }
        lastStatus = status
        send(.status(status))
    }

    func send(_ message: WSJTXOutgoing) {
        guard isRunning, let connection else { return }
        let data = message.encoded()
        // A client that is not running yet refuses the datagram. That is
        // normal, so send errors are not logged.
        connection.send(content: data, completion: .contentProcessed { _ in })
    }

    private func sendHeartbeat() {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        send(.heartbeat(version: version, revision: build))
    }

    // MARK: - Receiving

    /// How long to wait before listening again after a receive error.
    static let receiveRetryDelay: Duration = .seconds(1)

    private func receive(on conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            if let data, let command = WSJTXIncoming.decode(data) {
                Task { @MainActor in self?.handle(command: command) }
            }
            Task { @MainActor in
                // Keep listening on the same socket while it is ours. A
                // datagram sent before the client was running comes back
                // as "connection refused" on the next receive. That is not
                // fatal: listen again after a moment, or Reply and Halt Tx
                // would never arrive once the client starts.
                if error != nil {
                    try? await Task.sleep(for: Self.receiveRetryDelay)
                }
                guard let self, self.connection === conn else { return }
                self.receive(on: conn)
            }
        }
    }

    private func handle(command: WSJTXIncoming) {
        UsageAnalytics.shared.recordUDPServerClientHeard()
        switch command {
        case .heartbeat:
            sendHeartbeat()
        default:
            onCommand?(command)
        }
    }

    private func handle(state: NWConnection.State) {
        switch state {
        case .failed(let error):
            logger.warning("WSJT-X UDP failed: \(error.localizedDescription)")
            UsageAnalytics.shared.recordServiceError(.udpServer, action: "connect", errorCode: UsageErrorCode.network)
            // Try again with the same destination, e.g. after a network change.
            if wantsRunning, let endpoint {
                isRunning = false
                connection = nil
                heartbeatTask?.cancel()
                let target = endpoint
                Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(5))
                    guard let self, self.wantsRunning, !self.isRunning else { return }
                    self.start(host: target.host, port: target.port)
                }
            }
        default:
            break
        }
    }
}
