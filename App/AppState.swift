import Foundation
import Observation

// Core types (Core/ in the same app target) per the agreed contract:
// Vehicles.byId(_:) -> Vehicle (falls back to default), Level{...,
// background: String?, start: StartPose, par = par reversals},
// Scenario{level, obstacles, curbZones, targets/stages: [TargetSpec]},
// GameEngine(scenario:vehicle:) with rear-axle pose, sensors
// [frontL/C/R, rearL/C/R], predictedWheelPaths(forward:).

enum SteeringMode: String, CaseIterable, Identifiable {
    case wheel
    case buttons
    var id: String { rawValue }
}

/// In-game camera: follow the car (rotated, nose-up, like the web version)
/// or fit the whole level on screen.
enum CameraMode: String, CaseIterable, Identifiable {
    case follow
    case fit
    var id: String { rawValue }
}

/// Top-right steering-wheel indicator travel: simplified ±135° at full
/// lock, or a real car's 1.35 turns (486°) each way. Display only — the
/// draggable control wheel keeps its own ±wheelLock mapping either way.
enum WheelIndicatorMode: String, CaseIterable, Identifiable {
    case simple
    case real
    var id: String { rawValue }
}

enum LevelSource: String, Hashable {
    case builtin
    case sample
    case custom
    /// Procedurally generated one-off map (RandomLevelGenerator);
    /// the current map lives in AppState.currentRandomLevel.
    case random
    /// 科目二 exam course (ExamCourse), generated per selected vehicle;
    /// the current course level lives in AppState.currentExamLevel.
    case exam
}

enum Route: Hashable {
    // Garage / campaign / custom library take no class argument:
    // they follow the currently selected vehicle ("the vehicle
    // decides the world"), so switching vehicle in the garage
    // re-skins the screens underneath it too.
    case garage
    case challenges
    case parkingLots
    case levels
    case customLevels
    case settings
    case game(source: LevelSource, levelId: String)
    case editor(EditorLaunch)
}

/// How an editor session was opened; also the autosaved-draft key, so
/// leaving and re-entering the same entry point restores the draft.
enum EditorLaunch: Hashable {
    case new(VehicleClass)
    case custom(levelId: String)
    case copy(source: LevelSource, levelId: String)

    var draftKey: String {
        switch self {
        case .new(let mapType): return mapType == .large ? "new-large" : "new"
        case .custom(let id): return "custom:\(id)"
        case .copy(let source, let id): return "copy:\(source.rawValue):\(id)"
        }
    }
}

@MainActor
@Observable
final class AppState {
    // Navigation
    var path: [Route] = []

    // Settings (persisted)
    /// The one selected vehicle, car or large: its class decides
    /// which campaign / random / custom / editor world the home
    /// menu opens. Persisted under a single key (migrated from the
    /// old per-class pair in init).
    var selectedVehicleId: String {
        didSet { defaults.set(selectedVehicleId, forKey: Keys.selectedVehicle) }
    }
    var steeringMode: SteeringMode { didSet { defaults.set(steeringMode.rawValue, forKey: Keys.steering) } }
    var hapticsEnabled: Bool {
        didSet {
            defaults.set(hapticsEnabled, forKey: Keys.haptics)
            Haptics.shared.enabled = hapticsEnabled
        }
    }
    var buttonHapticsLevel: ButtonHapticsLevel {
        didSet {
            defaults.set(buttonHapticsLevel.rawValue, forKey: Keys.buttonHapticsLevel)
            Haptics.shared.buttonLevel = buttonHapticsLevel
        }
    }
    var soundEnabled: Bool {
        didSet {
            defaults.set(soundEnabled, forKey: Keys.sound)
            SoundEngine.shared.setEnabled(soundEnabled)
        }
    }
    var sensorsEnabled: Bool { didSet { defaults.set(sensorsEnabled, forKey: Keys.sensors) } }
    var cameraMode: CameraMode { didSet { defaults.set(cameraMode.rawValue, forKey: Keys.camera) } }
    var wheelIndicatorMode: WheelIndicatorMode {
        didSet { defaults.set(wheelIndicatorMode.rawValue, forKey: Keys.wheelIndicator) }
    }
    /// Near view: follow camera zoomed 2x and the steering-wheel
    /// indicator moves onto the car's windshield. Off by default;
    /// fit (full-map) camera is unaffected.
    var nearViewEnabled: Bool {
        didSet { defaults.set(nearViewEnabled, forKey: Keys.nearView) }
    }
    /// Night mode: dark blue scene lit by headlights, reverse lamp and
    /// street lights (SceneRenderer.drawNight). Off by default; the
    /// editor and thumbnails always stay daytime.
    var nightModeEnabled: Bool {
        didSet { defaults.set(nightModeEnabled, forKey: Keys.nightMode) }
    }
    /// Reverse camera: perspective rear-view window with dynamic guide
    /// lines while reversing. On by default.
    var reverseCameraEnabled: Bool {
        didSet { defaults.set(reverseCameraEnabled, forKey: Keys.reverseCamera) }
    }
    /// Side mirrors: left/right rear-view mirror windows at the screen
    /// edges, toggled from the in-game top-left button cluster (same
    /// state as the settings switch). On by default so the feature is
    /// visible immediately; one tap hides it and the choice persists.
    var sideMirrorsEnabled: Bool {
        didSet { defaults.set(sideMirrorsEnabled, forKey: Keys.sideMirrors) }
    }

