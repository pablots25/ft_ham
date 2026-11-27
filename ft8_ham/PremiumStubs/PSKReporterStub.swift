//
//  PSKReporterStub.swift
//  ft_ham
//
//  Created by Pablo Turrion on 01/03/26.
//
//

import Foundation
import Combine

/// Stub PSK Reporter that does nothing
/// Used when premium package is not available
@MainActor
public final class PSKReporterStub: @preconcurrency PSKReporterProtocol {
    public static let shared = PSKReporterStub()
    
    @Published public private(set) var stats = PSKReporterStats()
    @Published public var debugLog: [String] = []
    @Published public var lastError: String?
    @Published public var lastPacket: Data?
    @Published public var lastReport: PSKReporterReport?
    @Published public var isTestMode: Bool = false

    public var decoderSoftware: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "FT Ham v\(version)"
    }

    nonisolated private init() {}
    
    public func submit(_ receptions: [PSKReporterReception], receiver: PSKReporterReceiver) {
        // NO-OP - premium feature not available
    }
    
    public func flushPendingReports() {
        // NO-OP - premium feature not available
    }

    public func sendTestPacket(receiver: PSKReporterReceiver) {
        // NO-OP - premium feature not available
    }
}
