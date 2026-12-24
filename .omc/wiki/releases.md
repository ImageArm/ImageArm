---
title: Historique des releases
category: session-log
tags: [release, changelog, version]
updated: 2026-12-24
---

# Historique des releases ImageArm

## v1.7.1 (build 19) — 2026-12-24

Fix: les photos HDR, animées ou avec profondeur ne sont plus abîmées, et les images gardent leur orientation.

- **Photos HDR, profondeur, photos animées** : un JPEG qui porte une carte HDR, des données de profondeur, plusieurs images ou une vidéo est désormais laissé intact, comme les HEIC et AVIF depuis la 1.6.3. Le simple aperçu qu'un appareil photo joint à ses JPEG n'empêche pas de les alléger ; il est alors retiré.
- **Orientation** : quand les métadonnées sont supprimées, une photo prise à la verticale reste droite, en JPEG, HEIC, AVIF, PNG et WebP.
- **PNG** : une animation garde toutes ses images en Maximum et Ultra. « Préserver les métadonnées » conserve bien l'auteur, les textes, l'Exif et la résolution.
- **Droits et étiquettes** : l'image optimisée garde les droits d'accès, les partages et les étiquettes du Finder de l'original.
- **Fichiers verrouillés ou abîmés** : ils sont affichés en échec et ne sont pas modifiés. Les restes d'un arrêt brutal n'empêchent plus d'optimiser une image.
- **Liste et résultats** : un fichier retiré avant son tour n'est plus traité, les échecs ne sont plus comptés comme optimisés, le gain reste affiché après une ré-optimisation sans effet, et le son de fin ne retentit qu'une fois, quand tout est terminé.
- **Console** : elle continue de suivre la dernière ligne au-delà de 500 lignes.
- **Sécurité** : l'application installée ne lance plus d'outil trouvé dans le dossier depuis lequel elle est démarrée.

Tests : 133 → 173.

## v1.7.0 (build 18) — 2026-12-21

Feat: réglage pour couper le son de fin de traitement, et trois corrections du traitement par lots.

- **Son de fin de traitement** : nouvelle section « Son » dans les Réglages pour désactiver le son joué à la fin d'un lot. Il reste actif par défaut.
- **Fichier traité deux fois** : déposer un fichier déjà en cours de traitement (ou un dossier qui le contient, ou un lien vers lui) ne lance plus un second traitement en parallèle sur le même fichier.
- **Stop puis Optimiser** : relancer juste après un arrêt attend désormais la fin des tâches annulées. Un fichier interrompu repasse en attente au lieu d'être marqué en échec.
- **Paquets** : un dossier déposé n'est plus parcouru à l'intérieur des paquets (.app, photothèque, .xcodeproj), dont la signature serait invalidée. Un paquet déposé directement est ignoré.

Tests : 125 → 133.

## v1.6.3 (build 17) — 2026-12-21

Fix: trois défauts du pipeline qui pouvaient toucher à vos fichiers.

- **Plantage à l'arrêt** : cliquer sur Stop pendant un traitement pouvait faire quitter l'application et laisser des fichiers temporaires à côté des images.
- **Liens symboliques** : optimiser un lien symbolique vers un PNG réécrivait le fichier cible directement, sans passer par la corbeille. La cible est désormais traitée comme n'importe quel fichier (original mis à la corbeille) et le lien reste intact.
- **HEIC et AVIF à plusieurs images** : un fichier animé, ou une photo portant une gain map HDR ou des données de profondeur, était réduit à sa seule image principale. Ces fichiers sont maintenant laissés intacts.

Tests : 121 → 125.

## v1.6.2 (build 16) — 2026-12-21

Sécurité : mise à jour des outils embarqués gifsicle 1.100, svgo 4.1.0 et oxipng 10.2.1.

- **gifsicle 1.96 → 1.100** : corrige des écritures hors limites en mémoire au décodage d'un GIF malveillant. Mise à jour recommandée si vous optimisez des GIF de provenance inconnue.
- **svgo 4.0 → 4.1.0** : analyse XML plus stricte et correctifs de sécurité amont. Un SVG contenant des références de caractères invalides est désormais signalé en erreur au lieu d'être réécrit.
- **oxipng 10.1.0 → 10.2.1** : optimisation PNG plus rapide, meilleurs résultats sur les images indexées.

Aucun changement d'interface. Tests : 121 au vert.

## v1.6.1 (build 15) — 2026-09-19

Fix: « Masquer la barre d'outils » (⌥⌘T) ne survivait pas au relancement.

La barre réapparaissait au lancement suivant, ce qui vidait de son sens la fonctionnalité annoncée en 1.6.0. AppKit enregistrait pourtant bien le choix — c'est SwiftUI qui reposait la barre en visible à la création de la fenêtre. Le choix est désormais restauré explicitement au démarrage, dans les deux sens.

