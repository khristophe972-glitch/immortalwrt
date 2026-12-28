# Chantier — migration sans-fil `backports 7.2` + `mt76 be5ce791`

> Ouvert le **27/09/2026** sur instruction de Christophe (« ouvre le chantier, commence par
> l'analyse des conflits »). ✅ **CHANTIER EXÉCUTÉ le 27/09/2026** : jeu amont 7.2 **adopté**,
> Makefiles bumpés, **3 commits** (un par paquet) **poussés** (`2dbe7ee0f5`), **une** passe CI
> **lancée** (`36302852621`). Les §1-4 sont l'analyse de conflits (conservée telle qu'établie) ;
> l'**état final** est en **§6bis**.

## 1. Objet et cible

| | mac80211 | mt76 |
|---|---|---|
| **nous** (`openwrt-6.18`) | `6.18.39` (pin `aac6df7bdc`¹) | `59676919ea` (07-01) |
| **cible** (immortalwrt `master`, même noyau 6.18) | `7.2` (`PKG_SOURCE_VERSION:=7.2`) | `be5ce791` (09-01) |
| patches nous | **184** (13 dirs) | **33** |
| patches cible | **158** (12 dirs) | **1** |

¹ ⚠️ **Piège de méthode payé** : `aac6df7bdc` (« mac80211: bump to version 6.18.39 », 07-21)
n'est **pas** l'ancêtre du bump 7.2 — c'est un commit d'une **autre lignée**. La référence
« amont juste avant 7.2 » correcte est **`bf44cb5fb0^`** (parent du commit
`bf44cb5fb0` « mac80211: update to version 7.2 », 16/08). Comparer à `aac6df7bdc` faisait
apparaître `mwl/110,111` comme fork-local à tort.

🔴 **`immortalwrt/master` n'ajoute rien sur ces chemins** : les SHA renvoyés par l'API pour
`package/kernel/mac80211/...` sont **identiques** à ceux d'`openwrt/openwrt` ⇒ immortalwrt
`master` = amont pur ici. **Notre `mtk/` n'existe chez immortalwrt ni à 6.18.39 ni à master** :
il vient d'ailleurs (import du 16/08/2026, commit `5ee63b1d58`), pas d'une branche amont à
recopier.

## 2. Le bump 7.2 de l'amont EST la carte de correspondance

Commit de référence : **`bf44cb5fb0`**. Sur `package/kernel/mac80211/patches/` :
**18 supprimés · 90 modifiés · 4 ajoutés**.

### 2.1 Les 18 patches SUPPRIMÉS par l'amont (⇒ leurs correctifs sont dans la tarball 7.2)

`ath12k/001-v7.1-…hwmon` · `ath9k/341-…obtain-system-gpios` ·
`ath9k/600-…Clear-DMA-descriptors-without-memset` · `ath9k/601-…remove-TX99-power-array-zero-init` ·
`build/230-fix-init_vqs-build-error-on-kernel-6.6` · `build/240-realtek-rtw88-BH-workqueue` ·
`build/500-fix_build_on_6_18` · `mwl/110-…fix-freeze-for-60-seconds` ·
`mwl/111-…replace-one-element-arrays-with-flexibl` ·
`rt2x00/602-01-…EEPROM-from-user` · `rt2x00/602-05-…NVMEM-cells` ·
`rt2x00/603-…devicetree-embedded-data` · `subsys/350-…scanning-while-on-radar-channel` ·
`subsys/362-…improve-interface-iteration-ergonomics` ·
`subsys/363-…improve-station-iteration-ergonomics` ·
`subsys/370-…MLO-support-to-ieee80211_probe_cli` ·
`subsys/371-…eMLSR-eMLMR-action-frame-parsing` · `subsys/380-…assoc_link_id-in-station-info`

⇒ chez nous, les **mêmes patches** (mêmes slugs, préfixe numérique en moins) doivent **partir**.
⚠️ `rt2x00/03-…EEPROM-from-MTD` **n'est PAS** dans cette liste : il survit à 7.2.

