//
//  CommunityForumTests.swift
//  ft8_hamTests
//

import XCTest
@testable import ft8_ham

/// The "Community" row in Settings (flag `communityLink`).
@MainActor
final class CommunityForumTests: XCTestCase {

    private var logger: MockAnalyticsLogger!
    private var analytics: UsageAnalytics!
    private let suiteName = "CommunityForumTests"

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

    func test_url_isTheDiscussionsPage() {
        XCTAssertEqual(CommunityForum.url.absoluteString, "https://github.com/pablots25/ft_ham/discussions")
    }

    func test_open_opensTheForumAndRecordsIt() {
        var opened: [URL] = []

        CommunityForum.open(analytics: analytics, openURL: { opened.append($0) })

        XCTAssertEqual(opened, [CommunityForum.url])
        let actions = logger.events(named: UsageAnalyticsEvent.Name.featureAction)
        XCTAssertEqual(actions.count, 1)
        XCTAssertEqual(actions.first?.string(AnalyticsParam.feature), "settings")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.action), "opened")
        XCTAssertEqual(actions.first?.string(AnalyticsParam.source), "community")
    }

    func test_flag_isOffInRelease() {
        XCTAssertEqual(FeatureFlag.communityLink.rawValue, "communityLink")
        #if DEBUG
        XCTAssertTrue(FeatureFlag.communityLink.defaultValue)
        #else
        XCTAssertFalse(FeatureFlag.communityLink.defaultValue)
        #endif
    }
}
