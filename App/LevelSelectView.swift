import SwiftUI

/// Campaign grid: Canvas thumbnails, stars and best record for the
/// currently selected vehicle, plus sample levels and the custom entry.
struct LevelSelectView: View {
    @Bindable var appState: AppState
    /// Follows the selected vehicle: pick a bus in the garage and
    /// this grid becomes the large-vehicle campaign.
    private var mapType: VehicleClass { appState.currentClass }
    private var vehicle: Vehicle { appState.vehicle }
    private var campaignLevels: [Level] { appState.campaignLevels }

    private let columns = [GridItem(.adaptive(minimum: 168, maximum: 260), spacing: 16)]

    var body: some View {
        MenuScreen(titleKey: "menu.campaign") {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    vehicleBanner
                    section(titleKey: mapType == .large ? "levels.largeCampaign" : "levels.campaign",
                            levels: campaignLevels, source: .builtin)
                    if mapType == .car, !appState.sampleLevels.isEmpty {
                        section(titleKey: "levels.samples", levels: appState.sampleLevels,
                                source: .sample)
                    }
                    customEntry
                }
                .padding(18)
                .frame(maxWidth: 900)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var vehicleBanner: some View {
        Button {
            Haptics.shared.buttonTap()
            appState.path.append(.garage)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: mapType == .large ? "bus.fill" : "car.fill").foregroundStyle(Theme.accent)
                Text(String(format: String(localized: "levels.recordsFor"),
                            vehicle.label))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.paint)
                Spacer()
                Text("levels.changeVehicle")
                    .font(.subheadline)
                    .foregroundStyle(Theme.accent)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassPanel(cornerRadius: 16, interactive: true)
    }

    private func section(titleKey: LocalizedStringKey, levels: [Level],
                         source: LevelSource) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(titleKey)
                .font(.title2.weight(.bold))
                .foregroundStyle(Theme.paint)
            if levels.isEmpty {
                Text("levels.empty")
                    .font(.subheadline)
                    .foregroundStyle(Theme.paintDim)
            } else {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(levels, id: \.id) { level in
                        LevelCard(level: level, vehicle: vehicle,
                                  record: appState.record(levelId: level.id,
                                                          vehicleId: vehicle.id)) {
                            appState.path.append(.game(source: source, levelId: level.id))
                        }
                        .contextMenu {
                            Button {
                                Haptics.shared.buttonTap()
                                appState.path.append(.game(source: source, levelId: level.id))
                            } label: {
                                Label("custom.play", systemImage: "play.fill")
                            }
                            Button {
                                Haptics.shared.buttonTap()
                                appState.path.append(
                                    .editor(.copy(source: source, levelId: level.id)))
                            } label: {
                                Label("editor.copyAndEdit", systemImage: "hammer.fill")
                            }
                        }
                    }
                }
            }
        }
    }

    private var customEntry: some View {
        MenuButton(titleKey: "menu.custom", subtitleKey: "levels.customSubtitle",
                   systemImage: "square.and.pencil") {
            appState.path.append(.customLevels)
        }
    }
}

/// One level card; shared by campaign, samples and the custom list.
struct LevelCard: View {
    let level: Level
    let vehicle: Vehicle
    var record: BestRecord?
    var action: () -> Void

    var body: some View {
        Button {
            Haptics.shared.buttonTap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                LevelThumbnail(level: level, vehicle: vehicle)
                    .aspectRatio(4 / 3, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(Theme.cardStroke, lineWidth: 1)
                    )
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: level.name)
                        .font(.headline)
                        .foregroundStyle(Theme.paint)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                    StarsView(stars: record?.stars ?? 0)
                }
                Text(verbatim: level.description)
                    .font(.caption)
                    .foregroundStyle(Theme.paintDim)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        if let record {
                            Label(Format.time(record.time), systemImage: "timer")
                            Label(String(record.crashes), systemImage: "car.side.fill")
                        } else {
                            Label("levels.notPlayed", systemImage: "play.circle")
                        }
                    }
                    Text(String(format: String(localized: "levels.par"), level.par))
                        .foregroundStyle(Theme.paintDim)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.paint.opacity(0.85))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(RoundedRectangle(cornerRadius: 22).fill(Theme.card))
        .glassPanel(cornerRadius: 22, interactive: true)
        .accessibilityElement(children: .combine)
        .accessibilityHint("a11y.playLevel")
    }
}
