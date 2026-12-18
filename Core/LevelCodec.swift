import Foundation

/// Web-compatible custom-level import/export and validation
/// (web custom.js sanitizeLevel / parseImportedLevel / exportLevel /
/// validateLevel). Web file format: wrapper {format, schemaVersion,
/// exportedAt, level} or a bare level; level angles in DEGREES,
/// map {w,h,bg}, target {x,y,w,h,angle,heading}. Converted to/from the
/// unified Level (radians) here. Custom target semantics match
/// levelToScenario: tol 10°, requireStop, bay with parkDeep opposite heading.
public enum LevelCodec {
    public static let schemaVersion = 1
    public static let format = "parking-trainer-custom-level"
    public static let maxItems = 300
    static let maxImportLength = 1024 * 1024
    static let trunk = 0.6
    /// Map size limits per family (large yards need real room).
    public static func mapLimits(_ mapType: VehicleClass)
        -> (minW: Double, maxW: Double, minH: Double, maxH: Double) {
        mapType == .large ? (24, 140, 18, 100) : (12, 80, 10, 60)
    }
    public static func targetMax(_ mapType: VehicleClass) -> Double {
        mapType == .large ? 20 : 15
    }

    public struct CodecError: Error, Equatable, Sendable {
        public var errors: [String]
        public init(errors: [String]) { self.errors = errors }
    }

    // MARK: helpers

