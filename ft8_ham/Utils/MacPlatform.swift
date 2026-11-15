//
//  MacPlatform.swift
//  ft_ham
//
//  Created by Pablo Turrion on 11/11/26.
//

import Foundation
import UIKit

/// Facts about the platform the app runs on. The app ships to the Mac as
/// "Designed for iPad", where `userInterfaceIdiom` reports `.pad`, so the
/// idiom alone cannot tell a Mac from an iPad.
enum RunningPlatform {
    /// `true` when the iPad build runs on a Mac with Apple silicon.
    static var isMac: Bool { ProcessInfo.processInfo.isiOSAppOnMac }
}

/// Decides whether reception and transmission keep going while the app is in
/// the background.
///
/// On iPhone and iPad the system suspends a backgrounded app, so the
/// sequencer is stopped on purpose. On a Mac the process keeps running when
/// its window is hidden (Cmd+H) or minimized, and operators expect a QSO to
/// carry on, as it does in desktop FT8 software.
enum BackgroundOperationPolicy {
    static func keepsRadioRunning(isMac: Bool, flagEnabled: Bool) -> Bool {
        isMac && flagEnabled
    }

    /// The policy for this device and the current feature flag.
    @MainActor
    static var current: Bool {
        keepsRadioRunning(
            isMac: RunningPlatform.isMac,
            flagEnabled: FeatureFlagManager.shared.isEnabled(.macBackgroundOperation)
        )
    }
}

// MARK: - App Nap

/// Keeps macOS from throttling the app while the radio runs.
///
/// On a Mac, App Nap slows the timers of an app whose window is hidden,
/// minimized or covered, and the system can sleep while the screen is
/// idle. The sequencer then misses the start of a 15 s (FT8) or 7.5 s (FT4)
/// slot. `isIdleTimerDisabled` only keeps the display on, so an activity
/// is held for as long as the radio is listening or transmitting.
@MainActor
final class SystemActivityAssertion {
    typealias Begin = (_ options: ProcessInfo.ActivityOptions, _ reason: String) -> NSObjectProtocol
    typealias End = (_ token: NSObjectProtocol) -> Void

    /// User initiated work (no App Nap, no idle system sleep) whose timing
    /// matters.
    static let options: ProcessInfo.ActivityOptions = [.userInitiated, .latencyCritical]
    static let reason = "Receiving and transmitting on FT8/FT4 time slots"

    private let isEnabled: Bool
    private let begin: Begin
    private let end: End
    private var token: NSObjectProtocol?

    var isHeld: Bool { token != nil }

    init(
        isEnabled: Bool = RunningPlatform.isMac,
        begin: @escaping Begin = { ProcessInfo.processInfo.beginActivity(options: $0, reason: $1) },
        end: @escaping End = { ProcessInfo.processInfo.endActivity($0) }
    ) {
        self.isEnabled = isEnabled
        self.begin = begin
        self.end = end
    }

    /// Holds the activity while `radioActive` is true. Repeated calls with
    /// the same value do nothing.
    func update(radioActive: Bool) {
        if radioActive, isEnabled, token == nil {
            token = begin(Self.options, Self.reason)
        } else if !radioActive, let token {
            end(token)
            self.token = nil
        }
    }

    deinit {
        if let token { end(token) }
    }
}

// MARK: - Window size

/// Window limits on a Mac. Below the minimum, the TX/RX screen's buttons,
/// message lists and waterfall no longer fit side by side.
enum MacWindowPolicy {
    static let minimumSize = CGSize(width: 720, height: 560)

    /// The minimum to apply to a scene, or `nil` to leave it alone (iPhone
    /// and iPad, where the system sizes the scene).
    static func minimumSize(isMac: Bool) -> CGSize? {
        isMac ? minimumSize : nil
    }
}

extension MacWindowPolicy {
    /// Applies the minimum size to every window scene the app has.
    @MainActor
    static func apply(isMac: Bool = RunningPlatform.isMac) {
        guard let size = minimumSize(isMac: isMac) else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = size
        }
    }
}
