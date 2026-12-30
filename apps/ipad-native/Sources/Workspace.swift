import SwiftUI
import WebRTC

private enum Page: Int, CaseIterable {
    case home, pair, settings
    var title: String {
        switch self {
        case .home: return localized("Accueil", "Home")
        case .pair: return localized("Jumelage", "Pairing")
        case .settings: return localized("Réglages", "Settings")
        }
    }
    var symbol: String { ["display", "plus.circle", "slider.horizontal.3"][rawValue] }
}

/// The screens reached from Settings and from the home tiles.
private enum SettingRoute: Hashable, CaseIterable {
    case connection, ring, pencil, session, latency

    var title: String {
        switch self {
        case .connection: return localized("Connexion", "Connection")
        case .ring: return localized("Roue des outils", "Tool wheel")
        case .pencil: return "Apple Pencil"
        case .session: return localized("Session et affichage", "Session and display")
        case .latency: return localized("Latence", "Latency")
        }
    }
    var symbol: String {
        switch self {
        case .connection: return "cable.connector"
        case .ring: return "circle.grid.cross"
        case .pencil: return "applepencil"
        case .session: return "display"
        case .latency: return "waveform.path.ecg"
        }
    }
}

struct Workspace: View {
    @EnvironmentObject private var model: ClientModel
    @AppStorage("language") private var language = "fr"
    @State private var page = Page.home
    @State private var path: [SettingRoute] = []
    /// The remote screen can be left for the home screen while the session stays open.
    @State private var showingScreen = true

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                Backdrop()
                switch page {
                case .home:
                    HomeView(paused: model.inSession && showingScreen,
                             addComputer: { page = .pair },
                             resume: { showingScreen = true },
                             open: { path = [$0] })
                case .pair: PairView()
                case .settings: SettingsView { path = [$0] }
                }
            }
            .id(language)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: SettingRoute.self) { route in
                SubPage(route: route) { path = [] }
            }
        }
        .safeAreaInset(edge: .bottom) { tabs }
        .background(Color.black)
        .environment(\.locale, Locale(identifier: language))
        .tint(.white)
        .onReceive(NotificationCenter.default.publisher(for: WheelStore.changed)) { _ in model.sendRing() }
        .onChange(of: model.pending) { _, value in if value != nil { path = []; page = .pair } }
        .onChange(of: model.inSession) { _, value in
            if value {
                showingScreen = true
                path = []
                page = .home
            }
        }
        .fullScreenCover(isPresented: Binding(get: { model.inSession && showingScreen }, set: { _ in })) {
            SessionScreen { showingScreen = false }.environmentObject(model)
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(Page.allCases, id: \.self) { item in
                Button {
                    path = []
                    page = item
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol).font(.title3)
                        Text(item.title).font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(page == item ? Color.white : Theme.muted)
                    .background(page == item ? Color.white.opacity(0.13) : .clear, in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }
        .padding(6).glass(Capsule()).frame(maxWidth: 420).padding(.horizontal).padding(.bottom, 8)
    }
}

