//
//  QuickConfigLayout.swift
//  ft_ham
//
//  Created by Pablo Turrion on 2/12/26.
//

import Foundation

/// A group of controls the operator can show in the Quick config sheet.
/// Raw values are stored in UserDefaults and sent as the analytics `source`,
/// so they must never change.
enum QuickConfigSection: String, CaseIterable, Identifiable {
    case station
    case band
    case messages
    case modeCycle = "mode_cycle"
    case txFrequency = "tx_frequency"
    case audioLevels = "audio_levels"
    case automation
    case waterfall
    case bandHop = "band_hop"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .station: return String(localized: "Station Settings")
        case .band: return String(localized: "Band")
        case .messages: return String(localized: "Quick message generation")
        case .modeCycle: return String(localized: "Mode and TX cycle")
        case .txFrequency: return String(localized: "TX frequency")
        case .audioLevels: return String(localized: "Audio levels")
        case .automation: return String(localized: "Automation")
        case .waterfall: return String(localized: "Waterfall levels")
        case .bandHop: return String(localized: "Band Hopping")
        }
    }

    var systemImage: String {
        switch self {
        case .station: return "person.crop.circle"
        case .band: return "dial.medium"
        case .messages: return "text.bubble"
        case .modeCycle: return "timer"
        case .txFrequency: return "waveform"
        case .audioLevels: return "slider.horizontal.3"
        case .automation: return "wand.and.stars"
        case .waterfall: return "water.waves"
        case .bandHop: return "arrow.triangle.2.circlepath"
        }
    }

    /// Long groups start collapsed so a full sheet still fits on one screen.
    var isCollapsible: Bool {
        switch self {
        case .station, .messages, .audioLevels, .automation, .waterfall: return true
        case .band, .modeCycle, .txFrequency, .bandHop: return false
        }
    }
}

/// The sections the Quick config sheet shows, in order.
///
/// Stored as a comma-separated string of raw values. Unknown ids (from a
/// newer version) and duplicates are dropped when reading, and an empty or
/// unreadable value falls back to the default, so a bad value never leaves
/// the sheet empty.
struct QuickConfigLayout: Equatable {
    /// The UserDefaults key behind the layout.
    static let storageKey = "quickConfigLayout"

    /// At most this many sections, so the sheet never turns into the whole
    /// Settings screen.
    static let maxSections = 6

    /// What the sheet showed before it could be customized.
    static let defaultSections: [QuickConfigSection] = [.station, .band, .messages]
    static let `default` = QuickConfigLayout(sections: defaultSections)

    private(set) var sections: [QuickConfigSection]

    init(sections: [QuickConfigSection]) {
        var seen = Set<QuickConfigSection>()
        self.sections = Array(sections.filter { seen.insert($0).inserted }.prefix(Self.maxSections))
    }

    init(storage: String) {
        let parsed = storage
            .split(separator: ",")
            .compactMap { QuickConfigSection(rawValue: $0.trimmingCharacters(in: .whitespaces)) }
        self.init(sections: parsed.isEmpty ? Self.defaultSections : parsed)
    }

    var storage: String {
        sections.map(\.rawValue).joined(separator: ",")
    }

    var isDefault: Bool { sections == Self.defaultSections }

    var isFull: Bool { sections.count >= Self.maxSections }

    /// Sections that can still be added, in catalog order, limited to the
    /// ones the app can show right now.
    func available(isAvailable: (QuickConfigSection) -> Bool = { _ in true }) -> [QuickConfigSection] {
        QuickConfigSection.allCases.filter { !sections.contains($0) && isAvailable($0) }
    }

    /// The sections to render, skipping any whose feature is not reachable.
    func visible(isAvailable: (QuickConfigSection) -> Bool = { _ in true }) -> [QuickConfigSection] {
        sections.filter(isAvailable)
    }

    /// Adds a section at the end. Returns false when it is already shown or
    /// the layout is full.
    @discardableResult
    mutating func add(_ section: QuickConfigSection) -> Bool {
        guard !sections.contains(section), !isFull else { return false }
        sections.append(section)
        return true
    }

    mutating func remove(_ section: QuickConfigSection) {
        sections.removeAll { $0 == section }
    }

    mutating func remove(atOffsets offsets: IndexSet) {
        for index in offsets.sorted(by: >) where sections.indices.contains(index) {
            sections.remove(at: index)
        }
    }

    /// Same contract as `Array.move(fromOffsets:toOffset:)` in SwiftUI's
    /// `onMove`, without depending on SwiftUI.
    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let valid = source.filter { sections.indices.contains($0) }
        guard !valid.isEmpty else { return }
        let moving = valid.map { sections[$0] }
        let insertAt = destination - valid.filter { $0 < destination }.count
        var remaining = sections
        for index in valid.sorted(by: >) { remaining.remove(at: index) }
        remaining.insert(contentsOf: moving, at: min(max(insertAt, 0), remaining.count))
        sections = remaining
    }

    mutating func reset() {
        sections = Self.defaultSections
    }
}

// MARK: - Analytics

/// The `quick_config` usage events. Kept out of the view so tests can check
/// them with a mock logger. Only section ids are sent, never values.
@MainActor
enum QuickConfigAnalytics {
    static func sheetOpened(analytics: UsageAnalytics = .shared) {
        analytics.recordActionOncePerSession(.quickConfig, .opened)
    }

    static func sectionAdded(_ section: QuickConfigSection, analytics: UsageAnalytics = .shared) {
        analytics.recordAction(.quickConfig, .selected, source: section.rawValue)
    }

    static func sectionRemoved(_ section: QuickConfigSection, analytics: UsageAnalytics = .shared) {
        analytics.recordAction(.quickConfig, .cleared, source: section.rawValue)
    }

    static func layoutReset(analytics: UsageAnalytics = .shared) {
        analytics.recordAction(.quickConfig, .reset)
    }

    /// One `configured` event per edit session that changed something,
    /// with the number of sections now shown.
    static func editingFinished(
        before: QuickConfigLayout,
        after: QuickConfigLayout,
        analytics: UsageAnalytics = .shared
    ) {
        guard before != after else { return }
        analytics.recordAction(.quickConfig, .configured, count: after.sections.count)
    }
}
