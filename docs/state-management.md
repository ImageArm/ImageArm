# Gestion d'état — ImageArm

> Mis à jour le 2026-12-24 (v1.7.0, build 18, plus les corrections non encore publiées)

## Vue d'ensemble

ImageArm utilise le pattern **ObservableObject** natif de SwiftUI pour la gestion d'état, sans framework tiers. L'état est centralisé dans deux stores injectés via `@EnvironmentObject` : `ImageStore` et `LogStore`. Combine n'est utilisé que pour relayer les changements des `ImageFile` vers le store.

## Stores principaux

### ImageStore (`Models/ImageStore.swift`)

**Rôle** : store central de l'application. Gère la liste des fichiers, l'état de traitement, les préférences utilisateur et orchestre les lots d'optimisation.

**Annotations** : `@MainActor final class ImageStore: ObservableObject`

#### État publié

| Propriété | Type | Mécanisme | Description |
|---|---|---|---|
| `files` | `[ImageFile]` | `@Published` | Liste des fichiers. Son `didSet` réabonne le store aux `objectWillChange` de chaque `ImageFile` |
| `showFilePicker` | `Bool` | `@Published` | Contrôle l'affichage du sélecteur de fichiers |
| `isProcessing` | `Bool` | `@Published` | Un lot (principal ou auxiliaire) est en cours |
| `level` | `OptimizationLevel` | `@Published` + UserDefaults (`optimizationLevel`) | Niveau sélectionné (persisté ; Standard par défaut) |
| `showDonationPrompt` | `Bool` | `@Published` | Affiche l'alerte de don Ko-fi |
| `donationTriggerCompletedCount`, `donationTriggerTotalSavings` | `Int`, `Int64` | `@Published` | Instantané des chiffres affichés dans l'alerte de don |

#### Préférences (`@AppStorage`)

| Propriété | Clé | Défaut | Description |
|---|---|---|---|
| `maxConcurrent` | `maxConcurrent` | 4 | Optimisations simultanées (2/4/8/16 dans les Réglages) |
| `useCustomQuality` | `useCustomQuality` | `false` | Active les réglages manuels (ignore le niveau pour PNG/JPEG) |
| `pngLossyOverride` | `pngLossy` | `false` | PNG avec perte (réglage manuel) |
| `pngQualityCustom` | `pngQualityCustom` | 80 | Qualité PNG (30-100) |
| `jpegLossyOverride` | `jpegLossy` | `false` | JPEG avec perte (réglage manuel) |
| `jpegQualityCustom` | `jpegQualityCustom` | 85 | Qualité JPEG (30-100) |
| `preserveTimestamps` | `preserveTimestamps` | `true` | Restaure dates de création/modification après remplacement |
| `preserveMetadata` | `preserveMetadata` | `true` | Conserve EXIF / profils couleur (prime sur `level.stripMetadata`) |
| `playCompletionSound` | `playCompletionSound` | `true` | Joue `/System/Library/Sounds/Glass.aiff` quand le dernier lot est fini (v1.7.0, Réglages ▸ Son) |
| `donationBatchCount`, `donationNextPromptAt`, `donationDone` | idem | 0, 2, `false` | Compteurs de l'invitation au don (réinitialisés à chaque changement de version, sauf `donationDone`) |

Les réglages sont figés au démarrage d'un lot : `currentOverrides()` construit un `QualityOverrides` à partir de ces préférences.

#### Propriétés calculées

- `totalOriginalSize`, `totalOptimizedSize`, `totalSavings`, `completedCount` (terminés, échecs compris), `optimizedCount` (sans les échecs ; « déjà optimal » compte), `resultSummary`, `headlessSummary`, `firstProcessingFileID` (auto-scroll de la liste)
- Conditions d'activation partagées par la barre d'outils et la barre des menus : `canOptimize` (`!isProcessing && !files.isEmpty`), `canStop` (`isProcessing`), `canClear`, `canClearCompleted`

