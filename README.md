<p align="center">
  <img src="Sources/ImageArm/Assets.xcassets/AppIcon.appiconset/icon_256.png" width="128" alt="ImageArm icon">
</p>

<h1 align="center">ImageArm</h1>

<p align="center">
  <strong>Optimisation d'images surpuissante pour macOS.</strong><br>
  GPU Metal. Multi-outils. Outils embarqués, rien à installer.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-blue?logo=apple" alt="macOS 14+">
  <img src="https://img.shields.io/badge/Swift-5.9-orange?logo=swift" alt="Swift 5.9">
  <img src="https://img.shields.io/badge/GPU-Metal-purple" alt="Metal GPU">
  <img src="https://img.shields.io/badge/license-MIT-green" alt="MIT License">
  <a href="https://github.com/ImageArm/homebrew-tap"><img src="https://img.shields.io/badge/Homebrew-Cask-FBB040?logo=homebrew&logoColor=white" alt="Homebrew Cask"></a>
  <a href="https://ko-fi.com/imagearm"><img src="https://img.shields.io/badge/Soutenir-Ko--fi-FF5E5B?logo=kofi&logoColor=white" alt="Ko-fi"></a>
</p>

<p align="center">
  <a href="#-english">English</a> | <a href="#-français">Français</a>
</p>

---

## Soutenir le projet

ImageArm est gratuit et open source. S'il te fait gagner du temps, un café ☕ aide à maintenir et améliorer le projet.

<p align="center">
  <a href="https://ko-fi.com/imagearm">
    <img src="https://ko-fi.com/img/githubbutton_sm.svg" alt="Soutenir sur Ko-fi">
  </a>
</p>

---

## 🇫🇷 Français

### Vos images sont trop lourdes. ImageArm les arme pour le web.

ImageArm est une app macOS native qui **compresse vos images jusqu'à 80 %** sans perte visible de qualité. Glissez vos fichiers, choisissez le niveau, c'est tout. L'app fait le reste en utilisant **plusieurs outils de compression** qui rivalisent entre eux pour trouver le meilleur résultat — et votre **GPU Metal** pour aller encore plus loin.

### Formats supportés

| Format | Outils utilisés | Accélération GPU |
|--------|-----------------|------------------|
| **PNG** | pngquant (Maximum/Ultra) + oxipng | — |
| **JPEG** | mozjpeg (jpegtran) | Encodeur matériel Apple Silicon (Maximum/Ultra) |
| **HEIF/HEIC** | ImageIO natif | Encodeur matériel Apple Silicon |
| **GIF** | gifsicle (sans perte, avec perte en Maximum/Ultra) | — |
| **TIFF** | tiffutil -lzw (intégré à macOS) | — |
| **AVIF** | ImageIO natif macOS 14+ | Encodeur matériel Apple Silicon |
| **SVG** | svgo | — |
| **WebP** | cwebp | — |
| **ICNS** | iconutil (intégré à macOS) + oxipng | — |

