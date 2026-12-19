import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Self-contained assertion harness (way-journal-ios core-tests pattern).
// Logic tests ported from web tests/{geometry,collision,vehicles,custom}.test.js;
// rendering/storage/DOM-only web tests are out of scope for Core.

nonisolated(unsafe) var passed = 0
nonisolated(unsafe) var failed = 0

func check(_ condition: Bool, _ name: String) {
    if condition { passed += 1 } else { failed += 1; print("FAIL: \(name)") }
}
func checkClose(_ actual: Double, _ expected: Double, _ name: String, tol: Double = 1e-9) {
    check(abs(actual - expected) <= tol, "\(name) (got \(actual), want \(expected))")
}

func levelsDir() -> String {
    if let env = ProcessInfo.processInfo.environment["LEVELS_DIR"] { return env }
    let fm = FileManager.default
    let candidates = [
        "Resources/Levels",
        (CommandLine.arguments.first ?? "") + "/../../Resources/Levels",
        NSString(string: #filePath).deletingLastPathComponent + "/../Resources/Levels",
    ]
    for c in candidates where fm.fileExists(atPath: c + "/builtin.json") { return c }
    return "Resources/Levels"
}
func loadLevels(_ file: String) -> [Level] {
    let data = try! Data(contentsOf: URL(fileURLWithPath: levelsDir() + "/" + file))
    return try! JSONDecoder().decode([Level].self, from: data)
}

let hatch = Vehicles.byId(Vehicles.defaultId)
func fakeLevel(items: [LevelItem], start: StartPose,
               target: Target = Target(x: 35, y: 35, w: 5, h: 2.6, angle: 0,
                                       headings: [0], tol: 10),
               bounds: Bounds = Bounds(x: 0, y: 0, w: 40, h: 40),
               custom: Bool = false, stages: [[Target]]? = nil, par: Int = 0) -> Level {
    Level(id: "test-level", name: "Test", description: "", par: par,
          bounds: bounds, start: start, target: target, items: items,
          background: "#474b52", custom: custom, stages: stages)
}
func item(_ type: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
          angle: Double = 0, color: String? = "#888888") -> LevelItem {
    LevelItem(id: "item-\(type)-\(x)-\(y)", type: type, x: x, y: y, w: w, h: h,
              angle: angle, color: color)
}

// MARK: Vehicles (vehicles.test.js)

let expected: [String: (Int, Int, Int, Double)] = [
    "hatchback": (4380, 1830, 2700, 35), "mini": (3876, 1744, 2495, 38),
    "sylphy": (4652, 1815, 2712, 35), "s60": (4778, 1850, 2872, 35),
    "bmw530li": (5175, 1900, 3105, 34), "maybach": (5469, 1921, 3396, 33),
    "xc60": (4708, 1902, 2865, 35), "bmwx5": (5060, 2004, 3105, 34),
    "gls": (5210, 2030, 3135, 32.5), "lexuslm": (5125, 1890, 3000, 33),
    "lil6": (4925, 1960, 2920, 34),
]
check(Vehicles.all.count == 16, "16 vehicles")
check(Vehicles.all(in: .car).count == 11, "11 cars")
check(Vehicles.all(in: .large).count == 5, "5 large vehicles")
check(Set(Vehicles.all.map(\.id)).count == 16, "vehicle ids unique")
for v in Vehicles.all(in: .car) {
    let e = expected[v.id]!
    check(Int((v.length * 1000).rounded()) == e.0, "\(v.id) length")
    check(Int((v.width * 1000).rounded()) == e.1, "\(v.id) width")
    check(Int((v.wheelbase * 1000).rounded()) == e.2, "\(v.id) wheelbase")
    check(v.maxSteerDeg == e.3, "\(v.id) max steer")
    check(["hatch", "sedan", "suv", "mpv"].contains(v.bodyType), "\(v.id) body type")
    check(!v.label.isEmpty && !v.ref.isEmpty, "\(v.id) names")
    check(v.rearOverhang > 0.5 && v.rearOverhang < 1.35, "\(v.id) rear overhang")
    check(v.frontOverhang > 0.6 && v.frontOverhang < 1.25, "\(v.id) front overhang")
    check(abs(v.track - (v.width - 0.27)) < 0.06, "\(v.id) track")
    check(v.tireLen > 0.55 && v.tireLen < 0.8, "\(v.id) tyre length")
    check(v.tireWid > 0.19 && v.tireWid < 0.3, "\(v.id) tyre width")
    let r = v.wheelbase / tan(v.maxSteer)
    check(r > 3.0 && r < 5.6, "\(v.id) turning radius")
    check(v.spriteBodyFrac >= 0.80 && v.spriteBodyFrac <= 0.95, "\(v.id) spriteBodyFrac")
}
func turnRadius(_ id: String) -> Double {
    let v = Vehicles.byId(id); return v.wheelbase / tan(v.maxSteer)
}
check(turnRadius("mini") < turnRadius("hatchback"), "MINI turns tighter")
check(turnRadius("maybach") > turnRadius("bmw530li"), "Maybach turns wider")
check(turnRadius("gls") > turnRadius("xc60"), "GLS turns wider than XC60")
check(hatch.length == 4.38 && hatch.width == 1.83 && hatch.wheelbase == 2.70
      && hatch.track == 1.56 && hatch.rearOverhang == 0.78, "default vehicle is original car")
checkClose(hatch.maxSteer, 35 * .pi / 180, "default maxSteer")
checkClose(hatch.centerOffset, 4.38 / 2 - 0.78, "default centerOffset")
check(Vehicles.byId("no-such-vehicle").id == Vehicles.defaultId, "unknown id falls back")
check(Vehicles.nearestId(length: 3.9, width: 1.75) == "mini", "nearest mini")
check(Vehicles.nearestId(length: 5.45, width: 1.92) == "maybach", "nearest maybach")
check(Vehicles.nearestId(length: 4.4, width: 1.83) == "hatchback", "nearest hatchback")
let frac = Dictionary(uniqueKeysWithValues: Vehicles.all.map { ($0.id, $0.spriteBodyFrac) })
check(frac["mini"]! < 0.90 && frac["xc60"]! < 0.90 && frac["lexuslm"]! < 0.90, "narrow sprites")
check(frac["hatchback"]! > frac["mini"]!, "hatchback frac > mini")

// Switching vehicle changes body/kinematics (maybach half circle).
do {
    let maybach = Vehicles.byId("maybach")
    let body = CarBody.rect(pose: Kinematics.centerToRear(x: 10, y: 10, angle: 0, vehicle: maybach),
                            vehicle: maybach)
    check(body.hw == 5.469 / 2 && body.hh == 1.921 / 2, "maybach body extents")
    checkClose(body.x, 10, "maybach body centre x"); checkClose(body.y, 10, "maybach body centre y")
    let r = maybach.wheelbase / tan(maybach.maxSteer)
    var p = Pose(x: 0, y: 0, theta: 0)
    for _ in 0..<1000 { p = Kinematics.advance(p, ds: .pi * r / 1000, delta: maybach.maxSteer, vehicle: maybach) }
    check(abs(p.x) < 1e-6 && abs(p.y - 2 * r) < 1e-6, "maybach half circle")
}

// MARK: Geometry (geometry.test.js)

do {
    let a = CollisionShape(x: 0, y: 0, hw: 2, hh: 1, angle: 0)
    check(Collision.rectsOverlap(a, CollisionShape(x: 3.9, y: 0, hw: 2, hh: 1, angle: 0)), "SAT overlap")
    check(!Collision.rectsOverlap(a, CollisionShape(x: 4.1, y: 0, hw: 2, hh: 1, angle: 0)), "SAT separated")
    check(Collision.rectsOverlap(a, CollisionShape(x: 0, y: 2.5, hw: 2, hh: 1, angle: .pi / 4)), "SAT rotated")
    check(!Collision.rectsOverlap(a, CollisionShape(x: 3.5, y: 2.5, hw: 1, hh: 0.2, angle: .pi / 4)), "SAT rotated separated")
    let c = Collision.contactPoint(a, CollisionShape(x: 3.9, y: 0, hw: 2, hh: 1, angle: 0))
    check(abs(c.x - 1.95) < 0.1 && abs(c.y) < 1e-9, "contact point")
    let r = CollisionShape(x: 5, y: 0, hw: 1, hh: 1, angle: 0)
    checkClose(Collision.rayRect(ox: 0, oy: 0, dx: 1, dy: 0, r, maxT: 10), 4, "rayRect hit")
    check(Collision.rayRect(ox: 0, oy: 0, dx: -1, dy: 0, r, maxT: 10) == .infinity, "rayRect miss")
    check(Collision.pointInRect(5.5, 0.5, r), "pointInRect")
    let radius = hatch.wheelbase / tan(hatch.maxSteer)
    var p = Pose(x: 0, y: 0, theta: 0)
    for _ in 0..<1000 { p = Kinematics.advance(p, ds: .pi * radius / 1000, delta: hatch.maxSteer, vehicle: hatch) }
    check(abs(p.x) < 1e-6 && abs(p.y - 2 * radius) < 1e-6, "turning circle L/tan(delta)")
    checkClose(Geometry.wrapAngle(.pi), -.pi, "wrapAngle pi (web semantics)")
    checkClose(Geometry.wrapAngle(3 * .pi / 2), -.pi / 2, "wrapAngle 3pi/2")
}

// MARK: Collision shapes (collision.test.js)

func carShape(_ x: Double, _ y: Double, vehicle: Vehicle = hatch) -> CollisionShape {
    CollisionShape(x: x, y: y, hw: vehicle.length / 2, hh: vehicle.width / 2, angle: 0, kind: .car)
}
do {
    let a = carShape(0, 0)
    let diag = carShape(hatch.length - 0.18, hatch.width - 0.13)
    check(Collision.rectsOverlap(a, diag), "sharp rects would collide at corners")
    check(!Collision.shapesOverlap(a, diag), "chamfered corners pass")
    check(Collision.shapesOverlap(a, carShape(0, hatch.width - 0.01)), "side contact collides")
    check(!Collision.shapesOverlap(a, carShape(0, hatch.width + 0.01)), "side clearance")
    check(Collision.shapesOverlap(a, carShape(hatch.length - 0.01, 0)), "nose-tail contact")
    check(!Collision.shapesOverlap(a, carShape(hatch.length + 0.01, 0)), "nose-tail clearance")
    check(!Collision.pointInShape(a.hw - 0.01, a.hh - 0.01, a), "rect corner outside octagon")
    check(Collision.pointInShape(a.hw - 0.01, 0, a), "nose point inside octagon")

    let cone = CollisionShape(x: a.hw + 0.20, y: a.hh + 0.20, hw: 0.25, hh: 0.25,
                              angle: 0, kind: .circle, circleRadius: 0.22)
    check(Collision.rectsOverlap(a, cone), "square cone box would collide")
    check(!Collision.shapesOverlap(a, cone), "round cone clears corner")
    var coneHit = cone; coneHit.x = a.hw + 0.10; coneHit.y = 0
    check(Collision.shapesOverlap(a, coneHit), "cone against nose hits")
}

// Silhouettes: extents + 530Li nose taper.
for v in Vehicles.all {
    let pts = Silhouettes.points(vehicleId: v.id, length: v.length, width: v.width)
    check(pts.count >= 40 && pts.count <= (v.vehicleClass == .large ? 130 : 90), "\(v.id) silhouette \(pts.count) points")
    let nose = pts.map(\.x).max()!, tail = pts.map(\.x).min()!
    let mirror = pts.map { abs($0.y) }.max()!
    check(nose <= v.length / 2 + 0.01 && nose > v.length / 2 - 0.05, "\(v.id) nose extent")
    check(tail >= -v.length / 2 - 0.01 && tail < -v.length / 2 + 0.08, "\(v.id) tail extent")
    check(mirror > v.width / 2 + 0.05, "\(v.id) mirror past body")
}
check(Silhouettes.points(vehicleId: "unknown", length: 4, width: 2).isEmpty, "unknown silhouette empty")
do {
    let pts = Silhouettes.points(vehicleId: "bmw530li", length: 5.175, width: 1.9)
    let x = 5.175 / 2 - 0.10
    var half = 0.0
    for i in pts.indices {
        let a = pts[i], b = pts[(i + 1) % pts.count]
        if (a.x - x) * (b.x - x) <= 0, a.x != b.x {
            half = max(half, abs(a.y + ((x - a.x) / (b.x - a.x)) * (b.y - a.y)))
        }
    }
    check(half > 0.45 && half < 0.62, "530Li half-width near nose \(half)")
}

// Silhouette precision (5 cm nose / 3 cm side / mirror / sensor ray).
do {
    let bmw = Vehicles.byId("bmw530li")
    let body = CarBody.shape(pose: Kinematics.centerToRear(x: 0, y: 0, angle: 0, vehicle: bmw),
                             vehicle: bmw)
    check(body.kind == .poly, "body is silhouette poly")
    let pts = body.polygon!
    let noseX = pts.map(\.x).max()!
    func wallAt(_ edgeX: Double) -> CollisionShape {
        CollisionShape(x: edgeX + 0.25, y: 0, hw: 0.25, hh: 3, angle: 0)
    }
    check(!Collision.shapesOverlap(body, wallAt(noseX + 0.05)), "5cm nose gap")
    check(Collision.shapesOverlap(body, wallAt(noseX - 0.01)), "nose contact")
    func coneAt(_ y: Double) -> CollisionShape {
        CollisionShape(x: bmw.length / 2 - 0.10, y: y, hw: 0.05, hh: 0.05,
                       angle: 0, kind: .circle, circleRadius: 0.05)
    }
    check(!Collision.shapesOverlap(body, coneAt(0.64)), "nose-corner clearance")
    check(Collision.shapesOverlap(body, coneAt(0.59)), "nose-corner contact")
    let rearHalf = pts.filter { $0.x < 0 }.map { abs($0.y) }.max()!
    func sideWall(_ edgeY: Double) -> CollisionShape {
        CollisionShape(x: -1.2, y: edgeY + 0.25, hw: 1.2, hh: 0.25, angle: 0)
    }
    check(!Collision.shapesOverlap(body, sideWall(rearHalf + 0.03)), "3cm side gap")
    check(Collision.shapesOverlap(body, sideWall(rearHalf - 0.01)), "side contact")
    let mirror = pts.max { abs($0.y) < abs($1.y) }!
    func mirrorBlock(_ innerY: Double) -> CollisionShape {
        CollisionShape(x: mirror.x, y: innerY + 0.1, hw: 0.1, hh: 0.1, angle: 0)
    }
    check(Collision.shapesOverlap(body, mirrorBlock(abs(mirror.y) - 0.02)), "mirror contact")
    check(!Collision.shapesOverlap(body, mirrorBlock(abs(mirror.y) + 0.03)), "mirror clearance")
    let parked = CollisionShape(x: 6, y: 0, hw: bmw.length / 2, hh: bmw.width / 2,
                                angle: .pi, kind: .poly, polygon: pts,
                                radius: Silhouettes.polygonRadius(pts))
    let d = Collision.rayShape(ox: 0, oy: 0, dx: 1, dy: 0, parked, maxT: 10)
    check(abs(d - (6 - noseX)) < 0.02, "ray to nose tip")
    check(Collision.rayShape(ox: 0, oy: 0.85, dx: 1, dy: 0, parked, maxT: 10) > 6 - noseX + 0.2,
          "ray beside tapered nose travels further")
}

// MARK: Engine driving / crash contact / clearance

do { // crash stops at contact point, no repeat while blocked
    let wall = item("wall", 10, 10, 0.5, 10)
    let startX = 9.75 - 0.03 - hatch.length / 2
    let level = fakeLevel(items: [wall], start: StartPose(x: startX, y: 10, angle: 0))
    let engine = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: hatch), vehicle: hatch)
    var events: [GameEvent] = []
    for _ in 0..<120 where engine.crashes == 0 {
        events += engine.step(input: DriveInput(throttle: 1), dt: 1.0 / 60)
    }
    check(engine.crashes == 1, "crash counted")
    check(events.contains { if case .crash = $0 { return true }; return false }, "crash event emitted")
    let nosePts = Silhouettes.points(vehicleId: hatch.id, length: hatch.length, width: hatch.width)
    let nose = engine.bodyCenter.x + nosePts.map(\.x).max()!
    let gap = 9.75 - nose
    check(gap >= -0.001 && gap < 0.01, "stopped at contact, gap \(gap * 1000)mm")
    for _ in 0..<30 { engine.step(input: DriveInput(throttle: 1), dt: 1.0 / 60) }
    check(engine.crashes == 1, "no repeat crash while blocked")
    let nose2 = engine.bodyCenter.x + nosePts.map(\.x).max()!
    check(9.75 - nose2 >= -0.001, "never creeps through wall")
    check(!engine.lastCrashContacts.isEmpty, "crash contact recorded")
}

