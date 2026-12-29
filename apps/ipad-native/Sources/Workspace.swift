import SwiftUI
import WebRTC

func localized(_ fr: String, _ en: String) -> String {
    UserDefaults.standard.string(forKey: "language") == "en" ? en : fr
}

private enum Page: Int, CaseIterable {
    case home, pair, settings
    var title: String {
        switch self {
        case .home: return localized("Accueil", "Home")
        case .pair: return localized("Jumelage", "Pairing")
        case .settings: return localized("Réglages", "Settings")
        }
    }
    var symbol: String { ["display", "plus.circle", "gearshape"][rawValue] }
}

private extension View {
    @ViewBuilder func glass<S: Shape>(_ shape: S) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
        }
        #else
        self.background(.ultraThinMaterial, in: shape)
        #endif
    }

    func card() -> some View {
        padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
    }
}

struct Workspace: View {
    @EnvironmentObject private var model: ClientModel
    @AppStorage("language") private var language = "fr"
    @State private var page = Page.home

    var body: some View {
        NavigationStack {
            Group {
                switch page {
                case .home: HomeView { page = .pair }
                case .pair: PairView()
                case .settings: Preferences()
                }
            }
            .scrollContentBackground(.hidden)
            .background(LinearGradient(colors: [Color(white: 0.09), .black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea())
            .navigationTitle(page == .home ? "Vision-Pro" : page.title)
            .toolbar {
                if page != .home {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { page = .home } label: {
                            Label(localized("Retour", "Back"), systemImage: "chevron.left")
                        }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) { tabs }
        }
        .environment(\.locale, Locale(identifier: language))
        .animation(.smooth, value: page)
        .tint(.cyan)
        .onChange(of: model.pending) { _, value in if value != nil { page = .pair } }
        .onChange(of: model.inSession) { _, value in if value { page = .home } }
        .fullScreenCover(isPresented: Binding(get: { model.inSession }, set: { _ in })) {
            SessionScreen().environmentObject(model)
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(Page.allCases, id: \.self) { item in
                Button { page = item } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol).font(.title3)
                        Text(item.title).font(.caption.weight(.medium))
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .foregroundStyle(page == item ? Color.cyan : Color.secondary)
                    .background(page == item ? Color.cyan.opacity(0.14) : .clear, in: Capsule())
                }
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }
        .padding(6).glass(Capsule()).frame(maxWidth: 420).padding(.horizontal).padding(.bottom, 8)
    }
}

private struct HomeView: View {
    @EnvironmentObject private var model: ClientModel
    @EnvironmentObject private var cable: CableBridge
    let addComputer: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let error = model.error { errorCard(error) }
                if model.busy { busyCard }
                PulseHeader()
                cableCard
                if !model.computers.isEmpty {
                    Text(localized("Mes PC", "My PCs")).font(.title2.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 16)], spacing: 16) {
                        ForEach(model.computers) { computer($0) }
                    }
                }
                Button(action: addComputer) {
                    Label(localized("Ajouter un PC", "Add a PC"), systemImage: "plus.circle.fill")
                        .font(.headline).padding(.vertical, 6)
                }
            }
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
            .padding(24)
        }
    }

    private var cableCard: some View {
        let peer = cable.peer
        let paired = peer.map { pc in model.computers.contains { $0.id == pc.id } } ?? false
        return HStack(spacing: 18) {
            Image(systemName: "cable.connector")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(peer == nil ? Color.secondary : Color.white)
                .frame(width: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(peer.map { localized("Câble USB · \($0.name)", "USB cable · \($0.name)") }
                     ?? localized("Câble USB", "USB cable"))
                    .font(.title3.bold())
                Text(peer == nil ? localized("Non branché", "Not plugged in")
                     : paired ? localized("Prêt", "Ready") : localized("À jumeler", "Not paired yet"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let peer, !model.busy {
                Button(paired ? localized("Se connecter", "Connect") : localized("Jumeler", "Pair")) {
                    if paired { model.connect(peer) } else { addComputer() }
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .card()
    }

    private var busyCard: some View {
        HStack(spacing: 14) {
            ProgressView()
            Text(model.active?.name ?? localized("Connexion…", "Connecting…"))
            Spacer()
            Button(localized("Annuler", "Cancel")) { model.disconnect() }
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
        return Button { model.connect(pc) } label: {
            HStack(spacing: 14) {
                Image(systemName: "desktopcomputer").font(.title)
                VStack(alignment: .leading, spacing: 4) {
                    Text(pc.name).font(.headline).foregroundStyle(.primary)
                    Label(onCable ? localized("Câble USB", "USB cable") : localized("Wi‑Fi local", "Local Wi‑Fi"),
                          systemImage: onCable ? "cable.connector" : "wifi")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "arrow.right.circle.fill").font(.title2)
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

private struct Preferences: View {
    @AppStorage("language") private var language = "fr"
    @AppStorage("quality") private var quality = "low-latency"
    @AppStorage("appProfile") private var profile = "auto"
    @AppStorage("pictureless") private var pictureless = false
    @AppStorage("connection") private var connection = ConnectionPreference.auto.rawValue
    @AppStorage("autoConnect") private var autoConnect = true
    @AppStorage("palmRejection") private var palmRejection = true
    @AppStorage("pencilDoubleTap") private var doubleTap = PencilAction.eraser.rawValue
    @AppStorage("pencilSqueeze") private var squeeze = PencilAction.wheel.rawValue
    @AppStorage("toolbarRight") private var toolbarRight = false
    @ObservedObject private var pencil = PencilMonitor.shared

    var body: some View {
        List {
            NavigationLink {
                Form {
                Picker(localized("Liaison", "Link"), selection: $connection) {
                    ForEach(ConnectionPreference.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Toggle(localized("Se connecter dès que le câble est branché", "Connect as soon as the cable is plugged in"),
                       isOn: $autoConnect)
                Toggle(localized("Sans vidéo (tablette graphique)", "No picture (drawing tablet)"), isOn: $pictureless)
                }.navigationTitle(localized("Connexion", "Connection"))
            } label: { Label(localized("Connexion", "Connection"), systemImage: "wifi") }
            NavigationLink {
                RingSettings()
            } label: { Label(localized("Roue des outils", "Tool wheel"), systemImage: "circle.grid.cross") }
            NavigationLink {
                Form {
                LabeledContent(localized("Stylet détecté", "Detected Pencil"), value: pencil.traits.model)
                if !pencil.traits.capabilities.isEmpty {
                    LabeledContent(localized("Fonctions vues", "Features seen"), value: pencil.traits.capabilities)
                }
                Picker(localized("Double toucher", "Double tap"), selection: $doubleTap) {
                    ForEach(PencilAction.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Picker(localized("Serrage (Pencil Pro)", "Squeeze (Pencil Pro)"), selection: $squeeze) {
                    ForEach(PencilAction.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Toggle(localized("Ignorer la paume pendant le dessin", "Ignore the palm while drawing"), isOn: $palmRejection)
                Button(localized("Refaire la détection", "Detect again")) { pencil.reset() }
                }.navigationTitle("Apple Pencil")
            } label: { Label("Apple Pencil", systemImage: "applepencil") }
            NavigationLink {
                Form {
                Picker(localized("Qualité", "Quality"), selection: $quality) {
                    Text(localized("Latence minimale", "Low latency")).tag("low-latency")
                    Text(localized("Équilibrée", "Balanced")).tag("balanced")
                    Text(localized("Qualité maximale", "Maximum quality")).tag("max-quality")
                    Text(localized("Économie d’énergie", "Battery saver")).tag("battery-saver")
                }
                Picker(localized("Application", "Application"), selection: $profile) {
                    Text(localized("Automatique", "Automatic")).tag("auto")
                    ForEach(CreativeApp.allCases.filter { $0 != .other }) { Text($0.title).tag($0.rawValue) }
                }
                Toggle(localized("Barre d’outils à droite (gaucher)", "Toolbar on the right (left-handed)"), isOn: $toolbarRight)
                Picker(localized("Langue", "Language"), selection: $language) {
                    Text("Français").tag("fr")
                    Text("English").tag("en")
                }
                }.navigationTitle(localized("Session", "Session"))
            } label: { Label(localized("Session et affichage", "Session and display"), systemImage: "display") }
        }
    }
}

private struct PulseHeader: View {
    @Environment(\.accessibilityReduceMotion) var reduced
    @State private var point = UnitPoint.center
    var body: some View {
        GeometryReader { proxy in
            TimelineView(.animation(minimumInterval: 1.0 / 24, paused: reduced)) { time in
                let phase = reduced ? 0 : time.date.timeIntervalSinceReferenceDate * 0.6
                Canvas { context, size in
                    for line in 0..<32 {
                        var path = Path()
                        for step in 0...100 {
                            let t = Double(step) / 100
                            let wave = sin(phase + t * 7 + Double(line) * 0.065)
                            let delta = t - Double(point.x)
                            let lift = exp(-40 * delta * delta) * (Double(point.y) - 0.5)
                            let y = 55 + wave * 30 + Double(line - 16) * 1.1 + lift * 55
                            let position = CGPoint(x: size.width * t, y: y)
                            if step == 0 { path.move(to: position) } else { path.addLine(to: position) }
                        }
                        context.stroke(path, with: .color(.cyan.opacity(0.36)), lineWidth: 0.8)
                    }
                }
            }
            .onContinuousHover { phase in
                if case .active(let p) = phase { point = UnitPoint(x: p.x / max(1, proxy.size.width), y: p.y / 110) }
                else { point = .center }
            }
        }.frame(height: 110).clipped()
    }
}


/// Full-screen session. It stays up while the app moves between cable and Wi-Fi.
private struct SessionScreen: View {
    @EnvironmentObject private var model: ClientModel

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session = model.media {
                SessionView(session: session).id(session.id)
            } else {
                VStack(spacing: 16) {
                    ProgressView()
                    Text(localized("Reconnexion…", "Reconnecting…"))
                    Button(localized("Quitter", "Exit")) { model.disconnect() }
                }
            }
        }
        .persistentSystemOverlays(.hidden)
        .statusBarHidden()
    }
}

private struct SessionView: View {
    @EnvironmentObject private var model: ClientModel
    @AppStorage("appProfile") private var profile = "auto"
    @AppStorage("pictureless") private var pictureless = false
    @AppStorage("toolbarRight") private var toolbarRight = false
    let session: LiveSession
    @StateObject private var controller: InputController
    @State private var shown = true

    init(session: LiveSession) {
        self.session = session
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
            .overlay(alignment: toolbarRight ? .trailing : .leading) { toolbar }
            .overlay { WheelView(controller: controller) }
            .animation(.snappy(duration: 0.18), value: controller.wheel == nil)
            .onAppear { controller.follow(model.detected, model.appContext) }
            .onChange(of: model.detected) { _, value in controller.follow(value, model.appContext) }
            .onChange(of: model.appContext) { _, value in controller.follow(model.detected, value) }
            .onChange(of: profile) { _, _ in controller.follow(model.detected, model.appContext) }
            .onReceive(NotificationCenter.default.publisher(for: WheelStore.changed)) { _ in
                model.sendRing()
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
            key(shown ? "sidebar.left" : "ellipsis", localized("Outils", "Tools")) {
                withAnimation(.smooth) { shown.toggle() }
            }
            if shown {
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

    private func latch(_ symbol: String, _ name: String, _ code: UInt16) -> some View {
        key(symbol, name, active: controller.held.contains(code)) { controller.toggle(code) }
    }

    private func key(_ symbol: String, _ name: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title3)
                .frame(width: 46, height: 46)
                .foregroundStyle(active ? Color.black : Color.white)
                .background(active ? Color.cyan : Color.clear, in: Circle())
        }
        .accessibilityLabel(name)
    }
}
