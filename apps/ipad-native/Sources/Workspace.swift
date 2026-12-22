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
    var symbol: String { ["display", "qrcode.viewfinder", "gearshape"][rawValue] }
}

private extension View {
    @ViewBuilder func floatingBar() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: Capsule())
        } else {
            self.background(.ultraThinMaterial, in: Capsule())
        }
        #else
        self.background(.ultraThinMaterial, in: Capsule())
        #endif
    }
}

struct Workspace: View {
    @EnvironmentObject private var model: ClientModel
    @Environment(\.horizontalSizeClass) private var width
    @AppStorage("language") private var language = "fr"
    @State private var page = Page.home

    var body: some View {
        Group {
            if width == .regular && UIDevice.current.userInterfaceIdiom == .pad {
                NavigationSplitView {
                    List {
                        ForEach(Page.allCases, id: \.self) { item in
                            Button { page = item } label: { Label(item.title, systemImage: item.symbol) }
                                .listRowBackground(page == item ? Color.cyan.opacity(0.15) : Color.clear)
                        }
                    }
                    .scrollContentBackground(.hidden)
                    .navigationTitle("Vision-Pro")
                } detail: { content }
            } else {
                NavigationStack { content }
            }
        }
        .environment(\.locale, Locale(identifier: language))
        .animation(.smooth, value: page)
        .tint(.cyan)
        .onChange(of: model.pending) { _, value in if value != nil { page = .pair } }
        .fullScreenCover(isPresented: Binding(get: { model.track != nil }, set: { _ in })) {
            if let track = model.track, let stream = model.stream {
                SessionView(track: track, stream: stream)
            }
        }
    }

    private var content: some View {
        Group {
            switch page {
            case .home: home
            case .pair: PairView()
            case .settings: Preferences()
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(page.title)
        .toolbar {
            if page != .home {
                ToolbarItem(placement: .topBarLeading) {
                    Button { page = .home } label: {
                        Label(localized("Retour", "Back"), systemImage: "chevron.left")
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 4) {
                ForEach(Page.allCases, id: \.self) { item in
                    Button { page = item } label: {
                        VStack(spacing: 4) {
                            Image(systemName: item.symbol).font(.title3)
                            Text(item.title).font(.caption.weight(.medium))
                        }
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .foregroundStyle(page == item ? Color.cyan : Color.secondary)
                        .background(page == item ? Color.cyan.opacity(0.12) : .clear, in: Capsule())
                    }
                    .accessibilityAddTraits(page == item ? .isSelected : [])
                }
            }
            .padding(6).floatingBar().frame(maxWidth: 390).padding(.horizontal).padding(.bottom, 8)
        }
    }

    private var home: some View {
        List {
            if let error = model.error { Text(error).foregroundStyle(.red) }
            if model.busy || model.active != nil {
                HStack {
                    ProgressView()
                    Text(model.active?.name ?? localized("Connexion…", "Connecting…"))
                    Spacer()
                    Button(localized("Annuler", "Cancel")) { model.disconnect() }
                }
            }
            if model.computers.isEmpty {
                ContentUnavailableView(localized("Votre premier PC", "Your first PC"), systemImage: "desktopcomputer",
                    description: Text(localized("Ouvrez le jumelage sur votre PC Windows.", "Open pairing on your Windows PC.")))
                    .listRowBackground(Color.clear)
            } else {
                Section(localized("PC jumelés", "Paired PCs")) {
                    ForEach(model.computers) { pc in
                        Button { model.connect(pc) } label: {
                            HStack(spacing: 14) {
                                Image(systemName: "display").font(.title)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(pc.name).font(.headline).foregroundStyle(.primary)
                                    Text(model.active?.id == pc.id ? localized("Connecté", "Connected") :
                                            localized("Déconnecté · Reconnecter", "Disconnected · Reconnect"))
                                        .font(.subheadline).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "arrow.right.circle.fill").font(.title2)
                            }.padding(.vertical, 8)
                        }.disabled(model.busy || model.active != nil)
                    }
                }
            }
            Button { page = .pair } label: {
                Label(localized("Ajouter un PC", "Add a PC"), systemImage: "plus.circle.fill")
            }
        }
    }
}

private struct Preferences: View {
    @AppStorage("language") private var language = "fr"
    @AppStorage("quality") private var quality = "low-latency"
    @AppStorage("profile") private var profile = "Blender"

    var body: some View {
        Form {
            Picker(localized("Qualité", "Quality"), selection: $quality) {
                Text(localized("Équilibrée", "Balanced")).tag("balanced")
                Text(localized("Latence minimale", "Low latency")).tag("low-latency")
                Text(localized("Qualité maximale", "Maximum quality")).tag("max-quality")
                Text(localized("Économie d’énergie", "Battery saver")).tag("battery-saver")
            }
            Picker(localized("Application", "Application"), selection: $profile) {
                ForEach(["Blender", "Maya", "Photoshop"], id: \.self) { Text($0) }
            }
            Picker(localized("Langue", "Language"), selection: $language) {
                Text("Français").tag("fr")
                Text("English").tag("en")
            }
            CableCheckSection()
        }
    }
}

private struct SessionView: View {
    @EnvironmentObject private var model: ClientModel
    @AppStorage("profile") private var profile = "Blender"
    let track: RTCVideoTrack
    let stream: Stream
    @State private var shown = true

    var body: some View {
        VideoSurface(track: track)
            .overlay { InputSurface(stream: stream, size: model.display) }
            .background(.black).ignoresSafeArea()
            .overlay(alignment: .topLeading) {
                HStack(spacing: 18) {
                    Button { withAnimation(.smooth) { shown.toggle() } } label: {
                        Image(systemName: shown ? "chevron.left" : "ellipsis")
                    }
                    if shown {
                        Button { model.disconnect() } label: {
                            Label(localized("Quitter", "Exit"), systemImage: "xmark")
                        }
                        Button(profile) { NotificationCenter.default.post(name: .profileShortcut, object: stream) }
                        .accessibilityHint(localized("Cadrer la sélection ou ajuster l’image", "Frame selection or fit image"))
                    }
                }
                .foregroundStyle(.white).padding().floatingBar().padding()
            }
            .persistentSystemOverlays(.hidden)
            .statusBarHidden()
    }
}

extension Notification.Name {
    static let profileShortcut = Notification.Name("vision.profileShortcut")
}