do { // driving past parked corner with clearance, then real contact
    let parked = item("car", 12, 10, hatch.length, hatch.width)
    let y = 10 + hatch.width - 0.25
    let level = fakeLevel(items: [parked], start: StartPose(x: 7.0, y: y, angle: 0))
    let engine = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: hatch), vehicle: hatch)
    let rearEdge = 12 - hatch.length / 2
    for _ in 0..<600 where engine.bodyCenter.x + hatch.length / 2 < rearEdge + 0.10 {
        engine.step(input: DriveInput(throttle: 1), dt: 1.0 / 60)
    }
    check(engine.bodyCenter.x + hatch.length / 2 >= rearEdge + 0.10, "nose passed corner")
    check(engine.crashes == 0, "corner clearance is not a crash")
    for _ in 0..<600 where engine.crashes == 0 {
        engine.step(input: DriveInput(throttle: 1), dt: 1.0 / 60)
    }
    check(engine.crashes == 1, "real contact still crashes")
}

do { // mirrors pass with 5cm clearance, clip at 5cm overlap
    let bmw = Vehicles.byId("bmw530li")
    let pts = Silhouettes.points(vehicleId: bmw.id, length: bmw.length, width: bmw.width)
    let mirrorHalf = pts.map { abs($0.y) }.max()!
    func drive(_ dy: Double) -> GameEngine {
        let parked = item("car", 16, 10, bmw.length, bmw.width)
        let level = fakeLevel(items: [parked], start: StartPose(x: 8, y: 10 + dy, angle: 0))
        let engine = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: bmw), vehicle: bmw)
        for _ in 0..<900 where engine.bodyCenter.x < 19 && engine.crashes == 0 {
            engine.step(input: DriveInput(throttle: 0.4), dt: 1.0 / 60)
        }
        return engine
    }
    let clear = drive(mirrorHalf * 2 + 0.05)
    check(clear.crashes == 0, "mirrors clear by 5cm")
    check(clear.bodyCenter.x >= 19, "drove past parked car")
    let clip = drive(mirrorHalf * 2 - 0.05)
    check(clip.crashes == 1, "mirror clip crashes")
}

do { // pedals / steering semantics
    let level = fakeLevel(items: [], start: StartPose(x: 5, y: 20, angle: 0))
    let e = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: hatch), vehicle: hatch)
    for _ in 0..<200 { e.step(input: DriveInput(throttle: 1), dt: 1.0 / 60) }
    checkClose(e.speed, Dynamics.maxFwd, "max forward speed", tol: 1e-9)
    let xAtMax = e.pose.x
    for _ in 0..<600 where e.speed > 0 { e.step(input: .none, dt: 1.0 / 60) }
    check(e.speed == 0 && e.pose.x > xAtMax, "coasts to stop")
    // Reverse pedal brakes first, then reverses to maxRev.
    let level2 = fakeLevel(items: [], start: StartPose(x: 20, y: 20, angle: 0))
    let e2 = GameEngine(scenario: ScenarioBuilder.build(level2, vehicle: hatch), vehicle: hatch)
    for _ in 0..<60 { e2.step(input: DriveInput(throttle: 1), dt: 1.0 / 60) }
    check(e2.speed > 0, "moving forward")
    e2.step(input: DriveInput(brake: 1), dt: 1.0 / 60)
    check(e2.braking, "opposite pedal brakes")
    for _ in 0..<200 { e2.step(input: DriveInput(brake: 1), dt: 1.0 / 60) }
    checkClose(e2.speed, -Dynamics.maxRev, "max reverse speed", tol: 1e-9)
    check(e2.reversals >= 1, "reversal counted")
    // Both pedals cancel -> coast.
    let vBefore = e2.speed
    e2.step(input: DriveInput(throttle: 1, brake: 1), dt: 1.0 / 60)
    check(abs(e2.speed) < abs(vBefore), "both pedals coast")
    // Steering: delta, clamp, self-centring only while moving, target rate.
    let e3 = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: hatch), vehicle: hatch)
    e3.step(input: DriveInput(steerDelta: 10), dt: 1.0 / 60)
    checkClose(e3.steer, hatch.maxSteer, "steer clamped to lock")
    e3.step(input: .none, dt: 1.0 / 60)
    checkClose(e3.steer, hatch.maxSteer, "no self-centring standing still")
    for _ in 0..<120 { e3.step(input: DriveInput(throttle: 1), dt: 1.0 / 60) }
    check(e3.steer < hatch.maxSteer, "self-centres while driving")
    let e4 = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: hatch), vehicle: hatch)
    e4.step(input: DriveInput(steerTarget: hatch.maxSteer), dt: 1.0 / 60)
    checkClose(e4.steer, Dynamics.steerRate / 60, "steerTarget approached at steerRate")
    check(e4.predictedPath.count == 16, "predictedPath points")
    check(e4.predictedWheelPaths(forward: true).count == 16, "predicted wheel paths")
}

// MARK: Bay rule (vehicles.test.js)

do {
    let bayTarget = Target(x: 10, y: 10, w: 2.6, h: 5, angle: 0,
                           headings: [.pi / 2], tol: 7, parkDeep: -.pi / 2)
    let spec = TargetSpec(bayTarget)
    func bodyAt(_ x: Double, _ y: Double, _ angle: Double, _ v: Vehicle) -> CollisionShape {
        CarBody.rect(pose: Kinematics.centerToRear(x: x, y: y, angle: angle, vehicle: v), vehicle: v)
    }
    let maybach = Vehicles.byId("maybach")
    let y = 7.5 + 0.3 + maybach.length / 2
    check(targetInside(body: bodyAt(10, y, .pi / 2, maybach), theta: .pi / 2, spec: spec),
          "long car tail at back line parks, nose out")
    let yEdge = 7.5 + bayTailTolerance + maybach.length / 2
    check(targetInside(body: bodyAt(10, yEdge, .pi / 2, maybach), theta: .pi / 2, spec: spec),
          "tail at tolerance edge counts")
    check(!targetInside(body: bodyAt(10.4, y, .pi / 2, maybach), theta: .pi / 2, spec: spec),
          "side over line fails")
    check(!targetInside(body: bodyAt(10, y + 0.7, .pi / 2, maybach), theta: .pi / 2, spec: spec),
          "tail too far fails")
    check(!targetInside(body: bodyAt(10, y - 0.5, .pi / 2, maybach), theta: .pi / 2, spec: spec),
          "tail past back line fails")
    check(!targetInside(body: bodyAt(10, y, .pi / 2 + 0.15, maybach), theta: .pi / 2 + 0.15, spec: spec),
          "angled corner over line fails")
    // Nose-in: fully-inside in a long bay, and sticking out with nose deep.
    var noseSpec = spec; noseSpec.parkDeep = .pi / 2
    var longSpec = noseSpec; longSpec.h = 6
    check(targetInside(body: bodyAt(10, 9.8, .pi / 2, hatch), theta: .pi / 2, spec: longSpec),
          "nose-in fully inside counts")
    let gls = Vehicles.byId("gls")
    let yg = 12.5 - 0.3 - gls.length / 2
    check(targetInside(body: bodyAt(10, yg, .pi / 2, gls), theta: .pi / 2, spec: noseSpec),
          "nose-in sticking out counts")
    // Plain target: whole car inside.
    let plain = TargetSpec(Target(x: 10, y: 10, w: 5.4, h: 2.3, angle: 0, headings: [0], tol: 6))
    check(!targetInside(body: bodyAt(10, 10, 0, maybach), theta: 0, spec: plain),
          "plain target rejects longer car")
    check(targetInside(body: bodyAt(10, 10, 0, hatch), theta: 0, spec: plain),
          "plain target accepts fitting car")
}

// MARK: Built-in + sample levels JSON

let builtin = loadLevels("builtin.json")
let samples = loadLevels("samples.json")
check(builtin.count == 12, "12 builtin levels")
check(samples.count == 2, "2 sample levels")
check(Set(builtin.map(\.id)).count == 12, "builtin ids unique")
check(builtin.allSatisfy { !$0.custom && $0.par >= 0 }, "builtin custom=false, par set")
check(samples.allSatisfy { $0.custom && $0.id.hasPrefix("sample-") }, "samples custom")

do { // parkDeep marks (vehicles.test.js)
    let byId = Dictionary(uniqueKeysWithValues: builtin.map { ($0.id, $0) })
    for id in ["diagonal-45", "diagonal-60-reverse", "perpendicular-forward", "perpendicular-reverse"] {
        check(byId[id]!.target.parkDeep != nil, "\(id) is a bay")
    }
    for id in ["parallel-forward", "parallel-easy", "parallel-tight",
               "turn-around-empty", "two-point-turn", "multi-point-turn"] {
        check(byId[id]!.target.parkDeep == nil, "\(id) full-inside rule")
    }
    for id in ["parking-lot-easy", "parking-lot-hard"] {
        let stages = byId[id]!.stages!
        check(stages.count == 2, "\(id) two stages")
        check(stages[0].allSatisfy { $0.parkDeep != nil }, "\(id) spots are bays")
        check(stages[1][0].parkDeep == nil && stages[1][0].label == "EXIT", "\(id) exit plain")
        check(byId[id]!.stageHints?.count == 2, "\(id) stage hints")
    }
}

for level in builtin { // scenario consistency (geometry.test.js)
    let scenario = ScenarioBuilder.build(level, vehicle: hatch)
    let solidItems = level.items.filter { !ItemDefs.isDrivable($0.type) }
    var solidRects = solidItems.map {
        CollisionShape(x: $0.x, y: $0.y, hw: $0.w / 2, hh: $0.h / 2, angle: $0.angle)
    }
    let trunks = (level.scenery ?? []).filter { $0.type == "tree" }
    solidRects += trunks.map {
        CollisionShape(x: $0.x ?? 0, y: $0.y ?? 0, hw: 0.3, hh: 0.3, angle: 0)
    }
    let solidTypes = solidItems.map(\.type) + trunks.map { _ in "tree" }
    let startBody = CarBody.rect(pose: scenario.startPose, vehicle: hatch)
    for (i, o) in solidRects.enumerated() {
        check(!Collision.rectsOverlap(startBody, o),
              "\(level.id) start clear of \(solidTypes[i]) \(i)")
    }
    for stage in scenario.stages {
        for t in stage {
            for (i, o) in solidRects.enumerated() where solidTypes[i] == "car" || solidTypes[i] == "tree" {
                check(!Collision.rectsOverlap(t.rect, o),
                      "\(level.id) target clear of \(solidTypes[i]) \(i)")
            }
            let pose = Kinematics.centerToRear(x: t.x, y: t.y, angle: t.headings[0], vehicle: hatch)
            let parked = CarBody.rect(pose: pose, vehicle: hatch)
            check(Collision.corners(parked).allSatisfy { Collision.pointInRect($0.x, $0.y, t.rect) },
                  "\(level.id) car fits target")
            for (i, o) in solidRects.enumerated() {
                check(!Collision.rectsOverlap(parked, o),
                      "\(level.id) parked pose clear of \(solidTypes[i]) \(i)")
            }
        }
    }
    let cars = zip(solidRects, solidTypes).filter { $0.1 == "car" || $0.1 == "tree" }.map(\.0)
    for i in cars.indices {
        for j in (i + 1)..<cars.count {
            check(!Collision.rectsOverlap(cars[i], cars[j]), "\(level.id) parked cars \(i)/\(j) apart")
        }
    }
    check(!scenario.obstacles.isEmpty && scenario.obstacles.contains { $0.type == "bound" },
          "\(level.id) bound walls built")
}

