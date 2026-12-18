import Foundation

/// Vehicle / map family. Cars and large vehicles are parallel
/// systems: separate level sets, garages, custom libraries and
/// records; a level's `mapType` uses the same enum.
public enum VehicleClass: String, Codable, CaseIterable, Hashable, Sendable {
    case car
    case large
    /// Reference vehicle used for editor validation / defaults.
    public var referenceVehicleId: String {
        self == .large ? "bus12" : Vehicles.defaultId
    }
}

/// Trailer unit of an articulated outfit (phase 2). The tractor/car
/// keeps its own Vehicle dimensions; the trailer body is a second
/// rigid body pinned at the hitch. Geometry is measured from the
/// hitch point along the trailer heading:
/// - hitchBehindRearAxle: hitch offset behind the tractor rear axle
///   (negative = fifth wheel slightly ahead of the axle).
/// - frontAheadOfHitch: trailer body front ahead of the hitch
///   (semi: kingpin inset, body overlaps the tractor; car trailer:
///   negative, the drawbar gap).
/// - hitchToAxle: hitch to trailer axle(-group) centre — the
///   kinematic length that sets how fast the trailer folds.
public struct TrailerSpec: Codable, Equatable, Sendable {
    public var bodyLength: Double
    public var bodyWidth: Double
    public var hitchBehindRearAxle: Double
    public var frontAheadOfHitch: Double
    public var hitchToAxle: Double
    public var tireLen: Double
    public var tireWid: Double
    /// Approved sprite asset id (car-<spriteId>) + its calibration.
    public var spriteId: String
    public var spriteBodyFrac: Double
    /// Drawn sprite length: body length for the semi box; the small
    /// trailer's sprite includes its drawbar (3.5 m unit).
    public var spriteLength: Double
    public init(bodyLength: Double, bodyWidth: Double,
                hitchBehindRearAxle: Double, frontAheadOfHitch: Double,
                hitchToAxle: Double, tireLen: Double, tireWid: Double,
                spriteId: String, spriteBodyFrac: Double,
                spriteLength: Double? = nil) {
        self.bodyLength = bodyLength; self.bodyWidth = bodyWidth
        self.hitchBehindRearAxle = hitchBehindRearAxle
        self.frontAheadOfHitch = frontAheadOfHitch
        self.hitchToAxle = hitchToAxle
        self.tireLen = tireLen; self.tireWid = tireWid
        self.spriteId = spriteId
        self.spriteBodyFrac = spriteBodyFrac
        self.spriteLength = spriteLength ?? bodyLength
    }
    /// Sprite centre offset from the hitch along the trailer heading.
    public var spriteCentreFromHitch: Double {
        // Sprite front tip sits frontAheadOfHitch + (spriteLength -
        // bodyLength) ahead of the hitch (drawbar reaches the hitch).
        frontAheadOfHitch + (spriteLength - bodyLength) - spriteLength / 2
    }
    /// Tail distance behind the hitch when straight.
    public var tailBehindHitch: Double { bodyLength - frontAheadOfHitch }
    /// Body centre offset from the hitch along the trailer heading
    /// (negative = behind the hitch).
    public var centreFromHitch: Double { frontAheadOfHitch - bodyLength / 2 }
    /// Trailer rear overhang behind its axle centre.
    public var rearOverhang: Double { tailBehindHitch - hitchToAxle }
}

