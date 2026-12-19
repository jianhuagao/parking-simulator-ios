import SwiftUI

struct MainMenuView: View {
    @Bindable var appState: AppState
    @Environment(\.dynamicTypeSize) private var textSize

    private var vehicle: Vehicle { appState.vehicle }
    private var campaign: [Level] {
        appState.currentClass == .large ? appState.largeLevels : appState.builtinLevels
    }

    var body: some View {
        ZStack {
            AsphaltBackground()
            GeometryReader { geo in
                let wide = geo.size.width >= 670 && !textSize.isAccessibilitySize
                ScrollView {
                    VStack(spacing: 20) {
                        header
                        if wide {
                            HStack(alignment: .top, spacing: 20) {
                                driving
                                modes
                            }
                        } else {
                            driving
                            modes
                        }
                        if let error = appState.catalogError {
                            Label(error, systemImage: "exclamationmark.triangle.fill")
                                .font(.footnote)
                                .foregroundStyle(Theme.accent)
                        }
                        footer
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 18)
                    .frame(maxWidth: wide ? 960 : 560)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: appState.vehicle.id) {
            // Prewarm level thumbnails while the user sits on the home
            // screen: first entry into level select used to pay every
            // visible card's scene draw + tinted-sprite generation +
            // sprite decode inside the navigation transition. One
            // thumbnail per frame-ish slice, after a short delay so the
            // home screen's own first frames stay clean; cancelled when
            // leaving home or switching vehicle.
            // Let the home screen paint first, then pay the
            // deferred catalogue/audio load, then prewarm.
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            appState.ensureDeferredData()
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            ThumbnailCache.shared.prewarmSprites(vehicle: appState.vehicle)
            let worldLevels = appState.campaignLevels
                + (appState.currentClass == .car
                   ? appState.sampleLevels : [])
                + appState.customLevels(for: appState.currentClass)
            // Only the first screenful of cards needs to be warm;
            // rendering every level back-to-back at 16 ms slices
            // itself hitched the home screen on cold start.
            for level in worldLevels.prefix(12) {
                guard !Task.isCancelled else { return }
                ThumbnailCache.shared.render(
                    level: level, vehicle: appState.vehicle)
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "parkingsign.square.fill")
                .font(.system(size: 40, weight: .bold))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text("app.title")
                .font(.system(.largeTitle, design: .rounded, weight: .black))
                .foregroundStyle(Theme.paint)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Button {
                Haptics.shared.buttonTap()
                appState.path.append(.settings)
            } label: {
                Image(systemName: "gearshape")
                    .font(.title3.weight(.semibold))
                    .frame(width: 46, height: 46)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassPanel(cornerRadius: 23, interactive: true)
            .accessibilityLabel("menu.settings")
        }
    }

    private var driving: some View {
        VStack(spacing: 12) {
            Button {
                Haptics.shared.buttonTap()
                appState.path.append(.garage)
            } label: {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(appState.currentClass == .large ? "menu.largeBadge" : "menu.currentVehicle")
                            .foregroundStyle(Theme.paintDim)
                        Spacer()
                        HStack(spacing: 4) {
                            Text("menu.garage")
                            Image(systemName: "chevron.forward").font(.caption2.bold())
                        }
                        .foregroundStyle(Theme.accent)
                    }
                    .font(.subheadline.weight(.semibold))
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: vehicle.label)
                                .font(.title3.bold())
                                .foregroundStyle(Theme.paint)
                            Text(verbatim: String(format: "%.2f × %.2f m", vehicle.length, vehicle.width))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(Theme.paintDim)
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 0)
                        CarSpriteView(vehicleId: vehicle.id)
                            .frame(width: 64, height: 126)
                            .rotationEffect(.degrees(90))
                            .frame(width: 126, height: 66)
                            .shadow(color: .black.opacity(0.5), radius: 5, y: 4)
                            .accessibilityHidden(true)
                    }
                }
                .multilineTextAlignment(.leading)
                .padding(18)
                .frame(maxWidth: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .background(RoundedRectangle(cornerRadius: 24).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.cardStroke))
            .accessibilityHint("a11y.openGarage")
            campaignButton
        }
        .frame(maxWidth: .infinity)
    }

    private var campaignButton: some View {
        let completed = campaign.filter { appState.record(levelId: $0.id, vehicleId: vehicle.id) != nil }.count
        return Button {
            Haptics.shared.buttonTap()
            appState.path.append(.levels)
        } label: {
            VStack(spacing: 11) {
                HStack(spacing: 10) {
                    Label("menu.campaign", systemImage: "flag.checkered")
                        .font(.title3.bold())
                    Spacer(minLength: 0)
                    if !campaign.isEmpty {
                        Text(verbatim: String(format: String(localized: "menu.progress"), completed, campaign.count))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }
                    Image(systemName: "arrow.right").font(.headline.bold())
                }
                ProgressView(value: Double(completed), total: Double(max(1, campaign.count)))
                    .tint(Theme.asphaltDeep)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Theme.asphaltDeep)
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .background(Theme.accent, in: .rect(cornerRadius: 20))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var modes: some View {
        VStack(spacing: 12) {
            let layout = textSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                challenge("menu.random", icon: "dice.fill",
                          detail: String(format: String(localized: "menu.clears"), appState.randomClears)) {
                    appState.path.append(.challenges)
                }
                if appState.currentClass == .car {
                    challenge("menu.exam", icon: "checkmark.seal.fill",
                              detail: appState.examBestScore > 0
                                ? String(format: String(localized: "menu.highScore"), appState.examBestScore)
                                : String(localized: "menu.examPractice")) {
                        appState.startExam()
                    }
                }
            }
            VStack(spacing: 0) {
                libraryRow("lot.title", icon: "parkingsign.circle.fill", route: .parkingLots)
                Divider().padding(.leading, 54)
                libraryRow("menu.custom", icon: "square.stack", route: .customLevels)
                Divider().padding(.leading, 54)
                libraryRow("menu.editor", icon: "pencil.and.ruler", route: .editor(.new(appState.currentClass)))
            }
            .background(Theme.card, in: .rect(cornerRadius: 20))
        }
        .frame(maxWidth: .infinity)
    }

    private func challenge(_ title: LocalizedStringKey, icon: String, detail: String,
                           action: @escaping () -> Void) -> some View {
        Button {
            Haptics.shared.buttonTap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                    .padding(.bottom, 5)
                Text(title).font(.headline)
                Text(verbatim: detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Theme.paintDim)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassPanel(cornerRadius: 20, interactive: true)
    }

    private func libraryRow(_ title: LocalizedStringKey, icon: String, route: Route) -> some View {
        Button {
            Haptics.shared.buttonTap()
            appState.path.append(route)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 24)
                Text(title).font(.body.weight(.semibold))
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.caption.bold()).foregroundStyle(Theme.paintDim)
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 54)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack {
            Text("app.tagline").font(.caption)
            Spacer()
            if let url = URL(string: "https://github.com/jianhuagao/parking-simulator-ios") {
                Link(destination: url) {
                    HStack(spacing: 5) {
                        GitHubMark().fill(style: FillStyle(eoFill: true)).frame(width: 16, height: 16)
                        Text(verbatim: "GitHub").font(.caption.bold())
                    }
                    .frame(minHeight: 44)
                }
                .accessibilityLabel("a11y.githubRepo")
            }
        }
        .foregroundStyle(Theme.paintDim)
    }
}