// MARK: Custom levels (custom.test.js)

do {
    check(ItemDefs.types == ["car", "wall", "cone", "barrier", "tree", "hedge", "post", "curb", "island", "bay",
                             "container", "platform", "shutter", "shelf", "tank"],
          "item types")
    check(ItemDefs.all["bay"]!.w == 5 && ItemDefs.all["bay"]!.h == 2.6
          && !ItemDefs.all["bay"]!.solid, "bay def")
    check(ItemDefs.all["car"] == ItemDef(label: "Parked car", w: 4.38, h: 1.83, color: "#1565c0", solid: true),
          "car item def")
    check(ItemDefs.all["wall"]!.w == 4 && ItemDefs.all["wall"]!.color == "#7a7d82", "wall def")
    check(ItemDefs.all["cone"]!.w == 0.5 && ItemDefs.all["barrier"]!.h == 0.35, "cone/barrier def")
    check(ItemDefs.all["tree"]!.w == 2.2 && ItemDefs.all["hedge"]!.w == 3, "tree/hedge def")
    check(ItemDefs.all["post"]!.w == 0.35 && ItemDefs.all["curb"]!.h == 0.25
          && ItemDefs.all["island"]!.h == 2, "post/curb/island def")
    for type in ItemDefs.types {
        check(ItemDefs.isSolid(type) == (type != "curb" && type != "island" && type != "bay"), "\(type) solidity")
    }
    check(LevelCodec.schemaVersion == 1 && LevelCodec.maxItems == 300, "codec constants")

    let ids = Set((0..<200).map { _ in LevelCodec.makeId() })
    check(ids.count == 200, "makeId unique")
    check(ids.allSatisfy { LevelCodec.isValidId($0) }, "makeId url-safe")
    check(LevelCodec.makeId(prefix: "item").hasPrefix("item-"), "makeId prefix")

    let cone = LevelCodec.makeItem(type: "cone", x: 3, y: 4)!
    check(cone.x == 3 && cone.y == 4 && cone.w == 0.5 && cone.h == 0.5 && cone.angle == 0, "makeItem defaults")
    check(cone.color == ItemDefs.all["cone"]!.color, "makeItem color")
    let car = LevelCodec.makeItem(type: "car", x: 1, y: 2, angleDeg: 270, color: "#ff0000", w: 5)!
    checkClose(car.angle, -90 * Geometry.deg2rad, "makeItem angle normalised")
    check(car.color == "#ff0000" && car.w == 5 && car.h == 1.83, "makeItem overrides")
    check(LevelCodec.makeItem(type: "rocket", x: 0, y: 0) == nil, "makeItem unknown type")
}

do { // default level playable + scenario conversion
    let level = LevelCodec.newCustomLevel()
    check(level.name == "我的自定义关卡" && level.par == 1, "default level meta")
    check(level.bounds == Bounds(x: 0, y: 0, w: 68, h: 44), "default map")
    check(level.background == "#474b52" && level.custom, "default bg/custom")
    check(level.target.w == 5 && level.target.h == 2.6, "default target size")
    check(level.target.angle == level.target.headings[0], "default target heading")
    func count(_ t: String) -> Int { level.items.filter { $0.type == t }.count }
    check(count("car") >= 2 && count("cone") >= 3 && count("barrier") >= 1
          && count("tree") >= 1 && count("wall") >= 1, "default items")
    let v = LevelCodec.validateDetailed(level: level, vehicle: hatch)
    check(v.errors.isEmpty && v.warnings.isEmpty, "default level validates clean \(v)")

    var withDrivable = level
    withDrivable.items.append(LevelCodec.makeItem(type: "curb", x: 20, y: 20)!)
    withDrivable.items.append(LevelCodec.makeItem(type: "island", x: 26, y: 18)!)
    let scenario = ScenarioBuilder.build(withDrivable, vehicle: hatch)
    check(scenario.level.id == level.id && scenario.custom, "scenario identity")
    check(scenario.targets.count == 1, "scenario one target")
    checkClose(scenario.targets[0].angle, -90 * Geometry.deg2rad, "target angle rad")
    check(scenario.targets[0].tol == 10 && scenario.targets[0].requireStop == true, "target tol/stop")
    checkClose(cos((scenario.targets[0].parkDeep ?? 0) - (level.target.headings[0] + .pi)), 1,
               "custom parkDeep opposite heading", tol: 1e-9)
    let obstacleTypes = Set(scenario.obstacles.map(\.type))
    for t in ["car", "cone", "barrier", "wall", "tree"] {
        check(obstacleTypes.contains(t), "\(t) solid obstacle")
    }
    check(scenario.curbZones.map(\.type).sorted() == ["curb", "island"], "drivable curb zones")
    let trunk = scenario.obstacles.first { $0.type == "tree" }!
    check(trunk.hw == 0.3 && trunk.shape == .circle && trunk.circleRadius == 0.3, "tree trunk only")
    let parked = scenario.obstacles.first { $0.type == "car" }!
    checkClose(parked.angle, -90 * Geometry.deg2rad, "parked car angle rad")
    check(parked.polygon != nil && parked.vehicleId != nil, "parked car silhouette")
    let coneObs = scenario.obstacles.first { $0.type == "cone" }!
    check(coneObs.shape == .circle && abs((coneObs.circleRadius ?? 0) - 0.22) < 1e-9, "cone circle 0.88")
}

do { // clone
    let level = LevelCodec.newCustomLevel()
    var copy = LevelCodec.cloneLevel(level)
    check(copy.id != level.id && copy.name == "我的自定义关卡 copy", "clone new id + suffix")
    copy.items[0].x = 999; copy.bounds.w = 12
    check(level.items[0].x != 999 && level.bounds.w == 68, "clone deep copy")
    let same = LevelCodec.cloneLevel(level, newId: false, nameSuffix: "")
    check(same.id == level.id && same.name == level.name, "clone same identity")
}

do { // export/import round-trip + bare import cleaning
    let level = LevelCodec.newCustomLevel()
    let data = try! LevelCodec.encodeExport(level)
    let text = String(data: data, encoding: .utf8)!
    check(text.contains("\"format\" : \"parking-trainer-custom-level\"")
          || text.contains("\"format\": \"parking-trainer-custom-level\""), "export format field")
    let back = try! LevelCodec.decodeImported(data)
    check(back.id == level.id && back.name == level.name && back.par == level.par, "roundtrip meta")
    check(back.bounds == level.bounds && back.background == level.background, "roundtrip map")
    checkClose(back.start.angle, level.start.angle, "roundtrip start angle", tol: 1e-9)
    checkClose(back.target.headings[0], level.target.headings[0], "roundtrip heading", tol: 1e-9)
    check(back.items.count == level.items.count, "roundtrip item count")
    for (a, b) in zip(back.items, level.items) {
        check(a.id == b.id && a.type == b.type && a.x == b.x && a.y == b.y
              && abs(a.angle - b.angle) < 1e-9 && a.color == b.color, "roundtrip item \(b.id)")
    }
    check(back.createdAt == level.createdAt, "roundtrip createdAt")

    // Bare level with messy values gets sanitised.
    var raw = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
    var rawLevel = raw["level"] as! [String: Any]
    rawLevel["name"] = "  Trimmed name  "
    rawLevel["id"] = "NOT VALID!"
    rawLevel["start"] = ["x": 4, "y": 11, "angle": 450]
    var rawTarget = rawLevel["target"] as! [String: Any]
    rawTarget["heading"] = -270
    rawLevel["target"] = rawTarget
    var rawItems = rawLevel["items"] as! [[String: Any]]
    rawItems[0]["x"] = 26.50004
    rawItems[0].removeValue(forKey: "id")
    rawItems[0].removeValue(forKey: "color")
    rawLevel["items"] = rawItems
    rawLevel.removeValue(forKey: "createdAt")
    rawLevel.removeValue(forKey: "updatedAt")
    raw = rawLevel
    let bare = try! LevelCodec.decodeImported(JSONSerialization.data(withJSONObject: raw))
    check(bare.name == "Trimmed name", "sanitize trims name")
    check(bare.id.hasPrefix("custom-"), "sanitize regenerates id")
    checkClose(bare.start.angle, 90 * Geometry.deg2rad, "sanitize start angle")
    checkClose(bare.target.headings[0], 90 * Geometry.deg2rad, "sanitize heading")
    check(bare.items[0].x == 26.5, "sanitize rounds numbers")
    check(!bare.items[0].id.isEmpty, "sanitize item id")
    check(bare.items[0].color == ItemDefs.all["car"]!.color, "sanitize default colour")
    check(bare.createdAt != nil && bare.updatedAt != nil, "sanitize timestamps")
}

do { // import rejects
    let level = LevelCodec.newCustomLevel()
    let data = try! LevelCodec.encodeExport(level)
    func mutated(_ mutate: (inout [String: Any]) -> Void) -> Data {
        var obj = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        mutate(&obj)
        return try! JSONSerialization.data(withJSONObject: obj)
    }
    func mutateLevel(_ mutate: @escaping (inout [String: Any]) -> Void) -> Data {
        mutated { obj in
            var l = obj["level"] as! [String: Any]
            mutate(&l)
            obj["level"] = l
        }
    }
    let cases: [(Data, String)] = [
        (Data("not json at all".utf8), "Invalid JSON"),
        (Data(repeating: 0x78, count: 1024 * 1024 + 1), "too large"),
        (mutated { $0["format"] = "something-else" }, "format"),
        (mutated { $0["schemaVersion"] = 2 }, "schema version"),
        (mutated { $0["schemaVersion"] = 1.1 }, "schema version"),
        (mutateLevel { $0["schemaVersion"] = 1.1 }, "schema version"),
        (mutateLevel { l in
            var items = l["items"] as! [[String: Any]]
            items.append(["id": "item-x", "type": "rocket", "x": 1, "y": 1, "w": 1, "h": 1, "angle": 0])
            l["items"] = items
        }, "unknown type"),
        (mutateLevel { l in
            l["items"] = (0...LevelCodec.maxItems).map {
                ["id": "item-\($0)", "type": "cone", "x": 1, "y": 1, "w": 0.5, "h": 0.5, "angle": 0] as [String: Any]
            }
        }, "too many items"),
        (mutateLevel { l in
            var items = l["items"] as! [[String: Any]]; items[0]["color"] = "red"; l["items"] = items
        }, "colour"),
        (mutateLevel { l in var m = l["map"] as! [String: Any]; m["bg"] = "#12345"; l["map"] = m },
         "background"),
        (mutateLevel { l in var m = l["map"] as! [String: Any]; m["w"] = 8; l["map"] = m },
         "Map width"),
        (mutateLevel { l in l.removeValue(forKey: "schemaVersion") }, "schema version"),
        (mutateLevel { l in l["name"] = "   " }, "name"),
        (mutateLevel { l in l["par"] = 1.5 }, "Par"),
    ]
    for (payload, needle) in cases {
        do {
            _ = try LevelCodec.decodeImported(payload)
            check(false, "import should reject: \(needle)")
        } catch let e as LevelCodec.CodecError {
            check(e.errors.joined(separator: " ").localizedCaseInsensitiveContains(needle),
                  "import rejects \(needle): \(e.errors)")
        } catch {
            check(false, "import rejects \(needle) with CodecError")
        }
    }
}

do { // validate catches / warns
    func errors(_ mutate: (inout Level) -> Void) -> (errors: [String], warnings: [String]) {
        var level = LevelCodec.newCustomLevel()
        mutate(&level)
        return LevelCodec.validateDetailed(level: level, vehicle: hatch)
    }
    check(errors { $0.items.append(LevelCodec.makeItem(type: "cone", x: $0.start.x, y: $0.start.y)!) }
        .errors.joined().contains("starting position overlaps a traffic cone"), "validate start on cone")
    check(errors { $0.target.w = 5; $0.target.h = 1.7 }.errors.joined().contains("too narrow"),
          "validate narrow target")
    let short = errors { $0.target.w = 3; $0.target.h = 2.6 }
    check(short.errors.isEmpty && short.warnings.joined().contains("shorter than your car"),
          "validate short target warns only")
    check(errors { $0.items.append(LevelCodec.makeItem(type: "wall", x: $0.target.x, y: $0.target.y)!) }
        .errors.joined().contains("target space overlaps a wall"), "validate walled target")
    check(errors { $0.start = StartPose(x: 1, y: 11, angle: 0) }
        .errors.joined().contains("starting position extends outside"), "validate start outside")
    check(errors { $0.target.x = 67.5 }.errors.joined().contains("target space extends outside"),
          "validate target outside")
    check(errors { $0.par = 99 }.errors.joined().contains("Par"), "validate par")
    check(errors { $0.items = [LevelCodec.makeItem(type: "tree", x: $0.target.x + 1.7, y: $0.target.y)!] }
        .errors.isEmpty, "tree canopy may overhang target")
    check(errors { $0.items = [LevelCodec.makeItem(type: "tree", x: $0.target.x, y: $0.target.y)!] }
        .errors.joined().contains("target space overlaps a tree"), "tree trunk in target")
    let curb = errors { $0.items.append(LevelCodec.makeItem(type: "curb", x: $0.start.x, y: $0.start.y)!) }
    check(curb.errors.isEmpty && curb.warnings.joined().contains("starting position is on a curb"),
          "validate curb warning")
    check(errors { $0.items.append(LevelCodec.makeItem(type: "cone", x: -2, y: 5)!) }
        .warnings.joined().contains("centred outside the map"), "validate outside item warning")
    let empty = errors { $0.items = [] }
    check(empty.errors.isEmpty && empty.warnings.joined().contains("no items"), "validate empty warning")
    // Validation follows vehicle width.
    var narrow = LevelCodec.newCustomLevel()
    narrow.target.w = 5; narrow.target.h = 1.95
    check(LevelCodec.validate(level: narrow, vehicle: hatch).isEmpty, "1.95 bay fits hatchback")
    check(LevelCodec.validate(level: narrow, vehicle: Vehicles.byId("gls"))
        .joined().contains("too narrow"), "1.95 bay too narrow for GLS")
}