private struct PageTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 40, weight: .bold)).tracking(-1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct SubPage: View {
    let route: SettingRoute
    let back: () -> Void

    var body: some View {
        ZStack {
            Backdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Button(action: back) {
                        Image(systemName: "chevron.left").font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .surface(22)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(localized("Retour", "Back"))
                    PageTitle(text: route.title)
                    content
                }
                .frame(maxWidth: route == .ring ? 1100 : 820)
                .frame(maxWidth: .infinity)
                .padding(24)
            }
        }
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder private var content: some View {
        switch route {
        case .connection: ConnectionSettings()
        case .ring:
            RingOpeningSettings()
            RingSettings()
        case .pencil: PencilSettings()
        case .session: SessionSettings()
        case .latency: LatencyView()
        }
    }
}

private struct HomeView: View {
    @EnvironmentObject private var model: ClientModel
    @EnvironmentObject private var cable: CableBridge
    let paused: Bool
    let addComputer: () -> Void
    let resume: () -> Void
    let open: (SettingRoute) -> Void
    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 14)]

    var body: some View {
        ScrollView {
            ZStack(alignment: .top) {
                AsciiSky(paused: paused).frame(height: 500)
                VStack(alignment: .leading, spacing: 18) {
                    Text("Vision Pro")
                        .font(.system(size: 76, weight: .bold)).tracking(-3)
                        .minimumScaleFactor(0.6).lineLimit(1)
                        .shadow(color: .black, radius: 24)
                        .frame(maxWidth: .infinity, minHeight: 280)
                        .accessibilityAddTraits(.isHeader)
                    if let error = model.error { errorCard(error) }
                    connectionCard
                    if !model.computers.isEmpty {
                        heading(localized("Mes PC", "My PCs"))
                        LazyVGrid(columns: columns, spacing: 14) {
                            ForEach(model.computers) { computer($0) }
                        }
                    }
                    Button(action: addComputer) {
                        Label(localized("Ajouter un PC", "Add a PC"), systemImage: "plus")
                            .font(.headline).padding(.vertical, 6)
                    }
                    heading(localized("Outils", "Tools"))
                    LazyVGrid(columns: columns, spacing: 14) {
                        tile(SettingRoute.ring.symbol, SettingRoute.ring.title) { open(.ring) }
                        tile(SettingRoute.latency.symbol, SettingRoute.latency.title) { open(.latency) }
                    }
                }
                .frame(maxWidth: 940)
                .padding(24)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.title2.bold()).padding(.top, 8)
    }

    private func tile(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 16) {
                IconTile(symbol: symbol)
                Text(title).font(.headline)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
            .card()
        }
        .buttonStyle(.plain)
    }

    /// One card: what the cable or the session is doing, and the single action that goes with it.
    private var connectionCard: some View {
        let connected = model.inSession
        let peer = cable.peer
        let paired = peer.map { pc in model.computers.contains { $0.id == pc.id } } ?? false
        let name = connected || model.busy ? model.active?.name ?? peer?.name : peer?.name
        let state: String
        if connected { state = localized("Connecté", "Connected") }
        else if model.busy { state = localized("Connexion…", "Connecting…") }
        else if peer == nil { state = localized("En attente du PC", "Waiting for the PC") }
        else { state = paired ? localized("Prêt", "Ready") : localized("À jumeler", "Not paired yet") }

        return HStack(spacing: 16) {
            IconTile(symbol: connected && model.media?.cable == nil ? "wifi" : "cable.connector")
            VStack(alignment: .leading, spacing: 4) {
                Text(connected && model.media?.cable == nil ? "Wi‑Fi" : localized("Câble USB", "USB cable"))
                    .font(.headline)
                HStack(spacing: 5) {
                    if let name { Text(name + " ·").foregroundStyle(Theme.muted) }
                    Text(state).foregroundStyle(connected ? Theme.ok : Theme.muted)
                }
                .font(.subheadline)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if connected {
                Button(action: resume) { Image(systemName: "rectangle.inset.filled").font(.title3).frame(width: 46, height: 46).surface(15) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(localized("Écran", "Screen"))
                Button(localized("Déconnecter", "Disconnect")) { model.disconnect() }.buttonStyle(PrimaryButton())
            } else if model.busy {
                ProgressView()
                Button(localized("Annuler", "Cancel")) { model.disconnect() }.buttonStyle(PrimaryButton())
            } else if let peer {
                Button(paired ? localized("Se connecter", "Connect") : localized("Jumeler", "Pair")) {
                    if paired { model.connect(peer) } else { addComputer() }
                }
                .buttonStyle(PrimaryButton())
            }
        }
        .card()
    }

    private func errorCard(_ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text)
            Spacer()
            Button { model.error = nil } label: { Image(systemName: "xmark") }
                .accessibilityLabel(localized("Fermer", "Dismiss"))
        }
        .card()
    }

    private func computer(_ pc: PC) -> some View {
        let onCable = cable.peer?.id == pc.id
        let connected = model.inSession && model.active?.id == pc.id
        return Button { if connected { resume() } else { model.connect(pc) } } label: {
            HStack(spacing: 16) {
                IconTile(symbol: onCable ? "desktopcomputer" : "laptopcomputer")
                VStack(alignment: .leading, spacing: 4) {
                    Text(pc.name).font(.headline)
                    Text(connected ? localized("Connecté", "Connected")
                         : onCable ? localized("Câble USB", "USB cable") : localized("Wi‑Fi local", "Local Wi‑Fi"))
                        .font(.subheadline).foregroundStyle(connected ? Theme.ok : Theme.muted)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
            }
            .card()
        }
        .buttonStyle(.plain)
        .disabled(model.busy)
        .contextMenu {
            Button(role: .destructive) { model.forget(pc) } label: {
                Label(localized("Oublier ce PC", "Forget this PC"), systemImage: "trash")
            }
        }
    }
}

