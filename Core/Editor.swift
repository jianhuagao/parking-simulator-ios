import Foundation

/// Pure, UI-independent level-editor state. The SwiftUI editor owns one of
/// these values; every user-visible mutation goes through here so undo/redo,
/// hit testing, snapping, validation and draft serialisation can be tested
/// on Linux with the rest of Core.
public enum EditorSelection: Codable, Equatable, Hashable, Sendable {
    case none
    case start
    case target
    case item(String)
}

public struct EditorDraft: Codable, Equatable, Sendable {
    public var level: Level
    public var selection: EditorSelection
    public var updatedAt: String

    public init(level: Level, selection: EditorSelection = .none,
                updatedAt: String = LevelCodec.nowISO()) {
        self.level = level
        self.selection = selection
        self.updatedAt = updatedAt
    }
}

public struct EditorState: Equatable, Sendable {
    public private(set) var level: Level
    public var selection: EditorSelection
    public var snapToGrid: Bool
    public var snapAngle: Bool
    public private(set) var undoStack: [Level]
    public private(set) var redoStack: [Level]

    public static let historyLimit = 100
    public static let gridStep = 0.25
    public static let angleSnapDegrees = 5.0

    private var gestureBase: Level?

    public init(level: Level, selection: EditorSelection = .none,
                snapToGrid: Bool = true, snapAngle: Bool = true) {
        self.level = level
        self.selection = selection
        self.snapToGrid = snapToGrid
        self.snapAngle = snapAngle
        self.undoStack = []
        self.redoStack = []
        self.gestureBase = nil
    }

    public init(draft: EditorDraft) {
        self.init(level: draft.level, selection: draft.selection)
    }

    public var canUndo: Bool { !undoStack.isEmpty || gestureBase != nil }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var selectedItem: LevelItem? {
        guard case .item(let id) = selection else { return nil }
        return level.items.first { $0.id == id }
    }
    public var draft: EditorDraft {
        EditorDraft(level: level, selection: selection)
    }

    public func validation(vehicle: Vehicle) -> (errors: [String], warnings: [String]) {
        LevelCodec.validateDetailed(level: level, vehicle: vehicle)
    }
    public func canPlay(vehicle: Vehicle) -> Bool {
        validation(vehicle: vehicle).errors.isEmpty
    }

    // MARK: History / transactions

    /// Start coalescing a continuous drag/rotation/slider adjustment into
    /// one undo step. Calling it repeatedly is harmless.
    public mutating func beginGesture() {
        if gestureBase == nil { gestureBase = level }
    }

    public mutating func endGesture() {
        guard let base = gestureBase else { return }
        gestureBase = nil
        if base != level {
            pushUndo(base)
            redoStack.removeAll()
            touch()
        }
    }

    private mutating func pushUndo(_ snapshot: Level) {
        undoStack.append(snapshot)
        if undoStack.count > Self.historyLimit {
            undoStack.removeFirst(undoStack.count - Self.historyLimit)
        }
    }

    private mutating func touch() {
        level.updatedAt = LevelCodec.nowISO()
    }

    /// Apply one discrete mutation as one undo step. Inside a gesture the
    /// mutation is applied live and history is written by `endGesture`.
    @discardableResult
    public mutating func mutate(_ change: (inout Level) -> Void) -> Bool {
        let before = level
        change(&level)
        guard level != before else { return false }
        if gestureBase == nil {
            pushUndo(before)
            redoStack.removeAll()
            touch()
        }
        pruneSelection()
        return true
    }

    @discardableResult
    public mutating func undo() -> Bool {
        if gestureBase != nil { endGesture() }
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(level)
        level = previous
        pruneSelection()
        return true
    }

    @discardableResult
    public mutating func redo() -> Bool {
        guard let next = redoStack.popLast() else { return false }
        pushUndo(level)
        level = next
        pruneSelection()
        return true
    }

    private mutating func pruneSelection() {
        if case .item(let id) = selection,
           !level.items.contains(where: { $0.id == id }) {
            selection = .none
        }
    }

    // MARK: Snapping and hit testing

    public func snapped(_ value: Double) -> Double {
        guard snapToGrid else { return Self.round3(value) }
        return Self.round3((value / Self.gridStep).rounded() * Self.gridStep)
    }

    public func snappedPoint(_ point: Vec2) -> Vec2 {
        Vec2(x: snapped(point.x), y: snapped(point.y))
    }

