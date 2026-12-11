//
//  AppStatusBar.swift
//  ft_ham
//
//  The bar at the top of the app: the app name, the RX/TX state, the band
//  and mode menus, CAT, PSK Reporter, band hopping and the UTC
//  clock on one row, with the slot progress across the full width below.
//  It replaces the per-platform headers that showed the name and the slot
//  bar, and the state and clock that iPhone layouts repeated in each tab.
//

import SwiftUI

struct AppStatusBar<Progress: View>: View {
    /// Whether "FT Ham" leads the row. Off on a Mac, where the window title
    /// and the sidebar already name the app.
    var showsAppName = true
    /// Something placed before everything else (the Mac's sidebar button).
    var leading: AnyView? = nil
    /// Where the slot progress goes.
    var progressPlacement: AppStatusBarProgressPlacement = .below
    @ViewBuilder var progress: () -> Progress

    var body: some View {
        VStack(spacing: 6) {
            // The first layout that fits wins: as room runs out the secondary
            // chips lose their text, then the app name goes and the clock gets
            // short, then the state keeps only its dot. The last layout is
            // used even when it does not fit, so its clock may shrink instead
            // of widening the screen.
            ViewThatFits(in: .horizontal) {
                row(.full)
                row(.iconChips)
                row(.compact)
                row(.minimal)
            }
            if progressPlacement == .below { progress() }
        }
        .operatingChromeTypeSize()
    }

    private func row(_ density: AppStatusBarDensity) -> some View {
        HStack(spacing: 10) {
            if let leading { leading }

            if showsAppName, density.showsAppName {
                Text(verbatim: "FT Ham")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .accessibilityAddTraits(.isHeader)
            }

            StatusView(style: density.showsStateText ? .chip : .dot)
                .font(.subheadline)

            BandStatusChip()
            ModeStatusChip()

            SecondaryStatusChips(iconOnly: !density.showsChipText)

            if progressPlacement == .inline {
                progress()
                    .frame(minWidth: 110, idealWidth: 140, maxWidth: .infinity)
                    .padding(.horizontal, 6)
            } else {
                Spacer(minLength: 8)
            }

            ClockView(font: .subheadline, showsLabel: density.showsClockLabel)
                .fixedSize(horizontal: density.clockIsFixed, vertical: true)
        }
        .lineLimit(1)
    }
}

/// Where the status bar shows the slot progress: across the full width under
/// the row, or inside the row (iPhone in landscape, where height is scarce).
enum AppStatusBarProgressPlacement {
    case below, inline
}

// MARK: - Density

/// The status bar's layouts, roomiest first. Each one gives up a little more.
enum AppStatusBarDensity: CaseIterable {
    case full, iconChips, compact, minimal

    var showsAppName: Bool { self == .full || self == .iconChips }
    var showsChipText: Bool { self == .full }
    var showsClockLabel: Bool { self == .full || self == .iconChips }
    var showsStateText: Bool { self != .minimal }
    /// Only the last layout lets the clock shrink below its ideal width.
    var clockIsFixed: Bool { self != .minimal }
}

// MARK: - Secondary chips

/// CAT, PSK Reporter and band hopping: each only while it is in use.
private struct SecondaryStatusChips: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @ObservedObject private var flags = FeatureFlagManager.shared
    @ObservedObject private var premium = PremiumManager.shared
    var iconOnly: Bool

    /// With Premium Propagation, its chip (which opens the
    /// Propagation screen) takes the place of the plain PSK chip, so there is one.
    private var showsPropagationChip: Bool {
        flags.isEnabled(.enablePropagation)
            && premium.isPremiumUnlocked
            && viewModel.pskReporterEnabled
    }

    var body: some View {
        HStack(spacing: 10) {
            if viewModel.catEnabled {
                CATStatusChip(iconOnly: iconOnly)
            }
            if showsPropagationChip {
                PropagationStatusChip(iconOnly: iconOnly)
            } else {
                PSKStatusChip(iconOnly: iconOnly)
            }
            BandHopStatusChip()
        }
    }
}

// MARK: - Band and mode menus