struct PairView: View {
    @EnvironmentObject private var model: ClientModel
    @EnvironmentObject private var cable: CableBridge
    @StateObject private var nearby = Nearby()
    @State private var selectedPC: PC?
    @State private var code = ""

    var body: some View {
        VStack(spacing: 0) {
            Text(localized("Jumelage", "Pairing")).font(.system(size: 40, weight: .bold)).tracking(-1)
                .frame(maxWidth: 820, alignment: .leading)
                .padding(.horizontal, 24).padding(.top, 24)
                .accessibilityAddTraits(.isHeader)
            form
        }
    }

    private var form: some View {
        Form {
            if let pc = selectedPC, !model.busy, model.active == nil, model.pending == nil {
                Section {
                    SecureField(localized("Code du PC", "PC code"), text: $code)
                        .keyboardType(.numberPad)
                        .onChange(of: code) { _, value in
                            code = String(decoding: value.utf8.filter { (48...57).contains($0) }.prefix(6), as: UTF8.self)
                        }
                    Button(localized("Connecter", "Connect")) {
                        let proof = PairProof(kind: .code, secret: code)
                        code = ""
                        model.connect(pc, proof: proof)
                    }.disabled(code.count != 6)
                    Button(localized("Choisir un autre PC", "Choose another PC"), role: .cancel) {
                        selectedPC = nil
                        code = ""
                    }
                } header: {
                    Text(pc.name)
                }
            } else if let sas = model.pending, !sas.isEmpty {
                Section {
                    Text(sas).font(.largeTitle.monospacedDigit()).privacySensitive()
                } header: {
                    Text(localized("Comparez ce nombre avec le PC avant d’accepter sur le PC",
                                   "Compare this number with the PC before approving on the PC"))
                }
            }
            if model.busy {
                ProgressView(model.pending == nil ? localized("Connexion au PC…", "Connecting to PC…") :
                                                   localized("Autorisez la connexion sur le PC.", "Allow the connection on the PC."))
                Button(localized("Annuler", "Cancel"), role: .cancel) { model.disconnect() }
            } else if selectedPC == nil {
                if let peer = cable.peer {
                    Section(localized("Sur le câble USB", "On the USB cable")) {
                        row(peer, symbol: "cable.connector")
                    }
                }
                Section {
                    if nearby.computers.isEmpty {
                        ProgressView(localized("Recherche de PC…", "Searching for PCs…"))
                    }
                    ForEach(nearby.computers) { row($0, symbol: "wifi") }
                } header: {
                    Text(localized("PC sur le réseau local", "PCs on the local network"))
                }
            }
            if let error = model.error { Text(error).foregroundStyle(.red) }
        }
        .scrollContentBackground(.hidden)
        .frame(maxWidth: 860)
        .onAppear { nearby.start() }
        .onDisappear {
            nearby.stop()
            code = ""
        }
    }

