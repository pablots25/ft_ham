//
//  MapBaseStyle.swift
//  ft_ham
//
//  The base map every map in the app uses: muted in light mode, so grids
//  and paths stand out, and full color in dark mode, where it already does.
//  FTHamPremium has the same rule in `StatsMapBaseStyle`.
//

import MapKit
import SwiftUI

enum MapBaseStyle {
    static func emphasis(for scheme: ColorScheme) -> MKStandardMapConfiguration.EmphasisStyle {
        scheme == .dark ? .default : .muted
    }

    /// Flat, without points of interest. Does nothing when already applied,
    /// so it is cheap to call on every update.
    @MainActor
    static func apply(to map: MKMapView, scheme: ColorScheme) {
        let emphasis = Self.emphasis(for: scheme)
        guard (map.preferredConfiguration as? MKStandardMapConfiguration)?.emphasisStyle != emphasis else { return }
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: emphasis)
        configuration.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = configuration
    }
}

extension View {
    /// The same base for a SwiftUI `Map`. Before iOS 17 it keeps its colors.
    func mapBaseStyle() -> some View {
        modifier(MapBaseStyleModifier())
    }
}

private struct MapBaseStyleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.mapStyle(.standard(elevation: .flat, emphasis: colorScheme == .dark ? .automatic : .muted, pointsOfInterest: .excludingAll))
        } else {
            content
        }
    }
}
