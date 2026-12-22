# Inventaire des composants UI — ImageArm

> Mis à jour le 2026-12-21 (v1.7.0, build 18)

## Vue d'ensemble

Interface SwiftUI macOS native. Design tokens centralisés dans `Utils/DesignTokens.swift` (couleurs par format, statuts, spacing). Composants dans `Sources/ImageArm/Views/`. L'UI est disponible en **5 langues** (fr, en, de, nl, it) via `Localizable.xcstrings`.

## Fenêtre principale

### ContentView (`Views/ContentView.swift`)

**Rôle** : Vue racine de la fenêtre principale. Orchestre l'affichage conditionnel et la barre d'outils.

**Comportement** :
- Si aucun fichier → affiche `DropZoneView`
- Si fichiers présents → affiche `FileListView` + `StatusBarView` (+ bandeau « N images — prêt à optimiser » quand des fichiers attendent hors traitement)
- Si console visible → `VSplitView` avec `FileListView` en haut et `LogConsoleView` en bas

**Fonctionnalités** :
- Glisser-déposer (`.onDrop` avec `NSItemProvider`) et sélecteur natif (`.fileImporter`, fichiers + dossiers) : l'optimisation démarre automatiquement après l'ajout
- Auto-scroll de la liste sur le fichier en cours (désactivé dès que l'utilisateur sélectionne une autre ligne)
- Alerte d'invitation au don Ko-fi (après certains lots, tant qu'aucun don n'a été fait)
- **Barre d'outils personnalisable** `.toolbar(id: "mainToolbar")` — items (ids de `Utils/ToolbarItemID.swift`) :

| id | Item | Par défaut |
|---|---|---|
| `level` | Menu du niveau (nom + icône, entrées « Niveau — indicateur de perte ») | visible |
| `console` | Bascule de la console | visible |
| `donate` | Soutenir / Merci ♥ (Ko-fi) | visible |
| `add` | Ajouter | visible, non retirable |
| `run` | Optimiser / Stop (un seul item qui bascule selon `isProcessing`) | visible, non retirable |
| `clear` | Vider | visible |
| `clearCompleted` | Vider les terminés | masqué (palette) |
| `settings` | Réglages… (`SettingsLink`) | masqué (palette) |

Règles : identifiants jamais renommés (persistance AppKit), aucun item conditionnel (`.disabled()` à la place).

**Barre des menus** (`Commands/OptimizationCommands.swift` + `ImageArmApp.swift`) :

| Menu | Entrée | Raccourci |
|---|---|---|
| Fichier | Ajouter des images… | ⌘O |
| Optimisation | Optimiser tout | ⌘↩ |
| Optimisation | Arrêter l'optimisation | ⌘. |
| Optimisation | Niveau d'optimisation (choix inline) | — |
| Optimisation | Vider la liste | ⇧⌘⌫ |
| Optimisation | Vider les terminés | — |
| Présentation | Masquer/Afficher la barre d'outils, Personnaliser la barre d'outils… (`ToolbarCommands`) | ⌥⌘T |
| Présentation | Afficher/Masquer la console | ⇧⌘L |
| ImageArm | Soutenir ImageArm ♥ | — |

### DropZoneView (`Views/DropZoneView.swift`)

**Rôle** : Zone d'accueil affichée quand la liste est vide.

**Design** : Icône centrée + « Glissez vos images ici » / « ou appuyez sur ⌘O pour ajouter des fichiers » + liste des formats (PNG · JPEG · HEIF · GIF · TIFF · AVIF · SVG · WebP · ICNS). Surbrillance au drag-over.

### FileListView (`Views/FileListView.swift`)

**Rôle** : Tableau principal listant tous les fichiers.

**Colonnes** :
| Colonne | Contenu |
|---|---|
| (icône) | `StatusIcon` — état visuel (pending/processing/done/failed) |
| Nom | `FormatBadge` (badge coloré PNG/JPEG/HEIF/GIF/TIFF/AVIF/SVG/WEBP/ICNS) + nom de fichier |
| Original | Taille originale formatée |
| Progression | `ProgressCell` — barre de progression + outil en cours |
| Optimisé | `OptimizedCell` — taille après optimisation |
| Gain | `SavingsCell` — pourcentage + économie en octets |

**Menu contextuel** : Supprimer, Ré-optimiser, Afficher dans le Finder

**Interaction** : Double-clic → afficher dans le Finder

### StatusBarView (`Views/StatusBarView.swift`)

**Rôle** : Barre d'état en bas de la fenêtre.

**Contenu** :
- Barre de progression globale (pendant le traitement)
- Compteur de fichiers (`X/Y fichiers`)
- Outil en cours (si un seul fichier traité) ou `N en cours`
- Économie totale (taille + pourcentage)
- Résumé taille originale → taille optimisée
- Après un lot avec gain : chiffre héros + bouton « Copier » (résumé dans le presse-papiers)

### WelcomeOverlay (`Views/WelcomeOverlay.swift`)

**Rôle** : Écran d'accueil affiché au premier lancement de l'application.

**Design** : Material background arrondi avec icône sparkles, titre « Bienvenue dans ImageArm », invitation (⌘O) et liste des formats, bouton « Commencer » (persiste `hasSeenWelcome`). Utilise `DesignTokens.Spacing` pour l'espacement.

## Fenêtre de réglages

### SettingsView (`Views/SettingsView.swift`)

**Rôle** : Réglages de l'application (accessibles via `⌘,` ou l'item `settings` de la barre d'outils).

**Onglets** :

#### Onglet "Optimisation"
- **Sélecteur de niveau** : 4 boutons (Rapide/Standard/Maximum/Ultra) via `LevelButton`
- **Détail du niveau** : `LevelDetailView` — description, temps estimé + grille des outils (PNG, JPEG, métadonnées)
- **Qualité personnalisée** : « Utiliser des réglages manuels (ignorer le niveau) », toggles lossy PNG/JPEG + curseurs de qualité (30-100 %, pas de 5)
- **Performance** : sélecteur d'optimisations simultanées (2/4/8/16)
- **Fichiers** : « Préserver les dates originales des fichiers », « Préserver les métadonnées (EXIF, profil couleur) » (activés par défaut)
- **Son** : « Jouer un son à la fin du traitement » (activé par défaut, v1.7.0)

#### Onglet "Outils"
- Liste des outils CLI (pngquant, oxipng, cjpeg, jpegtran, svgo, cwebp, gifsicle, tiffutil, iconutil) avec statut (trouvé/manquant)
- Chemin résolu affiché (`Contents/MacOS/` en bundle)
- Bouton « Copier install » (commande Homebrew/npm) pour les outils manquants
- Mention « Les outils CLI sont embarqués dans l'application. » + bouton « Voir les licences »

### LogConsoleView (`Views/LogConsoleView.swift`)

**Rôle** : Console de logs intégrée (panneau rétractable, ⇧⌘L).

**Composants** :
- En-tête avec compteur de lignes + boutons copier tout, vider, fermer (✕ — seule sortie quand la barre d'outils est masquée)
- `ScrollView` auto-scrolling avec `LazyVStack`
- `LogEntryRow` : timestamp + icône colorée par niveau + message

## Sous-composants réutilisables

| Composant | Fichier | Description |
|---|---|---|
| `StatusIcon` | FileListView.swift | Icône d'état par fichier (circle/spinner/checkmark/warning) |
| `FormatBadge` | FileListView.swift | Badge coloré du format (utilise `DesignTokens.FormatColor`) |
| `ProgressCell` | FileListView.swift | Barre de progression + label outil |
| `OptimizedCell` | FileListView.swift | Affichage taille optimisée |
| `SavingsCell` | FileListView.swift | Affichage gain (% + octets) |
| `LevelButton` | SettingsView.swift | Bouton de sélection de niveau |
| `LevelDetailView` | SettingsView.swift | Panneau détaillé d'un niveau d'optimisation |
| `LogEntryRow` | LogConsoleView.swift | Ligne de log avec timestamp et couleur |
| `WelcomeOverlay` | WelcomeOverlay.swift | Écran d'accueil premier lancement |

## Design Tokens (`Utils/DesignTokens.swift`)

Système centralisé de couleurs et d'espacement utilisé dans toute l'UI.

### Couleurs par format (`DesignTokens.FormatColor`)

| Format | Couleur |
|---|---|
| PNG | Bleu (`Color.blue`) |
| JPEG | Orange (`Color.orange`) |
| HEIF | Violet (`Color.purple`) |
| GIF | Rose (`Color.pink`) |
| TIFF | Indigo (`Color.indigo`) |
| AVIF | Menthe (`Color.mint`) |
| SVG | Teal (`Color.teal`) |
| WebP | Cyan (`Color.cyan`) |
| ICNS | Brun (`Color.brown`) |
| Inconnu | Gris (`Color.gray`) |

### Couleurs de statut (`DesignTokens.StatusColor`)

| Statut | Couleur |
|---|---|
| Succès | Vert (`Color.green`) |
| Erreur | Rouge (`Color.red`) |
| Avertissement | Orange (`Color.orange`) |
| En attente | Secondaire (`Color.secondary`) |
| En cours | Accent (`Color.accentColor`) |

### Espacement (`DesignTokens.Spacing`)

| Token | Valeur |
|---|---|
| xs | 4 pt |
| sm | 8 pt |
| md | 12 pt |
| lg | 16 pt |
| xl | 24 pt |
