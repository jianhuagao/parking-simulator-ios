import SwiftUI
import UIKit

// Native level editor. All state mutations go through Core EditorState
// (undo/redo, snapping, hit testing, validation); this view owns only the
// camera, the active tool, transient gesture state and sheet presentation.
// Rendering reuses SceneRenderer so the editor looks exactly like the game.

enum EditorTool: String, CaseIterable, Identifiable {
    case select, pan, start, target
    case car, wall, cone, barrier, tree, hedge, post, curb, island
    case container, platform, shutter, shelf, tank
    case bayRow, bayColumn
    case eraser

    var id: String { rawValue }
    var itemType: String? {
        switch self {
        case .car, .wall, .cone, .barrier, .tree, .hedge, .post, .curb, .island,
             .container, .platform, .shutter, .shelf, .tank:
            return rawValue
        default:
            return nil
        }
    }
    var titleKey: LocalizedStringKey { LocalizedStringKey("editor.tool." + rawValue) }
    var systemImage: String {
        switch self {
        case .select: return "cursorarrow.click.2"
        case .pan: return "hand.draw.fill"
        case .start: return "car.fill"
        case .target: return "parkingsign.square.fill"
        case .car: return "car.side.fill"
        case .wall: return "rectangle.fill"
        case .cone: return "cone.fill"
        case .barrier: return "road.lanes"
        case .tree: return "tree.fill"
        case .hedge: return "leaf.fill"
        case .post: return "mappin.circle.fill"
        case .curb: return "rectangle.split.3x1.fill"
        case .island: return "mountain.2.fill"
        case .container: return "shippingbox.fill"
        case .platform: return "rectangle.stack.fill"
        case .shutter: return "door.garage.closed"
        case .shelf: return "archivebox.fill"
        case .tank: return "cylinder.fill"
        case .bayRow: return "car.2.fill"
        case .bayColumn: return "rectangle.split.1x2.fill"
        case .eraser: return "eraser.fill"
        }
    }
}

private enum EditorDragMode {
    case undecided, pan, move, rotate, done
}

struct EditorView: View {
    let launch: EditorLaunch
    @Bindable var appState: AppState

    @State private var editor: EditorState
    @State private var tool: EditorTool = .select
    @State private var centre: Vec2
    @State private var ppm: Double = 24
    @State private var fittedSize: CGSize = .zero

    @State private var dragMode: EditorDragMode = .undecided
    @State private var dragStartCentre: Vec2 = Vec2(x: 0, y: 0)
    @State private var grabOffset: Vec2 = Vec2(x: 0, y: 0)
    @State private var lastSnapCell: Vec2?
    @State private var pinchBasePPM: Double?
    @State private var pinchBaseCentre: Vec2?

    @State private var savedSnapshot: Level?
    @State private var restoredDraft: Bool
    @State private var confirmExitWithoutDraft = false
    @State private var draftBaseline: Level?
    @Environment(\.scenePhase) private var scenePhase
    @State private var autosaveTask: Task<Void, Never>?
    @State private var statusMessage: String?

    @State private var showLevelSettings = false
    @State private var showValidation = false
    @State private var showSaveConfirm = false
    @State private var showClearConfirm = false
    @State private var showDiscardConfirm = false
    @State private var exportItem: ExportItem?
    @State private var playLevel: Level?
    @State private var showInspector = true
    @State private var topExpanded = false
    @State private var insets = EdgeInsets()
    @Environment(\.dismiss) private var dismiss

    init(launch: EditorLaunch, appState: AppState) {
        self.launch = launch
        self.appState = appState
        let initial = appState.editorInitialState(for: launch)
            ?? EditorState(level: LevelCodec.newCustomLevel())
        _editor = State(initialValue: initial)
        _centre = State(initialValue: Vec2(
            x: initial.level.bounds.x + initial.level.bounds.w / 2,
            y: initial.level.bounds.y + initial.level.bounds.h / 2))
        _restoredDraft = State(initialValue: appState.editorDraft(for: launch) != nil)
        if appState.editorDraft(for: launch) == nil {
            _draftBaseline = State(initialValue: initial.level)
        }
        if case .custom(let id) = launch {
            _savedSnapshot = State(initialValue: appState.level(source: .custom, id: id))
        }
    }

