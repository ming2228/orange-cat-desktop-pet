import Foundation

enum DesktopFrameRate: String, CaseIterable {
    case fps30 = "30"
    case fps60 = "60"
    case fps90 = "90"
    case unlimited

    static let preferenceKey = "desktopFrameRate"

    func limit(sleeping: Bool) -> Int? {
        sleeping ? 15 : Int(rawValue)
    }
}

struct StandbyState {
    private static let sleepDelay: TimeInterval = 10
    private var lastActivity: TimeInterval
    private(set) var sleeping = false

    init(at time: TimeInterval) {
        lastActivity = time
    }

    @discardableResult
    mutating func update(active: Bool, at time: TimeInterval) -> Bool {
        if active { lastActivity = time }
        let wasSleeping = sleeping
        sleeping = time - lastActivity >= Self.sleepDelay
        return sleeping != wasSleeping
    }
}

struct FramePacer {
    private var limit: Int?
    private var nextFrame: TimeInterval?

    mutating func setLimit(_ limit: Int?) {
        guard limit != self.limit else { return }
        self.limit = limit
        reset()
    }

    mutating func reset() {
        nextFrame = nil
    }

    mutating func shouldDraw(at time: TimeInterval) -> Bool {
        guard let limit else { return true }
        let step = 1 / Double(limit)
        let deadline = nextFrame ?? time
        // Keep the requested cadence when the display link rounds up to a native refresh divisor.
        let elapsed = time - deadline + 0.0005
        guard elapsed >= 0 else { return false }
        nextFrame = deadline + (floor(elapsed / step) + 1) * step
        return true
    }
}

struct SleepTransition {
    private(set) var progress: Float = 0
    var finishedSleeping: Bool { progress == 1 }

    mutating func advance(sleeping: Bool, elapsed: Float) -> Float {
        let change = max(0, elapsed) / (sleeping ? 0.85 : 0.55)
        progress = sleeping ? min(1, progress + change) : max(0, progress - change)
        return progress
    }
}

struct WakeInput {
    private var ignoredKeys: Set<String> = []
    private var ignoredButtons: UInt8 = 0

    mutating func forRendering(_ input: InputFrame, awake: Bool) -> InputFrame {
        if input.protected {
            ignoredKeys.removeAll()
            ignoredButtons = 0
            return InputFrame(protected: true)
        }
        guard awake else {
            ignoredKeys = Set(input.keys)
            ignoredButtons = input.buttons
            return InputFrame()
        }
        guard !ignoredKeys.isEmpty || ignoredButtons != 0 else { return input }
        // A fresh press also clears suppression when release and re-press occur in one sample.
        ignoredKeys.formIntersection(input.keys)
        ignoredKeys.subtract(input.presses)
        ignoredButtons &= input.buttons & ~input.clicks
        var visible = input
        visible.keys.removeAll { ignoredKeys.contains($0) }
        visible.buttons &= ~ignoredButtons
        return visible
    }
}