do { // samples valid/playable, spawn clamp, sensor perimeter
    for level in samples {
        let v = LevelCodec.validateDetailed(level: level, vehicle: hatch)
        check(v.errors.isEmpty && v.warnings.isEmpty, "\(level.id) validates clean \(v)")
        check(Set(level.items.map(\.id)).count == level.items.count, "\(level.id) item ids unique")
        let scenario = ScenarioBuilder.build(level, vehicle: hatch)
        check(scenario.custom && scenario.targets.count == 1, "\(level.id) scenario")
        check(scenario.bounds == Bounds(x: 0, y: 0, w: 34, h: 22), "\(level.id) bounds")
        // Export/import round-trip of a sample keeps it playable.
        let back = try! LevelCodec.decodeImported(LevelCodec.encodeExport(level))
        check(back.id == level.id && back.items.count == level.items.count, "\(level.id) export roundtrip")
    }
    let maybach = Vehicles.byId("maybach")
    let scenario = ScenarioBuilder.build(samples[0], vehicle: maybach)
    let body = CarBody.rect(pose: scenario.startPose, vehicle: maybach)
    check(!scenario.obstacles.contains { Collision.rectsOverlap(body, $0.collisionShape) },
          "long vehicle spawns without overlap")
    check(body.x - body.hw >= scenario.bounds.x, "spawn tail inside map")

    // Sensors see perimeter wall in custom levels only.
    func sensors(custom: Bool) -> [Double?] {
        let level = fakeLevel(items: [], start: StartPose(x: 3.2, y: 11, angle: .pi),
                              bounds: Bounds(x: 0, y: 0, w: 34, h: 22), custom: custom)
        let e = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: hatch), vehicle: hatch)
        return e.sensorFront
    }
    check((sensors(custom: true).compactMap { $0 }.min() ?? 99) < 1.5, "custom sensors see wall")
    check(sensors(custom: false).compactMap { $0 }.isEmpty, "builtin sensors ignore bound")
    // Sensor rays follow vehicle size.
    for id in ["mini", "maybach"] {
        let v = Vehicles.byId(id)
        let level = fakeLevel(items: [], start: StartPose(x: v.length / 2 + 1.0, y: 11, angle: .pi),
                              bounds: Bounds(x: 0, y: 0, w: 34, h: 22), custom: true)
        let e = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: v), vehicle: v)
        let d = e.sensorFront.compactMap { $0 }.min() ?? 99
        check(d < 1.5 && d > 0.5, "\(id) front sensor ~1m from wall (\(d))")
    }
    check(GameEngine.sensorLevel(nil) == 0 && GameEngine.sensorLevel(1.5) == 0, "sensor level 0")
    check(GameEngine.sensorLevel(1.2) == 1 && GameEngine.sensorLevel(0.8) == 2
          && GameEngine.sensorLevel(0.4) == 3 && GameEngine.sensorLevel(0.2) == 4, "sensor levels")
}

// MARK: Local persistence
do {
    let fm = FileManager.default
    let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: directory) }
    let url = directory.appendingPathComponent("custom-levels.json")
    var store = JSONStore(url: url, initial: [Level]())
    try store.load()
    check(store.value.isEmpty, "missing library starts empty")
    let level = LevelCodec.newCustomLevel()
    try store.update { $0.append(level) }
    var other = JSONStore(url: url, initial: [Level]())
    try other.load()
    check(other.value == [level], "atomic level write round trip")
    do {
        try store.update { $0[0].start.x = .nan }
        check(false, "invalid number must fail encoding")
    } catch {
        check(store.value == [level], "encoding failure leaves memory unchanged")
        try other.load()
        check(other.value == [level], "encoding failure leaves file unchanged")
    }
    let corrupt = Data("{broken".utf8)
    try corrupt.write(to: url)
    var broken = JSONStore(url: url, initial: [Level]())
    do {
        try broken.load()
        check(false, "unreadable file must surface an error")
    } catch {
        do {
            try broken.update { $0.append(level) }
            check(false, "must not overwrite an unreadable library")
        } catch {
            let bytes = try Data(contentsOf: url)
            check(bytes == corrupt, "preserve damaged data for recovery")
        }
    }
    try fm.removeItem(at: directory)
    do {
        try store.update { $0.removeAll() }
        check(false, "missing directory must fail write")
    } catch {
        check(store.value == [level], "failed deletion does not change in-memory list")
    }
} catch {
    check(false, "storage tests: \(error)")
}

// MARK: Frame pacing
do {
    for rate in [24, 30, 60, 80, 90, 120] {
        var clock = SimulationClock()
        var steps = 0
        for frame in 0...(rate * 10) {
            steps += clock.advance(to: 12345.0 + Double(frame) / Double(rate))
        }
        check(steps == 600, "ten seconds at \(rate) Hz produce 600 steps")
    }
    var clock = SimulationClock()
    check(clock.advance(to: 10) == 0 && clock.advance(to: 10.01) == 0,
          "first display callback and fractional step")
    check(clock.advance(to: 11) == 6, "cap frame hitch at six steps")
    check(clock.advance(to: 11.01) == 1, "keep fractional time across hitch")
    check(clock.advance(to: 11) == 0 && clock.advance(to: .nan) == 0
          && clock.advance(to: 11.02) == 0, "ignore invalid or reordered frame timestamps")
}

// MARK: Driving geometry and sensor regressions
do {
    let bus = Vehicles.byId("bus12")
    let level = fakeLevel(items: [
        item("wall", 20 + bus.length / 2 + 2.1, 20, 0.2, 3),
        item("wall", 20 - bus.length / 2 - 0.5, 20, 0.2, 3)
    ], start: StartPose(x: 20, y: 20, angle: 0))
    let engine = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: bus), vehicle: bus)
    checkClose(engine.sensorFront[1] ?? -1, 2, "bus detects short wall 2 m ahead")
    checkClose(engine.sensorRear[1] ?? -1, 0.4, "bus rear bumper clearance")
    check(engine.warningLevel == 1, "large vehicle slow warning extends beyond 1.5 m")
    check(GameEngine.sensorLevel(2.5, range: engine.sensorRange) == 0, "bus range exclusive")
    let dt = 1.0 / 60
    var ticks: [GameEvent] = []
    for _ in 0..<10 { ticks += engine.step(input: .none, dt: dt) }
    check(ticks.contains(.sensorTick(level: 1)), "stationary sensors keep ticking")
    for _ in 0..<10 { engine.step(input: DriveInput(brake: 1), dt: dt) }
    check(engine.warningLevel == 3, "reverse selects nearer rear wall")
    for _ in 0..<30 { engine.step(input: .none, dt: dt) }
    check(engine.speed == 0 && engine.warningLevel == 3, "rear warning survives coast to rest")
    ticks = []
    for _ in 0..<60 { ticks += engine.step(input: .none, dt: dt, sensorsEnabled: false) }
    check(ticks.isEmpty && engine.warningLevel == 0 && engine.sensorRear.count == 3,
          "disabled radar silences haptic ticks and retains zone layout")
    engine.step(input: .none, dt: dt)
    check(engine.sensors == engine.computeSensors() && engine.warningLevel == 3,
          "reenabling at rest refreshes readings")
    engine.reset()
    check(engine.warningLevel == 1 && engine.lastCrashContacts.isEmpty,
          "reset restores forward radar and clears contacts")

    let obstacles = [item("car", 24, 19, 4.5, 1.8, angle: 0.6),
                     item("wall", 12, 14, 6, 0.2, angle: 1.2),
                     item("cone", 19, 16, 0.5, 0.5)]
    let scene = ScenarioBuilder.build(fakeLevel(items: obstacles,
        start: StartPose(x: 6, y: 5, angle: 0)), vehicle: hatch)
    let geometry = DrivingGeometry(scenario: scene, vehicle: hatch)
    for i in 0..<180 {
        let pose = Pose(x: 8 + Double(i % 20), y: 12 + Double(i / 20),
                        theta: Double(i) * 0.12)
        let body = CarBody.shape(pose: pose, vehicle: hatch)
        let hits = scene.obstacles.filter { Collision.shapesOverlap(body, $0.collisionShape) }
        check(geometry.collides(at: pose) == !hits.isEmpty, "cached collision at pose \(i)")
        check(geometry.contacts(at: pose).map { $0.obstacleIndex } == hits.map { $0.index },
              "cached contact identities at pose \(i)")
    }
}

// MARK: Success / stages / scoring

do {
    // Start parked in the bay, hold 1s -> success, perfect stars.
    var level = LevelCodec.newCustomLevel()
    level.items = []
    level.start = StartPose(x: level.target.x, y: level.target.y, angle: level.target.headings[0])
    let e = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: hatch), vehicle: hatch)
    var events: [GameEvent] = []
    for _ in 0..<70 { events += e.step(input: .none, dt: 1.0 / 60) }
    check(e.finished, "hold in bay succeeds")
    check(events.contains { if case .success(let stars, _, let crashes) = $0 {
        return stars == 3 && crashes == 0 }; return false }, "success event perfect stars")
    check(e.step(input: DriveInput(throttle: 1), dt: 1.0 / 60).isEmpty, "no steps after finish")

    // Multi-stage: stage 1 target (requireStop false) then stage 2.
    let t1 = Target(x: 10, y: 10, w: 6, h: 4, angle: 0, headings: [0], tol: 25, requireStop: false)
    let t2 = Target(x: 10, y: 10, w: 6, h: 4, angle: 0, headings: [0], tol: 25, requireStop: false)
    let staged = fakeLevel(items: [], start: StartPose(x: 10, y: 10, angle: 0),
                           target: t1, stages: [[t1], [t2]])
    let e2 = GameEngine(scenario: ScenarioBuilder.build(staged, vehicle: hatch), vehicle: hatch)
    let first = e2.step(input: .none, dt: 1.0 / 60)
    check(first.contains(.stageComplete(index: 1)), "stageComplete event")
    check(e2.stageIndex == 1 && !e2.finished, "advanced to stage 2")
    let second = e2.step(input: .none, dt: 1.0 / 60)
    check(second.contains { if case .success = $0 { return true }; return false }, "final stage success")

    // Sensor tick near a wall ahead.
    let wallLevel = fakeLevel(items: [item("wall", 10, 10, 0.5, 10)],
                              start: StartPose(x: 6.5, y: 10, angle: 0))
    let e3 = GameEngine(scenario: ScenarioBuilder.build(wallLevel, vehicle: hatch), vehicle: hatch)
    var ticks: [Int] = []
    for _ in 0..<180 {
        for ev in e3.step(input: DriveInput(throttle: 0.3), dt: 1.0 / 60) {
            if case .sensorTick(let level) = ev { ticks.append(level) }
        }
    }
    check(!ticks.isEmpty, "sensor ticks emitted \(ticks)")

    // lil6 resting against a bay line for 3 s completes; other cars don't.
    let lil6 = Vehicles.byId("lil6")
    check(Silhouettes.has("lil6"), "lil6 silhouette present")
    let bay = Target(x: 20, y: 20, w: 5, h: 2.6, angle: 0, headings: [0], tol: 10)
    let touching = fakeLevel(items: [], start: StartPose(x: 20, y: 22.26, angle: 0),
                             target: bay)
    let eEgg = GameEngine(scenario: ScenarioBuilder.build(touching, vehicle: lil6),
                          vehicle: lil6)
    for _ in 0..<170 { _ = eEgg.step(input: .none, dt: 1.0 / 60) }
    check(!eEgg.finished, "lil6 line touch needs full 3s")
    for _ in 0..<30 { _ = eEgg.step(input: .none, dt: 1.0 / 60) }
    check(eEgg.finished, "lil6 line touch 3s succeeds")
    let eOther = GameEngine(scenario: ScenarioBuilder.build(touching, vehicle: hatch),
                            vehicle: hatch)
    for _ in 0..<240 { _ = eOther.step(input: .none, dt: 1.0 / 60) }
    check(!eOther.finished, "other cars gain nothing from line touch")
    let away = fakeLevel(items: [], start: StartPose(x: 20, y: 24, angle: 0),
                         target: bay)
    let eAway = GameEngine(scenario: ScenarioBuilder.build(away, vehicle: lil6),
                           vehicle: lil6)
    for _ in 0..<240 { _ = eAway.step(input: .none, dt: 1.0 / 60) }
    check(!eAway.finished, "lil6 away from lines does not succeed")
}