Les JPEG/HEIC/AVIF à plusieurs images (animation, rafale) ou portant des données auxiliaires (gain map HDR, profondeur, vidéo d'une photo animée) sont laissés intacts pour ne rien perdre. Seule exception : le simple aperçu qu'un appareil photo joint à ses JPEG, qui est retiré.

### Comment ça marche

```mermaid
graph LR
    A[🖼️ Votre image] --> B[pngquant]
    A --> D{Le plus petit gagne}
    B --> D
    D --> C[oxipng]
    C --> E{Le plus petit gagne}
    D --> E
    E --> F[✅ Fichier optimisé]
```

Exemple du PNG : chaque outil produit un candidat, **le fichier le plus léger gagne** et sert de base à l'outil suivant. Si aucun outil ne fait mieux que l'original, celui-ci reste intact (« déjà optimal »). Sinon, l'original est remplacé de manière sûre (sauvegarde → remplacement) puis envoyé à la corbeille.

### 4 niveaux d'optimisation

| Niveau | Mode | GPU | Idéal pour |
|--------|------|-----|-----------|
| **Rapide** | Sans perte | Non | Développement, CI/CD |
| **Standard** | Sans perte | Non | Usage quotidien |
| **Maximum** | Avec perte + sans perte | Oui | Production web |
| **Ultra** | Compression extrême | Oui | Quand chaque octet compte |

HEIF et AVIF n'ont pas de mode strictement sans perte : dès le niveau Rapide, ils sont ré-encodés via ImageIO à qualité maximale, et le résultat n'est gardé que s'il est plus petit.

### Fonctionnalités

- **Glisser-déposer** — Glissez vos images ou des dossiers entiers (parcours récursif ; fichiers cachés et contenu des paquets `.app`, photothèques, `.xcodeproj` ignorés)
- **Barre d'outils personnalisable** — Présentation ▸ Masquer la barre d'outils (⌥⌘T) et Personnaliser la barre d'outils… ; la disposition est mémorisée par macOS
- **Menu Optimisation** — Optimiser tout (⌘↩), Arrêter l'optimisation (⌘.), niveau d'optimisation, Vider la liste (⇧⌘⌫), Vider les terminés : l'app reste entièrement pilotable barre d'outils masquée
- **Console de logs** — Afficher/Masquer la console (⇧⌘L) ; suivez chaque étape du pipeline en temps réel, copiez tout en un clic
- **Son de fin de traitement** — Réglages ▸ Son : « Jouer un son à la fin du traitement » (activé par défaut, désactivable depuis la v1.7.0)
- **Préservation des dates** — Option (activée par défaut) pour conserver les dates de création et de modification originales après optimisation
- **Préservation des métadonnées** — Option (activée par défaut) pour conserver EXIF et profils couleur (un PNG peut être converti en sRGB en Maximum/Ultra). Désactivée, l'orientation des photos est tout de même gardée
- **Droits et étiquettes conservés** — Droits d'accès, partages et étiquettes du Finder sont recopiés sur l'image optimisée
- **Qualité personnalisée** — Réglages manuels PNG/JPEG (avec perte, curseur de qualité) qui priment sur le niveau
- **Mode headless** — `imagearm *.png` (wrapper CLI) pour vos scripts et la CI
- **Quick Action Finder** — Clic droit > Actions rapides > Optimiser avec ImageArm
- **Notification macOS** — Alerte en fin de traitement en mode headless
- **Rien à installer** — Les outils CLI (pngquant, oxipng, mozjpeg, gifsicle, svgo, cwebp) sont embarqués dans l'app ; tiffutil et iconutil sont fournis par macOS
- **Concurrent** — 2, 4, 8 ou 16 optimisations simultanées (4 par défaut), via Swift `TaskGroup`
- **WCAG AA** — Interface accessible
- **Multi-langue** — Interface disponible en français, anglais, allemand, néerlandais et italien. Anglais par défaut si votre langue n'est pas supportée.

### Installation

#### Via Homebrew (recommandé)

```bash
brew install --cask imagearm/tap/imagearm
```

Pour mettre à jour :

```bash
brew upgrade --cask imagearm
```

#### Via le DMG

Téléchargez `ImageArm-X.Y.Z.dmg` depuis les [GitHub Releases](https://github.com/ImageArm/ImageArm/releases) et glissez ImageArm dans Applications.

#### Premier lancement : avertissement Gatekeeper

Les releases sont signées mais **ne sont pas notariées** par Apple. Au premier lancement (installation via Homebrew comme via le DMG), macOS affiche donc un avertissement et refuse d'ouvrir l'app par un double-clic. Pour l'autoriser une fois pour toutes :

- **macOS 14 Sonoma** : clic droit (ou Ctrl-clic) sur ImageArm dans Applications → **Ouvrir**, puis confirmer **Ouvrir**.
- **macOS 15 Sequoia et ultérieur** : tenter d'ouvrir l'app une fois, puis Réglages Système → Confidentialité et sécurité → **Ouvrir quand même**, et confirmer.

#### Depuis les sources

```bash
# Cloner le dépôt avec les sources des outils (submodules)
git clone --recursive https://github.com/ImageArm/ImageArm.git
cd ImageArm

# Compiler les outils CLI embarqués (nécessite Rust, Bun, CMake, autotools)
cd tools && make && cd ..
# make sign-tools : uniquement avec une identité « Developer ID Application »

# Ouvrir dans Xcode
open ImageArm.xcodeproj
# Build & Run (⌘R)
```

En développement, si un outil manque dans le bundle, ImageArm le cherche dans `tools/bin/` puis dans Homebrew (`/opt/homebrew/bin`, `/usr/local/bin`…).

#### Installer le service Finder

```bash
./install-finder-action.sh
```

Cela installe :
- L'action rapide Finder (clic droit > Actions rapides > Optimiser avec ImageArm)
- Le wrapper CLI `imagearm` dans `~/.local/bin/` (à ajouter au `PATH`)

### Utilisation CLI

```bash
# Optimiser des images (le wrapper lance l'app en mode --headless)
imagearm photo.png screenshot.jpg

# Optimiser un dossier entier
imagearm ~/Desktop/assets/

# Sans le wrapper
/Applications/ImageArm.app/Contents/MacOS/ImageArm --headless photo.png
```

Le code de sortie vaut 1 si au moins un fichier a échoué. Le niveau et les réglages utilisés sont ceux enregistrés dans l'app.

### Build system

```bash
cd tools
make check-deps     # Vérifier les prérequis
make tools          # Compiler les outils (8 binaires, dont pngcrush, compilé mais plus embarqué)
make sign-tools     # Signer (Developer ID + Hardened Runtime)
make verify-tools   # Vérifier les signatures
make release        # Build Release signé (build/ImageArm.app)
make dmg            # Build Release + DMG (nécessite create-dmg)
make notarize       # Notariser et agrafer le DMG (non utilisé par les releases actuelles)
make validate       # Contrôles pré-release du .app
make clean          # Supprimer binaires et build/
```

Les releases sont publiées par `SKIP_NOTARIZE=1 bash tools/scripts/release.sh <version> "<notes>"` (bump de version, DMG, commit, GitHub Release, tap Homebrew), sans notarisation.

### Architecture

```
ImageArm
├── Sources/ImageArm/
│   ├── Models/          # ImageFile, ImageStore, OptimizationLevel, QualityOverrides, LogStore
│   ├── Services/        # ImageOptimizer (actor), ToolManager, GPUProcessor
│   ├── Views/           # SwiftUI (ContentView, FileList, DropZone, StatusBar, Settings, LogConsole)
│   ├── Commands/        # Menu Optimisation (miroir de la barre d'outils)
│   ├── Utils/           # DesignTokens, FileSizeFormatter, ToolbarItemID
│   └── ImageArmApp.swift
├── Tests/ImageArmTests/ # 173 tests XCTest
├── tools/
│   ├── Makefile         # Build system outils CLI
│   ├── scripts/         # Scripts de compilation par outil, release.sh
│   ├── submodules/      # Sources des outils (git submodules)
│   └── bin/             # Binaires compilés (non versionnés)
├── docs/                # Documentation technique
└── project.yml          # Config xcodegen
```

**100 % frameworks Apple** côté Swift — SwiftUI, Metal, CoreImage, ImageIO. Aucune dépendance Swift Package.

### Prérequis

- macOS 14 Sonoma ou ultérieur
- Xcode 15+
- Pour compiler les outils : Rust (+ cible `aarch64-apple-darwin`), Bun, CMake, autotools (`brew install rust oven-sh/bun/bun cmake autoconf automake`)
- Pour le DMG : `create-dmg` (`brew install create-dmg`)

---

## 🇬🇧 English

### Your images are too heavy. ImageArm arms them for the web.

ImageArm is a native macOS app that **compresses your images up to 80%** with no visible quality loss. Drop your files, pick a level, done. The app does the rest using **multiple competing compression tools** for the smallest output — and your **Metal GPU** to push even further.

### Supported formats

| Format | Tools used | GPU acceleration |
|--------|-----------|------------------|
| **PNG** | pngquant (Maximum/Ultra) + oxipng | — |
| **JPEG** | mozjpeg (jpegtran) | Apple Silicon hardware encoder (Maximum/Ultra) |
| **HEIF/HEIC** | Native ImageIO | Apple Silicon hardware encoder |
| **GIF** | gifsicle (lossless, lossy at Maximum/Ultra) | — |
| **TIFF** | tiffutil -lzw (built into macOS) | — |
| **AVIF** | Native macOS 14+ ImageIO | Apple Silicon hardware encoder |
| **SVG** | svgo | — |
| **WebP** | cwebp | — |
| **ICNS** | iconutil (built into macOS) + oxipng | — |

Multi-image JPEG/HEIC/AVIF files (animations, bursts) and files carrying auxiliary data (HDR gain map, depth, motion photo video) are left untouched so nothing is lost. The only exception is the plain preview a camera attaches to its JPEGs, which is removed.

### How it works

```mermaid
graph LR
    A[🖼️ Your image] --> B[pngquant]
    A --> D{Smallest wins}
    B --> D
    D --> C[oxipng]
    C --> E{Smallest wins}
    D --> E
    E --> F[✅ Optimized file]
```

PNG example: every tool produces a candidate, **the lightest file wins** and becomes the input of the next tool. If no tool beats the original, it is left untouched ("already optimal"). Otherwise the original is safely replaced (backup → replace) and then sent to Trash.

### 4 optimization levels

| Level | Mode | GPU | Best for |
|-------|------|-----|----------|
| **Quick** | Lossless | No | Development, CI/CD |
| **Standard** | Lossless | No | Daily use |
| **Maximum** | Lossy + Lossless | Yes | Web production |
| **Ultra** | Extreme compression | Yes | When every byte counts |

HEIF and AVIF have no strictly lossless mode: from the Quick level on, they are re-encoded through ImageIO at maximum quality, and the result is only kept if it is smaller.

### Features

- **Drag & drop** — Drop images or entire folders (recursive; hidden files and the contents of `.app` bundles, photo libraries and `.xcodeproj` packages are skipped)
- **Customizable toolbar** — View ▸ Hide Toolbar (⌥⌘T) and Customize Toolbar…; the layout is remembered by macOS
- **Optimization menu** — Optimize All (⌘↩), Stop Optimization (⌘.), optimization level, Clear List (⇧⌘⌫), Clear Completed: the app stays fully usable with the toolbar hidden
- **Live log console** — Show/Hide Console (⇧⌘L); watch every pipeline step in real time, copy all logs in one click
- **Completion sound** — Settings ▸ Sound: "Play a sound when processing finishes" (on by default, can be turned off since v1.7.0)
- **File date preservation** — Option (enabled by default) to keep original creation and modification dates after optimization
- **Metadata preservation** — Option (enabled by default) to keep EXIF and color profiles (a PNG may be converted to sRGB at Maximum/Ultra). When off, photo orientation is still kept
- **Permissions and tags kept** — Access permissions, sharing (ACLs) and Finder tags are copied to the optimized image
- **Custom quality** — Manual PNG/JPEG settings (lossy toggle, quality slider) that override the level
- **Headless mode** — `imagearm *.png` (CLI wrapper) for scripts and CI
- **Finder Quick Action** — Right-click > Quick Actions > Optimize with ImageArm
- **macOS notification** — Alert when processing completes in headless mode
- **Nothing to install** — CLI tools (pngquant, oxipng, mozjpeg, gifsicle, svgo, cwebp) are bundled inside the app; tiffutil and iconutil ship with macOS
- **Concurrent** — 2, 4, 8 or 16 simultaneous optimizations (4 by default), via Swift `TaskGroup`
- **WCAG AA** — Accessible interface
- **Multi-language** — Interface available in French, English, German, Dutch and Italian. Defaults to English for unsupported languages.

### Installation

#### Via Homebrew (recommended)

```bash
brew install --cask imagearm/tap/imagearm
```

To update:

```bash
brew upgrade --cask imagearm
```

#### Via the DMG

Download `ImageArm-X.Y.Z.dmg` from [GitHub Releases](https://github.com/ImageArm/ImageArm/releases) and drag ImageArm into Applications.

#### First launch: Gatekeeper warning

Releases are signed but **not notarized** by Apple. On first launch (whether installed via Homebrew or the DMG), macOS therefore shows a warning and refuses to open the app on double-click. To allow it once and for all:

- **macOS 14 Sonoma**: right-click (or Control-click) ImageArm in Applications → **Open**, then confirm **Open**.
- **macOS 15 Sequoia and later**: try to open the app once, then System Settings → Privacy & Security → **Open Anyway**, and confirm.

#### From source

```bash
# Clone the repo with the tool sources (submodules)
git clone --recursive https://github.com/ImageArm/ImageArm.git
cd ImageArm

# Build the embedded CLI tools (requires Rust, Bun, CMake, autotools)
cd tools && make && cd ..
# make sign-tools: only with a "Developer ID Application" identity

# Open in Xcode
open ImageArm.xcodeproj
# Build & Run (⌘R)
```

In development, if a tool is missing from the bundle, ImageArm looks for it in `tools/bin/`, then in Homebrew (`/opt/homebrew/bin`, `/usr/local/bin`…).

#### Install the Finder service

```bash
./install-finder-action.sh
```

This installs:
- The Finder Quick Action (right-click > Quick Actions > Optimize with ImageArm)
- The `imagearm` CLI wrapper in `~/.local/bin/` (add it to your `PATH`)

### CLI usage

```bash
# Optimize images (the wrapper starts the app in --headless mode)
imagearm photo.png screenshot.jpg

# Optimize an entire folder
imagearm ~/Desktop/assets/

# Without the wrapper
/Applications/ImageArm.app/Contents/MacOS/ImageArm --headless photo.png
```

The exit code is 1 if at least one file failed. The level and settings used are the ones saved in the app.

### Build system

```bash
cd tools
make check-deps     # Check prerequisites
make tools          # Build the tools (8 binaries, including pngcrush, built but no longer bundled)
make sign-tools     # Sign (Developer ID + Hardened Runtime)
make verify-tools   # Verify signatures
make release        # Signed Release build (build/ImageArm.app)
make dmg            # Release build + DMG (requires create-dmg)
make notarize       # Notarize and staple the DMG (not used by current releases)
make validate       # Pre-release checks on the .app
make clean          # Remove binaries and build/
```

Releases are published with `SKIP_NOTARIZE=1 bash tools/scripts/release.sh <version> "<notes>"` (version bump, DMG, commit, GitHub Release, Homebrew tap), without notarization.

### Architecture

```
ImageArm
├── Sources/ImageArm/
│   ├── Models/          # ImageFile, ImageStore, OptimizationLevel, QualityOverrides, LogStore
│   ├── Services/        # ImageOptimizer (actor), ToolManager, GPUProcessor
│   ├── Views/           # SwiftUI (ContentView, FileList, DropZone, StatusBar, Settings, LogConsole)
│   ├── Commands/        # Optimization menu (mirrors the toolbar)
│   ├── Utils/           # DesignTokens, FileSizeFormatter, ToolbarItemID
│   └── ImageArmApp.swift
├── Tests/ImageArmTests/ # 173 XCTest tests
├── tools/
│   ├── Makefile         # CLI tools build system
│   ├── scripts/         # Per-tool build scripts, release.sh
│   ├── submodules/      # Tool sources (git submodules)
│   └── bin/             # Compiled binaries (not versioned)
├── docs/                # Technical documentation
└── project.yml          # xcodegen config
```

**100% Apple frameworks** on the Swift side — SwiftUI, Metal, CoreImage, ImageIO. No Swift Package dependencies.

### Requirements

- macOS 14 Sonoma or later
- Xcode 15+
- To build tools: Rust (+ `aarch64-apple-darwin` target), Bun, CMake, autotools (`brew install rust oven-sh/bun/bun cmake autoconf automake`)
- For the DMG: `create-dmg` (`brew install create-dmg`)

---

## License

MIT License. See [LICENSE](LICENSE) for details.

---

<p align="center">
  <sub>Built with SwiftUI + Metal on macOS. Every pixel optimized.</sub>
</p>
