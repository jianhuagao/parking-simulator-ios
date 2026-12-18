import SwiftUI

/// Racing-game style garage: horizontally snapping cards (centred),
/// big sprite, spec sheet. Portrait cards stack vertically; landscape
/// cards put the sprite left and specs/button right so nothing clips.
/// One garage for every vehicle, grouped 普通车 / 大型车 by the
/// segmented switch at the top; tapping a card (or its select
/// button) makes it the current vehicle — and its class decides
/// which campaign / random / custom world the home menu opens.
struct GarageView: View {
    @Bindable var appState: AppState
    @State private var group: VehicleClass = .car
    private var vehicles: [Vehicle] { Vehicles.all(in: group) }
    private var selectedId: String { appState.vehicle.id }
    @State private var focusedId: String?

    var body: some View {
        MenuScreen(titleKey: "menu.garage") {
            GeometryReader { geo in
                let landscape = geo.size.width > geo.size.height
                // Card narrower than the screen with symmetric content
                // margins: viewAligned then snaps each card to centre.
                // Height is what's left after hint + page dots + spacing
                // inside the safe area, so landscape cards never clip
                // their title or select button (the old height-96
                // overflowed a ~375pt landscape screen).
                let availW = geo.size.width
                    - geo.safeAreaInsets.leading - geo.safeAreaInsets.trailing
                let availH = geo.size.height
                    - geo.safeAreaInsets.top - geo.safeAreaInsets.bottom
                let cardWidth = min(availW - 44, landscape ? 720 : 560)
                let sideMargin = max(22, (geo.size.width - cardWidth) / 2)
                // Landscape: no hint row; card takes everything below
                // the nav bar except page dots, so nothing clips.
                // Portrait keeps the original hint + dots chrome.
                let chrome: CGFloat = 30 + 18 + 24
                let cardHeight = landscape
                    ? max(180, geo.size.height - geo.safeAreaInsets.top
                          - geo.safeAreaInsets.bottom - 86 - 44)
                    : min(620, max(400, availH - chrome - 16 - 52))
                VStack(spacing: landscape ? 8 : 12) {
                    groupSwitch
                    if !landscape {
                        Text("garage.hint")
                            .font(.subheadline)
                            .foregroundStyle(Theme.paintDim)
                            .frame(height: 30)
                    }

                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 18) {
                            ForEach(vehicles, id: \.id) { vehicle in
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
                        .frame(height: landscape ? 14 : 18)
                }
                .frame(width: geo.size.width, height: geo.size.height,
                       alignment: .top)
            }
        }
        .onAppear {
            group = appState.currentClass
            focusedId = selectedId
        }
        .onChange(of: group) { _, newGroup in
            // Land on the selected vehicle when its group opens,
            // otherwise on that group's first card.
            focusedId = appState.currentClass == newGroup
                ? selectedId : vehicles.first?.id
        }
    }

    /// 普通车 / 大型车 group switch. Switching only browses; the
    /// world changes when a vehicle in the group is selected.
    private var groupSwitch: some View {
        Picker("garage.group", selection: Binding(
            get: { group },
            set: { newGroup in
                if newGroup != group { Haptics.shared.buttonTap() }
                group = newGroup
            })) {
            Text("garage.groupCar").tag(VehicleClass.car)
            Text("garage.groupLarge").tag(VehicleClass.large)
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 420)
        .padding(.horizontal, 22)
        .frame(height: 36)
    }

    private var pageDots: some View {
        HStack(spacing: 6) {
            ForEach(vehicles, id: \.id) { vehicle in
                Circle()
                    .fill(vehicle.id == (focusedId ?? selectedId)
                          ? Theme.accent : Theme.paint.opacity(0.30))
                    .frame(width: 7, height: 7)
            }
        }
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func vehicleCard(_ vehicle: Vehicle, landscape: Bool) -> some View {
        let selected = vehicle.id == selectedId
        Group {
            if landscape {
                HStack(spacing: 18) {
                    vehicleSprite(vehicle)
                        .frame(maxWidth: 260, maxHeight: .infinity)
                        .shadow(color: .black.opacity(0.45), radius: 16, y: 10)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 10) {
                        cardHeader(vehicle, selected: selected, compact: true)
                        specGrid(vehicle, compact: true)
                        Spacer(minLength: 0)
                        selectButton(vehicle, selected: selected, compact: true)
                    }
                }
            } else {
                VStack(spacing: 14) {
                    cardHeader(vehicle, selected: selected)
                    vehicleSprite(vehicle)
                        .frame(maxHeight: 300)
                        .shadow(color: .black.opacity(0.45), radius: 16, y: 10)
                        .accessibilityHidden(true)
                    specGrid(vehicle)
                    Spacer(minLength: 0)
                    selectButton(vehicle, selected: selected)
                }
            }
        }
        .padding(landscape ? 16 : 20)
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
        .contentShape(.rect)
        .onTapGesture { if !selected { select(vehicle) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: "\(vehicle.label), \(vehicle.ref)"))
    }

    /// Outfit card art: tractor over trailer, straight and joined
    /// at the hitch (sprites nose-up, trailer below the tractor).
    @ViewBuilder
    private func vehicleSprite(_ vehicle: Vehicle) -> some View {
        if let trailer = vehicle.trailer {
            let total = vehicle.totalLength
            VStack(spacing: vehicle.id == "semi" ? -26 : 2) {
                CarSpriteView(vehicleId: vehicle.spriteId)
                    .frame(maxHeight: 340 * vehicle.length / total)
                CarSpriteView(vehicleId: trailer.spriteId)
                    .frame(maxHeight: 340 * trailer.spriteLength / total)
                    // Semi box over tractor rear at 92%, same as
                    // in-game, so tyres don't paste over the box.
                    .opacity(vehicle.id == "semi" ? 0.92 : 1)
            }
        } else {
            CarSpriteView(vehicleId: vehicle.spriteId)
        }
    }

    private func cardHeader(_ vehicle: Vehicle, selected: Bool,
                            compact: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: vehicle.label)
                    .font(compact ? .title2.weight(.bold)
                                  : .title.weight(.bold))
                    .foregroundStyle(Theme.paint)
                Text(verbatim: vehicle.ref)
                    .font(compact ? .caption : .subheadline)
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

    private func selectButton(_ vehicle: Vehicle, selected: Bool,
                              compact: Bool = false) -> some View {
        Button {
            select(vehicle)
        } label: {
            Text(selected ? "garage.current" : "garage.select")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: compact ? 44 : 52)
                .contentShape(.rect)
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

    private func specGrid(_ vehicle: Vehicle, compact: Bool = false) -> some View {
        Grid(horizontalSpacing: 12, verticalSpacing: compact ? 8 : 10) {
            GridRow {
                spec(label: "garage.length", value: Format.metres(vehicle.totalLength), compact: compact)
                spec(label: "garage.width", value: Format.metres(vehicle.width), compact: compact)
            }
            GridRow {
                spec(label: "garage.wheelbase", value: Format.metres(vehicle.wheelbase), compact: compact)
                spec(label: "garage.maxSteer",
                     value: String(format: "%.0f°", vehicle.maxSteerDeg),
                     compact: compact)
            }
        }
    }

    private func spec(label: LocalizedStringKey, value: String,
                      compact: Bool = false) -> some View {
        VStack(spacing: 2) {
            Text(verbatim: value)
                .font(compact ? .headline.weight(.bold).monospacedDigit()
                              : .title3.weight(.bold).monospacedDigit())
                .foregroundStyle(Theme.paint)
            Text(label)
                .font(.caption)
                .foregroundStyle(Theme.paintDim)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, compact ? 6 : 10)
        .background(RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.22)))
    }

    private func select(_ vehicle: Vehicle) {
        appState.selectVehicle(vehicle)
        focusedId = vehicle.id
        Haptics.shared.buttonTap()
    }
}
