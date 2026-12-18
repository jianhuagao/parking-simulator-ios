import Foundation

/// Runtime obstacle (web game.js load/withShape). hw/hh are half extents,
/// angle rad. `polygon` is the local-frame silhouette for parked cars.
public struct Obstacle: Equatable, Sendable {
    public var type: String
    public var x: Double
    public var y: Double
    public var hw: Double
    public var hh: Double
    public var angle: Double
    public var color: String?
    public var polygon: [Vec2]?
    public var shape: CollisionShape.Kind
    public var circleRadius: Double?
    public var vehicleId: String? // parked-car sprite model (nearest by size)
    public var index: Int         // stable index in build order (scars/lights)
    public var up: Double?        // curb zones: raised side sign (local ±y)

    public init(type: String, x: Double, y: Double, hw: Double, hh: Double,
                angle: Double, color: String? = nil, polygon: [Vec2]? = nil,
                shape: CollisionShape.Kind = .rect, circleRadius: Double? = nil,
                vehicleId: String? = nil, index: Int = 0, up: Double? = nil) {
        self.type = type; self.x = x; self.y = y; self.hw = hw; self.hh = hh
        self.angle = angle; self.color = color; self.polygon = polygon
        self.shape = shape; self.circleRadius = circleRadius
        self.vehicleId = vehicleId; self.index = index; self.up = up
    }

    public var collisionShape: CollisionShape {
        CollisionShape(
            x: x, y: y, hw: hw, hh: hh, angle: angle, kind: shape,
            polygon: polygon, circleRadius: circleRadius,
            radius: polygon.map { Silhouettes.polygonRadius($0) })
    }
    public var width: Double { hw * 2 }
    public var height: Double { hh * 2 }
}

/// Runtime target (same fields as Level Target).
public struct TargetSpec: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var angle: Double
    public var headings: [Double]
    public var tol: Double // degrees
    public var requireStop: Bool?
    public var label: String?
    public var parkDeep: Double?

    public init(_ t: Target) {
        x = t.x; y = t.y; w = t.w; h = t.h; angle = t.angle
        headings = t.headings; tol = t.tol
        requireStop = t.requireStop; label = t.label; parkDeep = t.parkDeep
    }
    public var rect: CollisionShape {
        CollisionShape(x: x, y: y, hw: w / 2, hh: h / 2, angle: angle)
    }
}

public struct Scenario: Sendable {
    public var level: Level
    /// Solid collision obstacles (incl. perimeter bound walls and tree
    /// trunks; curbs/islands are in curbZones, they can be driven over).
    public var obstacles: [Obstacle]
    public var curbZones: [Obstacle]
    /// Painted bay lines: drawn on the ground only, excluded from
    /// collision and sensors.
    public var bays: [Obstacle]
    /// First-stage targets; all stages in `stages`.
    public var targets: [TargetSpec]
    public var stages: [[TargetSpec]]
    public var stageHints: [String]
    /// Spawn pose (rear-axle), clamped inside bounds for custom levels.
    public var startPose: Pose

    public var bounds: Bounds { level.bounds }
    public var custom: Bool { level.custom }
}

public enum ScenarioBuilder {
    public static let trunkSize = 0.6 // tree trunk collision size (m)

