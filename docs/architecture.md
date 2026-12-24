# Architecture — ImageArm

> Mis à jour le 2026-12-24 (v1.7.0, build 18, plus les corrections non encore publiées)

## Résumé

ImageArm est une application macOS native (SwiftUI, macOS 14+) qui optimise des images en lot via un pipeline multi-outils compétitif. L'application combine des outils CLI (pngquant, oxipng, mozjpeg, gifsicle, svgo, cwebp), **embarqués dans le bundle**, des outils natifs macOS (`tiffutil`, `iconutil`) et l'encodage matériel via ImageIO / Metal. Côté Swift : aucune dépendance externe, uniquement les frameworks Apple.

## Stack technologique

| Catégorie | Technologie | Version |
|---|---|---|
| Langage | Swift | 5.9 |
| UI | SwiftUI | macOS 14+ |
| GPU | Metal (compute shaders), ImageIO (encodeurs matériels) | Système |
| Traitement image | Core Image, ImageIO | Système |
| Concurrence | Swift Concurrency (async/await, actor, TaskGroup) | Intégré |
| Packaging | Projet Xcode (ImageArm.xcodeproj) généré par xcodegen (project.yml) | App + target de tests |

## Pattern architectural

**MVVM simplifié avec Services en couche Actor**

```
┌──────────────────────────────────────────────────────────────┐
│                       Views (SwiftUI)                         │
│  ContentView → FileListView, DropZoneView, StatusBarView,     │
│                LogConsoleView, WelcomeOverlay                 │
│  SettingsView (fenêtre Réglages)                              │
│  Commands : OptimizationCommands (menu Optimisation)          │
├──────────────────────────┬───────────────────────────────────┤
│   @EnvironmentObject     │  @EnvironmentObject                │
│         ▼                │         ▼                          │
│    ImageStore            │     LogStore                       │
│  (@MainActor)            │   (@MainActor, singleton)          │
├──────────────────────────┴───────────────────────────────────┤
│                         Models                                │
│  ImageFile, OptimizationLevel, QualityOverrides               │
│  (preserveTimestamps, preserveMetadata, effectiveStripMetadata)│
├──────────────────────────────────────────────────────────────┤
│                        Services                               │
│  ImageOptimizer (actor) ←── ToolManager (Sendable)            │
│         │                                                     │
│         ├── Pipeline PNG:  pngquant (lossy) → oxipng          │
│         ├── Pipeline JPEG: GPU HW (lossy) → mozjpeg jpegtran  │
│         ├── Pipeline HEIF: GPU lossy → GPU qualité max        │
│         ├── Pipeline GIF:  gifsicle (lossy en high/ultra)     │
│         ├── Pipeline TIFF: tiffutil -lzw                      │
│         ├── Pipeline AVIF: GPU lossy → GPU qualité 95         │
│         ├── Pipeline SVG:  svgo                               │
│         ├── Pipeline WebP: cwebp                              │
│         └── Pipeline ICNS: iconutil → oxipng → iconutil       │
│                                                               │
│  GPUProcessor (@unchecked Sendable, singleton optionnel)      │
│  ├── ImageIO : encodeur matériel JPEG                         │
│  ├── ImageIO : encodeur HEIF (lossy + qualité max)            │
│  ├── ImageIO : encodeur AVIF (macOS 14+)                      │
│  └── Shaders Metal quantize_dither / build_histogram          │
│      (compilés au démarrage, plus appelés par le pipeline)    │
└──────────────────────────────────────────────────────────────┘
```

## Pipeline d'optimisation

### Principe : compétition multi-outils

Pour chaque image, plusieurs outils s'exécutent séquentiellement. Chaque outil produit un fichier temporaire. La fonction `keepBest()` compare la taille du résultat avec le meilleur résultat courant — **le plus petit gagne**, et sert d'entrée à l'outil suivant. Si aucun candidat n'est plus petit que l'original, le fichier passe en `alreadyOptimal` et n'est pas touché.

Un fichier qui est un **lien symbolique** est traité via sa cible résolue (`ImageFile.realPath`) : la cible passe par le pipeline normal (temporaires, sauvegarde, corbeille) et le lien reste intact.

### Règles communes à tous les formats

