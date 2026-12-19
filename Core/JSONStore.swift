import Foundation

/// A missing file is a new library. Any other read error prevents writes
/// until a successful load so an unreadable library can't be overwritten.
struct JSONStore<Value: Codable> {
    let url: URL
    private(set) var value: Value
    private var loaded = false

    init(url: URL, initial: Value) {
        self.url = url
        value = initial
    }

    mutating func load() throws {
        loaded = false
        do {
            value = try JSONDecoder().decode(Value.self, from: Data(contentsOf: url))
        } catch CocoaError.fileReadNoSuchFile {
            // Keep the initial value on first launch.
        }
        loaded = true
    }

    mutating func update(_ change: (inout Value) -> Void) throws {
        if !loaded { try load() }
        var candidate = value
        change(&candidate)
        try JSONEncoder().encode(candidate).write(to: url, options: .atomic)
        value = candidate
    }
}
