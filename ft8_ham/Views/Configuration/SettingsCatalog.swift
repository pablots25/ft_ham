//
//  SettingsCatalog.swift
//  ft_ham
//
//  Created by Pablo Turrion on 07/12/26.
//

import Foundation

// MARK: - Destinations

/// Screens reachable from the configuration list. Rows that only trigger an
/// action (help links, the paywall, sheets) are not destinations; they are
/// laid out by hand in `ConfigurationView`.
enum SettingsDestination: String, Hashable, CaseIterable {
    case station, radio, audio, automation, display, alerts, waterfall, reporting, udpServer
    #if canImport(FTHamPremium)
    case catControl, bandHopping, qrzLogbook, loTW, eQSL, iCloudSync
    #endif
    case tutorials
    #if DEBUG
    case debug
    #endif
    case legal

    /// The `screen_view` name of this settings screen.
    var analyticsScreen: AnalyticsScreen {
        switch self {
        case .station: return .settingsStation
        case .radio: return .settingsRadio
        case .audio: return .settingsAudio
        case .automation: return .settingsAutomation
        case .display: return .settingsDisplay
        case .alerts: return .settingsAlerts
        case .waterfall: return .settingsWaterfall
        case .reporting: return .settingsReporting
        case .udpServer: return .settingsUDPServer
        #if canImport(FTHamPremium)
        case .catControl: return .settingsCATControl
        case .bandHopping: return .settingsBandHopping
        case .qrzLogbook: return .settingsQRZ
        case .loTW: return .settingsLoTW
        case .eQSL: return .settingsEQSL
        case .iCloudSync: return .settingsICloudSync
        #endif
        case .tutorials: return .settingsTutorials
        #if DEBUG
        case .debug: return .settingsDebug
        #endif
        case .legal: return .settingsLegal
        }
    }
}

// MARK: - Items

/// One control or heading inside a settings screen, so search can find it
/// by its own name and open the screen that holds it.
struct SettingsEntry: Identifiable, Equatable {
    let title: String
    /// Extra terms the search box should match beyond the title.
    let keywords: [String]
    /// Flag that must be on for the control to exist.
    let flag: FeatureFlag?

    var id: String { title }

    init(_ title: String, keywords: [String] = [], flag: FeatureFlag? = nil) {
        self.title = title
        self.keywords = keywords
        self.flag = flag
    }

    func matches(_ query: String) -> Bool {
        SettingsSearch.matches(query, title: title, keywords: keywords)
    }
}

struct SettingsItem: Identifiable {
    let destination: SettingsDestination
    let title: String
    let systemImage: String
    /// Terms the search box should also match, beyond the title: the
    /// headings and notable controls inside the screen.
    let keywords: [String]
    /// The controls inside the screen, offered by search on their own.
    let entries: [SettingsEntry]
    /// Feature that must be unlocked to open the row; `nil` for free rows.
    let premiumFeature: PremiumFeature?
    /// Flag that must be on for the row to exist at all.
    let flag: FeatureFlag?

    // Stable identity: the catalogue is rebuilt on each body pass, and a fresh
    // UUID per pass would make SwiftUI recreate every row.
    var id: SettingsDestination { destination }

    init(
        _ destination: SettingsDestination,
        title: String,
        systemImage: String,
        keywords: [String] = [],
        entries: [SettingsEntry] = [],
        premium: PremiumFeature? = nil,
        flag: FeatureFlag? = nil
    ) {
        self.destination = destination
        self.title = title
        self.systemImage = systemImage
        self.keywords = keywords
        self.entries = entries
        self.premiumFeature = premium
        self.flag = flag
    }

    func matches(_ query: String) -> Bool {
        SettingsSearch.matches(query, title: title, keywords: keywords)
    }
}

struct SettingsGroup: Identifiable {
    let title: String
    let items: [SettingsItem]
    var id: String { title }
}

// MARK: - Search