- **`pipeline.content`** : un traitement ne retire jamais une image, une carte HDR, une profondeur ou une vidéo. Un JPEG, HEIC ou AVIF qui en porte est laissé intact (`alreadyOptimal`) — `ImageOptimizer.reencodingWouldDropContent(atPath:)`. Seule exception : l'**aperçu** qu'un appareil photo joint à un JPEG peut être perdu, et la photo est allégée.
- **`pipeline.preview`** : un JPEG n'est considéré « avec aperçu seulement » que si son index d'images (segment MPF, norme CIPA DC-007) ne liste que des types d'aperçu (`0x010001` à `0x010005`). Type inconnu, index illisible, image hors du fichier ou données qu'aucune image annoncée ne couvre (vidéo d'une photo animée) : la photo reste intacte. L'index est retiré du résultat, puisque l'aperçu n'y est plus (`Utils/JPEGSegments.swift`).
- **`pipeline.orientation`** : quand les métadonnées sont supprimées, l'orientation est gardée en JPEG, HEIC, AVIF, PNG et WebP, sous la forme d'un Exif qui ne contient qu'elle (`Utils/ExifOrientation.swift`). Aucun outil ne tourne les pixels : sans elle, l'image s'afficherait couchée.
- **`pipeline.metadata`** : quand « Préserver les métadonnées » est actif, un PNG garde ses textes, son Exif et sa résolution même après pngquant, qui n'en recopie qu'une partie (`Utils/PNGChunks.swift`). Son profil couleur, lui, peut être converti en sRGB en Maximum/Ultra (écarté : renoncer à réduire les couleurs, ce qui alourdirait nettement les captures d'écran).
- **`pipeline.locked`** : un fichier verrouillé échoue tout de suite, même sans gain possible, et n'est jamais déverrouillé.
- **`pipeline.unreadable`** : une image abîmée ou illisible est en échec et reste intacte. JPEG, HEIC et AVIF sont jugés sur leur décodage complet (`isIntact`), les PNG sur le code de sortie des outils.

### Pipeline par format

#### PNG (1-2 étapes selon le niveau)
1. **pngquant** (si lossy : Maximum/Ultra, ou réglage manuel) — Quantization `--quality=min-max --speed=1`, plus `--strip` si les métadonnées sont supprimées. Sauté pour un PNG animé : pngquant n'écrit que la première image
2. **oxipng** (toujours) — Recompression lossless du meilleur candidat, `-o2` (Rapide), `-o4` (Standard), `-o6` (Maximum/Ultra), `--strip safe` si les métadonnées sont supprimées

> Le quantizer GPU Metal et **pngcrush** ont été retirés du pipeline PNG en v1.3.0 (benchmark : 0 victoire sur 50, et crash use-after-free côté GPU). Les shaders Metal sont toujours compilés par `GPUProcessor` mais `quantizePNG` n'est plus appelée.

#### JPEG (1-2 étapes selon le niveau)
1. **Encodeur matériel via ImageIO** (si lossy : Maximum/Ultra, ou réglage manuel) — `CGImageDestination` à la qualité du niveau
2. **mozjpeg `jpegtran`** (toujours) — `-optimize`, `-progressive` sauf en Rapide, `-copy none|all` selon les métadonnées

`cjpeg` est embarqué et détecté par `ToolManager`, mais le pipeline ne l'appelle pas.

#### HEIF (1-2 étapes selon le niveau)
1. **GPU lossy** (Maximum/Ultra) — Encodage HEIF à qualité 80/70
2. **GPU qualité max** (toujours) — Encodage HEIF à qualité 1.0 (HEIC via ImageIO n'a pas de vrai mode lossless)

#### GIF (1 étape)
1. **gifsicle** — `--optimize=1..3`, `--lossy=80` (Maximum) / `--lossy=120` (Ultra)

#### TIFF (1 étape)
1. **tiffutil -lzw** — Recompression LZW lossless (intégré macOS, `/usr/bin`)

#### AVIF (1-2 étapes selon le niveau)
1. **GPU lossy** (Maximum/Ultra) — Encodage AVIF via ImageIO natif macOS 14+, qualité 65/45
2. **GPU qualité 95** (toujours) — 0.95 plutôt que 1.0 : le chemin lossless d'ImageIO échoue sur macOS 14

> **Rotation AVIF** : ImageIO écrit une rotation nulle (`irot`) dans tout AVIF ; `GPUProcessor.restoreAVIFOrientation` la corrige après l'encodage. Une orientation en miroir n'a pas d'équivalent : l'image est laissée intacte.

#### SVG (1 étape)
1. **svgo** — `--multipass` sauf en Rapide. Quand `preserveMetadata = true`, une config `.mjs` est écrite dans `FileManager.default.temporaryDirectory` avec `removeComments: false, removeMetadata: false`.

#### WebP (1 étape)
1. **cwebp** — `-lossless -z 4|6` en Rapide/Standard, `-q 78|68 -m 6` en Maximum/Ultra. ⚠️ Comportement inverse des autres outils : le défaut cwebp est `-metadata none` (strip). `-metadata all` est ajouté quand `preserveMetadata = true` ; sinon l'orientation est remise après coup (`Utils/WebPChunks.swift`).

#### ICNS (2 étapes)
1. **iconutil -c iconset** — Extrait le `.icns` en dossier `.iconset` (un PNG par résolution)
2. **oxipng** — Optimise chaque PNG du `.iconset` in-place, puis **iconutil -c icns** recompile l'archive

Outils natifs macOS (`/usr/bin/iconutil`), zéro dépendance Homebrew. Cas particuliers :
- `.icns` legacy sans ressource PNG → ignoré (`alreadyOptimal`), aucune compression possible
- oxipng absent → recompilation seule, sans gain
- Un dossier `.iconset` orphelin d'un crash précédent est supprimé avant extraction (sinon `iconutil` échoue avec « file exists »)

### Gestion des fichiers temporaires

- Pattern de nommage : `{original}.imagearm.{suffix}`
- Suffixes : `.tmp`, `.tmp.quant.png`, `.tmp.oxi.png`, `.tmp.gpu.jpg`, `.tmp.moz.jpg`, `.iconset`, `.icns`, `.gif`, `.svg`, `.webp`, etc.
- Fichiers créés **privés** (`umask 077`) : une image privée n'est jamais lisible par un autre compte pendant le traitement
- Droits, partages nominatifs (ACL), étiquettes du Finder et attributs étendus de l'original recopiés sur le résultat **avant** sa mise en place (`Utils/FileAccess.swift`), même quand les métadonnées de l'image sont supprimées. S'ils ne peuvent pas l'être, l'image optimisée est gardée et la console l'indique
- Remplacement sûr (`safeReplace`) : original → `.imagearm.backup`, optimisé → chemin original, backup → corbeille (supprimé si la corbeille échoue). En cas d'erreur, la sauvegarde est restaurée.
- Dates de création/modification restaurées si `preserveTimestamps = true`
- Nettoyage via `cleanupTemps(around:)` au début du traitement (restes d'un arrêt brutal) et en `defer`. Les `.imagearm.backup` sont épargnés : l'un d'eux peut être la seule copie d'un original, une nouvelle sauvegarde prend donc un autre nom

### Annulation

- `ImageOptimizer.run()` sérialise lancement et annulation d'un `Process` (`LaunchState` + verrou) : on ne termine qu'un processus lancé, on ne lance pas un processus déjà annulé (corrige le crash « task not launched », v1.6.3).
- Un fichier interrompu par l'annulation repasse en `pending` (et non `failed`) pour être repris au prochain « Optimiser » (v1.7.0).

## Accélération GPU (Metal / ImageIO)

### GPUProcessor (`Services/GPUProcessor.swift`)

**Design** : singleton optionnel (`GPUProcessor.shared: GPUProcessor?`). Si Metal n'est pas disponible, il vaut `nil` et les étapes GPU sont silencieusement ignorées.

**Marqué `@unchecked Sendable`** car :
- Toutes les propriétés sont immutables après `init()`
- Les méthodes publiques n'utilisent que des variables locales
- Les objets Metal (device, commandQueue) et CIContext sont thread-safe

### Encodage matériel (utilisé par le pipeline)
- `CGImageDestination` avec `kCGImageDestinationLossyCompressionQuality`
- Option `kCGImageDestinationOptimizeColorForSharing`
- JPEG (`encodeJPEGHardware`), HEIF (`encodeHEIFHardware`, `encodeHEIFMaxQuality`), AVIF (`encodeAVIFHardware`, `encodeAVIFMaxQuality`)

### Shaders Metal (compilés à l'exécution, non utilisés par le pipeline)

#### `quantize_dither`
- Quantization des couleurs avec dithering mixte Bayer 8x8 + blue noise
- Utilisé uniquement par `quantizePNG`, retirée du pipeline en v1.3.0

#### `build_histogram`
- Histogramme 5 bits/canal (32×32×32 = 32 768 entrées), `atomic_fetch_add_explicit`
- Préparé pour une future quantization median-cut (non utilisé)

## Gestion de la concurrence

### Niveaux de concurrence

| Composant | Mécanisme | Isolation |
|---|---|---|
| `ImageStore` | `@MainActor` | Thread principal, état UI |
| `ImageOptimizer` | `actor` | Isolation actor, appels async |
| `GPUProcessor` | `@unchecked Sendable` (singleton) | Thread-safe par design |
| `ToolManager` | `Sendable` (final class) | Lecture seule après init |
| `ImageFile` | `@MainActor` | Thread principal, état UI |

### Lots et parallélisme

`ImageStore.optimizeAll()` crée un **lot** (identifié par un `UUID`) avec les fichiers `.pending` qui ne sont pas déjà détenus par un autre lot, puis lance `runBatch`, qui s'appuie sur la fonction libre `withBoundedConcurrency(over:maxConcurrent:body:)` (`ImageOptimizer.swift`) : un `withTaskGroup` limité à `maxConcurrent` tâches (réglage 2/4/8/16, défaut 4), qui arrête de soumettre dès que la tâche parente est annulée.

```swift
while index < items.count {
    guard !Task.isCancelled else { break }
    if running < maxConcurrent {
        group.addTask { await body(item) }
        running += 1
    } else {
        await group.next()  // attend qu'un slot se libère
        running -= 1
    }
}
```

Depuis v1.7.0 :
- **Registre des fichiers détenus** (`claims`, chemin réel → lot) : un fichier en file ou en traitement appartient à un lot ; un dépôt pendant un traitement ou un « Ré-optimiser » ne le relance pas une seconde fois en parallèle. Le registre est libéré fichier par fichier, et seulement si le lot en est toujours propriétaire.
- **Attente des lots annulés** (`drainingTasks`) : `stopAll()` annule les tâches mais les conserve jusqu'à leur fin ; un nouveau lot les attend avant de démarrer (Stop puis Optimiser ne fait plus tourner deux tâches sur le même fichier).
- Tous les lots en cours sont dans `activeBatches` ; `isProcessing` ne repasse à `false`, et la fin n'est annoncée, que quand le dernier est terminé.

Voir [Gestion d'état](./state-management.md) pour le détail.

### Process externe

`ImageOptimizer.run()` lance les outils CLI via `Process` avec `withCheckedContinuation` + `terminationHandler`, ce qui libère l'actor pendant l'exécution du processus externe. Le `PATH` du processus est étendu avec les chemins Homebrew. Les outils partent de `/`, jamais du dossier de lancement de l'app : svgo exécuterait la configuration qu'il y trouve.

## Détection des outils (ToolManager)

Les chemins sont résolus **une fois**, à l'init, pour : pngquant, oxipng, cjpeg, jpegtran, svgo, cwebp, gifsicle, tiffutil, iconutil.

**Stratégie de recherche** (dans l'ordre) :
1. **Mode bundle** (exécutable dans un `.app`) : `Contents/MacOS/` — emplacement des outils embarqués, copiés par le script post-compile de `project.yml`
2. Repli (dev, ou outil absent du bundle) :
   1. `./tools/bin` (relatif au répertoire courant) — **en développement seulement** : l'app installée ne lance jamais un outil trouvé dans le dossier d'où elle est démarrée
   2. `/opt/homebrew/bin`, `/usr/local/bin`, `/opt/local/bin`
   3. `/usr/bin` (`tiffutil`, `iconutil`)
   4. `/opt/homebrew/opt/mozjpeg/bin`, `/usr/local/opt/mozjpeg/bin`, `/opt/local/opt/mozjpeg/bin` (mozjpeg keg-only)

Pas de repli `which`. Un outil introuvable est silencieusement ignoré (étape sautée, ou fichier marqué `alreadyOptimal` pour les formats à outil unique). HEIF et AVIF utilisent ImageIO via `GPUProcessor`.

## Niveaux d'optimisation

| Niveau | PNG | JPEG | GIF | HEIF | AVIF | WebP | Temps estimé |
|---|---|---|---|---|---|---|---|
| Rapide | oxipng -o2 | jpegtran | -O1 | qualité max | qualité 95 | lossless -z 4 | ~1s/image |
| Standard | oxipng -o4 | jpegtran progressif | -O2 | qualité max | qualité 95 | lossless -z 6 | ~3s/image |
| Maximum | pngquant 60-85 + oxipng -o6 | GPU q80 + jpegtran progressif | -O3 --lossy=80 | q80 + qualité max | q65 + qualité 95 | -q 78 -m 6 | ~8s/image |
| Ultra | pngquant 45-75 + oxipng -o6 | GPU q70 + jpegtran progressif | -O3 --lossy=120 | q70 + qualité max | q45 + qualité 95 | -q 68 -m 6 | ~20s/image |

- Suppression des métadonnées (`stripMetadata`) : tous les niveaux sauf Rapide — mais le réglage « Préserver les métadonnées » (activé par défaut) l'emporte via `QualityOverrides.effectiveStripMetadata(level:)`.
- svgo `--multipass` : tous les niveaux sauf Rapide.
- **Qualité personnalisée** (`useCustomQuality`) : remplace le niveau pour PNG (lossy + qualité max, plage `max-20…max`) et JPEG (lossy + qualité). Les autres formats suivent toujours le niveau.

## Interface : barre d'outils et menus

- Barre d'outils personnalisable `.toolbar(id: "mainToolbar")` (`Views/ContentView.swift`), items identifiés par `Utils/ToolbarItemID.swift` (`level`, `console`, `donate`, `add`, `run`, `clear`, `clearCompleted`, `settings`). Les identifiants sont un **contrat de persistance** (autosauvegarde AppKit) : on en ajoute, on ne les renomme jamais (`ToolbarItemIDTests`). Aucun item conditionnel (FB15513599).
- `ToolbarCommands()` fournit Présentation ▸ Masquer la barre d'outils (⌥⌘T) et Personnaliser la barre d'outils… ; la visibilité est restaurée au lancement par `AppDelegate.restoreToolbarVisibility()` (clé `toolbarVisible`).
- `Commands/OptimizationCommands.swift` reflète chaque action dans la barre des menus : menu **Optimisation** (Optimiser tout ⌘↩, Arrêter l'optimisation ⌘., Niveau d'optimisation, Vider la liste ⇧⌘⌫, Vider les terminés), **Présentation** (Afficher/Masquer la console ⇧⌘L), **ImageArm** (Soutenir ImageArm ♥). Fichier ▸ Ajouter des images… (⌘O) est déclaré dans `ImageArmApp.swift`.

## Entitlements

```xml
com.apple.security.app-sandbox = false       # Pas de sandbox
com.apple.security.files.user-selected.read-write = true
com.apple.security.files.downloads.read-write = true
com.apple.security.device.gpu = true          # Accès Metal
```

## Points d'entrée

| Point d'entrée | Fichier | Description |
|---|---|---|
| Application | `ImageArmApp.swift` | `@main struct ImageArmApp: App` |
| Open URL | `AppDelegate.application(_:open:)` | `open -a ImageArm fichier.png`, Quick Action ; debounce 250 ms, `kAEOpenDocuments` intercepté |
| Mode headless | `AppDelegate.runHeadless()` | `ImageArm --headless fichiers…` : pas de fenêtre, notification en fin, code de sortie 1 si échec |
| CLI wrapper | `~/.local/bin/imagearm` | Script shell → `…/Contents/MacOS/ImageArm --headless "$@"` (installé par `install-finder-action.sh`) |
| Finder Action | `~/Library/Services/Optimiser avec ImageArm.workflow` | Quick Action Finder → `open -a ImageArm` |
