import Foundation

// MARK: - 科目二 (Chinese driving-test Subject 2, C2 four items)
//
// One exam course, four items in order: 倒车入库 (reverse bay parking) →
// 侧方停车 (parallel parking) → 曲线行驶 (S-curve) → 直角转弯 (right-angle
// turn). 坡道定点停车与起步 is a C1-only item and the game has no slope
// physics, so it is not included. Turn-signal deductions are skipped
// (the game has no indicator control); the exam brief says so.
//
// Course dimensions follow the standard formulas relative to the
// selected vehicle:
//   reverse bay   width = car width + 0.6 m, depth = car length + 0.7 m,
//                 approach lane = 1.5 × car length
//   parallel bay  length = 1.5 × car length + 1 m, width = car width + 0.8 m
//   S-curve / right-angle road width = 3.5 m
//
// Scoring: 100 points, 80 to pass. Mid-item stop −5 each, parallel-bay
// line press −10 each. Immediate fail: reverse-bay body out of the lines
// / not fully in when stopped, parallel body out of the lines when
// parked, curve or right-angle body pressing an edge line, wrong route,
// reverse bay over 210 s, parallel over 90 s.
//
// Approximation: "pressing a line" is the body silhouette polygon
// intersecting the painted line segment (real judging is by tyre/body
// sensors); "out of the lines" is the stopped silhouette not being
// fully inside the bay rectangle.

public enum ExamItem: Int, CaseIterable, Sendable {
    case reverseBay = 0
    case parallel = 1
    case curve = 2
    case rightAngle = 3
}

public enum ExamDeductionKind: String, Sendable {
    case midStop        // 中途停车 −5
    case parallelLine   // 侧方压线 −10
}

public struct ExamDeduction: Equatable, Sendable {
    public var kind: ExamDeductionKind
    public var item: ExamItem
    public var points: Int
    public init(kind: ExamDeductionKind, item: ExamItem, points: Int) {
        self.kind = kind; self.item = item; self.points = points
    }
}

public enum ExamFailReason: String, Sendable {
    case reverseBayOutOfLines   // 倒库车身出线
    case reverseBayNotIn        // 倒库不入
    case parallelOutOfLines     // 侧方车身出线
    case curveLine              // 曲线行驶压边线
    case rightAngleLine         // 直角转弯压边线
    case wrongRoute             // 不按规定路线
    case reverseBayTimeout      // 倒车入库超时 (210 s)
    case parallelTimeout        // 侧方停车超时 (90 s)
}

public enum ExamEvent: Equatable, Sendable {
    case deduction(ExamDeduction)
    /// Advanced to phase index (see ExamJudge.Phase).
    case phaseComplete(index: Int)
    case failed(reason: ExamFailReason, score: Int)
    case finished(score: Int, passed: Bool)
}

/// Axis-aligned rectangle helper for exam zones (all exam geometry is
/// axis-aligned except the S-curve edges).
public struct ExamRect: Equatable, Sendable {
    public var minX: Double
    public var minY: Double
    public var maxX: Double
    public var maxY: Double
    public init(_ minX: Double, _ minY: Double, _ maxX: Double, _ maxY: Double) {
        self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY
    }
    public var centre: Vec2 { Vec2(x: (minX + maxX) / 2, y: (minY + maxY) / 2) }
    public var width: Double { maxX - minX }
    public var height: Double { maxY - minY }
    public func contains(_ p: Vec2, margin: Double = 0) -> Bool {
        p.x >= minX - margin && p.x <= maxX + margin
            && p.y >= minY - margin && p.y <= maxY + margin
    }
}

public struct ExamSegment: Equatable, Sendable {
    public var a: Vec2
    public var b: Vec2
    public init(_ ax: Double, _ ay: Double, _ bx: Double, _ by: Double) {
        a = Vec2(x: ax, y: ay); b = Vec2(x: bx, y: by)
    }
}

