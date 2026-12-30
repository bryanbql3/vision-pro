import SwiftUI

// MARK: Languages

/// French and English are written where they are used; Spanish and German are looked up by the French text.
func localized(_ fr: String, _ en: String) -> String {
    switch UserDefaults.standard.string(forKey: "language") {
    case "en": return en
    case "es": return Translations.table[fr]?.es ?? en
    case "de": return Translations.table[fr]?.de ?? en
    default: return fr
    }
}

enum Translations {
    static let languages = [("fr", "Français"), ("en", "English"), ("es", "Español"), ("de", "Deutsch")]

    static let table: [String: (es: String, de: String)] = rows.split(separator: "\n")
        .reduce(into: [:]) { result, row in
            let parts = row.split(separator: "|").map(String.init)
            if parts.count == 3 { result[parts[0]] = (parts[1], parts[2]) }
        }

    private static let rows = """
    Accueil|Inicio|Start
    Jumelage|Vinculación|Koppeln
    Réglages|Ajustes|Einstellungen
    Retour|Atrás|Zurück
    Câble USB|Cable USB|USB-Kabel
    Wi‑Fi local|Wi‑Fi local|Lokales WLAN
    En attente du PC|Esperando al PC|Warten auf den PC
    Prêt|Listo|Bereit
    À jumeler|Por vincular|Nicht gekoppelt
    Connecté|Conectado|Verbunden
    Se connecter|Conectar|Verbinden
    Déconnecter|Desconectar|Trennen
    Jumeler|Vincular|Koppeln
    Écran|Pantalla|Bildschirm
    Connexion…|Conectando…|Verbinden…
    Annuler|Cancelar|Abbrechen
    Fermer|Cerrar|Schließen
    Mes PC|Mis PC|Meine PCs
    Ajouter un PC|Añadir un PC|PC hinzufügen
    Outils|Herramientas|Werkzeuge
    Ouvrir les sous-menus|Abrir submenús|Untermenüs öffnen
    En restant dessus|Manteniéndose encima|Durch Verweilen
    Au toucher seulement|Solo al tocar|Nur durch Antippen
    Temps à rester dessus|Tiempo de espera|Verweildauer
    Roue des outils|Rueda de herramientas|Werkzeugrad
    Latence|Latencia|Latenz
    Connexion|Conexión|Verbindung
    Apple Pencil|Apple Pencil|Apple Pencil
    Session et affichage|Sesión y pantalla|Sitzung und Anzeige
    Langue|Idioma|Sprache
    Oublier ce PC|Olvidar este PC|Diesen PC vergessen
    Code du PC|Código del PC|PC-Code
    Connecter|Conectar|Verbinden
    Choisir un autre PC|Elegir otro PC|Anderen PC wählen
    Comparez ce nombre avec le PC avant d’accepter sur le PC|Compara este número con el PC antes de aceptar en el PC|Vergleiche diese Zahl mit dem PC, bevor du dort zustimmst
    Connexion au PC…|Conectando con el PC…|Verbindung zum PC…
    Autorisez la connexion sur le PC.|Autoriza la conexión en el PC.|Erlaube die Verbindung am PC.
    Sur le câble USB|En el cable USB|Am USB-Kabel
    Recherche de PC…|Buscando PC…|PCs werden gesucht…
    PC sur le réseau local|PC en la red local|PCs im lokalen Netz
    Liaison|Enlace|Verbindungsart
    Automatique|Automática|Automatisch
    Câble seulement|Solo cable|Nur Kabel
    Wi‑Fi seulement|Solo Wi‑Fi|Nur WLAN
    Se connecter dès que le câble est branché|Conectar al enchufar el cable|Beim Einstecken des Kabels verbinden
    Sans vidéo (tablette graphique)|Sin imagen (tableta gráfica)|Ohne Bild (Grafiktablett)
    Stylet détecté|Lápiz detectado|Erkannter Stift
    Fonctions vues|Funciones detectadas|Erkannte Funktionen
    Double toucher|Doble toque|Doppeltippen
    Serrage (Pencil Pro)|Apretar (Pencil Pro)|Drücken (Pencil Pro)
    Ignorer la paume pendant le dessin|Ignorar la palma al dibujar|Handballen beim Zeichnen ignorieren
    Refaire la détection|Detectar de nuevo|Erneut erkennen
    Qualité|Calidad|Qualität
    Latence minimale|Latencia mínima|Geringe Latenz
    Équilibrée|Equilibrada|Ausgewogen
    Qualité maximale|Máxima calidad|Beste Qualität
    Économie d’énergie|Ahorro de energía|Energiesparen
    Application|Programa|Programm
    Barre d’outils à droite (gaucher)|Barra a la derecha (zurdo)|Leiste rechts (Linkshänder)
    En direct|En directo|Live
    Hors connexion|Sin conexión|Nicht verbunden
    Actuel|Actual|Aktuell
    Médiane|Mediana|Median
    95ᵉ percentile|Percentil 95|95. Perzentil
    Gigue|Fluctuación|Jitter
    Reconnexion…|Reconectando…|Neu verbinden…
    Quitter|Salir|Beenden
    Roue|Rueda|Rad
    Rétablir|Rehacer|Wiederholen
    Échap|Esc|Esc
    Gomme|Goma|Radierer
    Clavier|Teclado|Tastatur
    Cadrer|Encuadrar|Einpassen
    Sans vidéo|Sin imagen|Ohne Bild
    Bureau|Escritorio|Desktop
    Gomme / stylet|Goma / lápiz|Radierer / Stift
    Clic droit|Clic derecho|Rechtsklick
    Annuler (Ctrl+Z)|Deshacer (Ctrl+Z)|Rückgängig (Strg+Z)
    Rien|Nada|Nichts
    Apple Pencil (2e génération) ou Pro|Apple Pencil (2.ª gen.) o Pro|Apple Pencil (2. Gen.) oder Pro
    Apple Pencil avec pression|Apple Pencil con presión|Apple Pencil mit Druck
    Apple Pencil (pression non détectée, USB-C probable)|Apple Pencil (sin presión, quizá USB-C)|Apple Pencil (kein Druck, wohl USB-C)
    Pas encore utilisé|Aún no usado|Noch nicht benutzt
    pression|presión|Druck
    survol|flotación|Schweben
    double toucher|doble toque|Doppeltippen
    serrage|apretón|Drücken
    rotation|rotación|Drehung
    Rechercher|Buscar|Suchen
    Menus|Menús|Menüs
    Raccourcis|Atajos|Kurzbefehle
    Rétablir par défaut|Restaurar|Zurücksetzen
    Tout réinitialiser|Restablecer todo|Alles zurücksetzen
    Effacer les personnalisations de ce PC ?|¿Borrar los cambios de este PC?|Anpassungen dieses PCs löschen?
    Ordinateur|Ordenador|Computer
    Scène|Escena|Szene
    Menu|Menú|Menü
    Logiciel|Programa|Programm
    Enregistrer|Guardar|Speichern
    Déplacer|Mover|Verschieben
    Tourner|Rotar|Drehen
    Échelle|Escala|Skalieren
    Supprimer|Eliminar|Löschen
    Édition|Edición|Bearbeiten
    Vue|Vista|Ansicht
    Ajouter|Añadir|Hinzufügen
    Objet|Objeto|Objekt
    Modéliser|Modelar|Modellieren
    Tout|Todo|Alles
    Dupliquer|Duplicar|Duplizieren
    Joindre|Unir|Verbinden
    Appliquer|Aplicar|Anwenden
    Masquer|Ocultar|Ausblenden
    Afficher|Mostrar|Einblenden
    Face|Frontal|Vorne
    Droite|Derecha|Rechts
    Dessus|Superior|Oben
    Caméra|Cámara|Kamera
    Sphère|Esfera|Kugel
    Cylindre|Cilindro|Zylinder
    Plan|Plano|Ebene
    Cône|Cono|Kegel
    Vide|Vacío|Leer
    Brosses|Pinceles|Pinsel
    Composants|Componentes|Komponenten
    Affichage|Visualización|Anzeige
    Sélection|Selección|Auswahl
    Répéter|Repetir|Wiederholen
    Grouper|Agrupar|Gruppieren
    Parenter|Emparentar|Parenten
    Détacher|Desemparentar|Lösen
    Filaire|Alambre|Drahtgitter
    Ombré|Sombreado|Schattiert
    Lumières|Luces|Lichter
    Géométrie|Geometría|Geometrie
    Masque|Máscara|Maske
    Symétrie|Simetría|Symmetrie
    Diviser|Dividir|Unterteilen
    Niveau +|Nivel +|Stufe +
    Niveau −|Nivel −|Stufe −
    Effacer|Borrar|Leeren
    Inverser|Invertir|Umkehren
    Sol|Suelo|Boden
    Pinceau|Pincel|Pinsel
    Transformer|Transformar|Transformieren
    Pipette|Cuentagotas|Pipette
    Ajuster|Ajustar|Anpassen
    Désélect.|Deseleccionar|Abwählen
    Caméra indisponible ou QR invalide.|Cámara no disponible o QR no válido.|Kamera nicht verfügbar oder QR ungültig.
    Code incorrect. Relancez le jumelage sur l’iPad.|Código incorrecto. Vuelve a vincular en el iPad.|Falscher Code. Kopplung am iPad neu starten.
    Entrez les six chiffres du PC.|Introduce las seis cifras del PC.|Gib die sechs Ziffern des PCs ein.
    Version incompatible.|Versión incompatible.|Version nicht kompatibel.
    Trop de tentatives. Patientez.|Demasiados intentos. Espera.|Zu viele Versuche. Bitte warten.
    Accès temporairement bloqué.|Acceso bloqueado temporalmente.|Zugang vorübergehend gesperrt.
    Appareil inconnu. Refaire le jumelage.|Dispositivo desconocido. Vincula de nuevo.|Unbekanntes Gerät. Neu koppeln.
    Accès révoqué.|Acceso revocado.|Zugang widerrufen.
    Signature du PC invalide.|Firma del PC no válida.|Ungültige PC-Signatur.
    Activez le jumelage sur le PC.|Activa la vinculación en el PC.|Kopplung am PC aktivieren.
    Jumelage déjà en cours.|Ya hay una vinculación en curso.|Kopplung läuft bereits.
    Jumelage refusé.|Vinculación rechazada.|Kopplung abgelehnt.
    Session ou code expiré.|Sesión o código caducado.|Sitzung oder Code abgelaufen.
    Utilisez le réseau local du PC.|Usa la red local del PC.|Nutze das lokale Netz des PCs.
    Erreur interne du PC.|Error interno del PC.|Interner PC-Fehler.
    Empreinte du PC ou de l’autorité invalide.|Huella del PC o de la autoridad no válida.|Ungültiger Fingerabdruck.
    Trousseau indisponible.|Llavero no disponible.|Schlüsselbund nicht verfügbar.
    Connexion impossible. Vérifiez le réseau et le certificat.|No se puede conectar. Revisa la red y el certificado.|Keine Verbindung. Netz und Zertifikat prüfen.
    Liaison par câble indisponible. Ouvrez Vision-Pro sur le PC et rebranchez le câble.|Cable no disponible. Abre Vision-Pro en el PC y vuelve a enchufarlo.|Kabel nicht verfügbar. Vision-Pro am PC öffnen und neu einstecken.
    Vidéo indisponible.|Vídeo no disponible.|Video nicht verfügbar.
    Données du protocole invalides.|Datos de protocolo no válidos.|Ungültige Protokolldaten.
    Échec de l’authentification.|Error de autenticación.|Authentifizierung fehlgeschlagen.
    Trame répétée ou hors séquence.|Trama repetida o fuera de orden.|Doppelter oder falscher Rahmen.
    Trame trop grande.|Trama demasiado grande.|Rahmen zu groß.
    Message de protocole invalide.|Mensaje de protocolo no válido.|Ungültige Protokollnachricht.
    """
}

