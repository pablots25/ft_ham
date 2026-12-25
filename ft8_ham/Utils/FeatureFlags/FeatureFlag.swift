//
//  FeatureFlag.swift
//  ft_ham
//
//  Created by Pablo Turrion on 05/02/26.
//

import Foundation

enum FeatureFlag: String, CaseIterable {
    case showLogsView
    case backgroundToast
    case enableIpadDashboard
    /// "Quick config" sheet opened from the message selector.
    case controlsSheet
    /// The grouped, searchable Configuration screen. On by default: it is
    /// live for everyone, and a device that never reaches Remote Config (a DNS
    /// filter, no network at launch) would otherwise stay on the old screen.
    /// Turning it off remotely still brings the old screen back.
    case newConfigView
    case donationsEnabled
    /// Free-text (type 0.0) transmission loop.
    case enableFreeText
    /// Premium: autonomous band hopping over CAT.
    case enableBandHopping
    /// Premium: iCloud logbook sync.
    case enableICloudSync
    /// Premium: "users online" presence on the map.
    case enablePresence
    /// Waterfall: even/odd slot stripe and greyed-out transmit rows.
    case waterfallSlotContext
    /// Map: "heard me" layer (stations that decoded us, from PSK Reporter).
    case enableHeardMe
    /// Free users: offer Premium at usage milestones (QSO logged, ADIF
    /// export, transmit) instead of the tip prompt.
    case premiumMoments
    /// Ask for an App Store rating after the first few logged QSOs instead
    /// of waiting for a launch count.
    case rateAfterQSO
    /// RX: cut each slot at its UTC boundary on the audio's own time, so a
    /// sequencer the system wakes late (background) still decodes the slot.
    /// Off: slots are cut when the sequencer asks, as in 1.3.1.
    case rxSlotCutOnAudioTime
    /// Premium Statistics: tabbed dashboard with band, mode and station
    /// filters, map and tap-to-see-QSOs. On by default: it ships enabled with
    /// the update (user decision). Turning it off remotely brings back the
    /// single-scroll screen of 1.3.
    case enableStatisticsV2

    /// Premium: Propagation (who hears us and who we hear, distance stats
    /// and a map) and the main-screen reporting chip.
    case enablePropagation
    /// Logbook: a statistics summary card above the QSO list that opens
    /// Statistics (Premium) or the paywall (free users).
    case logbookStatsCard
    /// Network: send decodes, status and logged QSOs in the WSJT-X UDP
    /// format, for GridTracker, JTAlert and loggers.
    case enableUDPServer
    /// Premium: offer PSK Reporter once to operators who never decided
    /// about it (see `PSKReporterOptInPrompt`).
    case pskReporterOptInPrompt
    /// Premium: the operator can add their radio to PSK Reporter reports.
    case pskReporterRig
    /// Statistics: record what the station hears and sends (every operator)
    /// and show it in the "On Air" tab (Premium).
    case enableOperatingHistory
    /// Settings discoverability: Alerts gets its own row, Behavior becomes
    /// Automation, rows show their state and a "New" badge, Help lists
    /// What's New and the feature tour, and TipKit tips point at settings.
    case settingsDiscoverability
    /// Settings: a "Community" row that opens the forum on GitHub.
    case communityLink
    /// After a number of logged QSOs, invite the operator once to share the
    /// station setup on the forum or by email (see `CommunityInvite`).
    case communityInvite
    /// What's New marker for 1.3.5. A patch version does not open What's New
    /// on its own, so the 1.3.5 items carry this flag: only 1.3.5 and later
    /// know it, so older versions never show them and updated users see them
    /// once. Remote Config can turn it off.
    case whatsNew135

    var defaultValue: Bool {
        switch self {
        case .showLogsView:
            #if DEBUG
            return true
            #else
            return false
            #endif
        case .backgroundToast: return false
        case .enableIpadDashboard: return false
        case .newConfigView: return true
        // On everywhere: it only asks, reporting starts when the operator
        // taps "Turn On". Remote Config can still turn it off.
        case .pskReporterOptInPrompt: return true
        case .donationsEnabled: return true
        // Off everywhere, including debug builds: switch it on from the
        // Debug screen (or Remote Config in release) when wanted.
        case .enableFreeText, .controlsSheet, .enableHeardMe: return false
        // Off everywhere until switched on from the Debug screen or Remote Config.
        case .premiumMoments, .rateAfterQSO: return false
        // Off everywhere until the look is settled.
        case .waterfallSlotContext: return false
        // On in debug builds for device testing. Off in release until the
        // Remote Config rollout turns it on: a missing key keeps 1.3.1's behaviour.
        case .rxSlotCutOnAudioTime, .logbookStatsCard, .enableUDPServer, .communityLink,
             .communityInvite, .pskReporterRig:
            #if DEBUG
            return true
            #else
            return false
            #endif
        case .enableStatisticsV2: return true
        case .whatsNew135: return true
        // On everywhere: the Settings search, rows and tips ship with 1.3.4.
        // Remote Config can turn it off.
        case .settingsDiscoverability: return true
        // On everywhere: recording starts with the update, so the On Air tab
        // has history the day a user opens it. Remote Config can turn it off.
        case .enableOperatingHistory: return true
        // Off everywhere, Debug included, until switched on from the Debug
        // screen or Remote Config.
        case .enablePropagation: return false
        case .enableBandHopping, .enableICloudSync, .enablePresence:
            #if DEBUG
            return true
            #else
            return false
            #endif
        }
    }
}