### 2.2 Les 4 AJOUTÉS par le bump

`build/006-crypto_aes` · `build/150-sysfs-backport` · `rt2x00/602-01-…rt2800-eeprom-file` ·
`rt2x00/602-02-…eeprom-data-binding` (la série rt2x00 EEPROM est **refactorisée** en amont).

### 2.3 Les 90 MODIFIÉS

Re-basés par l'amont sur la 7.2 ⇒ pour ces fichiers, **prendre la version amont**, pas la nôtre.

## 3. Notre delta fork-local (mac80211) — 14 patches

Méthode : notre nom, préfixe numérique retiré, doit apparaître **en sous-chaîne** d'un nom
amont — ⚠️ **nos noms sont tronqués à 51 caractères** dans le dépôt (ex.
`mtk/0014-mtk-mac80211-check-the-control-channel-before-downgr.patch`), donc **jamais une
égalité de noms**. Un patch est fork-local s'il est absent de l'amont **avant 7.2**
(`bf44cb5fb0^`) **et** à `master`.

- `mtk/` ×11 — `0014`, `0015`, `0022`, `0026`, `0028`, `0033`, `0036`, `0069`, `0071`,
  **`9901` (airtime_flags)**, `9906`.
- `subsys/950-001` (flag buffering PS) · `950-002` (pending airtime PS STAs) ·
  `950-003` (power-save airtime → AQL).

⚠️ **Non fork-local** (faux positifs écartés) : `ath10k/982,983`, `ath11k/983,984`,
`mt7601u/100-w1fi-…`, `subsys/600-mac80211-allow-vht-on-2g` — absents **avant** 7.2 mais
**présents à master** ⇒ ajoutés par l'amont **après** le bump.

### 3.2 ✅ EXÉCUTÉ le 27/09 (mac80211) — 3 re-bases + 2 retraits

Sur feu vert de Christophe (« Re-base 9906, jette 0015 et 0022 » puis « enchaîne les 3 autres
re-bases »). **Méthode** : edits appliqués à une copie de l'arbre 7.2, puis `diff -u -p`
contre l'original ⇒ hunks **à offset 0** (une ancre re-basée à la main laisse des offsets =
ancre périmée). En-têtes `From/Subject/Signed-off-by` et diffstat **repris/régénérés**.

| patch | action | preuve |
|---|---|---|
| `mtk/0015` | **RETIRÉ** (`rm`) | obsolète — l'amont a supprimé le test `SUPPORTS_AMSDU_IN_AMPDU` |
| `mtk/0022` | **RETIRÉ** (`rm`) | absorbé — le correctif est dans la 7.2 |
| `mtk/0033` | **RE-BASÉ** (`cfg.c`, ancre 4656→**5050**) | 1 hunk, `OK-PROPRE` |
| `subsys/950-001` | **RE-BASÉ** (`mac80211.h` 2835→**3074**/2896→**3139** ; `debugfs.c` 510→**466**) | 3 hunks, `OK-PROPRE` |
| `subsys/950-002` | **RE-BASÉ** (5 fichiers : `ieee80211_i.h` 1385→**1472**, `main.c` 962→**995**, `rx.c` 1586→**1701**/1619→**1736**, `sta_info.c` 153→**153**/2358→**2489**, `sta_info.h` 149→**148**) | 7 hunks, `OK-PROPRE` |

⚠️ **Deux écarts sémantiques rattrapés par le re-base** (le dry-run ne les signale pas) :
1. `950-001` — l'amont a **ajouté `IEEE80211_HW_SUPPORTS_NDP_BLOCKACK` APRÈS `STRICT`**. Insérer
   `STORES_PS_FRAMES` à la place d'origine (juste après `STRICT`) **décalait le bit** d'un flag
   amont ⇒ il est désormais **ajouté en queue** de l'énum, et l'entrée `FLAG(STORES_PS_FRAMES)`
   de `hw_flag_names[]` **suit le même ordre** (exigence du tableau).