    public func snappedAngle(_ radians: Double) -> Double {
        let degrees = radians * Geometry.rad2deg
        let snapped = snapAngle
            ? (degrees / Self.angleSnapDegrees).rounded() * Self.angleSnapDegrees
            : degrees
        return LevelCodec.normalizeAngleDeg(snapped) * Geometry.deg2rad
    }

    static func round3(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000 + 0
    }

    /// Topmost editable object at a world point. Items win over the target,
    /// which wins over the start car, matching the editor draw order.
    public func selection(at point: Vec2, vehicle: Vehicle) -> EditorSelection {
        for item in level.items.reversed() where Self.contains(point, item: item) {
            return .item(item.id)
        }
        if Self.contains(point,
                         centre: Vec2(x: level.start.x, y: level.start.y),
                         width: vehicle.length, height: vehicle.width,
                         angle: level.start.angle) {
            return .start
        }
        let t = level.target
        if Self.contains(point, centre: Vec2(x: t.x, y: t.y),
                         width: t.w, height: t.h, angle: t.angle) {
            return .target
        }
        return .none
    }

    public static func contains(_ point: Vec2, item: LevelItem) -> Bool {
        if item.type == "tree" {
            let r = max(item.w, item.h) / 2
            return hypot(point.x - item.x, point.y - item.y) <= r
        }
        return contains(point, centre: Vec2(x: item.x, y: item.y),
                        width: item.w, height: item.h, angle: item.angle)
    }

    public static func contains(_ point: Vec2, centre: Vec2,
                                width: Double, height: Double,
                                angle: Double) -> Bool {
        let dx = point.x - centre.x, dy = point.y - centre.y
        let c = cos(-angle), s = sin(-angle)
        let localX = dx * c - dy * s
        let localY = dx * s + dy * c
        return abs(localX) <= width / 2 && abs(localY) <= height / 2
    }

    /// Centre/angle/extents of the current selection, for the selection
    /// outline and rotate handle. Start extents follow the selected vehicle.
    public func selectionFrame(vehicle: Vehicle)
        -> (centre: Vec2, width: Double, height: Double, angle: Double)? {
        switch selection {
        case .none:
            return nil
        case .start:
            return (Vec2(x: level.start.x, y: level.start.y),
                    vehicle.length, vehicle.width, level.start.angle)
        case .target:
            let t = level.target
            return (Vec2(x: t.x, y: t.y), t.w, t.h, t.angle)
        case .item:
            guard let item = selectedItem else { return nil }
            return (Vec2(x: item.x, y: item.y), item.w, item.h, item.angle)
        }
    }

    // MARK: Items

    @discardableResult
    public mutating func addItem(type: String, at point: Vec2,
                                 angle: Double = 0) -> LevelItem? {
        guard level.items.count < LevelCodec.maxItems,
              let item = LevelCodec.makeItem(
                type: type, x: snapped(point.x), y: snapped(point.y),
                angleDeg: snappedAngle(angle) * Geometry.rad2deg,
                mapType: level.mapType)
        else { return nil }
        mutate { $0.items.append(item) }
        selection = .item(item.id)
        return item
    }

    /// Batch bay layouts for the two row tools.
    public enum BayRowKind: Sendable {
        /// 横排车位: six perpendicular bays side by side (reverse-in
        /// style), each 2.6 m wide × 5 m deep, cars nose-up.
        case perpendicular
        /// 竖排车位: six parallel bays stacked vertically, each
        /// 6 m long × 2.4 m wide, cars nose-up.
        case parallel
    }

    public static let bayRowCount = 6
    /// Large bays are 13 m deep; four across is already a 14 m row.
    public static func bayRowCount(mapType: VehicleClass) -> Int {
        mapType == .large ? 4 : bayRowCount
    }
    static let bayCarColors = ["#1565c0", "#c62828", "#eceff1",
                               "#37474f", "#2e7d32", "#6a1b9a"]