    // Catalogues
    private(set) var builtinLevels: [Level] = []
    private(set) var largeLevels: [Level] = []
    private(set) var sampleLevels: [Level] = []
    private var customLevels: [Level] { levelStore.value }
    private var levelStore = JSONStore(url: URL.documentsDirectory.appending(path: "custom-levels.json"),
                                       initial: [Level]())
    private var draftStore = JSONStore(url: URL.documentsDirectory.appending(path: "editor-drafts.json"),
                                       initial: [String: EditorDraft]())
    var storageError: String?
    private(set) var catalogError: String?
    /// Bundled catalogues / records / custom / drafts load after
    /// the home screen's first frame (see ensureDeferredData):
    /// decoding ~180 KB of level JSON plus touching the audio
    /// engine in init made cold-start home visibly hitch, while
    /// nothing on the home screen needs any of it.
    private var deferredLoaded = false

    // Best records keyed by "<levelId>|<vehicleId>"
    private(set) var records: [String: BestRecord] = [:]

    // Random challenge: the current generated map + lifetime clear
    // count. P2 maps also keep records by code and vehicle.
    private(set) var currentRandomLevel: Level?
    private(set) var randomClears: Int {
        didSet { defaults.set(randomClears, forKey: Keys.randomClears) }
    }

    // 科目二 exam: current generated course + best completed score.
    private(set) var currentExamLevel: Level?
    private(set) var examBestScore: Int {
        didSet { defaults.set(examBestScore, forKey: Keys.examBest) }
    }

    private let defaults = UserDefaults.standard

    private enum Keys {
        static let selectedVehicle = "parksim.selectedVehicleId"
        /// Legacy per-class selection keys, read once for migration.
        static let vehicle = "parksim.vehicleId"
        static let largeVehicle = "parksim.largeVehicleId"
        static let steering = "parksim.steeringMode"
        static let haptics = "parksim.haptics"
        /// Legacy on/off button-haptics switch, read once for migration.
        static let buttonHaptics = "parksim.buttonHaptics"
        static let buttonHapticsLevel = "parksim.buttonHapticsLevel"
        static let sound = "parksim.sound"
        static let sensors = "parksim.sensors"
        static let camera = "parksim.cameraMode"
        static let wheelIndicator = "parksim.wheelIndicatorMode"
        static let nearView = "parksim.nearView"
        static let nightMode = "parksim.nightMode"
        static let reverseCamera = "parksim.reverseCamera"
        static let sideMirrors = "parksim.sideMirrors"
        static let records = "parksim.records.v1"
        static let challenges = "parksim.challenges.p2"
        static let randomClears = "parksim.randomClears"
        static let examBest = "parksim.examBestScore"
    }