/// Generated exam course: the renderable Level plus the geometry the
/// judge needs. `labels` are the four item names painted on the ground
/// (localised by the app; Core stays language-free).
public struct ExamCourse: Sendable {
    public var level: Level
    public var vehicle: Vehicle

    // Reverse bay (item 1)
    public var bayRect: ExamRect          // the exam bay
    public var baySideLines: [ExamSegment] // side + back lines (not the mouth)
    public var laneRect: ExamRect
    public var controlLeftX: Double
    public var controlRightX: Double
    // Parallel bay (item 2)
    public var parallelRect: ExamRect
    public var parallelLines: [ExamSegment] // outer + end lines (not the mouth)
    // S-curve (item 3)
    public var curveEdges: [ExamSegment]
    public var curveEntryX: Double
    public var curveExitX: Double
    public var curveZone: ExamRect
    // Right-angle (item 4)
    public var rightAngleEdges: [ExamSegment]
    public var rightAngleEntryX: Double
    public var finishY: Double
    public var rightAngleZone: ExamRect
    // Route zones (entering a later item's zone early = wrong route)
    public var parallelZone: ExamRect

    public static let roadWidth = 3.5
    public static let reverseBayTimeLimit = 210.0
    public static let parallelTimeLimit = 90.0

    public static func generate(vehicle: Vehicle, labels: [String] = []) -> ExamCourse {
        let L = vehicle.length, W = vehicle.width
        let bayW = W + 0.6
        let bayDepth = L + 0.7
        let laneW = 1.5 * L
        let parLen = 1.5 * L + 1
        let parW = W + 0.8

        // Item 1: lane across the top, bay below it opening into the lane.
        let laneTop = 3.0
        let laneBottom = laneTop + laneW
        let laneMidY = (laneTop + laneBottom) / 2
        let controlLeft = 6.0
        let bayCx = controlLeft + 2.3 * L
        let controlRight = bayCx + 2.3 * L
        let bayRect = ExamRect(bayCx - bayW / 2, laneBottom,
                               bayCx + bayW / 2, laneBottom + bayDepth)
        let laneRect = ExamRect(2, laneTop, controlRight + 3, laneBottom)

        // Item 2: vertical road right of item 1, bay on its east side.
        let roadLeft = controlRight + 7
        let roadW = 6.0
        let parLeft = roadLeft + roadW
        let parTop = laneTop + 2
        let parallelRect = ExamRect(parLeft, parTop, parLeft + parW, parTop + parLen)
        let parallelZone = ExamRect(roadLeft - 1, 1,
                                    parLeft + parW + 2, parTop + parLen + 5)

        // Item 3: S-curve along the bottom, left → right. Centreline is
        // one sine period (two bends), lane width 3.5 m.
        let curveTop = max(bayRect.maxY, parallelRect.maxY) + 8
        let amp = 4.2
        let curveCy = curveTop + amp + 2
        let curveEntryX = 8.0
        let curveExitX = 56.0
        func centreY(_ x: Double) -> Double {
            curveCy - amp * cos((x - curveEntryX) / (curveExitX - curveEntryX) * 2 * .pi)
        }
        func centreSlope(_ x: Double) -> Double {
            amp * (2 * .pi / (curveExitX - curveEntryX))
                * sin((x - curveEntryX) / (curveExitX - curveEntryX) * 2 * .pi)
        }
        var edgeTop: [Vec2] = []
        var edgeBottom: [Vec2] = []
        let samples = 48
        for i in 0...samples {
            let x = curveEntryX + (curveExitX - curveEntryX) * Double(i) / Double(samples)
            let y = centreY(x)
            let slope = centreSlope(x)
            let inv = 1 / hypot(1, slope)
            // Normal to the centreline, half the road width each side.
            let nx = -slope * inv * (roadWidth / 2)
            let ny = inv * (roadWidth / 2)
            edgeTop.append(Vec2(x: x - nx, y: y - ny))
            edgeBottom.append(Vec2(x: x + nx, y: y + ny))
        }
        var curveEdges: [ExamSegment] = []
        for pts in [edgeTop, edgeBottom] {
            for i in 0..<(pts.count - 1) {
                curveEdges.append(ExamSegment(pts[i].x, pts[i].y, pts[i + 1].x, pts[i + 1].y))
            }
        }
        let curveZone = ExamRect(curveEntryX - 3, curveCy - amp - 3,
                                 curveExitX + 1, curveCy + amp + 3)

        // Item 4: continue east from the S exit, then turn south (L).
        let legCy = centreY(curveExitX) // = curveCy - amp, heading +x
        let legTop = legCy - roadWidth / 2
        let legBottom = legCy + roadWidth / 2
        let vertRight = curveExitX + 12
        let vertLeft = vertRight - roadWidth
        let finishY = curveCy + 11
        let rightAngleEdges = [
            ExamSegment(curveExitX, legTop, vertRight, legTop),
            ExamSegment(vertRight, legTop, vertRight, finishY + 3),
            ExamSegment(curveExitX, legBottom, vertLeft, legBottom),
            ExamSegment(vertLeft, legBottom, vertLeft, finishY + 3),
        ]
        let rightAngleZone = ExamRect(curveExitX + 1.5, legTop - 3,
                                      vertRight + 2, finishY + 4)

        let bounds = Bounds(x: 0, y: 0, w: vertRight + 3, h: finishY + 5)

        // MARK: Painted markings (scenery lines) + ground labels
        var scenery: [SceneryItem] = []
        func line(_ pts: [(Double, Double)], color: String = "#f2efe6",
                  width: Double = 0.14, dash: [Double]? = nil) {
            var s = SceneryItem(type: "line")
            s.pts = pts.map { [$0.0, $0.1] }
            s.color = color
            s.width = width
            s.dash = dash
            scenery.append(s)
        }
        func rectOutline(_ r: ExamRect, color: String = "#f2efe6") {
            line([(r.minX, r.minY), (r.maxX, r.minY), (r.maxX, r.maxY),
                  (r.minX, r.maxY), (r.minX, r.minY)], color: color)
        }
        func label(_ index: Int, _ x: Double, _ y: Double) {
            guard labels.indices.contains(index), !labels[index].isEmpty else { return }
            var s = SceneryItem(type: "label")
            s.x = x; s.y = y
            s.text = labels[index]
            s.color = "#f5b83d"
            scenery.append(s)
        }

        // Item 1 markings: lane edges, control lines, bay + neighbours.
        line([(laneRect.minX, laneTop), (laneRect.maxX, laneTop)])
        line([(laneRect.minX, laneBottom), (bayRect.minX - 2 * bayW, laneBottom)])
        line([(bayRect.maxX + 2 * bayW, laneBottom), (laneRect.maxX, laneBottom)])
        for cx in [controlLeft, controlRight] {
            line([(cx, laneTop), (cx, laneBottom)], color: "#f5b83d", dash: [0.6, 0.4])
        }
        for k in -2...2 {
            let cx = bayCx + Double(k) * bayW
            line([(cx - bayW / 2, laneBottom), (cx - bayW / 2, bayRect.maxY),
                  (cx + bayW / 2, bayRect.maxY), (cx + bayW / 2, laneBottom)],
                 color: k == 0 ? "#ffffff" : "#f2efe6")
        }
        label(0, bayCx, laneTop - 1.4)

        // Item 2 markings: road edges + bay.
        line([(roadLeft, 1), (roadLeft, parallelZone.maxY)])
        line([(parLeft, 1), (parLeft, parTop)])
        line([(parLeft, parallelRect.maxY), (parLeft, parallelZone.maxY)])
        rectOutline(parallelRect)
        label(1, roadLeft + roadW / 2, 1.8)

        // Item 3 markings: both S edges + entry/exit lines.
        line(edgeTop.map { ($0.x, $0.y) })
        line(edgeBottom.map { ($0.x, $0.y) })
        line([(curveEntryX, centreY(curveEntryX) - roadWidth / 2),
              (curveEntryX, centreY(curveEntryX) + roadWidth / 2)],
             color: "#f5b83d", dash: [0.6, 0.4])
        line([(curveExitX, legTop), (curveExitX, legBottom)],
             color: "#f5b83d", dash: [0.6, 0.4])
        label(2, (curveEntryX + curveExitX) / 2, curveCy + amp + 2.2)

        // Item 4 markings: L edges + finish line.
        for seg in rightAngleEdges {
            line([(seg.a.x, seg.a.y), (seg.b.x, seg.b.y)])
        }
        line([(vertLeft, finishY), (vertRight, finishY)],
             color: "#7bc47f", dash: [0.6, 0.4])
        label(3, vertLeft - 2.5, legCy)

        // A few cones marking item entries (outside the driving line).
        var items: [LevelItem] = []
        func cone(_ x: Double, _ y: Double) {
            items.append(LevelItem(id: "exam-cone-\(items.count)", type: "cone",
                                   x: x, y: y, w: 0.5, h: 0.5, angle: 0,
                                   color: "#e65100"))
        }
        cone(controlLeft, laneTop - 0.8)
        cone(controlRight, laneTop - 0.8)
        cone(roadLeft - 0.8, parTop)
        cone(curveEntryX - 1, centreY(curveEntryX) - roadWidth / 2 - 0.8)
        cone(vertRight + 0.8, legTop - 0.8)

        let level = Level(
            id: "exam-subject2", name: "Subject 2", description: "", par: 0,
            bounds: bounds,
            start: StartPose(x: controlLeft, y: laneMidY, angle: 0),
            // Dummy target off-map: the exam judge, not the engine's
            // stage targets, decides completion. The session overrides
            // the rendered guide target per phase.
            target: Target(x: -50, y: -50, w: 1, h: 1, angle: 0, headings: [0], tol: 10),
            items: items, background: "#474b52", custom: true,
            difficulty: "Exam", group: "exam", scenery: scenery)

        return ExamCourse(
            level: level, vehicle: vehicle,
            bayRect: bayRect,
            baySideLines: [
                ExamSegment(bayRect.minX, bayRect.minY, bayRect.minX, bayRect.maxY),
                ExamSegment(bayRect.maxX, bayRect.minY, bayRect.maxX, bayRect.maxY),
                ExamSegment(bayRect.minX, bayRect.maxY, bayRect.maxX, bayRect.maxY),
            ],
            laneRect: laneRect,
            controlLeftX: controlLeft, controlRightX: controlRight,
            parallelRect: parallelRect,
            parallelLines: [
                ExamSegment(parallelRect.maxX, parallelRect.minY,
                            parallelRect.maxX, parallelRect.maxY),
                ExamSegment(parallelRect.minX, parallelRect.minY,
                            parallelRect.maxX, parallelRect.minY),
                ExamSegment(parallelRect.minX, parallelRect.maxY,
                            parallelRect.maxX, parallelRect.maxY),
            ],
            curveEdges: curveEdges,
            curveEntryX: curveEntryX, curveExitX: curveExitX,
            curveZone: curveZone,
            rightAngleEdges: rightAngleEdges,
            rightAngleEntryX: curveExitX, finishY: finishY,
            rightAngleZone: rightAngleZone,
            parallelZone: parallelZone)
    }
}

