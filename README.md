<p align="center">
  <img src="logo.png" width="168" alt="Logo d'Îlots : trois îlots flottants">
</p>

<h1 align="center">Îlots</h1>

<p align="center">
  Une barre de menus native pour macOS, en Swift.<br>
  Des îlots flottants aux couleurs du fond d'écran, avec des menus détaillés façon Centre de contrôle.
</p>

---

## En bref

Îlots remplace la barre de menus du Mac par une rangée d'îlots : les bureaux et leurs apps à gauche, les mesures du système, le Wi-Fi, la batterie et la date à droite. Tout est dessiné en AppKit et SwiftUI, sans script qui tourne en boucle : au repos, la barre consomme autour de 1 % d'un cœur.

## Ce que fait chaque îlot

| Îlot | Affiche | Au clic |
| --- | --- | --- |
| Pomme | Le logo | Laisse apparaître la vraie barre de menus de macOS |
| Bureaux | Un îlot par bureau, avec les icônes des apps ouvertes | Va sur ce bureau ; le défilement passe au bureau voisin |
| App active | L'app au premier plan | — |
| Réseau | Débits d'envoi et de réception | Menu : graphique, adresse IP, signal Wi-Fi, apps qui utilisent le réseau |
| Processeur | Charge en pourcentage | Menu : historique, charge par cœur, apps les plus gourmandes |
| Mémoire | Mémoire utilisée | Menu : répartition, pression, apps et services les plus lourds, bouton Quitter, purge du cache |
| Wi-Fi | État de la connexion | Ouvre le vrai menu Wi-Fi de macOS |
| Batterie | Pourcentage dans l'icône | Ouvre le vrai Centre de contrôle |
| Date | Jour et heure | Menu : calendrier du mois et événements du jour choisi |

Autres comportements :

- **Un îlot par bureau.** Chaque bureau a sa propre fenêtre de barre, qui glisse avec lui pendant les changements de bureau, comme la barre de macOS.
- **Par-dessus la barre du Mac.** La barre se place au-dessus de celle de macOS et peint le haut du fond d'écran pour la cacher : aucun réglage système à changer.
- **Plein écran.** La barre du Mac reste cachée ; celle d'Îlots apparaît sur fond noir quand le pointeur touche le haut de l'écran.
- **Couleurs.** Elles sont relues dès que le fichier de thème change, par exemple quand le fond d'écran change.

## Installation

### Prérequis

