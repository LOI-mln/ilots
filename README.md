# Îlots

Barre de menus native pour macOS, écrite en Swift (AppKit + SwiftUI). Elle remplace la barre du Mac par des îlots flottants dont les couleurs suivent le fond d'écran.

## Origine

Îlots est parti d'une configuration [SketchyBar](https://github.com/FelixKratz/SketchyBar) en Lua, le projet de Felix Kratz qui permet de construire sa propre barre sur macOS. Cette app en reprend l'idée et la disposition, réécrites en Swift natif, et lit encore le fichier de couleurs de cette configuration.

## Ce qu'elle affiche

- **Pomme** : un clic laisse apparaître la vraie barre de menus de macOS.
- **Bureaux** : un îlot par bureau yabai, avec les icônes des apps ouvertes ; clic pour y aller, défilement pour passer de l'un à l'autre.
- **App au premier plan**.
- **Réseau, processeur, mémoire** : un clic ouvre un menu détaillé façon Centre de contrôle (graphiques, cœurs, apps les plus gourmandes, purge du cache).
- **Wi-Fi et batterie** : ouvrent le vrai menu Wi-Fi et le vrai Centre de contrôle.
- **Date** : ouvre un calendrier avec les événements du jour.

En plein écran, la barre cache celle du Mac et apparaît quand le pointeur touche le haut de l'écran.

## Prérequis

- macOS 14 ou plus récent, Xcode ou les outils en ligne de commande (Swift 5.9+).
- [yabai](https://github.com/koekeishiya/yabai) pour la liste des bureaux.
- Un fichier de couleurs `~/.config/sketchybar/colors.lua` (lignes `nom = 0xAARRGGBB`), par exemple généré par matugen à partir du fond d'écran. Sans lui, la barre utilise une palette par défaut.

## Compiler et lancer

```bash
./build.sh
```

Le script compile, assemble `build/Ilots.app`, signe l'app et relance la barre si l'agent de connexion est installé.

Pour la lancer à l'ouverture de session, créer `~/Library/LaunchAgents/local.ilots.bar.plist` qui exécute `build/Ilots.app/Contents/MacOS/Ilots` (chemin absolu), puis :

```bash
launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/local.ilots.bar.plist
```

## Autorisations

- **Accessibilité** : nécessaire pour ouvrir le Centre de contrôle et le menu Wi-Fi.
- **Calendriers** : demandée seulement au clic sur le bouton du menu de la date.

Avec une signature ad hoc, macOS oublie l'autorisation Accessibilité à chaque compilation. `build.sh` utilise le certificat de signature local « Ilots Local Code Signing » s'il existe dans le trousseau, ce qui la rend durable.

## Réglages

Fichier facultatif `~/.config/ilots/config.json` :

```json
{
  "style": "single",
  "fullscreen": false
}
```

- `style` : `"single"` pour une seule longue gélule au lieu des îlots.
- `fullscreen` : `false` pour ne pas afficher la barre en plein écran.

## Organisation du code

| Fichier | Rôle |
| --- | --- |
| `main.swift` | Application, fenêtres de la barre, plein écran, menus détaillés |
| `Views.swift` | Les îlots de la barre |
| `Theme.swift`, `Backdrop.swift` | Couleurs et fond d'écran |
| `Stats.swift` | Processeur, mémoire, réseau, batterie |
| `Spaces.swift` | Bureaux yabai et apps ouvertes |
| `WindowServer.swift` | Une fenêtre de barre par bureau |
| `SystemMenus.swift` | Centre de contrôle et menu Wi-Fi |
| `Details.swift`, `DetailViews.swift` | Données et vues des menus détaillés |
| `CalendarEvents.swift` | Événements du calendrier |
| `MouseArea.swift` | Survol, clics et défilement |

## Mise au point

- Journal : `/tmp/ilots.err.log` quand la barre tourne via l'agent de connexion.
- Rendu hors écran : `.build/release/Ilots --snapshot barre.png` et `--snapshot-detail cpu|memory|network|calendar menu.png`.
