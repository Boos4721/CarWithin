import XCTest
@testable import TDSCarKitCore

final class InstrumentAutoConnectCoordinatorTests: XCTestCase {
    private final class Harness {
        var uptime = 100.0
        var key: String? = "63:instrument:192.168.1.2:192.168.1.1"
        var retries = true
        var starts = 0
        var requests: [(() -> Bool, (Bool) -> Void)] = []
        lazy var coordinator = InstrumentAutoConnectCoordinator(now: { [unowned self] in self.uptime },
            execute: { [unowned self] work, done in self.requests.append((work, done)) })

        init() {
            coordinator.candidate = { [unowned self] in
                self.key.map { .init(key: $0, retriesStartup: self.retries, verify: { true }) }
            }
            coordinator.onStart = { [unowned self] in self.starts += 1 }
        }

        func reply(_ verified: Bool = true) {
            let request = requests.removeFirst()
            request.1(verified)
        }
    }

    func testOnlyVerifiedInstrumentStartsAndNoProbeOverlapsSession() {
        let h = Harness()
        h.coordinator.poll()
        h.coordinator.poll()
        XCTAssertEqual(h.requests.count, 1)
        XCTAssertTrue(h.coordinator.isProbing)
        h.reply()
        XCTAssertEqual(h.starts, 1)
        XCTAssertEqual(h.coordinator.phase, .starting)
        h.coordinator.poll()
        XCTAssertTrue(h.requests.isEmpty)
        h.coordinator.didReceiveVideo()
        XCTAssertEqual(h.coordinator.phase, .streaming)
    }

    func testMissingAndUnresponsiveInstrumentsDoNotConsumeStartupBudget() {
        let h = Harness()
        h.key = nil; h.coordinator.poll()
        XCTAssertTrue(h.requests.isEmpty)
        h.key = "instrument"
        for _ in 0..<5 { h.coordinator.poll(); h.reply(false) }
        XCTAssertEqual(h.starts, 0)
        XCTAssertEqual(h.coordinator.policy.failures, 0)
    }

    func testContextOrSettingsChangeDiscardsOldReply() {
        let h = Harness()
        h.coordinator.poll(); h.key = "other instrument"; h.reply()
        XCTAssertEqual(h.starts, 0)
        h.coordinator.poll(); h.key = nil; h.reply()
        XCTAssertEqual(h.starts, 0)
        h.key = "instrument"; h.coordinator.poll()
        h.coordinator.contextChanged(); h.reply()
        XCTAssertEqual(h.starts, 0)
    }

    func testManualStopSurvivesNetworkChangeAndForegroundReturn() {
        let h = Harness()
        h.coordinator.poll(); h.coordinator.pause(); h.reply()
        h.coordinator.contextChanged()
        h.coordinator.suspend()
        h.key = "new network"; h.uptime += 1000
        h.coordinator.poll()
        XCTAssertTrue(h.requests.isEmpty)
        XCTAssertEqual(h.starts, 0)
        XCTAssertEqual(h.coordinator.phase, .paused)
        h.coordinator.arm(); h.coordinator.startPolling(); h.reply()
        XCTAssertEqual(h.starts, 1)
    }

    func testBackgroundDiscardsProbeEvenAfterForegroundReturn() {
        let h = Harness()
        h.coordinator.poll(); h.coordinator.suspend(); h.reply()
        XCTAssertEqual(h.starts, 0)
        h.coordinator.startPolling(); h.reply()
        XCTAssertEqual(h.starts, 1)
    }

    func testManualStartWaitsForSocketProbeAndInvalidatesAutomaticStart() {
        let h = Harness()
        var manualStarts = 0
        h.coordinator.poll()
        h.coordinator.whenProbeFinishes { manualStarts += 1 }
        XCTAssertTrue(h.coordinator.hasPendingStart)
        XCTAssertEqual(manualStarts, 0)
        h.reply()
        XCTAssertEqual(manualStarts, 1)
        XCTAssertEqual(h.starts, 0)
        XCTAssertFalse(h.coordinator.hasPendingStart)
    }

