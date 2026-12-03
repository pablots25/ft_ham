//
//  MacLayout.swift
//  ft_ham
//
//  Created by Pablo Turrion on 15/11/26.
//

import SwiftUI

// MARK: - Layout policy

/// Layout decisions that differ on a Mac. iPhone and iPad keep their layout:
/// every rule here returns the iOS behavior unless `isMac` is true.
enum MacLayoutPolicy {
    /// The Mac uses a sidebar instead of the tab bar. The window is at least
    /// 720 pt wide (`MacWindowPolicy`), so there is always room for it.
    static func usesSidebar(isMac: Bool) -> Bool {
        isMac
    }

    /// Space above and below the TX/RX buttons over the full-screen
    /// waterfall. On a Mac the header has no divider, so the buttons get
    /// room of their own instead of touching the header and the waterfall.
    static func buttonBarPadding(isMac: Bool) -> (top: CGFloat, bottom: CGFloat) {
        isMac ? (12, 12) : (0, 4)
    }

    /// Room above a settings screen shown next to the settings list.
    static let settingsDetailTopPadding: CGFloat = 16

    /// How far the detail column is set in from the sidebar's edge, so the
    /// sidebar's safe area does not reach its lists and tables.
    static let detailLeadingInset: CGFloat = 1

    /// The split view visibility for the stored sidebar choice.
    static func splitVisibility(showsSidebar: Bool) -> NavigationSplitViewVisibility {
        showsSidebar ? .all : .detailOnly
    }

    /// The stored sidebar choice for a visibility the split view reports.
    static func showsSidebar(for visibility: NavigationSplitViewVisibility) -> Bool {
        visibility != .detailOnly
    }

    /// Share of the dashboard's right column the waterfall gets when the map
    /// is shown. The waterfall is what an operator watches.
    static let waterfallShare: CGFloat = 0.65

    /// Heights of the waterfall and map panels in the dashboard's right
    /// column. Without the map the waterfall takes all of it.
    static func dashboardHeights(total: CGFloat, spacing: CGFloat, showsMap: Bool) -> (waterfall: CGFloat, map: CGFloat) {
        let usable = max(total, 0)
        guard showsMap else { return (usable, 0) }
        let panels = max(usable - spacing, 0)
        let waterfall = (panels * waterfallShare).rounded()
        return (waterfall, panels - waterfall)
    }

    /// An empty received list on a Mac says how to start, instead of only
    /// "No messages". Once RX runs, the list is just waiting for decodes.
    static func showsStartRXHint(isMac: Bool, isReceivedList: Bool, isReceiving: Bool) -> Bool {
        isMac && isReceivedList && !isReceiving
    }

    /// The label on the waterfall's TX marker. On a Mac it says what the
    /// shaded band is: "TX 1500 Hz". Elsewhere it stays "1500 Hz".
    static func txMarkerLabel(hz: Double, isMac: Bool) -> String {
        let value = String(format: "%.0f Hz", locale: Locale(identifier: "en_US_POSIX"), hz)
        return isMac ? "TX " + value : value
    }

    /// List rows on iOS are at least 44 pt tall for touch. With a pointer, a
    /// denser list fits more decodes, as desktop software does.
    static func minListRowHeight(isMac: Bool) -> CGFloat? {
        isMac ? 24 : nil
    }
}

// MARK: - Sidebar items

extension AppTab: Identifiable {
    var id: Int { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .transmissions: return "TX/RX"
        case .waterfall: return "Waterfall"
        case .map: return "Map"
        case .logbook: return "Logbook"
        case .configuration: return "Configuration"
        }
    }

    var systemImage: String {
        switch self {
        case .transmissions: return "antenna.radiowaves.left.and.right"
        case .waterfall: return "waveform"
        case .map: return "map.fill"
        case .logbook: return "book"
        case .configuration: return "gearshape"
        }
    }
}

// MARK: - Text size