do {
    check(Scoring.isPerfect(crashes: 0, reversals: 1, par: 1), "perfect at par")
    check(!Scoring.isPerfect(crashes: 0, reversals: 2, par: 1), "not perfect over par")
    check(!Scoring.isPerfect(crashes: 1, reversals: 0, par: 5), "crash not perfect")
    check(!Scoring.isPerfect(nil, par: 0), "no record not perfect")
    let a = BestRecord(time: 30, crashes: 0, stars: 3, reversals: 2)
    let b = BestRecord(time: 20, crashes: 1, stars: 1, reversals: 0)
    check(Scoring.isBetter(a, than: b), "fewer crashes better")
    check(!Scoring.isBetter(b, than: a), "more crashes worse")
    check(Scoring.isBetter(a, than: nil), "any record beats none")
    let legacy = BestRecord(time: 20, crashes: 0, stars: 2, reversals: nil)
    check(Scoring.isBetter(a, than: legacy), "legacy without reversals loses")
    check(Scoring.stars(crashes: 0, reversals: 0, par: 0) == 3, "3 stars perfect")
    check(Scoring.stars(crashes: 0, reversals: 5, par: 0) == 2, "2 stars clean")
    check(Scoring.stars(crashes: 2, reversals: 0, par: 0) == 1, "1 star completed")
    let data = try! JSONEncoder().encode(a)
    check(try! JSONDecoder().decode(BestRecord.self, from: data) == a, "BestRecord codable")
    let levelData = try! JSONEncoder().encode(builtin[10])
    check(try! JSONDecoder().decode(Level.self, from: levelData) == builtin[10],
          "Level codable roundtrip (stages/scenery)")
}

// MARK: Editor state (add/delete/undo/redo/validation/serialisation)

do {
    var editor = EditorState(level: LevelCodec.newCustomLevel())
    let initialCount = editor.level.items.count
    check(editor.canPlay(vehicle: hatch), "editor: new level playable")
    check(!editor.canUndo && !editor.canRedo, "editor: empty history")

    // Placement snaps to the 0.25 m grid and selects the new item.
    let cone = editor.addItem(type: "cone", at: Vec2(x: 10.13, y: 8.37))
    check(cone != nil && editor.level.items.count == initialCount + 1,
          "editor: add item")
    check(cone?.x == 10.25 && cone?.y == 8.25, "editor: placement grid snap")
    check(editor.selection == .item(cone!.id), "editor: new item selected")
    check(editor.addItem(type: "spaceship", at: Vec2(x: 1, y: 1)) == nil,
          "editor: unknown item rejected")

    // Hit testing: topmost item, then start, then target, then empty.
    check(editor.selection(at: Vec2(x: 10.25, y: 8.25), vehicle: hatch)
            == .item(cone!.id), "editor: hit item")
    check(editor.selection(at: Vec2(x: editor.level.start.x, y: editor.level.start.y),
                           vehicle: hatch) == .start, "editor: hit start")
    check(editor.selection(at: Vec2(x: editor.level.target.x, y: editor.level.target.y),
                           vehicle: hatch) == .target, "editor: hit target")
    check(editor.selection(at: Vec2(x: 1, y: 20), vehicle: hatch) == .none,
          "editor: hit empty")

    // Move + rotate coalesce into one undo step inside a gesture.
    editor.beginGesture()
    editor.moveSelection(to: Vec2(x: 12.1, y: 9.1))
    editor.moveSelection(to: Vec2(x: 13.1, y: 9.6))
    editor.rotateSelection(to: 32 * Geometry.deg2rad)
    editor.endGesture()
    check(editor.selectedItem?.x == 13 && editor.selectedItem?.y == 9.5,
          "editor: drag move snapped")
    checkClose(editor.selectedItem!.angle, 30 * Geometry.deg2rad,
               "editor: rotation snaps to 5 degrees")
    check(editor.undo(), "editor: undo gesture")
    check(editor.selectedItem?.x == 10.25 && editor.selectedItem?.angle == 0,
          "editor: one undo reverts whole gesture")
    check(editor.redo(), "editor: redo gesture")
    check(editor.selectedItem?.x == 13, "editor: redo reapplies")

    // Property edits clamp sizes; duplicate offsets and reselects.
    editor.updateSelectedItem { $0.w = 100; $0.h = 0.01; $0.color = "#ff0000" }
    check(editor.selectedItem?.w == 60 && editor.selectedItem?.h == 0.1,
          "editor: item size clamped")
    let copy = editor.duplicateSelection()
    check(copy != nil && copy!.id != cone!.id
          && copy!.x == 14 && copy!.y == 10.5
          && editor.selection == .item(copy!.id), "editor: duplicate offset")
    check(editor.deleteSelection(), "editor: delete selection")
    check(editor.selection == .none
          && !editor.level.items.contains { $0.id == copy!.id },
          "editor: delete clears selection")
    check(editor.undo()
          && editor.level.items.contains { $0.id == copy!.id },
          "editor: undo restores deleted item")

    // Start/target cannot be deleted; target rotation keeps heading delta.
    editor.selection = .target
    check(!editor.deleteSelection(), "editor: target not deletable")
    let headingBefore = editor.level.target.headings[0]
    let angleBefore = editor.level.target.angle
    editor.rotateSelection(to: angleBefore + 15 * Geometry.deg2rad)
    checkClose(editor.level.target.headings[0] - headingBefore,
               15 * Geometry.deg2rad, "editor: target heading follows rotation")
    checkClose(abs(Geometry.wrapAngle(editor.level.target.parkDeep!
                                      - editor.level.target.headings[0])),
               .pi, "editor: parkDeep stays opposite heading", tol: 1e-6)
    editor.setTargetHeading(degrees: 90)
    checkClose(editor.level.target.headings[0], .pi / 2,
               "editor: heading editable independently")
    editor.updateTarget { $0.w = 99; $0.h = 0 }
    check(editor.level.target.w == 15 && editor.level.target.h == 1,
          "editor: target size clamped")

    // Level properties clamp to the web ranges.
    editor.updateLevelProperties(name: "  ", par: 99, mapWidth: 200,
                                 mapHeight: 1, background: "#AABBCC")
    check(editor.level.par == 20 && editor.level.bounds.w == 80
          && editor.level.bounds.h == 10
          && editor.level.background == "#aabbcc",
          "editor: level properties clamped")
    editor.updateLevelProperties(mapWidth: 68, mapHeight: 44)

    // Validation linkage: dragging a wall onto the start blocks play.
    editor.updateTarget { $0.x = 58; $0.y = 9; $0.w = 5; $0.h = 2.6
                          $0.angle = -90 * Geometry.deg2rad
                          $0.headings = [-90 * Geometry.deg2rad] }
    editor.selection = .none
    let wall = editor.addItem(type: "wall",
                              at: Vec2(x: editor.level.start.x,
                                       y: editor.level.start.y))!
    check(!editor.canPlay(vehicle: hatch)
          && !editor.validation(vehicle: hatch).errors.isEmpty,
          "editor: overlap is a hard validation error")
    _ = editor.deleteItem(id: wall.id)
    check(editor.canPlay(vehicle: hatch), "editor: removing overlap unblocks play")

    // Clear is one undo step and keeps start/target.
    let beforeClear = editor.level.items.count
    editor.clearItems()
    check(editor.level.items.isEmpty, "editor: clear items")
    check(editor.undo() && editor.level.items.count == beforeClear,
          "editor: undo clear")

    // History is capped.
    var capped = EditorState(level: LevelCodec.newCustomLevel())
    for i in 0..<130 {
        capped.updateLevelProperties(par: i % 21)
    }
    check(capped.undoStack.count == EditorState.historyLimit,
          "editor: history capped at 100")
    var undos = 0
    while capped.undo() { undos += 1 }
    check(undos == EditorState.historyLimit, "editor: capped history unwinds")

    // Draft serialisation round-trips level + selection.
    editor.selection = .target
    let restored = try! EditorState.decodeDraft(editor.encodedDraft())
    check(restored.level == editor.level && restored.selection == .target,
          "editor: draft roundtrip")

    // Edited level exports to the web format and imports back intact.
    let exported = try! LevelCodec.encodeExport(editor.level)
    let reimported = try! LevelCodec.decodeImported(exported)
    check(reimported.id == editor.level.id
          && reimported.items.count == editor.level.items.count
          && reimported.bounds.w == editor.level.bounds.w
          && reimported.target.headings == editor.level.target.headings,
          "editor: export/import roundtrip")

    // Copying a built-in (offset bounds, stages, scenery) for editing.
    let lot = builtin.first { $0.id == "parking-lot-easy" }!
    let editable = LevelCodec.cloneForEditing(lot, nameSuffix: " copy")
    check(editable.custom && editable.id != lot.id
          && editable.bounds.x == 0 && editable.bounds.y == 0
          && editable.stages == nil && editable.scenery == nil,
          "editor: builtin clone normalised")
    checkClose(editable.start.x, lot.start.x + 10, "editor: clone shifts start")
    check(Set(editable.items.map(\.id)).count == editable.items.count,
          "editor: clone item ids unique")
    check(editable.items.allSatisfy { ItemDefs.all[$0.type] != nil },
          "editor: clone item types known")
    let sampleCopy = LevelCodec.cloneForEditing(samples[0], nameSuffix: " copy")
    check(sampleCopy.items.count == samples[0].items.count
          && LevelCodec.validate(level: sampleCopy, vehicle: hatch).isEmpty,
          "editor: sample clone stays playable")
    let diagonal = LevelCodec.cloneForEditing(builtin[0], nameSuffix: " copy")
    check(diagonal.items.contains { $0.type == "tree" },
          "editor: scenery trees preserved as items")
}

// MARK: Bay rows (横排 / 竖排车位 batch tools)

do {
    var editor = EditorState(level: LevelCodec.newCustomLevel())
    let base = editor.level.items.count

    // Perpendicular row: 6 bays (5 deep × 2.6 wide) + 6 cars, centred
    // on the snapped tap point, one undo step for the whole group.
    let row = editor.addBayRow(.perpendicular, at: Vec2(x: 34.1, y: 30.1))!
    check(row.count == 12 && editor.level.items.count == base + 12,
          "bay row: 6 bays + 6 cars placed")
    let bays = row.filter { $0.type == "bay" }
    let cars = row.filter { $0.type == "car" }
    check(bays.count == 6 && cars.count == 6, "bay row: composition")
    check(bays.allSatisfy { $0.w == 5 && $0.h == 2.6 }, "bay row: bay size 5x2.6")
    checkClose(bays[0].angle, -90 * Geometry.deg2rad, "bay row: nose-up")
    check(bays.map(\.x) == [27.5, 30.1, 32.7, 35.3, 37.9, 40.5]
          && bays.allSatisfy { $0.y == 30 },
          "bay row: centred on snapped point, 2.6 spacing")
    check(zip(bays, cars).allSatisfy { $0.x == $1.x && $0.y == $1.y
          && $0.angle == $1.angle }, "bay row: car centred in each bay")
    check(Set(cars.map { $0.color ?? "" }).count == 6, "bay row: car colours varied")
    check(editor.selection == .item(cars[0].id), "bay row: first car selected")
    check(editor.undo() && editor.level.items.count == base,
          "bay row: one undo removes whole row")
    check(editor.redo() && editor.level.items.count == base + 12,
          "bay row: redo restores row")

    // Each item stays independently editable: delete a car to leave a
    // free bay, and the empty bay is then hit-testable.
    _ = editor.deleteItem(id: cars[2].id)
    check(editor.level.items.count == base + 11
          && editor.level.items.contains { $0.id == bays[2].id },
          "bay row: car deletable, bay stays")
    check(editor.selection(at: Vec2(x: bays[2].x, y: bays[2].y), vehicle: hatch)
            == .item(bays[2].id), "bay row: empty bay selectable")
    check(editor.selection(at: Vec2(x: cars[0].x, y: cars[0].y), vehicle: hatch)
            == .item(cars[0].id), "bay row: car wins hit test over its bay")

    // Parallel column: 6 bays (6 long × 2.4 wide) stacked vertically.
    var column = EditorState(level: LevelCodec.newCustomLevel())
    let col = column.addBayRow(.parallel, at: Vec2(x: 10, y: 22))!
    let colBays = col.filter { $0.type == "bay" }
    check(colBays.count == 6 && col.filter { $0.type == "car" }.count == 6,
          "bay column: 6 bays + 6 cars")
    check(colBays.allSatisfy { $0.w == 6 && $0.h == 2.4 && $0.x == 10 },
          "bay column: bay size 6x2.4 in one column")
    check(colBays.map(\.y) == [7, 13, 19, 25, 31, 37],
          "bay column: centred, 6 m spacing")

    // Placement clamps the whole group inside the map.
    var edge = EditorState(level: LevelCodec.newCustomLevel())
    let clamped = edge.addBayRow(.perpendicular, at: Vec2(x: 1, y: 1))!
    let clampedBays = clamped.filter { $0.type == "bay" }
    check(clampedBays.map(\.x).min()! - 1.3 >= 0
          && clampedBays.allSatisfy { $0.y - 2.5 >= 0 },
          "bay row: clamped inside map at corner tap")
    let clampedCol = edge.addBayRow(.parallel, at: Vec2(x: 67, y: 43))!
    check(clampedCol.filter { $0.type == "bay" }
            .allSatisfy { $0.x + 1.2 <= 68 && $0.y + 3 <= 44 },
          "bay column: clamped inside map at corner tap")

    // Item limit: a row needs 12 free slots.
    var full = EditorState(level: LevelCodec.newCustomLevel())
    while full.level.items.count < LevelCodec.maxItems - 11 {
        _ = full.addItem(type: "cone", at: Vec2(x: 1, y: 1))
    }
    check(full.addBayRow(.perpendicular, at: Vec2(x: 34, y: 22)) == nil,
          "bay row: rejected when fewer than 12 slots free")

    // Bays never collide or reach sensors: scenario separates them, and
    // validation ignores cars/target/start sitting on painted lines.
    var painted = EditorState(level: LevelCodec.newCustomLevel())
    _ = painted.addBayRow(.perpendicular, at: Vec2(x: 34, y: 30))
    let scenario = ScenarioBuilder.build(painted.level, vehicle: hatch)
    check(scenario.bays.count == 6
          && !scenario.obstacles.contains { $0.type == "bay" }
          && !scenario.curbZones.contains { $0.type == "bay" },
          "bay: scenario keeps paint out of obstacles/curb zones")
    let v = LevelCodec.validateDetailed(level: painted.level, vehicle: hatch)
    check(v.errors.isEmpty
          && !v.warnings.contains { $0.contains("parking bay") },
          "bay: validation clean with cars on painted bays")

    // iOS round-trip: export carries bay items and re-imports intact.
    let exported = try! LevelCodec.encodeExport(painted.level)
    let reimported = try! LevelCodec.decodeImported(exported)
    check(reimported.items.filter { $0.type == "bay" }.count == 6
          && reimported.items.count == painted.level.items.count,
          "bay: export/import roundtrip keeps bays")
}