2. `950-002` — `ieee80211_sta_update_pending_airtime()` a **perdu le paramètre `bool mcast`**
   en 7.2 ⇒ l'ancre du prototype dans `sta_info.h` a changé de forme.

🔁 **Régénération FINALE contre l'arbre COMPLET** (amont 158 + nos 12, cf. §3.0ter) : les 3
re-bases du tableau ci-dessus avaient été faites contre la 7.2 **vierge** ⇒ leurs ancres restaient
fragiles (le `950-002` échouait alors sur `sta_info.h`, l'amont `subsys/320-…broadcast-packets`
ré-ajoutant `bool mcast` **avant** lui). Rejouées **dans l'ordre du Makefile** puis **réécrites
depuis le diff** de l'arbre complet : `950-002`, `950-001`, `0033` **+** `0014` et `9901` (eux
« gardés avec offset » mais **avec fuzz** — 2 hunks et 2 hunks). ⇒ dry-run final **170/170,
0 échec, 0 `.rej`, 0 fuzz**. ⚠️ Les numéros de ligne du tableau ci-dessus (arbre **vierge**)
diffèrent donc des versions finales (ex. `950-002` : `ieee80211_i.h` 1476, `main.c` 996, `rx.c`
1701/1738, `sta_info.c` 153/2497, `sta_info.h` 149).

⚠️ **Défaut latent corrigé au passage** : `950-001` et `950-002` portaient, à `HEAD`, un en-tête
`+++ b/<fichier>` **manquant** pour chaque fichier cible (fonctionnels — `patch` retombait sur le
nom de `--- a/` — mais **non canoniques**). La régénération les a complétés.

### ⚠️ 3.0bis 🔴 CORRECTION DU 27/09 — `9906` : mon verdict était FAUX (test hors ordre)

**Faux verdict retiré, patch CONSERVÉ.** Sur ton ordre (« retire ») je l'avais supprimé, puis en
vérifiant je l'ai **restauré** (`git checkout`) : `9906` **n'a besoin d'aucun re-base**.

Ce qui m'avait trompé : je testais chaque patch **isolément** contre l'arbre 7.2 vierge. Or
`9906` est **couplé à `0036`** — les deux patchent la MÊME ligne :

| | base 6.18.39 / 7.2 vierge | `0036` | `9906` |
|---|---|---|---|
| `jiffies + IEEE80211_ASSOC_TIMEOUT_SHORT` | `* 1` | → `* 4` | → `* 2` |

Isolé contre la 7.2 vierge (`* 1`), le contexte de `9906` (`* 4`) n'existe pas ⇒ **ÉCHEC**, d'où
mon verdict « re-base impossible ». Mais **`0036` est appliqué avant lui** (l'ordre du Makefile,
ci-dessous) et rétablit `* 4` ⇒ `9906` **applique**, offset pur **625**, exactement celui de
`0036`. Résultat final `* 2` : son intention est **intacte**.

⛔ **Leçon de méthode — un dry-run par patch ISOLÉ ne prouve RIEN sur un jeu ordonné.**
`patch --dry-run` doit être joué **séquentiellement, dans l'ordre d'application du build**.
Deux faux verdicts sur treize venaient de là (`9906` faux « à jeter » ; et réciproquement
`950-002` qui paraissait casser en ordre `mtk/`-d'abord alors qu'il est propre).

### 3.0ter ✅ L'ORDRE D'APPLICATION EST ÉCRIT DANS LE MAKEFILE (27/09)

`package/kernel/mac80211/Makefile:344-353` : l'ordre est **explicite**, un `PatchDir` par
sous-répertoire, dans cet ordre : `build/` → **`subsys/`** → **`mtk/`** → `ath/` → `ath5k/` →
`ath9k/` → `ath10k/` → `ath11k/` → `ath12k/` → `rt2x00/` → …
Et `PatchDir/Default` (`include/quilt.mk:61-67`) trie **chaque** répertoire par `ls | sort`
(lexical sur le **nom de fichier**, pas le chemin complet).

