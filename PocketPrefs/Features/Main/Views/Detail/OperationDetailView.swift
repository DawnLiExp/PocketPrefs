import SwiftUI

struct OperationDetailView: View {
    let model: MainViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = OperationProgress()
    @State private var showingResult = false

    var body: some View {
        ZStack {
            if let result = model.operationResult, result.status != .success || showingResult {
                OperationResultView(result: result, onDone: model.dismissOperationResult)
            } else {
                TimelineView(.animation(paused: reduceMotion || progress.target == 0)) { _ in
                    ProgressView(
                        progress: reduceMotion ? progress.target : progress.value(at: .now),
                        messageHistory: progress.messages
                    )
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: showingResult)
        .onChange(of: model.progress, initial: true) { _, update in
            progress.receive(update, at: .now)
        }
        .task(id: model.operationResult?.id) {
            guard model.operationResult?.status == .success else { return }
            progress.advance(to: 1, at: .now)
            let filled = reduceMotion ? ContinuousClock.now : progress.end
            try? await Task.sleep(until: filled + .milliseconds(300), clock: .continuous)
            guard !Task.isCancelled else { return }
            showingResult = true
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
    private(set) var end: Instant
    private(set) var target = 0.0
    private(set) var messages: [ProgressMessage] = []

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

    mutating func advance(to fraction: Double, at now: Instant) {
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
