import SwiftUI

struct MainMenuView: View {
    @Bindable var appState: AppState
    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            AsphaltBackground()
            ScrollView {
                VStack(spacing: 22) {
                    header
                    vehicleChip
                    menuButtons
                    if let error = appState.catalogError {
                        Label(error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.accent)
                            .multilineTextAlignment(.center)
                    }
                    Text("app.tagline")
                        .font(.footnote)
                        .foregroundStyle(Theme.paintDim)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 28)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            githubButtonRow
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
                   && !appState.vehicle.isArticulated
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

    /// Top-right GitHub link: Octocat mark + label in a glass pill,
    /// inside the safe area, clear of the centred header.
    private var githubButton: some View {
        Button {
            Haptics.shared.buttonTap()
            if let url = URL(string: "https://github.com/jianhuagao/parking-simulator-ios") {
                openURL(url)
            }
        } label: {
            HStack(spacing: 7) {
                GitHubMark()
                    .fill(Theme.paint, style: FillStyle(eoFill: true))
                    .frame(width: 22, height: 22)
                Text(verbatim: "GitHub")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.paint)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassPanel(cornerRadius: 22, interactive: true)
        .accessibilityLabel("a11y.githubRepo")
    }

    private var githubButtonRow: some View {
        // Spacers (not a full-screen frame) so only the pill itself
        // intercepts touches; the menu underneath stays tappable.
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Spacer()
                githubButton
            }
            Spacer()
        }
        .padding(.top, 4)
        .padding(.trailing, 16)
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "parkingsign.circle.fill")
                .font(.system(size: 54))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            HStack(alignment: .center, spacing: 10) {
                Text("app.title")
                    .font(.system(size: 44, weight: .black, design: .rounded))
                    .foregroundStyle(Theme.paint)
                    .multilineTextAlignment(.center)
                if appState.currentClass == .large {
                    // World badge: the selected vehicle is a large
                    // one, so campaign/random/custom are the
                    // large-vehicle set. Amber pill, same accent
                    // language as the selected-vehicle chip.
                    Label("menu.largeBadge", systemImage: "bus.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Theme.asphaltDeep)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.accent))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.35), value: appState.currentClass)
            Text("app.subtitle")
                .font(.headline)
                .foregroundStyle(Theme.paintDim)
        }
        .padding(.top, 18)
    }

    private var vehicleChip: some View {
        Button {
            Haptics.shared.buttonTap()
            appState.path.append(.garage)
        } label: {
            HStack(spacing: 14) {
                CarSpriteView(vehicleId: appState.vehicle.id)
                    .frame(width: 52, height: 76)
                    .rotationEffect(.degrees(90))
                    .frame(width: 84, height: 56)
                    .clipped()
                VStack(alignment: .leading, spacing: 2) {
                    Text("menu.currentVehicle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.paintDim)
                    Text(verbatim: "\(appState.vehicle.label) · \(appState.vehicle.ref)")
                        .font(.headline)
                        .foregroundStyle(Theme.paint)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.forward")
                    .foregroundStyle(Theme.paintDim)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .glassPanel(cornerRadius: 20, interactive: true)
        .accessibilityHint("a11y.openGarage")
    }

    private var menuButtons: some View {
        // Every entry follows the selected vehicle's class; the
        // exam is car-only, so it simply isn't there in the large
        // world (the stack closes up, nothing jumps sideways).
        VStack(spacing: 14) {
            MenuButton(titleKey: "menu.campaign",
                       systemImage: "flag.checkered", prominent: true, minHeight: 56) {
                go(.levels)
            }
            MenuButton(titleKey: "menu.random",
                       systemImage: "dice.fill", minHeight: 56) {
                appState.startRandomChallenge()
            }
            if appState.currentClass == .car, !appState.vehicle.isArticulated {
                MenuButton(titleKey: "menu.exam",
                           systemImage: "checkmark.seal.fill", minHeight: 56) {
                    appState.startExam()
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            MenuButton(titleKey: "menu.custom",
                       systemImage: "square.and.pencil", minHeight: 56) {
                go(.customLevels)
            }
            MenuButton(titleKey: "menu.editor",
                       systemImage: "hammer.fill", minHeight: 56) {
                go(.editor(.new(appState.currentClass)))
            }
            MenuButton(titleKey: "menu.garage",
                       systemImage: "car.2.fill", minHeight: 56) {
                go(.garage)
            }
            MenuButton(titleKey: "menu.settings",
                       systemImage: "gearshape.fill", minHeight: 56) {
                go(.settings)
            }
        }
        .animation(.spring(duration: 0.35), value: appState.currentClass)
    }

    private func go(_ route: Route) {
        // MenuButton already fired the button haptic.
        appState.path.append(route)
    }
}