// MARK: - Judge

/// Exam state machine. Feed it the engine pose/speed every fixed step;
/// it emits deductions, phase advances, fail and finish events.
public final class ExamJudge {
    /// Sub-phases in order. Items: reverseBay = 0...3, parallel = 4...5,
    /// curve = 6, rightAngle = 7.
    public enum Phase: Int, CaseIterable, Sendable {
        case reverseRightIn = 0   // 右倒库
        case exitToControl = 1    // 前进出库到另一端控制线
        case reverseLeftIn = 2    // 左倒库
        case exitBay = 3          // 前进出库
        case parallelIn = 4       // 侧方倒车入库
        case parallelOut = 5      // 侧方出库
        case curve = 6            // 曲线行驶
        case rightAngle = 7       // 直角转弯

        public var item: ExamItem {
            switch self {
            case .reverseRightIn, .exitToControl, .reverseLeftIn, .exitBay:
                return .reverseBay
            case .parallelIn, .parallelOut: return .parallel
            case .curve: return .curve
            case .rightAngle: return .rightAngle
            }
        }
    }

    public let course: ExamCourse
    public private(set) var phase: Phase = .reverseRightIn
    public private(set) var score = 100
    public private(set) var deductions: [ExamDeduction] = []
    public private(set) var failReason: ExamFailReason?
    public private(set) var finished = false
    public private(set) var passed = false
    /// Seconds spent in the current timed item (reverse bay / parallel).
    public private(set) var itemElapsed = 0.0