/// "20m" (or the custom dial frequency). Tapping it opens a menu to change
/// band; `selectedBand`'s setter already retunes the rig over CAT. While
/// band hopping runs the bands are locked, with a button to stop it, so a
/// manual pick is not overridden by the next hop without warning.
struct BandStatusChip: View {
    @EnvironmentObject private var viewModel: FT8ViewModel

    private var isHopping: Bool { viewModel.bandHopState != .stopped }

    private var label: String {
        AppStatusBarText.bandLabel(
            band: viewModel.selectedBand,
            customDialHz: viewModel.customDialFrequencyHz
        )
    }

    private var bandSelection: Binding<FT8Message.Band> {
        Binding(
            get: { viewModel.selectedBand },
            set: { newBand in
                guard newBand != viewModel.selectedBand else { return }
                viewModel.selectedBand = newBand
                UsageAnalytics.shared.recordStatusBarSelection(.band)
            }
        )
    }

    var body: some View {
        Menu {
            if isHopping {
                Section(String(localized: "Band hopping is on")) {
                    Button(role: .destructive) {
                        viewModel.bandHopEnabled = false
                    } label: {
                        Label(String(localized: "Stop band hopping"), systemImage: "stop.circle")
                    }
                }
            }

            Picker(String(localized: "Band"), selection: bandSelection) {
                ForEach(FT8Message.Band.validBands, id: \.self) { band in
                    Text(verbatim: AppStatusBarText.menuTitle(
                        band: band,
                        isFT4: viewModel.isFT4,
                        customDialHz: viewModel.customDialFrequencyHz
                    ))
                    .tag(band)
                }
            }
            .pickerStyle(.inline)
            .disabled(isHopping)
        } label: {
            StatusMenuLabel(text: label)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "Change band"))
        .accessibilityLabel(Text(String(localized: "Change band")))
        .accessibilityValue(Text(verbatim: label))
        .accessibilityIdentifier("chip_band")
    }
}

/// "FT8" or "FT4". Tapping it opens a menu to change mode; `isFT4`'s setter
/// restarts a running sequencer on the new slot length and retunes the rig.
struct ModeStatusChip: View {
    @EnvironmentObject private var viewModel: FT8ViewModel

    private var label: String { AppStatusBarText.modeName(isFT4: viewModel.isFT4) }

    private var modeSelection: Binding<Bool> {
        Binding(
            get: { viewModel.isFT4 },
            set: { isFT4 in
                guard isFT4 != viewModel.isFT4 else { return }
                viewModel.isFT4 = isFT4
                UsageAnalytics.shared.recordStatusBarSelection(.mode)
            }
        )
    }

    var body: some View {
        Menu {
            Picker(String(localized: "Mode"), selection: modeSelection) {
                ForEach([false, true], id: \.self) { isFT4 in
                    Text(verbatim: AppStatusBarText.modeMenuTitle(isFT4: isFT4))
                        .tag(isFT4)
                }
            }
            .pickerStyle(.inline)
        } label: {
            StatusMenuLabel(text: label)
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .help(String(localized: "Change mode"))
        .accessibilityLabel(Text(String(localized: "Change mode")))
        .accessibilityValue(Text(verbatim: label))
        .accessibilityIdentifier("chip_mode")
    }
}

/// The band and mode menus' label: the value and a small chevron.
private struct StatusMenuLabel: View {
    let text: String

    var body: some View {
        HStack(spacing: 3) {
            Text(verbatim: text)
                .font(.subheadline.monospacedDigit().weight(.medium))
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(Color.accentColor)
        .fixedSize()
        .contentShape(Rectangle())
    }
}

// MARK: - PSK Reporter chip

/// Shown while decodes in the current mode are being reported. Green once a
/// report went out in the last 10 minutes, orange when none has, red after
/// an error, gray while paused (no station set up). The same states and
/// colors as the Premium Propagation chip (`PropagationStatusChip`), which
/// takes its place when Propagation is on.
struct PSKStatusChip: View {
    @EnvironmentObject private var viewModel: FT8ViewModel
    @ObservedObject private var reporter = PSKReporterStatusSource.shared
    @ObservedObject private var premium = PremiumManager.shared
    var iconOnly = false