    /// Place a row of six painted bays, each with a parked car, centred
    /// (grid-snapped) on `point`. The whole group is clamped inside the
    /// map when it fits; on a map smaller than the row it is centred on
    /// the map and validation warns about the overhanging centres.
    /// Bays and cars are independent items afterwards (move / rotate /
    /// recolour / delete each one, e.g. delete a car to leave a free
    /// bay); the placement itself is a single undo step. Returns the
    /// placed items (bays first, then cars), or nil at the item limit.
    @discardableResult
    public mutating func addBayRow(_ kind: BayRowKind, at point: Vec2) -> [LevelItem]? {
        let count = Self.bayRowCount(mapType: level.mapType)
        guard level.items.count + 2 * count <= LevelCodec.maxItems
        else { return nil }
        // Bay depth (along car heading) × width, and centre-to-centre
        // spacing along the row. Large: 13×3.5 m perpendicular bays,
        // 14×3.2 m parallel bays (bus/truck scale).
        let depth: Double, width: Double, spacing: Double
        if level.mapType == .large {
            switch kind {
            case .perpendicular: depth = 13; width = 3.5; spacing = 3.5
            case .parallel: depth = 14; width = 3.2; spacing = 14
            }
        } else {
            switch kind {
            case .perpendicular: depth = 5; width = 2.6; spacing = 2.6
            case .parallel: depth = 6; width = 2.4; spacing = 6
            }
        }
        let rowSpan = spacing * Double(count)
        let groupW = kind == .perpendicular ? rowSpan : width
        let groupH = kind == .perpendicular ? depth : rowSpan
        let b = level.bounds
        func clampedCentre(_ value: Double, lo: Double, hi: Double) -> Double {
            lo <= hi ? min(hi, max(lo, value)) : (lo + hi) / 2
        }
        let centre = Vec2(
            x: clampedCentre(snapped(point.x),
                             lo: b.x + groupW / 2, hi: b.x + b.w - groupW / 2),
            y: clampedCentre(snapped(point.y),
                             lo: b.y + groupH / 2, hi: b.y + b.h - groupH / 2))
        var placed: [LevelItem] = []
        for i in 0..<count {
            let offset = (Double(i) - Double(count - 1) / 2) * spacing
            let pos = kind == .perpendicular
                ? Vec2(x: centre.x + offset, y: centre.y)
                : Vec2(x: centre.x, y: centre.y + offset)
            // Nose-up (-90°) for both layouts; bay w runs along heading.
            guard let bay = LevelCodec.makeItem(
                type: "bay", x: pos.x, y: pos.y, angleDeg: -90,
                w: depth, h: width) else { return nil }
            placed.append(bay)
        }
        for i in 0..<count {
            let bay = placed[i]
            guard let car = LevelCodec.makeItem(
                type: "car", x: bay.x, y: bay.y, angleDeg: -90,
                color: Self.bayCarColors[i % Self.bayCarColors.count],
                mapType: level.mapType)
            else { return nil }
            placed.append(car)
        }
        let items = placed
        mutate { $0.items.append(contentsOf: items) }
        // Select the first car so the inspector opens on something the
        // user can immediately adjust or delete.
        selection = .item(items[count].id)
        return items
    }

    @discardableResult
    public mutating func deleteSelection() -> Bool {
        guard case .item(let id) = selection else { return false }
        let changed = mutate { $0.items.removeAll { $0.id == id } }
        if changed { selection = .none }
        return changed
    }

    @discardableResult
    public mutating func deleteItem(id: String) -> Bool {
        let changed = mutate { $0.items.removeAll { $0.id == id } }
        if changed, selection == .item(id) { selection = .none }
        return changed
    }

    @discardableResult
    public mutating func duplicateSelection(offset: Double = 1) -> LevelItem? {
        guard let item = selectedItem,
              level.items.count < LevelCodec.maxItems else { return nil }
        var copy = item
        copy.id = LevelCodec.makeId(prefix: "item")
        copy.x = Self.round3(copy.x + offset)
        copy.y = Self.round3(copy.y + offset)
        mutate { $0.items.append(copy) }
        selection = .item(copy.id)
        return copy
    }

    public mutating func clearItems() {
        mutate { $0.items.removeAll() }
        if case .item = selection { selection = .none }
    }

    // MARK: Moving / rotating / property edits

    public mutating func moveSelection(to point: Vec2) {
        let p = snappedPoint(point)
        let selection = selection
        mutate { level in
            switch selection {
            case .none:
                break
            case .start:
                level.start.x = p.x; level.start.y = p.y
            case .target:
                level.target.x = p.x; level.target.y = p.y
            case .item(let id):
                if let i = level.items.firstIndex(where: { $0.id == id }) {
                    level.items[i].x = p.x; level.items[i].y = p.y
                }
            }
        }
    }

