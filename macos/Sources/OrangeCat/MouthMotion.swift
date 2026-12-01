import Foundation

struct MouthMotion {
    private(set) var opening: Float = 0
    private var phase: Float = 0

    mutating func update(microphoneActive: Bool, dt: Float) -> Float {
        let target: Float
        if microphoneActive {
            phase = (phase + dt).truncatingRemainder(dividingBy: 2)
            let pulse = 0.5 + 0.5 * cos(phase * 7 * .pi)
            let accent = 0.80 + 0.18 * sin(phase * 3 * .pi)
            target = pulse * pulse * accent
        } else {
            phase = 0
            target = 0
        }
        opening = damp(opening, towards: target, rate: target > opening ? 38 : 24, dt: dt)
        if opening < 0.025 { opening = 0 }
        return opening
    }
}