    var body: some View {
        if viewModel.pskReporterEnabled,
           viewModel.isPSKReportingCurrentMode,
           !premium.blocksPremiumFeatures {
            // Re-evaluated every 30 s so "active" turns back to "waiting".
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let state = Propagation.indicatorState(
                    isEnabled: viewModel.pskReporterEnabled,
                    reportsCurrentMode: viewModel.isPSKReportingCurrentMode,
                    hasReceiver: viewModel.pskReporterReceiver != nil,
                    lastSuccess: reporter.lastSuccess,
                    lastError: reporter.lastError,
                    now: context.date
                )
                let help = AppStatusBarText.pskHelp(
                    state: state,
                    sent: reporter.sent,
                    lastError: reporter.lastError
                )
                HStack(spacing: 3) {
                    Image(systemName: "dot.radiowaves.up.forward")
                        .font(.caption2)
                    if !iconOnly {
                        Text(verbatim: "PSK")
                            .font(.caption2)
                    }
                }
                .foregroundStyle(PropagationFormat.color(for: state))
                .fixedSize()
                .help(help)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(help))
                .accessibilityIdentifier("chip_psk")
            }
        }
    }
}

// MARK: - Band hopping chip

/// Shown while band hopping runs; orange while a QSO holds the countdown.
struct BandHopStatusChip: View {
    @EnvironmentObject private var viewModel: FT8ViewModel

    var body: some View {
        switch viewModel.bandHopState {
        case .stopped:
            EmptyView()
        case .dwelling:
            chip(color: .accentColor, help: String(localized: "Band hopping is on"))
        case .paused:
            chip(color: .orange, help: String(localized: "Band hopping is paused"))
        }
    }

    private func chip(color: Color, help: String) -> some View {
        Image(systemName: "arrow.triangle.2.circlepath")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(color)
            .fixedSize()
            .help(help)
            .accessibilityLabel(Text(help))
            .accessibilityIdentifier("chip_bandHop")
    }
}

// MARK: - Text

/// The status bar's wording, kept out of the views so it can be tested.
enum AppStatusBarText {
    static func modeName(isFT4: Bool) -> String {
        isFT4 ? "FT4" : "FT8"
    }

    /// "20m"; for the Custom band the dial frequency: "14.074 MHz".
    static func bandLabel(band: FT8Message.Band, customDialHz: Double) -> String {
        band == .custom ? megahertz(customDialHz) : band.rawValue
    }

    /// One row of the mode menu: "FT8  15 s", "FT4  7.5 s".
    static func modeMenuTitle(isFT4: Bool) -> String {
        "\(modeName(isFT4: isFT4))  \(isFT4 ? "7.5" : "15") s"
    }

    /// One row of the band menu: "20m  14.074 MHz". A band with no dial
    /// frequency in this mode shows its name alone.
    static func menuTitle(band: FT8Message.Band, isFT4: Bool, customDialHz: Double) -> String {
        let hz: Double? = band == .custom ? customDialHz : band.frequency(for: isFT4 ? .ft4 : .ft8)
        guard let hz, hz.isFinite, hz > 0 else { return band.rawValue }
        return "\(band.rawValue)  \(megahertz(hz))"
    }

    static func megahertz(_ hz: Double) -> String {
        guard hz.isFinite else { return "— MHz" }
        return String(format: "%.3f MHz", hz / 1_000_000)
    }

    /// The PSK chip's tooltip and VoiceOver label for a dashboard indicator
    /// state, so both chips mean the same thing by each color.
    static func pskHelp(state: PropagationIndicatorState?, sent: Int, lastError: String?) -> String {
        switch state {
        case .error:
            return String(format: String(localized: "PSK Reporter error: %@"), lastError ?? "")
        case .active:
            return String(format: String(localized: "PSK Reporter: %lld reports sent"), Int64(sent))
        case .waiting where sent == 0:
            return String(localized: "PSK Reporter: waiting for the first report")
        case .waiting:
            // Sent before, but nothing in the last 10 minutes.
            return String(format: String(localized: "PSK Reporter: %lld reports sent"), Int64(sent))
        case .paused, nil:
            return String(format: String(localized: "PSK Reporter: %@"), PropagationFormat.title(for: state))
        }
    }
}
