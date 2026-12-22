---
name: release
description: Publier une nouvelle version d'ImageArm de bout en bout — tests, release GitHub (DMG), tap Homebrew, wiki interne, wiki GitHub FR/EN, README et docs/. À utiliser dès que l'utilisateur demande une release, une nouvelle version, « release sur git / homebrew », ou de mettre à jour le wiki ou la doc après une release. Ne jamais s'arrêter après release.sh : la doc fait partie de la release.
---

# Release ImageArm

Une release n'est **terminée** que lorsque les 7 étapes ci-dessous sont faites et vérifiées.
`release.sh` ne couvre que les étapes 3 à 5 : le wiki GitHub, le README et `docs/` sont
à la main et ont été oubliés de la v1.4.0 à la v1.7.0. Ne pas annoncer « release livrée »
avant l'étape 7.

## 1. Pré-vol

```bash
git status --short --branch        # main, à jour avec origin, rien d'imprévu
git log --oneline $(git describe --tags --abbrev=0)..HEAD   # contenu de la release
xcodebuild -project ImageArm.xcodeproj -scheme ImageArm -destination 'platform=macOS' test
```

- Tous les tests verts (2 `GPUBenchmarkTests` skippés tant que `Tests/fixtures/benchmark/` est vide).
- Le travail à publier est commité et poussé sur `main`.
- Si un push SSH est refusé « to madjuju » : voir *Pièges* plus bas.

## 2. Version et notes

- Version sémantique depuis le dernier tag : nouvelle fonctionnalité visible → mineure
  (1.6.3 → 1.7.0), corrections seules → patch. Le build est incrémenté par le script.
- Notes en **français**, pour l'utilisateur final, format des entrées de
  `.omc/wiki/releases.md` : une ligne de résumé (`Feat:` / `Fix:`), puis une puce en gras
  par changement visible, puis `Tests : avant → après`.
- Les notes couvrent **tous** les commits depuis le dernier tag, pas seulement le dernier.

## 3. release.sh — toujours SANS notarisation

```bash
SKIP_NOTARIZE=1 bash tools/scripts/release.sh <version> "<notes>" > <scratchpad>/release-<version>.log 2>&1
```

Le mainteneur ne notarise pas (décision du 2026-12-21) : ne pas proposer de recréer le profil
`AC_PASSWORD`. Lancer en arrière-plan (build + DMG ≈ plusieurs minutes). Le script fait :
bump `Info.plist` → signature des outils → build propre + DMG → vérification des signatures →
entrée dans `.omc/wiki/releases.md` → commit `Chore: bump version …` + push HTTPS (token gh du
compte ImageArm) → `gh release create` → `update-homebrew-tap.sh`.

S'il échoue avant le commit, rien n'est publié : `git checkout Info.plist` avant de relancer.

## 4. Vérifier la release GitHub et le tap

```bash
export GH_TOKEN=$(gh auth token --user ImageArm)
gh release view v<version> --repo ImageArm/ImageArm --json url,assets --jq '.url, .assets[].name'
curl -s https://raw.githubusercontent.com/ImageArm/homebrew-tap/main/Casks/imagearm.rb | grep -E 'version|sha256'
shasum -a 256 /tmp/ImageArm-<version>.dmg     # doit égaler le sha256 du cask
git status --short --branch                   # main == origin/main
```

## 5. Wiki interne (`.omc/wiki/`, versionné)

`releases.md` est écrit par le script. Mettre à jour à la main, si la release les touche :
`architecture.md`, `bugs-connus.md`, `release-process.md`, `index.md` (champ `updated:`).

## 6. Wiki GitHub (`ImageArm/ImageArm.wiki.git`, branche `master`)

```bash
git clone -q https://github.com/ImageArm/ImageArm.wiki.git <scratchpad>/ghwiki
```

- Pages en **paires FR/EN** à garder alignées : `Home`/`Overview`, `Installation`/`Setup`,
  `Utilisation`/`Usage`, `Niveaux-d'optimisation`/`Optimization-Levels`,
  `Pipeline-technique`/`Technical-Pipeline`, nouveautés FR/EN, `_Sidebar`.
- Reporter chaque changement visible de la release : formats, pipeline par format, réglages
  (sections de `SettingsView`), barre d'outils et menus (`OptimizationCommands`), raccourcis,
  comportements de sécurité des fichiers. Libellés anglais : `Localizable.xcstrings`.
- Vérifier dans le code (`OptimizationLevel.swift`, `ImageOptimizer.swift`) plutôt que
  recopier l'ancien wiki.
- Pousser avec le token du compte ImageArm, jamais écrit sur disque :
  `git push https://ImageArm:$(gh auth token --user ImageArm)@github.com/ImageArm/ImageArm.wiki.git master`

## 7. README et `docs/`

- `README.md` est bilingue (FR puis EN) : les deux moitiés restent alignées.
- `docs/` est dans `.gitignore` mais ses fichiers sont suivis : `git add` explicite.
- Mettre à jour formats, fonctionnalités, nombre de tests, process de build/release.
- Mettre à jour aussi le nombre de tests dans `CLAUDE.md` s'il a changé.
- Commit `Docs: … v<version>` puis push.

## Rapport final

Une ligne par étape avec la preuve : URL de la release, sha256 du cask = sha256 du DMG,
hash des commits (dépôt + wiki GitHub), pages et fichiers de doc modifiés. Signaler tout
ce qui n'a pas été fait.

## Pièges connus

- **Push SSH refusé « Permission to ImageArm/ImageArm.git denied to madjuju »** : le
  multiplexage SSH réutilisait la connexion du compte madjuju. `~/.ssh/config` doit avoir
  `ControlPath ~/.ssh/cm-%r@%n:%p` (`%n`, pas `%h`) dans le `Host *` de tête, et l'alias
  `github.com-imagearm` → `ssh.github.com` port 443 (le port 22 peut être bloqué).
  Contrôle : `ssh -T git@github.com-imagearm` doit répondre « Hi ImageArm! ».
- **`gh` actif = madjuju** (droit pull seulement) : toujours `gh auth token --user ImageArm`.
- **DMG non notarisé** : Gatekeeper avertit au premier lancement (clic droit → Ouvrir) ;
  la doc d'installation doit le dire.
