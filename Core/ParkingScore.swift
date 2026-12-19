import Foundation

/// Score the space actually entered, using the final vehicle pose rather
/// than the centre of the painted rectangle. Distances are game estimates.
struct ParkingScore: Equatable, Sendable {
    let base: Int
    let doorCM: Int
    let bonus: Int
    let penalty: Int
    var points: Int { max(0, base + bonus - penalty) }

    init(base: Int, doorCM: Int, crashes: Int, reversals: Int, par: Int) {
        self.base = base
        self.doorCM = doorCM
        bonus = doorCM >= 65 ? 100 : (doorCM >= 45 ? 40 : 0)
        penalty = crashes * 100 + max(0, reversals - par) * 20
    }

    static func result(for engine: GameEngine) -> Self? {
        guard engine.finished, engine.scenario.level.group == "parkingLot",
              let i = engine.completedTargetIndex, engine.stageTargets.indices.contains(i),
              let label = engine.stageTargets[i].label, let base = Int(label) else { return nil }
        let shapes = engine.scenario.obstacles.map(\.collisionShape)
        let gap = opening(pose: engine.pose, vehicle: engine.vehicle, obstacles: shapes)
        return Self(base: base, doorCM: gap, crashes: engine.crashes, reversals: engine.reversals,
                    par: engine.scenario.level.par)
    }

    /// Sweep a thin door from the left A-pillar in one-degree increments.
    /// Contact with surrounding silhouettes, pillars or a boundary stops it.
    static func opening(pose: Pose, vehicle v: Vehicle, obstacles: [CollisionShape]) -> Int {
        let centre = Kinematics.bodyCenter(pose, vehicle: v)
        let a = pose.theta, c = cos(a), s = sin(a)
        let hinge = v.vehicleClass == .large ? v.length / 2 - 0.55 : v.length * 0.23
        let length = min(1.15, v.length * 0.225)
        let x = centre.x + c * hinge + s * (v.width / 2 + 0.025)
        let y = centre.y + s * hinge - c * (v.width / 2 + 0.025)
        let nearby = obstacles.filter { hypot($0.x - x, $0.y - y) < $0.boundingRadius + length + 0.1 }
        var reach = 0
        for degree in 0...75 {
            let angle = Double(degree) * Geometry.deg2rad
            let door = CollisionShape(x: x - cos(a + angle) * length / 2,
                                      y: y - sin(a + angle) * length / 2,
                                      hw: length / 2, hh: 0.025, angle: a + angle)
            if nearby.contains(where: { Collision.shapesOverlap(door, $0) }) { break }
            reach = Int(length * sin(angle) * 100)
        }
        return reach
    }
}
