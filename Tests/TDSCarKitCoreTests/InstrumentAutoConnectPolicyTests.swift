import XCTest
@testable import TDSCarKitCore

final class InstrumentAutoConnectPolicyTests: XCTestCase {
    private func eligible(_ policy: InstrumentAutoConnectPolicy, at time: TimeInterval = 0,
                          foreground: Bool = true) -> Bool {
        policy.canAttempt(at: time, isForeground: foreground)
    }

    func testForegroundCanDetectWithoutBackgroundAudio() {
        XCTAssertTrue(eligible(InstrumentAutoConnectPolicy()))
    }

    func testDiscoveryCannotStartInBackground() {
        XCTAssertFalse(eligible(InstrumentAutoConnectPolicy(), foreground: false))
    }

    func testManualStopSurvivesTimeAndForegroundChanges() {
        var policy = InstrumentAutoConnectPolicy()
        policy.pause()
        XCTAssertFalse(eligible(policy, at: 1000))
        XCTAssertFalse(eligible(policy, at: 1000, foreground: false))
        policy.arm()
        XCTAssertTrue(eligible(policy))
    }

    func testFailuresBackOffAndStopAfterThreeAttempts() {
        var policy = InstrumentAutoConnectPolicy()
        policy.didFail(at: 100)
        XCTAssertFalse(eligible(policy, at: 104.999))
        XCTAssertTrue(eligible(policy, at: 105))
        policy.didFail(at: 106)
        XCTAssertFalse(eligible(policy, at: 120.999))
        XCTAssertTrue(eligible(policy, at: 121))
        policy.didFail(at: 122)
        XCTAssertEqual(policy.failures, 3)
        XCTAssertTrue(policy.isPaused)
        XCTAssertFalse(eligible(policy, at: 1000))
        policy.arm()
        XCTAssertEqual(policy.failures, 0)
        XCTAssertTrue(eligible(policy))
    }

    func testVideoResetsConsecutiveFailureBudget() {
        var policy = InstrumentAutoConnectPolicy()
        policy.didFail(at: 0)
        policy.didFail(at: 5)
        policy.didReceiveVideo()
        XCTAssertEqual(policy.failures, 0)
        XCTAssertTrue(eligible(policy))
        policy.didFail(at: 30)
        XCTAssertFalse(policy.isPaused)
        XCTAssertTrue(eligible(policy, at: 35))
    }

    func testLateVideoCannotUndoManualStop() {
        var policy = InstrumentAutoConnectPolicy()
        policy.pause()
        policy.didReceiveVideo()
        XCTAssertFalse(eligible(policy, at: 100))
    }

    func testLateFailureCannotConsumeBudgetAfterPause() {
        var policy = InstrumentAutoConnectPolicy()
        policy.pause()
        policy.didFail(at: 100)
        XCTAssertEqual(policy.failures, 0)
        XCTAssertFalse(eligible(policy, at: 1000))
    }
}