    init() {
        let d = UserDefaults.standard
        // Unified selection migration: the old build kept a car id
        // and a large-vehicle id side by side. The unified key wins
        // when present; otherwise a stored large selection with no
        // stored car selection means the user was living in the
        // large world, and a stored car selection (the old home
        // default) wins when both exist. Legacy keys are removed
        // after migrating so only one key remains.
        let migratedVehicleId: String
        if let unified = d.string(forKey: Keys.selectedVehicle),
           Vehicles.exists(unified) {
            migratedVehicleId = unified
        } else if let legacyCar = d.string(forKey: Keys.vehicle),
                  Vehicles.exists(legacyCar) {
            migratedVehicleId = legacyCar
        } else if let legacyLarge = d.string(forKey: Keys.largeVehicle),
                  Vehicles.exists(legacyLarge) {
            migratedVehicleId = legacyLarge
        } else {
            migratedVehicleId = Vehicles.defaultId
        }
        selectedVehicleId = migratedVehicleId
        d.set(migratedVehicleId, forKey: Keys.selectedVehicle)
        d.removeObject(forKey: Keys.vehicle)
        d.removeObject(forKey: Keys.largeVehicle)
        steeringMode = SteeringMode(rawValue: d.string(forKey: Keys.steering) ?? "") ?? .wheel
        hapticsEnabled = d.object(forKey: Keys.haptics) as? Bool ?? true
        // Button haptics used to be an on/off switch: migrate off -> .off,
        // on (or never set) -> .medium, then persist the level.
        let migratedButtonLevel: ButtonHapticsLevel
        if let raw = d.string(forKey: Keys.buttonHapticsLevel),
           let level = ButtonHapticsLevel(rawValue: raw) {
            migratedButtonLevel = level
        } else if let legacyOn = d.object(forKey: Keys.buttonHaptics) as? Bool {
            migratedButtonLevel = legacyOn ? .medium : .off
        } else {
            migratedButtonLevel = .medium
        }
        buttonHapticsLevel = migratedButtonLevel
        d.set(migratedButtonLevel.rawValue, forKey: Keys.buttonHapticsLevel)
        soundEnabled = d.object(forKey: Keys.sound) as? Bool ?? true
        sensorsEnabled = d.object(forKey: Keys.sensors) as? Bool ?? true
        cameraMode = CameraMode(rawValue: d.string(forKey: Keys.camera) ?? "") ?? .follow
        wheelIndicatorMode = WheelIndicatorMode(
            rawValue: d.string(forKey: Keys.wheelIndicator) ?? "") ?? .simple
        nearViewEnabled = d.object(forKey: Keys.nearView) as? Bool ?? false
        nightModeEnabled = d.object(forKey: Keys.nightMode) as? Bool ?? false
        reverseCameraEnabled = d.object(forKey: Keys.reverseCamera) as? Bool ?? true
        sideMirrorsEnabled = d.object(forKey: Keys.sideMirrors) as? Bool ?? true
        randomClears = d.integer(forKey: Keys.randomClears)
        examBestScore = d.integer(forKey: Keys.examBest)
        if let data = d.data(forKey: Keys.challenges),
           var history = try? JSONDecoder().decode(ChallengeHistory.self, from: data) {
            history.abandon()
            challenge = history
        }
        // Deferred: catalogues/records/custom/drafts + audio and
        // haptics singletons load in ensureDeferredData(), called
        // by the home screen after its first frame (and by every
        // entry point below, so a fast tap still sees full data).
    }

    /// Idempotent deferred load; safe to call from any entry point.
    func ensureDeferredData() {
        guard !deferredLoaded else { return }
        deferredLoaded = true
        loadCatalogs()
        loadRecords()
        do { try levelStore.load() }
        catch { storageError = String(localized: "storage.levelReadError") }
        do { try draftStore.load() }
        catch { storageError = String(localized: "storage.draftReadError") }
        SoundEngine.shared.setEnabled(soundEnabled)
        Haptics.shared.enabled = hapticsEnabled
        Haptics.shared.buttonLevel = buttonHapticsLevel
    }