    /// Build the runtime scenario for a level + vehicle (web Game.load +
    /// levelToScenario). Parked cars collide as their nearest vehicle's
    /// silhouette polygon; cones/tree trunks as circles; everything else
    /// as exact rects. Perimeter bound walls are added around bounds.
    public static func build(_ level: Level, vehicle: Vehicle) -> Scenario {
        var raw: [Obstacle] = []
        for item in level.items {
            raw.append(obstacle(from: item))
        }
        // Perimeter walls (thickness 2, outside the bounds).
        let b = level.bounds, t = 2.0
        raw.append(Obstacle(type: "bound", x: b.x + b.w / 2, y: b.y - t / 2,
                            hw: (b.w + 2 * t) / 2, hh: t / 2, angle: 0))
        raw.append(Obstacle(type: "bound", x: b.x + b.w / 2, y: b.y + b.h + t / 2,
                            hw: (b.w + 2 * t) / 2, hh: t / 2, angle: 0))
        raw.append(Obstacle(type: "bound", x: b.x - t / 2, y: b.y + b.h / 2,
                            hw: t / 2, hh: (b.h + 2 * t) / 2, angle: 0))
        raw.append(Obstacle(type: "bound", x: b.x + b.w + t / 2, y: b.y + b.h / 2,
                            hw: t / 2, hh: (b.h + 2 * t) / 2, angle: 0))
        // Tree trunks from scenery are solid; the canopy is only drawn.
        for s in level.scenery ?? [] where s.type == "tree" {
            raw.append(Obstacle(type: "tree", x: s.x ?? 0, y: s.y ?? 0,
                                hw: trunkSize / 2, hh: trunkSize / 2, angle: 0,
                                shape: .circle, circleRadius: trunkSize / 2))
        }
        for i in raw.indices { raw[i].index = i }

        let obstacles = raw.filter { !ItemDefs.isDrivable($0.type) && $0.type != "bay" }
        let bays = raw.filter { $0.type == "bay" }
        // Each curb stone's raised side faces away from the map centre.
        let cy = b.y + b.h / 2
        let curbZones = raw.filter { ItemDefs.isDrivable($0.type) }.map { o -> Obstacle in
            var z = o
            z.hw += 0.02; z.hh += 0.02
            let sign: Double = o.y == cy ? 0 : (o.y > cy ? 1 : -1)
            z.up = sign == 0 ? 1 : sign
            return z
        }

        let stageTargets = level.stages ?? [[level.target]]
        let stages = stageTargets.map { $0.map(TargetSpec.init) }

        var pose = Kinematics.centerToRear(
            x: level.start.x, y: level.start.y, angle: level.start.angle, vehicle: vehicle)
        if level.custom {
            // A longer vehicle may not fit at the authored start pose; nudge
            // the body just inside the bounds (web Game.reset).
            var cs = Collision.corners(CarBody.rect(pose: pose, vehicle: vehicle))
            if vehicle.isArticulated {
                // Trailer starts aligned behind the tractor; keep the
                // whole outfit inside the bounds too.
                let state = ArticulatedState(pose: pose,
                                             trailerTheta: pose.theta)
                cs += Collision.corners(
                    Articulated.trailerRect(state, vehicle: vehicle))
            }
            let m = 0.02
            let minX = cs.map(\.x).min() ?? 0, maxX = cs.map(\.x).max() ?? 0
            let minY = cs.map(\.y).min() ?? 0, maxY = cs.map(\.y).max() ?? 0
            let dx = max(b.x + m - minX, min(0, b.x + b.w - m - maxX))
            let dy = max(b.y + m - minY, min(0, b.y + b.h - m - maxY))
            pose = Pose(x: pose.x + dx, y: pose.y + dy, theta: pose.theta)
        }

        return Scenario(
            level: level, obstacles: obstacles, curbZones: curbZones, bays: bays,
            targets: stages.first ?? [], stages: stages,
            stageHints: level.stageHints ?? [], startPose: pose)
    }

    static func obstacle(from item: LevelItem) -> Obstacle {
        let hw = item.w / 2, hh = item.h / 2
        switch item.type {
        case "car":
            let vehicleId = Vehicles.nearestId(length: item.w, width: item.h)
            let pts = Silhouettes.points(vehicleId: vehicleId, length: item.w, width: item.h)
            return Obstacle(type: item.type, x: item.x, y: item.y, hw: hw, hh: hh,
                            angle: item.angle, color: item.color,
                            polygon: pts.isEmpty ? nil : pts,
                            shape: pts.isEmpty ? .car : .poly, vehicleId: vehicleId)
        case "cone":
            return Obstacle(type: item.type, x: item.x, y: item.y, hw: hw, hh: hh,
                            angle: item.angle, color: item.color,
                            shape: .circle, circleRadius: min(hw, hh) * 0.88)
        case "tree":
            // Custom tree item: w/h is the canopy; only the trunk collides.
            return Obstacle(type: item.type, x: item.x, y: item.y,
                            hw: trunkSize / 2, hh: trunkSize / 2, angle: item.angle,
                            color: item.color, shape: .circle,
                            circleRadius: trunkSize / 2)
        default:
            return Obstacle(type: item.type, x: item.x, y: item.y, hw: hw, hh: hh,
                            angle: item.angle, color: item.color)
        }
    }
}