    /// Reference vehicle for this map's family (validation, start
    /// marker size, playtest) — never the other garage's selection.
    private var editorVehicle: Vehicle {
        appState.vehicle(for: editor.level.mapType)
    }
    private var validation: (errors: [String], warnings: [String]) {
        editor.validation(vehicle: editorVehicle)
    }
    private var isDirty: Bool { savedSnapshot != editor.level }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            // iPhone editor is landscape-only, but entering does not
            // force rotation: portrait shows a prompt asking the user
            // to rotate the phone themselves.
            // iPad portrait is roomy enough to keep the stacked layout.
            let needsRotate = !landscape && geo.size.width < 700
            ZStack {
                canvas(size: geo.size)
                if needsRotate {
                    rotatePrompt
                } else {
                    editorChrome(size: geo.size, landscape: landscape)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height,
                   alignment: .topLeading)
            .clipped()
            .onAppear {
                insets = OrientationLock.safeAreaInsets
                fit(size: geo.size, force: fittedSize == .zero)
            }
            .onChange(of: geo.size) { _, size in
                insets = OrientationLock.safeAreaInsets
                // Keep the same world centre on rotation; refit only the
                // first time so the user's zoom survives.
                if fittedSize == .zero { fit(size: size, force: true) }
            }
        }
        .ignoresSafeArea()
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(true)
        .onChange(of: editor.level) { _, _ in scheduleAutosave() }
        .onChange(of: editor.snapToGrid) { _, _ in Haptics.shared.buttonTap() }
        .onChange(of: editor.snapAngle) { _, _ in Haptics.shared.buttonTap() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { flushDraft() }
        }
        .onDisappear {
            OrientationLock.unlock()
            autosaveTask?.cancel()
        }
        .confirmationDialog("storage.exitTitle", isPresented: $confirmExitWithoutDraft,
                            titleVisibility: .visible) {
            Button("storage.exitWithoutDraft", role: .destructive) { dismiss() }
            Button("common.cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showLevelSettings) { levelSettingsSheet }
        .sheet(isPresented: $showValidation) { validationSheet }
        .sheet(item: $exportItem) { item in ShareSheet(items: [item.url]) }
        .fullScreenCover(item: $playLevel) { level in
            GameView(level: level, source: .custom, appState: appState,
                     onExit: { playLevel = nil })
        }
        .confirmationDialog("editor.saveAnywayTitle", isPresented: $showSaveConfirm,
                            titleVisibility: .visible) {
            Button("editor.saveAnyway", role: .destructive) { save() }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text(String(format: String(localized: "editor.saveAnywayMessage"),
                        validation.errors.count))
        }
        .confirmationDialog("editor.clearTitle", isPresented: $showClearConfirm,
                            titleVisibility: .visible) {
            Button("editor.clear", role: .destructive) {
                editor.clearItems()
                Haptics.shared.editorTick()
            }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("editor.clearMessage")
        }
        .confirmationDialog("editor.discardDraftTitle", isPresented: $showDiscardConfirm,
                            titleVisibility: .visible) {
            Button("editor.discardDraft", role: .destructive) { discardDraft() }
            Button("common.cancel", role: .cancel) {}
        } message: {
            Text("editor.discardDraftMessage")
        }
    }

    // MARK: Canvas + camera

    private func canvas(size: CGSize) -> some View {
        Canvas(opaque: true) { context, canvasSize in
            let level = editor.level
            let snapshot = SceneSnapshot(
                level: level,
                scenario: ScenarioBuilder.build(level, vehicle: editorVehicle),
                vehicle: editorVehicle,
                carCentre: Vec2(x: level.start.x, y: level.start.y),
                carAngle: level.start.angle,
                targets: [TargetSpec(level.target)],
                editorMode: true,
                editorSelection: editor.selection)
            SceneRenderer.drawEditor(context: context, size: canvasSize,
                                     snapshot: snapshot, centre: centre, ppm: ppm)
        }
        .contentShape(.rect)
        .gesture(dragGesture(size: size))
        .simultaneousGesture(magnifyGesture(size: size))
        .accessibilityLabel("editor.canvas")
        .accessibilityHint("editor.canvasHint")
    }

    private func world(_ point: CGPoint, size: CGSize) -> Vec2 {
        Vec2(x: centre.x + Double(point.x - size.width / 2) / ppm,
             y: centre.y + Double(point.y - size.height / 2) / ppm)
    }

    private func screen(_ point: Vec2, size: CGSize) -> CGPoint {
        CGPoint(x: size.width / 2 + CGFloat((point.x - centre.x) * ppm),
                y: size.height / 2 + CGFloat((point.y - centre.y) * ppm))
    }

    private func fit(size: CGSize, force: Bool) {
        guard size.width > 0, size.height > 0 else { return }
        if !force, fittedSize == size { return }
        fittedSize = size
        let b = editor.level.bounds
        centre = Vec2(x: b.x + b.w / 2, y: b.y + b.h / 2)
        let fitPPM = min(Double(size.width) / (b.w + 2.2),
                         Double(size.height) / (b.h + 2.2))
        ppm = min(160, max(4, fitPPM))
    }

    private func zoom(by factor: Double) {
        ppm = min(160, max(4, ppm * factor))
    }

    // MARK: Gestures

    private func rotateHandleHit(_ point: CGPoint, size: CGSize) -> Bool {
        guard let frame = editor.selectionFrame(vehicle: editorVehicle)
        else { return false }
        let local = Vec2(x: 0, y: -(frame.height / 2 + 1.0))
        let c = cos(frame.angle), s = sin(frame.angle)
        let handle = Vec2(x: frame.centre.x + local.x * c - local.y * s,
                          y: frame.centre.y + local.x * s + local.y * c)
        let handleScreen = screen(handle, size: size)
        return hypot(Double(point.x - handleScreen.x),
                     Double(point.y - handleScreen.y))
            <= max(24, 0.45 * ppm)
    }

    private func dragGesture(size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if dragMode == .undecided {
                    beginDrag(value: value, size: size)
                }
                let point = world(value.location, size: size)
                switch dragMode {
                case .pan:
                    centre = Vec2(
                        x: dragStartCentre.x - Double(value.translation.width) / ppm,
                        y: dragStartCentre.y - Double(value.translation.height) / ppm)
                case .move:
                    let target = Vec2(x: point.x - grabOffset.x,
                                      y: point.y - grabOffset.y)
                    editor.moveSelection(to: target)
                    snapTick(at: target)
                case .rotate:
                    if let frame = editor.selectionFrame(vehicle: editorVehicle) {
                        let angle = atan2(point.y - frame.centre.y,
                                          point.x - frame.centre.x) + .pi / 2
                        editor.rotateSelection(to: angle)
                    }
                case .undecided, .done:
                    break
                }
            }
            .onEnded { _ in
                if dragMode == .move || dragMode == .rotate {
                    editor.endGesture()
                    Haptics.shared.editorTick()
                }
                dragMode = .undecided
                lastSnapCell = nil
            }
    }

