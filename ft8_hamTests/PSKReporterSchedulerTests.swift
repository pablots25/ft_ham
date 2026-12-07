//
//  PSKReporterSchedulerTests.swift
//  ft8_hamTests
//
//  Duplicate suppression, batching, expiry, template refresh and the UDP
//  transport contract, with a mock transport and an injected clock. No
//  network is used.
//
//  Regressions covered: every decode used to go out at once as its own
//  datagram, from a new UDP source port, with the send time as
//  flowStartSeconds and a per-packet sequence number.
//

#if canImport(FTHamPremium)
import XCTest
@testable import FTHamPremium

// MARK: - Test doubles

actor MockPSKReporterTransport: PSKReporterTransport {
    private(set) var datagrams: [Data] = []
    private(set) var prepareCount = 0
    var networkAvailable = true
    var failNextSends = 0
    /// The next `prepare()` reports a new connection (a new source port).
    var nextPrepareIsNew = true

    func prepare() async -> Bool {
        prepareCount += 1
        defer { nextPrepareIsNew = false }
        return nextPrepareIsNew
    }

    func isNetworkAvailable() async -> Bool { networkAvailable }

    func send(_ datagram: Data) async throws {
        if failNextSends > 0 {
            failNextSends -= 1
            nextPrepareIsNew = true
            throw PSKReporterTransportError.sendFailed
        }
        datagrams.append(datagram)
    }

    func reset() async { nextPrepareIsNew = true }

    func setNetworkAvailable(_ value: Bool) { networkAvailable = value }
    func setFailNextSends(_ value: Int) { failNextSends = value }
    func setNextPrepareIsNew(_ value: Bool) { nextPrepareIsNew = value }
}

final class InMemoryDedupStore: PSKReporterDedupStore, @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String: PSKReporterScheduler.ReportedEntry]

    init(_ entries: [String: PSKReporterScheduler.ReportedEntry] = [:]) {
        self.entries = entries
    }

    func load() -> [String: PSKReporterScheduler.ReportedEntry] {
        lock.lock(); defer { lock.unlock() }
        return entries
    }

    func save(_ entries: [String: PSKReporterScheduler.ReportedEntry]) {
        lock.lock(); defer { lock.unlock() }
        self.entries = entries
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var wall: Date
    private var monotonic: TimeInterval = 1_000

    init(_ start: Date) { wall = start }

    var now: Date { lock.lock(); defer { lock.unlock() }; return wall }
    var uptime: TimeInterval { lock.lock(); defer { lock.unlock() }; return monotonic }

    func advance(_ seconds: TimeInterval) {
        lock.lock(); defer { lock.unlock() }
        wall += seconds
        monotonic += seconds
    }

    /// The wall clock jumps; the monotonic clock does not.
    func setWall(_ date: Date) {
        lock.lock(); defer { lock.unlock() }
        wall = date
    }
}

// MARK: - Scheduler