/// Player body shapes (web car.js bodyRect).
public enum CarBody {
    /// Body rectangle (centre + half extents + angle), chamfered-octagon kind.
    public static func rect(pose: Pose, vehicle: Vehicle) -> CollisionShape {
        let c = Kinematics.bodyCenter(pose, vehicle: vehicle)
        return CollisionShape(x: c.x, y: c.y, hw: vehicle.length / 2,
                              hh: vehicle.width / 2, angle: pose.theta, kind: .car)
    }

    /// Precise body shape: silhouette polygon (native sprites are bundled,
    /// so unlike the web there is no load-time octagon fallback in play;
    /// pass silhouette: false for the octagon).
    public static func shape(pose: Pose, vehicle: Vehicle, silhouette: Bool = true)
        -> CollisionShape {
        var body = rect(pose: pose, vehicle: vehicle)
        if silhouette {
            let pts = Silhouettes.points(vehicleId: vehicle.spriteId,
                                         length: vehicle.length, width: vehicle.width)
            if !pts.isEmpty {
                body.kind = .poly
                body.polygon = pts
                body.radius = Silhouettes.polygonRadius(pts)
            }
        }
        return body
    }
}

/// How close the deep end of the car must get to a bay's back line (metres).
public let bayTailTolerance = 0.6
/// Tail-to-back-line tolerance scaled by vehicle length: 0.6 m for
/// cars, ~0.96 m for a 12 m bus (same relative precision).
public func bayTailTolerance(vehicleLength: Double) -> Double {
    max(bayTailTolerance, vehicleLength * 0.08)
}

/// Is the car body correctly placed in target `spec`? (web targetInside)
/// Plain targets: whole car inside. Bay targets (parkDeep): both sides
/// inside the bay lines and the deep end within bayTailTolerance of the
/// back line without crossing it; the outer end may stick out. Nosing in,
/// fully-inside also counts; reversing in, the tail must reach the line.
/// `body` is the body rect (corners), theta the car heading.
public func targetInside(body: CollisionShape, theta: Double, spec: TargetSpec,
                         vehicleLength: Double = 4.38) -> Bool {
    let t = spec.rect
    let cs = Collision.corners(body)
    let fullyInside = cs.allSatisfy { Collision.pointInRect($0.x, $0.y, t) }
    guard let parkDeep = spec.parkDeep else { return fullyInside }
    let ux = cos(parkDeep), uy = sin(parkDeep)
    func proj(_ pts: [Vec2]) -> [Vec2] {
        pts.map { Vec2(x: ($0.x - t.x) * ux + ($0.y - t.y) * uy,
                       y: -($0.x - t.x) * uy + ($0.y - t.y) * ux) }
    }
    let bay = proj(Collision.corners(t))
    let car = proj(cs)
    let backLine = bay.map(\.x).max() ?? 0
    let sideLo = bay.map(\.y).min() ?? 0
    let sideHi = bay.map(\.y).max() ?? 0
    let deepEnd = car.map(\.x).max() ?? 0
    let eps = 1e-6
    let bayOk = deepEnd <= backLine + eps
        && deepEnd >= backLine - bayTailTolerance(vehicleLength: vehicleLength)
        && car.allSatisfy { $0.y >= sideLo - eps && $0.y <= sideHi + eps }
    let noseIn = cos(theta - parkDeep) > 0
    return noseIn ? (fullyInside || bayOk) : bayOk
}