    /// The selected vehicle (any class). Its class is the current
    /// world: campaign, random, custom and editor all follow it.
    var vehicle: Vehicle {
        Vehicles.byId(selectedVehicleId)
    }
    /// Class of the selected vehicle — which world is active.
    var currentClass: VehicleClass { vehicle.vehicleClass }
    /// Vehicle to drive a map of `mapType`: the selected vehicle
    /// when it belongs to that family; otherwise that family's
    /// reference vehicle (editor copies / thumbnails of the other
    /// family's levels), so classes still cannot leak into a game.
    func vehicle(for mapType: VehicleClass) -> Vehicle {
        vehicle.vehicleClass == mapType
            ? vehicle
            : Vehicles.byId(mapType.referenceVehicleId)
    }
    func selectVehicle(_ vehicle: Vehicle) {
        selectedVehicleId = vehicle.id
    }
    func customLevels(for mapType: VehicleClass) -> [Level] {
        ensureDeferredData()
        return customLevels.filter { $0.mapType == mapType }
    }

    /// Campaign levels for the selected vehicle's class.
    /// Records stay keyed level|vehicle either way.
    var campaignLevels: [Level] {
        ensureDeferredData()
        return currentClass == .large ? largeLevels : builtinLevels
    }

    func levels(for source: LevelSource) -> [Level] {
        ensureDeferredData()
        switch source {
        case .builtin:
            return builtinLevels + largeLevels
        case .sample: return sampleLevels
        case .custom: return customLevels
        case .random: return currentRandomLevel.map { [$0] } ?? []
        case .exam: return currentExamLevel.map { [$0] } ?? []
        }
    }

    // MARK: Random challenge

    private(set) var generatingMap = false
    @ObservationIgnored private var generationTask: Task<Void, Never>?
    var challengeError: String?
    var challenge = ChallengeHistory() {
        didSet {
            if let data = try? JSONEncoder().encode(challenge) {
                defaults.set(data, forKey: Keys.challenges)
            }
        }
    }
    private(set) var activeSeed: ChallengeSeed?
    private(set) var challengeVehicle: Vehicle?
    private(set) var challengeScore = 0

    func startLot(site: ParkingSite?, free: Bool, tier: ChallengeTier, replacing: Bool = false) {
        let seed = ChallengeSeed.lot(vehicle: vehicle, tier: tier, free: free, site: site,
                                     recent: challenge.recent.compactMap { ChallengeSeed(code: $0) })
        startRandomChallenge(seed: seed, replacing: replacing)
    }

    func nextChallenge() {
        if let activeSeed, activeSeed.isLot {
            startLot(site: activeSeed.site, free: activeSeed.format == .free,
                     tier: activeSeed.tier, replacing: true)
        } else {
            startRandomChallenge(replacing: true)
        }
    }