// MARK: In-game camera layout and temporary mirror placement

do {
    let cases: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
        (375, 667, 0, 20, 0), (393, 852, 0, 59, 34), (430, 932, 0, 59, 34),
        (768, 1024, 0, 24, 20), (667, 375, 0, 0, 0), (852, 393, 59, 0, 21),
        (932, 430, 59, 0, 21), (1024, 768, 0, 24, 20)
    ]
    for (w, h, x, y, bottom) in cases {
        let size = CGSize(width: w, height: h)
        let safe = CGRect(x: x, y: y, width: w - 2 * x, height: h - y - bottom)
        for banner: CGFloat in [66, 96, 158] {
            let layout = WindshieldLayout(screen: size, safe: safe, banner: banner, mirrors: true, fit: true)
            let cameras = [layout.front, layout.rear, layout.solo]
            check(!layout.front.intersects(layout.rear), "dual feed separation")
            check(cameras.allSatisfy { safe.contains($0) && !$0.intersects(layout.viewport) },
                  "cameras leave map clear \(size)")
            for left in [true, false] {
                let place = MirrorPlacement(screen: size, safe: safe, lens: layout.mirrorSize,
                                            left: left, margin: w > h ? 14 : 10, centreY: layout.mirrorY)
                let home = place.centre(nil)
                let glass = CGRect(x: home.x - layout.mirrorSize.width / 2,
                                   y: home.y - layout.mirrorSize.height / 2,
                                   width: layout.mirrorSize.width, height: layout.mirrorSize.height)
                    .insetBy(dx: -5, dy: -5)
                check(safe.contains(glass) && !layout.viewport.intersects(glass) &&
                      !cameras.contains { $0.intersects(glass) }, "mirror clears cameras \(size)")
                for drag in [CGSize(width: -9999, height: -9999), CGSize(width: 9999, height: 9999)] {
                    let moved = place.moved(nil, by: drag)
                    let pt = place.centre(moved)
                    check((0...1).contains(moved.x) && (0...1).contains(moved.y) &&
                          pt == place.centre(nil, drag: drag), "drag clamps and stays put")
                    check(left ? pt.x < w / 2 : pt.x > w / 2, "mirrors stay on own side")
                }
            }
        }
    }
}

// Direction and heading are independent. Do not require a stop.
do {
    for gear in [-1, 1] {
        for correctGear in [false, true] {
            for correctNose in [false, true] {
                let heading = correctNose ? 0.0 : Double.pi
                var bay = Target(x: 20 + 6 * Double(gear), y: 20, w: 6, h: 3,
                                 angle: 0, headings: [heading], tol: 8, requireStop: true)
                bay.entry = (gear == 1) == correctGear ? .forward : .reverse
                let level = fakeLevel(items: [], start: StartPose(x: 20, y: 20, angle: 0),
                                      target: RandomLevelGenerator.openBay(bay))
                let engine = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: hatch), vehicle: hatch)
                let pedal = DriveInput(throttle: gear > 0 ? 1 : 0, brake: gear < 0 ? 1 : 0)
                for _ in 0..<300 {
                    engine.step(input: pedal, dt: ChallengeStroke.dt, sensorsEnabled: false)
                    if engine.isInTarget { break }
                }
                check(engine.isInTarget && engine.finished == (correctGear && correctNose),
                      "directional pass through")
            }
        }
    }
}

// MARK: Seeded lots and raised random challenge tiers
do {
    let car = Vehicles.byId("s60")
    let mall = ChallengeSeed(vehicle: car, tier: .extreme, number: 193825, format: .free)
    check(mall.code == "F1-S60-5-0005X918" && mall.site == .mall, "free lot example")
    check(mall.counterpart.code == "L1-S60-5-0005X91E", "assigned lot example")
    check(ChallengeSeed(code: "L1-S60-5-0005X918") == nil, "mode included in checksum")
    var history: [ChallengeSeed] = []
    for _ in 0..<12 {
        let seed = ChallengeSeed.lot(vehicle: car, tier: .normal, free: true, site: nil,
                                     recent: history, entropy: .max)
        check(!history.prefix(3).contains { $0.site == seed.site }, "site cooldown")
        history.insert(seed, at: 0)
    }
    for vehicle in Vehicles.all {
        for site in ParkingSite.allCases {
            let seed = ChallengeSeed.lot(vehicle: vehicle, tier: .extreme, free: true, site: site,
                                         recent: [], entropy: 193825)
            check(seed.site == site && ChallengeSeed(code: seed.code) == seed, "site \(seed.code)")
            guard let lot = RandomLevelGenerator.generate(seed) else {
                check(false, "unreachable lot \(seed.code)")
                continue
            }
            let goals = lot.level.stages?.first ?? []
            let values = Set(goals.compactMap { $0.label })
            check(goals.count == site.count && values.count == site.count &&
                  values.contains("800") && values.contains("100"), "scored alternatives")
            check(lot.fits(vehicle) && !lot.level.items.isEmpty &&
                  goals.allSatisfy { $0.requireStop == false && $0.headings.count == 1 } &&
                  goals.contains { $0.entry == .forward } && goals.contains { $0.entry == .reverse }, "valid lot")
            if vehicle.id == car.id {
                guard let fixed = RandomLevelGenerator.generate(seed.counterpart) else {
                    check(false, "assigned lot \(seed.code)")
                    continue
                }
                check(fixed.level.stages == [[fixed.level.target]] && fixed.level.target.label == "800",
                      "extreme selects highest value")
                check(fixed.level.start == lot.level.start && fixed.level.scenery == lot.level.scenery &&
                      fixed.level.items.filter { $0.type != "bay" } == lot.level.items &&
                      goals.contains(fixed.level.target), "mode switch preserves layout")
            }
        }
    }
    let pose = Kinematics.centerToRear(x: 0, y: 0, angle: 0, vehicle: car)
    var wall = CollisionShape(x: 0, y: -car.width / 2 - 0.34, hw: 4, hh: 0.05, angle: 0)
    let tight = ParkingScore.opening(pose: pose, vehicle: car, obstacles: [wall])
    wall.y *= -1
    let clear = ParkingScore.opening(pose: pose, vehicle: car, obstacles: [wall])
    check(tight > 0 && tight < 45 && clear >= 65, "driver side sweep")
    check(ParkingScore(base: 200, doorCM: 45, crashes: 1, reversals: 4, par: 2).points == 100,
          "door bonus and penalties")
    check(ParkingScore(base: 100, doorCM: 44, crashes: 2, reversals: 1, par: 2).points == 0,
          "nonnegative score")
    var target = RandomLevelGenerator.openBay(Target(x: 10, y: 10, w: 6, h: 3, angle: 0,
                                                     headings: [0], tol: 10))
    target.label = "800"
    var first = target
    first.x = 25
    first.label = "100"
    var level = fakeLevel(items: [], start: StartPose(x: 10, y: 10, angle: 0),
                          target: first, stages: [[first, target]])
    level.group = "parkingLot"
    let engine = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: car), vehicle: car)
    engine.step(input: .none, dt: ChallengeStroke.dt, sensorsEnabled: false)
    check(engine.completedTargetIndex == 1 && ParkingScore.result(for: engine)?.points == 900,
          "score the occupied bay even when it is not first")
    engine.reset()
    check(engine.completedTargetIndex == nil && ParkingScore.result(for: engine) == nil, "clear result")
    var best = BestRecord(time: 40, crashes: 1, stars: 1, reversals: 2)
    best.parkingPoints = 700
    var lower = BestRecord(time: 10, crashes: 0, stars: 3, reversals: 1)
    lower.parkingPoints = 600
    check(Scoring.isBetter(best, than: lower) && !Scoring.isBetter(lower, than: best), "points first")
}

do {
    let car = Vehicles.byId("s60")
    let extreme = ChallengeSeed(vehicle: car, tier: .extreme, number: 319755, format: .advanced)
    check(extreme.code == "P3-S60-5-0009R8BC" && RandomLevelGenerator.generate(extreme) != nil,
          "four-stop example")
    for tier in ChallengeTier.allCases {
        let fresh = ChallengeSeed.fresh(vehicle: car, tier: tier, recent: [])
        check(fresh.format == .advanced && fresh.clearance < tier.clearance &&
              fresh.routeTier == min(5, tier.rawValue + 1), "raised tier \(tier)")
        for scene in ChallengeScene.allCases {
            let n = UInt32(tier.rawValue * 62964 + scene.rawValue)
            let seed = ChallengeSeed(vehicle: car, tier: tier, number: n, format: .advanced)
            guard let generated = RandomLevelGenerator.generate(seed) else {
                check(false, "advanced generation \(seed.code)")
                continue
            }
            if seed.code == "P3-S60-2-0003TZBC" {
                let route = ChallengeRoute(seed: seed, attempt: generated.attempt)
                check(route.replay(generated.level), "S60 parallel replay")
                check(!ChallengeSearch.trivial(generated.level, vehicle: car, budget: route.distance * 0.68),
                      "S60 parallel still rejects shortcuts")
            }
            let goals = generated.level.stages?.flatMap { $0 } ?? []
            check(ChallengeSeed(code: seed.code) == seed && goals.count >= max(1, tier.rawValue - 1),
                  "P3 sequence \(seed.code)")
            check(goals.allSatisfy { $0.entry != .either && $0.requireStop == false },
                  "P3 pass through")
        }
    }
}

// MARK: Random challenge generator
do {
    for (n, tier, expected) in [(193825, ChallengeTier.hard, "P2-S60-3-0005X91H"),
                                (256799, .expert, "P2-S60-4-0007TRZE"),
                                (319755, .extreme, "P2-S60-5-0009R8BB")] {
        let seed = ChallengeSeed(vehicle: Vehicles.byId("s60"), tier: tier, number: UInt32(n))
        check(seed.code == expected && ChallengeSeed(code: expected) == seed, "published P2 example")
    }
    check(ChallengeSeed(code: "P2-S60-3-P005X91H") == nil, "0 and P must have distinct checks")
    // Drive straight through at speed. Both gears, both headings, a
    // slight angle and lil6 should all use the very first fully-inside step.
    for v in [hatch, Vehicles.byId("lil6"), Vehicles.byId("bus12")] {
        for heading in [0.0, Double.pi, 0.04] {
            for gear in [-1, 1] {
                let start = StartPose(x: 20, y: 20, angle: heading)
                let dx = (cos(heading) > 0 ? 1.0 : -1.0) * Double(gear)
                let raw = Target(x: 20 + 6 * dx, y: 20, w: v.length + 1, h: v.width + 2,
                                 angle: 0, headings: [0], tol: 1, requireStop: true)
                let target = RandomLevelGenerator.openBay(raw)
                var next = target
                next.x += dx * 5
                let level = fakeLevel(items: [], start: start, target: target,
                                      stages: [[target], [next]])
                let engine = GameEngine(scenario: ScenarioBuilder.build(level, vehicle: v), vehicle: v)
                let pedal = DriveInput(throttle: gear > 0 ? 1 : 0, brake: gear < 0 ? 1 : 0)
                var transitioned = false, premature = false
                for _ in 0..<900 {
                    let stage = engine.stageIndex
                    engine.step(input: pedal, dt: ChallengeStroke.dt, sensorsEnabled: false)
                    let goal = stage == 0 ? target : next
                    let box = CarBody.rect(pose: engine.pose, vehicle: v)
                    let inside = Collision.corners(box).allSatisfy {
                        Collision.pointInRect($0.x, $0.y, TargetSpec(goal).rect)
                    }
                    let advanced = engine.stageIndex != stage || engine.finished
                    if inside != advanced { premature = true }
                    if engine.stageIndex != stage { transitioned = abs(engine.speed) > 0.1 }
                    if engine.finished { break }
                }
                check(transitioned && !premature && engine.finished, "drive through both bays \(v.id) \(heading) \(gear)")
                engine.reset()
                check(engine.stageIndex == 0 && !engine.finished, "reset pass-through stages")
            }
        }
    }

    var state = ChallengeHistory()
    for n in 0..<3 {
        let s = ChallengeSeed(vehicle: hatch, tier: .hard, number: UInt32(n))
        state.begin(s, fresh: true)
        state.finish(s, clean: true)
        state.begin(s, fresh: false)
        state.finish(s, clean: true)
    }
    check(state.tier == .expert && state.streak == 3 && state.best == 3, "streak and replay")
    let code = ChallengeSeed(vehicle: hatch, tier: .casual, number: 0)
    state.begin(code, fresh: true)
    state.abandon()
    state.finish(code, clean: true)
    check(state.streak == 0 && state.best == 3, "abandon a run")
    state.favourite(code.code)
    let saved = try! JSONEncoder().encode(state)
    let restored = try! JSONDecoder().decode(ChallengeHistory.self, from: saved)
    check(restored.favourites == [code.code] && restored.recent.count == 4, "persist library")
    var t = Target(x: 18, y: 10, w: 6, h: 3, angle: 0, headings: [0], tol: 8)
    t.entry = .forward
    var lot = fakeLevel(items: [], start: StartPose(x: 10, y: 10, angle: 0), target: t)
    check(ChallengeSearch.trivial(lot, vehicle: hatch, budget: 10), "detect straight shortcut")
    lot.items = [item("wall", 14, 10, 1, 19)]
    check(!ChallengeSearch.trivial(lot, vehicle: hatch, budget: 10), "do not tunnel through wall")
}



