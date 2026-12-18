import Foundation

/// Articulated outfit kinematics (phase 2): tractor bicycle model +
/// trailer heading integrated under the hitch constraint.
///
/// State is the tractor rear-axle pose plus the trailer heading φ.
/// The hitch H sits `hitchBehindRearAxle` behind the tractor rear
/// axle; the trailer axle A is pinned `hitchToAxle` behind H along φ,
/// and A's velocity must lie along φ (no lateral slip). That gives
///     φ' = (v_H · perp(φ)) / hitchToAxle
/// where v_H includes the hitch swing from tractor yaw rate. Forward
/// motion is self-stabilising (φ → θ); reversing is unstable — any
/// articulation grows, which is the jackknife the player must catch
/// with opposite lock, exactly like the real thing.
///
/// Integration substeps the frame travel so the explicit φ update
/// stays accurate at full reverse speed; the tractor itself still
/// moves on exact arcs (Kinematics.advance).
public struct ArticulatedState: Equatable, Sendable {
    public var pose: Pose          // tractor rear axle
    public var trailerTheta: Double
    public init(pose: Pose, trailerTheta: Double) {
        self.pose = pose; self.trailerTheta = trailerTheta
    }
}

public enum Articulated {
    /// Articulation (fold) angle θ − φ wrapped to (−π, π].
    /// Positive = trailer folded to the tractor's left… in screen
    /// terms (y down, clockwise positive) the trailer nose points
    /// clockwise of the tractor heading.
    public static func foldAngle(_ s: ArticulatedState) -> Double {
        Geometry.wrapAngle(s.pose.theta - s.trailerTheta)
    }

    public static let warnFoldDeg = 55.0
    public static let failFoldDeg = 75.0

    /// Hitch point in world coordinates.
    public static func hitch(_ s: ArticulatedState, vehicle: Vehicle) -> Vec2 {
        guard let t = vehicle.trailer else {
            return Vec2(x: s.pose.x, y: s.pose.y)
        }
        let h = t.hitchBehindRearAxle
        return Vec2(x: s.pose.x - h * cos(s.pose.theta),
                    y: s.pose.y - h * sin(s.pose.theta))
    }

    /// Trailer axle(-group) centre.
    public static func trailerAxle(_ s: ArticulatedState, vehicle: Vehicle) -> Vec2 {
        guard let t = vehicle.trailer else { return hitch(s, vehicle: vehicle) }
        let h = hitch(s, vehicle: vehicle)
        return Vec2(x: h.x - t.hitchToAxle * cos(s.trailerTheta),
                    y: h.y - t.hitchToAxle * sin(s.trailerTheta))
    }

    /// Trailer body centre.
    public static func trailerCentre(_ s: ArticulatedState, vehicle: Vehicle) -> Vec2 {
        guard let t = vehicle.trailer else {
            return Kinematics.bodyCenter(s.pose, vehicle: vehicle)
        }
        let h = hitch(s, vehicle: vehicle)
        let c = t.centreFromHitch
        return Vec2(x: h.x + c * cos(s.trailerTheta),
                    y: h.y + c * sin(s.trailerTheta))
    }

    /// Trailer tail centre (rear face middle).
    public static func trailerTail(_ s: ArticulatedState, vehicle: Vehicle) -> Vec2 {
        guard let t = vehicle.trailer else {
            let c = Kinematics.bodyCenter(s.pose, vehicle: vehicle)
            return Vec2(x: c.x - vehicle.length / 2 * cos(s.pose.theta),
                        y: c.y - vehicle.length / 2 * sin(s.pose.theta))
        }
        let h = hitch(s, vehicle: vehicle)
        return Vec2(x: h.x - t.tailBehindHitch * cos(s.trailerTheta),
                    y: h.y - t.tailBehindHitch * sin(s.trailerTheta))
    }

    /// Trailer sprite centre (small trailer sprite includes drawbar).
    public static func trailerSpriteCentre(_ s: ArticulatedState,
                                           vehicle: Vehicle) -> Vec2 {
        guard let t = vehicle.trailer else {
            return Kinematics.bodyCenter(s.pose, vehicle: vehicle)
        }
        let h = hitch(s, vehicle: vehicle)
        let c = t.spriteCentreFromHitch
        return Vec2(x: h.x + c * cos(s.trailerTheta),
                    y: h.y + c * sin(s.trailerTheta))
    }

    /// Trailer collision shape: traced sprite silhouette (same
    /// interface as CarBody.shape), octagon fallback if untraced.
    public static func trailerShape(_ s: ArticulatedState, vehicle: Vehicle)
        -> CollisionShape {
        guard let t = vehicle.trailer else {
            return CarBody.shape(pose: s.pose, vehicle: vehicle)
        }
        let c = trailerSpriteCentre(s, vehicle: vehicle)
        var shape = CollisionShape(x: c.x, y: c.y,
                                   hw: t.spriteLength / 2, hh: t.bodyWidth / 2,
                                   angle: s.trailerTheta, kind: .car)
        let pts = Silhouettes.points(spriteId: t.spriteId,
                                     length: t.spriteLength,
                                     width: t.bodyWidth,
                                     frac: t.spriteBodyFrac)
        if !pts.isEmpty {
            shape.kind = .poly
            shape.polygon = pts
            shape.radius = Silhouettes.polygonRadius(pts)
        }
        return shape
    }