    func startRandomChallenge(seed requested: ChallengeSeed? = nil, swap: Bool = false,
                              replacing: Bool = false) {
        guard !generatingMap else { return }
        let selected = vehicle
        let origin = path
        let recent = challenge.recent.compactMap { ChallengeSeed(code: $0) }
        let seed = requested ?? .fresh(vehicle: selected, tier: challenge.tier, recent: recent)
        let driver = swap ? selected : seed.vehicle
        generatingMap = true
        generationTask = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) {
                RandomLevelGenerator.generate(seed)
            }
            let generated = await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
            guard !Task.isCancelled, let self else { return }
            self.generatingMap = false
            self.generationTask = nil
            guard self.path == origin, self.vehicle.id == selected.id else { return }
            guard let generated else {
                self.challengeError = String(localized: "challenge.generationError")
                return
            }
            guard !swap || generated.fits(driver) else {
                self.challengeError = String(localized: "challenge.fitError")
                return
            }
            self.ensureDeferredData()
            self.challenge.begin(seed, fresh: requested == nil)
            self.activeSeed = seed
            self.challengeVehicle = driver
            self.challengeScore = generated.score
            var level = generated.level
            level.name = seed.title
            let count = level.stages?.count ?? 1
            if seed.isLot {
                let hint = seed.format == .free ? String(localized: "lot.any") : String(localized: "lot.assignedHint")
                level.stageHints = [hint]
            } else {
                level.stageHints = (0..<count).map { ChallengeText.goal($0, total: count) }
            }
            level.description = seed.title + "  ·  " + (level.stageHints?.first ?? "")
            self.currentRandomLevel = level
            let route = Route.game(source: .random, levelId: level.id)
            if replacing, !self.path.isEmpty {
                self.path[self.path.count - 1] = route
            } else {
                self.path.append(route)
            }
        }
    }

    func cancelRandomChallenge() {
        generationTask?.cancel()
        generationTask = nil
        generatingMap = false
    }

    func recordRandomClear(level: Level, driver: Vehicle, result: BestRecord) -> Bool {
        guard let seed = activeSeed, level.id == "random-" + seed.code else { return false }
        if !seed.isLot, !records.keys.contains(where: { $0.hasPrefix(level.id + "|") }) {
            randomClears += 1
        }
        challenge.finish(seed, clean: result.crashes == 0)
        if challenge.unaided && result.stars == 3 {
            challenge.medals.insert(level.id + "|" + driver.id)
        }
        return saveRecord(levelId: level.id, vehicleId: driver.id, candidate: result)
    }

    // MARK: 科目二 exam

    /// Generate the exam course for the current vehicle and open it.
    /// `replacing` swaps the current game route (result "retake").
    func startExam(replacing: Bool = false) {
        let labels = [String(localized: "exam.item.reverseBay"),
                      String(localized: "exam.item.parallel"),
                      String(localized: "exam.item.curve"),
                      String(localized: "exam.item.rightAngle")]
        var level = ExamCourse.generate(vehicle: vehicle, labels: labels).level
        level.name = String(localized: "exam.title")
        level.description = String(localized: "exam.brief")
        currentExamLevel = level
        let route = Route.game(source: .exam, levelId: level.id)
        if replacing, !path.isEmpty {
            path[path.count - 1] = route
        } else {
            path.append(route)
        }
    }

    /// Store a completed exam score if it beats the best. Returns true
    /// when it is a new best.
    @discardableResult
    func recordExamScore(_ score: Int) -> Bool {
        guard score > examBestScore else { return false }
        examBestScore = score
        return true
    }

    func level(source: LevelSource, id: String) -> Level? {
        levels(for: source).first { $0.id == id }
    }

    /// Next campaign level after `id`, if any (samples/custom have no chain).
    func nextBuiltin(after id: String) -> Level? {
        ensureDeferredData()
        // Chain stays inside the level's own set, never crossing
        // into another family's levels.
        let sets = [builtinLevels, largeLevels]
        guard let chain = sets.first(where: { set in
            set.contains { $0.id == id }
        }) else { return nil }
        guard let i = chain.firstIndex(where: { $0.id == id }),
              i + 1 < chain.count else { return nil }
        return chain[i + 1]
    }

    // MARK: Records

    func record(levelId: String, vehicleId: String) -> BestRecord? {
        ensureDeferredData()
        return records["\(levelId)|\(vehicleId)"]
    }

    /// Store if better (fewer crashes, then fewer reversals).
    /// Returns true when this run set a new best.
    @discardableResult
    func saveRecord(levelId: String, vehicleId: String, candidate: BestRecord) -> Bool {
        let key = "\(levelId)|\(vehicleId)"
        if let old = records[key], !Scoring.isBetter(candidate, than: old) {
            // Never replace a higher parking score with a quicker low-value bay.
            guard levelId.hasPrefix("random-"), old.parkingPoints == candidate.parkingPoints,
                  old.crashes == candidate.crashes,
                  old.reversals == candidate.reversals, candidate.time < old.time else { return false }
        }
        records[key] = candidate
        if let data = try? JSONEncoder().encode(records) {
            defaults.set(data, forKey: Keys.records)
        }
        return true
    }

    private func loadRecords() {
        guard let data = defaults.data(forKey: Keys.records),
              let decoded = try? JSONDecoder().decode([String: BestRecord].self, from: data)
        else { return }
        records = decoded
    }

    // MARK: Catalogues (Bundle builtin.json / samples.json, each [Level])

    private func loadCatalogs() {
        builtinLevels = loadBundled("builtin")
        largeLevels = loadBundled("large")
        sampleLevels = loadBundled("samples")
        if builtinLevels.isEmpty || largeLevels.isEmpty || sampleLevels.isEmpty {
            catalogError = String(localized: "error.catalogMissing")
        }
    }

    private func loadBundled(_ name: String) -> [Level] {
        // Resources may land at the bundle root or under Levels/.
        let url = Bundle.main.url(forResource: name, withExtension: "json")
            ?? Bundle.main.url(forResource: name, withExtension: "json",
                               subdirectory: "Levels")
        guard let url, let data = try? Data(contentsOf: url),
              let levels = try? JSONDecoder().decode([Level].self, from: data)
        else { return [] }
        return levels
    }

    // MARK: Custom levels (Documents/custom-levels.json, [Level])

    private func storeLevel(_ level: Level) throws {
        ensureDeferredData()
        try levelStore.update { levels in
            if let i = levels.firstIndex(where: { $0.id == level.id }) {
                levels[i] = level
            } else {
                levels.append(level)
            }
        }
    }

    /// Import one level from file/pasted JSON. Throws a user-facing message.
    func importLevel(data: Data) throws -> Level {
        let level = try LevelCodec.decodeImported(data)
        // Validate against the level's own family reference vehicle;
        // the level then lands in that family's custom library.
        let problems = LevelCodec.validate(
            level: level,
            vehicle: Vehicles.byId(level.mapType.referenceVehicleId))
        if let first = problems.first {
            throw ImportError.invalid(first)
        }
        try storeLevel(level)
        return level
    }

    func deleteCustomLevel(id: String) throws {
        ensureDeferredData()
        try levelStore.update { levels in levels.removeAll { $0.id == id } }
        try clearEditorDraft(key: EditorLaunch.custom(levelId: id).draftKey)
    }

    /// Insert or replace a custom level (editor save). Returns the level
    /// as stored (updatedAt refreshed).
    @discardableResult
    func upsertCustomLevel(_ level: Level) throws -> Level {
        var stored = level
        stored.custom = true
        stored.updatedAt = LevelCodec.nowISO()
        if stored.createdAt == nil { stored.createdAt = stored.updatedAt }
        try storeLevel(stored)
        return stored
    }

    @discardableResult
    func duplicateCustomLevel(id: String) throws -> Level? {
        guard let source = level(source: .custom, id: id) else { return nil }
        let copy = LevelCodec.cloneForEditing(
            source, nameSuffix: String(localized: "editor.copySuffix"))
        return try upsertCustomLevel(copy)
    }

    // MARK: Editor drafts (Documents/editor-drafts.json, [key: EditorDraft])

    func editorDraft(for launch: EditorLaunch) -> EditorDraft? {
        ensureDeferredData()
        return draftStore.value[launch.draftKey]
    }

    func saveEditorDraft(_ draft: EditorDraft, for launch: EditorLaunch) throws {
        ensureDeferredData()
        let old = draftStore.value[launch.draftKey]
        if old?.level == draft.level && old?.selection == draft.selection { return }
        try draftStore.update { $0[launch.draftKey] = draft }
    }

    func clearEditorDraft(key: String) throws {
        ensureDeferredData()
        guard draftStore.value[key] != nil else { return }
        try draftStore.update { $0[key] = nil }
    }

    /// The level an editor session starts from: the autosaved draft when
    /// one exists, otherwise a fresh level / the custom level itself / a
    /// clone of a built-in or sample level.
    func editorInitialState(for launch: EditorLaunch) -> EditorState? {
        if let draft = editorDraft(for: launch) {
            return EditorState(draft: draft)
        }
        switch launch {
        case .new(let mapType):
            var level = LevelCodec.newCustomLevel(mapType: mapType)
            level.name = String(localized: "editor.defaultName")
            level.description = String(localized: "editor.defaultDescription")
            return EditorState(level: level)
        case .custom(let id):
            guard let level = level(source: .custom, id: id) else { return nil }
            return EditorState(level: level)
        case .copy(let source, let id):
            guard let level = level(source: source, id: id) else { return nil }
            return EditorState(level: LevelCodec.cloneForEditing(
                level, nameSuffix: String(localized: "editor.copySuffix")))
        }
    }

    /// Export to a temporary .json file for the share sheet.
    func exportFile(for level: Level) throws -> URL {
        let data = try LevelCodec.encodeExport(level)
        let safe = level.id.unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "-" }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(String(safe) + ".json")
        try data.write(to: url, options: .atomic)
        return url
    }

    enum ImportError: LocalizedError {
        case invalid(String)
        var errorDescription: String? {
            switch self {
            case .invalid(let message): return message
            }
        }
    }
}