/// A search hit: a whole screen, or one control inside it.
struct SettingsSearchMatch: Identifiable, Equatable {
    enum Kind: Equatable {
        case screen
        case entry(title: String)
    }

    let item: SettingsItem
    let kind: Kind
    /// The second line of the row: the group for a screen, the screen for a
    /// control.
    let subtitle: String

    var id: String {
        switch kind {
        case .screen: return item.destination.rawValue
        case .entry(let title): return item.destination.rawValue + "/" + title
        }
    }

    /// What the row shows on its first line.
    var title: String {
        switch kind {
        case .screen: return item.title
        case .entry(let title): return title
        }
    }

    static func == (lhs: SettingsSearchMatch, rhs: SettingsSearchMatch) -> Bool {
        lhs.id == rhs.id && lhs.subtitle == rhs.subtitle
    }
}

enum SettingsSearch {
    /// Case and diacritic insensitive, so "notificacion" finds
    /// "Notificación".
    static func matches(_ query: String, title: String, keywords: [String]) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return false }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return title.range(of: q, options: options) != nil
            || keywords.contains { $0.range(of: q, options: options) != nil }
    }

    /// Screens first, in catalogue order, then the controls inside screens.
    /// A screen that matches still lists its matching controls, which
    /// say more than the screen name alone.
    static func results(
        for query: String,
        in groups: [SettingsGroup],
        includeEntries: Bool,
        isEnabled: (FeatureFlag) -> Bool
    ) -> [SettingsSearchMatch] {
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }

        var screens: [SettingsSearchMatch] = []
        var controls: [SettingsSearchMatch] = []
        for group in groups {
            for item in group.items where item.flag.map(isEnabled) ?? true {
                if item.matches(query) {
                    screens.append(SettingsSearchMatch(item: item, kind: .screen, subtitle: group.title))
                }
                guard includeEntries else { continue }
                for entry in item.entries
                where (entry.flag.map(isEnabled) ?? true) && entry.matches(query) {
                    controls.append(SettingsSearchMatch(
                        item: item,
                        kind: .entry(title: entry.title),
                        subtitle: item.title
                    ))
                }
            }
        }
        return screens + controls
    }
}

// MARK: - Catalogue

/// The rows of the configuration list, in display order. Built from plain
/// inputs so tests can check search and layout without a view.
struct SettingsCatalog {
    /// Flag `settingsDiscoverability`: Alerts gets its own row, Behavior is
    /// called Automation.
    let isDiscoverabilityEnabled: Bool

    var groups: [SettingsGroup] {
        var result = [radioGroup, operatingGroup]
        #if canImport(FTHamPremium)
        result.append(logbookGroup)
        #endif
        return result
    }

    /// Everything search looks through: the list groups plus the rows that
    /// live outside them.
    var searchableGroups: [SettingsGroup] {
        [SettingsGroup(title: String(localized: "Station"), items: [stationItem])] + groups + [
            SettingsGroup(title: String(localized: "Help"), items: [tutorialsItem]),
            SettingsGroup(title: String(localized: "About"), items: [legalItem]),
        ]
    }

