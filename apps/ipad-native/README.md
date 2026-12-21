# Vision-Pro pour iPad et iPhone

Client SwiftUI du protocole v1 pour l’agent Windows avec WebRTC. iOS et iPadOS 17.0 minimum, mode Swift 5, familles 1 et 2. Le rendu Liquid Glass nécessite iOS 26 et le compilateur Swift 6.2 ou ultérieur. Les versions antérieures utilisent le matériau translucide système.

## Compiler et tester

Utiliser le dépôt complet, macOS, Xcode 26.x, un simulateur iPad et XcodeGen. Swift Package Manager télécharge stasel/WebRTC 159.0.0. Les tests chargent directement `agent/crates/vp-agent/tests/vectors.json`. Le projet Xcode généré reste local.

```sh
brew install xcodegen
cd apps/ipad-native
xcodegen generate
open VisionPro.xcodeproj
```

Choisir le schéma VisionPro et un simulateur iPad. Cmd+B compile et Cmd+U lance les tests. Pour un appareil physique, choisir son équipe de signature et un identifiant de bundle disponible.

Le workflow [iPad native](../../.github/workflows/ipad-native.yml) s’exécute sur macos-latest à chaque envoi sur feature/ipad-native. Il compile en Release pour appareil, exécute XCTest sur iPad et vérifie le paquet et le framework WebRTC. L’archive VisionPro-unsigned contient VisionPro.ipa. Elle ne s’installe pas sans signature et profil Apple adaptés.

## Premier jumelage

1. Sur le PC Windows, ouvrir le jumelage de l’agent Vision-Pro v1 et garder cette fenêtre ouverte. Les deux appareils doivent pouvoir communiquer sur le LAN.
2. Sur ce même PC, consulter la valeur **Authority SHA-256** de la page locale de configuration de l’agent à `http://127.0.0.1:47801/` si elle est accessible. En cas de filtrage du bouclage, utiliser l’adresse locale du PC sur ce même PC. Transcrire les 32 octets hexadécimaux, avec ou sans séparateurs. Ne pas prendre cette valeur depuis une page HTTP distante non vérifiée. Le QR v1 contient l’identité de l’agent et ne transporte pas cette empreinte TLS.
3. Dans Jumelage, autoriser le réseau local. Scanner le QR HTTPS du PC avec la caméra ou sélectionner un hôte Bonjour et saisir l’empreinte d’identité affichée dans À propos sur le PC ainsi que le code temporaire. Le mode manuel vérifie les 16 premiers octets de l’identité et récupère son empreinte complète via /api/info sous TLS épinglé.
4. Renseigner l’empreinte de l’autorité et toucher Jumeler. Comparer les deux SAS. Accepter sur Windows uniquement si les nombres concordent. Sinon, interrompre la connexion.
5. Le Keychain conserve une identité P-256 par PC et les empreintes après validation. Toucher la ligne du PC dans Accueil pour le reconnecter. L’état reflète la session courante, sans sondage de disponibilité.

## Session

Le port 47800 sert HTTPS et WSS sur /ws. La vidéo WebRTC utilise les candidats locaux et privilégie H.264. L’offre signale HEVC ou AV1 uniquement si présents dans le SDP. Le profil de qualité s’applique à la prochaine connexion. Le bouton du profil en session envoie le raccourci de cadrage de Blender (point du pavé numérique), Maya (F) ou Photoshop (Ctrl+0). Le logiciel concerné doit être au premier plan sur le PC.

Les mouvements et le curseur utilisent le canal non ordonné. Les boutons, le clavier, la molette, les transitions tactiles et les échantillons de contact Pencil utilisent le canal fiable. Le flux tactile accepte dix contacts. La permission de contrôle est imposée par le PC.

## Limites et vérifications

Les tests couvrent les vecteurs cryptographiques, les erreurs, les états, le QR, le format binaire, les permissions et la génération locale d’une offre WebRTC. Ils ne constituent pas une session de bout en bout avec Windows.

Vérifier sur matériel le premier jumelage et la reconnexion, les certificats réels, la découverte Bonjour, le scan, la vidéo Metal, HEVC et AV1, les périphériques, la pression et l’inclinaison du Pencil. Les raccourcis interceptés par iOS peuvent ne pas être transmis. La saisie clavier suit les codes physiques HID. Le curseur distant utilise une forme unique. Aucun relais Internet, serveur TURN ni gestion graphique de rotation de clé n’est fourni.