// MARK: Surfaces

enum Theme {
    static let text = Color(red: 0.96, green: 0.96, blue: 0.97)
    static let muted = Color(red: 0.60, green: 0.60, blue: 0.62)
    static let ok = Color(red: 0.19, green: 0.82, blue: 0.35)
}

extension View {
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

    func surface(_ radius: CGFloat = 24) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(LinearGradient(colors: [.white.opacity(0.10), .white.opacity(0.045)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing), in: shape)
            .overlay(shape.strokeBorder(Color.white.opacity(0.09)))
            .shadow(color: .black.opacity(0.3), radius: 18, y: 10)
    }

    func card() -> some View {
        padding(20).frame(maxWidth: .infinity, alignment: .leading).surface()
    }
}

/// The white button of the design.
struct PrimaryButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.black)
            .padding(.horizontal, 20)
            .frame(minHeight: 46)
            .background(Color.white.opacity(configuration.isPressed ? 0.75 : 1),
                        in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}

struct IconTile: View {
    let symbol: String
    var size: CGFloat = 48

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .regular))
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.04)],
                                       startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: size * 0.29, style: .continuous))
    }
}

/// Dark neutral background with soft lights and a fine dot grid.
struct Backdrop: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(white: 0.068), Color(white: 0.036)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [.white.opacity(0.11), .clear], center: UnitPoint(x: 0.12, y: -0.05),
                           startRadius: 0, endRadius: 620)
            RadialGradient(colors: [.white.opacity(0.06), .clear], center: UnitPoint(x: 1.05, y: 0.4),
                           startRadius: 0, endRadius: 560)
            Canvas { context, size in
                var dots = Path()
                for x in stride(from: CGFloat(11), to: size.width, by: 22) {
                    for y in stride(from: CGFloat(11), to: size.height, by: 22) {
                        dots.addEllipse(in: CGRect(x: x, y: y, width: 2, height: 2))
                    }
                }
                context.fill(dots, with: .color(.white.opacity(0.09)))
            }
            .mask(LinearGradient(colors: [.black, .clear], startPoint: .topLeading, endPoint: .center))
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

