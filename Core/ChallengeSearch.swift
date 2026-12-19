import Foundation

/// A bounded Hybrid A* probe for cheap shortcuts. The witness is verified by
/// GameEngine separately. Exhausting this search is never proof of infeasibility.
enum ChallengeSearch {
    private struct Cell: Hashable {
        let x, y, angle, gear: Int
        init(_ pose: Pose, _ direction: Int) {
            x = Int((pose.x * 2).rounded())
            y = Int((pose.y * 2).rounded())
            angle = Int((pose.theta * 12 / .pi).rounded()) % 24
            gear = direction
        }
    }

    private struct Node {
        var pose: Pose
        var gear = 0
        var turns = 0.0
        var cost = 0.0
        var priority = 0.0
    }

    /// Look for a single-gear, at most 75° path that skips most of a
    /// single-stop puzzle. Continuous car motion, quantised closed set.
    static func trivial(_ level: Level, vehicle v: Vehicle, budget: Double) -> Bool {
        let scenario = ScenarioBuilder.build(level, vehicle: v)
        let geometry = DrivingGeometry(scenario: scenario, vehicle: v)
        let t = TargetSpec(level.target)
        let step = min(1.5, v.length * 0.24)
        let samples = Int(ceil(step / 0.2))
        var open = [Node(pose: scenario.startPose)]
        var best: [Cell: Double] = [:]
        for _ in 0..<96 {
            guard !Task.isCancelled, let i = open.indices.min(by: {
                open[$0].priority < open[$1].priority
            }) else { break }
            let node = open.remove(at: i)
            for gear in [-1, 1] where node.gear == 0 || node.gear == gear {
                if t.entry == .reverse && gear == 1 || t.entry == .forward && gear == -1 { continue }
                for delta in [0, v.maxSteer, -v.maxSteer, v.maxSteer / 2, -v.maxSteer / 2] {
                    let ds = Double(gear) * step
                    let turns = node.turns + abs(tan(delta) * ds / v.wheelbase)
                    if turns > 75 * Geometry.deg2rad { continue }
                    let cost = node.cost + step
                    if cost > budget + step { continue }
                    for k in 1...samples {
                        let pose = Kinematics.advance(node.pose, ds: ds * Double(k) / Double(samples),
                                                      delta: delta, vehicle: v)
                        if geometry.collides(at: pose) { break }
                        let body = CarBody.rect(pose: pose, vehicle: v)
                        let d = hypot(body.x - t.x, body.y - t.y)
                        let angle = abs(Geometry.wrapAngle(pose.theta - t.angle))
                        if d < 2, angle <= t.tol * Geometry.deg2rad,
                           targetInside(body: body, theta: pose.theta, spec: t, vehicleLength: v.length) {
                            return true
                        }
                        if k == samples && cost + d < budget + 2 {
                            let cell = Cell(pose, gear)
                            if best[cell, default: .infinity] <= cost { break }
                            best[cell] = cost
                            open.append(Node(pose: pose, gear: gear, turns: turns, cost: cost,
                                             priority: cost + d + angle * v.wheelbase))
                        }
                    }
                }
            }
        }
        return false
    }
}