do {
    var history: [ChallengeSeed] = []
    for _ in 0..<80 {
        let seed = ChallengeSeed.fresh(vehicle: hatch, tier: .hard, recent: history, entropy: .max)
        check(!history.prefix(4).contains { $0.scene == seed.scene }, "scene cooldown")
        check(!history.prefix(20).contains { $0.signature == seed.signature }, "pattern cooldown")
        history.insert(seed, at: 0)
    }
    for text in ["", "P3-XYZ-5-123", "P2-S60-9-12345678", "P2-S60-1-ZZZZZZZZ"] {
        check(ChallengeSeed(code: text) == nil, "reject invalid seed")
    }
    for tier in ChallengeTier.allCases {
        var count = 0, retries = 0, total = 0
        for (index, vehicle) in Vehicles.all.enumerated() {
            for scene in ChallengeScene.allCases {
                let n = UInt32((index * 137 + tier.rawValue * 5247) * 12 + scene.rawValue)
                let seed = ChallengeSeed(vehicle: vehicle, tier: tier, number: n)
                check(ChallengeSeed(code: seed.code.lowercased()) == seed, "roundtrip \(seed.code)")
                let wrong = String(seed.code.dropLast()) + (seed.code.last == "X" ? "Y" : "X")
                check(ChallengeSeed(code: wrong) == nil, "reject typo")
                guard let result = RandomLevelGenerator.generate(seed) else {
                    check(false, "generation \(seed.code) \(scene)")
                    continue
                }
                let level = result.level
                let goals = level.stages?.flatMap { $0 } ?? []
                let route = ChallengeRoute(seed: seed, attempt: result.attempt)
                check(goals.count == route.stops.count && goals.first == level.target, "stops")
                check(goals.allSatisfy { $0.entry != .either && $0.requireStop == false && $0.headings.count == 1 }, "open bays")
                check(goals.count >= max(1, tier.rawValue - 2), "tier stages")
                check(result.score >= tier.minimumScore && result.fits(vehicle), "quality")
                check(route.replay(level), "drive \(seed.code)")
                let boxes = level.items.map {
                    CollisionShape(x: $0.x, y: $0.y, hw: $0.w/2, hh: $0.h/2, angle: $0.angle)
                }
                check(boxes.indices.allSatisfy { i in
                    !boxes.prefix(i).contains { Collision.rectsOverlap(boxes[i], $0) }
                }, "obstacle separation")
                if index == 0 || vehicle.id == "lil6" {
                    check(RandomLevelGenerator.generate(seed)?.level == level, "deterministic map")
                }
                count += 1
                total += result.score
                retries += result.attempt
            }
        }
        print("CHALLENGE \(tier) generated=\(count) retries=\(retries) mean=\(total / max(count, 1))")
    }
}

// MARK: Regression — screenshot pocket (west bay row + opposite
// column + partition trapping the swing area). The old exit-trajectory
// proof accepted the tight variant; the forward proof must reject it
// and accept the loosened-aisle variant for the same vehicle.
do {
    func screenshotPocket(aisle: Double) -> Level {
        var items: [LevelItem] = []
        var n = 0
        func add(_ type: String, _ x: Double, _ y: Double,
                 _ w: Double, _ h: Double, _ angle: Double) {
            n += 1
            items.append(LevelItem(id: "reg-\(n)", type: type, x: x, y: y,
                                   w: w, h: h, angle: angle))
        }
        for y in [5.2, 7.6, 10.0, 12.4, 14.8] {
            add("bay", 3.2, y, 5.6, 2.4, .pi)
            if y != 10.0 { add("car", 3.4, y, 5.2, 2.03, .pi) }
        }
        add("post", 6.15, 11.55, 0.35, 0.35, 0)
        let oppX = 6.0 + aisle + 0.95
        for y in [4.5, 10.5, 16.5] {
            add("car", oppX, y, 4.8, 1.9, .pi / 2)
        }
        let partX = oppX + 3.2
        add("wall", partX, 7, 0.5, 14, 0)
        add("wall", partX, 24, 0.5, 12, 0)
        return Level(id: "regression-pocket", name: "regression",
                     description: "", par: 2,
                     bounds: Bounds(x: 0, y: 0, w: 44, h: 30),
                     start: StartPose(x: 36, y: 24, angle: .pi),
                     target: Target(x: 3.2, y: 10, w: 5.6, h: 2.4,
                                    angle: .pi, headings: [0, .pi],
                                    tol: 10, requireStop: true,
                                    parkDeep: .pi),
                     items: items, custom: true)
    }
    let gls = Vehicles.byId("gls")
    check(!PocketCheck.entryFeasible(level: screenshotPocket(aisle: 4.2),
                                     vehicle: gls),
          "regression: trapped screenshot pocket rejected for GLS")
    check(PocketCheck.entryFeasible(level: screenshotPocket(aisle: 6.8),
                                    vehicle: gls),
          "regression: loosened screenshot pocket feasible for GLS")
}

// MARK: 科目二 exam (Exam.swift)

do {
    let course = ExamCourse.generate(vehicle: hatch,
                                     labels: ["倒车入库", "侧方停车", "曲线行驶", "直角转弯"])
    // Standard relative dimensions.
    checkClose(course.bayRect.width, hatch.width + 0.6, "exam: bay width = car width + 0.6", tol: 1e-9)
    checkClose(course.bayRect.height, hatch.length + 0.7, "exam: bay depth = car length + 0.7", tol: 1e-9)
    checkClose(course.laneRect.height, 1.5 * hatch.length, "exam: lane = 1.5 x car length", tol: 1e-9)
    checkClose(course.parallelRect.height, 1.5 * hatch.length + 1, "exam: parallel length", tol: 1e-9)
    checkClose(course.parallelRect.width, hatch.width + 0.8, "exam: parallel width", tol: 1e-9)
    check(course.level.start.x == course.controlLeftX, "exam: start at control line")
    // S-curve standard geometry: outer R 7.5, road 3.5, 135° arcs.
    checkClose(ExamCourse.curveOuterRadius, 7.5, "exam: curve outer radius 7.5", tol: 1e-9)
    checkClose(ExamCourse.curveRoadWidth, 3.5, "exam: curve road width 3.5", tol: 1e-9)
    checkClose(ExamCourse.curveArcAngle, 3 * Double.pi / 4, "exam: curve arc 135 deg", tol: 1e-9)
    checkClose(course.curveExit.x - course.curveEntry.x,
               2 * ExamCourse.curveCentreRadius * (1 - cos(ExamCourse.curveArcAngle)),
               "exam: curve exit east offset from two arcs", tol: 1e-6)
    checkClose(course.curveExit.y - course.curveEntry.y,
               2 * ExamCourse.curveCentreRadius * sin(ExamCourse.curveArcAngle),
               "exam: curve exit south offset from two arcs", tol: 1e-6)
    checkClose(course.curvePath.first!.heading, .pi / 2, "exam: curve entry heading south", tol: 1e-9)
    checkClose(course.curvePath[course.curvePath.count / 2].heading, -.pi / 4,
               "exam: curve junction heading NE (135 deg turn)", tol: 1e-9)
    checkClose(course.curvePath.last!.heading, .pi / 2, "exam: curve exit heading south", tol: 1e-9)
    checkClose(course.rightAngleRoadWidth, hatch.wheelbase + 1,
               "exam: right-angle road = wheelbase + 1", tol: 1e-9)

    func pose(_ cx: Double, _ cy: Double, _ theta: Double) -> Pose {
        Kinematics.centerToRear(x: cx, y: cy, angle: theta, vehicle: hatch)
    }
    func feed(_ judge: ExamJudge, _ p: Pose, speed: Double, seconds: Double) -> [ExamEvent] {
        var all: [ExamEvent] = []
        var t = 0.0
        while t < seconds {
            all += judge.update(pose: p, speed: speed, dt: 1.0 / 60.0)
            t += 1.0 / 60.0
        }
        return all
    }
    let bayC = course.bayRect.centre
    let parC = course.parallelRect.centre

    // Happy path through all four items, no deductions, 100 pass.
    do {
        let j = ExamJudge(course: course)
        // 右倒库: parked nose-up fully in the bay.
        _ = feed(j, pose(course.controlLeftX, course.laneRect.centre.y, 0), speed: 1, seconds: 0.5)
        var ev = feed(j, pose(bayC.x, bayC.y, -.pi / 2), speed: 0, seconds: 1)
        check(ev.contains(.phaseComplete(index: 1)), "exam: right reverse-in completes")
        check(j.score == 100, "exam: required stop not deducted")
        // 出库到右控制线停.
        _ = feed(j, pose(bayC.x, course.laneRect.centre.y, 0), speed: 1, seconds: 0.5)
        ev = feed(j, pose(course.controlRightX, course.laneRect.centre.y, 0), speed: 0, seconds: 1)
        check(ev.contains(.phaseComplete(index: 2)), "exam: exit to control line completes")
        // 左倒库.
        ev = feed(j, pose(bayC.x, bayC.y, -.pi / 2), speed: 0, seconds: 1)
        check(ev.contains(.phaseComplete(index: 3)), "exam: left reverse-in completes")
        // 前进出库.
        ev = feed(j, pose(bayC.x, course.laneRect.centre.y, -.pi / 2), speed: 1, seconds: 0.2)
        check(ev.contains(.phaseComplete(index: 4)), "exam: exit bay completes item 1")
        // 侧方入库 + 出库.
        ev = feed(j, pose(parC.x, parC.y, .pi / 2), speed: 0, seconds: 1)
        check(ev.contains(.phaseComplete(index: 5)), "exam: parallel in completes")
        ev = feed(j, pose(parC.x - 4, parC.y + 4, .pi / 2), speed: 1, seconds: 0.2)
        check(ev.contains(.phaseComplete(index: 6)), "exam: parallel out completes item 2")
        // 曲线行驶: follow the centreline (sampled poses, moving).
        var curveEvents: [ExamEvent] = []
        for pt in course.curvePath {
            curveEvents += j.update(pose: pose(pt.point.x, pt.point.y, pt.heading),
                                    speed: 1, dt: 1.0 / 60.0)
        }
        check(curveEvents.contains(.phaseComplete(index: 7)), "exam: S-curve completes")
        check(j.failReason == nil, "exam: centreline does not press curve edges")
        // 直角转弯: south from the S exit, then east past the finish.
        let legCy = (course.rightAngleEdges[1].a.y
                     + course.rightAngleEdges[3].a.y) / 2
        ev = feed(j, pose(course.finishX + 1, legCy, 0), speed: 1, seconds: 0.2)
        check(ev.contains(.finished(score: 100, passed: true)), "exam: clean run scores 100 pass")
        check(j.finished && j.passed && j.deductions.isEmpty, "exam: clean run state")
    }

    // Stopping mid-item is not deducted.
    do {
        let j = ExamJudge(course: course)
        _ = feed(j, pose(10, course.laneRect.centre.y, 0), speed: 1, seconds: 0.5)
        let ev = feed(j, pose(12, course.laneRect.centre.y, 0), speed: 0, seconds: 2)
        check(!ev.contains(where: { if case .deduction = $0 { return true }; return false }),
              "exam: mid-item stop not deducted")
        _ = feed(j, pose(13, course.laneRect.centre.y, 0), speed: 1, seconds: 0.5)
        _ = feed(j, pose(14, course.laneRect.centre.y, 0), speed: 0, seconds: 2)
        check(j.score == 100 && j.deductions.isEmpty,
              "exam: repeated stops still 100")
    }

    // Reverse bay: stopped half-in = 倒库不入 fail; crossing side line = 出线 fail.
    do {
        let j = ExamJudge(course: course)
        _ = feed(j, pose(10, course.laneRect.centre.y, 0), speed: 1, seconds: 0.5)
        // Centre in bay, tail still out in the lane, no line contact.
        let ev = feed(j, pose(bayC.x, course.bayRect.minY + 0.4, -.pi / 2),
                      speed: 0, seconds: 1)
        check(ev.contains(.failed(reason: .reverseBayNotIn, score: 100)),
              "exam: stopped not fully in bay fails")
    }
    do {
        let j = ExamJudge(course: course)
        _ = feed(j, pose(10, course.laneRect.centre.y, 0), speed: 1, seconds: 0.5)
        // Shifted sideways so the body crosses the bay side line.
        let ev = feed(j, pose(bayC.x + course.bayRect.width / 2, bayC.y, -.pi / 2),
                      speed: 0.5, seconds: 0.2)
        check(ev.contains(.failed(reason: .reverseBayOutOfLines, score: 100)),
              "exam: body crossing bay side line fails")
    }

    // Parallel line press −10, re-arms after clearing.
    do {
        let j = ExamJudge(course: course)
        // Fast-forward to parallelIn via parked poses.
        _ = feed(j, pose(bayC.x, bayC.y, -.pi / 2), speed: 0, seconds: 1)
        _ = feed(j, pose(course.controlRightX, course.laneRect.centre.y, 0), speed: 0, seconds: 1)
        _ = feed(j, pose(bayC.x, bayC.y, -.pi / 2), speed: 0, seconds: 1)
        _ = feed(j, pose(bayC.x, course.laneRect.centre.y, -.pi / 2), speed: 1, seconds: 0.2)
        check(j.phase == .parallelIn, "exam: reached parallel item")
        // Body straddling the outer (east) bay line.
        var ev = feed(j, pose(course.parallelRect.maxX, parC.y, .pi / 2),
                      speed: 0.5, seconds: 0.5)
        check(ev.contains(.deduction(ExamDeduction(kind: .parallelLine,
                                                   item: .parallel, points: 10))),
              "exam: parallel line press -10")
        check(j.score == 90, "exam: parallel line score")
        _ = feed(j, pose(parC.x - 4, parC.y, .pi / 2), speed: 1, seconds: 0.2)
        ev = feed(j, pose(course.parallelRect.maxX, parC.y, .pi / 2),
                  speed: 0.5, seconds: 0.2)
        check(j.score == 80, "exam: parallel line press again -10")
    }

    // Curve edge press = fail; wrong route = fail; timeouts = fail.
    do {
        let j = ExamJudge(course: course)
        _ = feed(j, pose(bayC.x, bayC.y, -.pi / 2), speed: 0, seconds: 1)
        _ = feed(j, pose(course.controlRightX, course.laneRect.centre.y, 0), speed: 0, seconds: 1)
        _ = feed(j, pose(bayC.x, bayC.y, -.pi / 2), speed: 0, seconds: 1)
        _ = feed(j, pose(bayC.x, course.laneRect.centre.y, -.pi / 2), speed: 1, seconds: 0.2)
        _ = feed(j, pose(parC.x, parC.y, .pi / 2), speed: 0, seconds: 1)
        _ = feed(j, pose(parC.x - 4, parC.y + 4, .pi / 2), speed: 1, seconds: 0.2)
        check(j.phase == .curve, "exam: reached curve item")
        // Drive onto the left edge line at the entry.
        let ev = feed(j, pose(course.curveEntry.x + 1.75,
                              course.curveEntry.y + 1, .pi / 2),
                      speed: 1, seconds: 0.2)
        check(ev.contains(.failed(reason: .curveLine, score: 100)),
              "exam: curve edge press fails")
    }
    do {
        let j = ExamJudge(course: course)
        let ev = feed(j, pose(parC.x, parC.y, .pi / 2), speed: 1, seconds: 0.2)
        check(ev.contains(.failed(reason: .wrongRoute, score: 100)),
              "exam: entering parallel zone during item 1 fails route")
    }
    do {
        let j = ExamJudge(course: course)
        var ev: [ExamEvent] = []
        // Keep moving in the lane past the 210 s limit (large dt steps).
        for _ in 0..<30 {
            ev += j.update(pose: pose(12, course.laneRect.centre.y, 0),
                           speed: 1, dt: 10)
        }
        check(ev.contains(.failed(reason: .reverseBayTimeout, score: 100)),
              "exam: reverse bay timeout fails")
        check(j.timeRemaining == 0, "exam: timer clamps at zero")
    }

    // Score below 80 at the finish = completed but not passed.
    do {
        let j = ExamJudge(course: course)
        _ = feed(j, pose(bayC.x, bayC.y, -.pi / 2), speed: 0, seconds: 1)
        _ = feed(j, pose(course.controlRightX, course.laneRect.centre.y, 0), speed: 0, seconds: 1)
        _ = feed(j, pose(bayC.x, bayC.y, -.pi / 2), speed: 0, seconds: 1)
        _ = feed(j, pose(bayC.x, course.laneRect.centre.y, -.pi / 2), speed: 1, seconds: 0.2)
        // Three parallel line presses: 100 - 30 = 70.
        for _ in 0..<3 {
            _ = feed(j, pose(course.parallelRect.maxX, parC.y, .pi / 2),
                     speed: 0.5, seconds: 0.3)
            _ = feed(j, pose(parC.x - 4, parC.y, .pi / 2), speed: 1, seconds: 0.2)
        }
        check(j.score == 70, "exam: three parallel line presses = 70")
        _ = feed(j, pose(parC.x, parC.y, .pi / 2), speed: 0, seconds: 1)
        _ = feed(j, pose(parC.x - 4, parC.y + 4, .pi / 2), speed: 1, seconds: 0.2)
        for pt in course.curvePath {
            _ = j.update(pose: pose(pt.point.x, pt.point.y, pt.heading),
                         speed: 1, dt: 1.0 / 60.0)
        }
        let legCy = (course.rightAngleEdges[1].a.y
                     + course.rightAngleEdges[3].a.y) / 2
        let ev = feed(j, pose(course.finishX + 1, legCy, 0), speed: 1, seconds: 0.2)
        check(ev.contains(.finished(score: 70, passed: false)),
              "exam: 70 at finish is not a pass")
    }
}

