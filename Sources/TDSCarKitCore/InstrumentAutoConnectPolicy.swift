import Foundation

/// Retry eligibility for an explicitly selected automatic output.
/// A manual stop stays paused across network changes until the user arms it again.
public struct InstrumentAutoConnectPolicy {
    public private(set) var isPaused = false
    public private(set) var failures = 0
    public private(set) var retryAt: TimeInterval = 0

    public init() {}

    public mutating func arm() {
        isPaused = false
        failures = 0
        retryAt = 0
    }

    public mutating func pause() { isPaused = true }

    public mutating func didReceiveVideo() {
        failures = 0
        retryAt = 0
    }

    /// Three failed starts require an explicit retry, so an unavailable iOS
    /// transport or a rejected identity cannot start an endless reconnect loop.
    public mutating func didFail(at uptime: TimeInterval) {
        guard !isPaused else { return }
        failures = min(failures + 1, 3)
        retryAt = uptime + (failures == 1 ? 5 : 15)
        if failures >= 3 { isPaused = true }
    }

    public func canAttempt(at uptime: TimeInterval, isForeground: Bool) -> Bool {
        !isPaused && uptime >= retryAt && isForeground
    }
}