/// Selectable vehicle (web car.js VEHICLES, contract fields only).
/// length/width/wheelbase are the reference cars' published dimensions
/// (width without mirrors); spriteBodyFrac is the measured body width as a
/// fraction of the sprite image width, so the drawn body is exactly `width`.
public struct Vehicle: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var label: String
    public var ref: String
    public var bodyType: String
    public var length: Double
    public var width: Double
    public var wheelbase: Double
    public var rearOverhang: Double
    public var track: Double
    public var maxSteerDeg: Double
    public var tireLen: Double
    public var tireWid: Double
    public var spriteBodyFrac: Double
    public var vehicleClass: VehicleClass
    /// Non-nil for articulated outfits (semi / car + small trailer).
    public var trailer: TrailerSpec?

    public init(id: String, label: String, ref: String, bodyType: String,
                length: Double, width: Double, wheelbase: Double,
                rearOverhang: Double, track: Double, maxSteerDeg: Double,
                tireLen: Double, tireWid: Double, spriteBodyFrac: Double,
                vehicleClass: VehicleClass = .car,
                trailer: TrailerSpec? = nil) {
        self.id = id; self.label = label; self.ref = ref; self.bodyType = bodyType
        self.length = length; self.width = width; self.wheelbase = wheelbase
        self.rearOverhang = rearOverhang; self.track = track
        self.maxSteerDeg = maxSteerDeg; self.tireLen = tireLen; self.tireWid = tireWid
        self.spriteBodyFrac = spriteBodyFrac
        self.vehicleClass = vehicleClass
        self.trailer = trailer
    }

    public var maxSteer: Double { maxSteerDeg * Geometry.deg2rad }
    public var frontOverhang: Double { length - wheelbase - rearOverhang }
    /// Distance from the rear axle to the centre of the body.
    public var centerOffset: Double { length / 2 - rearOverhang }
    public var isArticulated: Bool { trailer != nil }
    /// Whole outfit length nose-to-trailer-tail when straight
    /// (= length for rigid vehicles). Camera / garage use this.
    public var totalLength: Double {
        guard let t = trailer else { return length }
        // Nose ahead of rear axle + hitch behind axle + tail behind hitch.
        return wheelbase + frontOverhang + t.hitchBehindRearAxle
            + t.tailBehindHitch
    }
    /// Length that decides bay sizing / pass judging: the trailer
    /// body for articulated outfits, the vehicle itself otherwise.
    public var judgedLength: Double { trailer?.bodyLength ?? length }
    public var judgedWidth: Double { trailer?.bodyWidth ?? width }
    /// Sprite asset id for the tractor/car body. The car-trailer
    /// outfit reuses the default hatchback art, per user direction.
    public var spriteId: String { id == "cartrailer" ? "hatchback" : id }
}

public enum Vehicles {
    public static let defaultId = "hatchback"
    public static let all: [Vehicle] = table
    /// Unknown ids fall back to the default vehicle (web setVehicle behaviour).
    public static func byId(_ id: String) -> Vehicle {
        all.first { $0.id == id } ?? all[0]
    }
    public static func exists(_ id: String) -> Bool { all.contains { $0.id == id } }
    public static func all(in vehicleClass: VehicleClass) -> [Vehicle] {
        all.filter { $0.vehicleClass == vehicleClass }
    }
    public static let defaultLargeId = "bus12"
    /// Selected vehicle for a class, falling back to that class's
    /// default when the stored id belongs to the other class (the two
    /// garages must never leak into each other).
    public static func selected(id: String, in vehicleClass: VehicleClass) -> Vehicle {
        if let v = all.first(where: { $0.id == id }), v.vehicleClass == vehicleClass {
            return v
        }
        return byId(vehicleClass.referenceVehicleId)
    }

    /// Nearest selectable vehicle by size (parked cars have no model; web
    /// render.js nearestVehicleId).
    public static func nearestId(length: Double, width: Double) -> String {
        // Size alone decides the family: anything bus/truck-sized
        // matches a large sprite, never a stretched hatchback.
        let pool = (length >= 6.0 ? all(in: .large) : all(in: .car))
            .filter { !$0.isArticulated }
        var best = pool[0], bestScore = Double.infinity
        for v in pool {
            let score = abs(v.length - length) + abs(v.width - width)
            if score < bestScore { bestScore = score; best = v }
        }
        return best.id
    }
}

/// Shared dynamics (web CAR constants, identical for every vehicle).
public enum Dynamics {
    public static let steerRate = 60 * Geometry.deg2rad        // rad/s while held
    public static let autoCenterPerMetre = 9 * Geometry.deg2rad // self-centring per metre driven
    public static let maxFwd = 5.0    // m/s
    public static let maxRev = 3.6    // m/s
    public static let accel = 3.2     // m/s²
    public static let brake = 9.0     // m/s² pressing the opposite pedal
    public static let coast = 2.8     // m/s² rolling deceleration