// MARK: Large vehicles (phase 1)

do {
    let bus = Vehicles.byId("bus12"), truck = Vehicles.byId("truck96")
    let miniBus = Vehicles.byId("minibus68")
    check(bus.length == 12.0 && bus.width == 2.55 && bus.wheelbase == 6.05,
          "bus12 dimensions")
    checkClose(bus.frontOverhang, 2.61, "bus12 front overhang", tol: 0.01)
    check(bus.rearOverhang == 3.34 && bus.maxSteerDeg == 38, "bus12 overhang/steer")
    check(truck.length == 9.6 && truck.wheelbase == 5.3 && truck.maxSteerDeg == 36,
          "truck96 dimensions")
    check(miniBus.length == 6.8 && miniBus.width == 2.2, "minibus68 dimensions")
    // Five-vehicle ladder, garage order by length.
    let ladder = Vehicles.all(in: .large)
    check(ladder.map(\.id) == ["minibus68", "truck76", "truck96", "bus105", "bus12"],
          "large ladder order")
    check(ladder.map(\.length) == ladder.map(\.length).sorted(), "large sorted by length")
    let truck76 = Vehicles.byId("truck76"), bus105 = Vehicles.byId("bus105")
    check(truck76.length == 7.6 && truck76.width == 2.45 && truck76.wheelbase == 4.2
          && truck76.maxSteerDeg == 37, "truck76 dimensions")
    check(bus105.length == 10.5 && bus105.width == 2.55 && bus105.wheelbase == 5.3
          && bus105.maxSteerDeg == 38, "bus105 dimensions")
    check(truck76.spriteBodyFrac == truck.spriteBodyFrac
          && bus105.spriteBodyFrac == bus.spriteBodyFrac, "shared sprite frac")
    check(ladder.allSatisfy { Silhouettes.has($0.id) }, "large silhouettes present")
    check(Silhouettes.points(vehicleId: "truck76", length: 7.6, width: 2.45).count
          == Silhouettes.points(vehicleId: "truck96", length: 9.6, width: 2.55).count,
          "truck76 reuses truck contour")
    check(Vehicles.nearestId(length: 7.6, width: 2.45) == "truck76", "nearest truck76")
    check(Vehicles.nearestId(length: 10.5, width: 2.55) == "bus105", "nearest bus105")
    check([bus, truck, miniBus].allSatisfy { $0.vehicleClass == .large },
          "large class tags")
    check(Vehicles.all(in: .car).allSatisfy { $0.vehicleClass == .car },
          "car class tags")
    // Class isolation in selection fallback.
    check(Vehicles.selected(id: "bus12", in: .car).id == Vehicles.defaultId,
          "large id never selected as car")
    check(Vehicles.selected(id: "hatchback", in: .large).id == "bus12",
          "car id never selected as large")
    check(Vehicles.selected(id: "truck96", in: .large).id == "truck96",
          "large selection kept")
    // Parked-vehicle sprite matching by family.
    check(Vehicles.nearestId(length: 12, width: 2.55) == "bus12", "nearest bus")
    check(Vehicles.nearestId(length: 9.6, width: 2.55) == "truck96", "nearest truck")
    check(Vehicles.nearestId(length: 4.4, width: 1.83) == "hatchback",
          "nearest car unchanged")
    // Dynamics profile.
    let dyn = Dynamics.profile(for: bus)
    check(dyn.maxFwd < Dynamics.maxFwd && dyn.accel < Dynamics.accel
          && dyn.steerRate < Dynamics.steerRate, "large dynamics slower")
    check(Dynamics.profile(for: hatch).maxFwd == Dynamics.maxFwd,
          "car dynamics unchanged")
    // Bay tolerance scales with length.
    checkClose(bayTailTolerance(vehicleLength: 4.38), 0.6, "car bay tolerance")
    checkClose(bayTailTolerance(vehicleLength: 12), 0.96, "bus bay tolerance")
}

do { // large levels: catalogue, validation, parked-pose clearance
    let large = loadLevels("large.json")
    let bus = Vehicles.byId("bus12")
    check(large.count == 10, "10 large levels")
    check(Set(large.map(\.id)).count == 10, "large ids unique")
    check(large.allSatisfy { $0.mapType == .large }, "large mapType tags")
    check(builtin.allSatisfy { $0.mapType == .car }, "builtin mapType car")
    for level in large {
        let v = LevelCodec.validateDetailed(level: level, vehicle: bus)
        check(v.errors.isEmpty, "\(level.id) validates for bus \(v.errors)")
        // Wrong family must be rejected, not silently playable.
        let wrong = LevelCodec.validateDetailed(level: level, vehicle: hatch)
        check(!wrong.errors.isEmpty, "\(level.id) rejects car vehicle")
        let scenario = ScenarioBuilder.build(level, vehicle: bus)
        let startBody = CarBody.rect(pose: scenario.startPose, vehicle: bus)
        for o in scenario.obstacles where o.type != "bound" {
            check(!Collision.shapesOverlap(
                    CollisionShape(x: startBody.x, y: startBody.y,
                                   hw: startBody.hw, hh: startBody.hh,
                                   angle: startBody.angle, kind: .car),
                    o.collisionShape),
                  "\(level.id) start clear of \(o.type)")
        }
        // Parked at target centre, heading as required: inside rule
        // holds and no solid obstacle touches the bus.
        let t = level.target
        let pose = Kinematics.centerToRear(x: t.x, y: t.y,
                                           angle: t.headings[0], vehicle: bus)
        let parked = CarBody.rect(pose: pose, vehicle: bus)
        check(targetInside(body: parked, theta: t.headings[0],
                           spec: TargetSpec(t), vehicleLength: bus.length),
              "\(level.id) bus satisfies target at centre")
        for o in scenario.obstacles where o.type != "bound" {
            check(!Collision.rectsOverlap(parked, o.collisionShape),
                  "\(level.id) parked bus clear of \(o.type)")
        }
        check(level.bounds.w >= 84 && level.bounds.h >= 44,
              "\(level.id) yard scale")
        // Pocket difficulty + provably parkable for the 12 m bus.
        check(PocketCheck.entryFeasible(level: level, vehicle: bus),
              "\(level.id) entry feasible for bus12")
        let m = PocketCheck.metrics(level: level, vehicle: bus)
        if level.id == "large-bus-stop" {
            check(m.endClearance <= 3.0,
                  "\(level.id) parallel end clearance tight (\(m.endClearance))")
        } else if level.id == "large-warehouse-door" {
            check(m.sideClearance <= 1.8 && m.mouthWidth <= 6.2,
                  "\(level.id) shelf pocket tight (\(m.sideClearance))")
        } else {
            check(m.sideClearance <= 1.0 && m.mouthWidth <= 6.0
                  && m.oppositeDistance <= 20,
                  "\(level.id) pocket tight side \(m.sideClearance) mouth \(m.mouthWidth) opp \(m.oppositeDistance)")
        }
    }
}

do { // editor + codec by map type
    let bus = Vehicles.byId("bus12")
    var level = LevelCodec.newCustomLevel(mapType: .large)
    check(level.mapType == .large && level.bounds.w == 100 && level.bounds.h == 64,
          "large default map")
    check(LevelCodec.validateDetailed(level: level, vehicle: bus).errors.isEmpty,
          "large default validates")
    check(LevelCodec.newCustomLevel().mapType == .car, "car default unchanged")
    // Export/import round-trip keeps the family.
    let data = try! LevelCodec.encodeExport(level)
    let back = try! LevelCodec.decodeImported(data)
    check(back.mapType == .large && back.bounds.w == 100, "large export round-trip")
    // Old car file (no mapType) still imports as car.
    let carData = try! LevelCodec.encodeExport(LevelCodec.newCustomLevel())
    check(try! LevelCodec.decodeImported(carData).mapType == .car,
          "car export round-trip")
    // Bay row tool at bus scale.
    var editor = EditorState(level: level)
    let placed = editor.addBayRow(.perpendicular, at: Vec2(x: 50, y: 32))
    check(placed?.count == 8, "large bay row 4 bays + 4 buses")
    check(placed?.first?.w == 13 && placed?.first?.h == 3.5, "large bay size")
    check(placed?.last?.w == 12.0, "large parked bus size")
    var carEditor = EditorState(level: LevelCodec.newCustomLevel())
    check(carEditor.addBayRow(.perpendicular, at: Vec2(x: 34, y: 22))?.count == 12,
          "car bay row unchanged")
    // Prop defaults by family.
    check(LevelCodec.makeItem(type: "car", x: 0, y: 0, mapType: .large)?.w == 12.0,
          "large parked vehicle default")
    check(LevelCodec.makeItem(type: "container", x: 0, y: 0)?.w == 12.2,
          "container default")
    // Clone keeps family; map resize clamps to family limits.
    let clone = LevelCodec.cloneForEditing(level)
    check(clone.mapType == .large, "clone keeps large type")
    editor.updateLevelProperties(mapWidth: 200, mapHeight: 200)
    check(editor.level.bounds.w == 140 && editor.level.bounds.h == 100,
          "large map clamp")
    level = editor.level
    check(level.mapType == .large, "editor keeps mapType")
}


print("passed: \(passed), failed: \(failed)")
if failed > 0 { exit(1) }
