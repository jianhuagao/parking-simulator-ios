import SwiftUI

enum ChallengeText {
    static func tier(_ tier: ChallengeTier) -> String {
        NSLocalizedString("challenge.tier.\(tier.rawValue)", comment: "")
    }

    static func goal(_ index: Int, total: Int, entry: Target.Entry?) -> String {
        let action = entry == .reverse ? String(localized: "challenge.reverse")
                                       : String(localized: "challenge.forward")
        return "\(index + 1)/\(total)  ·  " + action
    }
}

extension ChallengeSeed {
    var title: String {
        let group = vehicle.vehicleClass == .large ? "yard" : "scene"
        let name = NSLocalizedString("challenge.\(group).\(scene.rawValue)", comment: "")
        return name + " · " + ChallengeText.tier(tier)
    }
}

struct ChallengeHub: View {
    @Bindable var appState: AppState
    @State private var code = ""
    @State private var favourites = false
    @FocusState private var typing: Bool

    private var history: ChallengeHistory { appState.challenge }
    private var seeds: [ChallengeSeed] {
        (favourites ? history.favourites : history.recent).compactMap { ChallengeSeed(code: $0) }
    }

    var body: some View {
        MenuScreen(titleKey: "menu.random") {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    launchCard
                    codeField
                    if code.isEmpty {
                        Picker("menu.random", selection: $favourites) {
                            Text("challenge.recent").tag(false)
                            Text("challenge.favourites").tag(true)
                        }
                        .pickerStyle(.segmented)
                        if seeds.isEmpty {
                            Text(favourites ? LocalizedStringKey("challenge.noFavourites") :
                                 LocalizedStringKey("challenge.empty"))
                                .font(.subheadline)
                                .foregroundStyle(Theme.paintDim)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        ForEach(seeds) { row($0) }
                    } else if let seed = ChallengeSeed(code: code) {
                        row(seed)
                    } else {
                        Text("challenge.invalid").font(.footnote).foregroundStyle(Theme.accent)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear { appState.ensureDeferredData() }
    }

    private var launchCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(appState.vehicle.label, systemImage: appState.currentClass == .car
                      ? "car.fill" : "bus.fill")
                    .font(.headline)
                Spacer()
                Label(String(format: String(localized: "challenge.streak"),
                             history.streak, history.best), systemImage: "flame.fill")
                    .foregroundStyle(Theme.accent)
                    .font(.subheadline.bold())
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            Picker("challenge.difficulty", selection: $appState.challenge.tier) {
                ForEach(ChallengeTier.allCases, id: \.self) { tier in
                    Text(verbatim: ChallengeText.tier(tier)).tag(tier)
                }
            }
            .pickerStyle(.segmented)
            Text(verbatim: NSLocalizedString("challenge.detail.\(history.tier.rawValue)", comment: ""))
                .font(.subheadline).foregroundStyle(Theme.paint)
                .fixedSize(horizontal: false, vertical: true)
            Toggle(isOn: $appState.challenge.unaided) {
                Label("challenge.unaided", systemImage: "medal")
                    .font(.subheadline.weight(.medium))
            }
            .tint(Theme.go)
            if history.unaided {
                Text("challenge.medal").font(.footnote).foregroundStyle(Theme.paintDim)
            }
            Button {
                typing = false
                appState.startRandomChallenge()
            } label: {
                Label("challenge.start", systemImage: "dice.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.asphaltDeep)
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.glassProminent)
            Text("challenge.rules")
                .font(.caption).foregroundStyle(Theme.paintDim)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .glassPanel(cornerRadius: 24)
    }

    private var codeField: some View {
        HStack(spacing: 10) {
            Image(systemName: "number").foregroundStyle(Theme.accent)
            TextField("challenge.code", text: $code)
                .textInputAutocapitalization(.characters)
                .keyboardType(.asciiCapable)
                .autocorrectionDisabled()
                .font(.system(.subheadline, design: .monospaced))
                .focused($typing)
            if !code.isEmpty {
                Button { code = ""; typing = false } label: {
                    Image(systemName: "xmark.circle.fill")
                }
            } else {
                PasteButton(payloadType: String.self) { strings in code = strings.first ?? "" }
                    .labelStyle(.iconOnly)
                    .buttonBorderShape(.circle)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
        .glassPanel(cornerRadius: 18)
    }

    private func row(_ seed: ChallengeSeed) -> some View {
        let key = "random-" + seed.code + "|" + seed.vehicleID
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    typing = false
                    appState.startRandomChallenge(seed: seed)
                } label: {
                    HStack {
                        Image(systemName: "play.circle.fill")
                            .font(.title).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: seed.title).font(.headline)
                            Text(verbatim: seed.vehicle.label)
                                .font(.caption).foregroundStyle(Theme.paintDim)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                SeedActions(seed: seed, appState: appState)
            }
            Text(verbatim: seed.code).font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled).foregroundStyle(Theme.paintDim)
            if let record = appState.records[key] {
                HStack {
                    Label("\(record.stars)/3", systemImage: "star.fill").foregroundStyle(Theme.accent)
                    Text(verbatim: Format.time(record.time))
                    if history.medals.contains(key) {
                        Image(systemName: "medal.fill").foregroundStyle(Theme.accent)
                    }
                }.font(.caption.bold())
            }
            if seed.vehicleID != appState.vehicle.id, seed.vehicle.vehicleClass == appState.currentClass {
                Button {
                    typing = false
                    appState.startRandomChallenge(seed: seed, swap: true)
                } label: {
                    Label(String(format: String(localized: "challenge.swap"), appState.vehicle.label),
                          systemImage: "arrow.triangle.2.circlepath")
                }.font(.footnote.bold())
                let alternate = "random-" + seed.code + "|" + appState.vehicle.id
                if let result = appState.records[alternate] {
                    HStack {
                        Label("\(result.stars)/3", systemImage: "star.fill").foregroundStyle(Theme.accent)
                        Text(verbatim: Format.time(result.time))
                        if history.medals.contains(alternate) { Image(systemName: "medal.fill") }
                    }.font(.caption.bold())
                } else {
                    Text("challenge.swapHint").font(.caption).foregroundStyle(Theme.paintDim)
                }
            }
        }
        .padding(16)
        .background(Theme.card, in: .rect(cornerRadius: 18))
    }
}

struct SeedActions: View {
    let seed: ChallengeSeed
    @Bindable var appState: AppState
    @State private var copied = false

    var body: some View {
        let saved = appState.challenge.favourites.contains(seed.code)
        HStack(spacing: 2) {
            Button {
                appState.challenge.favourite(seed.code)
            } label: {
                Image(systemName: saved ? "bookmark.fill" : "bookmark")
                    .frame(width: 38, height: 42)
            }
            .accessibilityLabel(Text("challenge.favourites"))
            Button {
                UIPasteboard.general.string = seed.code
                copied = true
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .frame(width: 38, height: 42)
            }
            .accessibilityLabel(Text("challenge.copy"))
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.4))
                if !Task.isCancelled { copied = false }
            }
            ShareLink(item: seed.code) {
                Image(systemName: "square.and.arrow.up").frame(width: 38, height: 42)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.accent)
    }
}
