import Foundation

/// Best result for a level+vehicle. Web storage.js records {reversals,
/// crashes} (presence = completed); time/stars are native additions.
public struct BestRecord: Codable, Equatable, Sendable {
    public var time: Double
    public var crashes: Int
    public var stars: Int
    public var reversals: Int?
    public var parkingPoints: Int?
    public init(time: Double, crashes: Int, stars: Int, reversals: Int? = nil) {
        self.time = time; self.crashes = crashes
        self.stars = stars; self.reversals = reversals
    }
}

public enum Scoring {
    /// Perfect = no crashes and no more reversals than par (web isPerfect).
    public static func isPerfect(crashes: Int, reversals: Int?, par: Int) -> Bool {
        crashes == 0 && reversals != nil && reversals! <= par
    }
    public static func isPerfect(_ rec: BestRecord?, par: Int) -> Bool {
        guard let rec else { return false }
        return isPerfect(crashes: rec.crashes, reversals: rec.reversals, par: par)
    }

    /// Fewer crashes first, then fewer reversals (web isBetter; a legacy
    /// record without reversals loses to any new one at equal crashes).
    public static func isBetter(_ a: BestRecord, than b: BestRecord?) -> Bool {
        guard let b else { return true }
        if let score = a.parkingPoints, score != b.parkingPoints {
            return score > (b.parkingPoints ?? -1)
        }
        if a.crashes != b.crashes { return a.crashes < b.crashes }
        guard let br = b.reversals else { return true }
        guard let ar = a.reversals else { return false }
        return ar < br
    }

    /// Native star rating (web only marks perfect ★ / completed ✓):
    /// 3 = perfect, 2 = completed without crashes, 1 = completed.
    public static func stars(crashes: Int, reversals: Int, par: Int) -> Int {
        if isPerfect(crashes: crashes, reversals: reversals, par: par) { return 3 }
        return crashes == 0 ? 2 : 1
    }
}