    private var hasMoved = false
    private var stopDuration = 0.0
    private var stopCounted = false
    private var parallelLineTouching = false
    private var curveEntered = false
    private var rightAngleEntered = false

    public static let passScore = 80
    /// Stopped this long (s) counts as a mid-item stop / a parked stop.
    static let stopThreshold = 0.6
    static let parkedThreshold = 0.8

    public init(course: ExamCourse) { self.course = course }

    public func reset() {
        phase = .reverseRightIn
        score = 100
        deductions = []
        failReason = nil
        finished = false
        passed = false
        itemElapsed = 0
        hasMoved = false
        stopDuration = 0
        stopCounted = false
        parallelLineTouching = false
        curveEntered = false
        rightAngleEntered = false
    }

    /// Remaining seconds for timed items, nil for curve / right-angle.
    public var timeRemaining: Double? {
        switch phase.item {
        case .reverseBay: return max(0, ExamCourse.reverseBayTimeLimit - itemElapsed)
        case .parallel: return max(0, ExamCourse.parallelTimeLimit - itemElapsed)
        case .curve, .rightAngle: return nil
        }
    }

    /// Guide rectangle + heading for the current phase (rendered as the
    /// pulsing target so the driver always sees the next objective).
    public var guide: (rect: ExamRect, heading: Double) {
        switch phase {
        case .reverseRightIn, .reverseLeftIn:
            return (course.bayRect, -.pi / 2)
        case .exitToControl:
            let lane = course.laneRect
            return (ExamRect(course.controlRightX - 1, lane.minY,
                             course.controlRightX + 1, lane.maxY), 0)
        case .exitBay:
            let lane = course.laneRect
            return (ExamRect(course.bayRect.minX - 2, lane.minY,
                             course.bayRect.maxX + 2, lane.maxY), -.pi / 2)
        case .parallelIn:
            return (course.parallelRect, .pi / 2)
        case .parallelOut:
            let r = course.parallelRect
            return (ExamRect(r.minX - 6, r.minY, r.minX, r.maxY + 6), .pi / 2)
        case .curve:
            let z = course.curveZone
            return (ExamRect(course.curveEntryX - 2, z.minY,
                             course.curveEntryX + 2, z.maxY), 0)
        case .rightAngle:
            let z = course.rightAngleZone
            return (ExamRect(z.minX, course.finishY - 2, z.maxX, course.finishY + 2),
                    .pi / 2)
        }
    }