    /// Trailer body rectangle (target judging / validation corners).
    public static func trailerRect(_ s: ArticulatedState, vehicle: Vehicle)
        -> CollisionShape {
        guard let t = vehicle.trailer else {
            return CarBody.rect(pose: s.pose, vehicle: vehicle)
        }
        let c = trailerCentre(s, vehicle: vehicle)
        return CollisionShape(x: c.x, y: c.y, hw: t.bodyLength / 2,
                              hh: t.bodyWidth / 2, angle: s.trailerTheta,
                              kind: .car)
    }

    /// Advance the outfit by arc length ds at fixed steer delta.
    /// Non-articulated vehicles degrade to Kinematics.advance.
    public static func advance(_ s: ArticulatedState, ds: Double,
                               delta: Double, vehicle: Vehicle)
        -> ArticulatedState {
        guard let t = vehicle.trailer else {
            return ArticulatedState(
                pose: Kinematics.advance(s.pose, ds: ds, delta: delta,
                                         vehicle: vehicle),
                trailerTheta: s.trailerTheta)
        }
        // Substep so |ds| per substep ≤ 2 cm: φ explicit Euler error
        // stays negligible even mid-jackknife at full reverse.
        let n = max(1, Int((abs(ds) / 0.02).rounded(.up)))
        let step = ds / Double(n)
        var state = s
        for _ in 0..<n {
            // Midpoint φ: evaluate the fold rate at the half-step
            // tractor heading for second-order accuracy.
            let thetaMid = state.pose.theta
                + 0.5 * step * tan(delta) / vehicle.wheelbase
            let dPhi = foldRate(theta: thetaMid, phi: state.trailerTheta,
                                delta: delta, vehicle: vehicle, trailer: t,
                                reversing: ds < 0)
                * step
            state.pose = Kinematics.advance(state.pose, ds: step,
                                            delta: delta, vehicle: vehicle)
            state.trailerTheta = Geometry.wrapAngle(state.trailerTheta + dPhi)
        }
        return state
    }

    /// dφ/ds (per metre of tractor travel, signed with ds).
    /// v_H per unit ds: u(θ) − h·(tanδ/wheelbase)·perp(θ), where
    /// h = hitch offset behind the rear axle. φ' = v_H·perp(φ)/L.
    /// Game-feel hitch damping while reversing: real fold growth is
    /// exponential at v/Lt, which on a phone (no seat-of-pants cue,
    /// coarse touch steering) reads as twitchy — the trailer seems
    /// to wander unless perfectly straight. Scaling only the
    /// instability term (sin fold) by this factor stretches the
    /// 3°→20° run by ~1/factor while keeping the steering coupling
    /// at full strength, so opposite-lock corrections stay
    /// authoritative and the fold still grows if ignored. Forward
    /// self-alignment is untouched (factor 1).
    static func reverseFoldDamping(trailer t: TrailerSpec) -> Double {
        t.hitchToAxle >= 5 ? 0.60 : 0.52
    }

    static func foldRate(theta: Double, phi: Double, delta: Double,
                         vehicle: Vehicle, trailer t: TrailerSpec,
                         reversing: Bool = false) -> Double {
        let yawPerMetre = tan(delta) / vehicle.wheelbase
        // v_H components along u(θ) / perp(θ):
        let along = 1.0
        let across = -t.hitchBehindRearAxle * yawPerMetre
        // Rotate into the trailer frame: perp(φ) in (u(θ), perp(θ))
        // coordinates is (sin(θ−φ), cos(θ−φ)), so with the hitch on
        // the axle dφ/ds = sin(θ−φ)/L — forward self-aligns,
        // reversing amplifies the fold (jackknife).
        let fold = theta - phi
        let damp = reversing ? reverseFoldDamping(trailer: t) : 1.0
        let vPerpPhi = damp * along * sin(fold) + across * cos(fold)
        return vPerpPhi / t.hitchToAxle
    }

    /// Trailer tyre centres [left, right] (single axle group drawn
    /// as one pair; semi gets a second pair via trailerWheelPairs).
    public static func trailerWheels(_ s: ArticulatedState, vehicle: Vehicle)
        -> [Vec2] {
        guard let t = vehicle.trailer else { return [] }
        let a = trailerAxle(s, vehicle: vehicle)
        let nx = -sin(s.trailerTheta), ny = cos(s.trailerTheta)
        let half = (t.bodyWidth - t.tireWid) / 2 - 0.05
        return [Vec2(x: a.x - half * nx, y: a.y - half * ny),
                Vec2(x: a.x + half * nx, y: a.y + half * ny)]
    }

    /// Predicted trailer paths: per step [tailL, tailR, axleL, axleR]
    /// so the renderer can draw the trailer's swept guide lines
    /// alongside the tractor tyre paths.
    public static func predictTrailerPath(_ s: ArticulatedState,
                                          delta: Double, dist: Double,
                                          vehicle: Vehicle,
                                          step: Double = 0.15) -> [[Vec2]] {
        guard let t = vehicle.trailer else { return [] }
        func sample(_ state: ArticulatedState) -> [Vec2] {
            let tail = trailerTail(state, vehicle: vehicle)
            let nx = -sin(state.trailerTheta), ny = cos(state.trailerTheta)
            let half = t.bodyWidth / 2
            let wheels = trailerWheels(state, vehicle: vehicle)
            return [Vec2(x: tail.x - half * nx, y: tail.y - half * ny),
                    Vec2(x: tail.x + half * nx, y: tail.y + half * ny)]
                + wheels
        }
        let n = max(1, Int((abs(dist) / step).rounded()))
        let ds = dist / Double(n)
        var out = [sample(s)]
        var state = s
        for _ in 0..<n {
            state = advance(state, ds: ds, delta: delta, vehicle: vehicle)
            out.append(sample(state))
        }
        return out
    }
}
