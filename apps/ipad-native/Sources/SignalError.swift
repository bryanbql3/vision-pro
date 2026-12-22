import Foundation

struct SignalError: LocalizedError {
    let code: String
    init(_ code: String) { self.code = code }

    var errorDescription: String? { message(english: UserDefaults.standard.string(forKey: "language") == "en") }

    func message(english: Bool) -> String {
        let pair: (String, String)
        switch code {
        case "qr": pair = ("Caméra indisponible ou QR invalide.", "Camera unavailable or invalid QR.")
        case "wrong_code": pair = ("Code incorrect. Relancez le jumelage sur l’iPad.", "Wrong code. Start pairing again on your iPad.")
        case "code": pair = ("Entrez les six chiffres du PC.", "Enter the six digits from the PC.")
        case "version": pair = ("Version incompatible.", "Incompatible version.")
        case "rate_limited": pair = ("Trop de tentatives. Patientez.", "Too many attempts. Please wait.")
        case "locked_out": pair = ("Accès temporairement bloqué.", "Access temporarily locked.")
        case "unknown_device": pair = ("Appareil inconnu. Refaire le jumelage.", "Unknown device. Pair again.")
        case "revoked": pair = ("Accès révoqué.", "Access revoked.")
        case "bad_signature": pair = ("Signature du PC invalide.", "Invalid PC signature.")
        case "pairing_disabled": pair = ("Activez le jumelage sur le PC.", "Enable pairing on the PC.")
        case "pairing_busy": pair = ("Jumelage déjà en cours.", "Pairing already in progress.")
        case "denied": pair = ("Jumelage refusé.", "Pairing denied.")
        case "expired": pair = ("Session ou code expiré.", "Session or code expired.")
        case "not_local": pair = ("Utilisez le réseau local du PC.", "Join the PC’s local network.")
        case "internal": pair = ("Erreur interne du PC.", "Internal PC error.")
        case "pin": pair = ("Empreinte du PC ou de l’autorité invalide.", "Invalid PC or authority fingerprint.")
        case "vault": pair = ("Trousseau indisponible.", "Keychain unavailable.")
        case "network": pair = ("Connexion impossible. Vérifiez le réseau et le certificat.", "Connection failed. Check network and certificate.")
        case "cable": pair = ("Liaison par câble indisponible. Ouvrez Vision-Pro sur le PC et rebranchez le câble.", "Cable link unavailable. Open Vision-Pro on the PC and plug the cable back in.")
        case "media": pair = ("Vidéo indisponible.", "Video unavailable.")
        default: pair = ("Message de protocole invalide.", "Invalid protocol message.")
        }
        return english ? pair.1 : pair.0
    }
}
