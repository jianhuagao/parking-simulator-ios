import Foundation

/// Geometry that doesn't change over the lifetime of an attempt. Keep the
/// obstacle's build index (which includes bays and curbs) separate from its
/// array offset in the list of solids.
struct DrivingGeometry {
    struct Solid {
        let index: Int
        let shape: CollisionShape
        let points: [Vec2]?
        let visibleToSensors: Bool
        let radius: Double

        init(_ obstacle: Obstacle, custom: Bool) {
            index = obstacle.index
            let shape = obstacle.collisionShape
            self.shape = shape
            points = shape.kind == .poly ? Collision.shapePoints(shape) : nil
            radius = shape.boundingRadius
            visibleToSensors = custom || obstacle.type != "bound"
        }

        func near(_ body: CollisionShape, reach: Double) -> Bool {
            let dx = shape.x - body.x, dy = shape.y - body.y
            let r = radius + reach
            return dx * dx + dy * dy <= r * r
        }
    }

    private let template: CollisionShape
    private let solids: [Solid]
    private let vehicle: Vehicle
    private typealias Ray = (x: Double, y: Double, angle: Double)
    private let zones: [[Ray]]
    private let sensorReach: Double

    init(scenario: Scenario, vehicle: Vehicle) {
        self.vehicle = vehicle
        template = CarBody.shape(pose: scenario.startPose, vehicle: vehicle)
        solids = scenario.obstacles.map { Solid($0, custom: scenario.custom) }
        let hl = vehicle.length / 2, hw = vehicle.width / 2
        func zone(_ x: Double, _ y: Double, _ angles: [Double]) -> [Ray] {
            angles.map { (x, y, $0 * Geometry.deg2rad) }
        }
        let front = [
            zone(hl - 0.15, -hw + 0.15, [-55, -30, -8]),
            zone(hl, 0, [-6, 0, 6]) + [(hl, -0.45, 0), (hl, 0.45, 0)],
            zone(hl - 0.15, hw - 0.15, [8, 30, 55])
        ]
        let rear: [[Ray]] = front.map { rays in
            rays.map { (-$0.x, $0.y, Double.pi - $0.angle) }
        }
        zones = front + rear
        // Rays originate on the bumpers, up to 6+ metres from a bus centre.
        sensorReach = hypot(hl, hw) + GameEngine.sensorRange(for: vehicle)
    }

    func body(at pose: Pose) -> CollisionShape {
        var shape = template
        let centre = Kinematics.bodyCenter(pose, vehicle: vehicle)
        shape.x = centre.x
        shape.y = centre.y
        shape.angle = pose.theta
        return shape
    }

    func collides(at pose: Pose) -> Bool {
        let shape = body(at: pose)
        return solids.contains { Collision.shapesOverlap(shape, $0.shape, worldPointsB: $0.points) }
    }

    func contacts(at pose: Pose) -> [(obstacleIndex: Int, point: Vec2)] {
        let shape = body(at: pose)
        return solids.compactMap { solid in
            guard Collision.shapesOverlap(shape, solid.shape, worldPointsB: solid.points)
                else { return nil }
            return (solid.index, Collision.contactPoint(shape, solid.shape))
        }
    }

    func sensors(at pose: Pose) -> [Double?] {
        let body = body(at: pose)
        let near = solids.filter { $0.visibleToSensors && $0.near(body, reach: sensorReach) }
        guard !near.isEmpty else { return Array(repeating: nil, count: zones.count) }
        let c = cos(body.angle), s = sin(body.angle)
        let range = GameEngine.sensorRange(for: vehicle)
        return zones.map { rays in
            var best = range
            for ray in rays {
                let ox = body.x + ray.x * c - ray.y * s
                let oy = body.y + ray.x * s + ray.y * c
                let dx = cos(body.angle + ray.angle), dy = sin(body.angle + ray.angle)
                for solid in near {
                    best = min(best, Collision.rayShape(
                        ox: ox, oy: oy, dx: dx, dy: dy, solid.shape,
                        maxT: best, worldPoints: solid.points))
                }
            }
            return best < range ? best : nil
        }
    }
}