    private func row(_ pc: PC, symbol: String) -> some View {
        Button {
            if model.computers.contains(where: { $0.id == pc.id }) {
                model.connect(pc)
            } else {
                selectedPC = pc
                code = ""
            }
        } label: {
            Label(pc.name, systemImage: symbol)
        }
    }
}


// MARK: Settings

/// A group of rows on one surface, separated by hairlines.
private struct Group_<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) { content }.frame(maxWidth: .infinity).surface()
    }
}

private struct SettingRow<Trailing: View>: View {
    let title: String
    var symbol: String? = nil
    var last = false
    @ViewBuilder let trailing: Trailing

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                if let symbol { IconTile(symbol: symbol, size: 40) }
                Text(title)
                Spacer(minLength: 12)
                trailing
            }
            .padding(.horizontal, 18)
            .frame(minHeight: 68)
            .contentShape(Rectangle())
            if !last { Divider().overlay(Color.white.opacity(0.06)) }
        }
    }
}

/// A value chosen from a menu.
private struct ChoiceRow<Value: Hashable>: View {
    let title: String
    var symbol: String? = nil
    var last = false
    @Binding var selection: Value
    let options: [(Value, String)]

    var body: some View {
        SettingRow(title: title, symbol: symbol, last: last) {
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(options.first { $0.0 == selection }?.1 ?? "")
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }
                .foregroundStyle(Theme.muted)
            }
        }
    }
}

private struct SwitchRow: View {
    let title: String
    var last = false
    @Binding var isOn: Bool

    var body: some View {
        SettingRow(title: title, last: last) {
            Toggle(title, isOn: $isOn).labelsHidden().tint(Theme.ok)
        }
    }
}

