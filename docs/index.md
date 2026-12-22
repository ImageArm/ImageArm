# ImageArm — Index de la documentation projet

> Mis à jour le 2026-12-21 | v1.7.0 (build 18) | Swift 5.9 / SwiftUI / macOS 14+

## Vue rapide

| Attribut | Valeur |
|---|---|
| **Type** | Monolithe — application desktop macOS |
| **Langage** | Swift 5.9 |
| **Framework** | SwiftUI (macOS 14+ Sonoma) |
| **Architecture** | MVVM simplifié + Services Actor + Pipeline compétitif |
| **GPU** | Encodage matériel JPEG/HEIF/AVIF via ImageIO (shaders Metal compilés mais plus utilisés par le pipeline) |
| **Point d'entrée** | `Sources/ImageArm/ImageArmApp.swift` |
| **Dépendances Swift** | Aucune (frameworks Apple uniquement) |
| **Outils CLI embarqués** | pngquant, oxipng, mozjpeg (cjpeg/jpegtran), gifsicle, svgo, cwebp — plus `tiffutil` et `iconutil` fournis par macOS |
| **Formats** | PNG, JPEG, HEIF/HEIC, GIF, TIFF, AVIF, SVG, WebP, ICNS |
| **Tests** | 133 tests XCTest (2 `GPUBenchmarkTests` skippés sans corpus d'images) |
| **Distribution** | GitHub Releases (DMG non notarié) + Homebrew Cask `imagearm/tap/imagearm` |
| **Localisation** | 5 langues (fr, en, de, nl, it) |

## Documentation générée

- [Vue d'ensemble du projet](./project-overview.md) — Description, fonctionnalités, structure
- [Architecture](./architecture.md) — Architecture technique, pipelines d'optimisation, GPU Metal, concurrence
- [Arborescence source](./source-tree-analysis.md) — Arbre annoté, répertoires critiques, statistiques
- [Gestion d'état](./state-management.md) — Stores SwiftUI, flux de données, persistance
- [Composants UI](./ui-component-inventory.md) — Inventaire complet des vues et sous-composants
- [Guide de développement](./development-guide.md) — Build, tests, run, release, installation, conventions

## Documentation existante

- [README.md](../README.md) — Présentation utilisateur bilingue (FR/EN)
- [CLAUDE.md](../CLAUDE.md) — Instructions pour Claude Code (guide du projet, règles à jour)
- `.omc/wiki/` — Wiki interne : architecture, procédure de release, bugs connus, historique des releases

## Pour démarrer

```bash
# Build
xcodebuild -project ImageArm.xcodeproj -scheme ImageArm build

# Build release
xcodebuild -project ImageArm.xcodeproj -scheme ImageArm -configuration Release build

# Compiler les outils CLI embarqués (nécessite Rust, Bun, CMake, autotools)
git submodule update --init --recursive
cd tools && make && cd ..

# Release (DMG, GitHub Release, tap Homebrew) — sans notarisation
SKIP_NOTARIZE=1 bash tools/scripts/release.sh <version> "<notes>"

# Installer le service Finder + CLI
./install-finder-action.sh

# Lancer les tests
xcodebuild -project ImageArm.xcodeproj -scheme ImageArm -destination 'platform=macOS' test
```
