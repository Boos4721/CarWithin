import Foundation

/// Main-thread owner of discovery and automatic-start lifetime. The probe must close its
/// sockets before returning. Manual starts are drained behind it to avoid binding port 5013 twice.
public final class InstrumentAutoConnectCoordinator {
    public enum Phase: Equatable {
        case waiting, probing, starting, streaming, retrying, paused
    }

    public struct Candidate {
        public let key: String
        public let retriesStartup: Bool
        public let verify: () -> Bool

        public init(key: String, retriesStartup: Bool = false, verify: @escaping () -> Bool) {
            self.key = key; self.retriesStartup = retriesStartup; self.verify = verify
        }
    }

    public var candidate: (() -> Candidate?)?
    public var onStart: (() -> Void)?
    public var onChange: ((Phase) -> Void)?
    public private(set) var policy = InstrumentAutoConnectPolicy()
    public private(set) var isProbing = false
    public var hasPendingStart: Bool { pendingStart != nil }
    public private(set) var phase: Phase = .waiting {
        didSet { if phase != oldValue { onChange?(phase) } }
    }

    private let now: () -> TimeInterval
    private let execute: (@escaping () -> Bool, @escaping (Bool) -> Void) -> Void
    private var timer: Timer?
    private var generation = UUID()
    private var pendingStart: (() -> Void)?
    private var suppressedKey: String?
    private var sessionRetriesStartup = false
    private var ownsSession = false
    private var isSuspended = false

    public init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
                execute: @escaping (@escaping () -> Bool, @escaping (Bool) -> Void) -> Void = { work, done in
                    DispatchQueue.global(qos: .utility).async {
                        let result = work()
                        DispatchQueue.main.async { done(result) }
                    }
                }) {
        self.now = now; self.execute = execute
    }

    deinit { timer?.invalidate() }

    public func startPolling() {
        isSuspended = false
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.poll() }
        poll()
    }

    /// Backgrounding invalidates in-flight results without undoing a manual pause or a running session.
    public func suspend() {
        isSuspended = true
        timer?.invalidate(); timer = nil
        generation = UUID()
        pendingStart = nil
        if !ownsSession, !policy.isPaused { phase = .waiting }
    }

    public func arm() {
        generation = UUID(); pendingStart = nil
        policy.arm(); suppressedKey = nil
        if !ownsSession { phase = .waiting }
    }

    public func pause() {
        generation = UUID(); pendingStart = nil
        ownsSession = false; sessionRetriesStartup = false
        policy.pause(); phase = .paused
    }

    /// Network and configuration changes cancel old discovery results, but cannot resume a manual stop.
    public func contextChanged() {
        generation = UUID(); pendingStart = nil; suppressedKey = nil
        if !ownsSession, !policy.isPaused { phase = .waiting }
    }

    public func whenProbeFinishes(_ start: @escaping () -> Void) {
        generation = UUID()
        if isProbing { pendingStart = start } else { start() }
    }

    public func sessionStarted(retriesStartup: Bool) {
        generation = UUID()
        if policy.isPaused { policy.arm() }
        ownsSession = true; sessionRetriesStartup = retriesStartup
        phase = .starting
    }

    /// Reserve the session while an internal restart is being scheduled. Discovery must not
    /// race that restart for the same sockets, and it must not become a manual pause.
    public func prepareForRestart() {
        generation = UUID(); pendingStart = nil
        ownsSession = true
        phase = .starting
    }

    /// Release a stopped transport to discovery, retaining retry history and a manual pause.
    public func resumeDiscovery() {
        generation = UUID(); pendingStart = nil; suppressedKey = nil
        ownsSession = false; sessionRetriesStartup = false
        phase = policy.isPaused ? .paused : .waiting
    }

    public func didReceiveVideo() {
        guard ownsSession, !policy.isPaused else { return }
        policy.didReceiveVideo(); phase = .streaming
    }

    public func sessionFailed() {
        generation = UUID()
        guard ownsSession else { return }
        ownsSession = false
        if sessionRetriesStartup {
            policy.didFail(at: now())
            suppressedKey = nil
            phase = policy.isPaused ? .paused : .retrying
        } else {
            phase = .waiting
        }
        sessionRetriesStartup = false
    }

    public func poll() {
        guard !isSuspended, !isProbing, !ownsSession, !hasPendingStart,
              policy.canAttempt(at: now(), isForeground: true),
              let candidate = candidate?(), candidate.key != suppressedKey else { return }
        isProbing = true; phase = .probing
        let token = generation
        execute(candidate.verify) { [weak self] verified in
            guard let self else { return }
            self.isProbing = false
            if let start = self.pendingStart {
                self.pendingStart = nil
                start()
                return
            }
            guard token == self.generation, !self.policy.isPaused,
                  let current = self.candidate?(), current.key == candidate.key else {
                if !self.ownsSession, !self.policy.isPaused { self.phase = .waiting }
                return
            }
            guard verified else { self.phase = .waiting; return }
            self.suppressedKey = candidate.key
            self.sessionStarted(retriesStartup: candidate.retriesStartup)
            self.onStart?()
        }
    }
}