    var radioGroup: SettingsGroup {
        var items: [SettingsItem] = [
            .init(.radio,
                  title: String(localized: "Mode & Band"),
                  systemImage: "dial.low",
                  keywords: ["radio", "band", "dial", "frequency", "mode", "ft8", "ft4",
                             "cycle", "even", "odd", "clock", "time", "sync", "sntp"],
                  entries: [
                      .init(String(localized: "Mode and frequency"), keywords: ["ft8", "ft4", "cycle", "even", "odd"]),
                      .init(String(localized: "Band"), keywords: ["dial", "frequency"]),
                      .init(String(localized: "Clock"), keywords: ["time", "sync", "sntp", "utc"]),
                  ]),
            .init(.audio,
                  title: String(localized: "Audio"),
                  systemImage: "waveform",
                  keywords: ["audio", "offset", "tone", "gain", "rx gain", "input",
                             "microphone", "tx output", "level", "vox", "volume", "db",
                             "device", "usb", "interface", "sound card"],
                  entries: [
                      .init(String(localized: "Frequency offset"), keywords: ["tone", "offset", "hz"]),
                      .init(String(localized: "Audio levels"), keywords: ["gain", "input", "output", "vox", "volume"]),
                      .init(String(localized: "Audio device"), keywords: ["usb", "interface", "sound card", "microphone"]),
                  ]),
        ]
        #if canImport(FTHamPremium)
        items += [
            .init(.catControl,
                  title: String(localized: "CAT Control"),
                  systemImage: "dot.radiowaves.left.and.right",
                  keywords: ["rig", "transceiver", "serial", "hamlib", "rigctld", "cat", "udp"],
                  premium: .catControl),
            .init(.bandHopping,
                  title: String(localized: "Band Hopping"),
                  systemImage: "arrow.triangle.2.circlepath",
                  keywords: ["band", "hop", "rotate", "schedule", "cat"],
                  premium: .bandHopping,
                  flag: .enableBandHopping),
        ]
        #endif
        return SettingsGroup(title: String(localized: "Radio"), items: items)
    }

    var operatingGroup: SettingsGroup {
        var items: [SettingsItem] = [
            .init(.automation,
                  title: isDiscoverabilityEnabled
                      ? String(localized: "Automation")
                      : String(localized: "Behavior"),
                  systemImage: "gearshape.2",
                  keywords: ["auto rx", "cq", "reply", "auto-sequence", "sequence",
                             "retries", "pile-up", "pileup", "logging", "hold tx",
                             "transmit", "automation", "automatic", "behavior",
                             "never-worked", "random caller"],
                  entries: [
                      .init(String(localized: "Auto RX at start"), keywords: ["receive", "launch"]),
                      .init(String(localized: "Reply to CQ received"), keywords: ["auto cq", "answer"]),
                      .init(String(localized: "Only if new band/mode"), keywords: ["auto cq", "new"]),
                      .init(String(localized: "Auto-sequence"), keywords: ["sequence", "automatic"]),
                      .init(String(localized: "Random caller in pile-ups"), keywords: ["pileup", "pile-up", "random"]),
                      .init(String(localized: "Prefer never-worked callers"), keywords: ["pileup", "pile-up", "new"]),
                      .init(String(localized: "Auto QSO logging"), keywords: ["log", "logbook"]),
                      .init(String(localized: "Hold TX frequency"), keywords: ["hold tx", "split"]),
                  ]),
            .init(.display,
                  title: String(localized: "Display"),
                  systemImage: "rectangle.3.group",
                  keywords: displayKeywords,
                  entries: displayEntries),
        ]
        if isDiscoverabilityEnabled {
            items.append(.init(.alerts,
                               title: String(localized: "Alerts"),
                               systemImage: "bell.badge",
                               keywords: alertKeywords,
                               entries: alertEntries))
        }
        items += [waterfallItem, reportingItem, udpServerItem]
        return SettingsGroup(title: String(localized: "Operating"), items: items)
    }

    private var waterfallItem: SettingsItem {
        .init(.waterfall,
              title: String(localized: "Waterfall"),
              systemImage: "waveform",
              keywords: ["waterfall", "spectrum", "palette", "color", "colour",
                         "gain", "zero", "level", "flatten", "noise", "tap", "gesture"],
              entries: [
                  .init(String(localized: "Flatten passband"), keywords: ["flatten", "noise"]),
                  .init(String(localized: "Auto level"), keywords: ["level", "gain", "zero"]),
                  .init(String(localized: "Tap a signal to reply"), keywords: ["tap", "gesture", "reply"]),
              ])
    }