#### Actions

`addFiles(urls:)`, `optimizeAll()`, `stopAll()`, `clearCompleted()`, `clearAll()`, `removeFiles(_:)`, `reoptimize(_:)`

#### Ajout de fichiers (`addFiles`)

- Extensions acceptées : `png`, `jpg`, `jpeg`, `heic`, `heif`, `gif`, `tiff`, `tif`, `avif`, `svg`, `webp`, `icns` (`supportedExtensions`)
- **Dédoublonnage par chemin réel** (`resolvingSymlinksInPath()`) : contre la liste existante **et** contre le lot en cours d'ajout — un dossier et un fichier qu'il contient, ou un lien et sa cible, ne créent qu'une entrée (v1.7.0)
- **Dossiers** : parcours récursif avec `.skipsHiddenFiles` et `.skipsPackageDescendants` ; un **paquet** déposé directement (`.app`, photothèque, `.xcodeproj`…) est ignoré avec un message dans la console — réécrire les `.png`/`.icns` d'une application invaliderait sa signature (v1.7.0)

#### Lots d'optimisation

Chaque appel à `optimizeAll()` ou `reoptimize(_:)` crée un lot identifié par un `UUID` :

| État interne | Rôle |
|---|---|
| `activeBatches: [UUID: Task]` | Lots en cours, quelle que soit leur origine (« Optimiser », dépôt pendant un traitement, « Ré-optimiser ») |
| `claims` | **Registre des fichiers détenus** : chemin réel d'un fichier en file ou en traitement → lot propriétaire |
| `running` | Fichiers en cours de réécriture, même retirés de la liste ; un second traitement du même fichier attend la fin du premier |
| `completionToAnnounce` | Un « Optimiser » s'est terminé : la fin sera annoncée quand plus aucun lot ne tournera |
| `drainingTasks: [UUID: Task]` | Lots annulés par `stopAll()` dont les tâches n'ont pas fini de se dérouler |