⇒ **`subsys/950-002` passe AVANT `mtk/9901`** — c'est essentiel : `9901` encadre d'un `if` la
ligne `local->airtime_flags = AIRTIME_USE_TX | AIRTIME_USE_RX;`, qui est une **ligne de
contexte** du hunk `main.c` de `950-002`. Les appliquer dans l'autre sens casse `950-002`.

**Validation finale (ordre exact du Makefile, `subsys/950-*` puis `mtk/*`)** :
**12/12 patches appliquent**, `950-002` à **offset 0**, `9901` offset 4, `9906` offset 625,
`0036` offset 625 ⇒ ligne finale `jiffies + IEEE80211_ASSOC_TIMEOUT_SHORT * 2;` ✅

### 3.1 ✅ RÉSOLU — dry-run contre les sources 7.2 (27/09, sur autorisation de Christophe)

`backports-7.2.tar.zst` (8 346 980 o, `sha256 6ec76a4c…b9454` = **le `PKG_HASH` amont** ✅)
extraite dans `/tmp/chantier-wifi/backports-7.2/`. Test : `patch -p1 --dry-run -d backports-7.2`.

| patch | dry-run | code déjà dans la 7.2 ? | **verdict** |
|---|---|---|---|
| `mtk/0014` | OK, offset | — | **GARDER** (offset) |
| `mtk/0015` | **ÉCHEC** `agg-tx.c` h2 (h1 à fuzz 2) | ajouts **absents** ; le test `SUPPORTS_AMSDU_IN_AMPDU` a été **supprimé** par l'amont (`capab = …AMSDU_MASK` inconditionnel) ⇒ notre correctif est **sans objet** | **JETER** |
| `mtk/0022` | **ÉCHEC** | 🔴 **PRÉSENT** : le correctif est **dans la 7.2** — seul l'**emplacement du commentaire** `/* Release offchain ownership */` diffère | **JETER** |
| `mtk/0026` | OK, propre | — | **GARDER** |
| `mtk/0028` | OK, offset | — | **GARDER** (offset) |
| `mtk/0033` | **ÉCHEC** `cfg.c` h1 | ajouts **absents** (refactor autour) ; le `USE_MINRATE` manque toujours en 7.2 | **RE-BASER** |
| `mtk/0036` | OK, offset | — | **GARDER** (offset) |
| `mtk/0069` | OK, offset | — | **GARDER** (offset) |
| `mtk/0071` | OK, propre | — | **GARDER** |
| `mtk/9901` | OK, offset | ⚠️ **pas absorbé** : la 7.2 pose `local->airtime_flags = …` **inconditionnellement** (`main.c:1000`) ; notre patch ajoute la **garde** `wiphy_ext_feature_isset(NL80211_EXT_FEATURE_AIRTIME_FAIRNESS)` | **GARDER** (offset) |
| `mtk/9906` | **ÉCHEC** `mlme.c` *(isolé)* / **OK offset 625** *(séquentiel, après `0036`)* | — | **GARDER** ⚠️ faux « ÉCHEC » dû au test isolé ⇒ **§3.0bis** |
| `subsys/950-001` | **ÉCHEC** : `mac80211.h` h2 + `debugfs.c` h1 | ajouts **absents** (2 fichiers touchés) | **RE-BASER** |
| `subsys/950-002` | **ÉCHEC** : `sta_info.h` h1 (5 autres hunks OK, offset) | ajouts **absents** | **RE-BASER** |
| `subsys/950-003` | OK, offset | — | **GARDER** (offset) |

**Bilan : 9 à GARDER** (avec offset : `0014`, `0028`, `0036`, `0069`, **`9906`**, `9901`,
`950-003` ; *propres* : `0026`, `0071`), **2 à JETER** (`0015` obsolète, `0022` absorbé),
**3 à RE-BASER** (`0033`, `950-001`, `950-002`). ⚠️ Ces verdicts « isolés » sont **indicatifs** :
seul le **séquentiel** (§3.0ter) fait foi.