    private var reportingItem: SettingsItem {
        .init(.reporting,
              title: ReportingSettingsView.localizedTitle,
              systemImage: "dot.radiowaves.up.forward",
              keywords: ["psk", "pskreporter", "reporting", "spots", "map", "online",
                         "presence", "community", "who hears me", "heard", "dashboard",
                         "antenna", "rig", "transceiver"],
              entries: reportingEntries,
              premium: .pskReporter)
    }

    private var reportingEntries: [SettingsEntry] {
        [
            .init(String(localized: "Report FT8"), keywords: ["psk", "spots"]),
            .init(String(localized: "Report FT4"), keywords: ["psk", "spots"]),
            .init(String(localized: "Antenna (optional)"), keywords: ["antenna"]),
            .init(String(localized: "Radio (optional)"), keywords: ["radio", "rig", "transceiver"],
                  flag: .pskReporterRig),
            .init(String(localized: "Propagation"), keywords: ["heard", "dashboard", "reach", "propagation", "distance"],
                  flag: .enablePropagation),
            .init(String(localized: "Show me online on the map"), keywords: ["online", "presence", "community"],
                  flag: .enablePresence),
        ]
    }

    private var udpServerItem: SettingsItem {
        .init(.udpServer,
              title: UDPServerSettingsView.localizedTitle,
              systemImage: "point.3.connected.trianglepath.dotted",
              keywords: ["wsjt", "wsjt-x", "udp", "gridtracker", "jtalert", "log4om",
                         "macloggerdx", "rumlog", "n1mm", "logger", "network"],
              entries: [
                  .init(String(localized: "Send to loggers and apps"), keywords: ["udp", "logger"]),
              ],
              flag: .enableUDPServer)
    }

    /// With its own Alerts row the alert terms leave Display.
    private var displayKeywords: [String] {
        var keywords = ["view mode", "list", "highlight", "badges", "new grid",
                        "dxcc", "gesture", "double tap", "appearance", "interface",
                        "colors", "colour", "calls to me", "statistics", "hour", "utc"]
        if !isDiscoverabilityEnabled { keywords += alertKeywords }
        return keywords
    }

    private var displayEntries: [SettingsEntry] {
        var entries: [SettingsEntry] = [
            .init(String(localized: "Show TX messages in RX list"), keywords: ["own", "tx"]),
            .init(String(localized: "Highlight new callsigns"), keywords: ["new", "highlight"]),
            .init(String(localized: "Show NEW GRID badge"), keywords: ["grid", "badge"]),
            .init(String(localized: "Show NEW DXCC badge"), keywords: ["dxcc", "badge", "country"]),
            .init(String(localized: "Highlight calls to me"), keywords: ["my call", "calling me"]),
            .init(String(localized: "Message Colors"), keywords: ["color", "colour"]),
            .init(String(localized: "Reply gesture"), keywords: ["double tap", "tap", "accidental"]),
            .init(String(localized: "Hour format"), keywords: ["12", "24", "statistics", "utc"]),
        ]
        if !isDiscoverabilityEnabled { entries += alertEntries }
        return entries
    }

    private var alertKeywords: [String] {
        ["alert", "alerts", "notification", "sound", "vibrate", "haptic",
         "watch", "watched", "watch list", "dxpedition", "star"]
    }

    private var alertEntries: [SettingsEntry] {
        [
            .init(String(localized: "Watched Stations"), keywords: ["watch", "watch list", "dxpedition", "star"]),
            .init(String(localized: "Alert when a watched station is heard"), keywords: ["watch", "alert"]),
            .init(String(localized: "Play a sound"), keywords: ["sound", "alert"]),
            .init(String(localized: "Vibrate"), keywords: ["haptic", "alert"]),
            .init(String(localized: "Show a notification"), keywords: ["notification", "alert"]),
        ]
    }

