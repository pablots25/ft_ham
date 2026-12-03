//
//  TabNavigation.swift
//  ft8_hamUITests
//
//  Created by Pablo Turrion on 15/11/26.
//

import XCTest

extension XCUIApplication {

    /// The button for the tab named `name`, on iPhone and iPad.
    ///
    /// On iPhone the tabs are in the bottom tab bar (`tabBars`). On iPadOS 18
    /// and later the tabs sit at the top of the window and are not part of
    /// `tabBars`, so `tabBars.buttons[name]` never exists there and every
    /// test that starts by opening a tab failed on iPad.
    @MainActor
    func tabButton(_ name: String) -> XCUIElement {
        let inTabBar = tabBars.buttons[name]
        if inTabBar.waitForExistence(timeout: 2) { return inTabBar }
        return buttons.matching(identifier: name).firstMatch
    }

    /// Whether the tabs are shown in a bottom tab bar (iPhone) rather than at
    /// the top of the window (iPadOS 18 and later).
    @MainActor
    var usesBottomTabBar: Bool {
        UIDevice.current.userInterfaceIdiom != .pad
    }
}

extension XCUIElement {

    /// Waits until the element's value reads `expected`, and returns whether
    /// it did. A switch reports its new value a moment after the tap, so
    /// reading it at once was flaky on iPad.
    @MainActor
    func waitForValue(_ expected: String, timeout: TimeInterval = 3) -> Bool {
        let predicate = NSPredicate(format: "value == %@", expected)
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}