    public mutating func nudgeSelection(dx: Double, dy: Double) {
        let selection = selection
        mutate { level in
            switch selection {
            case .none:
                break
            case .start:
                level.start.x = Self.round3(level.start.x + dx)
                level.start.y = Self.round3(level.start.y + dy)
            case .target:
                level.target.x = Self.round3(level.target.x + dx)
                level.target.y = Self.round3(level.target.y + dy)
            case .item(let id):
                if let i = level.items.firstIndex(where: { $0.id == id }) {
                    level.items[i].x = Self.round3(level.items[i].x + dx)
                    level.items[i].y = Self.round3(level.items[i].y + dy)
                }
            }
        }
    }

    /// Rotate the selection. For the target, the required heading and the
    /// bay's deep direction rotate by the same delta so their relationship
    /// (custom bay: deep end opposite the heading) is preserved.
    public mutating func rotateSelection(to angle: Double) {
        let snapped = snappedAngle(angle)
        let selection = selection
        mutate { level in
            switch selection {
            case .none:
                break
            case .start:
                level.start.angle = snapped
            case .target:
                let delta = snapped - level.target.angle
                level.target.angle = snapped
                level.target.headings = level.target.headings.map {
                    LevelCodec.normalizeAngleDeg(($0 + delta) * Geometry.rad2deg)
                        * Geometry.deg2rad
                }
                if let deep = level.target.parkDeep {
                    level.target.parkDeep = LevelCodec.normalizeAngleDeg(
                        (deep + delta) * Geometry.rad2deg) * Geometry.deg2rad
                }
            case .item(let id):
                if let i = level.items.firstIndex(where: { $0.id == id }) {
                    level.items[i].angle = snapped
                }
            }
        }
    }

    public mutating func updateSelectedItem(_ change: (inout LevelItem) -> Void) {
        guard case .item(let id) = selection else { return }
        mutate { level in
            if let i = level.items.firstIndex(where: { $0.id == id }) {
                change(&level.items[i])
                level.items[i].x = Self.round3(level.items[i].x)
                level.items[i].y = Self.round3(level.items[i].y)
                level.items[i].w = Self.clamp(level.items[i].w, 0.1, 60)
                level.items[i].h = Self.clamp(level.items[i].h, 0.1, 60)
                level.items[i].angle = LevelCodec.normalizeAngleDeg(
                    level.items[i].angle * Geometry.rad2deg) * Geometry.deg2rad
            }
        }
    }

    public mutating func updateStart(_ change: (inout StartPose) -> Void) {
        mutate { level in
            change(&level.start)
            level.start.x = Self.round3(level.start.x)
            level.start.y = Self.round3(level.start.y)
            level.start.angle = LevelCodec.normalizeAngleDeg(
                level.start.angle * Geometry.rad2deg) * Geometry.deg2rad
        }
    }

    /// Edit the target bay. Changing the heading re-derives parkDeep as the
    /// opposite direction (custom-level bay semantics, as on the web).
    public mutating func updateTarget(_ change: (inout Target) -> Void) {
        mutate { level in
            change(&level.target)
            level.target.x = Self.round3(level.target.x)
            level.target.y = Self.round3(level.target.y)
            let tMax = LevelCodec.targetMax(level.mapType)
            level.target.w = Self.clamp(level.target.w, 1, tMax)
            level.target.h = Self.clamp(level.target.h, 1, tMax)
            level.target.angle = LevelCodec.normalizeAngleDeg(
                level.target.angle * Geometry.rad2deg) * Geometry.deg2rad
            let heading = LevelCodec.normalizeAngleDeg(
                (level.target.headings.first ?? level.target.angle)
                    * Geometry.rad2deg)
            level.target.headings = [heading * Geometry.deg2rad]
            level.target.tol = 10
            level.target.requireStop = true
            level.target.label = nil
            level.target.parkDeep = (heading + 180) * Geometry.deg2rad
        }
    }

    public mutating func setTargetHeading(degrees: Double) {
        updateTarget { $0.headings = [degrees * Geometry.deg2rad] }
    }

    // MARK: Level properties