    #if canImport(FTHamPremium)
    var logbookGroup: SettingsGroup {
        SettingsGroup(title: String(localized: "Logbook"), items: [
            .init(.iCloudSync,
                  title: String(localized: "iCloud Sync"),
                  systemImage: "icloud",
                  keywords: ["icloud", "sync", "backup", "devices", "cloudkit"],
                  premium: .iCloudSync,
                  flag: .enableICloudSync),
            .init(.qrzLogbook,
                  title: String(localized: "QRZ Logbook"),
                  systemImage: "network",
                  keywords: ["qrz", "logbook", "xml", "upload", "log"],
                  premium: .qrzLogbook),
            .init(.loTW,
                  title: String(localized: "LoTW"),
                  systemImage: "checkmark.seal",
                  keywords: ["lotw", "arrl", "certificate", "award"],
                  premium: .lotwSync),
            .init(.eQSL,
                  title: String(localized: "eQSL"),
                  systemImage: "envelope.badge.shield.half.filled",
                  keywords: ["eqsl", "digital", "qsl", "card"],
                  premium: .eqslSync),
        ])
    }
    #endif

    /// Reached through the account row rather than a list row, but still
    /// offered by search.
    var stationItem: SettingsItem {
        .init(.station,
              title: String(localized: "Station"),
              systemImage: "antenna.radiowaves.left.and.right",
              keywords: ["callsign", "grid", "locator", "gps", "11 m", "cb",
                         "swl", "free-text", "cq", "modifier", "pota", "sota"],
              entries: [
                  .init(String(localized: "Free-text callsign"), keywords: ["swl", "free-text"]),
                  .init(String(localized: "Locator"), keywords: ["grid", "gps", "maidenhead"]),
                  .init(String(localized: "CQ Message"), keywords: ["cq", "modifier", "pota", "sota"]),
              ])
    }

    var tutorialsItem: SettingsItem {
        .init(.tutorials,
              title: String(localized: "Tutorials"),
              systemImage: "graduationcap",
              keywords: ["onboarding", "help", "tips", "tutorial", "reset", "tour"],
              entries: [
                  .init(String(localized: "onb_feature_tour"), keywords: ["tour", "features"]),
                  .init(String(localized: "Reset help messages"), keywords: ["tips", "help"]),
                  .init(String(localized: "Show initial tutorial"), keywords: ["onboarding"]),
              ])
    }

    var legalItem: SettingsItem {
        .init(.legal,
              title: String(localized: "Legal & Licenses"),
              systemImage: "hand.raised",
              keywords: ["privacy", "license", "terms", "legal", "open source"])
    }

    #if DEBUG
    var debugItem: SettingsItem {
        .init(.debug,
              title: String(localized: "Debug"),
              systemImage: "ladybug",
              keywords: ["developer", "flags", "feature", "testing"])
    }
    #endif
}

// MARK: - Row summaries

/// The state a settings row shows on its trailing side, as the Settings app
/// does ("FT8 · 20m", "On"). Plain values in, so it is testable.
struct SettingsRowSnapshot {
    var isFT4 = false
    /// The band name, `nil` for a custom or unknown frequency.
    var band: String?
    var automationTogglesOn = 0
    var alertsOn = false
    var pskReporterOn = false
    var udpServerOn = false
    /// The log services and iCloud, as `FeatureStateCollector` reports them.
    var syncStates: [AnalyticsFeature: FeatureUsageState] = [:]
}

enum SettingsRowSummary {
    static func text(for destination: SettingsDestination, snapshot: SettingsRowSnapshot) -> String? {
        switch destination {
        case .radio:
            let mode = snapshot.isFT4 ? "FT4" : "FT8"
            guard let band = snapshot.band else { return mode }
            return "\(mode) · \(band)"
        case .automation:
            return snapshot.automationTogglesOn > 0
                ? String(format: String(localized: "%lld on"), snapshot.automationTogglesOn)
                : onOff(false)
        case .alerts:
            return onOff(snapshot.alertsOn)
        case .reporting:
            return onOff(snapshot.pskReporterOn)
        case .udpServer:
            return onOff(snapshot.udpServerOn)
        #if canImport(FTHamPremium)
        case .qrzLogbook:
            return logService(snapshot.syncStates[.qrzLogbook])
        case .loTW:
            return logService(snapshot.syncStates[.lotwSync])
        case .eQSL:
            return logService(snapshot.syncStates[.eqslSync])
        case .iCloudSync:
            return snapshot.syncStates[.iCloudSync].map { onOff($0 == .on) }
        #endif
        default:
            return nil
        }
    }