    @discardableResult
    public func update(pose: Pose, speed: Double, dt: Double) -> [ExamEvent] {
        guard !finished, dt > 0 else { return [] }
        var events: [ExamEvent] = []
        let centre = Kinematics.bodyCenter(pose, vehicle: course.vehicle)
        let bodyPts = Collision.shapePoints(
            CarBody.shape(pose: pose, vehicle: course.vehicle))
        let moving = abs(speed) > 0.3
        let stopped = abs(speed) < GameEngine.stopSpeed
        if moving {
            hasMoved = true
            stopDuration = 0
            stopCounted = false
        } else if stopped {
            stopDuration += dt
        } else {
            stopDuration = 0
        }

        // Timers (reverse bay 210 s, parallel 90 s).
        if phase.item == .reverseBay || phase.item == .parallel {
            itemElapsed += dt
            let limit = phase.item == .reverseBay
                ? ExamCourse.reverseBayTimeLimit : ExamCourse.parallelTimeLimit
            if itemElapsed > limit {
                return fail(phase.item == .reverseBay
                            ? .reverseBayTimeout : .parallelTimeout)
            }
        }

        // Wrong route: entering a later item's zone early.
        if phase.item.rawValue < ExamItem.parallel.rawValue,
           course.parallelZone.contains(centre) {
            return fail(.wrongRoute)
        }
        if phase.item.rawValue < ExamItem.curve.rawValue,
           course.curveZone.contains(centre) {
            return fail(.wrongRoute)
        }
        if phase.item.rawValue < ExamItem.rightAngle.rawValue,
           course.rightAngleZone.contains(centre) {
            return fail(.wrongRoute)
        }

        // Phase completion / immediate-fail checks.
        switch phase {
        case .reverseRightIn, .reverseLeftIn:
            if course.bayRect.contains(centre, margin: 0.3),
               intersects(bodyPts, course.baySideLines) {
                return fail(.reverseBayOutOfLines)
            }
            if stopped, stopDuration >= Self.parkedThreshold,
               course.bayRect.contains(centre) {
                if fullyInside(bodyPts, course.bayRect) {
                    events += advance()
                } else {
                    return fail(.reverseBayNotIn)
                }
            }
        case .exitToControl:
            if stopped, stopDuration >= Self.parkedThreshold,
               centre.x >= course.controlRightX - 1,
               centre.y >= course.laneRect.minY,
               centre.y <= course.laneRect.maxY {
                events += advance()
            }
        case .exitBay:
            if bodyPts.allSatisfy({ $0.y < course.bayRect.minY - 0.05 }) {
                events += advance()
            }
        case .parallelIn, .parallelOut:
            // Pressing the outer/end lines: −10 per touch episode.
            let touching = intersects(bodyPts, course.parallelLines)
            if touching, !parallelLineTouching {
                events.append(deduct(.parallelLine, points: 10))
            }
            parallelLineTouching = touching
            if phase == .parallelIn {
                if stopped, stopDuration >= Self.parkedThreshold,
                   course.parallelRect.contains(centre) {
                    if fullyInside(bodyPts, course.parallelRect) {
                        events += advance()
                    } else {
                        return fail(.parallelOutOfLines)
                    }
                }
            } else if bodyPts.allSatisfy({ $0.x < course.parallelRect.minX - 0.05 }) {
                events += advance()
            }
        case .curve:
            if centre.x >= course.curveEntryX { curveEntered = true }
            if curveEntered {
                if intersects(bodyPts, course.curveEdges) {
                    return fail(.curveLine)
                }
                if centre.x >= course.curveExitX {
                    events += advance()
                }
            }
        case .rightAngle:
            if centre.x >= course.rightAngleEntryX { rightAngleEntered = true }
            if rightAngleEntered {
                if intersects(bodyPts, course.rightAngleEdges) {
                    return fail(.rightAngleLine)
                }
                if centre.y >= course.finishY {
                    finished = true
                    passed = score >= Self.passScore
                    events.append(.finished(score: score, passed: passed))
                    return events
                }
            }
        }
        if finished { return events }

        // Mid-item stop: −5 once per stop episode, except stops that
        // complete a phase (handled above) and the initial start.
        if hasMoved, stopped, stopDuration >= Self.stopThreshold, !stopCounted,
           !isExemptStop(centre: centre) {
            stopCounted = true
            events.append(deduct(.midStop, points: 5))
        }
        return events
    }

