import Foundation

// World units are metres; x → right, y → down (same as the web version),
// angles in radians, positive = clockwise on screen. Positive steer = right.

public struct Vec2: Codable, Equatable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}

/// Rear-axle reference pose (web `pose`).
public struct Pose: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var theta: Double
    public init(x: Double, y: Double, theta: Double) {
        self.x = x; self.y = y; self.theta = theta
    }
}

public enum Geometry {
    /// Wrap an angle to (-π, π] (web wrapAngle; note -π maps to -π there,
    /// kept identical: JS `((a+π) mod 2π) - π`).
    public static func wrapAngle(_ a: Double) -> Double {
        var r = (a + .pi).truncatingRemainder(dividingBy: 2 * .pi)
        if r < 0 { r += 2 * .pi }
        return r - .pi
    }

    public static let deg2rad = Double.pi / 180
    public static let rad2deg = 180 / Double.pi
}