    public mutating func updateLevelProperties(
        name: String? = nil, description: String? = nil, par: Int? = nil,
        mapWidth: Double? = nil, mapHeight: Double? = nil,
        background: String? = nil
    ) {
        mutate { level in
            if let name {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                level.name = String((trimmed.isEmpty ? "Untitled level" : trimmed).prefix(80))
            }
            if let description { level.description = String(description.prefix(300)) }
            if let par { level.par = min(20, max(0, par)) }
            let limits = LevelCodec.mapLimits(level.mapType)
            if let mapWidth {
                level.bounds.x = 0
                level.bounds.w = Self.clamp(mapWidth, limits.minW, limits.maxW)
            }
            if let mapHeight {
                level.bounds.y = 0
                level.bounds.h = Self.clamp(mapHeight, limits.minH, limits.maxH)
            }
            if let background, LevelCodec.isColor(background) {
                level.background = background.lowercased()
            }
            level.custom = true
            level.stages = nil
            level.stageHints = nil
            level.scenery = nil
        }
    }

    static func clamp(_ value: Double, _ lo: Double, _ hi: Double) -> Double {
        round3(min(hi, max(lo, value.isFinite ? value : lo)))
    }

    /// Adopt the stored copy after a save (refreshed timestamps) without
    /// losing undo/redo history.
    public mutating func markSaved(_ stored: Level) {
        level = stored
        gestureBase = nil
        pruneSelection()
    }

    // MARK: Draft serialisation

    public func encodedDraft() throws -> Data {
        try JSONEncoder().encode(draft)
    }

    public static func decodeDraft(_ data: Data) throws -> EditorState {
        EditorState(draft: try JSONDecoder().decode(EditorDraft.self, from: data))
    }
}

// MARK: - Copying any level into an editable custom level

extension LevelCodec {
    /// Convert a built-in/sample/custom level into a fresh editable custom
    /// level: new id, bounds normalised to (0,0) with every coordinate
    /// shifted to match, multi-stage targets reduced to the first stage,
    /// scenery trees preserved as tree items (other scenery is decoration
    /// the custom format cannot represent and is dropped), target given
    /// custom bay semantics. Item ids are regenerated so copies never
    /// collide with the source.
    public static func cloneForEditing(_ source: Level,
                                       nameSuffix: String = " copy") -> Level {
        let dx = -source.bounds.x
        let dy = -source.bounds.y
        var items = source.items.map { item -> LevelItem in
            var copy = item
            copy.id = makeId(prefix: "item")
            copy.x = round3(copy.x + dx)
            copy.y = round3(copy.y + dy)
            copy.color = copy.color ?? ItemDefs.all[copy.type]?.color
            return copy
        }
        for scenery in source.scenery ?? [] where scenery.type == "tree" {
            let diameter = max(0.1, (scenery.r ?? 1.1) * 2)
            if let tree = makeItem(type: "tree",
                                   x: (scenery.x ?? 0) + dx,
                                   y: (scenery.y ?? 0) + dy,
                                   w: diameter, h: diameter) {
                items.append(tree)
            }
        }
        if items.count > maxItems { items = Array(items.prefix(maxItems)) }

        var target = source.stages?.first?.first ?? source.target
        target.x = round3(target.x + dx)
        target.y = round3(target.y + dy)
        let tMax = LevelCodec.targetMax(source.mapType)
        target.w = min(tMax, max(1, target.w))
        target.h = min(tMax, max(1, target.h))
        let headingDeg = normalizeAngleDeg(
            (target.headings.first ?? target.angle) * Geometry.rad2deg)
        target.headings = [headingDeg * Geometry.deg2rad]
        target.tol = 10
        target.entry = nil
        target.requireStop = true
        target.label = nil
        target.parkDeep = (headingDeg + 180) * Geometry.deg2rad

        let now = nowISO()
        var name = source.name
        if !nameSuffix.isEmpty { name += nameSuffix }
        return Level(
            id: makeId(),
            name: String(name.prefix(80)),
            description: String(source.description.prefix(300)),
            par: min(20, max(0, source.par)),
            bounds: Bounds(x: 0, y: 0,
                           w: min(LevelCodec.mapLimits(source.mapType).maxW,
                                  max(LevelCodec.mapLimits(source.mapType).minW,
                                      round3(source.bounds.w))),
                           h: min(LevelCodec.mapLimits(source.mapType).maxH,
                                  max(LevelCodec.mapLimits(source.mapType).minH,
                                      round3(source.bounds.h)))),
            start: StartPose(x: round3(source.start.x + dx),
                             y: round3(source.start.y + dy),
                             angle: source.start.angle),
            target: target,
            items: items,
            background: source.background ?? "#474b52",
            custom: true,
            difficulty: "Custom", group: "custom",
            createdAt: now, updatedAt: now, mapType: source.mapType)
    }
}
