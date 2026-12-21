# Vision-Pro pour iPad et iPhone

Jalon A. La cible SwiftUI affiche un écran hors connexion. CryptoKit implémente les primitives du protocole v1. Aucun jumelage ni transport réseau à ce stade.

## Compilation

Depuis la racine du dépôt sur macOS avec Xcode 26.x, un simulateur iPad et XcodeGen installé via Homebrew, exécuter

```sh
cd apps/ipad-native
xcodegen generate
open VisionPro.xcodeproj
```

Choisir le schéma VisionPro et un simulateur iPad. Cmd+B compile et Cmd+U lance XCTest. Le projet cible iOS 17.0, familles 1 et 2, en mode Swift 5. Conserver le dépôt complet car les tests chargent directement le fichier vectors.json de l’agent Rust.

## Validation

Le workflow GitHub Actions iPad native compile en Release pour appareil, exécute les tests sur simulateur puis publie VisionPro-unsigned contenant VisionPro.ipa. Le paquet nécessite une signature et un profil adaptés avant installation.

Les vecteurs vérifient les dérivations et la trame exacte. Les tests P-256 utilisent des clés éphémères indépendantes. Les instances de FrameCipher sont réservées à un seul sens et doivent être utilisées en série. Les essais réseau, vidéo, codecs et Apple Pencil nécessiteront les jalons suivants et du matériel réel.
