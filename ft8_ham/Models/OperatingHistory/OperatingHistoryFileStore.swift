//
//  OperatingHistoryFileStore.swift
//  ft_ham
//
//  Files behind the operating history, off the main actor:
//    OperatingHistory/detail/yyyy-MM-dd.jsonl   one event per line, pruned
//    OperatingHistory/days/yyyy-MM-dd.json      daily summary, kept forever
//

import Foundation

actor OperatingHistoryFileStore {
    let directory: URL
    private let encoder: JSONEncoder
    private let decoder = JSONDecoder()

    init(directory: URL) {
        self.directory = directory
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        self.encoder = encoder
        decoder.dateDecodingStrategy = .secondsSince1970
    }

    static var defaultDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("OperatingHistory", isDirectory: true)
    }

    private var detailDirectory: URL { directory.appendingPathComponent("detail", isDirectory: true) }
    private var daysDirectory: URL { directory.appendingPathComponent("days", isDirectory: true) }

    // MARK: - Detail

    /// Appends events to their day's detail file.
    func append(_ events: [OperatingEvent]) throws {
        guard !events.isEmpty else { return }
        try FileManager.default.createDirectory(at: detailDirectory, withIntermediateDirectories: true)
        let grouped = Dictionary(grouping: events) { OperatingHistoryAggregator.dayKey(for: $0.time) }
        for (day, dayEvents) in grouped {
            var data = Data()
            for event in dayEvents {
                data.append(try encoder.encode(event))
                data.append(0x0A)
            }
            let url = detailDirectory.appendingPathComponent("\(day).jsonl")
            if FileManager.default.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
            } else {
                try data.write(to: url, options: .atomic)
            }
        }
    }

    /// The detail events of one UTC day, oldest first.
    func events(onDay day: String) -> [OperatingEvent] {
        let url = detailDirectory.appendingPathComponent("\(day).jsonl")
        guard let data = try? Data(contentsOf: url) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(OperatingEvent.self, from: Data($0)) }
    }

    /// Deletes detail files of days before `day` (a "yyyy-MM-dd" key).
    /// The daily summaries stay.
    @discardableResult
    func pruneDetail(before day: String) -> Int {
        guard let files = try? FileManager.default.contentsOfDirectory(at: detailDirectory, includingPropertiesForKeys: nil) else {
            return 0
        }
        var removed = 0
        for url in files where url.pathExtension == "jsonl" {
            let name = url.deletingPathExtension().lastPathComponent
            if name < day, (try? FileManager.default.removeItem(at: url)) != nil {
                removed += 1
            }
        }
        return removed
    }

    // MARK: - Summaries

    func save(_ summaries: [OperatingDaySummary]) throws {
        guard !summaries.isEmpty else { return }
        try FileManager.default.createDirectory(at: daysDirectory, withIntermediateDirectories: true)
        for summary in summaries {
            let url = daysDirectory.appendingPathComponent("\(summary.day).json")
            try encoder.encode(summary).write(to: url, options: .atomic)
        }
    }

    func loadSummaries() -> [OperatingDaySummary] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: daysDirectory, includingPropertiesForKeys: nil) else {
            return []
        }
        return files
            .filter { $0.pathExtension == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(OperatingDaySummary.self, from: data)
            }
            .sorted { $0.day < $1.day }
    }

    // MARK: - Delete

    func deleteAll() throws {
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }
}