⚠️ **Deux faux positifs de la méthode par aiguille, corrigés par le dry-run** : `9901` avait été
classé « absorbé » (l'assignation non gardée matche la 3ᵉ ligne ajoutée) — c'est en réalité un
patch de **garde** ; et `0022` « non absorbé » alors que son correctif **est** dans la 7.2
(différence de commentaire seule). ⇒ **Le dry-run est l'autorité, pas l'aiguille** (mémoire
[[feedback-apparier-patches-amont]], règle 5).

## 4. mt76 — 33 patches contre `be5ce791`

Méthode : cible + **ligne ajoutée distinctive** du patch, puis **contexte de la 1re hunk**
(6 lignes) cherchés dans le fichier correspondant de `openwrt/mt76@be5ce791` (dépôt **git**,
donc fichiers individuels accessibles — règle 7 respectée). 14 fichiers cibles distincts.

### 4.1 ✅ RÉSOLU — dry-run contre `openwrt/mt76@be5ce791`

Clone superficiel dans `/tmp/chantier-wifi/mt76-tree` (HEAD `be5ce79`). Test :
`patch -p1 --dry-run -d mt76-tree`.

- **20 À GARDER** — le patch s'applique (`OK-PROPRE` : `9010`, `9999-24` ; le reste
  `OK-AVEC-OFFSET`) : `0000_100`, `0005`, `0007`, `0013`, `0027`, `100`, `101`, `2016`,
  `6014`, `9001`, `9010`, `9051`, `9602`, `9604`, `9999-05`, `9999-06`, `9999-18`,
  `9999-19`, `9999-23`, `9999-24`.
  ⚠️ Ce sont, pour l'essentiel, les **ports `pesa`** + `101-tx-checksum-offload` +
  `100-mt7996-eep` (seul patch mt76 d'immortalwrt `master`).
- **12 À JETER** :
  - **11 absorbés** — le patch répond `Reversed (or previously applied)`, c.-à-d. **déjà
    dans `be5ce791`** : `0028`, `0030`, `0031`, `0032`, `0033`, `0034`, `0035`, `0036`,
    `0037`, `6013`, `9999-17`. ✅ Confirme le diagnostic : **`0029`–`0037`** = backport
    un-pour-un des commits de la fenêtre, tous entrés dans `be5ce791` (09-01).
  - **`0029` absorbé sous forme remaniée** : ses 2 hunks échouent **sans** `Reversed`, mais
    **8 de ses lignes ajoutées sont présentes** dans `scan.c` ⇒ l'amont a **reflué** le
    voisinage ⇒ même conclusion (**jeter**).
- 🔴 **1 « À RE-BASER » — `0020` : EN FAIT ABSORBÉ (verdict corrigé le 27/09).** Le dry-run
  donne `Hunk #1 FAILED at 437` (`mt7915/mac.c`) et la ligne ajoutée est **absente** au sens
  littéral — mais **la cible fait déjà la même chose autrement** :

  | | ligne |
  |---|---|
  | notre `0020` | `status->chains = mphy->chainmask >> (status->phy_idx * dev->chainshift);` |
  | la cible `be5ce791` | `status->chains = mt7915_band_chainmask(phy);` |

  **Preuve directe (API GitHub, `openwrt/mt76`)** — commit **`c0af238844`** (2026-07-27,
  *« mt7915: report RX chain signal for all RX paths »*) : `mt7915/mac.c`, **`+1/-1`**, même
  `@@ -437,7 +437,7 @@ mt7915_mac_fill_rx` :
  ```
  -		status->chains = mphy->antenna_mask;
  +		status->chains = mt7915_band_chainmask(phy);
  ```
  C'est **le même `-`/`+` que notre patch**, commité par l'amont. Et `mt7915_band_chainmask()`
  (`mt7915.h:430`) calcule `chainmask >> (band_idx * chainshift)` : au point du code `phy` **est**
  le phy de bande et `status->phy_idx == phy->mt76->band_idx` (`mac.c:293-298`), donc **même
  résultat**. Mieux : le commit **`d1d977d7e8`** (*« fix chainmask handling for non-dbdc phys on
  band 1 »*) ajoute la garde `dbdc_support` que notre version fruste **n'avait pas** — l'amont
  est donc **strictement supérieur** ⇒ **JETER**.

⇒ **Le versant mt76 est très peu conflictuel** : **13 drops (12 + `0020`), 20 conservations,
0 re-base**.

🔴 **Correction de l'analyse pré-dry-run** : l'aiguille avait donné « 14 absorbés / 19 à
garder ». Le dry-run **corrige 3 cas** : `9999-05` et `9999-24` **s'appliquent** (donc
**à garder**, pas absorbés) ; `0020` **échoue** (donc **pas** conservable tel quel — ✅ vrai, mais
**absorbé** quand même : cf. §4.1). ⇒ le dry-run reste l'autorité, **à une réserve près : il ne
voit pas une absorption SÉMANTIQUE** (même effet, écrit autrement).