/// The app's own text size on a Mac. An iPad app on a Mac does not follow the
/// system text size, so Cmd+Plus, Cmd+Minus and Cmd+0 change it, as in
/// desktop apps. Dynamic Type keeps working on iPhone and iPad.
///
/// An iPad app on a Mac resolves every text style at its fixed Mac size, so
/// a Dynamic Type override changes nothing there. The size zooms the whole
/// window instead (see `MacWindowZoom`), which also enlarges the tables,
/// the map and the controls, as zooming does in desktop apps.
@MainActor
final class MacTextSize: ObservableObject {
    static let shared = MacTextSize()

    static let storageKey = "macTextSizeStep"

    /// The sizes the commands step through, smallest first.
    nonisolated static let steps: [DynamicTypeSize] = [
        .xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge,
        .accessibility1, .accessibility2, .accessibility3
    ]

    /// The window zoom of each step, in the order of `steps`. `1` is the
    /// default size.
    nonisolated static let scales: [CGFloat] = [0.8, 0.87, 0.93, 1.0, 1.1, 1.2, 1.3, 1.45, 1.6, 1.8]

    /// `.large` is the system default size.
    static let defaultIndex = 3

    @Published private(set) var index: Int

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.object(forKey: Self.storageKey) as? Int
        index = Self.clamped(stored ?? Self.defaultIndex)
    }

    var size: DynamicTypeSize { Self.steps[index] }
    /// The window zoom for the current step.
    var scale: CGFloat { Self.scales[index] }
    var canEnlarge: Bool { index < Self.steps.count - 1 }
    var canShrink: Bool { index > 0 }
    var isDefault: Bool { index == Self.defaultIndex }

    func enlarge() { set(index + 1) }
    func shrink() { set(index - 1) }
    func reset() { set(Self.defaultIndex) }

    private func set(_ newIndex: Int) {
        let value = Self.clamped(newIndex)
        guard value != index else { return }
        index = value
        defaults.set(value, forKey: Self.storageKey)
        UsageAnalytics.shared.recordAction(.macTextSize, .selected, source: MacUsageSource.textSize(index: value))
    }

    nonisolated static func clamped(_ value: Int) -> Int {
        min(max(value, 0), steps.count - 1)
    }
}

/// Applies the Mac text size to the whole window. Does nothing elsewhere.
private struct MacTextSizeModifier: ViewModifier {
    @ObservedObject private var textSize = MacTextSize.shared

    func body(content: Content) -> some View {
        if RunningPlatform.isMac {
            content.background(MacWindowZoomView(scale: textSize.scale))
        } else {
            content
        }
    }
}

/// Zooms a whole window: the window is scaled up and laid out in a smaller
/// size, so it still fills its frame on screen. Sheets, popovers and alerts
/// live in the same window and zoom with it.
enum MacWindowZoom {
    /// The size the window lays out in so that, scaled by `scale`, it fills
    /// `windowSize`.
    static func layoutSize(windowSize: CGSize, scale: CGFloat) -> CGSize {
        guard scale > 0 else { return windowSize }
        return CGSize(width: windowSize.width / scale, height: windowSize.height / scale)
    }

    /// Scales `window` by `scale` inside a window of `windowSize` points.
    /// Does nothing when it already is, so it can run on every layout pass.
    @MainActor
    static func apply(_ scale: CGFloat, to window: UIWindow, windowSize: CGSize) {
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        let size = layoutSize(windowSize: windowSize, scale: scale)
        guard window.transform != transform
            || abs(window.bounds.width - size.width) > 0.5
            || abs(window.bounds.height - size.height) > 0.5
        else { return }
        window.transform = transform
        window.bounds = CGRect(origin: .zero, size: size)
        window.center = CGPoint(x: windowSize.width / 2, y: windowSize.height / 2)
    }
}

/// Applies the zoom to the window it is in, again whenever the window is
/// resized (a resize lays it out again).
private struct MacWindowZoomView: UIViewRepresentable {
    let scale: CGFloat

    func makeUIView(context: Context) -> ZoomingView {
        let view = ZoomingView()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: ZoomingView, context: Context) {
        uiView.scale = scale
    }

