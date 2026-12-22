# Analyse de l'arborescence source — ImageArm

> Mis à jour le 2026-12-21 (v1.7.0, build 18)

## Arborescence annotée

```
ImageArm/
├── project.yml                      # Configuration xcodegen — génère ImageArm.xcodeproj (+ copie des outils dans Contents/MacOS/)
├── ImageArm.xcodeproj/              # Projet Xcode (généré par xcodegen, versionné)
├── Info.plist                       # Info.plist de l'application (CFBundleDevelopmentRegion = fr)
├── ImageArm.entitlements            # Entitlements : pas de sandbox, accès fichiers, accès GPU
├── README.md                        # Présentation bilingue FR/EN
├── CLAUDE.md / AGENTS.md            # Instructions pour Claude Code, skills disponibles
├── LICENSES/                        # Licences des outils embarqués
├── docs/                            # Documentation technique (ce dossier)
│
├── Sources/
│   └── ImageArm/
│       ├── ImageArmApp.swift        # ★ POINT D'ENTRÉE — @main, AppDelegate (open URLs, headless, visibilité barre d'outils)
│       │
│       ├── Assets.xcassets/         # Assets catalogue (AppIcon, etc.)
│       │   └── AppIcon.appiconset/  # Icône de l'application
│       │
│       ├── Commands/
│       │   └── OptimizationCommands.swift  # Menu Optimisation + entrées Présentation/ImageArm (miroir de la barre d'outils)
│       │
│       ├── Models/                  # Couche données et état
│       │   ├── ImageFile.swift      # Modèle par fichier (observable), ImageFormat enum, OptimizationStatus
│       │   ├── ImageStore.swift     # ★ STORE CENTRAL — @MainActor, fichiers, lots (registre, attente des lots annulés), préférences
│       │   ├── OptimizationLevel.swift  # 4 niveaux (quick/standard/high/ultra) avec réglages par format
│       │   ├── QualityOverrides.swift   # Surcharges qualité (PNG/JPEG), préservation dates/métadonnées
│       │   └── LogStore.swift       # Singleton journal d'activité, optiLog() global
│       │
│       ├── Services/                # Couche logique métier
│       │   ├── ImageOptimizer.swift # ★ CŒUR — Actor, pipeline multi-outils compétitif par format, withBoundedConcurrency
│       │   ├── ToolManager.swift    # Résolution des outils CLI (bundle Contents/MacOS/, puis tools/bin, Homebrew, /usr/bin)
│       │   └── GPUProcessor.swift   # ★ GPU — encodage matériel JPEG/HEIF/AVIF (ImageIO), shaders Metal inline
│       │
│       ├── Views/                   # Couche présentation SwiftUI
│       │   ├── ContentView.swift    # Vue racine — glisser-déposer, sélecteur de fichiers, barre d'outils personnalisable
│       │   ├── FileListView.swift   # Tableau des fichiers + sous-composants (badges, progression, gains)
│       │   ├── DropZoneView.swift   # Zone d'accueil vide (invitation au dépôt)
│       │   ├── StatusBarView.swift  # Barre d'état (progression, totaux, économies)
│       │   ├── SettingsView.swift   # Réglages (niveaux, qualité, performance, fichiers, son, outils)
│       │   ├── LogConsoleView.swift # Console de logs intégrée
│       │   └── WelcomeOverlay.swift # Écran d'accueil au premier lancement
│       │
│       ├── Utils/
│       │   ├── FileSizeFormatter.swift  # Formatage tailles fichiers (ByteCountFormatter)
│       │   ├── DesignTokens.swift       # Tokens couleurs (format, statut) et espacements
│       │   └── ToolbarItemID.swift      # Identifiants de la barre d'outils (contrat de persistance)
│       │
│       ├── Localizable.xcstrings    # Traductions (source fr → en, de, nl, it)
│       └── Credits.rtf              # Crédits de l'application
│
├── Tests/
│   ├── ImageArmTests/               # 133 tests XCTest (13 fichiers)
│   │   ├── AppDelegateTests.swift
│   │   ├── FileSizeFormatterTests.swift
│   │   ├── GPUBenchmarkTests.swift      # 2 tests, skippés sans corpus d'images
│   │   ├── HeadlessModeTests.swift
│   │   ├── ImageFormatTests.swift
│   │   ├── ImageOptimizerTests.swift
│   │   ├── ImageStoreTests.swift
│   │   ├── OptimizationLevelTests.swift
│   │   ├── OptimizationStatusTests.swift
│   │   ├── PipelineSimplificationTests.swift
│   │   ├── QualityOverridesTests.swift
│   │   ├── ToolManagerTests.swift
│   │   ├── ToolbarItemIDTests.swift
│   │   └── Resources/               # test.png, test.jpg, test.svg, test.webp
│   └── fixtures/benchmark/          # Scripts et rapports de benchmark (images gitignorées)
│
├── tools/
│   ├── Makefile                    # Build system outils CLI embarqués (make tools, sign-tools, dmg…)
│   ├── scripts/                    # build-*.sh par outil, release.sh, update-homebrew-tap.sh, validate-release.sh
│   ├── submodules/                 # Sources des outils (git submodules)
│   └── bin/                        # Binaires compilés, gitignorés (pngquant, oxipng, cjpeg, jpegtran, svgo, cwebp, gifsicle + pngcrush non embarqué)
│
└── install-finder-action.sh        # Installation Finder Quick Action + CLI wrapper (~/.local/bin/imagearm)
```

## Répertoires critiques

| Répertoire | Rôle | Fichiers clés |
|---|---|---|
| `Sources/ImageArm/Models/` | État de l'application, types de données | ImageStore.swift (store central), ImageFile.swift |
| `Sources/ImageArm/Services/` | Logique métier, orchestration | ImageOptimizer.swift (pipeline), GPUProcessor.swift (ImageIO/Metal) |
| `Sources/ImageArm/Views/` | Interface utilisateur SwiftUI | ContentView.swift (racine, barre d'outils), SettingsView.swift, WelcomeOverlay.swift |
| `Sources/ImageArm/Commands/` | Barre des menus | OptimizationCommands.swift |
| `Sources/ImageArm/Utils/` | Utilitaires et design tokens | FileSizeFormatter.swift, DesignTokens.swift, ToolbarItemID.swift |
| `Tests/ImageArmTests/` | Tests XCTest | 13 fichiers couvrant formats, optimizer, store, headless, barre d'outils, etc. |
| `tools/` | Build system outils CLI et release | Makefile, scripts/, submodules/, bin/ |

## Statistiques

| Métrique | Valeur |
|---|---|
| Fichiers Swift (source) | 20 |
| Fichiers Swift (tests) | 13 (133 tests) |
| Scripts shell | 1 (install) + 7 (build outils) + 3 (release, tap Homebrew, validation) |
| Lignes de code Swift source (approx.) | ~3 950 |
| Lignes de code Metal (inline) | ~85 |
| Outils CLI embarqués | 7 binaires dans `Contents/MacOS/` (8 compilés dans `tools/bin/`, pngcrush n'étant plus embarqué) |
| Langues supportées | 5 (fr, en, de, nl, it) |
| Dépendances Swift externes | 0 |
| Projet | Xcode (ImageArm.xcodeproj via xcodegen) |
