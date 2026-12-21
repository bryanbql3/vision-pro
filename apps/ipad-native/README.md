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

Démarrez l’agent Windows et ouvrez **Connecter un appareil**. Sur le même réseau, ouvrez **Jumelage** dans Record OS et sélectionnez le PC détecté. Saisissez les six chiffres affichés sur Windows. Comparez ensuite le nombre de sécurité affiché sur les deux appareils, puis autorisez la demande sur le PC. L’application mémorise la clé de l’appareil et l’empreinte du PC après validation du code et approbation Windows. Ce parcours nécessite une annonce Bonjour active et le port local 47800.


## Session

Le port 47800 sert HTTPS et WSS sur /ws. La vidéo WebRTC utilise les candidats locaux et privilégie H.264. L’offre signale HEVC ou AV1 uniquement si présents dans le SDP. Le profil de qualité s’applique à la prochaine connexion. Le bouton du profil en session envoie le raccourci de cadrage de Blender (point du pavé numérique), Maya (F) ou Photoshop (Ctrl+0). Le logiciel concerné doit être au premier plan sur le PC.

Les mouvements et le curseur utilisent le canal non ordonné. Les boutons, le clavier, la molette, les transitions tactiles et les échantillons de contact Pencil utilisent le canal fiable. Le flux tactile accepte dix contacts. La permission de contrôle est imposée par le PC.

## Limites et vérifications

Les tests couvrent les vecteurs cryptographiques, les erreurs, les états, le QR, le format binaire, les permissions et la génération locale d’une offre WebRTC. Ils ne constituent pas une session de bout en bout avec Windows.

Vérifier sur matériel le premier jumelage et la reconnexion, les certificats réels, la découverte Bonjour, le scan, la vidéo Metal, HEVC et AV1, les périphériques, la pression et l’inclinaison du Pencil. Les raccourcis interceptés par iOS peuvent ne pas être transmis. La saisie clavier suit les codes physiques HID. Le curseur distant utilise une forme unique. Aucun relais Internet, serveur TURN ni gestion graphique de rotation de clé n’est fourni.
