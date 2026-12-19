import Foundation

/// Small, local log. Replays can improve records, never farm a streak.
/// A pending run persisted across a forced quit is an abandoned run.
struct ChallengeHistory: Codable, Sendable {
    var recent: [String] = []
    var favourites: [String] = []
    var streak = 0
    var best = 0
    var tier = ChallengeTier.hard
    var pending: String?
    var unaided = false
    var medals: Set<String> = []

    mutating func begin(_ seed: ChallengeSeed, fresh: Bool) {
        abandon()
        recent.removeAll { $0 == seed.code }
        recent.insert(seed.code, at: 0)
        recent = Array(recent.prefix(20))
        if fresh {
            pending = seed.code
            tier = seed.tier
        }
    }

    mutating func abandon() {
        if pending != nil { streak = 0 }
        pending = nil
    }

    mutating func finish(_ seed: ChallengeSeed, clean: Bool) {
        guard pending == seed.code else { return }
        pending = nil
        streak = clean ? streak + 1 : 0
        best = max(best, streak)
        if streak > 0, streak.isMultiple(of: 3) {
            tier = ChallengeTier(rawValue: tier.rawValue + 1) ?? .extreme
        }
    }

    mutating func favourite(_ code: String) {
        if favourites.contains(code) { favourites.removeAll { $0 == code } }
        else { favourites.insert(code, at: 0) }
    }
}