    /// On while QSOs upload on their own, Configured with credentials only.
    private static func logService(_ state: FeatureUsageState?) -> String? {
        switch state {
        case .on: return onOff(true)
        case .configured: return String(localized: "Configured")
        case .off: return String(localized: "Not set up")
        case .locked, nil: return nil
        }
    }

    private static func onOff(_ isOn: Bool) -> String {
        isOn ? String(localized: "On") : String(localized: "Off")
    }
}

// MARK: - "New" badges

/// Rows that carry a "New" badge until opened, for operators who updated
/// from a version without them. New installs see no badges: everything is
/// new to them.
enum SettingsNewBadge: String, CaseIterable {
    case alerts
    case udpServer = "udp_server"
    case whoHearsMe = "who_hears_me"

    /// The version that brought the row.
    var introducedIn: String {
        switch self {
        case .alerts, .udpServer, .whoHearsMe: return "1.3.4"
        }
    }

    /// Flags that must be on for the row to show.
    var flags: [FeatureFlag] {
        switch self {
        case .alerts: return [.settingsDiscoverability]
        case .udpServer: return [.settingsDiscoverability, .enableUDPServer]
        case .whoHearsMe: return [.settingsDiscoverability, .enablePropagation]
        }
    }

    /// Whether the row is only there with Premium.
    var needsPremium: Bool { self == .whoHearsMe }

    var destination: SettingsDestination? {
        switch self {
        case .alerts: return .alerts
        case .udpServer: return .udpServer
        case .whoHearsMe: return nil
        }
    }

    /// The analytics `source` when a badged row is opened.
    var analyticsSource: String { "new_badge_\(rawValue)" }
}

enum SettingsNewBadgePolicy {
    static func isShown(
        _ badge: SettingsNewBadge,
        baselineVersion: String,
        seen: Set<String>,
        isPremium: Bool,
        isEnabled: (FeatureFlag) -> Bool
    ) -> Bool {
        guard !seen.contains(badge.rawValue) else { return false }
        guard badge.flags.allSatisfy(isEnabled) else { return false }
        if badge.needsPremium && !isPremium { return false }
        return compareVersions(baselineVersion, badge.introducedIn) == .orderedAscending
    }

    /// Numeric compare of dotted versions; "1.3.4-dev" reads as 1.3.4 and a
    /// missing part as 0.
    static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let parse: (String) -> [Int] = { version in
            let core = version.split(separator: "-").first.map(String.init) ?? version
            return core.split(separator: ".").map { Int($0) ?? 0 }
        }
        let a = parse(lhs), b = parse(rhs)
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
}

/// Remembers which "New" badges were opened and the version the operator
/// had before them.
@MainActor
final class SettingsNewBadgeStore: ObservableObject {
    static let shared = SettingsNewBadgeStore()

    enum Keys {
        static let seen = "settingsNewBadgesSeen"
        static let baselineVersion = "settingsNewBadgesBaselineVersion"
    }

    @Published private(set) var seen: Set<String>
    private let defaults: UserDefaults
    private let currentVersion: () -> String

    init(defaults: UserDefaults = .standard, currentVersion: @escaping () -> String = { Bundle.main.shortVersion }) {
        self.defaults = defaults
        self.currentVersion = currentVersion
        self.seen = Set(defaults.stringArray(forKey: Keys.seen) ?? [])
    }

    var baselineVersion: String {
        defaults.string(forKey: Keys.baselineVersion) ?? currentVersion()
    }

