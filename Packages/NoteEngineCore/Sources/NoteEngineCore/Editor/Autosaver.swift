import Foundation

public enum SaveState: Equatable, Sendable {
    case saved
    case pending
    case saving
    case failed(String)
}

/// Decides when to save: shortly after the user pauses, at the latest `maximumDelay` after the first
/// unsaved change, and again after a failure. What to save is up to the `save` closure.
@MainActor
public final class Autosaver {
    private let pause: Duration
    private let maximumDelay: Duration
    private let retryDelay: Duration
    private let save: @MainActor () async throws -> Void
    private let clock = ContinuousClock()

    private var changeCount = 0
    private var savedCount = 0
    private var firstChange: ContinuousClock.Instant?
    private var timer: Task<Void, Never>?
    private var running: Task<Void, Never>?

    public var onStateChange: (@MainActor (SaveState) -> Void)?
    public private(set) var state: SaveState = .saved {
        didSet { if state != oldValue { onStateChange?(state) } }
    }

    public var hasUnsavedChanges: Bool { savedCount != changeCount }

    public init(
        pause: Duration = .milliseconds(800), maximumDelay: Duration = .seconds(5), retryDelay: Duration = .seconds(3),
        save: @escaping @MainActor () async throws -> Void
    ) {
        self.pause = pause
        self.maximumDelay = maximumDelay
        self.retryDelay = retryDelay
        self.save = save
    }

    public func markChanged() {
        changeCount += 1
        let now = clock.now
        let start = firstChange ?? now
        firstChange = start
        if running == nil { state = .pending }
        schedule(at: min(now + pause, start + maximumDelay))
    }

    /// Saves now and returns when everything changed so far is on disk or the attempt has failed.
    public func flush() async {
        timer?.cancel()
        timer = nil
        await running?.value
        if hasUnsavedChanges { await run() }
    }

    private func schedule(at deadline: ContinuousClock.Instant) {
        timer?.cancel()
        timer = Task { [weak self, clock] in
            try? await clock.sleep(until: deadline)
            guard !Task.isCancelled else { return }
            await self?.timerFired()
        }
    }

    private func timerFired() async {
        timer = nil
        await running?.value
        if hasUnsavedChanges { await run() }
    }

    private func run() async {
        if let running { return await running.value }
        let task = Task {
            let target = changeCount
            firstChange = nil
            state = .saving
            do {
                try await save()
                savedCount = target
                running = nil
                state = hasUnsavedChanges ? .pending : .saved
            } catch {
                running = nil
                state = .failed(error.localizedDescription)
                if timer == nil { schedule(at: clock.now + retryDelay) }
            }
        }
        running = task
        await task.value
    }
}
