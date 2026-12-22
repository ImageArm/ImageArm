---
title: Procédure de release
category: pattern
tags: [release, git, homebrew, dmg, wiki, ssh]
updated: 2026-12-21
---

# Procédure de release ImageArm

## Commande de release

Toutes les releases actuelles passent par :

```bash
SKIP_NOTARIZE=1 bash tools/scripts/release.sh <version> "<notes>"
# ex. SKIP_NOTARIZE=1 bash tools/scripts/release.sh 1.7.1 "Fix: …"
```

**`SKIP_NOTARIZE=1` est utilisé systématiquement** : le mainteneur publie sans notarisation Apple. Conséquence côté utilisateur : le DMG (et l'app installée par Homebrew) déclenche l'avertissement Gatekeeper au premier lancement — clic droit → Ouvrir sur macOS 14, Réglages Système → Confidentialité et sécurité → « Ouvrir quand même » sur macOS 15+. C'est documenté dans le README (section Installation).

> Le commentaire d'en-tête de `release.sh` présente encore `SKIP_NOTARIZE=1` comme « dépannage uniquement » : c'est le chemin de notarisation qui est aujourd'hui l'exception.

Les notes sont multi-lignes (Markdown) : elles servent à la fois de message de commit (`Chore: bump version X.Y.Z (build N) — <notes>`), d'entrée dans [[releases]] et de description de la GitHub Release.

## Prérequis (dépôt fraîchement cloné)

⚠️ `make dmg` **ne compile pas** les outils CLI — il se contente de les copier depuis `tools/bin/`, qui est gitignoré. Sans cette étape, le build Release échoue sur `PhaseScriptExecution Copier outils CLI`.

```bash
git submodule update --init --recursive
brew install rust oven-sh/bun/bun cmake autoconf automake create-dmg xcodegen
make -f tools/Makefile tools    # compile les 8 binaires (~5 min ; pngcrush n'est pas embarqué)
```

Autres prérequis de la machine de build :
- Identité **« Developer ID Application »** dans le trousseau : les 7 outils embarqués et le bundle doivent la porter (contrôlé à l'étape 2b, même sans notarisation).
- `gh` authentifié sur le compte **ImageArm** (`gh auth login --user ImageArm`) — voir étape 4.

Vérifier que la suite est verte — elle tourne contre les binaires embarqués :

```bash
xcodebuild -project ImageArm.xcodeproj -scheme ImageArm -destination 'platform=macOS' test
```

> 133 tests ; les 2 `GPUBenchmarkTests` sont `skipped` tant que le corpus d'images de `Tests/fixtures/benchmark/` est absent (images gitignorées) — c'est normal.

## Étapes de `release.sh`

Le numéro de build est calculé automatiquement : `CFBundleVersion` actuel + 1.

### 0. Pré-vol

- **Notarisation** : avec `SKIP_NOTARIZE=1`, simple avertissement « le DMG sera publié SANS notarisation ». Sinon, `notarytool history` valide le profil de trousseau (`AC_PASSWORD`, surchargeable via `KEYCHAIN_PROFILE`) et l'identité Developer ID est détectée — **avant** le bump, pour ne pas découvrir un 401 après dix minutes de build.

### 1. Bump de version

`PlistBuddy` écrit `CFBundleShortVersionString = <version>` et `CFBundleVersion = build+1` dans `Info.plist` (clés exactes, pas de `sed`).

### 2. Build DMG

Dans l'ordre :
1. **Droit push** : `gh api repos/ImageArm/ImageArm` avec le token du compte ImageArm doit répondre `permissions.push = true`, sinon arrêt.
2. **Outils présents** : les 7 binaires (`pngquant oxipng cjpeg jpegtran svgo cwebp gifsicle`) doivent exister dans `tools/bin/`.
3. `make -f tools/Makefile sign-tools` — signature Developer ID + Hardened Runtime.
4. `xcodegen generate`.
5. **Build propre** : `rm -rf build/DerivedData build/ImageArm.app build/ImageArm.dmg`.
6. `make -f tools/Makefile dmg` (avec nettoyage des volumes `/Volumes/dmg.*` résiduels et **une seconde tentative** en cas d'échec de `create-dmg`).

Deux pièges que le script contourne :

1. **`make release` n'appelle pas `sign-tools`.** Fraîchement compilés, les binaires de `tools/bin/` sont en signature **ad-hoc** ; Xcode scelle le bundle sans les resigner.
2. **Le build incrémental produit un bundle invalide.** Le script post-compile recopie `tools/bin/` à chaque build, mais Xcode saute la phase CodeSign si l'exécutable n'a pas changé : le bundle reste scellé sur les anciens hachages et `codesign --verify --deep --strict` sort `nested code is modified or invalid`. D'où le build propre.

### 2b. Vérification du DMG

Le DMG est monté en lecture seule ; `codesign --verify --deep --strict` sur `ImageArm.app`, puis `codesign -dv --verbose=2` sur chacun des 7 outils doit montrer `Authority=Developer ID Application` (la verbosité 2 est indispensable). Un échec annule la publication.

Équivalent manuel :

```bash
hdiutil attach build/ImageArm.dmg -nobrowse -readonly -mountpoint /tmp/v
codesign --verify --deep --strict /tmp/v/ImageArm.app     # doit sortir silencieusement
codesign -dv --verbose=2 /tmp/v/ImageArm.app/Contents/MacOS/gifsicle 2>&1 | grep "Developer ID"
hdiutil detach /tmp/v
```

### 2c. Signature du DMG, notarisation, agrafage — sautée avec `SKIP_NOTARIZE=1`

Sans `SKIP_NOTARIZE`, le script signe le DMG, le soumet (`notarytool submit --wait --output-format json`), lit le champ `status` (notarytool sort en 0 même sur `Invalid`), agrafe (`stapler staple` + `validate`) et contrôle avec `spctl --assess --type open`. Tout se fait avant le commit : agrafer modifie le DMG, donc le sha256 du cask. Un refus d'Apple affiche le journal et s'arrête avant tout commit (Info.plist reste incrémenté : `git checkout Info.plist` avant de relancer).

Profil de trousseau, si un jour la notarisation est réactivée :

```bash
xcrun notarytool store-credentials AC_PASSWORD \
    --apple-id <identifiant Apple> --team-id <Team ID> --password <mot de passe d'app>
```

La cible `make -f tools/Makefile notarize` existe aussi, mais son `| tail` masque un refus d'Apple : préférer le chemin de `release.sh`.

### 3. Wiki interne

Avant le commit (pour être inclus dedans) : l'entrée `## vX.Y.Z (build N) — date` + notes est insérée sous le titre de `.omc/wiki/releases.md`, et le champ `updated:` du frontmatter est mis à jour.

### 4. Commit + push (HTTPS via le token gh du compte ImageArm)

```bash
git add Info.plist ImageArm.xcodeproj .omc/wiki/releases.md
git add -u Sources/ Tests/ docs/ tools/ project.yml
git commit -m "Chore: bump version X.Y.Z (build N) — <notes>"
```

⚠️ Seuls les fichiers **déjà suivis** de `Sources/ Tests/ docs/ tools/ project.yml` sont ajoutés (`git add -u`) : un fichier nouveau doit avoir été commité avant. Tout le `.xcodeproj` est indexé, car `xcodegen generate` peut régénérer le `.xcscheme` partagé — laissé hors index, il faisait échouer le `pull --rebase`.

Puis le push passe par **HTTPS avec le token du compte ImageArm**, demandé explicitement :

```bash
git remote set-url origin "https://ImageArm:$(gh auth token --user ImageArm)@github.com/ImageArm/ImageArm.git"
git pull origin main --rebase
git push origin main
git remote set-url origin git@github.com-imagearm:ImageArm/ImageArm.git
```

Deux comptes `gh` coexistent sur la machine de build :

| Compte | Droits sur `ImageArm/ImageArm` |
|---|---|
| `madjuju` (souvent l'actif) | `pull` seulement — **push refusé** |
| `ImageArm` | `admin` / `push` |

`gh auth token` sans `--user` renvoie le token du compte *actif* : d'où l'option explicite. Un `trap` restaure l'URL SSH même si le script s'interrompt (sinon le token resterait en clair dans `.git/config`) ; un run précédent interrompu est détecté et ramené au remote SSH.

### 5. GitHub Release

Le DMG est copié en `/tmp/ImageArm-X.Y.Z.dmg` — **ce nom est imposé** par le cask Homebrew — puis :

```bash
GH_TOKEN=<token ImageArm> gh release create vX.Y.Z /tmp/ImageArm-X.Y.Z.dmg \
  --title "ImageArm X.Y.Z" --notes "<notes>"
```

### 6. Tap Homebrew

```bash
bash tools/scripts/update-homebrew-tap.sh X.Y.Z   # sans argument : dernière release
```

Le script lit le sha256 du DMG dans les assets de la release (`digest`), clone [ImageArm/homebrew-tap](https://github.com/ImageArm/homebrew-tap) avec le token du compte ImageArm, met à jour `Casks/imagearm.rb` (version + sha256) et pousse. Un workflow GitHub Actions met aussi le cask à jour à la publication d'une release : si le cask est déjà à jour, le script sort en succès sans rien pousser. À relancer à la main si l'étape a échoué.

## Après la release

`release.sh` ne touche ni au wiki GitHub, ni au README, ni à `docs/`. À faire à la main, puis commiter :

1. **Wiki GitHub** — dépôt séparé `ImageArm/ImageArm.wiki.git` :

   ```bash
   git clone git@github.com-imagearm:ImageArm/ImageArm.wiki.git
   ```

   Les pages vont **par paires FR/EN**, à tenir alignées (chaque page FR renvoie à sa version EN en tête, et inversement) :

   | Français | English |
   |---|---|
   | `Home.md` | `Overview.md` |
   | `Installation.md` | `Setup.md` |
   | `Utilisation.md` | `Usage.md` |
   | `Niveaux-d'optimisation.md` | `Optimization-Levels.md` |
   | `Pipeline-technique.md` | `Technical-Pipeline.md` |

   `_Sidebar.md` liste les deux colonnes : y ajouter toute nouvelle paire.

2. **README.md** — bilingue, moitié FR puis moitié EN : toute modification se fait dans les deux moitiés (formats, fonctionnalités, raccourcis, installation, nombre de tests).
3. **docs/** — mettre à jour les pages concernées et leur date « Mis à jour le » : `architecture.md` (pipeline, niveaux), `state-management.md` (préférences `@AppStorage`, `ImageStore`), `ui-component-inventory.md` (barre d'outils, menus, Réglages), `development-guide.md` / `source-tree-analysis.md` / `project-overview.md` / `index.md` (nombre de tests et de fichiers).
4. **Wiki interne** — relire l'entrée générée dans [[releases]] ; mettre à jour [[architecture]] et [[bugs-connus]] si besoin.

## Note SSH (remote `git@github.com-imagearm:…`)

Le remote `origin` est `git@github.com-imagearm:ImageArm/ImageArm.git`. Dans `~/.ssh/config`, l'alias `github.com-imagearm` passe par **`ssh.github.com:443`** (`HostName ssh.github.com`, `Port 443`) avec `IdentityFile ~/.ssh/imagearm` et `IdentitiesOnly yes`.

Deux pièges, qui donnent tous deux « Hi madjuju! » / `Permission … denied to madjuju` :

1. **Multiplexage** : le `Host *` de tête active `ControlMaster auto`. Le `ControlPath` doit utiliser **`%n`** (alias tapé) et non `%h` (HostName résolu) :

   ```
   ControlPath ~/.ssh/cm-%r@%n:%p
   ```

   Avec `%h`, `github.com` et `github.com-imagearm` (même `ssh.github.com:443`) partagent le même socket : l'alias réutilise la connexion maître ouverte par `github.com`, authentifiée avec la clé du compte madjuju. Le bloc `Host github.com` déclare encore `%h`, mais c'est la première valeur rencontrée qui gagne (`Host *` de tête), donc `%n`.
2. **Ordre des clés** : `IdentityFile` est cumulatif ; la clé par défaut (`~/.ssh/id_rsa`) doit être dans un `Host *` **en fin** de fichier. Voir [[bugs-connus#ssh-mauvais-compte]].

Vérification :

```bash
ssh -T git@github.com-imagearm             # doit répondre « Hi ImageArm! »
ssh -G github.com-imagearm | grep -E 'controlpath|identityfile|hostname|port'
```

Le push SSH direct fonctionne ; `release.sh` reste toutefois sur HTTPS + token (étape 4).
