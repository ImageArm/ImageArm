# Guide de développement — ImageArm

> Mis à jour le 2026-12-24 (v1.7.0, build 18, plus les corrections non encore publiées)

## Prérequis

| Outil | Version | Installation |
|---|---|---|
| macOS | 14.0+ (Sonoma) | — |
| Xcode | 15+ (Swift 5.9) | App Store / `xcode-select --install` pour les Command Line Tools |
| Homebrew | Dernière | [brew.sh](https://brew.sh) |
| xcodegen | Dernière | `brew install xcodegen` (seulement pour régénérer `ImageArm.xcodeproj` après modification de `project.yml`) |

## Outils d'optimisation embarqués

Les outils CLI sont **embarqués dans le bundle `.app`** (`Contents/MacOS/`) : l'utilisateur final n'installe rien. Ils sont compilés depuis les sources (submodules de `tools/submodules/`) par `tools/Makefile`, puis copiés dans le bundle par le script post-compile de `project.yml` — qui échoue si `tools/bin/` est vide (dossier gitignoré).

```bash
# Sources des outils
git submodule update --init --recursive

# Prérequis de compilation (vérifiés par `make check-deps`)
brew install rust oven-sh/bun/bun cmake autoconf automake pkg-config
rustup target add aarch64-apple-darwin
brew install nasm   # optionnel : SIMD de mozjpeg

# Compiler
cd tools && make && cd ..

# Signer (uniquement avec une identité « Developer ID Application » dans le trousseau)
make -f tools/Makefile sign-tools
```

| Outil | Format | Rôle | Build |
|---|---|---|---|
| pngquant | PNG | Quantization lossy (Maximum/Ultra) | Rust (cargo) |
| oxipng | PNG, ICNS | Recompression lossless | Rust (cargo) |
| jpegtran (mozjpeg) | JPEG | Recompression progressive lossless | CMake |
| cjpeg (mozjpeg) | — | Embarqué mais non utilisé par le pipeline | CMake |
| gifsicle | GIF | Optimisation GIF, lossy en Maximum/Ultra | autotools |
| svgo | SVG | Minification SVG | Bun compile |
| cwebp | WebP | Recompression WebP | CMake (libwebp) |
| tiffutil | TIFF | Recompression LZW | intégré macOS (`/usr/bin`) |
| iconutil | ICNS | Extraction / recompilation `.iconset` | intégré macOS (`/usr/bin`) |

> `pngcrush` est encore compilé par `make tools` (il figure dans `TOOLS` du Makefile) mais n'est plus copié dans le bundle depuis son retrait du pipeline PNG en v1.3.0.

> Si un outil est absent du bundle, `ToolManager` le cherche dans `./tools/bin` (en développement seulement), puis Homebrew (`/opt/homebrew/bin`, `/usr/local/bin`, MacPorts `/opt/local/bin`), `/usr/bin` et les kegs mozjpeg. Les outils manquants sont silencieusement ignorés. L'onglet Réglages ▸ Outils affiche le chemin résolu de chacun.

## Build

```bash
# Build debug (développement)
xcodebuild -project ImageArm.xcodeproj -scheme ImageArm build

# Build release
xcodebuild -project ImageArm.xcodeproj -scheme ImageArm -configuration Release build

# Après modification de project.yml
xcodegen generate
```

Le binaire se trouve dans `DerivedData/` (ou via Xcode : Product → Show Build Folder in Finder).

## Tests

```bash
xcodebuild -project ImageArm.xcodeproj -scheme ImageArm -destination 'platform=macOS' test
```

Suite **XCTest** de **173 tests** répartis dans 13 fichiers de `Tests/ImageArmTests/`. Les 2 `GPUBenchmarkTests` sont skippés tant que le corpus d'images de `Tests/fixtures/benchmark/` est absent (images gitignorées ; seuls les scripts et rapports sont versionnés) — c'est normal. Les tests tournent contre les outils réellement trouvés par `ToolManager` : compiler `tools/bin/` d'abord.

## Lancer l'application

```bash
# Via Xcode
# Ouvrir ImageArm.xcodeproj puis ⌘R

# Ouvrir des fichiers directement
open -a ImageArm image.png dossier/

# Mode headless (sans fenêtre)
/Applications/ImageArm.app/Contents/MacOS/ImageArm --headless image.png dossier/
```

## Packaging et release

Les releases ne passent pas par Archive/Export dans Xcode mais par le script :

```bash
SKIP_NOTARIZE=1 bash tools/scripts/release.sh <version> "<notes>"
```

Il enchaîne : pré-vol (droits push du compte `ImageArm`, outils présents), bump `Info.plist`, `sign-tools`, `xcodegen generate`, build propre + DMG (`make -f tools/Makefile dmg`), vérification des signatures dans le DMG, entrée dans `.omc/wiki/releases.md`, commit + push, GitHub Release, tap Homebrew. Les releases sont publiées **sans notarisation** (choix du mainteneur) : le DMG déclenche l'avertissement Gatekeeper au premier lancement. Procédure détaillée : `.omc/wiki/release-process.md`.

Cibles utiles de `tools/Makefile` (à lancer depuis `tools/`, ou avec `make -f tools/Makefile …`) :

| Cible | Rôle |
|---|---|
| `check-deps` | Vérifie cargo, rustc, cible arm64, bun, cmake (pkg-config, nasm en avertissement) |
| `tools` | Compile les binaires dans `tools/bin/` |
| `sign-tools` / `verify-tools` | Signature Developer ID + Hardened Runtime / vérification |
| `release` | Build Release signé dans `build/ImageArm.app` |
| `dmg` | `release` + DMG via `create-dmg` (`build/ImageArm.dmg`) |
| `notarize` | Notarisation + agrafage du DMG (non utilisée par les releases actuelles) |
| `validate` | `release` + `tools/scripts/validate-release.sh` |
| `clean` | Supprime `tools/bin/` et `build/` |

L'icône est gérée via `Sources/ImageArm/Assets.xcassets/AppIcon.appiconset/`.

## Installation des services système

```bash
# Finder Quick Action + CLI wrapper (~/.local/bin/imagearm)
./install-finder-action.sh
```

Le script copie au besoin l'app dans `/Applications` (ou `~/Applications`), installe le workflow `~/Library/Services/Optimiser avec ImageArm.workflow` et le wrapper.

Après installation :
- **Finder** : clic droit sur image(s) → Actions rapides → « Optimiser avec ImageArm »
- **CLI** : `imagearm image.png` (lance l'app en `--headless` ; nécessite `~/.local/bin` dans le PATH)
- **Terminal** : `open -a ImageArm fichier.png` (mode UI)

## Structure du code

```
Sources/ImageArm/
├── ImageArmApp.swift          # Point d'entrée @main + AppDelegate (open URLs, headless, visibilité barre d'outils)
├── Commands/                  # Menu Optimisation (miroir de la barre d'outils)
├── Models/                    # État et types de données
├── Services/                  # Logique métier (actor, GPU, outils)
├── Views/                     # Interface SwiftUI
└── Utils/                     # Utilitaires, design tokens, identifiants de barre d'outils
```

Voir [Arborescence source](./source-tree-analysis.md) pour le détail complet.

## Conventions

- **Langue de l'UI** : chaînes sources en français, traduites en en, de, nl, it via `Localizable.xcstrings` (`sourceLanguage: fr`). `CFBundleDevelopmentRegion` doit rester `fr` dans `Info.plist` et `project.yml`.
- **Langue des logs** : français
- **Nommage** : conventions Swift standard (camelCase, PascalCase pour les types)
- **Concurrence** : `@MainActor` pour l'UI et les stores, `actor` pour l'optimizer, `Sendable`
- **Logging** : `optiLog()` (fonction globale → `LogStore.shared`)
- **Barre d'outils** : identifiants de `Utils/ToolbarItemID.swift` = contrat de persistance (ajouter, jamais renommer) ; aucun item conditionnel dans `.toolbar(id:)` (utiliser `.disabled()`) ; chaque action doit aussi exister dans `Commands/OptimizationCommands.swift`
- **Tests unitaires** : 13 fichiers dans `Tests/ImageArmTests/` (formats, optimizer, store, headless, barre d'outils, etc.)

## Architecture décisionnelle

| Décision | Choix | Raison |
|---|---|---|
| Pas de sandbox | Modification fichiers in-place | Nécessite accès libre au système de fichiers |
| Pas de dépendances Swift externes | Frameworks Apple uniquement | Frameworks Apple suffisants, simplicité |
| Outils CLI embarqués | Compilés depuis les sources, copiés dans `Contents/MacOS/` | Rien à installer pour l'utilisateur |
| Actor pour l'optimizer | Swift actor | Isolation concurrence pour les processus externes |
| Metal inline shaders | String source compilée runtime | Évite la complexité d'un bundle .metallib |
| Pipeline compétitif | keepBest() | Le plus petit résultat gagne, maximise la compression |
| Outils CLI optionnels | Dégradation gracieuse | L'app reste fonctionnelle sans un outil donné |
| preserveMetadata | Toggle global AppStorage (défaut `true`) | Préserve EXIF/ICC/commentaires — cwebp : flag `-metadata all` (inverse) ; svgo : config `.mjs` dans le dossier temporaire ; PNG : textes et Exif remis après pngquant. L'orientation est gardée dans tous les cas |
| Contenu avant gain | Photo intacte dès qu'un contenu supplémentaire est présent ou douteux | Un fichier amputé est toujours plus petit, donc gagnerait ; seul un aperçu identifié peut être perdu |
| Registre des lots | `claims` + `drainingTasks` dans `ImageStore` | Un fichier n'est jamais traité deux fois en parallèle (v1.7.0) |

## Notarisation

Non utilisée pour les releases actuelles (`SKIP_NOTARIZE=1`). Le chemin existe toutefois : sans `SKIP_NOTARIZE`, `release.sh` signe le DMG, le soumet avec `notarytool` (profil de trousseau `AC_PASSWORD`, surchargeable via `KEYCHAIN_PROFILE`), agrafe le ticket et contrôle le DMG avec `spctl`. Voir `.omc/wiki/release-process.md`.