    /// Stops the exam itself requires: parked in a bay, at the control
    /// line. (Phase-completing stops advance before this is consulted;
    /// this covers the dwell while the parked threshold builds up.)
    private func isExemptStop(centre: Vec2) -> Bool {
        switch phase.item {
        case .reverseBay:
            // Parked in the bay (including dwelling there after the
            // phase completed, before driving out) or at the control
            // line: required stops, never mid-item stops.
            return course.bayRect.contains(centre)
                || (centre.x >= course.controlRightX - 1
                    && centre.y >= course.laneRect.minY
                    && centre.y <= course.laneRect.maxY)
        case .parallel:
            return course.parallelRect.contains(centre)
        case .curve, .rightAngle:
            return false
        }
    }

    private func advance() -> [ExamEvent] {
        guard let next = Phase(rawValue: phase.rawValue + 1) else { return [] }
        let previousItem = phase.item
        phase = next
        stopDuration = 0
        stopCounted = false
        parallelLineTouching = false
        if next.item != previousItem { itemElapsed = 0 }
        return [.phaseComplete(index: next.rawValue)]
    }

    private func deduct(_ kind: ExamDeductionKind, points: Int) -> ExamEvent {
        let d = ExamDeduction(kind: kind, item: phase.item, points: points)
        deductions.append(d)
        score = max(0, score - points)
        return .deduction(d)
    }