private struct SettingsView: View {
    @EnvironmentObject private var model: ClientModel
    @AppStorage("language") private var language = "fr"
    let open: (SettingRoute) -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                PageTitle(text: localized("Réglages", "Settings"))
                Group_ {
                    ForEach(SettingRoute.allCases, id: \.self) { route in
                        Button { open(route) } label: {
                            SettingRow(title: route.title, symbol: route.symbol, last: route == SettingRoute.allCases.last) {
                                Image(systemName: "chevron.right").foregroundStyle(Theme.muted)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                Group_ {
                    ChoiceRow(title: localized("Langue", "Language"), symbol: "globe", last: true,
                              selection: $language, options: Translations.languages)
                }
            }
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
    }
}

private struct ConnectionSettings: View {
    @AppStorage("connection") private var connection = ConnectionPreference.auto.rawValue
    @AppStorage("autoConnect") private var autoConnect = true
    @AppStorage("pictureless") private var pictureless = false

    var body: some View {
        Group_ {
            ChoiceRow(title: localized("Liaison", "Link"), selection: $connection,
                      options: ConnectionPreference.allCases.map { ($0.rawValue, $0.title) })
            SwitchRow(title: localized("Se connecter dès que le câble est branché", "Connect as soon as the cable is plugged in"),
                      isOn: $autoConnect)
            SwitchRow(title: localized("Sans vidéo (tablette graphique)", "No picture (drawing tablet)"),
                      last: true, isOn: $pictureless)
        }
    }
}

private struct RingOpeningSettings: View {
    @AppStorage(WheelOpening.key) private var opening = WheelOpening.hold.rawValue
    @AppStorage(WheelOpening.delayKey) private var delay = WheelOpening.defaultDelay

    var body: some View {
        let holding = opening == WheelOpening.hold.rawValue
        Group_ {
            ChoiceRow(title: localized("Ouvrir les sous-menus", "Open sub-menus"), last: !holding,
                      selection: $opening, options: [
                          (WheelOpening.hold.rawValue, localized("En restant dessus", "By holding on them")),
                          (WheelOpening.tap.rawValue, localized("Au toucher seulement", "By tapping only"))
                      ])
            if holding {
                ChoiceRow(title: localized("Temps à rester dessus", "Holding time"), last: true,
                          selection: $delay, options: WheelOpening.delays.map {
                              ($0, "\($0.formatted()) s")
                          })
            }
        }
    }
}

private struct PencilSettings: View {
    @AppStorage("palmRejection") private var palmRejection = true
    @AppStorage("pencilDoubleTap") private var doubleTap = PencilAction.eraser.rawValue
    @AppStorage("pencilSqueeze") private var squeeze = PencilAction.wheel.rawValue
    @ObservedObject private var pencil = PencilMonitor.shared

    var body: some View {
        let actions = PencilAction.allCases.map { ($0.rawValue, $0.title) }
        Group_ {
            SettingRow(title: localized("Stylet détecté", "Detected Pencil")) {
                Text(pencil.traits.model).foregroundStyle(Theme.muted).multilineTextAlignment(.trailing)
            }
            if !pencil.traits.capabilities.isEmpty {
                SettingRow(title: localized("Fonctions vues", "Features seen")) {
                    Text(pencil.traits.capabilities).foregroundStyle(Theme.muted).multilineTextAlignment(.trailing)
                }
            }
            ChoiceRow(title: localized("Double toucher", "Double tap"), selection: $doubleTap, options: actions)
            ChoiceRow(title: localized("Serrage (Pencil Pro)", "Squeeze (Pencil Pro)"), selection: $squeeze, options: actions)
            SwitchRow(title: localized("Ignorer la paume pendant le dessin", "Ignore the palm while drawing"),
                      isOn: $palmRejection)
            Button { pencil.reset() } label: {
                SettingRow(title: localized("Refaire la détection", "Detect again"), last: true) {
                    Image(systemName: "arrow.clockwise").foregroundStyle(Theme.muted)
                }
            }
            .buttonStyle(.plain)
        }
    }
}

private struct SessionSettings: View {
    @AppStorage("quality") private var quality = "low-latency"
    @AppStorage("appProfile") private var profile = "auto"
    @AppStorage("toolbarRight") private var toolbarRight = false

    var body: some View {
        Group_ {
            ChoiceRow(title: localized("Qualité", "Quality"), selection: $quality, options: [
                ("low-latency", localized("Latence minimale", "Low latency")),
                ("balanced", localized("Équilibrée", "Balanced")),
                ("max-quality", localized("Qualité maximale", "Maximum quality")),
                ("battery-saver", localized("Économie d’énergie", "Battery saver"))
            ])
            ChoiceRow(title: localized("Application", "Application"), selection: $profile,
                      options: [("auto", localized("Automatique", "Automatic"))]
                        + CreativeApp.allCases.filter { $0 != .other }.map { ($0.rawValue, $0.title) })
            SwitchRow(title: localized("Barre d’outils à droite (gaucher)", "Toolbar on the right (left-handed)"),
                      last: true, isOn: $toolbarRight)
        }
    }
}

/// Round-trip times measured on the running session, once a second.
private struct LatencyView: View {
    @EnvironmentObject private var model: ClientModel

    var body: some View {
        let recent = Array(model.samples.suffix(60))
        let jitter = recent.count > 1
            ? zip(recent.dropFirst(), recent).reduce(0) { $0 + abs($1.0 - $1.1) } / (recent.count - 1) : nil
        VStack(spacing: 14) {
            HStack(spacing: 14) {
                IconTile(symbol: "waveform.path.ecg")
                Text(model.active?.name ?? "—").font(.headline)
                Spacer()
                Text(model.inSession ? localized("En direct", "Live") : localized("Hors connexion", "Offline"))
                    .font(.subheadline).foregroundStyle(model.inSession ? Theme.ok : Theme.muted)
            }
            .card()
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                stat(localized("Actuel", "Current"), model.latency.map { "\($0) ms" } ?? "—")
                stat(localized("Médiane", "Median"), model.percentile(0.5))
                stat(localized("95ᵉ percentile", "95th percentile"), model.percentile(0.95))
                stat(localized("Gigue", "Jitter"), jitter.map { "\($0) ms" } ?? "—")
            }
            GeometryReader { proxy in
                let top = CGFloat(max(30, recent.max() ?? 0))
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(0..<60, id: \.self) { index in
                        let offset = index - (60 - recent.count)
                        let value = offset >= 0 ? CGFloat(recent[offset]) : 0
                        Capsule()
                            .fill(LinearGradient(colors: [.white, Color(white: 0.3)], startPoint: .top, endPoint: .bottom))
                            .frame(maxWidth: .infinity)
                            .frame(height: max(2, proxy.size.height * value / top))
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .frame(height: 200)
            .card()
            .accessibilityHidden(true)
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 30, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .card()
    }
}

/// Full-screen session. It stays up while the app moves between cable and Wi-Fi.
private struct SessionScreen: View {
    @EnvironmentObject private var model: ClientModel
    let home: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session = model.media {
                SessionView(session: session, home: home).id(session.id)
                if model.recovering { Reconnecting(after: .milliseconds(1500)) }
            } else {
                Reconnecting(after: .zero)
            }
        }
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
    }
}

/// Shown over the last picture, and only when the connection takes more than a moment to return.
private struct Reconnecting: View {
    @EnvironmentObject private var model: ClientModel
    let after: Duration
    @State private var shown = false

    var body: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text(localized("Reconnexion…", "Reconnecting…"))
            Button(localized("Quitter", "Exit")) { model.disconnect() }
        }
        .padding(28)
        .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .task {
            try? await Task.sleep(for: after)
            if !Task.isCancelled { shown = true }
        }
    }
}

