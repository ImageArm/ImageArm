# Vue d'ensemble du projet — ImageArm

> Mis à jour le 2026-12-21 (v1.7.0, build 18)

## Description

ImageArm est une application macOS native (SwiftUI) qui optimise des images en lot (PNG, JPEG, HEIF/HEIC, GIF, TIFF, AVIF, SVG, WebP, ICNS) en utilisant un pipeline de compétition entre outils CLI embarqués et encodage matériel (ImageIO / Metal). L'interface est rédigée en français et traduite en anglais, allemand, néerlandais et italien.

## Résumé technique

| Attribut | Valeur |
|---|---|
| **Type** | Application desktop macOS |
| **Langage** | Swift 5.9 |
| **Framework** | SwiftUI (macOS 14+ / Sonoma) |
| **Architecture** | Monolithe, MVVM simplifié + Services Actor |
| **Dépendances Swift** | Aucune (frameworks Apple uniquement) |
| **GPU** | Encodage matériel JPEG/HEIF/AVIF via ImageIO |
| **Outils CLI** | pngquant, oxipng, mozjpeg (cjpeg/jpegtran), gifsicle, svgo, cwebp — embarqués dans le .app ; `tiffutil` et `iconutil` fournis par macOS |
| **Packaging** | `tools/scripts/release.sh` → DMG (`create-dmg`), GitHub Release, tap Homebrew — publié sans notarisation |
| **Tests** | 133 tests XCTest |
| **Localisation** | 5 langues : fr, en, de, nl, it (via Localizable.xcstrings) |

## Fonctionnalités principales

1. **Optimisation multi-format** : PNG, JPEG, HEIF/HEIC, GIF, TIFF, AVIF, SVG, WebP, ICNS
2. **Pipeline compétitif** : plusieurs outils s'exécutent et le plus petit résultat gagne
3. **4 niveaux d'optimisation** : Rapide, Standard, Maximum, Ultra
4. **Accélération matérielle** : encodage JPEG/HEIF/AVIF via ImageIO (la quantization PNG par shader Metal a été retirée en v1.3.0)
5. **Traitement en lot** : glisser-déposer, sélecteur de fichiers (⌘O), dossiers récursifs (fichiers cachés et contenu des paquets ignorés), dédoublonnage par chemin réel
6. **Concurrence configurable** : 2, 4, 8 ou 16 optimisations simultanées (TaskGroup) ; un fichier n'est jamais traité deux fois en parallèle
7. **Qualité personnalisable** : override lossy/lossless, sliders qualité PNG/JPEG
8. **Console de logs** : journal d'activité temps réel intégré avec copie presse-papier en un clic
9. **Intégration Finder** : Quick Action (clic droit) + CLI wrapper
10. **Modification in-place** : remplacement atomique avec backup → trash
11. **Mode headless** : `imagearm *.png` (wrapper) ou `ImageArm --headless *.png` pour scripts et CI
12. **Notifications macOS** : alerte en fin de traitement en mode headless ; son de fin de lot en mode fenêtre (désactivable, v1.7.0)
13. **Multi-langues** : interface en français, anglais, allemand, néerlandais et italien
14. **Écran d'accueil** : WelcomeOverlay au premier lancement
15. **Soutien Ko-fi** : lien de donation intégré dans l'interface
16. **Outils CLI embarqués** : compilés et signés dans le .app (pas besoin de Homebrew)
17. **Barre d'outils personnalisable** : masquable (⌥⌘T), personnalisable, disposition mémorisée par macOS
18. **Menu Optimisation** : Optimiser tout (⌘↩), Arrêter (⌘.), niveau, Vider la liste (⇧⌘⌫), Vider les terminés ; console via ⇧⌘L
19. **Préservation** : dates et métadonnées conservées par défaut

## Structure du dépôt

| Répertoire/Fichier | Rôle |
|---|---|
| `Sources/ImageArm/` | Code source Swift (20 fichiers) |
| `Sources/ImageArm/Models/` | Modèles de données et état (5 fichiers) |
| `Sources/ImageArm/Services/` | Logique métier : optimizer, GPU, tool manager (3 fichiers) |
| `Sources/ImageArm/Views/` | Interface SwiftUI (7 fichiers) |
| `Sources/ImageArm/Commands/` | Menu Optimisation (1 fichier) |
| `Sources/ImageArm/Utils/` | Utilitaires (3 fichiers) |
| `Sources/ImageArm/Localizable.xcstrings` | Traductions multi-langues (fr, en, de, nl, it) |
| `Sources/ImageArm/Credits.rtf` | Crédits de l'application |
| `project.yml` | Configuration xcodegen (génère ImageArm.xcodeproj) |
| `ImageArm.xcodeproj` | Projet Xcode (généré par xcodegen) |
| `Info.plist` | Info.plist de l'application (racine du projet) |
| `ImageArm.entitlements` | Entitlements macOS (pas de sandbox, GPU) |
| `Tests/ImageArmTests/` | Tests XCTest (13 fichiers, 133 tests) |
| `tools/` | Build system outils CLI embarqués (Makefile, scripts, submodules, bin/) |
| `install-finder-action.sh` | Installation Finder Quick Action + CLI wrapper `~/.local/bin/imagearm` |
| `Sources/ImageArm/Assets.xcassets/` | Ressources (icônes, assets) |

## Liens vers la documentation détaillée

- [Architecture](./architecture.md) — Architecture technique détaillée, pipelines, GPU, concurrence
- [Arborescence source](./source-tree-analysis.md) — Arbre annoté et répertoires critiques
- [Gestion d'état](./state-management.md) — Stores, flux de données, persistance
- [Composants UI](./ui-component-inventory.md) — Inventaire complet des vues SwiftUI
- [Guide de développement](./development-guide.md) — Build, tests, run, release, outils requis
