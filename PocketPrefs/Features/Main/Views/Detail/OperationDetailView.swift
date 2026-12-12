import SwiftUI

struct OperationDetailView: View {
    let model: MainViewModel
    let onSuccess: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = OperationProgress()

    var body: some View {
        Group {
            if let result = model.operationResult, result.status != .success {
                OperationResultView(result: result, onDone: model.dismissOperationResult)
            } else {
                TimelineView(.animation(paused: reduceMotion || progress.target == 0)) { _ in
                    ProgressView(
                        progress: reduceMotion ? progress.target : progress.value(at: .now),
                        messageHistory: progress.messages,
                        completionMessage: progress.completionMessage
                    )
                }
            }
        }
        .onChange(of: model.progress, initial: true) { _, update in
            progress.receive(update, at: .now)
        }
        .task(id: model.operationResult?.id) {
            guard let result = model.operationResult,
                  let deadline = progress.finish(with: result, at: .now, reduceMotion: reduceMotion)
            else { return }
            try? await Task.sleep(until: deadline, clock: .continuous)
            guard !Task.isCancelled else { return }
            onSuccess()
        }
    }
}

/// One timeline drives both the ring and the percentage, independent of file operations.
struct OperationProgress {
    typealias Instant = ContinuousClock.Instant

    private let start: Instant
    private var segmentStart: Instant
    private var initialFraction = 0.0
    private var nextMessage: Instant
    private var end: Instant
    private(set) var target = 0.0
    private(set) var messages: [ProgressMessage] = []
    private(set) var completionMessage: String?

    init(now: Instant = .now) {
        start = now
        segmentStart = now
        end = now
        nextMessage = now
    }

    mutating func receive(_ update: ProgressUpdate, at now: Instant) {
        advance(to: update.fraction, at: now)
        if let message = update.message, now >= nextMessage {
            messages = Array(messages.suffix(2)) + [ProgressMessage(text: message)]
            nextMessage = now + .milliseconds(300)
        }
    }

    mutating func finish(with result: OperationSummary, at now: Instant, reduceMotion: Bool) -> Instant? {
        guard result.status == .success else { return nil }
        completionMessage = switch result.kind {
        case .backup:
            String(localized: "Operation_Backup_Complete", defaultValue: "Backup complete · \(result.successCount) apps")
        case .restore:
            String(localized: "Operation_Restore_Complete", defaultValue: "Restored settings for \(result.successCount) apps")
        }
        advance(to: 1, at: now)
        return (reduceMotion ? now : end) + .milliseconds(600)
    }

    private mutating func advance(to fraction: Double, at now: Instant) {
        guard fraction > target else { return }
        initialFraction = value(at: now)
        segmentStart = now
        target = fraction
        // Fast updates share a single one-second sweep. Later updates only smooth the latest step.
        end = max(start + .seconds(fraction), now + .milliseconds(180))
    }

    func value(at now: Instant) -> Double {
        guard now < end else { return target }
        let elapsed = (now - segmentStart) / (end - segmentStart)
        return initialFraction + (target - initialFraction) * elapsed
    }
}