    final class ZoomingView: UIView {
        var scale: CGFloat = 1 {
            didSet { if scale != oldValue { applyZoom() } }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyZoom()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            applyZoom()
        }

        private func applyZoom() {
            guard let window, let scene = window.windowScene else { return }
            // The scene keeps the window's real size whatever its zoom.
            MacWindowZoom.apply(scale, to: window, windowSize: scene.coordinateSpace.bounds.size)
        }
    }
}

/// View menu items for the text size.
struct MacTextSizeCommands: Commands {
    @ObservedObject var textSize: MacTextSize

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            // iPhone and iPad follow the system text size instead.
            if RunningPlatform.isMac {
                Button("Larger Text") { textSize.enlarge() }
                    .keyboardShortcut("+", modifiers: .command)
                    .disabled(!textSize.canEnlarge)
                Button("Smaller Text") { textSize.shrink() }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(!textSize.canShrink)
                Button("Actual Size") { textSize.reset() }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(textSize.isDefault)
            }
        }
    }
}

// MARK: - View options

/// View menu options on a Mac.
@MainActor
final class MacViewSettings: ObservableObject {
    static let shared = MacViewSettings()

    static let showsDashboardMapKey = "macDashboardShowsMap"
    static let showsSidebarKey = "macShowsSidebar"

    @Published var showsDashboardMap: Bool {
        didSet {
            guard showsDashboardMap != oldValue else { return }
            defaults.set(showsDashboardMap, forKey: Self.showsDashboardMapKey)
            UsageAnalytics.shared.recordAction(.macDashboardMap, .selected, source: MacUsageSource.visibility(showsDashboardMap))
        }
    }

    @Published var showsSidebar: Bool {
        didSet {
            guard showsSidebar != oldValue else { return }
            defaults.set(showsSidebar, forKey: Self.showsSidebarKey)
            UsageAnalytics.shared.recordAction(.macSidebar, .selected, source: MacUsageSource.visibility(showsSidebar))
        }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        showsDashboardMap = defaults.object(forKey: Self.showsDashboardMapKey) as? Bool ?? true
        showsSidebar = defaults.object(forKey: Self.showsSidebarKey) as? Bool ?? true
    }
}

/// View and Help menu items on a Mac. The system already adds Show Sidebar
/// (Ctrl-Cmd-S) for the split view, so it is not repeated here.
struct MacViewCommands: Commands {
    @ObservedObject var settings: MacViewSettings

    static let helpURL = URL(string: "https://ftham.turrion.dev/#getting-started")!

    var body: some Commands {
        CommandGroup(replacing: .help) {
            if RunningPlatform.isMac {
                Button("FT Ham Help") {
                    UIApplication.shared.open(Self.helpURL)
                }
                .keyboardShortcut("?", modifiers: .command)
            }
        }

        CommandGroup(before: .toolbar) {
            if RunningPlatform.isMac {
                Toggle("Show Map in Dashboard", isOn: $settings.showsDashboardMap)
                    .keyboardShortcut("m", modifiers: [.command, .option])
                Divider()
            }
        }
    }
}

// MARK: - Usage analytics values

/// The `source` values of the Mac and audio input usage events. Closed
/// sets: no device names or identifiers.
enum MacUsageSource {
    static func visibility(_ isShown: Bool) -> String {
        isShown ? "shown" : "hidden"
    }

    /// "step_0" (smallest) to "step_9". "step_3" is the default size.
    static func textSize(index: Int) -> String {
        "step_\(MacTextSize.clamped(index))"
    }

    /// Whether the operator picked an input or left the system's.
    static func audioInput(uid: String?) -> String {
        uid == nil ? "automatic" : "chosen"
    }
}

// MARK: - Hover

/// Highlights a row under the pointer on a Mac, so it is clear which decode
/// a click replies to.
private struct MacHoverHighlight: ViewModifier {
    let isEnabled: Bool
    @State private var isHovering = false