---
## 4.2 ✅ EXÉCUTÉ le 27/09 (mt76) — 13 retraits, **0 re-base**

**Retirés** (`git rm`) : `0020`, `0028`, `0029`, `0030`, `0031`, `0032`,
`0033`, `0034`, `0035`, `0036`, `0037`, `6013`, `9999-17` ⇒ **il reste 20 patches**.

**Ordre d'application (lu dans le code, pas supposé)** : mt76 est un **kmod** ⇒
`Build/Patch/Default` (`include/quilt.mk:87`) → `PatchDir` ; sur un répertoire **plat** sans
`series`, l'ordre est **`ls | sort`** (`quilt.mk:61-67`).

**Validation** : les **20 restants** appliqués dans cet ordre sur un arbre vierge `be5ce791`
⇒ **20 ok / 0 échec**, **aucun `.rej`** (seuls des `.orig`, normaux).

## 5. Forme de la migration — ✅ EXÉCUTÉE le 27/09/2026

1. `package/kernel/mac80211/` : **jeu amont 7.2 adopté** — **remplacé, pas fusionné** :
   `rm -rf` des 12 répertoires amont, `git checkout upstream/master -- package/kernel/mac80211/patches/`,
   `mkdir -p mtk/` (absent du jeu amont) puis recopie de nos 12 fork-local. Résultat :
   **170 patches** = **158 amont** + **12 nôtres** (`mtk/` 9 + `subsys/950-00x` 3).
   Delta vs `HEAD` : **22 supprimés / 8 ajoutés / 97 modifiés** (dont **5** fork-local
   régénérés — 3 re-basés + `0014`/`9901` dé-fuzzés). **Makefile** : `PKG_VERSION:=7.2`,
   `PKG_HASH:=6ec76a4c…b9454`, `PKG_RELEASE` **laissé à `3`** (valeur du dépôt = immortalwrt
   `master` ; le commit openwrt homonyme utilisait `1`). ⚠️ **Les lignes `PatchDir`/`RefreshDir`
   `mtk/` du Makefile DOIVENT survivre** (l'amont ne les a pas).
   Enjeu particulier : **`9901` `airtime_flags`** est un patch de **garde** (la 7.2 pose
   l'assignation sans garde) et porte l'invariant live `AIRTIME_USE_TX|RX` — **conservé**.
2. `package/kernel/mt76/` : les **20** gardés, les **13** jetés (`0020` compris), **0 re-base**
   (§4.2). **Makefile** : `PKG_SOURCE_DATE:=2026-09-01`,
   `PKG_SOURCE_VERSION:=be5ce7910521492d4a2e4ce7ee3843680a46c047`,
   `PKG_MIRROR_HASH:=d1d0f758…f81a`.
3. `make package/kernel/mac80211/compile` **impossible en local** (règle 9) ⇒ **une** passe
   CI, ~3 h 30. Les échecs d'application se lisent dans le log du build.
4. **3 commits, un par paquet** (`mac80211`, `mt76`, `mwlwifi`) — voir §6bis. Push + CI sur
   demande explicite de Christophe.
5. ⛔ **Collatéral `mwlwifi` : RETIRÉ le 27/09 au soir — sa finalité était INERTE.** Le patch
   `101-mac80211-support-kernel-version-7.1.patch` avait été **ajouté** (« présent à
   `upstream/master`, absent chez nous » ⇒ déduit « requis dès que mac80211 passe en 7.2 »).
   **Faux sur cette cible** : `package/kernel/mwlwifi/Makefile:32` porte `@TARGET_mvebu`, or la
   CI ne construit que `TARGET_mediatek/filogic` ⇒ `kmod-mwlwifi` **jamais sélectionné**,
   corroboré par le feed `gh-pages` (**0** occurrence de `mwlwifi` / 2 717 chemins).
   ⇒ commit **`7ac2105d61`** (« mwlwifi: drop … »). Leçon : « l'amont le fait » ne prouve pas
   que **notre** build l'utilise — contrôler la **garde `@TARGET_*`** avant d'ajouter un
   collatéral (⇒ `feedback-finalite-jamais-inerte`).
   ✅ En revanche **aucun patch mt76 « build-fix » nécessaire** : `be5ce791` **porte déjà** le
   correctif 7.1 (`mt76_connac_mac.c:425` `IEEE80211_MIN_ACTION_SIZE(addba_req.capab)`,
   `mt7915/mcu.c:2015` `ieee80211_get_fils_discovery_tmpl(hw, vif, 0)`) — et mt76, lui, **est**
   construit (kmod de la cible : `kmod-mt7915e` **présent** dans le feed).

**Rollback** : `git revert <commit>` (les jeux de patches sont dans git). Rien de live
n'est touché par cette étape (aucun flash, aucun SSH).

## 6. Ce qui reste à faire

- [x] Trancher la **question ouverte n° 1** (§3.1) : dry-run fait le 27/09 sur autorisation de
      Christophe — 9 garder / 2 jeter / 3 re-baser (mac80211) ; 20 garder / 13 jeter / 0
      re-baser (mt76, après correction du cas `0020`).
- [x] **mac80211** : retirer `0015` / `0022` ✅, re-baser `0033` / `950-001` / `950-002` ✅
      (§3.2) — validé **séquentiellement** dans l'ordre du Makefile (§3.0ter) : 12/12, `950-002`
      offset 0.
- [x] **`9906`** — ✅ **TRANCHÉ : CONSERVÉ** (§3.0bis). Supprimé sur ton ordre puis **restauré** :
      mon « ÉCHEC » venait d'un test **isolé** alors qu'il est couplé à `0036` (appliqué avant
      lui) ⇒ **aucun re-base nécessaire**, offset pur 625.
- [x] **mt76** — ✅ **FAIT le 27/09** : **13 retirés** (`0020` **absorbé** en amont par
      `c0af238844`, preuve §4.1) ⇒ **20 restants**, **0 re-base**, validés **20/20**.
- [x] **Jeu amont 7.2 adopté** (158) + **Makefiles bumpés** — ✅ **fait le 27/09** (§5). L'arbre
      redevient compilable **en théorie** (⚠️ **non construit** — règle 9).
- [x] **3 commits** (un par paquet), **poussés** `d9daf9834b..2dbe7ee0f5`, **une** passe CI
      **lancée** (`36302852621`, ~3 h 30, en cours). ⏳ Reste : lire le verdict CI, puis
      (éventuellement) télécharger l'artefact et flasher — **décisions explicites séparées**.

## 6bis. ✅ État final du dépôt (27/09/2026) — adopté, commité, poussé, CI en vol

**Validation** — dry-run **séquentiel dans l'ordre du `Makefile`**, depuis les **fichiers du
dépôt** (pas les copies `/tmp`) : mac80211 **170/170**, **0 échec, 0 `.rej`, 0 fuzz** ; mt76
**20/20**. Sentinelles vérifiées : `mlme.c:9114` `…ASSOC_TIMEOUT_SHORT * 2;`,
`main.c:999` `aql_ac_pending_airtime_ps`, garde `NL80211_EXT_FEATURE_AIRTIME_FAIRNESS` dans `9901`.

**Contrôle d'origine** : sur les 97 fichiers `M` de `mac80211/patches/`, **aucun** n'a été
modifié par nous — les 5 qui diffèrent d'`upstream/master` sont tous **fork-local** (absents de
l'amont). Le remplacement est donc **fidèle** au jeu amont.

| commit | paquet | périmètre |
|---|---|---|
| `a6dfbe882f` | mac80211 | `Makefile` + 170 patches (20 amont retirés, 8 ajoutés, 5 fork-local régénérés, `0015`/`0022` retirés) |
| `f0e5ac8809` | mt76 | `Makefile` + 13 retraits |
| ~~`2dbe7ee0f5`~~ | mwlwifi | `101-…-7.1.patch` ajouté — ⛔ **retiré le 27/09 au soir par `7ac2105d61`** (inerte : `@TARGET_mvebu`) |

`HEAD` = **`7ac2105d61`**, **poussé** (`origin/openwrt-6.18` = `7ac2105d61`).
CI **`36303547191`** `in_progress` (tip `7ac2105d61`, **avec** `bridger`) ; run **`36302852621`**
(`2dbe7ee0f5`) : **annulé** (`cancelled`) sur ordre de Christophe, sa surveillance arrêtée ;
run antérieur **`36297814287`** (`d9daf9834b`) : **annulé** aussi.
⏳ **Observables à constater** dans le feed du run : `bridger-*.apk` (`packages/aarch64_cortex-a53/base/`)
et `kmod-mt7915e-…2026.09.01~be5ce791`.

⚠️ **Erreur de ma part, rattrapée** : ma 1ʳᵉ passe avait fait atterrir le patch `mwlwifi` dans le
commit **mac80211** (mon `git commit` mac80211 n'avait **pas** de pathspec, et le fichier était
déjà indexé par un `git checkout upstream/master -- …` plus haut). Les commits **n'étant pas
poussés**, j'ai refait la séquence : `git reset --soft cc09f5b123` puis `git commit -- <paquet>`
**par paquet**. ⇒ **Leçon : toujours commiter avec un pathspec explicite** quand l'index peut
porter des entrées d'un autre paquet.

## 7. Où vivent les sources de travail (hors dépôt)

- `/tmp/chantier-wifi/backports-7.2.tar.zst` — la tarball autorisée par Christophe
  (`sha256 6ec76a4cb0988b5382b2fc5053610a56ada90b8ef6a5a4f2807cd433badb9454` = `PKG_HASH`).
- `/tmp/chantier-wifi/backports-7.2/` — l'arbre extrait (cible des `patch --dry-run`).
- `/tmp/chantier-wifi/mt76-tree/` — clone superficiel d'`openwrt/mt76` à `be5ce791`.
- `/tmp/chantier-wifi/up158/` — candidat 170 patches (amont 158 + nos 12).
- `/tmp/chantier-wifi/our12/{mtk,subsys}/` — les 12 fork-local à réinjecter (versions finales).
- `/tmp/chantier-wifi/rebuild.sh` · `regen.sh` — reconstruire un patch depuis le diff (preamble
  conservé) ; `seq-final/`, `final-run.log` — trace du dry-run séquentiel **170/170**.
- ⚠️ **`/tmp` est volatil** ⇒ ces artefacts ne survivent pas à un reboot de la machine de
  travail ; les recréer (la tarball est re-téléchargeable, le clone aussi) avant un re-base.
- ✅ **Écritures faites** dans `package/kernel/{mac80211,mt76}/patches/` — **commit**ées
  (§6bis), **poussées**. Aucun SSH, aucun flash.
