import AppKit

/// A click opens the chat, a brief hold pets the avatar, and a continuous hold
/// owns the gesture until release once its surprise has started.
final class PetPressGesture {
    enum Release { case click, pat, surprise }

    private static let surpriseDelay: TimeInterval = 10
    private var start: NSEvent?
    private var waiting: Timer?
    private var canShowSurprise: (() -> Bool)?
    private var dragged = false
    private var surprised = false

    func begin(_ event: NSEvent, canShowSurprise: @escaping () -> Bool, showSurprise: @escaping () -> Void) {
        cancel()
        start = event
        self.canShowSurprise = canShowSurprise
        let timer = Timer(timeInterval: Self.surpriseDelay, repeats: false) { [weak self] _ in
            guard let self, self.start != nil, !self.dragged, NSEvent.pressedMouseButtons & 1 != 0,
                  canShowSurprise() else { return }
            self.surprised = true
            showSurprise()
        }
        waiting = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func beginDrag(_ event: NSEvent) -> NSEvent? {
        guard !dragged, let start else { return nil }
        let down = start.locationInWindow
        let now = event.locationInWindow
        guard hypot(now.x - down.x, now.y - down.y) > 3 else { return nil }
        waiting?.invalidate()
        dragged = true
        return start
    }

    func end(_ event: NSEvent) -> Release? {
        defer { cancel() }
        guard let start, !dragged, !surprised else { return nil }
        let elapsed = event.timestamp - start.timestamp
        // A busy main loop can deliver mouse-up before a due timer runs.
        if elapsed >= Self.surpriseDelay, canShowSurprise?() == true { return .surprise }
        return elapsed >= 0.45 ? .pat : .click
    }

    func cancel() {
        waiting?.invalidate()
        waiting = nil
        start = nil
        canShowSurprise = nil
        dragged = false
        surprised = false
    }
}
