import Foundation

enum ChallengeTier: Int, CaseIterable, Sendable, Codable {
    case casual = 1, normal, hard, expert, extreme

    var index: Int { rawValue - 1 }
    var clearance: Double { [0.94, 0.66, 0.44, 0.31, 0.22][index] }
    var tolerance: Double { [14, 11, 8, 6, 4][index] }
    var minimumScore: Int { [0, 12, 26, 41, 54][index] }
}

/// Stable order is part of the P2 format. Changing the layout or the
/// random draw order requires a new version, not a silent seed remap.
enum ChallengeScene: Int, CaseIterable, Sendable {
    case courtyard, columns, deadEnd, parallel, diagonal, corner
    case elbow, chicane, spiral, turnabout, escape, relay
}

struct ChallengeSeed: Hashable, Sendable, Identifiable {
    enum Format: String, Hashable, Sendable {
        case classic = "P2", advanced = "P3", assigned = "L1", free = "F1"
        case tightFree = "F2", tightAssigned = "L2"
        var isTight: Bool { self == .tightFree || self == .tightAssigned }
        var isFree: Bool { self == .tightFree || self == .free }
        var isLot: Bool { isTight || self == .assigned || self == .free }
    }
    let format: Format
    var isLot: Bool { format.isLot }
    var clearance: Double {
        format == .advanced ? [0.62, 0.41, 0.28, 0.19, 0.13][tier.index] : tier.clearance
    }
    var routeTier: Int { format == .advanced ? min(5, tier.rawValue + 1) : tier.rawValue }
    let vehicleID: String
    let tier: ChallengeTier
    let number: UInt32
    var id: String { code }
    var vehicle: Vehicle { Vehicles.byId(vehicleID) }
    var scene: ChallengeScene { ChallengeScene.allCases[Int(number) % 12] }
    var signature: Int { Int(number % 96) }

    // Crockford alphabet without visually ambiguous I/L/O/U. A check digit
    // catches single-character transcription errors, including the vehicle.
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    var code: String {
        let digits = (0..<7).reversed().map { shift -> Character in
            let value = (number >> (shift * 5)) & 31
            return Self.alphabet[Int(value)]
        }
        let prefix = "\(format.rawValue)-\(vehicleID.uppercased())-\(tier.rawValue)-"
        let initial = prefix.utf8.reduce(0) { ($0 * 17 + Int($1)) % 32 }
        let check = digits.reduce(initial) { ($0 * 17 + Self.alphabet.firstIndex(of: $1)!) % 32 }
        return prefix + String(digits) + String(Self.alphabet[check])
    }

    init(vehicle: Vehicle, tier: ChallengeTier, number: UInt32, format: Format = .classic) {
        self.format = format
        self.vehicleID = vehicle.id
        self.tier = tier
        self.number = number
    }

    init?(code raw: String) {
        guard raw.utf8.count <= 80 else { return nil }
        var input = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if input.first == "#" { input.removeFirst() }
        let parts = input.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 4, let format = Format(rawValue: String(parts[0])), parts[3].count == 8,
              Vehicles.exists(parts[1].lowercased()),
              let value = Int(parts[2]), let tier = ChallengeTier(rawValue: value) else { return nil }
        var n: UInt64 = 0
        for digit in parts[3].dropLast() {
            guard let v = Self.alphabet.firstIndex(of: digit) else { return nil }
            n = n * 32 + UInt64(v)
        }
        guard let number = UInt32(exactly: n) else { return nil }
        self.init(vehicle: Vehicles.byId(parts[1].lowercased()), tier: tier, number: number, format: format)
        guard code == input else { return nil }
    }

    /// History affects selection only. Replaying a code never consults it.
    static func fresh(vehicle: Vehicle, tier: ChallengeTier, recent: [ChallengeSeed],
                      entropy: UInt32 = .random(in: .min ... .max)) -> Self {
        let recent = recent.filter { !$0.isLot }
        let scenes = Set(recent.prefix(4).map(\.scene))
        let patterns = Set(recent.prefix(20).map(\.signature))
        var n = entropy
        while true {
            let seed = Self(vehicle: vehicle, tier: tier, number: n, format: .advanced)
            if !scenes.contains(seed.scene), !patterns.contains(seed.signature) { return seed }
            n &+= 37
        }
    }
}

/// Fixed SplitMix64 stream. Don't depend on Swift's collection shuffles,
/// randomized hash values, local time or changes in stdlib sampling.
struct ChallengeRNG {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func value(_ lower: Double, _ upper: Double) -> Double {
        lower + (upper - lower) * Double(next() >> 11) / 9007199254740992.0
    }
    mutating func pick<T>(_ values: [T]) -> T {
        values[Int(next() % UInt64(values.count))]
    }
}
