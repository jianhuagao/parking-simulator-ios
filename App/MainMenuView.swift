import SwiftUI

struct MainMenuView: View {
    @Bindable var appState: AppState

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
            .safeAreaPadding(.horizontal)
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "parkingsign.circle.fill")
                .font(.system(size: 54))
                .foregroundStyle(Theme.accent)
                .accessibilityHidden(true)
            Text("app.title")
                .font(.system(size: 44, weight: .black, design: .rounded))
                .foregroundStyle(Theme.paint)
                .multilineTextAlignment(.center)
            Text("app.subtitle")
                .font(.headline)
                .foregroundStyle(Theme.paintDim)
        }
        .padding(.top, 18)
    }

    private var vehicleChip: some View {
        Button {
            Haptics.shared.uiTap()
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
        VStack(spacing: 14) {
            MenuButton(titleKey: "menu.campaign", subtitleKey: "menu.campaignSubtitle",
                       systemImage: "flag.checkered", prominent: true) {
                go(.levels)
            }
            MenuButton(titleKey: "menu.custom", subtitleKey: "menu.customSubtitle",
                       systemImage: "square.and.pencil") {
                go(.customLevels)
            }
            MenuButton(titleKey: "menu.editor", subtitleKey: "menu.editorSubtitle",
                       systemImage: "hammer.fill") {
                go(.editor(.new))
            }
            MenuButton(titleKey: "menu.garage", subtitleKey: "menu.garageSubtitle",
                       systemImage: "car.2.fill") {
                go(.garage)
            }
            MenuButton(titleKey: "menu.settings", subtitleKey: "menu.settingsSubtitle",
                       systemImage: "gearshape.fill") {
                go(.settings)
            }
        }
    }

    private func go(_ route: Route) {
        Haptics.shared.enabled = appState.hapticsEnabled
        Haptics.shared.uiTap()
        appState.path.append(route)
    }
}
