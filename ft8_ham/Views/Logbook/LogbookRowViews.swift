//
//  LogbookRowViews.swift
//  ft_ham
//
//  Created by Pablo Turrion on 1/1/26.
//

import SwiftUI

// MARK: - LogbookCompactRow

struct LogbookCompactRow: View {
    let entry: LogEntry
    let displayLocalTime: Bool
    var onActivationTap: ((String) -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if dynamicTypeSize.isAccessibilitySize {
                // One piece per line: side by side, the callsign and the
                // badges were squeezed until they broke letter by letter.
                Text(entry.callsign)
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(entry.grid)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if let flag = entry.flag {
                        Text(flag).font(.subheadline)
                    }
                }
                if let country = entry.country, !country.isEmpty {
                    Text(country)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                badges
            } else {
                HStack(spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(entry.callsign)
                            .font(.headline)
                            .lineLimit(1)
                        Text(entry.grid)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let flag = entry.flag {
                            Text(flag).font(.subheadline)
                        }
                        if let country = entry.country, !country.isEmpty {
                            Text(country)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    Spacer(minLength: 8)
                    badges
                }
            }
            Text(LogbookRowFormatters.dateString(from: entry.date, local: displayLocalTime))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var badges: some View {
        HStack(spacing: 4) {
            if !entry.mode.isEmpty {
                LogbookBadge(text: entry.mode, color: LogbookBadgeColors.mode(entry.mode))
            }
            if entry.band != "Unknown" && !entry.band.isEmpty {
                LogbookBadge(text: entry.band, color: LogbookBadgeColors.band(entry.band))
            }
        }
    }
}

// MARK: - LogbookExpandedRow

struct LogbookExpandedRow: View {
    let entry: LogEntry
    let displayLocalTime: Bool
    var onActivationTap: ((String) -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    /// Whether this QSO was the first with its country or its grid.
    var status: NeededStatus = []

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// At accessibility sizes each pair of details stacks instead of sharing
    /// a line, and the badges move under the details.
    private var isStacked: Bool { dynamicTypeSize.isAccessibilitySize }

    private var pairLayout: AnyLayout {
        isStacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            details
            extras
        }
    }

    /// What the Mac shows in its detail panel: the "first" badges, the grid
    /// on a map and the QRZ.com page.
    @ViewBuilder
    private var extras: some View {
        NeededBadgeView(status: status, style: .full)
        LogbookGridMap(entry: entry, isInteractive: false)
            .frame(height: 150)
        // Actions at the bottom: the link on the leading side and a quiet
        // edit icon in the trailing corner. Edit is also in the context menu.
        HStack {
            if LogbookInsights.qrzURL(callsign: entry.callsign) != nil {
                Button {
                    LogbookInsights.openQRZ(callsign: entry.callsign)
                } label: {
                    Label("Open in QRZ.com", systemImage: "safari")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
            }
            Spacer(minLength: 8)
            if let onEdit {
                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 44, minHeight: 30, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .tint(.secondary)
                .accessibilityLabel(Text("Edit"))
                .accessibilityHint("Opens the QSO editor")
            }
        }
    }

    /// What the compact row does not show: reports, frequency, station,
    /// time and the activation. The callsign, grid, country and badges stay
    /// in the compact row above, so opening a QSO only adds content below
    /// it and nothing moves.
    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Reports + frequency
            pairLayout {
                // One Text so it wraps as a sentence when stacked
                // instead of truncating each piece.
                (Text("SNR:").foregroundColor(.primary)
                 + Text(verbatim: " \(LogEntry.displayReport(entry.rstSent)) ").foregroundColor(.primary)
                 + Text("(TX)").foregroundColor(.secondary)
                 + Text(verbatim: " / \(LogEntry.displayReport(entry.rstRcvd)) ").foregroundColor(.primary)
                 + Text("(RX)").foregroundColor(.secondary))
                    .font(.caption)
                    .lineLimit(isStacked ? nil : 1)
                if !isStacked { Spacer(minLength: 8) }
                if let hz = entry.frequencyHz {
                    Text(String(format: "%.3f MHz", hz / 1_000_000))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            // Station + time
            pairLayout {
                if let station = entry.stationCallsign, !station.isEmpty {
                    Text("Station: \(station)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if !isStacked { Spacer(minLength: 8) }
                HStack(spacing: 4) {
                    Text(LogbookRowFormatters.timeString(from: entry.date, local: displayLocalTime))
                    if displayLocalTime { Text("(Local)") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            // Activation (conditional)
            if let cqModifier = entry.cqModifier, !cqModifier.isEmpty {
                if let sigInfo = entry.mySigInfo, !sigInfo.isEmpty {
                    Button {
                        onActivationTap?(sigInfo)
                    } label: {
                        Text("\(cqModifier): \(sigInfo)")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(cqModifier)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }
}

// MARK: - Shared Badge Component

struct LogbookBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(color.opacity(0.2))
            .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

// MARK: - Badge Color Helpers

enum LogbookBadgeColors {
    static func mode(_ mode: String) -> Color {
        switch mode.uppercased() {
        case "FT8": return .green
        case "FT4": return .blue
        default:    return .gray
        }
    }

    static func band(_ band: String) -> Color {
        switch band {
        case "160m":   return .purple
        case "80m":    return Color(red: 0.5, green: 0.0, blue: 0.5)
        case "60m":    return .indigo
        case "40m":    return .blue
        case "30m":    return .teal
        case "20m":    return .green
        case "17m":    return .cyan
        case "15m":    return .yellow
        case "12m":    return .orange
        case "CB/11m": return .gray
        case "10m":    return .red
        case "6m":     return .pink
        case "2m":     return Color(red: 0.0, green: 0.45, blue: 0.45)
        case "1.25m":  return Color(red: 0.6, green: 0.4, blue: 0.2)
        case "70cm":   return Color(red: 0.85, green: 0.35, blue: 0.6)
        case "33cm":   return Color(red: 0.4, green: 0.3, blue: 0.7)
        case "23cm":   return Color(red: 0.2, green: 0.55, blue: 0.75)
        case "Custom": return .mint
        default:       return .blue
        }
    }
}

// MARK: - Date/Time Formatters (shared, static)

enum LogbookRowFormatters {
    private static let utcDate: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "dd MMM yyyy"
        return f
    }()

    private static let utcTime: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "HH:mm:ss 'UTC'"
        return f
    }()

    private static let localDate: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "dd MMM yyyy"
        return f
    }()

    private static let localTime: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func dateString(from date: Date, local: Bool) -> String {
        local ? localDate.string(from: date) : utcDate.string(from: date)
    }

    static func timeString(from date: Date, local: Bool) -> String {
        local ? localTime.string(from: date) : utcTime.string(from: date)
    }
}

// MARK: - LogbookRowCell

struct LogbookRowCell: View {
    let entry: LogEntry
    let isExpanded: Bool
    let displayLocalTime: Bool
    let onTap: () -> Void
    let onEdit: () -> Void
    var onDelete: (() -> Void)? = nil
    var onActivationTap: ((String) -> Void)? = nil
    var status: NeededStatus = []

    /// Opening and closing a QSO: a soft spring with no bounce, the same
    /// for the row height and the chevron.
    static let disclosureAnimation: Animation = .spring(response: 0.35, dampingFraction: 1)

    /// Where the row content sits inside the list cell. The list grows the
    /// cell to its new height before the content catches up, and centers
    /// whatever is smaller. Pinned to the top, the callsign stays put while
    /// the details open under it, instead of dropping to the middle of the
    /// new space and climbing back over them.
    static let contentAlignment: Alignment = .topLeading

    var body: some View {
        HStack(alignment: .top) {
            // The compact row never changes: opening a QSO reveals the
            // details under it, as a disclosure does.
            VStack(alignment: .leading, spacing: 8) {
                LogbookCompactRow(entry: entry, displayLocalTime: displayLocalTime, onActivationTap: onActivationTap)
                    // The compact row does not move when the QSO opens, so it
                    // takes no part in the animation. Otherwise it slides in
                    // from where the list placed it while the cell grew.
                    .transaction { $0.animation = nil }
                if isExpanded {
                    LogbookExpandedRow(
                        entry: entry,
                        displayLocalTime: displayLocalTime,
                        onActivationTap: onActivationTap,
                        onEdit: onEdit,
                        status: status
                    )
                    .transition(.opacity)
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.down")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .modifier(DisclosureChevronRotation(isExpanded: isExpanded))
                .padding(.top, 4)
                // Only the rotation animates. The chevron stays in place, like
                // the compact row next to it.
                .transaction { $0.animation = nil }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: Self.contentAlignment)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .listRowBackground(Color.clear)
        .contextMenu {
            Button {
                onEdit()
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            if let onDelete {
                Divider()
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button(action: onEdit) {
                Label("Edit", systemImage: "pencil")
            }
            .tint(.blue)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.callsign), \(entry.mode), \(entry.band)")
        .accessibilityHint(isExpanded ? "Tap to collapse" : "Tap to expand. Long-press or swipe right to edit.")
    }
}

// MARK: - DisclosureChevronRotation

/// Turns the chevron when a QSO opens or closes. The animation is scoped to
/// the rotation so the chevron does not slide in from where the list placed
/// it while the cell grew. Scoped animations need iOS 17. On iOS 16 the
/// chevron turns without animation.
struct DisclosureChevronRotation: ViewModifier {
    let isExpanded: Bool

    static func degrees(isExpanded: Bool) -> Double {
        isExpanded ? 180 : 0
    }

    func body(content: Content) -> some View {
        if #available(iOS 17, *) {
            content.animation(LogbookRowCell.disclosureAnimation) {
                $0.rotationEffect(.degrees(Self.degrees(isExpanded: isExpanded)))
            }
        } else {
            content.rotationEffect(.degrees(Self.degrees(isExpanded: isExpanded)))
        }
    }
}

// MARK: - Previews

#Preview("Compact Row") {
    List {
        LogbookCompactRow(entry: PreviewMocks.qsoList[0], displayLocalTime: false)
    }
    .listStyle(.plain)
}

#Preview("Expanded Row") {
    List {
        LogbookExpandedRow(entry: PreviewMocks.qsoList[0], displayLocalTime: false)
    }
    .listStyle(.plain)
}
