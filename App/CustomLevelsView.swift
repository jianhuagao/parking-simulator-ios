import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Custom level library: create/edit in the native editor, import
/// (file / pasted JSON), export via share sheet, duplicate, delete, play.
struct CustomLevelsView: View {
    @Bindable var appState: AppState
    /// Library follows the selected vehicle's class; imports still
    /// land in their own family's library by file mapType.
    private var mapType: VehicleClass { appState.currentClass }
    private var levels: [Level] { appState.customLevels(for: mapType) }
    private var vehicle: Vehicle { appState.vehicle }
    @State private var showImporter = false
    @State private var showPaste = false
    @State private var pasteText = ""
    @State private var exportItem: ExportItem?
    @State private var errorMessage: String?
    @State private var pasteError: String?
    @State private var pendingDelete: Level?

    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 260), spacing: 16)]

    var body: some View {
        MenuScreen(titleKey: "menu.custom") {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    importButtons
                    createEditorButton
                    if levels.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(levels, id: \.id) { level in
                                customCard(level)
                            }
                        }
                    }
                }
                .padding(18)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
        }
        .fileImporter(isPresented: $showImporter,
                      allowedContentTypes: [.json, .plainText]) { result in
            switch result {
            case .success(let url):
                importFromFile(url)
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .sheet(isPresented: $showPaste) { pasteSheet }
        .sheet(item: $exportItem) { item in
            ShareSheet(items: [item.url])
        }
        .alert("menu.custom", isPresented: errorBinding) {
            Button("common.ok", role: .cancel) { errorMessage = nil }
        } message: {
            Text(verbatim: errorMessage ?? "")
        }
        .confirmationDialog("custom.deleteTitle", isPresented: deleteBinding,
                            titleVisibility: .visible) {
            Button("custom.delete", role: .destructive) {
                Haptics.shared.buttonTap()
                if let level = pendingDelete {
                    do { try appState.deleteCustomLevel(id: level.id) }
                    catch { errorMessage = error.localizedDescription }
                }
                pendingDelete = nil
            }
            Button("common.cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text(verbatim: pendingDelete?.name ?? "")
        }
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } })
    }

    private var deleteBinding: Binding<Bool> {
        Binding(get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } })
    }

    // MARK: Sections

    private var importButtons: some View {
        HStack(spacing: 14) {
            actionButton(titleKey: "custom.importFile", systemImage: "folder.fill") {
                showImporter = true
            }
            actionButton(titleKey: "custom.pasteJSON", systemImage: "doc.on.clipboard.fill") {
                pasteText = ""
                showPaste = true
            }
        }
    }

    private func actionButton(titleKey: LocalizedStringKey, systemImage: String,
                              action: @escaping () -> Void) -> some View {
        Button {
            Haptics.shared.buttonTap()
            action()
        } label: {
            Label(titleKey, systemImage: systemImage)
                .font(.headline)
                .foregroundStyle(Theme.paint)
                .frame(maxWidth: .infinity, minHeight: 56)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassPanel(cornerRadius: 18, interactive: true, tint: Theme.accent)
    }

    private var createEditorButton: some View {
        Button {
            Haptics.shared.buttonTap()
            appState.path.append(.editor(.new(mapType)))
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "hammer.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.asphaltDeep)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(Theme.accent))
                VStack(alignment: .leading, spacing: 3) {
                    Text("custom.editorTitle")
                        .font(.headline)
                        .foregroundStyle(Theme.paint)
                    Text("custom.editorSubtitle")
                        .font(.subheadline)
                        .foregroundStyle(Theme.paintDim)
                }
                Spacer()
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
            }
            .padding(16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 20).fill(Theme.card))
        .glassPanel(cornerRadius: 20, interactive: true, tint: Theme.accent)
        .accessibilityHint("editor.createHint")
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "tray.fill")
                .font(.largeTitle)
                .foregroundStyle(Theme.paintDim)
            Text("custom.emptyTitle")
                .font(.headline)
                .foregroundStyle(Theme.paint)
            Text("custom.emptyHint")
                .font(.subheadline)
                .foregroundStyle(Theme.paintDim)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    private func customCard(_ level: Level) -> some View {
        LevelCard(level: level, vehicle: vehicle,
                  record: appState.record(levelId: level.id,
                                          vehicleId: vehicle.id)) {
            appState.path.append(.game(source: .custom, levelId: level.id))
        }
        .contextMenu {
            Button {
                Haptics.shared.buttonTap()
                appState.path.append(.game(source: .custom, levelId: level.id))
            } label: {
                Label("custom.play", systemImage: "play.fill")
            }
            Button {
                Haptics.shared.buttonTap()
                appState.path.append(.editor(.custom(levelId: level.id)))
            } label: {
                Label("editor.edit", systemImage: "hammer.fill")
            }
            Button {
                duplicate(level)
            } label: {
                Label("editor.duplicate", systemImage: "plus.square.on.square")
            }
            Button {
                Haptics.shared.buttonTap()
                export(level)
            } label: {
                Label("custom.export", systemImage: "square.and.arrow.up")
            }
            Button(role: .destructive) {
                Haptics.shared.buttonTap()
                pendingDelete = level
            } label: {
                Label("custom.delete", systemImage: "trash.fill")
            }
        }
        .overlay(alignment: .topTrailing) {
            Menu {
                Button {
                    Haptics.shared.buttonTap()
                    appState.path.append(.editor(.custom(levelId: level.id)))
                } label: {
                    Label("editor.edit", systemImage: "hammer.fill")
                }
                Button {
                    duplicate(level)
                } label: {
                    Label("editor.duplicate", systemImage: "plus.square.on.square")
                }
                Button {
                    Haptics.shared.buttonTap()
                    export(level)
                } label: {
                    Label("custom.export", systemImage: "square.and.arrow.up")
                }
                Button(role: .destructive) {
                    Haptics.shared.buttonTap()
                    pendingDelete = level
                } label: {
                    Label("custom.delete", systemImage: "trash.fill")
                }
            } label: {
                Image(systemName: "ellipsis.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.paint)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .simultaneousGesture(TapGesture().onEnded {
                Haptics.shared.buttonTap()
            })
            .accessibilityLabel("a11y.levelActions")
        }
    }

    private var pasteSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("custom.pasteHint")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let pasteError {
                    Text(verbatim: pasteError).font(.footnote).foregroundStyle(Theme.danger)
                        .lineLimit(3)
                }
                TextEditor(text: $pasteText)
                    .onChange(of: pasteText) { _, _ in pasteError = nil }
                    .font(.system(.footnote, design: .monospaced))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)
                    )
            }
            .padding(18)
            .navigationTitle("custom.pasteJSON")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("common.cancel") {
                        Haptics.shared.buttonTap()
                        showPaste = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("custom.import") {
                        importFromPaste()
                    }
                    .disabled(pasteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: Actions

    private func duplicate(_ level: Level) {
        do {
            if try appState.duplicateCustomLevel(id: level.id) != nil {
                Haptics.shared.success()
            }
        } catch { errorMessage = error.localizedDescription }
    }

    private func importFromFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            let data = try file.read(upToCount: LevelCodec.maxImportLength + 1) ?? Data()
            let imported = try appState.importLevel(data: data)
            Haptics.shared.success()
            if imported.mapType != mapType {
                errorMessage = String(localized: "custom.importedOtherType")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func importFromPaste() {
        do {
            let imported = try appState.importLevel(data: Data(pasteText.utf8))
            pasteError = nil
            showPaste = false
            Haptics.shared.success()
            if imported.mapType != mapType {
                errorMessage = String(localized: "custom.importedOtherType")
            }
        } catch {
            pasteError = error.localizedDescription
        }
    }

    private func export(_ level: Level) {
        do {
            exportItem = ExportItem(url: try appState.exportFile(for: level))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct ExportItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

struct ShareSheet: UIViewControllerRepresentable {
    var items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items,
                                                  applicationActivities: nil)
        // iPad presents as a popover and needs an anchor.
        if let popover = controller.popoverPresentationController {
            popover.sourceView = controller.view
            popover.sourceRect = CGRect(x: controller.view.bounds.midX,
                                        y: controller.view.bounds.midY,
                                        width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