    private func beginDrag(value: DragGesture.Value, size: CGSize) {
        let point = world(value.startLocation, size: size)
        dragStartCentre = centre
        if tool == .pan {
            dragMode = .pan
            return
        }
        if rotateHandleHit(value.startLocation, size: size) {
            editor.beginGesture()
            dragMode = .rotate
            return
        }
        if let type = tool.itemType {
            if editor.addItem(type: type, at: point) != nil {
                showInspector = true
                Haptics.shared.editorTick()
                statusMessage = nil
            } else {
                statusMessage = String(localized: "editor.itemLimit")
            }
            dragMode = .done // tool stays active for repeat placement
            return
        }
        if tool == .bayRow || tool == .bayColumn {
            let kind: EditorState.BayRowKind = tool == .bayRow ? .perpendicular : .parallel
            if editor.addBayRow(kind, at: point) != nil {
                showInspector = true
                Haptics.shared.editorTick()
                statusMessage = nil
            } else {
                statusMessage = String(localized: "editor.itemLimit")
            }
            dragMode = .done // tool stays active for repeat placement
            return
        }
        switch tool {
        case .eraser:
            if case .item(let id) = editor.selection(at: point,
                                                     vehicle: editorVehicle) {
                _ = editor.deleteItem(id: id)
                Haptics.shared.editorTick()
            }
            dragMode = .done
        case .start, .target:
            editor.selection = tool == .start ? .start : .target
            showInspector = true
            editor.beginGesture()
            grabOffset = Vec2(x: 0, y: 0)
            editor.moveSelection(to: point)
            dragMode = .move
        case .select:
            let hit = editor.selection(at: point, vehicle: editorVehicle)
            if hit == .none {
                editor.selection = .none
                dragMode = .pan
            } else {
                editor.selection = hit
                showInspector = true
                if let frame = editor.selectionFrame(vehicle: editorVehicle) {
                    grabOffset = Vec2(x: point.x - frame.centre.x,
                                      y: point.y - frame.centre.y)
                }
                editor.beginGesture()
                dragMode = .move
            }
        default:
            dragMode = .done
        }
    }

    private func snapTick(at point: Vec2) {
        guard editor.snapToGrid else { return }
        let cell = editor.snappedPoint(point)
        if cell != lastSnapCell {
            if lastSnapCell != nil { Haptics.shared.editorTick() }
            lastSnapCell = cell
        }
    }

