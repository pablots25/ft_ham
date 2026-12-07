//
//  BackgroundGraceTests.swift
//  ft8_hamTests
//
//  The PSK Reporter flush on the way to the background runs under a
//  background task, so iOS does not suspend the app before the send.
//

import XCTest
import UIKit
@testable import ft8_ham

@MainActor
final class BackgroundGraceTests: XCTestCase {

    private var begun: [String] = []
    private var ended: [UIBackgroundTaskIdentifier] = []
    private var expirations: [@MainActor () -> Void] = []
    private var scheduled: [(TimeInterval, @MainActor () -> Void)] = []
    private var nextIdentifier = 1

    private func makeGrace(beginReturnsInvalid: Bool = false) -> BackgroundGrace {
        BackgroundGrace(
            begin: { [unowned self] name, expiration in
                begun.append(name)
                expirations.append(expiration)
                if beginReturnsInvalid { return .invalid }
                defer { nextIdentifier += 1 }
                return UIBackgroundTaskIdentifier(rawValue: nextIdentifier)
            },
            end: { [unowned self] in ended.append($0) },
            schedule: { [unowned self] delay, work in scheduled.append((delay, work)) }
        )
    }

    func testRunsTheWorkUnderABackgroundTaskAndEndsItAfterTheDelay() {
        let grace = makeGrace()
        var ran = false

        grace.run("flush", duration: 5) { ran = true }

        XCTAssertTrue(ran)
        XCTAssertEqual(begun, ["flush"])
        XCTAssertTrue(grace.isHolding("flush"))
        XCTAssertEqual(scheduled.first?.0, 5)

        scheduled.first?.1()
        XCTAssertEqual(ended, [UIBackgroundTaskIdentifier(rawValue: 1)])
        XCTAssertFalse(grace.isHolding("flush"))
    }

    func testExpirationEndsTheTaskOnce() {
        let grace = makeGrace()
        grace.run("flush") {}

        expirations.first?()
        scheduled.first?.1()

        XCTAssertEqual(ended.count, 1, "the task must be ended once, not again when the timer fires")
    }

    /// .inactive then .background both flush: the second call reuses the
    /// task already held.
    func testASecondRunWhileHoldingDoesNotOpenAnotherTask() {
        let grace = makeGrace()
        var runs = 0

        grace.run("flush") { runs += 1 }
        grace.run("flush") { runs += 1 }

        XCTAssertEqual(runs, 2)
        XCTAssertEqual(begun.count, 1)
    }

    func testWorkStillRunsWhenTheSystemRefusesTheTask() {
        let grace = makeGrace(beginReturnsInvalid: true)
        var ran = false

        grace.run("flush") { ran = true }

        XCTAssertTrue(ran)
        XCTAssertFalse(grace.isHolding("flush"))
        XCTAssertTrue(scheduled.isEmpty)
        XCTAssertTrue(ended.isEmpty)
    }
}