Merci à @eduardodesigner pour le signalement initial (#7).

## v1.6.0 (build 14) — 2026-09-19

Feat: barre d'outils masquable et personnalisable (#7)

- **Présentation ▸ Masquer la barre d'outils** (⌥⌘T) et **Personnaliser la barre d'outils…** : glisser-déposer des boutons, modes Icône / Texte / Icône et texte, disposition mémorisée par macOS.
- Deux nouveaux boutons disponibles dans la palette de personnalisation : **Vider les terminés** et **Réglages…**
- **Nouveau menu Optimisation** : Optimiser tout (⌘↩), Arrêter l'optimisation (⌘.), Niveau d'optimisation, Vider la liste (⇧⌘⌫), Vider les terminés. Toutes les actions de la barre d'outils existent désormais aussi dans la barre des menus — l'app reste entièrement pilotable barre masquée.
- Présentation ▸ Afficher/Masquer la console (⇧⌘L), plus un bouton de fermeture dans l'en-tête de la console.
- Optimiser et Stop fusionnés en un seul bouton qui bascule selon l'état du traitement.

Fix: trois chaînes des Réglages n'étaient pas traduites (« Fichiers » et les deux options de préservation).

Tests: 111 → 121.

## v1.5.1 (build 13) — 2026-09-19

**Feat : support des fichiers `.icns` + restauration de l'UI française**

- **`.icns`** : pipeline `iconutil -c iconset` → oxipng sur chaque PNG → `iconutil -c icns`.
  Outils natifs macOS, zéro dépendance. Les `.icns` legacy sans ressource PNG sont ignorés. (closes #6)
- **UI française restaurée** : `Localizable.xcstrings` déclare `sourceLanguage: fr` mais
  `CFBundleDevelopmentRegion` valait `en` — aucun `fr.lproj` n'était généré et les utilisateurs
  français recevaient les traductions anglaises. Voir [[bugs-connus#localisation-fr]].
- **Sélecteur de niveau refondu** : un `Picker` `.menu` n'affiche que l'icône de son `Label`,
  le niveau sélectionné était invisible et une capsule `(compression max)` compensait.
  Remplacé par un menu unique « Rapide — sans perte » … « Ultra — compression extrême ».
- **5 correctifs de fiabilité du pipeline** (revue adversariale) : ordre du `DispatchGroup`
  avant `process.run()`, `guard !Task.isCancelled` avant chaque `finalize()`, backups
  `.imagearm.backup` préservés du nettoyage, fuite des tâches auxiliaires, `isProcessing`
  pendant un reoptimize.
- **gifsicle de nouveau embarqué** : il était copié dans le bundle sans règle de compilation.
  Voir [[bugs-connus#gifsicle-jamais-compile]].
- **Suite de tests réparée** : elle ne compilait plus depuis la 1.3.3 et masquait 17 tests
  obsolètes. 111 tests au vert.

Note : les versions 1.5.0 (build 12) et le tag associé n'ont jamais été publiés — la chaîne
de release était cassée. Voir [[release-process]] pour les garde-fous ajoutés.

## v1.4.0 (build 11) — 2026-05-21

**Feat : préserver les métadonnées (EXIF, profils couleur, commentaires SVG)**

- Nouveau toggle "Préserver les métadonnées (EXIF, profil couleur)" dans Settings → Fichiers (activé par défaut)
- `QualityOverrides.preserveMetadata` + `effectiveStripMetadata(level:)` — préserve indépendamment du niveau
- 8 call sites `level.stripMetadata` remplacés par `overrides.effectiveStripMetadata(level:)` dans `ImageOptimizer`
- **cwebp** : `-metadata all` ajouté quand préservation active (défaut cwebp = strip, logique inverse)
- **svgo v4** : config `.mjs` écrite dans `FileManager.default.temporaryDirectory` avec `removeComments: false, removeMetadata: false`
- `LevelDetailView` reflète le comportement effectif (toggle global prime sur le niveau)
- `@AppStorage("preserveMetadata")` — persisté entre les sessions
- Migration : les utilisateurs existants voient leurs métadonnées préservées par défaut (changement silencieux pour standard/high/ultra)
- Limitation connue : `pngquant --strip` (hardcodé) supprime les métadonnées même si toggle activé
- Clôture issue #4

## v1.3.3 (build 10) — 2026-05-21

**Feat : préserver les dates des fichiers lors de l'optimisation**

- Nouveau toggle "Préserver les dates originales des fichiers" dans Settings → Optimisation → section "Fichiers" (activé par défaut)
- `safeReplace()` capture les timestamps avant remplacement et les restaure via `FileManager.setAttributes`
- Propagation via `QualityOverrides.preserveTimestamps`, persisté avec `@AppStorage`
- Tous les formats : PNG, JPEG, HEIF, GIF, TIFF, AVIF, SVG, WebP + mode headless
- Clôture issue #5

## v1.3.1 (build 8) — 2026-04-17

**Fix : ouverture multi-fenêtres sur sélection multiple**

- Correction du bug où sélectionner N fichiers (clic droit > Ouvrir avec) ouvrait N fenêtres
- Cause : SwiftUI `WindowGroup` créait une fenêtre par `kAEOpenDocuments` Apple Event reçu
- Fix : interception de `kAEOpenDocuments` dans `applicationWillFinishLaunching` avant le handler SwiftUI
- Ajout de `LSMultipleInstancesProhibited` dans `Info.plist`
- Ajout de `AppDelegateTests` (10 cas de test)

Voir [[bugs-connus#multi-fenetres]] pour le diagnostic complet.

## v1.3.0 (build 7) — 2026-03-22

**Simplification pipeline PNG**

- Retrait GPU Metal et pngcrush du pipeline PNG
- Pipeline PNG simplifié : pngquant → oxipng uniquement
- Correction crash use-after-free dans `GPUProcessor.quantizePNG` (build 6)

## v1.2.2 (build 5)

- Fix Quick Action Finder
- Distribution Homebrew Cask via `imagearm/tap/imagearm`
- GitHub Actions pour mise à jour automatique du tap
