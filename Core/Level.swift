import Foundation

// Unified level model (built-in, sample and custom levels share it).
// All angles in RADIANS, coordinates in metres, centre-based, x right / y down.
// The web custom-level file format (degrees, map w/h) is converted at the
// boundary by LevelCodec; see below.

public struct Bounds: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public init(x: Double, y: Double, w: Double, h: Double) {
        self.x = x; self.y = y; self.w = w; self.h = h
    }
}

/// Player body-centre start pose.
public struct StartPose: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var angle: Double
    public init(x: Double, y: Double, angle: Double) {
        self.x = x; self.y = y; self.angle = angle
    }
}

/// A target space. `w` runs along `angle`, `h` across it.
/// `parkDeep` (rad) marks a parking bay and points from the aisle into the
/// bay: the deep end of the car must end within 0.6 m of the back line with
/// both sides inside the lines; the outer end may stick out. Targets without
/// parkDeep (parallel gaps, turn-around box, EXIT) need the whole car inside.
public struct Target: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var angle: Double
    public var headings: [Double] // allowed headings, rad
    public var tol: Double        // heading tolerance, degrees (as on the web)
    public var requireStop: Bool?
    public var label: String?
    public var parkDeep: Double?
    /// P2 uses the original directed targets to select its layout, then
    /// opens each bay to either approach for play. Old maps omit this.
    public var entry: Entry?
    public enum Entry: String, Codable, Sendable { case forward, reverse, either }

    public init(x: Double, y: Double, w: Double, h: Double, angle: Double,
                headings: [Double], tol: Double, requireStop: Bool? = nil,
                label: String? = nil, parkDeep: Double? = nil) {
        self.x = x; self.y = y; self.w = w; self.h = h; self.angle = angle
        self.headings = headings; self.tol = tol
        self.requireStop = requireStop; self.label = label; self.parkDeep = parkDeep
    }

    private enum CodingKeys: String, CodingKey {
        case x, y, w, h, angle, headings, tol, requireStop, label, parkDeep, entry
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        w = try c.decode(Double.self, forKey: .w)
        h = try c.decode(Double.self, forKey: .h)
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? 0
        headings = try c.decodeIfPresent([Double].self, forKey: .headings) ?? [angle]
        tol = try c.decodeIfPresent(Double.self, forKey: .tol) ?? 10
        requireStop = try c.decodeIfPresent(Bool.self, forKey: .requireStop)
        label = try c.decodeIfPresent(String.self, forKey: .label)
        entry = try c.decodeIfPresent(Entry.self, forKey: .entry)
        parkDeep = try c.decodeIfPresent(Double.self, forKey: .parkDeep)
    }
}

public struct LevelItem: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var type: String // car|wall|cone|barrier|tree|hedge|post|curb|island|bay
    public var x: Double
    public var y: Double
    public var w: Double
    public var h: Double
    public var angle: Double // rad
    public var color: String?

    public init(id: String, type: String, x: Double, y: Double, w: Double, h: Double,
                angle: Double, color: String? = nil) {
        self.id = id; self.type = type; self.x = x; self.y = y
        self.w = w; self.h = h; self.angle = angle; self.color = color
    }

    private enum CodingKeys: String, CodingKey { case id, type, x, y, w, h, angle, color }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = try c.decode(String.self, forKey: .type)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? LevelCodec.makeId(prefix: "item")
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        w = try c.decode(Double.self, forKey: .w)
        h = try c.decode(Double.self, forKey: .h)
        angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? 0
        color = try c.decodeIfPresent(String.self, forKey: .color)
    }
}