    /// Stores the version the operator came from, once. Call it before
    /// `AppVersionManager.recordInstallBaselineIfNeeded()`: a new install
    /// has no last-seen version yet, so the baseline is this version and
    /// no badge shows.
    func recordBaselineIfNeeded() {
        guard defaults.string(forKey: Keys.baselineVersion) == nil else { return }
        let lastSeen = defaults.string(forKey: AppVersionManager.Keys.lastSeenAppVersion) ?? ""
        defaults.set(lastSeen.isEmpty ? currentVersion() : lastSeen, forKey: Keys.baselineVersion)
    }

    func isShown(_ badge: SettingsNewBadge, isPremium: Bool, isEnabled: (FeatureFlag) -> Bool) -> Bool {
        SettingsNewBadgePolicy.isShown(
            badge,
            baselineVersion: baselineVersion,
            seen: seen,
            isPremium: isPremium,
            isEnabled: isEnabled
        )
    }

    func shownBadges(isPremium: Bool, isEnabled: (FeatureFlag) -> Bool) -> [SettingsNewBadge] {
        SettingsNewBadge.allCases.filter { isShown($0, isPremium: isPremium, isEnabled: isEnabled) }
    }

    /// Clears the badge. Returns whether it was showing, so the caller can
    /// count the open in analytics once.
    @discardableResult
    func markSeen(_ badge: SettingsNewBadge, isPremium: Bool, isEnabled: (FeatureFlag) -> Bool) -> Bool {
        let wasShown = isShown(badge, isPremium: isPremium, isEnabled: isEnabled)
        guard !seen.contains(badge.rawValue) else { return wasShown }
        seen.insert(badge.rawValue)
        defaults.set(seen.sorted(), forKey: Keys.seen)
        return wasShown
    }

    /// Debug screen: shows every badge again, as for someone updating from
    /// 1.3.3.
    func resetForTesting() {
        seen = []
        defaults.removeObject(forKey: Keys.seen)
        defaults.set("1.3.3", forKey: Keys.baselineVersion)
    }
}

// MARK: - Analytics

/// The `settings` usage events. Through here so tests can pass their own
/// `UsageAnalytics`.
@MainActor
enum SettingsAnalytics {
    /// The search box was used (once per session).
    static func recordSearch(analytics: UsageAnalytics = .shared) {
        analytics.recordActionOncePerSession(.settings, .searched)
    }

    /// A search result was opened. The screen name goes in `source`, never
    /// the typed text.
    static func recordSearchResultOpened(_ match: SettingsSearchMatch, analytics: UsageAnalytics = .shared) {
        let kind: String
        switch match.kind {
        case .screen: kind = "screen"
        case .entry: kind = "control"
        }
        analytics.recordAction(.settings, .selected, source: "search_\(kind)_\(match.item.destination.analyticsScreen.rawValue)")
    }

    /// A row with a "New" badge was opened.
    static func recordNewBadgeOpened(_ badge: SettingsNewBadge, analytics: UsageAnalytics = .shared) {
        analytics.recordAction(.settings, .opened, source: badge.analyticsSource)
    }

    /// A Help row or a tip action opened something (`whats_new`,
    /// `feature_tour`, `who_hears_me`, `community`, `tip_<id>`).
    static func recordOpened(_ source: String, analytics: UsageAnalytics = .shared) {
        analytics.recordAction(.settings, .opened, source: source)
    }

    /// A tip appeared on screen (once per session per tip).
    static func recordTipShown(_ tipID: String, analytics: UsageAnalytics = .shared) {
        analytics.recordActionOncePerSession(.settings, .shown, source: "tip_\(tipID)")
    }

    /// The operator closed a tip with its X (once per session per tip).
    static func recordTipDismissed(_ tipID: String, analytics: UsageAnalytics = .shared) {
        analytics.recordActionOncePerSession(.settings, .dismissed, source: "tip_\(tipID)")
    }
}
