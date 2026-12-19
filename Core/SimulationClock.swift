/// Consume monotonic display timestamps at a fixed simulation rate. Keep
/// fractional steps across frames but never catch up an entire suspension.
struct SimulationClock {
    static let step = 1.0 / 60.0
    private static let limit = 6
    private var last: Double?
    private var remainder = 0.0

    mutating func advance(to timestamp: Double) -> Int {
        guard timestamp.isFinite else { return 0 }
        guard let previous = last else { last = timestamp; return 0 }
        guard timestamp > previous else { return 0 }
        last = timestamp
        remainder += min(timestamp - previous, Self.step * Double(Self.limit))
        let steps = min(Self.limit, Int((remainder + 1e-9) / Self.step))
        remainder = max(0, remainder - Double(steps) * Self.step)
        return steps
    }
}