/// Decorative scenery (built-in levels; custom levels have none — the ground
/// is `background` and trees are items). Fields are per-type, as on the web:
/// rect {x,y,w,h,angle,fill}, line {pts,color,width,dash},
/// tree {x,y,r,layer}, arrow {x,y,angle,len}.
public struct SceneryItem: Codable, Equatable, Sendable {
    public var type: String
    public var x: Double?
    public var y: Double?
    public var w: Double?
    public var h: Double?
    public var angle: Double?
    public var r: Double?
    public var len: Double?
    public var fill: String?
    public var color: String?
    public var width: Double?
    public var dash: [Double]?
    public var pts: [[Double]]?
    public var layer: String?
    /// Ground label text (exam course item names), type "label".
    public var text: String?

    public init(type: String) { self.type = type }
}

public struct Level: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var description: String
    public var par: Int // min reversals for a perfect run
    public var bounds: Bounds
    public var start: StartPose
    public var target: Target // first (or only) target; see stages
    public var items: [LevelItem]
    public var background: String?
    public var custom: Bool
    /// Map family: car levels and large-vehicle levels never mix.
    /// Absent in old files = .car.
    public var mapType: VehicleClass
    // Optional extras (built-in metadata / multi-stage / custom timestamps).
    public var difficulty: String?
    public var group: String?
    public var scenery: [SceneryItem]?
    /// Multi-stage levels: each stage is a set of alternative targets to
    /// reach in turn (e.g. park, then EXIT). Nil = single stage [target].
    public var stages: [[Target]]?
    public var stageHints: [String]?
    public var createdAt: String?
    public var updatedAt: String?

    public init(id: String, name: String, description: String, par: Int,
                bounds: Bounds, start: StartPose, target: Target,
                items: [LevelItem], background: String? = nil, custom: Bool,
                difficulty: String? = nil, group: String? = nil,
                scenery: [SceneryItem]? = nil, stages: [[Target]]? = nil,
                stageHints: [String]? = nil,
                createdAt: String? = nil, updatedAt: String? = nil,
                mapType: VehicleClass = .car) {
        self.id = id; self.name = name; self.description = description; self.par = par
        self.bounds = bounds; self.start = start; self.target = target
        self.items = items; self.background = background; self.custom = custom
        self.difficulty = difficulty; self.group = group; self.scenery = scenery
        self.stages = stages; self.stageHints = stageHints
        self.createdAt = createdAt; self.updatedAt = updatedAt
        self.mapType = mapType
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, description, par, bounds, start, target, items
        case background, bg, custom, difficulty, group, scenery, stages
        case stageHints, createdAt, updatedAt, mapType
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        par = try c.decodeIfPresent(Int.self, forKey: .par) ?? 0
        bounds = try c.decode(Bounds.self, forKey: .bounds)
        start = try c.decode(StartPose.self, forKey: .start)
        target = try c.decode(Target.self, forKey: .target)
        items = try c.decodeIfPresent([LevelItem].self, forKey: .items) ?? []
        background = try c.decodeIfPresent(String.self, forKey: .background)
            ?? c.decodeIfPresent(String.self, forKey: .bg)
        custom = try c.decodeIfPresent(Bool.self, forKey: .custom) ?? false
        difficulty = try c.decodeIfPresent(String.self, forKey: .difficulty)
        group = try c.decodeIfPresent(String.self, forKey: .group)
        scenery = try c.decodeIfPresent([SceneryItem].self, forKey: .scenery)
        stages = try c.decodeIfPresent([[Target]].self, forKey: .stages)
        stageHints = try c.decodeIfPresent([String].self, forKey: .stageHints)
        createdAt = try c.decodeIfPresent(String.self, forKey: .createdAt)
        updatedAt = try c.decodeIfPresent(String.self, forKey: .updatedAt)
        mapType = try c.decodeIfPresent(VehicleClass.self, forKey: .mapType) ?? .car
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(description, forKey: .description)
        try c.encode(par, forKey: .par)
        try c.encode(bounds, forKey: .bounds)
        try c.encode(start, forKey: .start)
        try c.encode(target, forKey: .target)
        try c.encode(items, forKey: .items)
        try c.encodeIfPresent(background, forKey: .background)
        try c.encode(custom, forKey: .custom)
        try c.encodeIfPresent(difficulty, forKey: .difficulty)
        try c.encodeIfPresent(group, forKey: .group)
        try c.encodeIfPresent(scenery, forKey: .scenery)
        try c.encodeIfPresent(stages, forKey: .stages)
        try c.encodeIfPresent(stageHints, forKey: .stageHints)
        try c.encodeIfPresent(createdAt, forKey: .createdAt)
        try c.encodeIfPresent(updatedAt, forKey: .updatedAt)
        try c.encode(mapType, forKey: .mapType)
    }
}

