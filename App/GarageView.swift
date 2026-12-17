import SwiftUI

/// Racing-game style garage: horizontally snapping cards (centred),
/// big sprite, spec sheet. Portrait cards stack vertically; landscape
/// cards put the sprite left and specs/button right so nothing clips.
/// Tapping a card (or its select button) makes it the current vehicle.
struct GarageView: View {
    @Bindable var appState: AppState
    @State private var focusedId: String?

    var body: some View {
        MenuScreen(titleKey: "menu.garage") {
            GeometryReader { geo in
                let landscape = geo.size.width > geo.size.height
                // Card narrower than the screen with symmetric content
                // margins: viewAligned then snaps each card to centre.
                let cardWidth = min(geo.size.width - 44,
                                    landscape ? 720 : 560)
                let sideMargin = max(22, (geo.size.width - cardWidth) / 2)
                let cardHeight = landscape
                    ? max(230, geo.size.height - 96)
                    : min(620, max(430, geo.size.height - 110))
                VStack(spacing: 12) {
                    Text("garage.hint")
                        .font(.subheadline)
                        .foregroundStyle(Theme.paintDim)
                        .padding(.top, 8)

                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 18) {
                            ForEach(Vehicles.all, id: \.id) { vehicle in
                                vehicleCard(vehicle, landscape: landscape)
                                    .frame(width: cardWidth, height: cardHeight)
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .contentMargins(.horizontal, sideMargin, for: .scrollContent)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $focusedId, anchor: .center)
                    .scrollIndicators(.hidden)

                    pageDots
                }
                .frame(width: geo.size.width, height: geo.size.height,
                       alignment: .top)
            }
        }
        .onAppear { focusedId = appState.selectedVehicleId }
    }

    private var pageDots: some View {
        HStack(spacing: 6) {
            ForEach(Vehicles.all, id: \.id) { vehicle in
                Circle()
                    .fill(vehicle.id == (focusedId ?? appState.selectedVehicleId)
                          ? Theme.accent : Theme.paint.opacity(0.30))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func vehicleCard(_ vehicle: Vehicle, landscape: Bool) -> some View {
        let selected = vehicle.id == appState.selectedVehicleId
        Group {
            if landscape {
                HStack(spacing: 20) {
                    CarSpriteView(vehicleId: vehicle.id)
                        .frame(maxWidth: 300, maxHeight: .infinity)
                        .shadow(color: .black.opacity(0.45), radius: 16, y: 10)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 14) {
                        cardHeader(vehicle, selected: selected)
                        specGrid(vehicle)
                        Spacer(minLength: 0)
                        selectButton(vehicle, selected: selected)
                    }
                }
            } else {
                VStack(spacing: 14) {
                    cardHeader(vehicle, selected: selected)
                    CarSpriteView(vehicleId: vehicle.id)
                        .frame(maxHeight: 300)
                        .shadow(color: .black.opacity(0.45), radius: 16, y: 10)
                        .accessibilityHidden(true)
                    specGrid(vehicle)
                    Spacer(minLength: 0)
                    selectButton(vehicle, selected: selected)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 28)
                .fill(Theme.card)
                .overlay(
                    RoundedRectangle(cornerRadius: 28)
                        .strokeBorder(selected ? Theme.accent : Theme.cardStroke,
                                      lineWidth: selected ? 2.5 : 1)
                )
        )
        .glassPanel(cornerRadius: 28, tint: selected ? Theme.accent : nil)
        .onTapGesture { if !selected { select(vehicle) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "\(vehicle.label), \(vehicle.ref)"))
    }

    private func cardHeader(_ vehicle: Vehicle, selected: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: vehicle.label)
                    .font(.title.weight(.bold))
                    .foregroundStyle(Theme.paint)
                Text(verbatim: vehicle.ref)
                    .font(.subheadline)
                    .foregroundStyle(Theme.paintDim)
            }
            Spacer()
            if selected {
                Label("garage.selected", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Theme.asphaltDeep)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(Theme.accent))
            }
        }
    }

    private func selectButton(_ vehicle: Vehicle, selected: Bool) -> some View {
        Button {
            select(vehicle)
        } label: {
            Text(selected ? "garage.current" : "garage.select")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .foregroundStyle(selected ? Theme.paintDim : Theme.asphaltDeep)
                .background {
                    if !selected {
                        RoundedRectangle(cornerRadius: 16).fill(Theme.accent)
                    }
                }
        }
        .buttonStyle(.plain)
        .glassPanel(cornerRadius: 16, interactive: true, tint: selected ? nil : Theme.accent)
        .disabled(selected)
    }

    private func specGrid(_ vehicle: Vehicle) -> some View {
        Grid(horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                spec(label: "garage.length", value: Format.metres(vehicle.length))
                spec(label: "garage.width", value: Format.metres(vehicle.width))
            }
            GridRow {
                spec(label: "garage.wheelbase", value: Format.metres(vehicle.wheelbase))
                spec(label: "garage.maxSteer",
                     value: String(format: "%.0f°", vehicle.maxSteerDeg))
            }
        }
    }

    private func spec(label: LocalizedStringKey, value: String) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value)
                .font(.title3.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.paint)
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.paintDim)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.22)))
    }

    private func select(_ vehicle: Vehicle) {
        appState.selectedVehicleId = vehicle.id
        focusedId = vehicle.id
        Haptics.shared.enabled = appState.hapticsEnabled
        Haptics.shared.success()
    }
}