private struct SessionView: View {
    @EnvironmentObject private var model: ClientModel
    @AppStorage("appProfile") private var profile = "auto"
    @AppStorage("pictureless") private var pictureless = false
    @AppStorage("toolbarRight") private var toolbarRight = false
    let session: LiveSession
    let home: () -> Void
    @StateObject private var controller: InputController
    @AppStorage("toolbarShown") private var shown = true
    /// The handle left behind by the hidden toolbar is noticeable for a second, then all but vanishes.
    @State private var glow = false

    init(session: LiveSession, home: @escaping () -> Void) {
        self.session = session
        self.home = home
        _controller = StateObject(wrappedValue: InputController(media: session.link))
    }

    var body: some View {
        picture
            .overlay {
                InputSurface(controller: controller, media: session.link, size: model.display, keyboard: controller.keyboard)
            }
            .background(.black)
            .ignoresSafeArea()
            .overlay(alignment: .top) { status }
            .overlay(alignment: toolbarRight ? .trailing : .leading) {
                if shown { toolbar.transition(.move(edge: toolbarRight ? .trailing : .leading).combined(with: .opacity)) }
                else { handle }
            }
            .overlay { WheelView(controller: controller) }
            .animation(.snappy(duration: 0.18), value: controller.wheel == nil)
            .onAppear { controller.follow(model.detected, model.appContext) }
            .onDisappear {
                // Nothing may stay pressed on the PC once the screen is left.
                controller.closeWheel()
                controller.release()
            }
            // The PC let go of every key when the session broke.
            .onChange(of: model.recovering) { _, value in if value { controller.release() } }
            .onChange(of: model.detected) { _, value in controller.follow(value, model.appContext) }
            .onChange(of: model.appContext) { _, value in controller.follow(model.detected, value) }
            .onChange(of: profile) { _, _ in controller.follow(model.detected, model.appContext) }
            .onReceive(NotificationCenter.default.publisher(for: WheelStore.changed)) { _ in
                controller.refresh()
            }
    }