    static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 + 0 }
    /// Normalise degrees to (-180, 180], rounded to 3 decimals.
    public static func normalizeAngleDeg(_ a: Double) -> Double {
        var r = (a + 180).truncatingRemainder(dividingBy: 360)
        if r < 0 { r += 360 }
        r -= 180
        if r == -180 { r = 180 }
        return round3(r)
    }
    static func isValidId(_ s: String) -> Bool {
        // /^[a-z0-9][a-z0-9-]{2,63}$/
        guard s.count >= 3, s.count <= 64 else { return false }
        return s.allSatisfy { $0.isLowercase && $0.isLetter || $0.isNumber || $0 == "-" }
            && !(s.first == "-")
    }
    public static func isColor(_ s: String) -> Bool {
        guard s.count == 7, s.first == "#" else { return false }
        return s.dropFirst().allSatisfy { $0.isHexDigit }
    }
    public static func makeId(prefix: String = "custom") -> String {
        let clean = prefix.lowercased()
            .map { ($0.isLetter || $0.isNumber || $0 == "-") ? $0 : "-" }
            .reduce(into: "") { $0.append($1) }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        let base = clean.isEmpty ? "custom" : String(clean.prefix(24))
        let suffix = UUID().uuidString.lowercased()
        return String("\(base)-\(suffix)".prefix(64))
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }
    public static func nowISO() -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: Date())
    }
    static func cleanTimestamp(_ v: Any?, fallback: String) -> String {
        if let s = v as? String {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = f.date(from: s) { return f.string(from: d) }
            let f2 = ISO8601DateFormatter()
            if let d = f2.date(from: s) { return f.string(from: d) }
        }
        return fallback
    }

    // MARK: import

    /// Parse imported data: export wrapper or bare web level.
    /// Throws CodecError with the web error messages on any problem.
    public static func decodeImported(_ data: Data) throws -> Level {
        if data.count > maxImportLength {
            throw CodecError(errors: ["Imported file is too large (maximum 1 MB)."])
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw CodecError(errors: ["Invalid JSON: \(error.localizedDescription)"])
        }
        guard let obj = parsed as? [String: Any] else {
            throw CodecError(errors: ["Level must be an object."])
        }
        if obj["level"] != nil || obj["format"] != nil {
            var errors: [String] = []
            if let fmt = obj["format"], !(fmt is NSNull),
               (fmt as? String) != format {
                errors.append("Unknown file format: \(jsonRepr(fmt)). Expected \"\(format)\".")
            }
            if (obj["schemaVersion"] as? NSNumber)?.intValue != schemaVersion
                || isBoolValue(obj["schemaVersion"]) {
                errors.append("Unsupported schema version: \(jsonRepr(obj["schemaVersion"])). Expected \(schemaVersion).")
            }
            guard let levelObj = obj["level"] as? [String: Any] else {
                errors.append("Exported file does not contain a level object.")
                throw CodecError(errors: errors)
            }
            do {
                let level = try sanitize(levelObj)
                if !errors.isEmpty { throw CodecError(errors: errors) }
                return level
            } catch let e as CodecError {
                throw CodecError(errors: errors + e.errors)
            }
        }
        return try sanitize(obj)
    }

    /// JSON booleans bridge to NSNumber with objCType "c" (and `is Bool`
    /// is also true for NSNumber 0/1 on Linux, so it cannot be used).
    static func isBoolValue(_ v: Any?) -> Bool {
        guard let n = v as? NSNumber else { return false }
        return String(cString: n.objCType) == "c"
    }
    static func jsonRepr(_ v: Any?) -> String {
        guard let v, !(v is NSNull) else { return "null" }
        if let s = v as? String { return "\"\(s)\"" }
        if let n = v as? NSNumber { return "\(n)" }
        return "\(v)"
    }

    /// Strictly validate and clean a raw web level object (sanitizeLevel).
    static func sanitize(_ raw: [String: Any]) throws -> Level {
        var errors: [String] = []
        func num(_ v: Any?) -> Double? {
            guard let n = v as? NSNumber, !isBoolValue(v) else { return nil }
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if (raw["schemaVersion"] as? NSNumber)?.intValue != schemaVersion
            || isBoolValue(raw["schemaVersion"]) {
            errors.append("Unsupported schema version: \(jsonRepr(raw["schemaVersion"])). Expected \(schemaVersion).")
        }
        var name = ""
        if let s = raw["name"] as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty {
            let t = s.trimmingCharacters(in: .whitespaces)
            if t.count > 80 { errors.append("Level name must be at most 80 characters.") }
            else { name = t }
        } else {
            errors.append("Level name must be a non-empty string.")
        }
        var description = ""
        if let d = raw["description"], !(d is NSNull) {
            if let s = d as? String {
                let t = s.trimmingCharacters(in: .whitespaces)
                if t.count > 300 { errors.append("Level description must be at most 300 characters.") }
                else { description = t }
            } else {
                errors.append("Level description must be a string.")
            }
        }
        var par = 0
        if let p = num(raw["par"]), p == p.rounded(), p >= 0, p <= 20 {
            par = Int(p)
        } else {
            errors.append("Par must be an integer between 0 and 20.")
        }
        var mapType: VehicleClass = .car
        if let mt = raw["mapType"], !(mt is NSNull) {
            if let rawType = mt as? String, let parsed = VehicleClass(rawValue: rawType) {
                mapType = parsed
            } else {
                errors.append("Unknown map type: \(jsonRepr(mt)). Expected \"car\" or \"large\".")
            }
        }
        let limits = mapLimits(mapType)
        var mapW = 0.0, mapH = 0.0, bg = "#474b52"
        if let map = raw["map"] as? [String: Any] {
            if let w = num(map["w"]), w >= limits.minW, w <= limits.maxW { mapW = round3(w) }
            else { errors.append("Map width must be a number between \(Int(limits.minW)) and \(Int(limits.maxW)).") }
            if let h = num(map["h"]), h >= limits.minH, h <= limits.maxH { mapH = round3(h) }
            else { errors.append("Map height must be a number between \(Int(limits.minH)) and \(Int(limits.maxH)).") }
            if let s = map["bg"] as? String, isColor(s) { bg = s.lowercased() }
            else { errors.append("Map background must be a #rrggbb colour.") }
        } else {
            errors.append("Level map must be an object with w, h and bg.")
        }
        var start = (x: 0.0, y: 0.0, angle: 0.0)
        if let s = raw["start"] as? [String: Any] {
            if let v = num(s["x"]) { start.x = round3(v) }
            else { errors.append("Start x must be a finite number.") }
            if let v = num(s["y"]) { start.y = round3(v) }
            else { errors.append("Start y must be a finite number.") }
            if let v = num(s["angle"]) { start.angle = normalizeAngleDeg(v) }
            else { errors.append("Start angle must be a finite number.") }
        } else {
            errors.append("Level start must be an object with x, y and angle.")
        }
        var target = (x: 0.0, y: 0.0, w: 0.0, h: 0.0, angle: 0.0, heading: 0.0)
        if let t = raw["target"] as? [String: Any] {
            for key in ["x", "y"] {
                if let v = num(t[key]) {
                    if key == "x" { target.x = round3(v) } else { target.y = round3(v) }
                } else { errors.append("Target \(key) must be a finite number.") }
            }
            for key in ["w", "h"] {
                if let v = num(t[key]), v >= 1, v <= targetMax(mapType) {
                    if key == "w" { target.w = round3(v) } else { target.h = round3(v) }
                } else { errors.append("Target \(key) must be a number between 1 and \(Int(targetMax(mapType))).") }
            }
            for key in ["angle", "heading"] {
                if let v = num(t[key]) {
                    if key == "angle" { target.angle = normalizeAngleDeg(v) }
                    else { target.heading = normalizeAngleDeg(v) }
                } else { errors.append("Target \(key) must be a finite number.") }
            }
        } else {
            errors.append("Level target must be an object with x, y, w, h, angle and heading.")
        }
        var items: [LevelItem] = []
        if let rawItems = raw["items"] as? [Any] {
            if rawItems.count > maxItems {
                errors.append("Level has too many items: \(rawItems.count) (maximum \(maxItems)).")
            } else {
                var seen = Set<String>()
                for (i, rawItemAny) in rawItems.enumerated() {
                    let label = "Item \(i + 1)"
                    guard let rawItem = rawItemAny as? [String: Any] else {
                        errors.append("\(label) must be an object.")
                        continue
                    }
                    let type = rawItem["type"] as? String ?? ""
                    guard let def = ItemDefs.all[type] else {
                        errors.append("\(label) has unknown type \(jsonRepr(rawItem["type"])).")
                        continue
                    }
                    var valid = true
                    var item = LevelItem(id: "", type: type, x: 0, y: 0, w: 0, h: 0,
                                         angle: 0, color: def.color)
                    for key in ["x", "y"] {
                        if let v = num(rawItem[key]) {
                            if key == "x" { item.x = round3(v) } else { item.y = round3(v) }
                        } else {
                            errors.append("\(label) (\(type)) \(key) must be a finite number.")
                            valid = false
                        }
                    }
                    for key in ["w", "h"] {
                        if let v = num(rawItem[key]), v >= 0.1, v <= 60 {
                            if key == "w" { item.w = round3(v) } else { item.h = round3(v) }
                        } else {
                            errors.append("\(label) (\(type)) \(key) must be a number between 0.1 and 60.")
                            valid = false
                        }
                    }
                    if let v = num(rawItem["angle"]) {
                        item.angle = normalizeAngleDeg(v) * Geometry.deg2rad
                    } else {
                        errors.append("\(label) (\(type)) angle must be a finite number.")
                        valid = false
                    }
                    if let c = rawItem["color"], !(c is NSNull) {
                        if let s = c as? String, isColor(s) { item.color = s.lowercased() }
                        else {
                            errors.append("\(label) (\(type)) colour must be a #rrggbb colour.")
                            valid = false
                        }
                    }
                    if !valid { continue }
                    if let id = rawItem["id"] as? String, isValidId(id), !seen.contains(id) {
                        item.id = id
                    } else {
                        item.id = makeId(prefix: "item")
                    }
                    seen.insert(item.id)
                    items.append(item)
                }
            }
        } else {
            errors.append("Level items must be an array.")
        }
        if !errors.isEmpty { throw CodecError(errors: errors) }
        let now = nowISO()
        let id = (raw["id"] as? String).flatMap { isValidId($0) ? $0 : nil } ?? makeId()
        return Level(
            id: id, name: name, description: description, par: par,
            bounds: Bounds(x: 0, y: 0, w: mapW, h: mapH),
            start: StartPose(x: start.x, y: start.y, angle: start.angle * Geometry.deg2rad),
            target: Target(
                x: target.x, y: target.y, w: target.w, h: target.h,
                angle: target.angle * Geometry.deg2rad,
                headings: [target.heading * Geometry.deg2rad],
                tol: 10, requireStop: true,
                parkDeep: (target.heading + 180) * Geometry.deg2rad),
            items: items, background: bg, custom: true,
            difficulty: "Custom", group: "custom",
            createdAt: cleanTimestamp(raw["createdAt"], fallback: now),
            updatedAt: cleanTimestamp(raw["updatedAt"], fallback: now),
            mapType: mapType)
    }

    // MARK: export

    /// Web-format level dictionary (degrees) for a unified custom level.
    /// Bounds x/y are dropped (web maps start at 0,0); stages/scenery are
    /// built-in-only and not exported. Heading = target.headings[0].
    static func webLevelDict(_ level: Level) -> [String: Any] {
        let now = nowISO()
        let headingDeg = normalizeAngleDeg((level.target.headings.first ?? level.target.angle) * Geometry.rad2deg)
        return [
            "schemaVersion": schemaVersion,
            "mapType": level.mapType.rawValue,
            "id": level.id,
            "name": level.name,
            "description": level.description,
            "par": level.par,
            "map": ["w": round3(level.bounds.w), "h": round3(level.bounds.h),
                    "bg": level.background ?? "#474b52"],
            "start": ["x": round3(level.start.x), "y": round3(level.start.y),
                      "angle": normalizeAngleDeg(level.start.angle * Geometry.rad2deg)],
            "target": ["x": round3(level.target.x), "y": round3(level.target.y),
                       "w": round3(level.target.w), "h": round3(level.target.h),
                       "angle": normalizeAngleDeg(level.target.angle * Geometry.rad2deg),
                       "heading": headingDeg],
            "items": level.items.map { item -> [String: Any] in
                ["id": item.id, "type": item.type,
                 "x": round3(item.x), "y": round3(item.y),
                 "w": round3(item.w), "h": round3(item.h),
                 "angle": normalizeAngleDeg(item.angle * Geometry.rad2deg),
                 "color": item.color ?? ItemDefs.all[item.type]?.color ?? "#1565c0"]
            },
            "createdAt": level.createdAt ?? now,
            "updatedAt": level.updatedAt ?? now,
        ]
    }

    /// Export wrapper JSON (web serializeExport, 2-space indent).
    public static func encodeExport(_ level: Level) throws -> Data {
        let wrapper: [String: Any] = [
            "format": format,
            "schemaVersion": schemaVersion,
            "exportedAt": nowISO(),
            "level": webLevelDict(level),
        ]
        return try JSONSerialization.data(
            withJSONObject: wrapper, options: [.prettyPrinted, .sortedKeys])
    }

    // MARK: construction helpers (web makeItem / newCustomLevel / cloneLevel)

    public static func makeItem(type: String, x: Double, y: Double,
                                angleDeg: Double = 0, color: String? = nil,
                                w: Double? = nil, h: Double? = nil,
                                mapType: VehicleClass = .car) -> LevelItem? {
        guard let def = ItemDefs.all[type],
              let size = ItemDefs.defaultSize(type: type, mapType: mapType)
        else { return nil }
        return LevelItem(
            id: makeId(prefix: "item"), type: type,
            x: round3(x), y: round3(y),
            w: round3(w ?? size.w), h: round3(h ?? size.h),
            angle: normalizeAngleDeg(angleDeg) * Geometry.deg2rad,
            color: color ?? def.color)
    }

    /// A playable default level (web newCustomLevel), or the large-
    /// vehicle yard equivalent when mapType is .large.
    public static func newCustomLevel(mapType: VehicleClass = .car) -> Level {
        if mapType == .large { return newLargeCustomLevel() }
        let now = nowISO()
        func item(_ type: String, _ x: Double, _ y: Double,
                   angleDeg: Double = 0, color: String? = nil) -> LevelItem {
            makeItem(type: type, x: x, y: y, angleDeg: angleDeg, color: color)!
        }
        return Level(
            id: makeId(), name: "我的自定义关卡",
            description: "停进标记的车位。", par: 1,
            bounds: Bounds(x: 0, y: 0, w: 68, h: 44),
            start: StartPose(x: 8, y: 22, angle: 0),
            target: Target(x: 58, y: 9, w: 5, h: 2.6,
                           angle: -90 * Geometry.deg2rad,
                           headings: [-90 * Geometry.deg2rad], tol: 10,
                           requireStop: true, parkDeep: 90 * Geometry.deg2rad),
            items: [
                item("car", 53, 9, angleDeg: -90),
                item("car", 63.4, 9, angleDeg: -90, color: "#c62828"),
                item("cone", 24, 12), item("cone", 28, 12), item("cone", 32, 12),
                item("barrier", 36, 32), item("tree", 16, 8), item("wall", 20, 36),
            ],
            background: "#474b52", custom: true,
            difficulty: "Custom", group: "custom",
            createdAt: now, updatedAt: now)
    }

    /// Default large-vehicle custom yard: 100×64 m, a bus bay between
    /// two parked buses, containers and a loading platform for scale.
    static func newLargeCustomLevel() -> Level {
        let now = nowISO()
        func item(_ type: String, _ x: Double, _ y: Double,
                   angleDeg: Double = 0, color: String? = nil,
                   w: Double? = nil, h: Double? = nil) -> LevelItem {
            makeItem(type: type, x: x, y: y, angleDeg: angleDeg,
                     color: color, w: w, h: h, mapType: .large)!
        }
        return Level(
            id: makeId(), name: "我的大型车关卡",
            description: "把大车停进标记的车位。", par: 1,
            bounds: Bounds(x: 0, y: 0, w: 100, h: 64),
            start: StartPose(x: 14, y: 40, angle: 0),
            target: Target(x: 78, y: 12, w: 13, h: 3.5,
                           angle: -90 * Geometry.deg2rad,
                           headings: [-90 * Geometry.deg2rad], tol: 8,
                           requireStop: true, parkDeep: 90 * Geometry.deg2rad),
            items: [
                item("bay", 70, 12, angleDeg: -90),
                item("car", 70, 12, angleDeg: -90),
                item("bay", 78, 12, angleDeg: -90),
                item("bay", 86, 12, angleDeg: -90),
                item("car", 86, 12, angleDeg: -90, color: "#c62828"),
                item("container", 30, 10, color: "#2e7d32"),
                item("container", 30, 14, color: "#ef6c00"),
                item("platform", 50, 58),
                item("cone", 40, 34), item("cone", 46, 34), item("cone", 52, 34),
                item("tree", 10, 10, w: 3, h: 3),
            ],
            background: "#474b52", custom: true,
            difficulty: "Custom", group: "custom",
            createdAt: now, updatedAt: now, mapType: .large)
    }

    public static func cloneLevel(_ level: Level, newId: Bool = true,
                                  nameSuffix: String = " copy") -> Level {
        var copy = level
        if newId { copy.id = makeId() }
        if !nameSuffix.isEmpty, !copy.name.isEmpty {
            copy.name = String((copy.name + nameSuffix).prefix(80))
        }
        return copy
    }

    // MARK: validation (web validateLevel, vehicle-aware)

    /// Playability errors for a custom level with the given vehicle.
    /// Empty = playable. (Warnings via validateDetailed.)
    public static func validate(level: Level, vehicle: Vehicle) -> [String] {
        validateDetailed(level: level, vehicle: vehicle).errors
    }

    public static func validateDetailed(level: Level, vehicle: Vehicle)
        -> (errors: [String], warnings: [String]) {
        var errors: [String] = []
        var warnings: [String] = []
        let eps = 1e-9
        let b = level.bounds
        let limits = mapLimits(level.mapType)
        if b.w < limits.minW || b.w > limits.maxW {
            errors.append("Map width must be between \(Int(limits.minW)) and \(Int(limits.maxW)) metres.")
        }
        if b.h < limits.minH || b.h > limits.maxH {
            errors.append("Map height must be between \(Int(limits.minH)) and \(Int(limits.maxH)) metres.")
        }
        if vehicle.vehicleClass != level.mapType {
            errors.append("This is a \(level.mapType == .large ? "large-vehicle" : "car") level; the selected vehicle does not belong to it.")
        }
        if level.par < 0 || level.par > 20 {
            errors.append("Par must be an integer between 0 and 20.")
        }
        if level.items.count > maxItems {
            errors.append("Level has too many items: \(level.items.count) (maximum \(maxItems)).")
        }
        var usable: [LevelItem] = []
        for item in level.items {
            if ItemDefs.all[item.type] == nil {
                errors.append("Unknown item type: \"\(item.type)\".")
            } else if ![item.x, item.y, item.w, item.h, item.angle].allSatisfy({ $0.isFinite }) {
                errors.append("A \(itemName(item)) has invalid position, size or angle.")
            } else {
                usable.append(item)
            }
        }
        let solid = usable.filter { ItemDefs.isSolid($0.type) }
        // Only curb/island warn when start/target sits on them; painted
        // bay lines are meant to sit under cars and the target.
        let drivable = usable.filter { ItemDefs.isDrivable($0.type) }

        func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ angle: Double)
            -> CollisionShape {
            CollisionShape(x: x, y: y, hw: w / 2, hh: h / 2, angle: angle)
        }
        func itemRect(_ item: LevelItem) -> CollisionShape {
            item.type == "tree"
                ? rect(item.x, item.y, trunk, trunk, item.angle)
                : rect(item.x, item.y, item.w, item.h, item.angle)
        }
        func cornersInside(_ r: CollisionShape) -> Bool {
            Collision.corners(r).allSatisfy {
                $0.x >= b.x - eps && $0.x <= b.x + b.w + eps
                    && $0.y >= b.y - eps && $0.y <= b.y + b.h + eps
            }
        }

        let startRect = rect(level.start.x, level.start.y,
                             vehicle.length, vehicle.width, level.start.angle)
        // Articulated: trailer starts aligned behind the tractor and
        // must also fit / be clear; targets are judged on the trailer.
        var startRects = [startRect]
        if vehicle.isArticulated {
            let pose = Kinematics.centerToRear(
                x: level.start.x, y: level.start.y,
                angle: level.start.angle, vehicle: vehicle)
            let state = ArticulatedState(pose: pose,
                                         trailerTheta: level.start.angle)
            startRects.append(Articulated.trailerRect(state, vehicle: vehicle))
        }
        if !startRects.allSatisfy(cornersInside) {
            errors.append("The starting position extends outside the map.")
        }
        for item in solid where startRects.contains(where: {
            Collision.rectsOverlap($0, itemRect(item))
        }) {
            errors.append("The starting position overlaps a \(itemName(item)).")
        }

        let t = level.target
        let targetRect = rect(t.x, t.y, t.w, t.h, t.angle)
        if !cornersInside(targetRect) {
            errors.append("The target space extends outside the map.")
        }
        // Bay rule: tail to back line, sides inside, nose may stick out —
        // only a bay narrower than the car is an error.
        let hr = t.headings.first ?? t.angle
        let ux = cos(hr), uy = sin(hr)
        let cs = Collision.corners(targetRect)
        let along = cs.map { ($0.x - t.x) * ux + ($0.y - t.y) * uy }
        let across = cs.map { -($0.x - t.x) * uy + ($0.y - t.y) * ux }
        let depth = (along.max() ?? 0) - (along.min() ?? 0)
        let bayWidth = (across.max() ?? 0) - (across.min() ?? 0)
        if bayWidth < vehicle.judgedWidth - eps {
            errors.append("The target space is too narrow for the car at the required heading.")
        } else if depth < 1.0 {
            errors.append("The target space is too small for the car at the required heading.")
        } else if depth < vehicle.judgedLength {
            warnings.append("The target space is shorter than your car — the nose will stick out of the bay.")
        }
        for item in solid where Collision.rectsOverlap(targetRect, itemRect(item)) {
            errors.append("The target space overlaps a \(itemName(item)).")
        }

        if level.items.isEmpty { warnings.append("This level has no items yet.") }
        for item in usable
        where item.x < b.x || item.x > b.x + b.w || item.y < b.y || item.y > b.y + b.h {
            warnings.append("A \(itemName(item)) is centred outside the map.")
        }
        for item in drivable {
            let r = rect(item.x, item.y, item.w, item.h, item.angle)
            if startRects.contains(where: { Collision.rectsOverlap($0, r) }) {
                warnings.append("The starting position is on a \(itemName(item)).")
            }
            if Collision.rectsOverlap(targetRect, r) {
                warnings.append("The target space is on a \(itemName(item)).")
            }
        }
        return (errors, warnings)
    }

    static func itemName(_ item: LevelItem) -> String {
        (ItemDefs.all[item.type]?.label ?? item.type).lowercased()
    }
}
