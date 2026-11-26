//
//  MicrophonePermission.swift
//  ft_ham
//
//  Created by Pablo Turrion on 16/11/26.
//

import AVFoundation
import UIKit

/// Microphone access, asked when RX starts if nothing asked before.
///
/// Only the onboarding asked for it. Skipping that step left the app without
/// access: the input delivered only silence and the waterfall stayed black.
enum MicrophonePermission {
    enum State: Equatable {
        case granted
        case denied
        case undetermined
    }

    static var current: State {
        if #available(iOS 17, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return .granted
            case .denied: return .denied
            default: return .undetermined
            }
        }
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    /// What RX start does with the current state.
    enum Action: Equatable {
        case proceed
        case ask
        case explainSettings
    }

    static func action(for state: State) -> Action {
        switch state {
        case .granted: return .proceed
        case .undetermined: return .ask
        case .denied: return .explainSettings
        }
    }

    /// Shows the system prompt. Returns whether access was granted.
    static func request() async -> Bool {
        if #available(iOS 17, *) {
            return await AVAudioApplication.requestRecordPermission()
        }
        return await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { continuation.resume(returning: $0) }
        }
    }

    /// Where access is turned back on: Microphone under Privacy & Security
    /// in System Settings on a Mac, the app's page in Settings elsewhere.
    static func settingsURL(isMac: Bool) -> URL? {
        isMac
            ? URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
            : URL(string: UIApplication.openSettingsURLString)
    }
}