- macOS 14 ou plus récent, avec Xcode ou ses outils en ligne de commande (Swift 5.9 ou plus récent).
- [yabai](https://github.com/koekeishiya/yabai) pour la liste des bureaux et de leurs fenêtres.
- Facultatif : un fichier de couleurs (voir [Thème](#thème)). Sans lui, la barre utilise une palette sombre par défaut.

### Compiler

```bash
./build.sh
```

Le script compile le paquet, assemble `build/Ilots.app` avec son icône, signe l'app et relance la barre si l'agent de connexion est installé.

### Lancer à l'ouverture de session

Créer `~/Library/LaunchAgents/local.ilots.bar.plist` en remplaçant le chemin par le vôtre :

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>local.ilots.bar</string>
    <key>ProgramArguments</key>
    <array>
        <string>/chemin/vers/ilots/build/Ilots.app/Contents/MacOS/Ilots</string>
    </array>
    <key>RunAtLoad</key><true/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key><false/>
    </dict>
    <key>LimitLoadToSessionType</key><string>Aqua</string>
    <key>ProcessType</key><string>Interactive</string>
    <key>StandardErrorPath</key><string>/tmp/ilots.err.log</string>
</dict>
</plist>
```

Puis le charger :

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.ilots.bar.plist
```

## Autorisations

| Autorisation | Sert à | Demandée |
| --- | --- | --- |
| Accessibilité | Ouvrir le Centre de contrôle et le menu Wi-Fi | Au premier clic sur la batterie ou le Wi-Fi |
| Calendriers | Afficher les événements dans le menu de la date | Seulement au clic sur le bouton du menu |
| Mot de passe administrateur | Purger le cache mémoire | À chaque purge, par macOS |

### Garder l'autorisation Accessibilité entre deux compilations

Avec une signature ad hoc, macOS considère chaque compilation comme une nouvelle app et oublie l'autorisation. Pour l'éviter, créer une fois un certificat de signature de code auto-signé nommé `Ilots Local Code Signing` (Trousseaux d'accès > Assistant de certification > Créer un certificat, type « Signature de code »). `build.sh` l'utilise dès qu'il existe.

## Thème

Par défaut, la barre lit `~/.config/sketchybar/colors.lua`, un fichier de lignes `nom = 0xAARRGGBB`. Il peut être généré à partir du fond d'écran, par exemple avec [matugen](https://github.com/InioX/matugen).

| Couleur de la barre | Noms lus, dans l'ordre |
| --- | --- |
| Fond | `black`, `bar.bg` |
| Texte | `white` |
| Accent | `text`, `magenta`, `blue` |
| Secondaire | `cyan`, `orange` |
| Tertiaire | `yellow` |
| Texte discret | `grey` |
| Surface des îlots | `popup.bg`, `bg1` |

## Réglages

Fichier facultatif `~/.config/ilots/config.json`, relu à chaud :

```json
{
  "style": "islands",
  "fullscreen": true,
  "colors": "~/.config/sketchybar/colors.lua"
}
```

| Clé | Valeurs | Effet |
| --- | --- | --- |
| `style` | `"islands"` (défaut), `"single"` | Des îlots séparés, ou une seule longue gélule |
| `fullscreen` | `true` (défaut), `false` | Affiche ou non la barre dans les apps en plein écran |
| `colors` | Un chemin | Fichier de couleurs à lire |

## Organisation du code

| Fichier | Rôle |
| --- | --- |
| `main.swift` | Application, fenêtres de la barre, plein écran, ouverture des menus |
| `Views.swift` | Les îlots de la barre |
| `Theme.swift`, `Backdrop.swift` | Couleurs, réglages et fond d'écran |
| `Stats.swift` | Processeur, mémoire, réseau, batterie |
| `Spaces.swift` | Bureaux yabai et apps ouvertes |
| `WindowServer.swift` | Rattache une fenêtre de barre à chaque bureau |
| `SystemMenus.swift` | Centre de contrôle et menu Wi-Fi |
| `Details.swift`, `DetailViews.swift` | Données et vues des menus détaillés |
| `CalendarEvents.swift` | Événements du calendrier |
| `MouseArea.swift` | Survol, clics et défilement |
| `Icon.swift` | Le logo, dessiné en SwiftUI |

## Mise au point

- Journal : `/tmp/ilots.err.log` quand la barre tourne via l'agent de connexion. Il note le démarrage, l'état de l'autorisation Accessibilité, l'ouverture et la fermeture des menus.
- Rendu hors écran de la barre : `.build/release/Ilots --snapshot barre.png`
- Rendu hors écran d'un menu : `.build/release/Ilots --snapshot-detail cpu|memory|network|calendar menu.png`
- Logo : `.build/release/Ilots --icon logo.png 512`
- Écrans et bureaux vus par l'app : `.build/release/Ilots --info`

## Limites connues

- La liste des bureaux dépend de yabai.
- Le rattachement des fenêtres à chaque bureau passe par des fonctions privées du serveur de fenêtres, qu'une mise à jour de macOS peut casser. La barre retombe alors sur une seule fenêtre commune à tous les bureaux.
- Développée et utilisée sur macOS 26 avec un MacBook à encoche. Le comportement en plein écran sur un écran sans encoche n'a pas été testé.

## Origine

Îlots est parti d'une configuration [SketchyBar](https://github.com/FelixKratz/SketchyBar) en Lua, le projet de Felix Kratz qui permet de construire sa propre barre sur macOS. Cette app en reprend l'idée et la disposition, réécrites en Swift natif, et lit encore le fichier de couleurs de cette configuration.