Déroulé :
1. `claim(_:for:)` ne retient que les fichiers `.pending` sans propriétaire — un fichier déjà dans la file d'un lot n'est pas relancé une seconde fois en parallèle sur les mêmes temporaires (v1.7.0).
2. `runBatch` **attend d'abord les `drainingTasks`** (lots annulés), puis traite le lot via `withBoundedConcurrency` (`TaskGroup` limité à `maxConcurrent`).
3. Un fichier retiré de la liste avant son tour perd sa place dans le registre et n'est pas traité ; retiré pendant son traitement, celui-ci va au bout. Remis dans la liste, il attend la fin du premier traitement.
4. Après chaque fichier, `release(_:from:)` libère le registre — seulement si le lot en est encore propriétaire (après un Stop, un nouveau lot peut l'avoir repris).
5. Fin du **dernier** lot en cours (`batchEnded`) : `isProcessing = false`, puis, une seule fois, log « Traitement terminé » et son si `playCompletionSound`. « Ré-optimiser » seul reste silencieux.

`reoptimize(_:)` refuse un fichier en traitement **ou** déjà détenu par un lot.

`stopAll()` annule tous les lots en cours, les déplace dans `drainingTasks`, vide `claims`, repasse `isProcessing` à `false` et remet en `.pending` les fichiers en cours. Côté `ImageOptimizer`, un fichier interrompu repasse en `.pending` au lieu de `.failed`.

### LogStore (`Models/LogStore.swift`)

**Rôle** : singleton pour le journal d'activité.

**Annotations** : `@MainActor final class LogStore: ObservableObject`

| Propriété | Type | Mécanisme | Description |
|---|---|---|---|
| `entries` | `[LogEntry]` | `@Published` | Entrées du journal (500 dernières conservées) |
| `isVisible` | `Bool` | `@Published` | Visibilité de la console (non persistée) |
| `lastEntryID` | `LogEntry.ID?` | calculé | Ligne suivie par la console : le nombre de lignes ne change plus au-delà de 500 |

**Accès global** : `LogStore.shared` (singleton), `optiLog()` (fonction globale, poste sur le `MainActor`). Niveaux : `info`, `success`, `warning`, `error`, `gpu`.

### ImageFile (`Models/ImageFile.swift`)

**Rôle** : état observable par fichier.

**Annotations** : `@MainActor final class ImageFile: ObservableObject, Identifiable`

| Propriété | Type | Mécanisme | Description |
|---|---|---|---|
| `id`, `url`, `realPath`, `format` | `UUID`, `URL`, `String`, `ImageFormat` | `let` | Identité, fichier réellement traité (liens résolus), format détecté par extension |
| `originalSize` | `Int64` | `@Published` (lecture seule) | Taille de l'image visée, liens résolus |
| `optimizedSize` | `Int64?` | `@Published` | Taille après optimisation. Le gain reste affiché si une ré-optimisation ne trouve pas mieux, échoue ou est arrêtée ; `refreshSize()` repart de zéro si l'image a changé entre-temps |
| `status` | `OptimizationStatus` | `@Published` | État courant |

## Flux de données

```
ImageArmApp
  └─ @StateObject store = ImageStore()
      ├─ .environmentObject(store) + LogStore.shared → ContentView
      │   ├─ FileListView (lecture files, status ; menu contextuel)
      │   ├─ DropZoneView (pas d'accès direct au store)
      │   ├─ StatusBarView (lecture totaux, isProcessing)
      │   └─ LogConsoleView (LogStore)
      ├─ .environmentObject(store) + LogStore.shared → SettingsView
      └─ .commands → OptimizationCommands(store:logStore:)  (@ObservedObject, pas d'environnement)
```

## Persistance

- **UserDefaults** via `@AppStorage` (et `UserDefaults` direct pour `level`) : préférences utilisateur
- **AppKit** : disposition de la barre d'outils (`NSToolbar Configuration mainToolbar`) ; visibilité restaurée par `AppDelegate` (clé `toolbarVisible`)
- `hasSeenWelcome` (`@AppStorage` dans `ContentView`) : écran d'accueil déjà vu
- **Pas de base de données** : l'état des fichiers est transitoire (durée de la session)
- **Pas de cache** : les fichiers sont traités en place sur le disque

## Enum d'état : OptimizationStatus

```swift
enum OptimizationStatus: Equatable {
    case pending
    case processing(tool: String, step: Int, totalSteps: Int)
    case done(savedBytes: Int64)
    case alreadyOptimal
    case failed(String)
}
```

Propriétés calculées : `isComplete` (`done`, `alreadyOptimal`, `failed`), `progress` (0...1), `currentTool`, `stepInfo`

## Mode headless

L'application supporte un mode headless (`--headless`) détecté au lancement via `CommandLine.arguments`. Dans ce mode :
- `AppDelegate.runHeadless()` crée son propre `ImageStore`, y ajoute les fichiers/dossiers passés en arguments, puis les optimise directement via un `ImageOptimizer` (`withBoundedConcurrency`), avec le niveau et les réglages enregistrés
- Pas de fenêtre (politique d'activation `.prohibited`)
- Une notification macOS (`UNUserNotificationCenter`) résume le résultat
- L'application quitte : code 0, ou 1 si au moins un fichier a échoué (ou si aucun fichier n'est valide)

## Localisation

L'interface utilise `Localizable.xcstrings` (`sourceLanguage: fr`) : les chaînes françaises du code servent de clés, avec des traductions en, de, nl, it. La langue de développement est le **français** (`developmentRegion: fr` dans `project.yml`, `CFBundleDevelopmentRegion = fr` dans `Info.plist`) — elle doit le rester, sinon aucun `fr.lproj` n'est produit et les utilisateurs français retombent sur l'anglais.
