# Vision-Pro pour iPad et iPhone

Client SwiftUI du protocole v1 pour l’agent Windows : câble USB ou Wi‑Fi local (WebRTC). iOS et iPadOS 17.0 minimum, mode Swift 5, familles 1 et 2. Le rendu Liquid Glass nécessite iOS 26 et le compilateur Swift 6.2 ou ultérieur. Les versions antérieures utilisent le matériau translucide système.

## Compiler et tester

Il faut un Mac sous macOS 15.6 ou ultérieur, Xcode 26.x, un simulateur iPad et XcodeGen. Un Mac limité à macOS 13 ou 14 ne peut pas installer Xcode 26. Swift Package Manager télécharge stasel/WebRTC 159.0.0.

Depuis une copie complète du dépôt, cette commande installe ce qui manque (Homebrew doit être présent), compile et lance les tests :

```sh
bash apps/ipad-native/setup-mac.sh
```

Apple demande un compte Apple pour télécharger Xcode. Ensuite, ouvrir `VisionPro.xcodeproj` et choisir le schéma VisionPro. Le projet Xcode est généré par XcodeGen et n’est pas versionné. Pour un appareil physique, choisir son équipe de signature et un identifiant de bundle disponible.

Sans Mac, le workflow [iPad native](../../.github/workflows/ipad-native.yml) compile sur `macos-26` à chaque envoi sur `feature/ipad-native` : version Release pour appareil, tests XCTest sur simulateur iPad, puis contrôle du paquet. L’archive `VisionPro-unsigned` contient `VisionPro.ipa`, à signer avant installation. Si GitHub n’attribue pas de Mac, le message est « The job was not acquired by Runner » : ce n’est pas une erreur du code.

## Câble USB (liaison prioritaire)

L’iPad relié au PC par USB‑C (ou Lightning) reçoit la vidéo et renvoie le stylet, le tactile et le clavier par le câble, sans Wi‑Fi, partage de connexion ni adresse réseau.

1. Sur Windows, installez **Appareils Apple** (Microsoft Store), puis ouvrez Vision-Pro.
2. Branchez l’iPad et touchez **Se fier à cet ordinateur** si iPadOS le demande.
3. Ouvrez Vision-Pro sur l’iPad : la carte **Câble USB** affiche le nom du PC.
4. La première fois, ouvrez **Jumelage** sur Windows, touchez **Jumeler** sur l’iPad et saisissez le code.

Le service Apple (usbmux, `127.0.0.1:27015` sur Windows) relie l’agent au port de bouclage 47810 de l’app. La connexion TLS 1.3 reste chiffrée et épinglée de bout en bout ; les images H.264 et les entrées y circulent en messages AES-GCM. Le PC n’envoie pas plus de trois images non acquittées : la latence ne s’accumule pas.

En réglage **Automatique**, le câble passe en premier. S’il est absent ou ne répond pas, l’app utilise le Wi‑Fi local ; une session Wi‑Fi repasse sur le câble dès qu’on le branche.

## Premier jumelage en Wi‑Fi

1. Sur Windows, ouvrez **Jumelage**.
2. Sur l’iPad, sur le même réseau, ouvrez **Jumelage** et choisissez le PC détecté.
3. Saisissez les six chiffres affichés sur Windows.
4. Comparez le nombre de sécurité sur les deux écrans, puis autorisez l’iPad sur le PC.

L’app garde la clé de l’appareil et l’empreinte du PC dans le trousseau. La découverte utilise Bonjour et le port local 47800.

## Session

Le port 47800 sert HTTPS et WSS sur /ws. La vidéo WebRTC utilise les candidats locaux et privilégie H.264. L’offre signale HEVC ou AV1 uniquement si présents dans le SDP. Le profil de qualité s’applique à la prochaine connexion. Le bouton de cadrage envoie le raccourci de l’application : point du pavé numérique dans Blender, F dans Maya, Houdini et ZBrush, Ctrl+0 dans Photoshop. Le logiciel concerné doit être au premier plan sur le PC.

Les mouvements et le curseur utilisent le canal non ordonné. Les boutons, le clavier, la molette, les transitions tactiles et les échantillons de contact Pencil utilisent le canal fiable. Le flux tactile accepte dix contacts. La permission de contrôle est imposée par le PC.

## Limites et vérifications

Les tests couvrent les vecteurs cryptographiques, les erreurs, les états, le QR, le format binaire, les permissions, le pont USB sur bouclage et la génération locale d’une offre WebRTC. Le parcours câble côté Windows est vérifié avec un iPad simulé (`packages/protocol/test/e2e-cable.ts`).

Le modèle de l’Apple Pencil n’est pas communiqué par iPadOS : l’app le déduit des fonctions observées (pression, survol, double toucher, serrage, rotation).

Le câble est utilisé au quotidien sur un iPad réel. Restent à vérifier sur matériel : HEVC et AV1 en Wi‑Fi, et la vibration de l’Apple Pencil Pro. Les raccourcis interceptés par iOS peuvent ne pas être transmis. La saisie clavier suit les codes physiques HID. Le curseur distant utilise une forme unique. L’app native ne gère ni le relais Internet ni la rotation de clé.

## Roue des outils

La roue s’ouvre en serrant l’Apple Pencil Pro, avec le bouton de la barre d’outils, ou par double toucher si ce geste est choisi dans les réglages. Elle existe pour Blender, Maya, Houdini, ZBrush et Photoshop, prend la couleur de l’application et se ferme quand le PC la quitte.

- **Choisir** : touchez un outil, ou glissez vers lui et relâchez.
- **Ouvrir un sous-menu** : touchez-le, ou restez dessus. Rester au centre revient en arrière.
- **Régler l’ouverture** : *Réglages → Roue des outils*. *En restant dessus* (0,5 à 3 s, 2 s par défaut) ou *Au toucher seulement*. Il faut être sur l’icône, pas seulement dans sa direction.
- **Vibration** : un tic très léger confirme l’ouverture d’un sous-menu. Un iPad ne vibre pas lui-même : c’est l’Apple Pencil Pro qui le joue (iPadOS 17.5 ou ultérieur). Un iPhone vibre directement.
- **Modifier** : appui long sur un outil de la roue, ou depuis les réglages de l’iPad ou de Windows. La modification la plus récente l’emporte. Le délai d’ouverture reste propre à l’iPad.

Les modes, pinceaux et primitives de Blender viennent d’un module que Vision-Pro installe sur le PC quand la détection de l’application active est activée (redémarrer Blender une fois).

## Gestes et tablette graphique

Dans Blender et Maya, un doigt trace une sélection, deux déplacent la vue, trois la font tourner et le pincement zoome. Dans les autres applications, les doigts sont de vrais contacts tactiles sur le PC.

Le réglage *Sans vidéo* transforme l’iPad en tablette graphique.