final class PSKReporterSchedulerTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func reception(
        _ call: String = "K1ABC",
        at offset: TimeInterval = 0,
        band: String = "20m",
        mode: PSKReporterMode = .ft8,
        snr: Int? = -10,
        locator: String? = nil
    ) -> PSKReporterReception {
        PSKReporterReception(
            senderCallsign: call, senderLocator: locator, frequencyHz: 14_075_000,
            mode: mode, snr: snr, receivedAt: t0 + offset, band: band
        )
    }

    func test_sameStationWithinFiveMinutes_isDuplicate() {
        var scheduler = PSKReporterScheduler()
        XCTAssertEqual(scheduler.enqueue([reception()], now: t0).accepted, 1)
        scheduler.markReported(scheduler.takeAll(now: t0).receptions)
        let again = scheduler.enqueue([reception(at: 240, snr: -30)], now: t0 + 240)
        XCTAssertEqual(again.accepted, 0)
        XCTAssertEqual(again.duplicates, 1)
    }

    func test_sameStationWithinTheHour_unchanged_isDuplicate() {
        var scheduler = PSKReporterScheduler()
        _ = scheduler.enqueue([reception()], now: t0)
        scheduler.markReported(scheduler.takeAll(now: t0).receptions)
        XCTAssertEqual(scheduler.enqueue([reception(at: 1_200, snr: -12)], now: t0 + 1_200).duplicates, 1)
    }

    func test_sameStationWithinTheHour_meaningfulChange_isReportedAgain() {
        var scheduler = PSKReporterScheduler()
        _ = scheduler.enqueue([reception()], now: t0)
        scheduler.markReported(scheduler.takeAll(now: t0).receptions)
        XCTAssertEqual(scheduler.enqueue([reception(at: 600, locator: "FN42")], now: t0 + 600).accepted, 1,
                       "The station's grid became known")
        scheduler.markReported(scheduler.takeAll(now: t0 + 600).receptions)
        XCTAssertEqual(scheduler.enqueue([reception(at: 1_200, snr: 5, locator: "FN42")], now: t0 + 1_200).accepted, 1,
                       "The SNR changed by 15 dB")
    }

    func test_sameStationAfterAnHour_isReportedAgain() {
        var scheduler = PSKReporterScheduler()
        _ = scheduler.enqueue([reception()], now: t0)
        scheduler.markReported(scheduler.takeAll(now: t0).receptions)
        XCTAssertEqual(scheduler.enqueue([reception(at: 3_700)], now: t0 + 3_700).accepted, 1)
    }

    func test_differentBandOrMode_isNotADuplicate() {
        var scheduler = PSKReporterScheduler()
        let result = scheduler.enqueue([
            reception(), reception(band: "40m"), reception(mode: .ft4),
        ], now: t0)
        XCTAssertEqual(result.accepted, 3)
    }

    func test_duplicateInsideTheQueue_keepsTheMoreUsefulCopy() {
        var scheduler = PSKReporterScheduler()
        _ = scheduler.enqueue([reception(snr: -20)], now: t0)
        _ = scheduler.enqueue([reception(at: 15, snr: -20, locator: "FN42")], now: t0 + 15)
        XCTAssertEqual(scheduler.queue.count, 1)
        XCTAssertEqual(scheduler.queue.first?.senderLocator, "FN42")
    }

    func test_multipleStationsInOneSlot_areAllQueued() {
        var scheduler = PSKReporterScheduler()
        let result = scheduler.enqueue(["K1ABC", "DL1ABC", "JA1XYZ", "VK2AB"].map { reception($0) }, now: t0)
        XCTAssertEqual(result.accepted, 4)
        XCTAssertEqual(scheduler.queue.count, 4)
    }

    func test_staleOrFutureReceptions_areRejected() {
        var scheduler = PSKReporterScheduler()
        let result = scheduler.enqueue([
            reception("OLD1A", at: -3_600), reception("FUT1A", at: 3_600), reception("NOW1A"),
        ], now: t0)
        XCTAssertEqual(result.stale, 2)
        XCTAssertEqual(result.accepted, 1)
    }

    func test_queuedReceptions_expireInsteadOfBeingSentLate() {
        var scheduler = PSKReporterScheduler()
        _ = scheduler.enqueue([reception()], now: t0)
        let taken = scheduler.takeAll(now: t0 + 31 * 60)
        XCTAssertTrue(taken.receptions.isEmpty)
        XCTAssertEqual(taken.expired, 1)
    }

    func test_queueIsBounded() {
        var config = PSKReporterScheduler.Configuration()
        config.maxQueuedReceptions = 5
        var scheduler = PSKReporterScheduler(configuration: config)
        _ = scheduler.enqueue((0..<12).map { reception("K\($0)ABC") }, now: t0)
        XCTAssertEqual(scheduler.queue.count, 5)
        XCTAssertEqual(scheduler.queue.last?.senderCallsign, "K11ABC", "The newest receptions are kept")
    }

    func test_prune_forgetsOldAndFutureEntries_afterClockChange() {
        var scheduler = PSKReporterScheduler(reported: [
            "OLD|20m|FT8": .init(reportedAt: t0 - 4_000, snr: nil, hadLocator: false),
            "FUTURE|20m|FT8": .init(reportedAt: t0 + 4_000, snr: nil, hadLocator: false),
            "RECENT|20m|FT8": .init(reportedAt: t0 - 60, snr: nil, hadLocator: false),
        ])
        scheduler.prune(now: t0)
        XCTAssertEqual(Set(scheduler.reported.keys), ["RECENT|20m|FT8"])
    }

    // Regression (1.3.3): a station counted as reported as soon as it was
    // queued, and that memory was saved. A reception that never left (app
    // closed before the batch, expiry, failed send) held the station back
    // for an hour, across launches.

    func test_queuedButNotSent_doesNotHoldTheStationBack() {
        var scheduler = PSKReporterScheduler()
        _ = scheduler.enqueue([reception()], now: t0)
        XCTAssertTrue(scheduler.reported.isEmpty, "Nothing is reported until it is sent")
        // The queue is lost (relaunch) or expires.
        let taken = scheduler.takeAll(now: t0 + 31 * 60)
        XCTAssertEqual(taken.expired, 1)
        XCTAssertEqual(scheduler.enqueue([reception(at: 31 * 60)], now: t0 + 31 * 60).accepted, 1)
    }

    func test_failedSend_doesNotHoldTheStationBack() {
        var scheduler = PSKReporterScheduler()
        _ = scheduler.enqueue([reception()], now: t0)
        let taken = scheduler.takeAll(now: t0)
        scheduler.requeue(taken.receptions, now: t0)
        XCTAssertTrue(scheduler.reported.isEmpty)
        XCTAssertEqual(scheduler.queue.count, 1)
    }

    func test_stationInFlight_isNotQueuedTwice() {
        var scheduler = PSKReporterScheduler()
        _ = scheduler.enqueue([reception()], now: t0)
        let taken = scheduler.takeAll(now: t0)
        XCTAssertEqual(scheduler.enqueue([reception(at: 15)], now: t0 + 15).duplicates, 1)
        scheduler.release(taken.receptions)
        XCTAssertEqual(scheduler.enqueue([reception(at: 30)], now: t0 + 30).accepted, 1)
    }
}

