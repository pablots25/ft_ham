//
//  MapSettingsModel.swift
//  ft_ham
//
//  Created by Pablo Turrion on 26/02/26.
//

import Foundation
import SwiftUI

/// What the Map tab and the dashboard map show.
enum MapSource: String, CaseIterable, Identifiable {
    /// Grids, countries and paths of the last decodes.
    case lastDecode = "last_decode"
    /// Everything heard in a period, from the operating history (Premium).
    case onAir = "on_air"

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .lastDecode: return "Last Decode"
        case .onAir: return "On Air"
        }
    }
}

/// Which map is offered and shown. A free user sees the picker, and On Air
/// opens the paywall instead.
struct MapSourcePolicy: Equatable {
    /// The history is recorded (`enableOperatingHistory`) and the premium
    /// package is linked.
    let isOnAirAvailable: Bool
    let isPremium: Bool

    var showsPicker: Bool { isOnAirAvailable }
    var isOnAirLocked: Bool { isOnAirAvailable && !isPremium }

    /// The map to show for the saved choice. The choice itself is kept, so
    /// On Air comes back with Premium.
    func source(saved: MapSource) -> MapSource {
        isOnAirAvailable && isPremium ? saved : .lastDecode
    }

    func opensPaywall(selecting source: MapSource) -> Bool {
        source == .onAir && isOnAirLocked
    }
}

/// Centralized map settings that can be shared across views
/// Uses AppStorage for persistence while providing reactive updates
class MapSettingsModel: ObservableObject {
    @AppStorage("mapShowGrids") var showGrids: Bool = true
    @AppStorage("mapShowCountryCircles") var showCountryCircles: Bool = true
    @AppStorage("mapShowGeodesics") var showGeodesics: Bool = true
    @AppStorage("mapShowAnnotations") var showAnnotations: Bool = false
    /// Orange markers for stations that heard us (PSK Reporter).
    @AppStorage("mapShowHeardMe") var showHeardMe: Bool = true
    /// Cyan markers for other FT Ham operators on the air (opt-in).
    @AppStorage("mapShowPresence") var showPresence: Bool = true
    
    /// Last decode or On Air. Read it through `MapSourcePolicy`.
    /// `@AppStorage` does not reliably publish from inside an
    /// `ObservableObject`, so the map is told to redraw here: otherwise the
    /// first tap on the picker only moved the segment.
    @AppStorage("mapSource") var source: MapSource = .lastDecode {
        willSet { objectWillChange.send() }
    }

    static let shared = MapSettingsModel()
    
    private init() {}
}
