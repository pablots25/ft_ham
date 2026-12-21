//
//  BackgroundGrace.swift
//  ft_ham
//
//  Asks the system for a few seconds of run time while work started on the
//  way to the background (a PSK Reporter flush) leaves the device. Without
//  it iOS can suspend the app before an asynchronous send goes out.
//

import UIKit

@MainActor
final class BackgroundGrace {
    typealias Begin = @MainActor (_ name: String, _ expiration: @escaping @MainActor @Sendable () -> Void) -> UIBackgroundTaskIdentifier
    typealias End = @MainActor (_ identifier: UIBackgroundTaskIdentifier) -> Void
    typealias Schedule = @MainActor (_ delay: TimeInterval, _ work: @escaping @MainActor @Sendable () -> Void) -> Void

    static let shared = BackgroundGrace()

    /// Long enough for a UDP datagram to PSK Reporter, well under the
    /// roughly 30 s iOS grants before it ends the task itself.
    static let defaultDuration: TimeInterval = 5

    private let begin: Begin
    private let end: End
    private let schedule: Schedule
    /// Open tasks by name: a second request while one is open runs its work
    /// under the task already held instead of opening another.
    private var open: [String: UIBackgroundTaskIdentifier] = [:]

    init(
        begin: @escaping Begin = { name, expiration in
            UIApplication.shared.beginBackgroundTask(withName: name) {
                MainActor.assumeIsolated { expiration() }
            }
        },
        end: @escaping End = { UIApplication.shared.endBackgroundTask($0) },
        schedule: @escaping Schedule = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                MainActor.assumeIsolated { work() }
            }
        }
    ) {
        self.begin = begin
        self.end = end
        self.schedule = schedule
    }

    /// Runs `work` now and keeps the app running for `duration` seconds, or
    /// until the system says time is up, whichever comes first.
    func run(_ name: String, duration: TimeInterval = defaultDuration, work: () -> Void) {
        if open[name] == nil {
            let identifier = begin(name) { [weak self] in self?.finish(name) }
            if identifier != .invalid {
                open[name] = identifier
                schedule(duration) { [weak self] in self?.finish(name) }
            }
        }
        work()
    }

    /// Whether a task with this name is being held.
    func isHolding(_ name: String) -> Bool {
        open[name] != nil
    }

    private func finish(_ name: String) {
        guard let identifier = open.removeValue(forKey: name) else { return }
        end(identifier)
    }
}
