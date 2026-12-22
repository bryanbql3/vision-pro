# Vision-Pro pour iPad et iPhone

Client SwiftUI du protocole v1 pour l’agent Windows : câble USB ou Wi‑Fi local (WebRTC). iOS et iPadOS 17.0 minimum, mode Swift 5, familles 1 et 2. Le rendu Liquid Glass nécessite iOS 26 et le compilateur Swift 6.2 ou ultérieur. Les versions antérieures utilisent le matériau translucide système.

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

## Câble USB (liaison prioritaire)

L’iPad relié au PC par USB‑C (ou Lightning) reçoit la vidéo et renvoie le stylet, le tactile et le clavier par le câble, sans Wi‑Fi, partage de connexion ni adresse réseau.

1. Sur Windows, installez **Appareils Apple** (Microsoft Store), puis ouvrez Vision-Pro.
2. Branchez l’iPad et touchez **Se fier à cet ordinateur** si iPadOS le demande.
3. Ouvrez Vision-Pro sur l’iPad : la carte **Câble USB** affiche le nom du PC.
4. La première fois, ouvrez **Connecter un appareil** sur Windows, touchez **Jumeler** et saisissez le code.

Le service Apple (usbmux, `127.0.0.1:27015` sur Windows) relie l’agent au port de bouclage 47810 de l’app. La connexion TLS 1.3 reste chiffrée et épinglée de bout en bout ; les images H.264 et les entrées y circulent en messages AES-GCM. Le PC n’envoie pas plus de trois images non acquittées : la latence ne s’accumule pas.

En réglage **Automatique**, le câble passe en premier. S’il est absent ou ne répond pas, l’app utilise le Wi‑Fi local ; une session Wi‑Fi repasse sur le câble dès qu’on le branche.

## Premier jumelage

Démarrez l’agent Windows et ouvrez **Connecter un appareil**. Sur le même réseau, ouvrez **Jumelage** dans Vision-Pro et sélectionnez le PC détecté. Saisissez les six chiffres affichés sur Windows. Comparez ensuite le nombre de sécurité affiché sur les deux appareils, puis autorisez la demande sur le PC. L’application mémorise la clé de l’appareil et l’empreinte du PC après validation du code et approbation Windows. Ce parcours nécessite une annonce Bonjour active et le port local 47800.


## Session

Le port 47800 sert HTTPS et WSS sur /ws. La vidéo WebRTC utilise les candidats locaux et privilégie H.264. L’offre signale HEVC ou AV1 uniquement si présents dans le SDP. Le profil de qualité s’applique à la prochaine connexion. Le bouton du profil en session envoie le raccourci de cadrage de Blender (point du pavé numérique), Maya (F) ou Photoshop (Ctrl+0). Le logiciel concerné doit être au premier plan sur le PC.

Les mouvements et le curseur utilisent le canal non ordonné. Les boutons, le clavier, la molette, les transitions tactiles et les échantillons de contact Pencil utilisent le canal fiable. Le flux tactile accepte dix contacts. La permission de contrôle est imposée par le PC.

## Limites et vérifications

Les tests couvrent les vecteurs cryptographiques, les erreurs, les états, le QR, le format binaire, les permissions, le pont USB sur bouclage et la génération locale d’une offre WebRTC. Le parcours câble côté Windows est vérifié avec un iPad simulé (`packages/protocol/test/e2e-cable.ts`).

Le modèle de l’Apple Pencil n’est pas communiqué par iPadOS : l’app le déduit des fonctions observées (pression, survol, double toucher, serrage, rotation).

Vérifier sur matériel le câble et le débit, le premier jumelage et la reconnexion, les certificats réels, la découverte Bonjour, le scan, la vidéo Metal, HEVC et AV1, les périphériques, la pression et l’inclinaison du Pencil. Les raccourcis interceptés par iOS peuvent ne pas être transmis. La saisie clavier suit les codes physiques HID. Le curseur distant utilise une forme unique. Aucun relais Internet, serveur TURN ni gestion graphique de rotation de clé n’est fourni.

## Action ring

- Opens with an Apple Pencil Pro squeeze, the toolbar button, or a double tap if chosen in the
  settings, only while Blender, Maya, ZBrush or Photoshop is in front on the PC. It takes the
  application's colour and closes when the PC leaves it.
- Slide towards a seat or tap it. Resting on a section opens it, resting on the centre goes back
  (Blender and Maya also leave edit/component mode). Hold a tool to replace its shortcut.
- Blender modes, brushes and primitives come from an add-on that Vision-Pro installs on the PC while
  "Detect active creative app" is on (restart Blender once).
- Labels and shortcuts are editable in the iPad settings or in Windows (Input); the newest edit wins.
- In Blender and Maya one finger draws a selection box, two move the view, three orbit, a pinch zooms.
- "No picture" turns the iPad into a drawing tablet (also available in Windows: Display).