    private func fail(_ reason: ExamFailReason) -> [ExamEvent] {
        failReason = reason
        finished = true
        passed = false
        return [.failed(reason: reason, score: score)]
    }

    private func fullyInside(_ pts: [Vec2], _ rect: ExamRect) -> Bool {
        pts.allSatisfy { rect.contains($0, margin: 0.02) }
    }

    /// Body silhouette vs painted line segments (pressing a line).
    private func intersects(_ bodyPts: [Vec2], _ segments: [ExamSegment]) -> Bool {
        for seg in segments {
            // Cheap AABB reject per segment.
            let minX = min(seg.a.x, seg.b.x) - 3, maxX = max(seg.a.x, seg.b.x) + 3
            let minY = min(seg.a.y, seg.b.y) - 3, maxY = max(seg.a.y, seg.b.y) + 3
            for i in bodyPts.indices {
                let p = bodyPts[i], q = bodyPts[(i + 1) % bodyPts.count]
                if max(p.x, q.x) < minX || min(p.x, q.x) > maxX
                    || max(p.y, q.y) < minY || min(p.y, q.y) > maxY { continue }
                if segmentsCross(p, q, seg.a, seg.b) { return true }
            }
            // A line endpoint inside the body also counts as pressing.
            if pointInPolygon(seg.a, bodyPts) || pointInPolygon(seg.b, bodyPts) {
                return true
            }
        }
        return false
    }

    private func segmentsCross(_ p1: Vec2, _ p2: Vec2,
                               _ p3: Vec2, _ p4: Vec2) -> Bool {
        func cross(_ o: Vec2, _ u: Vec2, _ v: Vec2) -> Double {
            (u.x - o.x) * (v.y - o.y) - (u.y - o.y) * (v.x - o.x)
        }
        let d1 = cross(p3, p4, p1), d2 = cross(p3, p4, p2)
        let d3 = cross(p1, p2, p3), d4 = cross(p1, p2, p4)
        if ((d1 > 0) != (d2 > 0)) && ((d3 > 0) != (d4 > 0)) { return true }
        func onSeg(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Bool {
            min(a.x, b.x) - 1e-9 <= p.x && p.x <= max(a.x, b.x) + 1e-9
                && min(a.y, b.y) - 1e-9 <= p.y && p.y <= max(a.y, b.y) + 1e-9
        }
        return (abs(d1) < 1e-12 && onSeg(p1, p3, p4))
            || (abs(d2) < 1e-12 && onSeg(p2, p3, p4))
            || (abs(d3) < 1e-12 && onSeg(p3, p1, p2))
            || (abs(d4) < 1e-12 && onSeg(p4, p1, p2))
    }

    private func pointInPolygon(_ p: Vec2, _ pts: [Vec2]) -> Bool {
        var inside = false
        var j = pts.count - 1
        for i in pts.indices {
            let xi = pts[i].x, yi = pts[i].y, xj = pts[j].x, yj = pts[j].y
            if (yi > p.y) != (yj > p.y),
               p.x < (xj - xi) * (p.y - yi) / (yj - yi) + xi {
                inside.toggle()
            }
            j = i
        }
        return inside
    }
}
