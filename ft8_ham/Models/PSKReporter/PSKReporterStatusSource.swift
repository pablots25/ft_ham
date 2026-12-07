//
//  PSKReporterStatusSource.swift
//  ft_ham
//
//  Observable mirror of the PSK Reporter reporter for SwiftUI. The reporter
//  is an existential (`any PSKReporterProtocol`), which a view cannot
//  observe directly.
//

import Foundation
import Combine

@MainActor
final class PSKReporterStatusSource: ObservableObject {
    static let shared = PSKReporterStatusSource(reporter: PremiumFeatures.pskReporter)

    @Published private(set) var sent = 0
    @Published private(set) var lastSuccess: Date?
    @Published private(set) var lastError: String?
    /// Every counter, for the dashboard.
    @Published private(set) var stats = PSKReporterStats()

    private let reporter: any PSKReporterProtocol
    private var cancellable: AnyCancellable?

    init(reporter: any PSKReporterProtocol) {
        self.reporter = reporter
        cancellable = Self.changes(of: reporter)
            // objectWillChange fires before the value changes: read it after.
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.refresh() }
        refresh()
    }

    func refresh() {
        let stats = reporter.stats
        if sent != stats.successful { sent = stats.successful }
        if lastSuccess != stats.lastSuccess { lastSuccess = stats.lastSuccess }
        if lastError != reporter.lastError { lastError = reporter.lastError }
        if self.stats != stats { self.stats = stats }
    }

    private static func changes<R: PSKReporterProtocol>(of reporter: R) -> AnyPublisher<Void, Never> {
        reporter.objectWillChange.map { _ in () }.eraseToAnyPublisher()
    }
}
