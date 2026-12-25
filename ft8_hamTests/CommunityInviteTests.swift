//
//  CommunityInviteTests.swift
//  ft8_hamTests
//

import XCTest
@testable import ft8_ham

/// When the one-time invitation shows and where it leads (flag `communityInvite`).
final class CommunityInviteTests: XCTestCase {

    private func shouldPresent(
        flagEnabled: Bool = true,
        alreadyShown: Bool = false,
        presentedThisSession: Bool = false,
        qsoCount: Int = CommunityInvite.qsoThreshold
    ) -> Bool {
        CommunityInvite.shouldPresent(
            flagEnabled: flagEnabled,
            alreadyShown: alreadyShown,
            presentedThisSession: presentedThisSession,
            qsoCount: qsoCount
        )
    }

    func test_shouldPresent_fromTheThresholdOn() {
        XCTAssertFalse(shouldPresent(qsoCount: CommunityInvite.qsoThreshold - 1))
        XCTAssertTrue(shouldPresent())
        // Another prompt can take the session of the threshold QSO.
        XCTAssertTrue(shouldPresent(qsoCount: CommunityInvite.qsoThreshold + 7))
    }

    func test_shouldPresent_neverWhenOffShownOrAfterAnotherPrompt() {
        XCTAssertFalse(shouldPresent(flagEnabled: false))
        XCTAssertFalse(shouldPresent(alreadyShown: true))
        XCTAssertFalse(shouldPresent(presentedThisSession: true))
    }

    func test_threshold_comesAfterTheRating() {
        XCTAssertGreaterThan(CommunityInvite.qsoThreshold, PromptMomentPolicy.reviewQSOThreshold)
    }

    func test_setupThreadURL_isInTheForum() {
        XCTAssertEqual(CommunityInvite.setupThreadURL.absoluteString, "\(CommunityForum.url.absoluteString)/23")
    }

    func test_emailURL_keepsSubjectAndLineBreaks() throws {
        let body = "Radio:\nTX & audio:\n¿Indicativo?"
        let url = try XCTUnwrap(CommunityInvite.emailURL(subject: "My setup", body: body))
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))

        XCTAssertEqual(components.scheme, "mailto")
        XCTAssertEqual(components.path, "ftham@turrion.dev")
        XCTAssertEqual(components.queryItems?.first { $0.name == "subject" }?.value, "My setup")
        XCTAssertEqual(components.queryItems?.first { $0.name == "body" }?.value, body)
        XCTAssertFalse(url.absoluteString.contains("\n"))
        XCTAssertNotNil(CommunityInvite.emailURL)
    }

    func test_flag_isOffInRelease() {
        XCTAssertEqual(FeatureFlag.communityInvite.rawValue, "communityInvite")
        #if DEBUG
        XCTAssertTrue(FeatureFlag.communityInvite.defaultValue)
        #else
        XCTAssertFalse(FeatureFlag.communityInvite.defaultValue)
        #endif
    }
}

@MainActor
final class CommunityInviteAnalyticsTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!
    private let suiteName = "CommunityInviteAnalyticsTests"

    override func setUp() {
        super.setUp()
        logger = MockAnalyticsLogger()
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = UsageAnalytics(
            logger: logger,
            isOptedIn: { true },
            defaults: UserDefaults(suiteName: suiteName)!
        )
    }

    override func tearDown() {
        UserDefaults().removePersistentDomain(forName: suiteName)
        analytics = nil
        logger = nil
        super.tearDown()
    }

    private func assertLastAction(_ action: String, source: String, line: UInt = #line) {
        let event = logger.events(named: UsageAnalyticsEvent.Name.featureAction).last
        XCTAssertEqual(event?.string(AnalyticsParam.feature), "community", line: line)
        XCTAssertEqual(event?.string(AnalyticsParam.action), action, line: line)
        XCTAssertEqual(event?.string(AnalyticsParam.source), source, line: line)
    }

    func test_shown_isRecorded() {
        CommunityInviteAnalytics.shown(analytics: analytics)
        assertLastAction("shown", source: "setup_invite")
    }

    func test_eachAnswer_isRecordedApart() {
        CommunityInviteAnalytics.answered(.forum, analytics: analytics)
        assertLastAction("opened", source: "setup_invite_forum")
        CommunityInviteAnalytics.answered(.email, analytics: analytics)
        assertLastAction("opened", source: "setup_invite_email")
        CommunityInviteAnalytics.answered(.notNow, analytics: analytics)
        assertLastAction("declined", source: "setup_invite")
        XCTAssertEqual(logger.events(named: UsageAnalyticsEvent.Name.featureAction).count, 3)
    }
}