// MARK: The animated characters of the home screen

/// A horizon of characters in greys, the same field as the approved mock-up.
struct AsciiSky: View {
    var paused = false
    @Environment(\.accessibilityReduceMotion) private var reduced

    private static let glyphs = Array(" =+xX0S8#@").map(String.init)
    private static let shades: [Double] = [0.45, 0.62, 0.8, 0.96]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: paused || reduced)) { timeline in
            let time = reduced ? 0 : timeline.date.timeIntervalSinceReferenceDate
            Canvas(rendersAsynchronously: true) { context, size in
                draw(context, size: size, time: time.truncatingRemainder(dividingBy: 3600))
            }
        }
        .mask(LinearGradient(stops: [.init(color: .black, location: 0.6), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, size: CGSize, time: Double) {
        guard size.width > 0, size.height > 0 else { return }
        let texts = Self.shades.map { shade in
            Self.glyphs.map { glyph in
                context.resolve(Text(glyph).font(.system(size: 15, weight: .light, design: .monospaced))
                    .foregroundColor(Color(white: shade)))
            }
        }
        let cell = CGSize(width: 11, height: 18)
        let aspect = Double(size.width / size.height)
        let span = 0.5 * max(aspect, 1)
        for row in 0..<Int(size.height / cell.height) {
            for column in 0...Int(size.width / cell.width) {
                let x = (CGFloat(column) + 0.5) * cell.width
                let y = (CGFloat(row) + 0.5) * cell.height
                let u = Double(x / size.width), v = 1 - Double(y / size.height)
                let wave = 0.025 * sin(u * 11 + time * 0.3) * cos(v * 9 - time * 0.24)
                let px = (u - 0.5) * aspect + wave, py = v - 0.5 + wave
                let across = px / span
                let edge = py - (-0.17 - 0.2 * across * across + 0.02 * sin(time * 0.6))
                let rim = 0.38 * Self.smooth(-0.135, 0.42, edge)
                let sunX = 0.08 * sin(time * 0.31) * span
                let spread = hypot((px - sunX) / (0.95 * span), (py - 0.58) / 0.75)
                let sky = 0.55 + 0.45 * Self.smooth(0.2, 0.95, spread)
                let blend = Self.smooth(0.18, 0.62, edge)
                let light = rim + (sky - rim) * blend
                let alpha = Self.smooth(0, 0.38, light)
                let luma = alpha * (0.3 + 0.7 * light)
                guard luma > 0.06 else { continue }
                let seed = Self.hash(column, row)
                guard seed < 0.86 else { continue }
                let flicker = (Self.hash(column + Int(time * 9 + seed * 9), row) - 0.5) * 0.08
                let level = min(1, max(0, pow(luma, 0.9) + flicker))
                let glyph = Int((level * Double(Self.glyphs.count - 1)).rounded())
                var copy = context
                copy.opacity = min(1, alpha * (0.35 + 0.5 * seed))
                copy.draw(texts[min(3, Int(level * 4))][glyph], at: CGPoint(x: x, y: y))
            }
        }
    }

    private static func smooth(_ from: Double, _ to: Double, _ value: Double) -> Double {
        let t = min(1, max(0, (value - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }

    private static func hash(_ x: Int, _ y: Int) -> Double {
        let value = sin(Double(x) * 127.1 + Double(y) * 311.7) * 43758.5453
        return value - value.rounded(.down)
    }
}