    /// Per-class dynamics: a 12 m bus accelerates, brakes and winds
    /// its steering on noticeably slower than a hatchback, and its
    /// yard speeds are lower. Car values are the constants above.
    public struct Profile: Sendable {
        public var steerRate: Double
        public var maxFwd: Double
        public var maxRev: Double
        public var accel: Double
        public var brake: Double
        public var coast: Double
    }
    public static func profile(for vehicle: Vehicle) -> Profile {
        if vehicle.isArticulated {
            // Reversing an outfit is a creep-speed manoeuvre; the
            // semi also pulls away like a loaded truck.
            return vehicle.vehicleClass == .large
                ? Profile(steerRate: 34 * Geometry.deg2rad,
                          maxFwd: 4.2, maxRev: 1.8,
                          accel: 1.35, brake: 4.0, coast: 1.4)
                : Profile(steerRate: 44 * Geometry.deg2rad,
                          maxFwd: 4.0, maxRev: 2.4,
                          accel: 2.4, brake: 7.0, coast: 2.2)
        }
        if vehicle.vehicleClass == .large {
            return Profile(steerRate: 42 * Geometry.deg2rad,
                           maxFwd: 4.8, maxRev: 2.4,
                           accel: 1.7, brake: 4.5, coast: 1.6)
        }
        return Profile(steerRate: steerRate, maxFwd: maxFwd,
                       maxRev: maxRev, accel: accel,
                       brake: brake, coast: coast)
    }
}

/// Kinematic bicycle model, rear-axle reference (web car.js).
public enum Kinematics {
    /// Body-centre pose → rear-axle pose.
    public static func centerToRear(x: Double, y: Double, angle: Double, vehicle: Vehicle) -> Pose {
        let c = vehicle.centerOffset
        return Pose(x: x - c * cos(angle), y: y - c * sin(angle), theta: angle)
    }

    /// Body centre of a rear-axle pose.
    public static func bodyCenter(_ p: Pose, vehicle: Vehicle) -> Vec2 {
        let c = vehicle.centerOffset
        return Vec2(x: p.x + c * cos(p.theta), y: p.y + c * sin(p.theta))
    }

    /// Move the rear axle by arc length ds with front-wheel angle delta (exact arc).
    public static func advance(_ p: Pose, ds: Double, delta: Double, vehicle: Vehicle) -> Pose {
        if abs(delta) < 1e-6 {
            return Pose(x: p.x + ds * cos(p.theta), y: p.y + ds * sin(p.theta), theta: p.theta)
        }
        let r = vehicle.wheelbase / tan(delta)
        let nt = p.theta + ds / r
        return Pose(x: p.x + r * (sin(nt) - sin(p.theta)),
                    y: p.y - r * (cos(nt) - cos(p.theta)),
                    theta: nt)
    }

    /// World positions of the four tyre centres: [frontLeft, frontRight, rearLeft, rearRight].
    public static func wheelPositions(_ p: Pose, vehicle: Vehicle) -> [Vec2] {
        let ux = cos(p.theta), uy = sin(p.theta)
        let nx = -uy, ny = ux // car's right side
        let t = vehicle.track / 2, l = vehicle.wheelbase
        let fx = p.x + l * ux, fy = p.y + l * uy
        return [
            Vec2(x: fx - t * nx, y: fy - t * ny),
            Vec2(x: fx + t * nx, y: fy + t * ny),
            Vec2(x: p.x - t * nx, y: p.y - t * ny),
            Vec2(x: p.x + t * nx, y: p.y + t * ny),
        ]
    }

    /// Predict tyre paths for `dist` metres (negative = reversing) at fixed steer.
    /// Returns one [FL, FR, RL, RR] entry per step, starting at the current pose.
    public static func predictPath(_ p: Pose, delta: Double, dist: Double,
                                   vehicle: Vehicle, step: Double = 0.1) -> [[Vec2]] {
        let n = max(1, Int((abs(dist) / step).rounded()))
        let ds = dist / Double(n)
        var out = [wheelPositions(p, vehicle: vehicle)]
        var q = p
        for _ in 0..<n {
            q = advance(q, ds: ds, delta: delta, vehicle: vehicle)
            out.append(wheelPositions(q, vehicle: vehicle))
        }
        return out
    }
}