    func testCancelAlsoCancelsQueuedManualStart() {
        let h = Harness()
        var manualStarts = 0
        h.coordinator.poll()
        h.coordinator.whenProbeFinishes { manualStarts += 1 }
        h.coordinator.pause(); h.reply()
        XCTAssertEqual(manualStarts, 0)
        XCTAssertEqual(h.starts, 0)
    }

    func testManualStartWithoutProbeRunsImmediately() {
        let h = Harness()
        var started = false
        h.coordinator.whenProbeFinishes { started = true }
        XCTAssertTrue(started)
    }

    func testStartupBackoffAndThreeFailureLimit() {
        let h = Harness()
        for failure in 1...3 {
            h.coordinator.poll(); h.reply()
            h.coordinator.sessionFailed()
            XCTAssertEqual(h.coordinator.policy.failures, failure)
            h.coordinator.poll()
            XCTAssertTrue(h.requests.isEmpty)
            h.uptime += failure == 1 ? 5 : 15
        }
        h.coordinator.poll()
        XCTAssertTrue(h.requests.isEmpty)
        XCTAssertEqual(h.coordinator.phase, .paused)
        h.coordinator.arm(); h.coordinator.poll(); h.reply()
        XCTAssertEqual(h.starts, 4)
    }

    func testFirstVideoResetsConsecutiveFailuresAndLateFailureAfterStopIsIgnored() {
        let h = Harness()
        h.coordinator.poll(); h.reply(); h.coordinator.sessionFailed()
        h.uptime += 5
        h.coordinator.poll(); h.reply(); h.coordinator.didReceiveVideo()
        XCTAssertEqual(h.coordinator.policy.failures, 0)
        h.coordinator.pause(); h.coordinator.didReceiveVideo(); h.coordinator.sessionFailed()
        XCTAssertTrue(h.coordinator.policy.isPaused)
        XCTAssertEqual(h.coordinator.phase, .paused)
    }

    func testLegacyOutputDoesNotAcquireAutomaticRetries() {
        let h = Harness()
        h.retries = false
        h.coordinator.poll(); h.reply(); h.coordinator.sessionFailed()
        h.uptime += 1000; h.coordinator.poll()
        XCTAssertTrue(h.requests.isEmpty)
        XCTAssertEqual(h.starts, 1)
        h.coordinator.contextChanged(); h.coordinator.poll(); h.reply()
        XCTAssertEqual(h.starts, 2)
    }

    func testInternalRestartKeepsDiscoveryReservedAndFailureBudgetActive() {
        let h = Harness()
        h.coordinator.poll(); h.reply()
        h.coordinator.prepareForRestart()
        h.coordinator.poll()
        XCTAssertTrue(h.requests.isEmpty)
        XCTAssertEqual(h.coordinator.phase, .starting)

        h.coordinator.sessionStarted(retriesStartup: true)
        h.coordinator.sessionFailed()
        XCTAssertEqual(h.coordinator.policy.failures, 1)
        XCTAssertEqual(h.coordinator.phase, .retrying)
    }

    func testRecoveryDoesNotUndoManualPause() {
        let h = Harness()
        h.coordinator.pause()
        h.coordinator.resumeDiscovery()
        h.coordinator.poll()
        XCTAssertTrue(h.requests.isEmpty)
        XCTAssertEqual(h.coordinator.phase, .paused)
    }

    func testPollingTimerDoesNotKeepCoordinatorAlive() {
        var coordinator: InstrumentAutoConnectCoordinator? = InstrumentAutoConnectCoordinator()
        weak var reference = coordinator
        coordinator?.startPolling()
        coordinator?.startPolling()
        coordinator = nil
        XCTAssertNil(reference)
    }
}