    private func magnifyGesture(size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchBasePPM == nil {
                    pinchBasePPM = ppm
                    pinchBaseCentre = centre
                    // A second finger cancels any in-flight move/rotate.
                    if dragMode == .move || dragMode == .rotate {
                        editor.endGesture()
                    }
                    dragMode = .done
                }
                guard let basePPM = pinchBasePPM,
                      let baseCentre = pinchBaseCentre else { return }
                let anchor = CGPoint(x: value.startAnchor.x * size.width,
                                     y: value.startAnchor.y * size.height)
                let anchorWorld = Vec2(
                    x: baseCentre.x + Double(anchor.x - size.width / 2) / basePPM,
                    y: baseCentre.y + Double(anchor.y - size.height / 2) / basePPM)
                let newPPM = min(160, max(4, basePPM * Double(value.magnification)))
                ppm = newPPM
                centre = Vec2(
                    x: anchorWorld.x - Double(anchor.x - size.width / 2) / newPPM,
                    y: anchorWorld.y - Double(anchor.y - size.height / 2) / newPPM)
            }
            .onEnded { _ in
                pinchBasePPM = nil
                pinchBaseCentre = nil
            }
    }

    // MARK: Chrome

    /// All editor UI lives inside the safe area (canvas is full-bleed
    /// underneath): top cluster, draft banner, tool rail and inspector
    /// are padded by the live window insets so nothing sits under the
    /// Dynamic Island, status bar or home indicator.
    private func editorChrome(size: CGSize, landscape: Bool) -> some View {
        // Height reserved at the top so side panels never slide under
        // the top cluster / draft banner.
        let topReserve: CGFloat = (topExpanded ? 62 : 54)
            + (restoredDraft ? 58 : 0)
        return ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 10) {
                topCluster
                if restoredDraft { draftBanner }
                Spacer(minLength: 0)
                if !landscape {
                    if showInspector, editor.selection != .none {
                        inspector(landscape: false, size: size)
                    }
                    toolBar(vertical: false)
                }
            }
            .padding(.top, insets.top + 10)
            .padding(.bottom, insets.bottom + 10)
            .padding(.leading, insets.leading + 12)
            .padding(.trailing, insets.trailing + 12)
            .frame(width: size.width, height: size.height,
                   alignment: .topLeading)

            if landscape {
                HStack(alignment: .top, spacing: 0) {
                    toolBar(vertical: true)
                    Spacer(minLength: 0)
                    if showInspector, editor.selection != .none {
                        inspector(landscape: true, size: size)
                    }
                }
                .padding(.top, insets.top + 10 + topReserve)
                .padding(.bottom, insets.bottom + 10)
                .padding(.leading, insets.leading + 12)
                .padding(.trailing, insets.trailing + 12)
                .frame(width: size.width, height: size.height,
                       alignment: .topLeading)
            }
        }
    }

    /// Portrait on iPhone (rotation lock refused the forced landscape):
    /// a clear prompt instead of the old squeezed layout.
    private var rotatePrompt: some View {
        ZStack {
            Theme.asphaltDeep.opacity(0.92)
            VStack(spacing: 16) {
                Image(systemName: "iphone.gen3.radiowaves.left.and.right")
                    .font(.system(size: 52))
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text("editor.rotateTitle")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.paint)
                Text("editor.rotateHint")
                    .font(.subheadline)
                    .foregroundStyle(Theme.paintDim)
                    .multilineTextAlignment(.center)
                Button {
                    Haptics.shared.buttonTap()
                    requestExit()
                } label: {
                    Label("editor.back", systemImage: "chevron.backward")
                        .font(.headline)
                        .frame(minWidth: 160, minHeight: 50)
                        .contentShape(.rect)
                        .foregroundStyle(Theme.asphaltDeep)
                        .background(RoundedRectangle(cornerRadius: 16)
                            .fill(Theme.accent))
                }
                .buttonStyle(.plain)
                .glassPanel(cornerRadius: 16, interactive: true,
                            tint: Theme.accent)
            }
            .padding(28)
            .frame(maxWidth: 340)
            .glassPanel(cornerRadius: 28)
            .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // Collapsible top bar, same visual language as the game HUD:
    // collapsed is one 44pt glass round button; expanded shows back /
    // title / undo / redo / validation / play / save / more.
    @ViewBuilder
    private var topCluster: some View {
        if topExpanded {
            expandedTopBar
                .transition(.opacity.combined(with: .move(edge: .top)))
        } else {
            Button {
                Haptics.shared.buttonTap()
                withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                    topExpanded = true
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.paint)
                    .frame(width: 38, height: 38)
                    .glassPanel(cornerRadius: 19)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("a11y.expandTopBar")
            .transition(.opacity)
        }
    }

    private var expandedTopBar: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 2) {
                Button {
                    Haptics.shared.buttonTap()
                    requestExit()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 38, height: 38)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("editor.back")

                // No level name here (it squeezed into vertical
                // truncation); a dot marks unsaved changes.
                Circle()
                    .fill(isDirty ? Theme.accent : Theme.go)
                    .frame(width: 8, height: 8)
                    .accessibilityLabel(Text(verbatim: statusText))

                Spacer(minLength: 4)

                iconButton("arrow.uturn.backward", label: "editor.undo",
                           disabled: !editor.canUndo) { _ = editor.undo() }
                iconButton("arrow.uturn.forward", label: "editor.redo",
                           disabled: !editor.canRedo) { _ = editor.redo() }
                validationBadge
                iconButton("play.fill", label: "editor.play",
                           prominent: true) { play() }
                iconButton("checkmark", label: "editor.save") { saveTapped() }
                overflowMenu
                Button {
                    Haptics.shared.buttonTap()
                    withAnimation(.spring(duration: 0.35, bounce: 0.2)) {
                        topExpanded = false
                    }
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.subheadline.weight(.semibold))
                        .frame(width: 38, height: 38)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("a11y.collapseTopBar")
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .glassPanel(cornerRadius: 26)
        }
    }

    private var statusText: String {
        if let statusMessage { return statusMessage }
        let count = editor.level.items.count
        let meta = String(format: String(localized: "editor.meta"),
                          count, LevelCodec.maxItems)
        return isDirty
            ? "\(String(localized: "editor.unsaved")) · \(meta)"
            : "\(String(localized: "editor.saved")) · \(meta)"
    }

    private func iconButton(_ systemImage: String, label: LocalizedStringKey,
                            disabled: Bool = false, prominent: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button {
            Haptics.shared.buttonTap()
            action()
        } label: {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(width: 38, height: 38)
                .foregroundStyle(prominent ? Theme.asphaltDeep : Theme.paint)
                .background {
                    if prominent { Circle().fill(Theme.accent) }
                }
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .accessibilityLabel(label)
    }

    private var validationBadge: some View {
        let errors = validation.errors
        return Button {
            Haptics.shared.buttonTap()
            showValidation = true
        } label: {
            HStack(spacing: 4) {
                Image(systemName: errors.isEmpty
                      ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                if !errors.isEmpty {
                    Text(verbatim: String(errors.count))
                        .font(.subheadline.weight(.bold).monospacedDigit())
                }
            }
            .foregroundStyle(errors.isEmpty ? Theme.go : Theme.danger)
            .frame(minWidth: 38, minHeight: 38)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("editor.validation")
    }

    private var overflowMenu: some View {
        Menu {
            Button {
                Haptics.shared.buttonTap()
                showLevelSettings = true
            } label: {
                Label("editor.levelSettings", systemImage: "slider.horizontal.3")
            }
            Button {
                Haptics.shared.buttonTap()
                export()
            } label: {
                Label("custom.export", systemImage: "square.and.arrow.up")
            }
            Divider()
            Toggle(isOn: $editor.snapToGrid) {
                Label("editor.snapGrid", systemImage: "grid")
            }
            Toggle(isOn: $editor.snapAngle) {
                Label("editor.snapAngle", systemImage: "angle")
            }
            Button {
                Haptics.shared.buttonTap()
                fit(size: fittedSize, force: true)
            } label: {
                Label("editor.fit", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            Button {
                Haptics.shared.buttonTap()
                zoom(by: 1.25)
            } label: {
                Label("editor.zoomIn", systemImage: "plus.magnifyingglass")
            }
            Button {
                Haptics.shared.buttonTap()
                zoom(by: 0.8)
            } label: {
                Label("editor.zoomOut", systemImage: "minus.magnifyingglass")
            }
            Divider()
            Button(role: .destructive) {
                Haptics.shared.buttonTap()
                showClearConfirm = true
            } label: {
                Label("editor.clear", systemImage: "trash.fill")
            }
            if restoredDraft {
                Button(role: .destructive) {
                    Haptics.shared.buttonTap()
                    showDiscardConfirm = true
                } label: {
                    Label("editor.discardDraft", systemImage: "doc.badge.ellipsis")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle.fill")
                .font(.subheadline.weight(.semibold))
                .frame(width: 38, height: 38)
                .foregroundStyle(Theme.paint)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture().onEnded {
            Haptics.shared.buttonTap()
        })
        .accessibilityLabel("editor.more")
    }

    private var draftBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.badge.clock.fill")
                .foregroundStyle(Theme.accent)
            Text("editor.draftRestored")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.paint)
            Spacer()
            Button(role: .destructive) {
                Haptics.shared.buttonTap()
                showDiscardConfirm = true
            } label: {
                Text("editor.discardDraft")
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            Button {
                Haptics.shared.buttonTap()
                restoredDraft = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
                    .foregroundStyle(Theme.paintDim)
            }
            .accessibilityLabel("editor.dismissBanner")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: 460, alignment: .leading)
        .glassPanel(cornerRadius: 18)
    }

    private func toolBar(vertical: Bool) -> some View {
        ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
            Group {
                if vertical {
                    VStack(spacing: 8) { toolButtons }
                } else {
                    HStack(spacing: 8) { toolButtons }
                }
            }
            .padding(8)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: vertical ? 72 : nil, maxHeight: vertical ? nil : 80)
        .glassPanel(cornerRadius: 22)
    }

    @ViewBuilder
    private var toolButtons: some View {
        // Yard props (container/platform/…) only on large maps.
        ForEach(EditorTool.allCases.filter { candidate in
            editor.level.mapType == .large
                || ![.container, .platform, .shutter, .shelf, .tank]
                    .contains(candidate)
        }) { candidate in
            Button {
                tool = candidate
                Haptics.shared.buttonTap()
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: candidate.systemImage)
                        .font(.title3)
                    Text(candidate.titleKey)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(tool == candidate ? Theme.asphaltDeep : Theme.paint)
                .frame(width: 56, height: 56)
                .background {
                    if tool == candidate {
                        RoundedRectangle(cornerRadius: 16).fill(Theme.accent)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(candidate.titleKey)
            .accessibilityAddTraits(tool == candidate ? .isSelected : [])
        }
    }

    // MARK: Inspector

    private func inspector(landscape: Bool, size: CGSize) -> some View {
        // Landscape: capped at 320pt / 38% of width so the canvas keeps
        // the majority of the screen; scrolls internally, compact rows.
        let width = landscape ? min(320, size.width * 0.38) : nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(inspectorTitleKey)
                        .font(.headline)
                        .foregroundStyle(Theme.paint)
                    Spacer()
                    Button {
                        Haptics.shared.buttonTap()
                        showInspector = false
                    } label: {
                        Image(systemName: "chevron.down.circle.fill")
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .contentShape(.rect)
                            .foregroundStyle(Theme.paintDim)
                    }
                    .accessibilityLabel("editor.hideInspector")
                }
                inspectorFields
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)
            .padding(.bottom, 14)
        }
        .scrollIndicators(.hidden)
        .frame(width: width, alignment: .topLeading)
        .frame(maxWidth: landscape ? nil : .infinity,
               maxHeight: landscape ? nil : 300)
        .glassPanel(cornerRadius: 22)
    }

    private var inspectorTitleKey: LocalizedStringKey {
        switch editor.selection {
        case .start: return "editor.tool.start"
        case .target: return "editor.tool.target"
        case .item:
            if let type = editor.selectedItem?.type {
                return LocalizedStringKey("editor.tool." + type)
            }
            return "editor.inspector"
        case .none:
            return "editor.inspector"
        }
    }

    @ViewBuilder
    private var inspectorFields: some View {
        switch editor.selection {
        case .start:
            numberRow("editor.x", value: binding(
                get: { editor.level.start.x },
                set: { v in editor.updateStart { $0.x = v } }), range: -20...(editor.level.bounds.w + 20))
            numberRow("editor.y", value: binding(
                get: { editor.level.start.y },
                set: { v in editor.updateStart { $0.y = v } }), range: -20...(editor.level.bounds.h + 20))
            angleRow(value: binding(
                get: { editor.level.start.angle * Geometry.rad2deg },
                set: { v in editor.updateStart { $0.angle = v * Geometry.deg2rad } }))
            rotateButtons
        case .target:
            numberRow("editor.x", value: binding(
                get: { editor.level.target.x },
                set: { v in editor.updateTarget { $0.x = v } }), range: -20...(editor.level.bounds.w + 20))
            numberRow("editor.y", value: binding(
                get: { editor.level.target.y },
                set: { v in editor.updateTarget { $0.y = v } }), range: -20...(editor.level.bounds.h + 20))
            angleRow(value: binding(
                get: { editor.level.target.angle * Geometry.rad2deg },
                set: { v in
                    let delta = v - editor.level.target.angle * Geometry.rad2deg
                    editor.rotateSelection(
                        to: editor.level.target.angle + delta * Geometry.deg2rad)
                }))
            numberRow("editor.heading", value: binding(
                get: { (editor.level.target.headings.first ?? 0) * Geometry.rad2deg },
                set: { editor.setTargetHeading(degrees: $0) }), range: -180...180)
            numberRow("editor.width", value: binding(
                get: { editor.level.target.w },
                set: { v in editor.updateTarget { $0.w = v } }), range: 1...LevelCodec.targetMax(editor.level.mapType))
            numberRow("editor.height", value: binding(
                get: { editor.level.target.h },
                set: { v in editor.updateTarget { $0.h = v } }), range: 1...LevelCodec.targetMax(editor.level.mapType))
            rotateButtons
        case .item:
            if let item = editor.selectedItem {
                numberRow("editor.x", value: binding(
                    get: { editor.selectedItem?.x ?? item.x },
                    set: { v in editor.updateSelectedItem { $0.x = v } }), range: -20...(editor.level.bounds.w + 20))
                numberRow("editor.y", value: binding(
                    get: { editor.selectedItem?.y ?? item.y },
                    set: { v in editor.updateSelectedItem { $0.y = v } }), range: -20...(editor.level.bounds.h + 20))
                angleRow(value: binding(
                    get: { (editor.selectedItem?.angle ?? 0) * Geometry.rad2deg },
                    set: { v in editor.updateSelectedItem { $0.angle = v * Geometry.deg2rad } }))
                numberRow("editor.width", value: binding(
                    get: { editor.selectedItem?.w ?? item.w },
                    set: { v in editor.updateSelectedItem { $0.w = v } }), range: 0.1...60)
                numberRow("editor.height", value: binding(
                    get: { editor.selectedItem?.h ?? item.h },
                    set: { v in editor.updateSelectedItem { $0.h = v } }), range: 0.1...60)
                if ["car", "wall", "cone", "barrier", "hedge", "bay"].contains(item.type) {
                    colorRow(hex: binding(
                        get: { editor.selectedItem?.color ?? item.color ?? "#1565c0" },
                        set: { v in editor.updateSelectedItem { $0.color = v } }))
                }
                Text(item.type == "bay" ? "editor.painted"
                     : ItemDefs.isSolid(item.type) ? "editor.solid" : "editor.drivable")
                    .font(.caption)
                    .foregroundStyle(Theme.paintDim)
                HStack(spacing: 10) {
                    inspectorButton("editor.duplicate", systemImage: "plus.square.on.square") {
                        _ = editor.duplicateSelection()
                    }
                    inspectorButton("editor.delete", systemImage: "trash.fill",
                                    destructive: true) {
                        _ = editor.deleteSelection()
                    }
                }
                rotateButtons
            }
        case .none:
            EmptyView()
        }
    }

    private var rotateButtons: some View {
        HStack(spacing: 8) {
            ForEach([-15.0, -1.0, 1.0, 15.0], id: \.self) { delta in
                Button {
                    if let frame = editor.selectionFrame(vehicle: editorVehicle) {
                        editor.rotateSelection(
                            to: frame.angle + delta * Geometry.deg2rad)
                        Haptics.shared.buttonTap()
                    }
                } label: {
                    Text(verbatim: delta > 0 ? "+\(Int(delta))°" : "\(Int(delta))°")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .contentShape(.rect)
                        .foregroundStyle(Theme.paint)
                }
                .buttonStyle(.plain)
                .glassPanel(cornerRadius: 12, interactive: true)
            }
        }
    }

    private func inspectorButton(_ titleKey: LocalizedStringKey,
                                 systemImage: String,
                                 destructive: Bool = false,
                                 action: @escaping () -> Void) -> some View {
        Button {
            Haptics.shared.buttonTap()
            action()
        } label: {
            Label(titleKey, systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.rect)
                .foregroundStyle(destructive ? Theme.danger : Theme.paint)
        }
        .buttonStyle(.plain)
        .glassPanel(cornerRadius: 14, interactive: true)
    }

    private func binding<Value>(get: @escaping @MainActor @Sendable () -> Value,
                                set: @escaping @MainActor @Sendable (Value) -> Void) -> Binding<Value> {
        Binding(get: get, set: set)
    }

    private func numberRow(_ titleKey: LocalizedStringKey,
                           value: Binding<Double>,
                           range: ClosedRange<Double>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .center) {
                Text(titleKey)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.paint)
                Spacer()
                TextField("", value: value,
                          format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(Theme.paint)
                    .frame(width: 76)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 32)
                    .background(RoundedRectangle(cornerRadius: 9)
                        .fill(Theme.card))
            }
            Slider(value: value, in: range) { editing in
                if editing { editor.beginGesture() } else { editor.endGesture() }
            }
            .tint(Theme.accent)
            .frame(height: 28)
        }
    }

    private func angleRow(value: Binding<Double>) -> some View {
        numberRow("editor.angle", value: value, range: -180...180)
    }

    private func colorRow(hex: Binding<String>) -> some View {
        let color = Binding<Color>(
            get: { Theme.color(hex: hex.wrappedValue) ?? Theme.accent },
            set: { newColor in
                if let converted = Self.hexString(newColor) {
                    hex.wrappedValue = converted
                }
            })
        return HStack {
            Text("editor.colour")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.paint)
            Spacer()
            ColorPicker("", selection: color, supportsOpacity: false)
                .labelsHidden()
                .frame(minWidth: 44, minHeight: 44)
        }
    }

    static func hexString(_ color: Color) -> String? {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        else { return nil }
        return String(format: "#%02x%02x%02x",
                      UInt32((r * 255).rounded()), UInt32((g * 255).rounded()),
                      UInt32((b * 255).rounded()))
    }

    // MARK: Sheets

    private var levelSettingsSheet: some View {
        NavigationStack {
            Form {
                Section("editor.levelSettings") {
                    TextField("editor.name", text: binding(
                        get: { editor.level.name },
                        set: { editor.updateLevelProperties(name: $0) }))
                    TextField("editor.description", text: binding(
                        get: { editor.level.description },
                        set: { editor.updateLevelProperties(description: $0) }),
                              axis: .vertical)
                        .lineLimit(2...4)
                    Stepper(value: binding(
                        get: { editor.level.par },
                        set: { editor.updateLevelProperties(par: $0) }),
                            in: 0...20) {
                        Text(String(format: String(localized: "editor.par"),
                                    editor.level.par))
                    }
                }
                Section("editor.map") {
                    Stepper(value: binding(
                        get: { editor.level.bounds.w },
                        set: { editor.updateLevelProperties(mapWidth: $0) }),
                            in: LevelCodec.mapLimits(editor.level.mapType).minW...LevelCodec.mapLimits(editor.level.mapType).maxW, step: 1) {
                        Text(String(format: String(localized: "editor.mapWidth"),
                                    editor.level.bounds.w))
                    }
                    Stepper(value: binding(
                        get: { editor.level.bounds.h },
                        set: { editor.updateLevelProperties(mapHeight: $0) }),
                            in: LevelCodec.mapLimits(editor.level.mapType).minH...LevelCodec.mapLimits(editor.level.mapType).maxH, step: 1) {
                        Text(String(format: String(localized: "editor.mapHeight"),
                                    editor.level.bounds.h))
                    }
                    colorRow(hex: binding(
                        get: { editor.level.background ?? "#474b52" },
                        set: { editor.updateLevelProperties(background: $0) }))
                }
                Section {
                    Button("editor.fit") {
                        Haptics.shared.buttonTap()
                        showLevelSettings = false
                        fit(size: fittedSize, force: true)
                    }
                }
            }
            .onChange(of: editor.level.par) { _, _ in
                Haptics.shared.buttonTap()
            }
            .onChange(of: editor.level.bounds.w) { _, _ in
                Haptics.shared.buttonTap()
            }
            .onChange(of: editor.level.bounds.h) { _, _ in
                Haptics.shared.buttonTap()
            }
            .navigationTitle("editor.levelSettings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") {
                        Haptics.shared.buttonTap()
                        showLevelSettings = false
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var validationSheet: some View {
        let report = validation
        return NavigationStack {
            List {
                if report.errors.isEmpty, report.warnings.isEmpty {
                    Label("editor.validationOK", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.go)
                }
                if !report.errors.isEmpty {
                    Section("editor.errors") {
                        ForEach(Array(report.errors.enumerated()), id: \.offset) { _, message in
                            Label(message, systemImage: "xmark.octagon.fill")
                                .foregroundStyle(Theme.danger)
                        }
                    }
                }
                if !report.warnings.isEmpty {
                    Section("editor.warnings") {
                        ForEach(Array(report.warnings.enumerated()), id: \.offset) { _, message in
                            Label(message, systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
            }
            .navigationTitle("editor.validation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("common.done") {
                        Haptics.shared.buttonTap()
                        showValidation = false
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Actions

    private func scheduleAutosave() {
        // Cancel first, even when undo just returned to the saved state.
        autosaveTask?.cancel()
        if !isDirty || editor.level == draftBaseline {
            flushDraft()
            return
        }
        autosaveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            flushDraft()
        }
    }

    @discardableResult
    private func flushDraft(showError: Bool = true) -> Bool {
        autosaveTask?.cancel()
        autosaveTask = nil
        do {
            if isDirty && editor.level != draftBaseline {
                try appState.saveEditorDraft(editor.draft, for: launch)
            } else {
                try appState.clearEditorDraft(key: launch.draftKey)
            }
            return true
        } catch {
            if showError { appState.storageError = error.localizedDescription }
            return false
        }
    }

    private func requestExit() {
        if flushDraft(showError: false) { dismiss() }
        else { confirmExitWithoutDraft = true }
    }

    private func saveTapped() {
        if validation.errors.isEmpty {
            save()
        } else {
            showSaveConfirm = true
        }
    }

    private func save() {
        let stored: Level
        do { stored = try appState.upsertCustomLevel(editor.level) }
        catch { appState.storageError = error.localizedDescription; return }
        editor.markSaved(stored)
        savedSnapshot = stored
        draftBaseline = nil
        guard flushDraft() else { return }
        restoredDraft = false
        statusMessage = validation.warnings.isEmpty
            ? nil
            : String(format: String(localized: "editor.savedWithWarnings"),
                     validation.warnings.count)
        Haptics.shared.success()
    }

    private func play() {
        guard validation.errors.isEmpty else {
            Haptics.shared.editorTick()
            showValidation = true
            return
        }
        var level = editor.level
        level.custom = true
        playLevel = level
    }

    private func export() {
        do {
            exportItem = ExportItem(url: try appState.exportFile(for: editor.level))
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func discardDraft() {
        autosaveTask?.cancel()
        do { try appState.clearEditorDraft(key: launch.draftKey) }
        catch { appState.storageError = error.localizedDescription; return }
        restoredDraft = false
        if let fresh = appState.editorInitialState(for: launch) {
            editor = fresh
            draftBaseline = fresh.level
            if case .custom = launch { savedSnapshot = fresh.level }
            else { savedSnapshot = nil }
            fit(size: fittedSize, force: true)
        }
    }
}