// MARK: - Engine

final class PSKReporterEngineTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let receiver = PSKReporterReceiver(callsign: "EA4IQL", locator: "IN80dj", antenna: nil)

    private func reception(_ call: String, at offset: TimeInterval = 0, snr: Int? = -10) -> PSKReporterReception {
        PSKReporterReception(
            senderCallsign: call, senderLocator: nil, frequencyHz: 14_075_000,
            mode: .ft8, snr: snr, receivedAt: t0 + offset, band: "20m"
        )
    }

    private func makeEngine(
        transport: MockPSKReporterTransport,
        testTransport: MockPSKReporterTransport = MockPSKReporterTransport(),
        clock: TestClock,
        store: InMemoryDedupStore = InMemoryDedupStore()
    ) -> PSKReporterEngine {
        var timing = PSKReporterEngine.Timing()
        timing.flushInterval = 0 // the test drives flushes itself
        return PSKReporterEngine(
            transport: transport,
            testTransport: testTransport,
            encoder: PSKReporterIPFIXEncoder(decoderSoftware: "FT Ham v1.3.3"),
            dedupStore: store,
            timing: timing,
            now: { clock.now },
            uptime: { clock.uptime },
            observationDomainID: 0x01020304
        )
    }

    func test_submit_doesNotSendUntilTheTimer() async {
        let transport = MockPSKReporterTransport()
        let engine = makeEngine(transport: transport, clock: TestClock(t0))
        await engine.submit([reception("K1ABC"), reception("DL1ABC")], receiver: receiver)
        let sent = await transport.datagrams
        XCTAssertTrue(sent.isEmpty, "Receptions wait for the five-minute batch")
        let queued = await engine.queuedReceptions
        XCTAssertEqual(queued.count, 2)
    }

    func test_timer_sendsOneDatagramWithAllQueuedReceptions() async {
        let transport = MockPSKReporterTransport()
        let clock = TestClock(t0)
        let engine = makeEngine(transport: transport, clock: clock)
        await engine.submit([reception("K1ABC")], receiver: receiver)
        clock.advance(15)
        await engine.submit([reception("DL1ABC", at: 15), reception("JA1XYZ", at: 15)], receiver: receiver)
        clock.advance(285)
        await engine.timerFired()

        let sent = await transport.datagrams
        XCTAssertEqual(sent.count, 1)
        let senders = sent[0].ipfixSets().first { $0.id == 0x9993 }
        XCTAssertNotNil(senders)
        let stats = await engine.currentStats
        XCTAssertEqual(stats.successful, 3)
        XCTAssertEqual(stats.datagrams, 1)
        XCTAssertEqual(stats.uniqueStations, 3)
        XCTAssertEqual(stats.queued, 0)
        XCTAssertEqual(stats.lastSuccess, clock.now)
    }

    func test_flowStartSeconds_isTheReceptionTime_notTheSendTime() async throws {
        let transport = MockPSKReporterTransport()
        let clock = TestClock(t0)
        let engine = makeEngine(transport: transport, clock: clock)
        await engine.submit([reception("K1ABC")], receiver: receiver)
        clock.advance(290)
        await engine.timerFired()
        let sentDatagrams = await transport.datagrams
        let datagram = try XCTUnwrap(sentDatagrams.first)
        let record = try XCTUnwrap(datagram.ipfixSets().first { $0.id == 0x9993 }).content
        // K1ABC(6) freq(5) snr(1) FT8(4) empty grid(1) source(1) → time at 18.
        XCTAssertEqual(record.uint32(at: 18), UInt32(t0.timeIntervalSince1970))
        XCTAssertEqual(datagram.uint32(at: 4), UInt32(clock.now.timeIntervalSince1970), "Export time is the send time")
    }

    func test_sequenceNumber_countsDataRecords() async {
        let transport = MockPSKReporterTransport()
        let clock = TestClock(t0)
        let engine = makeEngine(transport: transport, clock: clock)
        await engine.submit([reception("K1ABC"), reception("DL1ABC")], receiver: receiver)
        await engine.timerFired()
        clock.advance(300)
        await engine.submit([reception("JA1XYZ", at: 300)], receiver: receiver)
        await engine.timerFired()

        let sent = await transport.datagrams
        XCTAssertEqual(sent.map { $0.uint32(at: 8) }, [0, 3], "1 receiver + 2 senders before the second datagram")
        XCTAssertTrue(sent.allSatisfy { $0.uint32(at: 12) == 0x01020304 }, "Same observation domain all session")
    }

    func test_templates_firstThreeDatagrams_thenHourly() async {
        let transport = MockPSKReporterTransport()
        let clock = TestClock(t0)
        let engine = makeEngine(transport: transport, clock: clock)
        for i in 0..<6 {
            await engine.submit([reception("K\(i)ABC", at: Double(i) * 300)], receiver: receiver)
            await engine.timerFired()
            clock.advance(300)
        }
        // Wall time jumps back an hour: template refresh follows the monotonic clock.
        clock.setWall(t0)
        var withTemplates = await transport.datagrams.map { $0.ipfixSets().contains { $0.id == 3 } }
        XCTAssertEqual(withTemplates, [true, true, true, false, false, false])

        clock.advance(3_600)
        await engine.submit([reception("W1AW", at: 3_600)], receiver: receiver)
        await engine.timerFired()
        withTemplates = await transport.datagrams.map { $0.ipfixSets().contains { $0.id == 3 } }
        XCTAssertEqual(withTemplates.last, true, "Templates are refreshed after an hour")
    }

    func test_connectionIsReused_soTheSourcePortStaysTheSame() async {
        let transport = MockPSKReporterTransport()
        let clock = TestClock(t0)
        let engine = makeEngine(transport: transport, clock: clock)
        for i in 0..<4 {
            await engine.submit([reception("K\(i)ABC", at: Double(i) * 300)], receiver: receiver)
            await engine.timerFired()
            clock.advance(300)
        }
        let prepares = await transport.prepareCount
        XCTAssertEqual(prepares, 4, "prepare() is asked each time")
        let sent = await transport.datagrams
        XCTAssertEqual(sent.count, 4)
        XCTAssertFalse(sent[3].ipfixSets().contains { $0.id == 3 }, "No templates once the connection is known")
    }

    func test_sendFailure_keepsReceptions_andResendsTemplatesAfterReconnect() async {
        let transport = MockPSKReporterTransport()
        let clock = TestClock(t0)
        let engine = makeEngine(transport: transport, clock: clock)
        for i in 0..<3 {
            await engine.submit([reception("K\(i)ABC", at: Double(i) * 300)], receiver: receiver)
            await engine.timerFired()
            clock.advance(300)
        }
        await transport.setFailNextSends(1)
        await engine.submit([reception("DL1ABC", at: 900)], receiver: receiver)
        await engine.timerFired()
        var stats = await engine.currentStats
        XCTAssertEqual(stats.errors, 1)
        XCTAssertEqual(stats.queued, 1, "The reception waits for the next try")

        clock.advance(300)
        await engine.timerFired()
        let last = await transport.datagrams.last
        XCTAssertEqual(last?.ipfixSets().contains { $0.id == 3 }, true, "A new connection gets the templates again")
        stats = await engine.currentStats
        XCTAssertEqual(stats.queued, 0)
        XCTAssertEqual(stats.successful, 4)
    }

    func test_noNetwork_keepsReceptions_untilTheyExpire() async {
        let transport = MockPSKReporterTransport()
        await transport.setNetworkAvailable(false)
        let clock = TestClock(t0)
        let engine = makeEngine(transport: transport, clock: clock)
        await engine.submit([reception("K1ABC")], receiver: receiver)
        await engine.timerFired()
        var queued = await engine.queuedReceptions
        XCTAssertEqual(queued.count, 1)

        clock.advance(31 * 60)
        await engine.timerFired()
        queued = await engine.queuedReceptions
        XCTAssertTrue(queued.isEmpty, "Never sent late as if it were new")
        let sent = await transport.datagrams
        XCTAssertTrue(sent.isEmpty)
    }

    func test_duplicates_areCountedAsHeldBack() async {
        let transport = MockPSKReporterTransport()
        let clock = TestClock(t0)
        let engine = makeEngine(transport: transport, clock: clock)
        await engine.submit([reception("K1ABC")], receiver: receiver)
        clock.advance(15)
        await engine.submit([reception("K1ABC", at: 15)], receiver: receiver)
        let stats = await engine.currentStats
        XCTAssertEqual(stats.heldBack, 1)
        XCTAssertEqual(stats.queued, 1)
    }

    func test_duplicateMemory_survivesARelaunch() async {
        let store = InMemoryDedupStore()
        let clock = TestClock(t0)
        let first = makeEngine(transport: MockPSKReporterTransport(), clock: clock, store: store)
        await first.submit([reception("K1ABC")], receiver: receiver)
        await first.flushNow()

        clock.advance(60)
        let relaunched = makeEngine(transport: MockPSKReporterTransport(), clock: clock, store: store)
        await relaunched.submit([reception("K1ABC", at: 60)], receiver: receiver)
        let stats = await relaunched.currentStats
        XCTAssertEqual(stats.heldBack, 1)
        XCTAssertEqual(stats.queued, 0)
    }

    func test_unsentReceptions_areNotRememberedAcrossARelaunch() async {
        let store = InMemoryDedupStore()
        let clock = TestClock(t0)
        let first = makeEngine(transport: MockPSKReporterTransport(), clock: clock, store: store)
        await first.submit([reception("K1ABC")], receiver: receiver)
        // The app is closed before the batch goes out.

        clock.advance(60)
        let relaunched = makeEngine(transport: MockPSKReporterTransport(), clock: clock, store: store)
        await relaunched.submit([reception("K1ABC", at: 60)], receiver: receiver)
        let stats = await relaunched.currentStats
        XCTAssertEqual(stats.heldBack, 0)
        XCTAssertEqual(stats.queued, 1)
    }

    func test_receptionWithoutSNR_isStillReported() async {
        let transport = MockPSKReporterTransport()
        let engine = makeEngine(transport: transport, clock: TestClock(t0))
        await engine.submit([reception("K1ABC", snr: nil), reception("DL1ABC")], receiver: receiver)
        await engine.timerFired()
        let sent = await transport.datagrams
        XCTAssertEqual(sent.count, 1)
        XCTAssertNotNil(sent[0].ipfixSets().first { $0.id == 0x9994 }, "Template without sNR")
        XCTAssertNotNil(sent[0].ipfixSets().first { $0.id == 0x9993 }, "Template with sNR")
    }

    // MARK: Debug routing to the test listener

    func test_routedToTestPort_realReportsGoToTheTestTransportOnly() async {
        let transport = MockPSKReporterTransport()
        let testTransport = MockPSKReporterTransport()
        let engine = makeEngine(transport: transport, testTransport: testTransport, clock: TestClock(t0))
        await engine.setRoutesReportsToTestPort(true)
        await engine.submit([reception("K1ABC"), reception("DL1ABC")], receiver: receiver)
        await engine.timerFired()

        let real = await transport.datagrams
        let test = await testTransport.datagrams
        XCTAssertTrue(real.isEmpty)
        XCTAssertEqual(test.count, 1)
        XCTAssertNotNil(test[0].ipfixSets().first { $0.id == 3 }, "First datagram carries the templates")
        XCTAssertEqual(test[0].ipfixSets().first { $0.id == 0x9993 }?.content.first, 5, "Real record, K1ABC first")
    }

    func test_routedToTestPort_doesNotHoldStationsBack() async {
        let transport = MockPSKReporterTransport()
        let testTransport = MockPSKReporterTransport()
        let clock = TestClock(t0)
        let store = InMemoryDedupStore()
        let engine = makeEngine(transport: transport, testTransport: testTransport, clock: clock, store: store)
        await engine.setRoutesReportsToTestPort(true)
        await engine.submit([reception("K1ABC")], receiver: receiver)
        await engine.timerFired()

        await engine.setRoutesReportsToTestPort(false)
        clock.advance(30)
        await engine.submit([reception("K1ABC", at: 30)], receiver: receiver)
        let stats = await engine.currentStats
        XCTAssertEqual(stats.heldBack, 0, "A test-port send is not a real report")
        await engine.timerFired()
        let real = await transport.datagrams
        XCTAssertEqual(real.count, 1)
        XCTAssertNotNil(real[0].ipfixSets().first { $0.id == 3 }, "Switching back sends the templates again")
    }

    func test_fullQueue_isSentWithoutWaitingForTheTimer() async {
        let transport = MockPSKReporterTransport()
        let engine = makeEngine(transport: transport, clock: TestClock(t0))
        let many = (0..<120).map { reception("K\($0)ABC") }
        await engine.submit(many, receiver: receiver)
        let sent = await transport.datagrams
        XCTAssertGreaterThanOrEqual(sent.count, 1, "A full datagram goes out at once")
        XCTAssertTrue(sent.allSatisfy { $0.count <= PSKReporterIPFIXEncoder.defaultMaxDatagramSize })
    }

    func test_flushNow_sendsEverything_inSeveralDatagramsIfNeeded() async {
        let transport = MockPSKReporterTransport()
        let clock = TestClock(t0)
        let engine = makeEngine(transport: transport, clock: clock)
        await engine.submit((0..<15).map { reception("K\($0)ABC") }, receiver: receiver)
        await engine.flushNow()
        let stats = await engine.currentStats
        XCTAssertEqual(stats.successful, 15)
        XCTAssertEqual(stats.queued, 0)
    }

    func test_identityChange_flushesWhatWasHeardUnderTheOldCallsign() async {
        let transport = MockPSKReporterTransport()
        let engine = makeEngine(transport: transport, clock: TestClock(t0))
        await engine.submit([reception("K1ABC")], receiver: receiver)
        let other = PSKReporterReceiver(callsign: "EA4IQL/P", locator: "IN70", antenna: nil)
        await engine.submit([reception("DL1ABC")], receiver: other)
        let sent = await transport.datagrams
        XCTAssertEqual(sent.count, 1)
        let receiverSet = sent.first?.ipfixSets().first { $0.id == 0x9992 }
        XCTAssertEqual(receiverSet?.content.prefix(7), Data([6]) + Data("EA4IQL".utf8))
    }
}
#endif
