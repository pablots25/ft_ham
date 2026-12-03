// ViewBodyTypeResolutionTests.swift
// ft8_hamTests
//
// Regression test for the launch abort on iOS 18 when the app is built with
// Xcode 27 (Crashlytics, 1.3.3 (3) on the iOS 18.6 simulator):
//
//   SIGABRT "Failed to look up symbolic reference" in
//   swift_getAssociatedTypeWitness, from FullScreenWaterfallView.body while
//   the TabView built the Waterfall tab.
//
// The view had `if #available(iOS 16.0, *) { … } else { two views }`. With a
// 16.6 deployment target the `else` is dead code, and Xcode 27 builds it with
// the iOS 27 `ViewBuilder.buildBlock`, whose result type
// `SwiftUI.TupleContent` only exists from iOS 26. iOS 18 cannot resolve that
// type, even though the branch never runs.
//
// Resolving `Body` goes through the same runtime path (associated type
// witness → demangle the concrete body type), so on iOS 18 and earlier a
// reintroduced pattern aborts this test the way it aborted the app. On iOS 26
// and later every type resolves, so the test passes there whatever the code:
// run it on the iOS 18.6 simulator to cover the regression.

import XCTest
import SwiftUI
@testable import ft8_ham

@MainActor
final class ViewBodyTypeResolutionTests: XCTestCase {

    /// Asks the runtime for `V.Body`, which resolves the whole concrete body
    /// type (nested opaque types included) without building the view.
    private func resolvedBodyTypeName<V: View>(_ view: V.Type) -> String {
        String(reflecting: V.Body.self)
    }

    func test_waterfallTabBodyTypeResolves() {
        XCTAssertFalse(resolvedBodyTypeName(FullScreenWaterfallView.self).isEmpty)
    }

    /// Every tab root is built by the TabView at launch, so a type that the
    /// running OS lacks in any of them aborts the app before the first frame.
    func test_tabRootBodyTypesResolve() {
        let names = [
            resolvedBodyTypeName(ContentView.self),
            resolvedBodyTypeName(ContentView.TransmissionRootView.self),
            resolvedBodyTypeName(ContentView.SeparatedTransmissionRootView.self),
            resolvedBodyTypeName(ContentView.MapTabView.self),
            resolvedBodyTypeName(IpadDashboardView.self),
            resolvedBodyTypeName(LogbookView.self),
            resolvedBodyTypeName(ConfigurationView.self),
            resolvedBodyTypeName(LegacyConfigurationView.self),
        ]
        XCTAssertTrue(names.allSatisfy { !$0.isEmpty })
    }
}