    @ViewBuilder private var picture: some View {
        if model.pictureless {
            // Drawing tablet: the outline is the PC screen.
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(white: 0.06))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.16)))
                .aspectRatio(model.display, contentMode: .fit)
        } else if let track = session.track {
            VideoSurface(track: track)
        } else if let cable = session.cable {
            CableVideoView(stream: cable)
        }
    }

    private var status: some View {
        HStack(spacing: 8) {
            Image(systemName: session.cable == nil ? "wifi" : "cable.connector")
            Text(session.cable == nil ? "Wi‑Fi" : localized("Câble USB", "USB cable"))
            if controller.app != .other {
                Text(controller.app.title).foregroundStyle(controller.app.tint)
            }
            if let latency = model.latency { Text("RTT \(latency) ms · P50 \(model.percentile(0.5)) · P95 \(model.percentile(0.95))").monospacedDigit().foregroundStyle(.secondary) }
        }
        .font(.footnote.weight(.semibold))
        .padding(.horizontal, 14).padding(.vertical, 8)
        .glass(Capsule())
        .padding(.top, 8)
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(false)
    }

    private var toolbar: some View {
        VStack(spacing: 6) {
            key(toolbarRight ? "sidebar.right" : "sidebar.left", localized("Masquer", "Hide")) {
                glow = true
                withAnimation(.smooth) { shown = false }
            }
            Group {
                key("house", localized("Accueil", "Home"), action: home)
                key("circle.grid.cross", localized("Roue", "Wheel")) { controller.openWheel(at: nil) }
                    .disabled(controller.app == .other)
                    .opacity(controller.app == .other ? 0.35 : 1)
                key("arrow.uturn.backward", localized("Annuler", "Undo")) { controller.combo(controller.app.undoKeys) }
                key("arrow.uturn.forward", localized("Rétablir", "Redo")) { controller.combo(controller.app.redoKeys) }
                latch("shift", "Shift", 16)
                latch("control", "Ctrl", 17)
                latch("alt", "Alt", 18)
                key("escape", localized("Échap", "Escape")) { controller.tap(27) }
                key("eraser", localized("Gomme", "Eraser"), active: controller.eraser) {
                    controller.perform(.eraser, at: nil)
                }
                key("keyboard", localized("Clavier", "Keyboard"), active: controller.keyboard) {
                    controller.keyboard.toggle()
                }
                key("viewfinder", localized("Cadrer", "Frame")) { controller.frameSelection() }
                key(model.pictureless ? "rectangle.slash" : "rectangle.on.rectangle",
                    localized("Sans vidéo", "No picture"), active: model.pictureless) {
                    pictureless = !model.pictureless
                    model.restartVideo()
                }
                key("xmark", localized("Quitter", "Exit")) { model.disconnect() }
            }
        }
        .padding(6)
        .glass(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(10)
    }

    /// All that remains of the hidden toolbar: a sliver on the edge of the screen, almost invisible.
    private var handle: some View {
        Button { withAnimation(.smooth) { shown = true } } label: {
            Capsule().fill(.white)
                .frame(width: 4, height: 44)
                .opacity(glow ? 0.5 : 0.06)
                .padding(toolbarRight ? .trailing : .leading, 3)
                .frame(width: 24, height: 88, alignment: toolbarRight ? .trailing : .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(localized("Outils", "Tools"))
        .task {
            try? await Task.sleep(for: .seconds(1))
            withAnimation(.easeOut(duration: 0.6)) { glow = false }
        }
    }

    private func latch(_ symbol: String, _ name: String, _ code: UInt16) -> some View {
        key(symbol, name, active: controller.held.contains(code)) { controller.toggle(code) }
    }

    private func key(_ symbol: String, _ name: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 46, height: 46)
                .foregroundStyle(active ? Color.black : Color.white)
                .background(active ? Color.white : Color.clear, in: Circle())
        }
        .accessibilityLabel(name)
    }
}
