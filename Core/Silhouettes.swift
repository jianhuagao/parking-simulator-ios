import Foundation

/// Sprite alpha-contour collision polygons (web car.js silhouettePoints).
/// Local frame: x forward, y right, origin at body centre. The sprite is
/// drawn exactly `length` long and `width / spriteBodyFrac` wide (mirrors
/// included), and collision uses the same size, so picture and physics
/// cannot drift.
public enum Silhouettes {
    /// On-screen size (metres) of a car sprite for a car of length×width.
    public static func spriteDrawSize(length: Double, width: Double, frac: Double)
        -> (drawL: Double, drawW: Double) {
        (drawL: length, drawW: width / frac)
    }

    /// Collision polygon of vehicle `vehicleId` scaled to length×width.
    /// Empty for an unknown vehicle (web returns null).
    public static func points(vehicleId: String, length: Double, width: Double) -> [Vec2] {
        guard Vehicles.exists(vehicleId) else { return [] }
        let vehicle = Vehicles.byId(vehicleId)
        return points(spriteId: vehicle.spriteId, length: length, width: width,
                      frac: vehicle.spriteBodyFrac)
    }

    /// Collision polygon of a sprite that is not a catalogue vehicle
    /// (trailer bodies), scaled to its drawn length×width.
    public static func points(spriteId: String, length: Double, width: Double,
                              frac: Double) -> [Vec2] {
        guard let rawPts = raw[spriteId] else { return [] }
        let (drawL, drawW) = spriteDrawSize(length: length, width: width, frac: frac)
        return rawPts.map { (u, v) in Vec2(x: (0.5 - v) * drawL, y: (u - 0.5) * drawW) }
    }

    public static func has(_ vehicleId: String) -> Bool { raw[vehicleId] != nil }

    /// Bounding radius of a local polygon (collision broad-phase).
    public static func polygonRadius(_ pts: [Vec2]) -> Double {
        pts.reduce(0) { max($0, hypot($1.x, $1.y)) }
    }
}
