//
//  MapSourcePicker.swift
//  ft_ham
//
//  Last Decode or On Air, above the map. A view of its own whose inputs
//  change only with the choice: inside the map view it was rebuilt on
//  every update of the stations that heard us and of other operators, and
//  a rebuild during a tap lost the tap.
//

import SwiftUI

struct MapSourcePicker: View {
    @ObservedObject var mapSettings: MapSettingsModel
    let policy: MapSourcePolicy
    @Binding var showPaywall: Bool

    var body: some View {
        Picker("Map", selection: Binding(
            get: { policy.source(saved: mapSettings.source) },
            set: select
        )) {
            ForEach(MapSource.allCases) { source in
                Text(source.title).tag(source)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .overlay {
            // A segment shows only text, so the lock sits on top of it.
            if policy.isOnAirLocked {
                HStack(spacing: 0) {
                    Color.clear
                    Image(systemName: "lock.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 12)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .background(.thickMaterial, in: Self.shape)
        .frame(maxWidth: 420)
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .accessibilityIdentifier("picker_mapSource")
    }

    func select(_ source: MapSource) {
        if policy.opensPaywall(selecting: source) {
            showPaywall = true
            return
        }
        mapSettings.source = source
        if source == .onAir {
            UsageAnalytics.shared.recordAction(.operatingHistory, .opened, source: "map")
        }
    }

    /// The outline of a segmented control: a capsule since iOS 26.
    private static var shape: AnyShape {
        if #available(iOS 26.0, *) { return AnyShape(Capsule()) }
        return AnyShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