    func body(content: Content) -> some View {
        if RunningPlatform.isMac && isEnabled {
            content
                .background(Color.primary.opacity(isHovering ? 0.08 : 0))
                .onHover { isHovering = $0 }
        } else {
            content
        }
    }
}

extension View {
    /// The Mac text size chosen with Cmd+Plus and Cmd+Minus.
    func macTextSize() -> some View {
        modifier(MacTextSizeModifier())
    }

    /// A light background under the pointer on a Mac.
    func macHoverHighlight(_ isEnabled: Bool = true) -> some View {
        modifier(MacHoverHighlight(isEnabled: isEnabled))
    }

    /// The next TX message, larger and in the primary color on a Mac, where
    /// the footer has room for it. Gray at the inherited size elsewhere.
    @ViewBuilder
    func macNextMessageEmphasis() -> some View {
        if RunningPlatform.isMac {
            font(.title3.monospaced().weight(.medium))
                .foregroundStyle(.primary)
        } else {
            foregroundStyle(.gray)
        }
    }

    /// The same top inset for the settings list and the settings screen
    /// next to it. On iOS 17 and later (every Mac that runs the app) it goes
    /// inside the scroll views, so content scrolls up under it.
    @ViewBuilder
    func macSettingsTopInset() -> some View {
        if #available(iOS 17.0, *) {
            safeAreaPadding(.top, MacLayoutPolicy.settingsDetailTopPadding)
        } else {
            padding(.top, MacLayoutPolicy.settingsDetailTopPadding)
        }
    }

    /// Lays the detail column out beside the sidebar instead of under it.
    /// On macOS 26 the sidebar floats over the detail column, and SwiftUI
    /// hands its width as a leading safe area to every view that touches
    /// the sidebar's edge. Lists and tables then extend under the sidebar:
    /// the logbook table was cut at its first column and the settings list
    /// scrolled under the sidebar. A view set in from that edge does not get
    /// the safe area, so the detail starts a hairline inside it.
    func macDetailBesideSidebar() -> some View {
        padding(.leading, MacLayoutPolicy.detailLeadingInset)
    }

    /// Denser list rows on a Mac. Keeps the iOS minimum elsewhere.
    @ViewBuilder
    func macDenseListRows() -> some View {
        if let height = MacLayoutPolicy.minListRowHeight(isMac: RunningPlatform.isMac) {
            environment(\.defaultMinListRowHeight, height)
        } else {
            self
        }
    }
}


// MARK: - Window title

/// The Mac window title: the band, mode and dial frequency, so they show in
/// the Dock, Mission Control and the Window menu. Example:
/// "FT Ham · 20m FT8 · 14.074 MHz".
enum MacWindowTitle {
    static let appName = "FT Ham"

    static func title(band: FT8Message.Band, isFT4: Bool, dialHz: Double?) -> String {
        let mode = isFT4 ? "FT4" : "FT8"
        let hasBandName = band != .custom && band != .unknown
        var parts = [appName, hasBandName ? "\(band.rawValue) \(mode)" : mode]
        if let dialHz, dialHz > 0 {
            parts.append(String(format: "%.3f MHz", locale: Locale(identifier: "en_US_POSIX"), dialHz / 1_000_000))
        }
        return parts.joined(separator: " · ")
    }

    private static var lastTitle: String?

    /// Sets the title on every window scene. Does nothing off a Mac or when
    /// the title did not change.
    @MainActor
    static func apply(_ title: String, isMac: Bool = RunningPlatform.isMac) {
        guard isMac, title != lastTitle else { return }
        lastTitle = title
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.title = title
        }
    }
}

extension FT8ViewModel {
    /// The dial frequency shown in the window title: the band's standard
    /// frequency for the mode, or the custom one.
    var windowTitleDialHz: Double? {
        selectedBand.frequency(for: isFT4 ? .ft4 : .ft8)
            ?? (customDialFrequencyHz > 0 ? customDialFrequencyHz : nil)
    }

    var macWindowTitle: String {
        MacWindowTitle.title(band: effectiveBand, isFT4: isFT4, dialHz: windowTitleDialHz)
    }
}