// MARK: - Item definitions (web custom.js ITEM_DEFS)

public struct ItemDef: Equatable, Sendable {
    public var label: String
    public var w: Double
    public var h: Double
    public var color: String
    public var solid: Bool
}

public enum ItemDefs {
    public static let types = ["car", "wall", "cone", "barrier", "tree", "hedge", "post", "curb", "island", "bay",
                               "container", "platform", "shutter", "shelf", "tank"]
    public static let all: [String: ItemDef] = [
        "car": ItemDef(label: "Parked car", w: 4.38, h: 1.83, color: "#1565c0", solid: true),
        "wall": ItemDef(label: "Wall", w: 4, h: 0.4, color: "#7a7d82", solid: true),
        "cone": ItemDef(label: "Traffic cone", w: 0.5, h: 0.5, color: "#e65100", solid: true),
        "barrier": ItemDef(label: "Barrier", w: 2, h: 0.35, color: "#f9a825", solid: true),
        "tree": ItemDef(label: "Tree", w: 2.2, h: 2.2, color: "#2e7d32", solid: true),
        "hedge": ItemDef(label: "Hedge", w: 3, h: 1, color: "#2f5d27", solid: true),
        "post": ItemDef(label: "Post", w: 0.35, h: 0.35, color: "#ffca28", solid: true),
        "curb": ItemDef(label: "Curb", w: 4, h: 0.25, color: "#cfcac0", solid: false),
        "island": ItemDef(label: "Island", w: 4, h: 2, color: "#5f8a43", solid: false),
        // Painted parking-bay lines (iOS-only type; the web editor does not
        // know it and rejects imports containing it). w = depth along the
        // parked car's heading, h = bay width. Not solid, never collides
        // or shows on sensors — pure ground paint.
        "bay": ItemDef(label: "Parking bay", w: 5, h: 2.6, color: "#f2efe6", solid: false),
        // Large-vehicle yard props (solid, exact rects).
        "container": ItemDef(label: "Container", w: 12.2, h: 2.44, color: "#1565c0", solid: true),
        "platform": ItemDef(label: "Loading platform", w: 16, h: 3, color: "#8d9299", solid: true),
        "shutter": ItemDef(label: "Shutter door", w: 5, h: 0.5, color: "#b0bec5", solid: true),
        "shelf": ItemDef(label: "Warehouse shelf", w: 10, h: 1.2, color: "#ef6c00", solid: true),
        "tank": ItemDef(label: "Storage tank", w: 4, h: 4, color: "#eceff1", solid: true),
    ]
    /// Default placed size for a prop in a map family: a parked
    /// vehicle / bay on a large map is bus-sized, not hatchback-sized.
    public static func defaultSize(type: String, mapType: VehicleClass) -> (w: Double, h: Double)? {
        guard let def = all[type] else { return nil }
        if mapType == .large {
            switch type {
            case "car": return (12.0, 2.55)
            case "bay": return (13.0, 3.5)
            case "wall": return (10, 0.5)
            case "barrier": return (3, 0.4)
            case "hedge": return (6, 1.2)
            case "curb": return (10, 0.3)
            case "island": return (8, 3)
            default: break
            }
        }
        return (def.w, def.h)
    }
    public static func isSolid(_ type: String) -> Bool { all[type]?.solid ?? false }
    /// Drivable obstacle types (web game.js DRIVABLE).
    public static func isDrivable(_ type: String) -> Bool { type == "curb" || type == "island" }
}
