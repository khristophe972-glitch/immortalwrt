# Système routeur — rc.local, root eth1, sysctl, DNS, persistance

> Extrait thématique de CLAUDE.md — restructuration du 2026-09-10 (fichier allégé de 71 312 c à 9 258 c).

> Référence historique COMPLÈTE : `resume_session_gl-mt6000.txt` (racine du repo).

> ⛔ **BLOC HISTORIQUE — INTÉGRALEMENT PÉRIMÉ. Ne rien en tirer pour l'état courant.**
> Trois périmétisations successives : (1) **22/09/2026** — le root d'eth1 **n'est PAS posé
> par SQM** mais par **`rc.local`** (règle 10) ⇒ « SQM `layer_cake.qos` EST LA RÉFÉRENCE »
> est faux ; (2) **24/09/2026** — le **jeu de paramètres** a changé ; (3) **04/10/2026** —
> réécriture par Christophe. **Seule autorité de l'état courant : `CLAUDE.md` §ÉTAT QoS.**
> 🆕 **Détail 04/10/2026** — la ligne racine (`rc.local` l.48) est devenue
> `cake_mq bandwidth 850Mbit diffserv4 nat triple-isolate wash ack-filter split-gso rtt 30ms
> noatm overhead 38 mpu 84`. 🔴 Changements vs 03/10 (`8500Mbit besteffort dual-srchost nat
> nowash no-ack-filter rtt 10ms mpu 64`) : `8500Mbit`→`850Mbit` (**le shaper mord désormais**,
> 850 < 2,5 G), `besteffort`→`diffserv4`, `dual-srchost`→`triple-isolate`, `nowash`→`wash`,
> `no-ack-filter`→**`ack-filter`** (re-posé ; retiré le 27/09), `rtt 10ms`→`30ms`, `mpu 64`→`84`.
> 📜 **Historique** (état relevé 24/09, `r41038` — PÉRIMÉ) : `cake_mq root bandwidth 900Mbit
> diffserv8 triple-isolate nonat nowash no-ack-filter split-gso rtt 60ms noatm overhead 38
> mpu 64` — choix explicites de Christophe, jamais des écarts (PÉRIMÉES : `besteffort`/`nat`/
> `rtt 100ms`/`mpu 84` ≤ 23/09, `diffserv3` 18→22/09).
>
> 📜 **Conservé pour mémoire seulement — texte du 18/09/2026** : « REFONTE QoS : SQM
> `layer_cake.qos` EST LA RÉFÉRENCE, `cake-shaper` est OBSOLÈTE. Décision de Christophe.
> **Config SQM active** : script **`layer_cake.qos`** ; qdisc **`cake_mq` root**,
> **`bandwidth 900Mbit`**, `diffserv3` (ex-`besteffort`), `triple-isolate`, `nat`, `nowash`,
> **`no-ack-filter`**, `split-gso`, `rtt 100ms`, `noatm`, `overhead 38`, `mpu 84`.
> **Contexte** : rendu possible par la recette de datapath **`GSO off` ET `GRO off` sur
> TOUTES les interfaces + `packet_steering=2` + SFO** ⇒ **WAN > 1600 Mbps** et
> **IPv6 LAN OK**. ⚠️ **RÉVISION DU 20/09/2026** : le placement du 18/09 remettait `eth1`
> en **`GRO ON`** (seule interface dans ce cas) — **cela effondre le débit WiFi DESCENDANT
> sur le noyau 6.18.52** (33-45 Mbps au lieu de ~800) ⇒ `eth1` **repasse en `GRO off`**,
> soit le placement du 17/09, **lui-même compatible IPv6**. Cf. §recette courante ci-dessous.
> ✅ **EFFACÉ le 18/09/2026 — liste de Christophe, exécutée en SSH sur sa demande
> explicite** : `/etc/init.d/cake-shaper` et `/etc/init.d/cake-shaper.bak-20260917-wifi`
> **supprimés** (tous deux sha256 `12625ad6…`) · ligne retirée de `/etc/sysupgrade.conf`
> (**42 → 41** l., sha256 `7db0d663…`) · `cake-shaper` retiré du loop `svc` de
> `/etc/hotplug.d/iface/99-reinstall-packages` (⇒ `for svc in hairpin hairpin-route; do`,
> `sh -n` rc=0) · `rc.local` **déjà propre**. ⚠️ **Deux écarts liste ↔ réel** : **aucun
> symlink `/etc/rc.d` n'existait** et `/etc/init.d/cake-shaper.bak-20260915` était
> **absent**. **SQM intact** (root `cake_mq 800a:`), **`stop()` jamais appelé**. Rollback
> `/root/retrait-cake-shaper-20260918/` (+ copie locale).
> ⚠️ **`qosify` / `mqprio` / `QosMate` : « inutiles dans le contexte actuel, pas

## 📦 Sections archivées — 19/09/2026

Ces sections décrivaient des **architectures ABANDONNÉES** (aucune n'est en vigueur
sur le routeur) et faisaient près de la moitié du fichier. Elles ont été **retirées le 19/09/2026**
et vivent désormais **uniquement** dans **`~/retrait-docs-20260919/`**
(copie intégrale des 5 docs d'avant ce dégrossissage — dossier **ignoré par git** ⇒
l'archive est le **seul** exemplaire). **Rollback** : recopier le fichier depuis
l'archive. ⚠️ **Règle 21** : `CLAUDE.md` fait de ce dossier la destination du détail —
on n'y retire donc **que** les strates mortes, **jamais** une référence en vigueur.

Sections retirées :

- `📜 HISTORIQUE — /etc/init.d/cake-shaper (15/09 → 18/09/2026, OBSOLÈTE)`
- `⚙️ OFFICIAL QOSIFY SETTINGS BY CHRISTOPHE — 11/09/2026`
- `Aiguillage DSCP → file TX eth1 — posé puis RETIRÉ (12/09)`
- `mqprio offload matériel sur eth1 — ⛔ RETIRÉ le 12/09 au soir`
- `Shaping de l'uplink — cake greffé sous mqprio — ⛔ HISTORIQUE`
- et les notes datées du préambule (cake-shaper 15/09, `ack-filter` 17/09, `dual-srchost`).
## Fixes système critiques (persistants via /etc/rc.local)

> ✅ **CLOS le 15/10/2026 au soir.** **Tip flashé = `r41071-715556bfa5`** (16/10, CI `38813455278` ✅,
> 4 h 33) : `r41070` ➕ le **README** du paquet (`715556bfa5`) — **doc seule**, flash
> **fonctionnellement no-op**. ⚠️ Relevé post-flash du 16/10 (`uptime` 7 min) : `rebalance` `1`/`1`,
> root `8001:` + 16 enfants **intact**, champ LuCI présent (même `.js`, 6 599 o) — **mais le root
> porte désormais `rtt 100ms`** au lieu de `30ms` : **changement de Christophe, confirmé** (⚠️ PÉRIME
> le `rtt 30ms` ci-dessous). Historique du flash `r41070` (CI `38773082420` ✅) :
> **Valeur LIVE = `1` (v1)** : `uci set qos-mt6000.global.rebalance='1'` + `commit` (le `commit`
> déclenche le `reload` via `procd_add_reload_trigger`, `init.d:35`).
> Le portage est complet **côté repo** : `0abdec892e` (service `KNOBS` + `validate()` + config
> livrée + tests `77/77 → 80/80`) **et** `229d8f6436` (`luci-app-qos-mt6000.js` — le champ y
> **manquait**, d'où un premier portage correct mais **invisible** côté page).
> **Relevé post-flash** (`uptime` 19 min) : `uci = 1` **et** debugfs `= 1` — le knob repart à
> `0` au chargement du module ⇒ ce `1` vient bien du **service** ; root `eth1` `8001:` + 16
> enfants **inchangé** ; `.js` installé contient `'rebalance',_('Demand rebalance')` ; Christophe
> **voit le champ** en LuCI (*cake_mq tuning*, sélectionné sur *v1*). `stats` : `saturated 62`,
> `demand 256` (compteurs **non nuls**). **Rollback** : `uci set qos-mt6000.global.rebalance='2'`
> + `uci commit qos-mt6000`. ⚠️ Les blocs ci-dessous décrivent les états **antérieurs** du
> 15/10 : **historique**.
>
> 🆕 **15/10/2026 — `rebalance cake_mq = 2` (v2), porté par le SERVICE `qos-mt6000`**.
> **Rôle** : partage de débit à la demande **v2** (jamais sous la part égale ; les saturées
> ramassent la part égale que les non-saturées n'utilisent pas, `v2_spare_pct 100`).
> Sémantique des trois modes : `.claude/docs/patches-fork.md` §15/10.
> **Mécanisme** : `rebalance` ajouté à la liste **`KNOBS`** (l.27) de
> `/usr/lib/qos-mt6000/qos-mt6000.sh` + un `case` de validation `rebalance)` (**0..2**)
> inséré dans `validate()` (l.156), et `uci set qos-mt6000.global.rebalance='2'` (+ `commit`).
> ⇒ le service redevient **l'unique poseur des knobs** (règle 10) et réécrit `2` à **chaque**
> `start`/`reload` (donc à chaque `ifup wan`) et **à chaque boot** (`S26`).
> **Preuve de non-inertie, sans rien appliquer** : `/etc/init.d/qos-mt6000 check` (dry-run,
> lecture seule) affiche bien `printf '2' > /sys/kernel/debug/cake_mq/rebalance` — c'est le
> fait observable qui interdit de committer une finalité inerte.
> **Rollbacks** : `/usr/lib/qos-mt6000/qos-mt6000.sh.bak-20261015` (md5 `9e4b4ac2…`,
> 7791 o, 329 l.) et `uci set qos-mt6000.global.rebalance='0'` `; uci commit`.
> ⚠️ **Le script est un fichier de PAQUET** (`/usr/lib/qos-mt6000/`) ⇒ un edit **live** y est
> écrasé au prochain flash ; le `uci set`, lui, **survit** (`/etc/config` est préservé) — d'où
> l'option UCI **inerte** et le knob retombant à `0` (défaut module).
> ✅ **Porté au repo le 15/10 : commit `0abdec892e`** (`package: qos-mt6000: carry the
> rebalance knob`), poussé sur `openwrt-6.18`, CI `38735207061`. Touche `KNOBS` + `validate()`
> (script), `option rebalance '0'` (config livrée), stub + assertion + `"rebalance 3"` (tests,
> **77/77 → 80/80**). ⇒ le script du repo est **byte-identique** (md5 `8af678c8…`) au script
> **live** ⇒ le flash ne peut plus faire retomber le knob. ⚠️ **Défaut livré `0`** : `2` est
> le réglage de Christophe (conffile), **pas** le défaut du paquet.
> ⚠️ **Effet NON mesuré** : sur 20 s de relevé, 96 % des syncs n'ont **qu'une** instance
> active (`nact 22340/23171`) ⇒ `new_rate = rate`, le split ne s'applique pas ; sur les
> ~3,6 % multi-instances, `overcommit` progresse comme avant le basculement. **Le réglage
> est appliqué et relu (`2`) — c'est prouvé ; son effet comportemental ne l'est pas.**
> 📜 **Essai `rc.local` (b) ABANDONNÉ le même jour, 15/10** : la ligne y avait été posée
> (l.136-139) puis **retirée** sur décision de Christophe — `rc.local` est **restauré à
> l'identique** (md5 `890dedd5…`, 141 l.) et `.bak-20261015` **supprimé**. Historique ici,
> pas de trace sur le routeur.
> ⚠️ **`/etc/rc.local.bak`** (Aug 21, 1658 o) est **pré-existant** et **l.22 de
> `sysupgrade.conf`** ⇒ il **survit au flash** ; vestige de l'ère mqprio, **laissé** (le
> retirer demande un GO).

> ⚠️ **BANNIÈRE DE FRAÎCHEUR — état au 27/09/2026.** Le long récit IRQ ci-dessous est **daté
> du 11-13/09** et décrit la **guerre du pin CPU0** ; ⛔ **il est PÉRIMÉ.** L'état courant
> (`rc.local`, confirmé par Christophe le 23/09 « *oui c'est moi* ») :
> 🔴 **aucun masque IRQ de `rc.local`** : ses blocs de masques (l.78-115) sont **TOUS
> COMMENTÉS** (relevé 29/09) ⇒ l'affinité est **gérée par `irqbalance`** (`CLAUDE.md`
> §Architecture). ⛔ « **WiFi → CPU3** » (`smp_affinity=8`), « **IRQ 119/137 → CPU1+2** »,
> « **IRQ 117 → CPU0** » et le coût « **500+ Mbps** » sont **PÉRIMÉS** (ils ont motivé
> l'ancien pin, remplacé). Idem : **toutes les
> lignes `ethtool`** (GSO/GRO/TSO, `-L tx 16`) sont **commentées** (jugées sans objet par le
> threaded NAPI `999-9931`, 22/09), ainsi que **BQL**.
> ⚠️ **`airtime_flags` n'est PAS commenté** : armé par `rc.local` **l.100-101** (`printf "3"`),
> et **pas** par le patch `9901` — voir §31/10.
> Étiquette 100 % `rc.local` **actif** : `packet_steering='2'`, AQL 1500/1500 + seuil 12000,
> `modprobe tcp_bbr`, `cake_mq` root, `ip route … ecn_low`, `sync_time_ns 200000`,
> `airtime_flags 3` (phy0/phy1). ⛔ **masques IRQ : NON** (blocs commentés, cf. ci-dessus).

- IRQ spread — ⛔ **INERTE** : ces lignes sont **commentées dans `rc.local`** (vérifié live
  13/09). Valeurs annoncées à l'époque : 119→CPU1, 120/121→CPU2, 122/123→CPU3 — **rien de
  tout cela n'est appliqué par `rc.local`**. 🆕 **Depuis le 16/09/2026 au soir, plus aucune
  affinité IRQ n'est posée à la main** : le hotplug `14-systune` a été **supprimé du
  routeur** et remplacé par **`irqbalance`** (cf. ci-dessous).
- XPS eth0 = f
- 🔄 **RECETTE COURANTE (révisée le 20/09/2026) : `GSO OFF` *ET* `GRO OFF` SUR TOUTES LES
  INTERFACES** (`eth1`, `phy0-ap0`, `phy1-ap0`, `eth0`, `br-lan`) — brique « interface »
  de la recette **validée post-reboot** par Christophe, avec **`packet_steering=2`** et
  **SFO** ⇒ **WAN > 1600 Mbps** et **IPv6 LAN OK**.
  - 🔴 **RÉVISION DU 20/09/2026 — ce qui a changé et pourquoi.** Le placement du **18/09**
    remettait **`eth1` en `GRO ON`** (seule interface dans ce cas) ; **supplantait** alors
    le placement du 17/09. Sur le noyau **6.18.52** (flash **r41017**), cela **effondre le
    débit WiFi DESCENDANT** : **33-45 Mbps** mesurés contre **~800 Mbps** sur **r41005** —
    client PC Ubuntu en WiFi, IPv6, Clouvider Frankfurt serveur 50, `librespeed-cli`.
    ⚠️ **L'upload était normal** (571 Mbps) ⇒ symptôme **descendant seulement**.
    **Cause retenue** : le bump noyau **6.18.44 → 6.18.52** change le comportement du
    **GRO sur `eth1`**. **Correctif** : **`ethtool -K eth1 gro off`** dans `rc.local` —
    ⚠️ **cette ligne n'était PAS dans le fix du 18/09**, c'est un **ajout spécifique à
    6.18.52**. ⇒ `eth1` repasse en **`GRO off`**, soit **exactement le placement du 17/09**
    documenté ci-dessous — **lui-même compatible IPv6** (même mécanisme GRO). ⛔ **Le
    `GRO on eth1` du 18/09 est ABANDONNÉ : ne pas le reposer.**
  - ⚠️ **POINT OUVERT (20/09/2026) — DURABILITÉ NON ÉTABLIE** : Christophe signale une
    « **condition supplémentaire : backup settings nécessaire** », **contenu exact non
    démêlé**. ⇒ Si l'état qui fait tenir le fix n'est **pas capté par `rc.local`**, un
    prochain flash **keep-settings** peut **rejouer la régression**. À trancher avec lui
    **avant de s'appuyer dessus**.
  - **Mécanisme inchangé** : le `GRO` compose des agrégats **avant** qu'ils n'arrivent sur
    `eth1`, et le **`split-gso` de cake ne suffit pas** seul à les défaire ⇒ **débit IPv6
    dégradé en SFO** ; 🔴 **« HFO est le seul moyen d'avoir un IPv6 décent » (16/09) reste
    RÉVISÉE — ne plus la reconduire**. Source : **moeller0**, forum OpenWrt.
  - ✅ **Durable** : `rc.local` est **l.2 de `/etc/sysupgrade.conf`** ⇒ le bloc survit au
    flash — ⚠️ **sous réserve du point ouvert ci-dessus**.
- 📜 **HISTORIQUE — 17/09/2026 : `GRO` OFF SUR 5 INTERFACES = LE FIX DU DÉBIT IPv6 EN SFO.**
  `rc.local` portait (relevé transmis par **Christophe**, 17/09) :
  ```sh
  ethtool -K eth1 gro off
  ethtool -K phy0-ap0 gro off
  ethtool -K phy1-ap0 gro off
  ethtool -K eth0 gro off
  ethtool -K br-lan gro off
  ```
  **Mécanisme invoqué** : le **GRO** compose des agrégats **avant** qu'ils n'arrivent sur
  `eth1`, et le **`split-gso` de cake ne suffit pas** seul à les défaire ⇒ **débit IPv6
  dégradé en SFO**. GRO off ⇒ **l'IPv6 revient à la normale EN SFO** (validé live) ⇒ 🔴 **la
  conclusion « HFO est le seul moyen d'avoir un IPv6 décent » (16/09) est RÉVISÉE — ne plus
  la reconduire** (cf. `chantiers-clos.md` §régime d'offload). Source : **moeller0**, forum
  OpenWrt (fil « bufferbloat mitigation »).
  ✅ **Durable** : `rc.local` est **l.2 de `/etc/sysupgrade.conf`** ⇒ le bloc survit au flash
  (là où le symlink `rc.d` de `cake-shaper` ne survit pas).
  📜 **Ce qui n'était PAS établi à cette date — conservé pour mémoire, SANS OBJET depuis le
  placement du 18/09** : (a) **grappe de 5 lignes sans bras témoin** ; (b) **coût du GRO off
  non chiffré** ; (c) **`br-lan` est un bridge** : son propre flag `gro` ne gouverne
  probablement **pas** le RX — celui-ci se fait sur les **esclaves** (`lan1-5`) ;
  (d) **confirmation post-reboot** non faite à cette date ; (e) **pas de
  `/etc/rc.local.bak-20260917`** (règle 20). ⛔ **Ces réserves ne sont pas des points
  ouverts** : la recette du 18/09 est **validée par lui, post-reboot**
  ([[feedback-mission-ne-pas-depasser]] — après un fix qu'il valide, on ne réclame rien).
  ⚠️ **Interaction** : le GRO sur `phy0-ap0`/`phy1-ap0` **change l'agrégation RX WiFi** ⇒
  c'est un **levier** pour la question **OUVERTE** du **réordonnancement WiFi 6,5-7,4 %**
  (cf. `chantiers-clos.md`), **pas une conclusion** — et les mesures de ce diag ont pu être
  prises **avant** ce changement.
- 🆕 **16/09/2026 AU SOIR — `irqbalance` REMPLACE TOUTE AFFINITÉ IRQ MANUELLE ET L'AIRTIME FAIRNESS RESTE** :
  `/etc/hotplug.d/iface/14-systune` a été **SUPPRIMÉ du routeur** ;
  `irqbalance` est **actif** (le paquet est **déjà dans l'image** :
  `.github/workflows/build.yml:119` pose `CONFIG_PACKAGE_irqbalance=y` depuis l'import du
  workflow ⇒ **aucun `apk add` n'est nécessaire**, contrairement à ce que dit le brief).
  ✅ **MAJ 16/09/2026 au soir — mission IRQ (d) puis (e), même soirée.**
  - 🔴🔴 **MAJ 18/09/2026 — ÉTAT COURANT : `packet_steering='2'`** ⇒ branche `case '2'` du
    `.uc` : **`rps_cpus = f`** (les 4 CPUs) sur les files RX d'eth1. Brique de la recette
    **validée post-reboot** (avec **`GSO off` + `GRO off` partout, `eth1` compris** —
    placement **révisé le 20/09/2026**, cf. ci-dessus — et **SFO**) :
    **WAN > 1600 Mbps**, **IPv6 LAN OK**. ⚠️ **Cela renverse DEUX couches d'historique** :
    (a) le brief de la mission (e) qui déclarait **`'2'` / `rps_cpus=f` INCOMPATIBLES avec
    SFO** — c'est **démenti en pratique**, ne plus le citer comme un fait ; (b) le geste du
    17/09 qui l'avait **désactivé** ⇒ 📜 ci-dessous, supplanté.
  - 📜 **HISTORIQUE — 17/09/2026 : `packet_steering` DÉSACTIVÉ PAR CHRISTOPHE**, motif
    verbatim « **ça fonctionne mieux avec SFO** » ⇒ **son choix délibéré**, à ne pas
    présenter comme une anomalie ni « corriger ». ⚠️ **La forme exacte n'a pas été
    vérifiée et il a refusé de la préciser** (« t'as rien a faire juste memorise
    l'information ») ⇒ **ne pas écrire de valeur pour cette période**, ne pas se connecter
    pour lever le doute (règle 12) : si un jour il faut trancher, **lire l'UCI**. ⚙️ Établi **en source
    locale** (`usr/libexec/network/packet-steering.uc`) : seul `case '0'` pose
    `disable = true` (`rps_cpus = 0` sur tous les netdevs non-bridge, `rps_flow_cnt` =
    `local_flows`, tous les CPU dans le taskset NAPI) ⇒ **une clé simplement RETIRÉE ne
    désactive RIEN** (retour à l'heuristique `rps_cpus = 1` sur eth1) ⇒ « désactivé » **ne
    se déduit pas** de « clé absente ». ⚠️ Ce geste **renverse** (a) le régime de
    production déclaré par le brief de la mission (e) et (b) le garde-fou du 13/09
    « ne pas le désactiver » ⇒ **deux constats empiriques opposés, ne pas re-théoriser**.
  - 📜 **HISTORIQUE — l'état d'AVANT (16/09 → 17/09) : `packet_steering` = `'1'`** — posé
    en UCI par la **mission IRQ (e)**
    (`uci set network.globals.packet_steering='1'` + `commit`), qui **annule le `'2'`** de
    la mission (d). ⇒ le `.uc` tombe dans sa **branche heuristique** : `rps_cpus=1` sur
    les 4 files RX d'eth1 (**CPU0 seul**), `8` (**CPU3**) sur `phy0-ap0`/`phy1-ap0`,
    `0` sur `br-lan`. Backup règle 20 :
    **`/etc/config/network.bak-20260916-irq`** (sha256 `acdcee2f…` = l'état **`'2'`**,
    byte-identique au fichier d'alors). Motif : le brief de
    la mission (e) déclare le **régime de production = `packet_steering=1`** +
    `irqbalance` + SFO, et `packet_steering=2` / `rps_cpus=f` **INCOMPATIBLES avec SFO**.
    🔴 **CE MOTIF EST DÉMENTI LE 18/09/2026** : `'2'` **est** l'état courant, avec SFO, et
    ça fonctionne (>1600 Mbps). ⇒ ⚠️ `/etc/config/network.bak-20260916-irq` (l'état `'2'`)
    n'est plus un « rollback » : c'est **proche de l'état voulu** ; ne l'utiliser qu'en
    connaissance de cause.
    ⚠️ **Ne pas confondre « heuristique » et « clé absente »** : depuis (e) la clé **existe
    et vaut `'1'`** ; c'est la *même* branche de code que l'absence de clé relevée à 22:12,
    mais l'état est désormais **explicite et voulu**.
    ✅ **Et RE-VÉRIFIÉ APRÈS UN REBOOT RÉEL le 16/09/2026 à 23:32** (reboot demandé par
    Christophe) : la clé vaut toujours **`'1'`** et `rps_cpus = 1` sur les 4 files RX
    d'eth1 ⇒ **la valeur survit au reboot** (elle vit dans `/etc/config/network`, gardé par
    `keep.d/base-files`, qui liste tout `/etc/config/`) et la branche heuristique est
    **ré-appliquée au boot** par le raw trigger `interface.*` du script netifd.
  - 📜 **HISTORIQUE — le `'2'` de la mission (d), ABANDONNÉ quelques minutes plus tard.**
    **`packet_steering='2'` avait été POSÉ en UCI** (`uci set …='2'` + `commit`) ⇒
    **`rps_cpus=f` sur les 4 files RX d'eth1** (tous les CPUs). C'était **la seule voie
    durable** pour obtenir `f` : un `printf f` **manuel** est écrasé ~1 s après chaque
    ifup/ifdown par le raw trigger du script (`interface.*`, `START=25`) et à chaque boot.
    ✅ Vérifié à 22:52. ⚠️ **Effet de bord assumé d'alors** (présenté avant GO) : sous le
    régime `2`, `cpu = -1` ⇒ les netdevs ethernet ne consommaient aucun poids CPU et les
    threads NAPI WiFi étaient taskset sur **CPU0** (régime du 13/09). ⛔ **Correction du
    brief (d) une seconde fois** : `packet_steering` **n'a jamais été « `=1` dans
    `rc.local` »** — au relevé du 22:12 la clé **n'existait nulle part** (⇒ heuristique :
    `rps_cpus=1` sur eth1 = **CPU0 seul**, `8`=CPU3 sur la WiFi, **l'inverse** du régime
    `2`).
  - **IRQ 117 (WiFi mt7915e) : BANNIE PAR SON NOM + épinglée.** `uci add_list
    irqbalance.irqbalance.banmod='mt7915e'` ⇒ `--banmod=mt7915e` (match de **sous-chaîne
    sur le nom de l'IRQ**, `classify.c substr_find()`) ⇒ **indépendant du numéro** (137 le
    matin, 117 le soir). Plus `printf "1" > /proc/irq/117/smp_affinity` ⇒ masque `1`,
    compteurs `2493447 0 0 0`. ✅ **Prouvé A/B** : le pin survit à un `restart` (60 s ≈ 6
    passes) alors qu'il était **écrasé en 15 s** avant le correctif d'argv ci-dessous ;
    contrôle indépendant = les IRQ ethernet, **mono-CPU et réattribuées à chaque passe**,
    prouvent que le daemon **écrit bien**.
    🔴 **PIÈGE PAYÉ — `procd_append_param` ne découpe pas ses arguments** : le script
    d'init passe `"-m mt7915e"` en **UN SEUL argv** ⇒ glibc getopt rend
    `optarg = " mt7915e"` (**espace initial**) ⇒ `strstr("mt7915e", " mt7915e")` ne matche
    **jamais** ⇒ **ban silencieusement inopérant** (aucune erreur, aucun log).
    Inoffensif pour `-i`/`-c`/`-t`, que **`atoi()` sauve** (il saute les espaces) — d'où
    le défaut passé inaperçu. **Correctif** : `procd_append_param command "--banmod=$1"`
    (forme longue `=`, un seul argv). Backup règle 20 :
    `/etc/init.d/irqbalance.bak-20260916` (**état pré-`banmod`** = le rollback, 1110 o) ;
    ⚠️ `/etc/init.d/` n'est dans **aucun** `keep.d` ⇒ le script a été ajouté à
    `/etc/sysupgrade.conf` (**l. 42**) sinon le correctif meurt au flash.
  - ⚠️ **Le placement ethernet n'est PAS stable** : 22:12 = 119→CPU1, 120→CPU1, 121→CPU2,
    122→CPU3, 123→CPU1 ; **22:52 = 119→CPU2, 120→CPU3, 121→CPU3, 122→CPU1, 123→CPU0**,
    137(`mtk_eth`)→CPU3. ⇒ la « conformité 5/5 » du 15/09 était un **instantané** : le
    daemon **réattribue à chaque passe**, et **123 est descendue sur CPU0**. Ne jamais
    conclure d'un relevé unique (règle 17).
  - ✅ **DURCISSEMENT APPLIQUÉ — mission IRQ (e), même soirée : les DEUX moitiés survivent
    désormais au reboot.** La limite qui subsistait en (d) — le **pin `smp_affinity=1`
    tombait au reboot** (seul le ban tenait) — est **levée** par un bloc ajouté à
    **`/etc/rc.local`** (l.75-85 ; fichier **4348 → 5012 o**) qui **résout le numéro d'IRQ
    PAR NOM** et repose le masque à chaque boot :
    ```sh
    wifi_irq=$(awk '/mt7915e/ {gsub(":", "", $1); print $1; exit}' /proc/interrupts)
    if [ -n "$wifi_irq" ] && [ -w "/proc/irq/$wifi_irq/smp_affinity" ]; then
        printf "1" > "/proc/irq/$wifi_irq/smp_affinity"
        logger -t rc.local "IRQ $wifi_irq (mt7915e) epinglee sur CPU0"
    else
        logger -t rc.local "ALERTE: IRQ mt7915e introuvable, epinglage CPU0 non applique"
    fi
    ```
    ⚠️ **`printf`, jamais `echo`** (le newline d'`echo` rend **EINVAL**). **L'ordre de
    démarrage porte la garantie** : `S90irqbalance` → **`S95done` = `rc.local`** →
    `S96cake-shaper` ⇒ le pin est reposé **après** le démarrage du daemon. Et `rc.local`
    est **l.2 de `/etc/sysupgrade.conf`** ⇒ le bloc survit au flash.
    ✅ **Preuves** : le bloc **exécuté tel qu'installé** logue
    **`rc.local: IRQ 117 (mt7915e) epinglee sur CPU0`** ; masque **`1`** sur **6 relevés
    consécutifs** `t=10…60 s` après un `restart` d'`irqbalance` ; compteurs
    **`3227675 0 0 0`**. Backup règle 20 :
    **`/etc/rc.local.bak-20260916-irq`** (4348 o, sha256 `5ee4e211…`, le rollback).
    ✅ **LIMITE LEVÉE — REBOOT RÉEL le 16/09/2026 à 23:30** (demandé par Christophe ;
    routeur de retour en ~50 s) : le bloc a **rejoué tout seul au boot**, masque **`1`** et
    `affinity_list=0` **dès la 1ʳᵉ minute d'uptime**, tenus sur **6 relevés `t=10…60 s`**
    avec `irqbalance` actif (`-t 10`) ; compteurs **`24482 0 0 0`** (100 % CPU0 depuis CE
    boot). Le **contrôle indépendant** est net : les IRQ ethernet portent des masques
    **mono-CPU réattribués** (119→4, 120→2, 121→8, 122→2, 123→1) ⇒ le daemon **écrit bien**,
    il ne touche pas 117 **parce qu'elle est bannie**. Et **preuve indépendante du log** :
    les 3 autres effets de bord de `rc.local`, **remis à zéro au boot**, sont reposés
    (`limit_max 65536`, `airtime_flags TX|RX` phy0+phy1, `ethtool -L eth1 tx 16`).
    ⇒ persistance **OBSERVÉE**, plus seulement « par construction ». ⚠️ Le numéro d'IRQ est
    **resté 117** à ce boot ⇒ la résolution **par nom** n'a pas été exercée par un
    changement de numéro. ⚠️ **Piège d'horodatage** : au boot l'horloge est **antérieure à
    la synchro NTP** (~8 min de retard mesuré le 16/09) ⇒ les entrées `logread` **d'avant
    la synchro** ne sont **pas** comparables à `date` — ne pas en conclure qu'un bloc de
    `rc.local` n'a pas tourné (même famille que le `rtt-obs` en UTC).
    ⚠️ **Wart signalé, non corrigé** : la ligne devenue l.86
    `logger -t rc.local "IRQ spread + XPS eth0 appliqués"` reste **fausse** (les blocs
    IRQ spread de `rc.local`, l.59-66, sont **commentés**).
  - ✅ **Le reliquat `14-systune` de `/etc/sysupgrade.conf` n'est PLUS là** : l'entrée a
    été retirée le **16/09/2026 à 22:24** (sur GO). Re-vérifié à 22:53 : **42 lignes**,
    l.41 = `/etc/init.d/cake-shaper`, **l.42 = `/etc/init.d/irqbalance`**, **0 occurrence
    de `14-systune`**. Rollback du retrait : `/etc/sysupgrade.conf.bak-20260916`
    (1098 o, 15/09 — **contient encore** l'entrée en l.41).
    🔴 **MAJ 18/09/2026** : **l'entrée l.41 `cake-shaper` est elle aussi à retirer** — elle
    fait partie de la **liste d'effacement** de Christophe (cf. l'encadré en tête de
    fichier). ⚠️ **Non exécuté par moi** (règle 12 : aucun SSH).
- 📜 **HISTORIQUE — 13/09/2026 : affinité IRQ + XPS portées par `14-systune`** (hotplug
  **supprimé du routeur le 16/09 au soir** ; contenu conservé comme trace).
  - 🔴 **IRQ 117 (WiFi mt7915e) RESTE SUR CPU0** — règle **DÉFINITIVE** du 13/09 au soir, qui
    **corrige** la consigne de 03h00 (« IRQ 117 → CPU2 »). Le thread NAPI WiFi
    (`napi/phy0-0`) est sur CPU0 ; la déplacer sur **CPU2 coûte −500 Mbps de débit WiFi**
    (mesuré). ⚠️ **L'invariant tient toujours**, mais son garant est désormais
    `irqbalance` — et `14-systune` ne la touchait déjà pas (il ne portait que 119-123).
  - **`/etc/hotplug.d/iface/14-systune`** (était dans `sysupgrade.conf` l. 48, déclenché sur ifup wan) :
    gardes `[ "$ACTION" = "ifup" ]` / `[ "$INTERFACE" = "wan" ]`, `logger -t systune
    "triggered on $INTERFACE"`, puis `printf "2"` → IRQ 119 (CPU1) ; `printf "4"` → 120
    (CPU2) ; `printf "4"` → 121 (CPU2) ; `printf "8"` → 122 (CPU3) ; `printf "2"` → 123
    (CPU1) ; **XPS eth1 tx-0..15 réparti CPU0-3** (`1 << (i % 4)`) ; enfin `logger -t
    systune "IRQ affinity + XPS eth1 configurés"`.
    ⚠️ **Il LOOGUE** — rectifié 15/09 sur le contenu **live** du script ; les notes
    antérieures (celle-ci, `CLAUDE.md`, le resume) décrivaient un script **muet**, à tort.
    ✅ **RECTIFIÉ 15/09/2026 — le placement live EST conforme 5/5** : 119→**CPU1**,
    120→**CPU2**, 121→**CPU2**, 122→**CPU3**, 123→**CPU1**, soit **exactement l'intention du
    script**. Preuves indépendantes du log : valeurs `smp_affinity` **et** compteurs
    `/proc/interrupts` (IRQ 119 = **359** hits CPU0 contre **3,9 M** sur CPU1, soit 0,009 %)
    ⇒ l'affinité a été posée **au boot**, pas tardivement. ⚠️ Le **« 4 IRQ sur 5 faux »** du
    relevé du **13/09** (120→CPU1, 121→CPU0, 122→CPU2, 123→CPU3) **n'est PAS reproduit** :
    cause non tranchée ⇒ **ne plus s'en servir comme référence**. Le **XPS est bien
    appliqué**, mais dans l'ordre **lexical** du glob (`tx-0, tx-1, tx-10, tx-11, …, tx-2,
    tx-3…`), pas numérique ⇒ le `1 << (i % 4)` ne tombe pas sur les files escomptées (la
    répartition reste 4/4/4/4, d'où l'absence d'effet visible — bug latent de déterminisme,
    pas de performance).
    C'est un hotplug *iface* (pas `init.d`) ⇒ ordre `14-systune` < `99-reinstall-packages` ;
    `packet_steering` repasse ~1 s plus tard et ne touche pas `smp_affinity` ⇒ pas de conflit.
    ✅ **Backup règle 20 créé le 13/09** : `/etc/hotplug.d/iface/14-systune.bak-20260913`
    (571 o, sha256 `95dde2ae…`, **identique** à l'original). ⚠️ **`hotplug-call` source TOUS
    les fichiers du répertoire** (`for script in $(ls /etc/hotplug.d/$1/*); do ( . $script );
    done`) ⇒ ce `.bak` était **exécuté lui aussi** à chaque ifup wan — sans effet ici (mêmes
    `printf`, valeurs identiques, idempotent), mais **un backup dans ce répertoire n'est
    jamais inerte** (le sous-shell `( … )` implique aussi qu'une `exit` d'un script
    n'interrompt **pas** les suivants). ⚠️ **Ce `.bak` a DISPARU au flash du 14/09** (vérifié :
    le répertoire ne contient plus que `14-systune` ; il n'était pas dans `sysupgrade.conf`,
    qui ne liste que l'original, l. 48) ⇒ **poser désormais les backups règle 20 HORS de
    `/etc/hotplug.d/`.**
  - **Airtime fairness** : `airtime_flags = 3` (`TX | RX`) dès le boot par **`rc.local`**
    (`printf "3"`, l.100-101). ⚠️ **PAS** par `9901` : ce patch teste l'ext-feature dans
    `ieee80211_alloc_hw()`, avant que mt76 ne la déclare (`mt76_phy_init`) ⇒ corriger en §31/10.
  - Résultat mesuré de la journée : **Grade A+, download actif +3 ms, upload actif +4 ms,
    ~1800/~660 Mbps** — le meilleur download de la session ; **Grade WiFi A** (+13 / +12 ms).
    Combinaison retenue sur MT7986A **à cette date** : SW offload + QosMate +
    `packet_steering=2` + airtime fairness, IRQ WiFi sur **CPU0**. ⛔ **TROIS de ces quatre
    briques sont PÉRIMÉES** (bloc **daté du 13/09**, conservé pour trace) : **QosMate**
    (désinstallé le 15/09 → `cake-shaper` → **SQM le 18/09** → **`rc.local` `cake_mq` le
    22/09**, règle 10) ; **IRQ WiFi sur CPU0** (⛔ périmé — `rc.local` pose **CPU3**,
    `smp_affinity=8`, cf. `CLAUDE.md` §Architecture) ; et **SQM** lui-même n'est plus le
    poseur du root. **Seuls `packet_steering=2` et l'airtime fairness restent vrais.**
    🔎 **CONVERGENCE À NOTER (18/09/2026)** : cette combinaison du **13/09** —
    **SW offload + `packet_steering=2`** — est **exactement la brique « offload + RPS » de
    la recette validée le 18/09** (celle-ci ajoutait **`GSO off` + `GRO off` partout** —
    le `GRO on eth1` du 18/09 ayant été **abandonné le 20/09/2026**, et **toutes** les
    lignes `ethtool` étant **jugées sans objet le 22/09** par le threaded NAPI `999-9931`
    ⇒ **commentées dans `rc.local`**, cf. `CLAUDE.md` §ÉTAT QoS / règle 6 — et
    **remplace QosMate par SQM**), et elle avait déjà donné le **meilleur download de
    la session** (~1800 Mbps, Grade A+). ⇒ **`'2'` + SFO n'ont jamais été incompatibles** :
    le 16/09 puis le 17/09 les avaient écartés sur **déclaration**, pas sur mesure. Le
    reste est **de nouveau vrai depuis le
    16/09/2026 au soir** — avec une **correction de parcours** : le brief annonçait
    « `packet_steering` passé à `1` », or au relevé du 22:12 la clé **n'existait nulle
    part** (⇒ le `.uc` tombait sur son **heuristique**, soit `rps_cpus=1` sur eth1 =
    **CPU0 seul**, `8`=CPU3 sur la WiFi). ⛔ **Ne pas rejouer la « contradiction UCI vs
    rc.local » du brief** : les deux affirmations étaient fausses. Le soir même, deux
    missions se sont succédé : **(d)** a posé `'2'` ⇒ `rps_cpus=f` sur eth1, puis **(e)** a
    **ramené à `'1'`** (régime de production déclaré par le brief (e), `'2'`/`rps_cpus=f`
    **incompatibles avec SFO**) ⇒ retour à l'**heuristique**. Ce qui est **vrai
    aujourd'hui** : le **SW offload** (règle 6), l'**airtime fairness**,
    **`packet_steering='1'`**, et l'**IRQ 117 sur CPU0** — cette dernière **désormais
    garantie** (bannie par nom **et** pin reposé à chaque boot par `rc.local`) et non plus
    seulement *constatée*.
    ⚠️ **LECTURE (18/09/2026)** : ce paragraphe est un relevé du **16/09** — la phrase
    « vrai aujourd'hui » vaut **à cette date**, pas maintenant. **L'état courant est
    `packet_steering='2'`** (cf. la section « ÉTAT COURANT » plus haut dans ce fichier) :
    le `'1'` a été **renversé le 18/09** par la recette validée post-reboot, et
    l'incompatibilité `'2'`/SFO affirmée par le brief (e) est **démentie en pratique**.
    Le numéro d'IRQ WiFi (`117`) n'est **pas stable d'un boot à l'autre** ⇒ il est résolu
    **par nom** (`awk '/mt7915e/ …'`) — ne jamais le lire comme une constante. 🔴 **Et « IRQ
    117 sur CPU0, pin reposé à chaque boot par `rc.local` » (ci-dessus) est PÉRIMÉ** : les
    blocs de masques sont **commentés** ⇒ `rc.local` **ne pose plus d'affinité**.
    Cf. `CLAUDE.md` §ÉTAT QoS et §Architecture.
  ⚠️ **Écrire avec `printf`, JAMAIS `echo`** : `echo 4 > /proc/irq/N/smp_affinity`
  rend **EINVAL**, le handler noyau refusant le **newline** que `echo` ajoute. Même
  piège que `qdma_tx_rate` (leçon du 09/09 : « toujours `printf`, jamais `echo` ») —
  il a fallu le rencontrer deux fois, dans deux sous-systèmes, pour le généraliser.
  Vaut pour `/proc` ET debugfs.
  ⚠️ **`IRQD_AFFINITY_MANAGED` : RÉFUTÉ pour ces IRQ (13/09)** — test **no-op** (relire la
  valeur en place dans `smp_affinity`, la réécrire à l'identique) : les 5 écritures sont
  **acceptées**, donc `smp_affinity` est bien **pilotable** sur 119-123. La note contraire
  qui figurait ici était fausse ⇒ ce n'est **pas** une écriture refusée : les valeurs live
  sont le résultat d'autre chose. Le placement se lit sur `smp_affinity_list`, et l'effective
  doit concorder (relevé : `eff` = masque pour les 5).
  ⚠️ **Le bloc IRQ de `rc.local` est COMMENTÉ** (vérifié live : `#for irq in 119 120 121
  122 123; do` … `#done`) — il ne pose donc **rien**, et la ligne résiduelle
  `logger -t rc.local "IRQ spread + XPS eth0 appliqués"` est un vestige trompeur. Les
  « lignes IRQ spread historiques » listées en tête de section sont **inertes** aujourd'hui.
  ⚠️ **La « validation post-reboot » du 13/09 (119 eff=1, 120 eff=2, 121 eff=2, 122 eff=3,
  123 eff=1) est DÉMENTIE par la mesure live** — elle avait été écrite sur la foi du
  complément de 19h00, pas sur un relevé. Ne pas la reprendre. La règle **IRQ 117 → CPU0**
  en revanche **est confirmée live** (eff=0, 2,57 M d'IT sur CPU0).
- **`packet_steering.uc` ne touche PAS `smp_affinity`** : il pose `rps_cpus` et des
  `taskset` sur les threads NAPI (couche distincte). ⚠️ **Depuis le 16/09/2026 au soir il
  n'y a plus d'affinité IRQ manuelle du tout** (hotplug `14-systune` supprimé, `irqbalance`
  en place) : la « coexistence » décrite par les notes antérieures est **sans objet**.
  ✅ **MAJ 16/09/2026 au soir (mission IRQ (e))** : la clé **existe** et vaut **`'1'`**
  (`/etc/config/network`, + `commit`) ⇒ l'**heuristique** du `.uc` s'applique :
  `rps_cpus=1` sur les 4 files RX d'eth1, `8` sur `phy0-ap0`/`phy1-ap0`, `0` sur `br-lan`.
  📜 Parcours du soir : clé **absente** (relevé 22:12) → posée `'2'` (mission (d), ⇒
  `rps_cpus=f` sur eth1) → **ramenée à `'1'`** (mission (e), rollback
  `/etc/config/network.bak-20260916-irq` = remettre `'2'`). C'est **`irqbalance`** qui
  arbitre les IRQ. 🔴 **MàJ (relevé 29/09) : l'épinglage d'IRQ 117 par `rc.local` ET son ban
  par nom sont PÉRIMÉS** — blocs de masques **commentés** (⇒ `rc.local` ne pose plus rien) et
  `irqbalance` **sans `banmod`** ⇒ il est **libre** de déplacer l'IRQ WiFi (`CLAUDE.md`
  §Architecture) — cf. le bullet `irqbalance`.
- fq_codel sur eth0 (trafic clients câblés)
- Tuning AQL WiFi — **valeurs LIVE au 16/09/2026 (relevé post-flash r41005, readback
  `cat` des deux phys)** : `aql_txq_limit_l=7500`, `aql_txq_limit_h=15000`,
  `aql_threshold=12000`, `fq_limit=4096`, `fq_memory_limit=33554432`, `fq_quantum=300`.
  🔴 **PÉRIMÉ — valeur COURANTE (`r41040`, 29/09/2026)** : `aql_txq_limit_l=1500`,
  `aql_txq_limit_h=1500`, `aql_threshold=12000` (les `fq_*` inchangés). Suite : `7500/15000`
  (16/09) → `4500/12000` (23/09) → **`1500/1500`** (29/09) — trois valeurs **choisies par lui**.
  ⚠️ **Changement VOLONTAIRE de Christophe** — ne pas présenter l'écart avec les défauts
  amont (`5000/12000/24000`) comme une anomalie à corriger. Historique obsolète :
  750/2500/150 → 3000/24000/300 le 02/09 ; le brief de mission 2 citait 1500/5000/12000.
  NOTA : les writes debugfs AQL committent PUIS retournent -EINVAL cosmétique, TOUS
  s'appliquent, `cat` = source de vérité ; verdict 750-vs-1500 non isolé du firmware
  r40965. Deux des écritures de `rc.local` sont des **no-op** : `fq_quantum 300` (=
  défaut de `fq_init()`) et `fq_memory_limit` (32 Mo = valeur du driver mt7915, patch
  OpenWrt `9001`). `rc.local:24` (`echo 200000 > …/cake_mq/sync_time_ns`) est également
  un no-op : `200000` = le défaut exact du fork. BC/MC reste à `50000` (défaut).
- **10/09/2026 — ROOT eth1 : UN SEUL PROPRIÉTAIRE = QOSIFY (GO Christophe,
  modification production validée reboot réel, AUCUN commit/CI)** : trois
  écrivains se réécrivaient le root (`qosify` egress + `rc.local` l.55-56 +
  `cake-ctrl`). **rc.local ne pose PLUS de `tc qdisc` sur eth1** (l.55-56
  retirées, commentaire réécrit ; `sync_time_ns` l.24 et `sleep 2` conservés) →
  qosify reste l'unique poseur. `/etc/config/qosify` : `overhead_type manual`
  + `overhead 38` + `overhead_mpu 84` (comportement inchangé : `ethernet` =
  38/84, et `split-gso`/`nowash`/`nonat`/`noatm`/`egress` sont tous des DÉFAUTS
  cake → les jetons de rc.local étaient inertes). Backups
  `/etc/rc.local.bak-20260910` + `/etc/config/qosify.bak-20260910`.
  **VALIDÉ reboot** : root `cake_mq 8006 bandwidth unlimited diffserv8
  triple-isolate nonat nowash ack-filter split-gso rtt 2ms noatm overhead 38
  mpu 84 memlimit 4Mb`, 4 enfants, `sync_time_ns=200000`, eth1 tx=4, 0 erreur
  tc, rc.local entier (eth0 fq_codel + route `ecn_low`). **Preuve de propriété** :
  `tc qdisc del dev eth1 root` → `mq` nu → SEUL `/etc/init.d/qosify restart`
  restaure `cake_mq 8008 unlimited` (cake-ctrl : 0 log avant/après).
  **Mécanique `cake_mq` CONFIRMÉE** : `thresh` par enfant = débit configuré /
  files ACTIVES (780→390→260 ; 640→213333Kbit→160Mbit = la division /N du forum
  oag) ; `cake_mq` refuse une dev mono-queue (`sch_mq.c:81-82` +
  `netif_is_multiqueue` = compte ALLOUÉ) donc SQM crée son IFB en
  `numtxqueues N` (`functions.sh:355-388`, `ifb_mq_queues_mode=1` supprime le
  diviseur) alors que **qosify crée son IFB SANS numtxqueues → `multiqueue 1` +
  `ingress 1` = downlink silencieusement non shappé (EOPNOTSUPP)** ;
  `ethtool -L eth1 tx N` = nombre d'ENFANTS cake_mq (= files TX réelles).
  🔴 CORRECTION 11/09 — la 2e moitié ci-dessus est FAUSSE : `tx 1` CASSE le
  mapping (cake_mq garde 16 enfants pour 1 seule file → uplink actif médian
  +31 ms, Grade B). RÉFÉRENCE ENTÉRINÉE = `rc.local` L23 `ethtool -L eth1 tx 16`
  (16 enfants / 16 files, chaque enfant porte un cake) → +6/+7 ms, 3 × Grade A
  (11/09). Ne JAMAIS forcer `tx 1`. Détail : resume_session §SESSION 10/09. ⚠️
  `QUESTION_PESA_2026-09-10.md` est PÉRIMÉ (conclut « /N réfuté » alors que
  c'est CONFIRMÉ) — ne pas envoyer.
- **10/09/2026 — AUDIT « patche-t-on pour rien ? » SUR LE JEU WED/WO : NON
  (lecture seule, rien modifié).** Comparaison au **vrai vanilla gregkh
  v6.18.44** (`/tmp/van/`, Makefile vérifié : 6.18.44) + recoupement avec le
  clone local `var/tmp/refs/pesa-r492` (propre, HEAD 611fea6 merge 29/08).
  (1) **940-946 = import Daniel Golle** (`505c187497`), pas de nous, et **charge
  portante prouvée** : notre DT ne nomme plus `wo-ilm`/`wo-boot` que par phandle
  (`memory-region-names = "wo-emi","wo-data"`) alors que le blob WO matche ses
  régions **par adresse physique** (`-EINVAL` sinon) → la région ILM n'est
  remplie que par le 943 ; **preuve runtime = `dummy-syscon@…15194000` présent
  dans debugfs/regmap**, créé seulement par le `syscon_regmap_lookup_by_phandle`
  du 942. (2) **9910/9911/9912/9913/9914/9916 corrigent des défauts ENCORE
  présents dans vanilla 6.18.44** : 9911 double free `mtk_wed_hwrro_free_buffer`
  l.1718 ; **9912 `if (dev->rx_wdma[i].desc) continue;` l.260 = test INVERSÉ** ;
  9916 **`sleep 15000` → `1000`** sur `mtk_wed_poll_busy` (20+ appels). 9912 et
  9916 = les correctifs WED les plus proches du symptôme de latence WiFi.
  (3) 9918 = patch vendor MediaTek (Bo-Cun Chen), **byte-identique à pesa**, seul
  dont la sémantique MT7986 n'est pas démontrable (chemin SER) ; **le registre
  FE_GLO_CFG est ILLISIBLE en lecture seule sur cette image** (pas de devmem /
  `/dev/mem` / `get_regs`, aucun regmap ne couvre `0x15100000`).
  (4) ⚠️ **TRAP DE SYNC : notre 999-9927 == pesa 999-9922** (même correctif, 8
  lignes identiques) et notre 9923/9924 == pesa 9921/9920 → **au prochain sync
  pesa, NE PAS importer 9920/9921/9922** ; comparer par **hash de corps**,
  jamais par nom de fichier. Détail : memory `project_wed_patchset_audit.md`.
- cake_mq eth1 : UPLOAD UNLIMITED depuis le 02/09 (cap 800Mbit RETIRÉ).
  🔴 MAJ 11/09 : cap **880 Mbit RÉACTIF** (upload shappé) — `bandwidth_up=
  880mbit` + `mode=diffserv8` + `egress=1` + `ingress=1`. Le bloc uci
  `rc.local` L46-51 (set/delete/commit) est **commenté** → qosify démarre
  sur /etc/config/qosify, sans réécriture per-boot. Backup : `qosify.bak-
  20260911-baseline`.
  Décision 02/09 : le speedtest lancé SUR le routeur = trafic LOCAL → passe
  par le cake eth1 (le PPE n'offloade que le forwardé) → le cap 800 bridait
  l'upload à ~582 Mbps (preuve : Δcake Sent +286 MB ≈ les 262 MB d'upload du
  speedtest, 02/09). Le PC forwardé, lui, est bypass PPE (mesuré 02/09 : cake
  à 0 pendant un burst eth1 de ~90-113 MB/s). Upload WAN routeur de retour à
  ~900 (plafond ligne), upload LAN br-lan ~940. Historique du cap : RÉACTIVÉ
  + PERSISTÉ le 01/09 (filet client câblé), Test RRUL 01/09 : cap INERTE en
  WiFi (uplink bridé ~500-730 Mbps < 800, cake_drop=0, backlog=0, overlimits
  ~6/s) et aucune différence de latence attribuable (p95 variance). VERDICT
  02/09 (décisif) : le bufferbloat est le RÉSEAU FREE — spikes latence
  reproduits IDENTIQUES branché direct sur la Freebox (bypass total
  GL-MT6000). Routeur + config innocentés (2e mesure indépendante
  concordante, règle 17 : sondes LAN propres pendant spikes WAN 01/09).
  Historique : le shaper 880Mbit du 27/08 étranglait l'upload à
  ~539-796 Mbps → RÉVOQUÉ 28/08 (unlimited, Upload 872 Mbps plafond
  ligne 900, overlimits 0). `bandwidth_down '2.5gbit'` SUPPRIMÉ le
  28/08 (même
  section) : le cake ingress ifb-eth1 qu'il créait dropait ~22 % des
  paquets (244k drops / 45 s) et plafonnait le download local à ~1 G
  (1105 Mbps) alors que le CPU n'était PAS saturé (42-68 % idle) —
  un cap ingress ne gouverne pas les flux forwardés (PPE bypass
  ~99,9 %). Sans bandwidth_down, qosify ne crée plus de cake ingress
  → ifb-eth1 reste en fq (défaut) → Download restauré à 2295 Mbps
  (= norme 2300). Le cake ingress ifb est TOXIQUE pour le download
  local : même en unlimited il drope ~24 % (298k drops / 9 s, par
  tampon, overlimits 0) et effondre le débit applicatif à ~128 Mbps
  → ne JAMAIS recréer de cake sur ifb-eth1 ; réparation ifb =
  `tc qdisc replace dev ifb-eth1 root fq` (règle 14).
  ⚠️ Hotplug `13-qosify-ifb-cake` (restauré 11/09) = **INERTE** : l'ifb est
  mono-queue (`numtxqueues 1`) → cake refuse, ET qosify recrée l'ifb à
  chaque (re)configuration en écrasant tout. Aucun log émis. Le laisser est
  sans danger (compatible avec l'invariant ci-dessus), mais ne rien en attendre.
  ABSENT du routeur au 11/09 (effacé par le flash : non listé dans
  `sysupgrade.conf`) et NON remis.
- **HOOK IFB-ETH1 (download AQM) — RETIRÉ le 11/09, AQM DESCENTE ABANDONNÉE.**
  État retenu : `qosify.wan.ingress='0'` (démon d'accord : `ubus call qosify
  status` → `"ingress": false`) → qosify ne crée plus d'`ifb-eth1` du tout, aucun
  redirect → **descente non shappée, 2325 Mbps, stable reboot**. Le bloc hook
  (`rc.local` L122-131 : 5 lignes de commentaire + `if/fi`) a été retiré par
  `sed -i '/^# Hook ifb-eth1/,/^fi$/d'` → rc.local **132 → 122 lignes**, `sh -n`
  OK, se termine sur `121:/etc/init.d/cake-ctrl start` / `122:exit 0`.
  **Ce que le hook faisait** (pour mémoire) : qosify en ingress=1 crée ifb-eth1
  mono-queue, tente `cake_mq` → `RTNETLINK answers: Not supported` → `fq` →
  download sans AQM ; le hook posait
  `tc qdisc replace dev ifb-eth1 root cake diffserv8 ingress flows overhead 38
  mpu 84 memlimit 4mb` gardé par `uci -q get qosify.wan.ingress = 1`. Son 1er
  emplacement (L57, juste après le restart L52) échouait au reboot :
  `/etc/init.d/qosify restart` est ASYNCHRONE (`stop` → hook rc 0 → `start` recrée
  l'ifb → notre cake effacé) ; le FIX (fin de rc.local + `sleep 2`) était validé
  reboot (`03:56:54 stop` → `03:56:55 start` → `03:56:59 hook posé`).
  ⚠️ **CORRECTION D'UNE CONCLUSION FAUSSE — à ne pas répéter.** J'avais imputé
  ~850 Mbps au **redirect mirred** à partir de l'A/B « redirect supprimé → 2325 »
  vs « redirect + cake mono → 1477 ». **Ce bras témoin ne varie pas la bonne
  variable.** Le témoin correct est `redirect + fq`, et il est écrit plus haut dans
  ce fichier depuis le 28/08 : **2295 Mbps** (« ifb-eth1 reste en fq (défaut) →
  Download restauré à 2295 »), même instrument (speedtest routeur-local).
  ⇒ **le redirect mirred est quasi gratuit ; le coût vient de `cake` DANS l'ifb**,
  et la mémoire de Christophe (« le hook était présent avec 2200 ») est juste. Les
  chiffres « 305 vs 850 » et « 300-500 Mbps » qui figurent plus haut ne sont donc
  PAS un prix du mirred, et ne sont pas comparables entre eux.
  **A/B MESURÉ le 11/09 soir (bras témoin correct cette fois)** — Ookla **sur le
  routeur**, serveur identique (Iliad Free SAS Marseille id 32565), **seule variable =
  `ingress`** :
  | | `ingress=1` | `ingress=0` |
  |---|---|---|
  | Download | **624,24 Mbps** | **2281,89 Mbps** |
  | Upload | 669,77 | 669,78 |
  | Latence chargée descente | 2,85 ms | 7,42 ms |
  ⇒ **l'AQM descente coûte ~1658 Mbps** (≈73 % du débit) ; l'**upload est identique au
  centième** (669 est le régime de la ligne ce jour-là, PAS une régression — les 872
  historiques venaient d'autres conditions) ; seul gain réel = latence chargée descente
  divisée par 2,6. **Suspect `memlimit 4mb` RÉFUTÉ** : l'ifb portait
  `cake_mq … memlimit 32Mb` (via `cfg->common_opts` de `cmd_add_qdisc`) et affichait
  `967 Mo / 743 k pkt, dropped 5, overlimits 0`, buffer 1,7 Mo sur 32 Mo ⇒ **il ne
  droppe pas et ne shape pas, il coûte du CPU** (mirred + ifb + cake + classifier
  ingress 272, tous réactivés d'un coup par `ingress=1`).
  **Patch 003 vérifié sur le firmware r40993 le 11/09 soir — mécaniquement OK, effet
  voulu ÉCHOUE.** Vérifié : chaîne 001→002→003 s'applique proprement ; branche patchée
  **présente dans le binaire flashé** (`strings` rend `ip link add name '%s' numtxqueues
  %ld type ifb` **et** `ip link add '%s' type ifb`) ; `ingress=1` crée bien `ifb-eth1`
  avec **4 files TX** et `cake_mq` s'y attache (rc=0) ; prérequis noyau `999-711`
  (`ifb_select_queue()` + `cake_mq_queue_count()`) présent. Échoue : compteurs par file
  = **927 Mo sur `:1`, 33 Mo sur `:4`, 5,8 sur `:2`, 0,9 sur `:3`** ⇒ **95,8 % sur une
  seule file** — `reciprocal_scale(skb_get_hash(skb), qcount)` ne disperse pas (piste
  non tranchée : `skb_get_hash()` rend 0 pour ces paquets redirigés). cake_mq reste donc
  **effectivement mono-file** ⇒ aucun gain. **Ne pas présenter 003 comme un déblocage.**
  Ce que la validation initiale du hook avait prouvé : la **traversée** (« download 25 Mo
  → +26.8 Mo / +18974 pkt traversent l'ifb, mirred 277 OK ») — jamais son **coût**.
  Backup posé avant ce test : `/etc/config/qosify.bak-20260911-ingress1`.
  Rollback vers l'AQM descente : `uci set qosify.wan.ingress=1` + commit + reboot
  (qosify recrée l'ifb et pose le redirect), puis remettre le hook si on veut
  `cake` au lieu de `fq`. Réparation d'un ifb : `tc qdisc replace dev ifb-eth1 root
  fq` (règle 14).
  Backups : `/etc/rc.local.bak-20260911-avant-retrait-hook` (état AVANT retrait,
  hook en fin de fichier) + `/etc/config/qosify.bak-20260911` ; plus anciens
  `-20260911-hook-moved` (= AVANT déplacement, hook en L57), `-20260911-hook-live`
  (= état AVEC hook L57), `-20260911-ifbcake-hook` (= AVANT hook, nom trompeur).
  ⚠️ L'ancien md5 `39d967f9…` de rc.local est **périmé** (fichier modifié le 11/09).
- RESTAURATION CONFFILE QOSIFY CONTRÉE (28/08 soir, VALIDÉ reboot
  29/08) : /etc/config/qosify = conffile apk listé par sysupgrade →
  chaque flash keep-settings restaure les valeurs RÉVOQUÉES
  (bandwidth_up/down, egress='0', ingress='1', diffserv4). PAS un
  rewrite per-boot (mtime antérieur au boot), hotplug 99 innocenté.
  Fix = garde rc.local lignes 36-45 (idempotente, rejouée par le
  hotplug après flash, survit à tout flash car rc.local ∈
  sysupgrade.conf). MODIFIÉE le 01/09 (`uci -q set
  qosify.wan.bandwidth_up=800Mbit` persiste le cap) puis le 02/09
  (`uci -q delete qosify.wan.bandwidth_up` = cap RETIRÉ, le speedtest
  routeur = trafic local → cake → bridé à ~582). Structure :
  delete bandwidth_up + delete bandwidth_down + set
  mode=diffserv8/egress='1'/ingress='0'` + commit + restart qosify
  (sans `&&` : -q delete sur entrée absente sort 1 mais n'avorte pas).
  egress='1' REQUIS (egress='0' restauré = pas de cake eth1).
  ingress='0' = aucun `ifb-eth1` créé ET plus de classifier ingress pref 272
  (patch 002 / r40979 le gate derrière `config.ingress`) → **plus de marquage
  DSCP en descente** ; sans cake local il n'avait plus de consommateur. Le
  classifier **egress** 272 (marquage upload) est intact. Assertion antérieure
  « classifier DSCP survive » = **PÉRIMÉE**, corrigée ici.
  Backups : qosify.bak + rc.local.bak .20260828-qosify-fix +
  rc.local.bak.20260901-aqm (avant modif 01/09).
  Rejeu garde validé 02/09 : cake unlimited, egress=1/ingress=0, AF41
  actif (classifier id 155 jité), flow_offloading_hw=1.
- qosify.br_lan désactivé
- dhcp.@dnsmasq[0].domain supprimé (fix Android sans internet 5GHz)
- wireless.radio1.htmode = HE160 (canal 128, DFS)
- Fix hotplug 99-reinstall-packages : "sh /etc/rc.local" en fin de
  script — VALIDÉ DURABLE sur 4 flashs consécutifs (r40957, r40958,
  r40959, r40962)
- Persistance qosify-flow-exclude (03/09) : symlink /etc/rc.d/S98
  perdu à chaque sysupgrade (rc.d non préservé par le backup ;
  firewall4 dans l'image de base jamais réinstallé → postinst enable
  jamais rejoué). Garde rc.local ajoutée après le bloc qosify-dyn :
  enable + start (start sans risque : qosify-flow-exclude-run attend
  les sets fw4 — boucle nft list set + sleep 5, repeuple après fw4
  reload). Flag ENABLED=1 dans l'init script = INERTE sur ce firmware
  (rc.common ne le lit jamais, enable/enabled = symlinks rc.d) → ne
  pas réessayer. ⚠️ DÉSACTIVÉE DURABLEMENT le 04/09 (clôture suivi .146) :
  les 2 lignes enable/start de rc.local sont commentées + `/etc/init.d/
  qosify-flow-exclude disable` (symlink rc.d/S98 retiré) → ne revient
  plus au boot/hotplug. Réactivation = décommenter + enable + start.
- Garde downlink DSCP (04/09, clôture suivi .146) : `tc filter del dev
  eth1 ingress pref 272 2>/dev/null` insérée DANS rc.local APRÈS
  `/etc/init.d/qosify restart`. DÉCOUVERTE STRUCTURELLE : qosify
  (interface.c cmd_add_ingress, pin beeb87ec) ré-attache le filtre BPF
  ingress à CHAQUE start, config.ingress='0' ne gate QUE l'ifb/shaping —
  le marquage downlink n'a JAMAIS été coupé par ingress='0' (théorie
  « orphelin » FAUSSE), couper = UNIQUEMENT cette garde. État final
  vérifié : eth1 ingress 0 filtre, egress qosify_egress_eth conservé,
  cake_mq intact. Backup : rc.local.bak-20260904-dscp-guard.
  ⚠️ MAJ 05/09 (1er boot avec cette garde, flash r40977) : la garde
  simple PERDAIT LA COURSE — qosify attache son filtre ingress de façon
  ASYNCHRONE après le retour de `qosify restart` (procd relance le démon,
  le démon pose le filtre ensuite) → au boot la garde tournait avant
  l'attache → le marquage downlink revenait. CORRIGÉE en boucle bornée
  15 s (attendre `pref 272 bpf` présent → del → re-vérifier, break quand
  absent). Testée en conditions réelles 05/09 (restart → ingress id 92 →
  coupé). Backup : rc.local.bak-20260905-dscp-guard-fix. Note : filtres
  u32 eth1 ingress pref 273-276 (mirred → ifb-dns) = infra DNS de qosify,
  PAS du marquage — invisibles à bpftool, laissés en place.
  ⚠️ MAJ 06/09 — CAUSE RACINE CONFIRMÉE + FIX SOURCE (patch qosify 002) :
  la garde (même en boucle 15 s) est un PANSEMENT boot-only
  structurellement condamné : le classifier ingress pref 272 est ré-attaché
  par qosify à CHAQUE start d'interface (interface.c cmd_add_ingress l.313
  attache INCONDITIONNELLEMENT avant le gate `if (!config.ingress)` l.336
  qui ne couvre que ifb/cake/redirect-277), PAS seulement au boot —
  interface_start() est aussi déclenché par check_devices ubus (hotplug
  iface 10-qosify) à tout événement iface. Preuve 06/09 : qosify pid 10459
  ~103 s post-boot (SANS restart ce matin) → pref 272 revenu ~08:20 par
  check_devices/interface down-up. Master amont openwrt/qosify = code
  IDENTIQUE → AUCUN bump upstream possible, patch local nécessaire. FIX =
  patch 002-gate-ingress-classifier-on-ingress.patch (commit 6ba5c17a2e,
  poussé) : cmd_add_ingress() gate l'attache du classifier 272 derrière
  config.ingress (miroir de cmd_add_egress l.355-356 déjà en place),
  prio++ conservé pour garder les DNS u32 273-276 hors gate.
  ✅ **FLASHÉ r40979-6ba5c17a2e 06/09 ~18:25 (CI #34017471461 SUCCÈS) —
  FIX RACINE CONFIRMÉ (2 mesures, règle 17)** : pref 272 ingress ABSENT au
  1er boot réel ET après `restart qosify` manuel → l'état verrouillé
  downlink-coupé = comportement NATIF du démon sous ingress='0' (plus
  jamais d'attache, ni boot, ni check_devices, ni restart). Avant le fix,
  chaque restart ré-attachait (ids 147→160→92...). Status qosify
  egress=true/ingress=false = désormais COHÉRENT avec la réalité tc
  (l'incohérence structurelle du bug est éliminée). **GARDE rc.local
  RETIRÉE le 06/09** (décision Christophe Q2 : elle n'a plus rien à
  supprimer) — backup /etc/rc.local.bak-20260906-pre-guard-removal,
  0 référence pref 272 restante, syntaxe OK, blocs rtt-obs + cake-ctrl
  intacts. Checklist post-flash r40979 TOUTE VERTE (pref 272 ingress
  absent + 273-276 présents, egress qosify_egress_eth + rtt intacts,
  cake_mq unlimited, flow_offloading_hw=1, rtt-obs/cake-ctrl/qosify-dyn
  auto-repartis, Option B down). Détail : resume_session §SESSION 06/09
  (2e partie + 5e partie).
- **11/09/2026 — GARDE DE CARDINALITÉ SUR LA BOUCLE BQL eth1 (rc.local
  L105-110, appliqué LIVE, AUCUN commit/CI)** : la boucle
  `for q in /sys/class/net/eth1/queues/tx-*/byte_queue_limits/limit_max`
  écrivait 65536 puis loggait `(16 queues)` **en dur**. Or ce glob ne peut
  matcher que les files RÉELLEMENT actives : l'ensemble des kobjects
  `queues/tx-N` suit `real_num_tx_queues` (`net/core/net-sysfs.c:2042`
  `netdev_queue_update_kobjects()`, appelé avec `(0, real_num_tx_queues)` à
  l'enregistrement). Si `real_num_tx_queues < 16` au moment du glob, les
  files au-delà gardent le défaut noyau posé par `dql_init()` →
  `max_limit = DQL_MAX_LIMIT = 1 879 048 192`
  (`include/linux/dynamic_queue_limits.h:85`) au lieu de 65 536 → **BQL
  ~28 700× plus permissif, silencieusement**. FIX : comptage
  `bql_n=$(ls -d /sys/class/net/eth1/queues/tx-* | wc -l)`, log rendu
  VÉRIDIQUE (`($bql_n files TX)`) + `[ "$bql_n" -eq 16 ] || logger …
  ALERTE …`. État : appliqué, `sh -n` busybox OK, garde **prouvée à chaud**
  (`logread` → « BQL eth1 limit_max 65536 appliqué (16 files TX) », 0
  alerte), md5 `0accd592ffb1512aaf80a577d2169df2`, 132 lignes, perms
  644 root:root conservées. Backup `/etc/rc.local.bak-20260911-bqlguard`
  (⚠️ **PAS** dans `sysupgrade.conf` — seul `/etc/rc.local.bak` y est ; le
  fichier `/etc/rc.local` lui-même EST préservé). **AUCUN reboot** (règle
  19) → effectif au prochain boot. Rollback :
  `cp -p /etc/rc.local.bak-20260911-bqlguard /etc/rc.local`.
- **11/09/2026 — COMPAT BQL × `ethtool -L` (analyse source, lecture seule,
  en réponse à une question de Christophe)** : aucun conflit, mais
  dépendance d'ORDRE stricte. `ethtool -L eth1 tx N` → `mtk_set_channels`
  (999-9925) → `netif_set_real_num_tx_queues()` (`net/core/dev.c:3169`) ;
  **early-return 0 si `N == real_num_tx_queues`** (donc L23 `tx 16` est un
  no-op : le driver alloue déjà 16 via 795-04 +
  `alloc_etherdev_mqs(…, txqs, rxqs)`, et `dev.c:11964` pose
  `real_num_tx_queues = txqs`). `netif_set_real_num_tx_queues` ne touche
  **JAMAIS** `dql` ; et `dql_reset()`
  (`lib/dynamic_queue_limits.c:190`) ne réinitialise pas `max_limit` → **un
  aller-retour 16→4→16 conserve les 65 536**. `dql_init` couvre les 16 files
  dès l'enregistrement (`netdev_for_each_tx_queue` itère `num_tx_queues`,
  `include/linux/netdevice.h:2655`), indépendamment de `real_*`. En
  DESCENTE seulement : `qdisc_reset_all_tx_gt()` +
  `netif_reset_xps_queues_gt()` → **c'est le mécanisme du « `tx 1` casse
  cake_mq »** (uplink +31 ms, 11/09), PAS un effet BQL. Trois couches
  indépendantes et composables indexées sur le même N : `qdma_tx_rate`
  (registre HW `qtx_sch[N].MAX_RATE`) / BQL (`dql.max_limit`) / XPS
  (`xps_cpus`) — **`ethtool -L eth1 tx N` est leur bouton de cardinalité
  commun**. ⚠️ Le libellé `tx 4` des docs du 10/09
  (`ETAT_LATENCE_WIFI_2026-09-10.md`, `QUESTION_PESA_2026-09-10.md`) est
  PÉRIMÉ.

## sysctl.conf reconstituté (04/09) — conffile base-files, PAS rc.local
- **Cause** : /etc/sysctl.conf écrasé au sysupgrade (contenu ROM header seul).
  C'est un conffile base-files (Makefile:72) → survit NORMALEMENT au
  keep-settings ; /etc/sysctl.d/ N'EST PAS préservé (avertissement du header
  ROM lui-même). Backup routeur : sysctl.conf.bak-20260903.
- **Reconstitution appliquée + vérifiée live 04/09 (`sysctl -p`)** :
  `net.core.default_qdisc=fq`, `net.core.netdev_budget=1000`,
  `net.core.netdev_max_backlog=5000`, `net.netfilter.nf_conntrack_tcp_be_liberal=1`
  (était à 0), `send_redirects=0` + `accept_redirects=0` (all+default),
  `rp_filter=1` (all+default). `net.ipv4.tcp_congestion_control=bbr` posé PUIS
  RETIRÉ le même jour (vrai doublon) → 10 clés finales.
- **Découvertes repo** : BBRv3 ≠ défaut kernel (`CONFIG_DEFAULT_TCP_CONG="cubic"`)
  → module `kmod-tcp-bbr` (patches pending-6.18/010-bbr3-0015/0016, AutoProbe)
  qui installe /etc/sysctl.d/12-tcp-bbr.conf ; `sch_fq` = module `kmod-sched`
  (NET_SCH_FQ absent de la config kernel de base).
- **MÉCANISME BBRv3 VÉRIFIÉ 04/09** : l'autoload `/etc/modules.d/tcp-bbr`
  (kmod-tcp-bbr AutoProbe) charge tcp_bbr au S10 (kmodloader) → 12-tcp-bbr.conf
  appliqué au S11 pose `cc=bbr` à chaque boot. rc.local `modprobe tcp_bbr`
  (S99) = redondance inoffensive (filet, no-op si déjà chargé). La ligne
  sysctl.conf serait un doublon de 12-tcp-bbr.conf (même valeur, même S11) →
  RETIRÉE 04/09 (sed, `grep -c tcp_congestion /etc/sysctl.conf` = 0).
- **Vérif post-fix 04/09 (`sysupgrade -l`)** : /etc/sysctl.conf de retour dans
  le manifeste de backup → survivra au prochain flash. Cause de la perte
  confirmée : header = identique au défaut du paquet → apk ne le flague plus
  « modifié » → exclu du backup. AUCUNE autre config touchée : ImmortalWrt
  sauve tout /etc/config/ en bloc + les customs hors config sont dans
  sysupgrade.conf (rc.local, hairpin, qosify-dyn-backup, hotplug.d) ;
  /etc/sysctl.d/ non préservé mais 100 % fichiers paquets re-générés à chaque
  flash. Valeurs live garde-fou vérifiées : flow_offloading_hw=1, qosify
  diffserv8/egress=1/ingress=0, radio1 HE160, interworking=1, qos_map_set.
- **Nuances** : `default_qdisc=fq` latent (ne s'applique qu'aux netdevs créés
  après S11 ; eth1=cake_mq, eth0=fq_codel déjà gérés explicitement).
  `rp_filter=1` VALIDÉ 04/09 (soft path Option B y passe ; fast path PPE/XDP
  bypass). Preuves (2 mesures, règle 17) : sysctl = 1 sur TOUTES les
  interfaces (all + default + chaque netdev) ; compteurs accept des règles
  d'exclusion vidéo Option B (forward, avant `flow add @ft`) qui
  s'incrémentent dans les 2 sens v4 + v6 — RPF court au route lookup
  PRE_ROUTING, avant le hook forward → ces paquets du soft path ont survécu.
  Rollback en réserve : `sysctl -w net.ipv4.conf.all.rp_filter=0`.
- **Écartés (justifiés)** : buffers TCP (BDP ~4,3 MB max aux débits mesurés <
  auto-tuning 6 MB), nf_conntrack_max (auto 62976, count 374 = pas de pression),
  tcp_ecn/slow_start/log_martians (gains endpoint / bruit logread).
- sysctl.d routeur actuel : 10-default.conf (ROM base-files), 11-br-netfilter.conf
  + 11-nf-conntrack.conf + 50-dnsproxy.conf (feeds, absents de l'arbre),
  12-tcp-bbr.conf. init.d/sysctl applique sysctl.d PUIS sysctl.conf (ce dernier
  gagne sur tout doublon).

## 17/09/2026 — sysctl sockets LOCALEs : posés puis TOUS REVERTÉS le même jour (GO Christophe, sans mesure)
- **Cible** : les sockets **terminées sur le routeur** — les seules que ces clés
  touchent (un flux forwardé n'est jamais un point TCP). Décision de Christophe du
  17/09 : « applique les changements sur les candidats », **sans chiffrage**
  (l'A/B proposé a été refusé).
- **État FINAL — AUCUNE clé en place** : les 4 candidats examinés sont **tous revenus à leur
  défaut** (les 3 valeurs live relues **après le reboot** = `1` / `4294967295` / `0`).
  ⚠️ **Le fichier live n'est PAS l'original de 31 l.** : après ma restauration (`a3f3e065…`),
  **Christophe a posé SA propre version** le 17/09 à 02:52 — **42 l.**, 1628 o, sha256
  `0099e721ce71133f81637598650b7f431824156ad42bf61ee39af30038d5c9ed` — et **a redémarré** le
  routeur (~02:56) pour l'appliquer. Diff vs l'original, **établi sur deux relevés croisés**
  (le `sysctl -p` de l'original **et** la lecture intégrale de sa version) : **identiques
  sauf `rp_filter`**, passé de `1` (all+default) à **`0`** sur all+default **et** sur **11
  interfaces nommées** (eth0, eth1, br-lan, lan1-5, lo, phy0-ap0, phy1-ap0) — **son choix
  délibéré** (« Reverse path filter desactive sur toutes les interfaces »), **à ne pas
  « corriger »** (cf. mémoire `feedback_choix_delibere_pas_anomalie`).
  `tcp_limit_output_bytes` **jamais touché** (déjà 4 Mo ≈ 3× le BDP d'uplink).
- **Chronologie — 3 poses, puis 2 reverts** (même soirée) :
  - 1er temps : `tcp_slow_start_after_idle=0` + `tcp_notsent_lowat=131072`.
  - 2e temps, **sur demande expresse de Christophe** (`ajoute tcp_mtu_probing=2`) :
    `tcp_mtu_probing=2` — je l'avais **écarté** faute de trou PMTU constaté ⇒
    **choix assumé, non mesuré**.
  - 3e temps, **sur sa demande** (`net.ipv4.tcp_notsent_lowat revert`) : **REVERT** de
    `tcp_notsent_lowat` (bloc dédié ci-dessous).
  - 4e temps, **sur sa demande** (`revert tout`) : **REVERT TOTAL** des deux clés
    restantes ⇒ le fichier revient à son état d'origine (bloc dédié ci-dessous).
  Chaque pose a été appliquée par `sysctl -e -p /etc/sysctl.conf` (**rc=0**) et relue
  **2×** (`sysctl` **et** `/proc/sys/...` en direct — règle 17) ; **13 clés
  préexistantes non dérivées** (contrôle au même relevé).
- **🔁 REVERT TOTAL (17/09, sur demande de Christophe — « revert tout »)** — les deux clés
  subsistantes retirées, **et** les 3 valeurs live reposées aux **défauts noyau** :
  1. Sauvegarde de l'état d'avant-revert ⇒ `/etc/sysctl.conf.bak-20260917-revert`
     (1563 o, **37 l**, sha256 `3f101dba…`) — **seule** archive du régime à 2 clés.
  2. **Intégrité des 3 `.bak` vérifiée AVANT d'écraser** (sha256 relus, tous conformes)
     puis restauration de l'original : `cp /etc/sysctl.conf.bak-20260917 /etc/sysctl.conf`
     ⇒ **31 l**, sha256 `a3f3e065…` = **byte-identique** (`grep -c` des 3 clés = **0**).
     ⚠️ État tenu ~20 min : **Christophe a ensuite posé sa propre version** (cf. État FINAL).
  3. Valeurs live reposées : `net.ipv4.tcp_mtu_probing=0`,
     `net.ipv4.tcp_slow_start_after_idle=1`, `net.ipv4.tcp_notsent_lowat=4294967295`.
     ⚠️ **Indispensable** : restaurer le fichier **ne repose aucune valeur live** — même
     mécanique que le revert de `notsent_lowat` (`sysctl -p` n'annule pas une clé absente
     du fichier). Défauts établis **dans la source**, jamais supposés :
     `slow_start_after_idle=1` **en dur** (`tcp_ipv4.c:3624`, « By default, RFC2861
     behavior ») ; `mtu_probing=0` par **absence d'initialisation** — le champ n'est
     **écrit nulle part** dans `net/ipv4/` (seulement **lu** par `tcp_output.c:1988` et
     `tcp_timer.c:171`, **exposé** par `sysctl_net_ipv4.c:888`) ⇒ `netns_ipv4` étant
     `kzalloc`é, le défaut **est** `0` ; `notsent_lowat=UINT_MAX` (`tcp_ipv4.c:3611`).
  4. Non-dérive : `sysctl -e -p /etc/sysctl.conf` re-applique au même appel les **11 clés
     d'origine** (relevé) ; les 3 valeurs relues **2×** (`sysctl` **et** `/proc/sys/…`)
     = `1` / `4294967295` / `0`.
  ⇒ **Plus aucun réglage de socket locale sur la boîte** ; au boot, le fichier n'applique
  que ses 11 clés historiques.
- **🔁 REVERT de `net.ipv4.tcp_notsent_lowat` (17/09, sur demande de Christophe)** :
  ligne **supprimée** du fichier (`sed -i /^net\.ipv4\.tcp_notsent_lowat=/d`,
  `grep -c` = **0**) **ET** valeur live **restaurée à `4294967295`** — ⚠️ **les deux
  étapes sont nécessaires** : `sysctl -p` **n'annule pas** une clé retirée du fichier,
  il la laisse à sa valeur courante. La valeur restaurée est **le défaut noyau**,
  établi dans la source (`net/ipv4/tcp_ipv4.c:3611` :
  `sysctl_tcp_notsent_lowat = UINT_MAX`), **pas supposé**. Confirmé par **2 sources**
  (`sysctl` + `/proc` = `4294967295`). ⇒ Au boot suivant, `init.d/sysctl` n'applique
  plus rien sur cette clé et le défaut `UINT_MAX` s'applique de lui-même : **fichier
  et boot sont cohérents**.
- **⛔ 04/09 → 17/09 : verdict RENVERSÉ sur `slow_start`.** La note « Écartés » de la
  section ci-dessus le classait en « gains endpoint », donc *hors sujet* tant que la
  cible était le débit **forwardé**. C'est la **cible qui a changé** (17/09 : les
  sockets **du routeur**), **pas l'analyse** ⇒ les deux affirmations sont justes.
  ⚠️ Ne pas lire cette ligne comme une contradiction rétroactive. **Et depuis le
  « revert tout » du 17/09, aucune des deux clés n'est posée** ⇒ le verdict « écarté » du
  04/09 redevient **l'état de fait** : l'aller-retour n'aura laissé que l'analyse.
- **Non appliqué** : `tcp_limit_output_bytes` — déjà `4194304` (4 Mo) ≈ **3× le BDP**
  d'uplink (900 Mbps @ 12 ms = 1,35 Mo) ⇒ rien à gagner.
- **🔎 Effet EXACT de `tcp_mtu_probing` (lu dans la source le 17/09)** — les trois valeurs
  ne font pas la même chose :
  - `=0` : sonde **désactivée**.
  - `=1` : `icsk_mtup.enabled` reste **faux** à l'ouverture
    (`tcp_output.c:1988` : `enabled = sysctl > 1`) ; la sonde ne s'arme qu'**après**
    détection d'un blackhole, dans `tcp_mtu_probing()` (`tcp_timer.c:173-176`, sur
    expiration du RTO) ⇒ branche « black hole detection ».
  - `=2` : `enabled` est **vrai dès l'ouverture** de chaque connexion ⇒ la garde de
    `tcp_mtu_probe()` (`tcp_output.c:2641`) n'exige plus que `TCP_CA_Open` +
    `cwnd ≥ 11` + pas de SACK ⇒ la **recherche binaire montante**, entre
    `tcp_base_mss` (1024 ici, `tcp_timer.c:179`) et le `mss_clamp` du pair, s'arme sur
    **toute connexion saine**. `search_high` reste **borné par le `mss_clamp`**
    (`tcp_output.c:1990`) ⇒ impossible d'inventer un MSS supérieur à celui annoncé.
  - ⚠️ **Aucune interaction défavorable avec BBRv3 trouvée** : `bbr_rate_bytes_per_sec`
    (`tcp_bbr.c:415-417`) n'utilise `mss_cache` que comme **facteur d'échelle
    auto-cohérent** (segs × mss = octets) ⇒ un changement de MSS en cours de flux
    déplace le débit calculé **linéairement et correctement**.
- **Mécanique durable** : `/etc/sysctl.conf` est dans
  `keep.d/base-files-essential:10` ⇒ **survit au flash keep-settings** (ni rebuild ni
  CI) ; `init.d/sysctl` (`START=11`) applique `/etc/sysctl.d/*` **PUIS**
  `/etc/sysctl.conf` ⇒ ce dernier **gagne** sur tout doublon. Aucun
  `/etc/sysctl.d/*.conf` ne porte ces clés (vérifié) ⇒ **aucun conflit**. Le
  hotplug `net/00-sysctl` ne les ramasse pas (son `sed` exige `.DEVIP.`).
  ⚠️ Le fichier homonyme du **repo** (`package/base-files/files/etc/sysctl.conf`) ne
  contient **que des commentaires** : les réglages vivent **uniquement dans le live**,
  et comme le fichier est en `keep.d` un edit repo y serait **écrasé** au flash
  keep-settings.
- **Backups (règle 20) — quatre états successifs, tous conservés** :
  - `/etc/sysctl.conf.bak-20260917` : **avant tout** (1376 o, **31 l**,
    sha256 `a3f3e0655e5ccb57b9dae25667c12ecd0d0818e6af1aea7997d8d9187ab2905f`) ⇒
    **l'original**, et donc **l'état de référence aujourd'hui**.
  - `/etc/sysctl.conf.bak-20260917-mtu` : après les 2 premières clés (1506 o, **35 l**,
    sha256 `12308c5d76b08b754e3ac30280a61f9b96ce2ca056462039413ed78c30b6e94b`).
  - `/etc/sysctl.conf.bak-20260917-notsent` : **avant le 1er revert** (1597 o, **38 l**,
    sha256 `6f1512426d06fe2bb674063addcd8074b48935e567638876009e76ad6b1aa36d`).
  - `/etc/sysctl.conf.bak-20260917-revert` : **avant le revert total** (1563 o, **37 l**,
    sha256 `3f101dba31c4f1375cc5fd92ae0ce4aafd5aa9eb997031f44721563bf3b7002c`) ⇒ repose
    le régime à 2 clés si Christophe le redemandait un jour.
  Tous vérifiés **iso** (sha256 relevés avant et après), et les **3 premiers relus avant**
  la restauration. ⇒ **Rollback = `cp /etc/sysctl.conf.bak-<état> /etc/sysctl.conf`, puis
  `sysctl -w` de chaque clé** — les deux sont nécessaires : le fichier seul ne change
  aucune valeur live.
  ⚠️ **Le fichier live étant désormais la version de Christophe** (42 l., `0099e721…`), ces
  `.bak` ne sont plus un « rollback du live » mais **l'archive des états du 17/09** — dont
  `sysctl.conf.bak-20260917` = **l'original de 31 l.** (`a3f3e065…`) et
  `.bak-20260917-revert` = le régime à 2 clés.
  ⚠️ Ces `.bak` **ne survivront pas à un flash** (`keep.d` ne liste que
  `/etc/sysctl.conf` **exact**) — c'est ce document qui fait foi.
- **🔎 Fait durable (17/09) — `tcp_adv_win_scale` est OBSOLETE en 6.18** :
  `include/net/netns/ipv4.h:214` le déclare `/* obsolete */` — il reste **exposé** dans
  la table sysctl (`sysctl_net_ipv4.c:1300`, défaut `1` posé par `tcp_ipv4.c:3629`)
  mais **aucun chemin du datapath ne le lit**. La fenêtre annoncée vient de
  `tcp_win_from_space()` = `space × tp->scaling_ratio >> 8`
  (`include/net/tcp.h:1691-1701`), `scaling_ratio` initialisé à
  `TCP_DEFAULT_SCALING_RATIO` = 128 (« 50 % d'overhead supposé », `tcp.h:1720`) **puis
  re-mesuré en continu** sur `skb->len / skb->truesize` (`net/ipv4/tcp_input.c:246-249`)
  ⇒ sur du bulk en gros paquets GRO il tend vers ~240/256, donc **la fenêtre tend vers le
  buffer entier, pas la moitié**. ⛔ Le conseil classique « mets `tcp_adv_win_scale=2` »
  **ne fait rien ici**. Le plafond réel est `tcp_rmem[2]` (7 958 848), lu en
  `tcp_input.c:919` (`cap = sysctl_tcp_rmem[2]`, fin de `tcp_rcvbuf_grow`). À
  877 Mbps / 12 ms le besoin est de **1,32 Mo** ⇒ **×5,6 de marge** : ce n'est pas lui
  qui serre. (Cohérent avec le « buffers TCP » déjà écarté le 04/09.)

## `/etc/firewall.user` — Full Cone UDP dynamique pour tout le LAN (16/09/2026)

> 🔴 **CORRECTION LIVE 22/12/2026** : `firewall.@defaults[0].fullcone='1'` est actif (case LuCI-app-firewall
> cochée), `nft_fullcone` est chargé (`lsmod`, refcount 2) et fw4 émet les règles natives
> `meta nfproto ipv4 fullcone` dans `dstnat_wan` et `srcnat_wan`. Le bloc `fc_map` reste présent
> en parallèle (map 17 entrées, 4 règles). ⇒ PÉRIME « absence du module fullcone », « module dormant »
> et « fullcone UCI = 0/absent » (rapport de mission du 22/12 basé sur ces docs périmées).

> Bloc rapatrié ici depuis `CLAUDE.md` le **18/09/2026** (dégrossissage, règle 21) : c'est
> le seul contenu de ce fichier qui n'était documenté **nulle part** dans `.claude/docs/`.

Fichier **fourni par le paquet `firewall`** (template livré = commentaires seuls), **dans
`/etc/sysupgrade.conf`**, **sourcé par fw4 à chaque (re)start** ⇒ durable.

**Le montage** (map `fc_map`, `flags dynamic,timeout`, `timeout 5m`) :
```
nft add map inet fw4 fc_map '{ type inet_service : ipv4_addr ; flags dynamic,timeout ; timeout 5m ; size 65535 ; }'
nft insert rule inet fw4 forward     iifname "br-lan" oifname "eth1" meta l4proto udp update @fc_map '{ udp sport : ip saddr }'
nft insert rule inet fw4 forward_wan iifname "eth1" ct status dnat meta l4proto udp accept
nft add    rule inet fw4 dstnat      iif "eth1" meta l4proto udp dnat ip to udp dport map @fc_map
```
Un hôte du LAN sort en UDP sur le port P ⇒ `P : son IP` entre dans la map ⇒ tout entrant sur
P, **de n'importe quelle source**, est redirigé vers cet hôte. `masq=0` et l'absence du
module fullcone sont **intacts** (choix de Christophe). L'entrant est posé en `nft add` donc
**après** `jump upnp_prerouting` ⇒ un mapping UPnP explicite **prime**.

⚠️ **LA LEÇON — le DNAT et l'accept sont une PAIRE, pour les ports de la MAP.** Cette config
fw4 n'a **aucun `ct status dnat` accept** : sans la 3ᵉ règle, un port DNATé par la map
retombe jusqu'à `jump handle_reject` et est **rejeté** (prouvé le 16/09 : le verdict STUN ne
bascule qu'après l'ajout de l'accept). **Toujours poser les deux.**

🔴 **Le port forwarding UPnP, lui, n'a JAMAIS été cassé.** La conclusion « `upnp_forward` vide
⇒ le 3074 n'est jamais délivré » était **fausse** : `drop_to_wan` est qualifié `oifname
"eth1"` ⇒ il ne droppe que ce qui **sort** vers le WAN ; un entrant DNATé vers le LAN
(`oifname br-lan`) **ne le matche pas**, la chaîne retombe sans verdict, et `forward` atteint
`jump upnp_forward` (#296) où **miniupnpd installe lui-même la paire** DNAT+accept.
⚠️ **Piège de méthode** : un relevé **unique** de `upnp_forward` peut le prendre **vide au
milieu d'un rafraîchissement miniupnpd** — ne jamais conclure dessus (règle 17).

**Limites structurelles (présentées et acceptées) :**
- **La clé est le PORT SEUL** : une map ne retient qu'**une** IP par port ⇒ deux hôtes du LAN
  sortant en UDP sur le même port local se recouvrent (le second écrase l'entrée du premier
  jusqu'à l'expiration à 5 min) ; le masquerade remappant les collisions, la clé ne reflète
  alors plus le port public réel. Non contournable avec une simple map (la clé ne peut être
  que ce que le paquet entrant porte : `dport`).
- **UDP seulement** : l'accept générique ne couvre pas TCP ⇒ un forward **TCP** (UPnP compris)
  reste droppé dans `forward_wan`. **Constaté, question posée, aucun correctif appliqué.**
- La table n'est rafraîchie qu'à la **(re)création du flux** : en HW offload le PPE rend les
  paquets suivants sans repasser par nftables. D'où le `timeout 5m` (montable à 30 min).
- Exige la **conservation du port de bout en bout** (client → routeur → Freebox) : prouvée ici.
- ⛔ **Ne marche pas en restreignant `dport 3478`** : 3478 est le port du **serveur** (donc
  `sport` sur l'entrant) ; le paquet tiers revient sur le port **éphémère** du client — c'est
  précisément pourquoi la table dynamique est nécessaire.

**Historique** : la 1ʳᵉ version (16/09) était un **set** `fc_udp` scopé **`192.168.8.228`**
(clé = port seul, `dnat ip to 192.168.8.228`), **retirée le même jour** à la généralisation
en map (les deux mécanismes n'ont pas été laissés cohabiter). Preuves live : `fc_udp` portait
**47 entrées** avant bascule ; `fc_map` apprend **plusieurs hôtes** (`.228` **et** `.148`) ;
`upnp_forward` toujours **vide** et `/etc/config/firewall` porte **0 `redirect`**.

🔎 **Xbox `.120` — « NAT strict » = le PORT 3074, pas la DMZ ni UPnP** : `miniupnpd 2.3.9`
répondait `NewExternalIPAddress = 82.65.116.152` (STUN OK), la console interrogeait bien
l'IGD, le flux **Teredo** était **délivré** (7/7 paquets, un flux HW_OFFLOAD), et **la console
fonctionne sans UPnP sur le port 52004** (constat de Christophe) ⇒ **sa DMZ suffisait**,
`fc_map` est le délivreur, **UPnP inutile** pour cette console. Le *pourquoi* du 3074 (session
NAT Freebox qui prime ? cas particulier Free ?) reste **non tranché — non rouvert, sans
impact** ; ⛔ **ne pas le présenter comme une anomalie**.

⇒ Narratif complet, bornes et méthode : mémoire `project-fullcone-dynamique-nft`.

### Contenu du fichier : TTL/hoplimit + connlimit

> ⛔ **PÉRIME le 09/12/2026** — relevé live : `/etc/firewall.user` ne contient **plus** le bloc
> TTL/hoplimit (retiré volontairement par Christophe) ; il porte `my_connlimit` + le bloc Full
> Cone `fc_map`. `mangle_forward` ne contient plus que le clamp MSS
> (`maxseg size set rt mtu`). Le texte ci-dessous décrit l'état antérieur (18/09), conservé
> comme historique.

> Bloc rapatrié ici depuis `CLAUDE.md` le **18/09/2026** (dégrossissage, règle 21) : comme
> le Full Cone, il n'était documenté **nulle part** dans `.claude/docs/`.

Le **même fichier** porte deux autres choses : `mangle_forward oifname "eth1"` réécrit le
**TTL à 65** (v4) et le **hoplimit à 65** (v6, hors ICMPv6), plus un set **`my_connlimit`**
et un **`reject`** sur `ct count over 2000`.

⚠️ **Limitation PROUVÉE** : ces règles vivent dans `mangle_forward` (`hook forward priority
mangle` = −150) ⇒ **chemin lent seulement** ; un flux offloadé est rendu `NF_STOLEN`
(`nf_flow_table_ip.c`) ⇒ **le TTL / hoplimit n'est PAS réécrit sur les paquets offloadés**
(seuls les 1ers du flux le reçoivent) — **vrai pour les DEUX familles**, donc **pas**
l'asymétrie cherchée.

**Backups règle 20** : `.bak-20260916` (avant le 1er bloc Full Cone) puis `.bak-20260916-map`
(avant la généralisation en map) ; ⚠️ le `.bak-20260915` **a disparu au flash r41005** (ce
fichier n'est pas dans `sysupgrade.conf`).

## DNS
- 🔴 ÉTAT 01/10/2026 — **dnsproxy DÉSACTIVÉ** (`S90dnsproxy` retiré, `/etc/config/dnsproxy`
  intact pour rollback) ; **dnscrypt-proxy2** (DoH statique ; filtrage `[blocked_names]`
  `blocked_names_file = '/etc/dnscrypt-proxy2/hagezi-pro-onlydomains.txt'`) écoute
  **`127.0.0.1:5453` + `[::1]:5453`** ; **dnsmasq → `127.0.0.1#5453` `::1#5453`**
  (`cachesize=0`, `noresolv=1`). ⚠️ **Le cache est DANS dnscrypt-proxy** (`cache = true`,
  `cache_size 4096`, `cache_min_ttl 2400`, `cache_max_ttl 86400`, `cache_neg_min_ttl 60`,
  `cache_neg_max_ttl 600`) — dnsmasq reste à `cachesize=0` ; **DNSSEC non activé** ;
  `[query_log]` présent (relevé live 01/10). Paquet dans **l'image** (`build.yml`) **et dans**
  `/etc/persistent-packages.list` (secours) ; le toml est **conffile** ⇒ survit au flash
  keep-settings. Pas de DoQ (dnscrypt-proxy ne le fait pas — DNSCrypt/dnscrypt-proxy#2499).
- (Historique) dnsproxy DoQ : AdGuard non filtré (quic://94.140.14.15:853 +
  quic://94.140.15.16:853, changé 04/09, Quad9 avant), bootstrap 94.140.14.140:53 +
  1.1.1.1:53 ; écoutait 0.0.0.0:5335.
- Split-DNS Freebox + PTR local IPv6 WAN (immortalwrt.wan6.lan)
- dnsmasq log-queries=extra ACTIF EN PERMANENCE (nécessaire pour
  qosify-dyn, plus temporaire)



---

- GOTCHA scp retenu : sftp-server ABSENT sur le routeur → scp -O
  (protocole SCP legacy dropbear), pas scp standard.

## 19/09/2026 — retrait LIVE du hotplug `net/50-fw4-bridge-reload` (garde inerte)

**Rôle** : hotplug livré par **l'image** (arbre du repo :
`target/linux/mediatek/filogic/base-files/etc/hotplug.d/net/50-fw4-bridge-reload`,
commit `7c1e28453d` du 07/07) ; porté du **même travail amont que notre série `675-*`**
(bridge flow offload), byte-identique à l'amont `c33c99717d`. Sur événement netdev
`add`, il recharge fw4 pour que le flowtable bridge (`fb`) attrape l'interface AP qui
vient d'apparaître.

**Pourquoi sa garde est inerte ICI** : il teste `nft list flowtable bridge fw4 fb |
grep -qw "<DEVICENAME>"` avec `DEVICENAME` ∈ `phy*-ap*|ap-mld*` — or notre `fb` liste
**`br-lan`**, pas ses ports (notre patch fw4 `002-add-bridge-flowtable-support.patch`
est **en avance** sur la variante amont pour laquelle la garde a été écrite). Le `grep`
échoue donc toujours, la garde est **traversée**, et `/etc/init.d/firewall reload` part
**à chaque création d'AP** — pour rien. Preuve live : `/var/lock/fw4-bridge-reload.lock`
existe, et il n'est créé qu'**après** la garde (dans la branche). Redondant de toute
façon : `iface/20-firewall` (image) recharge **déjà** fw4 sur les événements d'interface.

**Action (live, autorisée)** : déplacé de `/etc/hotplug.d/net/` vers
`/root/retrait-50-fw4-bridge-reload-20260919/50-fw4-bridge-reload`
(328 o, sha256 `5606004ee7420605daf08e4de47cb0137b3611859b673edad069007aea616ed7`,
**identique avant/après**) + copie locale `~/retrait-50-fw4-bridge-reload-20260919/`
(même empreinte). Seul `net/00-sysctl` reste dans le dossier.
⚠️ Le **1er** emplacement (`/root/retrait-fw4-bridge-reload-20260919/`, 09:07) a été
**emporté par le flash** `r41017` — les `/root/retrait-*` ne sont pas dans
`sysupgrade.conf` et l'overlay est reconstruit ; le 2ᵉ a été refait **après** ce flash,
empreinte revérifiée **avant** le `rm`. ⇒ **deux copies locales identiques existent**,
**une seule à garder** (règle 20).

⚠️ **Déplacé, PAS renommé, PAS `chmod -x`** : `/sbin/hotplug-call` fait
`for script in $(ls /etc/hotplug.d/$1/*); do ( . $script ); done` ⇒ il **source tous**
les fichiers du dossier, **sans condition de nom ni de bit exécutable** ⇒ seul le
**retrait hors du dossier** neutralise (cf. règle 20, piège du `.bak`).

**État après coup** : `grep -rl fw4-bridge-reload /etc/` → **aucun** résultat ; absent de
`/etc/sysupgrade.conf`. `/var/lock/fw4-bridge-reload.lock` (0 o, 08:43) **laissé en
place** — zone volatile, inerte.

🔎 **Retrait prouvé dans l'overlay** : `/overlay/upper/etc/hotplug.d/net/50-fw4-bridge-reload`
est un **whiteout** (`c--------- 0, 0`) ⇒ le fichier est bien escamoté côté `upper` et le
retrait **survit au reboot** (mais pas au flash, cf. ci-dessous). C'est la preuve à
opposer au « il est revenu » — `rm` sur un fichier de **baserom** ne supprime pas la
basure, il **crée** cette entrée.

⚠️ **Non durable AU NIVEAU ROUTEUR** : le fichier appartient à **l'image** ⇒ un flash le
réinstalle (même scénario que `13-mqprio` en juillet). **Vérifié le 19/09** : le flash
`r41017-da43c35da4` a bien **ramené** le fichier, annulant le `mv` du matin — d'où le
second retrait, fait « pour de bon » côté repo.

✅ **DURABLE PAR LE REPO — FAIT le 19/09** : commit **`8eed714c31`** (« mediatek: drop the
fw4 bridge reload hotplug »), **1 fichier, 19 suppressions** — retire
`target/linux/mediatek/filogic/base-files/etc/hotplug.d/net/50-fw4-bridge-reload`.
Aucun `Makefile` ne le nomme (`grep -rn` → 0) : `base-files` l'installe par la **copie
d'arbre** du target filogic ⇒ supprimer le fichier suffit, rien d'autre à toucher.
✅ **POUSSÉ le 19/09** (`da43c35da4..8eed714c31`) — ⚠️ **NON COMPILÉ, NON FLASHÉ** ⇒ le
retrait ne devient définitif qu'après **CI puis flash** (règles 3 et 19). Tant que ce n'est
pas fait, chaque flash le ramène.

**Rollback** — routeur (immédiat) : `mv /root/retrait-50-fw4-bridge-reload-20260919/50-fw4-bridge-reload /etc/hotplug.d/net/`
⚠️ Un **reboot ne le restaure PAS** (`/etc` est sur l'overlay) — seul ce `mv` ou un flash
le ramène. Repo : `git revert 8eed714c31`.

🔴 **PÉRIMÉ le 22/09/2026 — ne plus retirer ce fichier.** La section ci-dessus décrit le
retrait de la version **maison** (`base-files` mediatek), qui était effectivement inerte.
Depuis le flash de `55825c2e3b`, un homonyme **revient, livré par le paquet `firewall4`**
(patch `003`, portage amont `6daa7bbe`) : **autre paquet, autre contenu, et surtout une garde
VIVANTE** — elle testait `nft list flowtable bridge fw4 fb | grep -qw "$DEVICENAME"` or notre
`fb` ne listait que `br-lan`, il liste désormais **ses ports membres** ⇒ la garde peut
matcher. **Un retrait serait à la fois inutile (il revient à chaque flash) et nuisible.**
Ne pas « rejouer `8eed714c31` » sur ce fichier.

## 🔴 Bridge flow offload — réglage `firewall.@defaults[0]` (22/09/2026)

**Contexte** : le portage amont `6daa7bbe` (patch `003` du paquet `firewall4`) a introduit
dans fw4 deux options **nouvelles**, qui pilotent la flowtable `bridge fw4 fb` (**`br-lan`**
et ses ports) — distinctes de `flow_offloading` / `flow_offloading_hw`, qui pilotent `ft`
(`table inet fw4`, `devices = { br-lan, eth1 }`). **Toutes les deux sont GLOBALES à tous les
ports du bridge** : fw4 n'a **aucun** réglage par interface.

- `bridge_flow_offloading` — arme/désarme l'offload du bridge. **`0` ⇒ la table `fb`
  n'existe plus du tout** (le template émet `delete flowtable bridge fw4 fb`) et le LAN
  repasse intégralement par le chemin lent.
- `bridge_flow_offloading_hw` — pose `flags offload` sur `fb`, c'est-à-dire **HFO sur le
  bridge** ⇒ **sort du régime SFO de référence** (règle 6 : bascule explicite). Le portage
  est **auto-garde-fou** : il teste `nft_try_hw_offload(bridge_devs, 'bridge')` **avant**
  d'armer, et si le matériel ne suit pas il logue un avertissement et retombe en logiciel.
  🔴 **Depuis le `675-15` (image `r41030-bf7960b197`, 24/09) : cette option ne peut PLUS
  armer le HFO bridge.** Le noyau refuse la flowtable bridge en HFO
  (`nf_flow_bridge_offload_setup()` → `-EOPNOTSUPP`, `675-15` remplace `.setup` du
  `nf_flowtable_type` bridge) ; c'est **voulu** par l'amont — le contrôle MAC logiciel ne
  peut pas protéger des paquets déjà consommés par le matériel ⇒ le **bloc matériel n'est
  pas attaché**, `fb` **reste en logiciel** même avec `_hw='1'`. Le HFO **routé** (`ft`)
  n'est pas affecté.
  🔴 **Mais le HFO routé fait CONTOURNER `cake_mq`** — mesuré 06/10/2026 (flux 60 Mo ⇒ delta
  root eth1 = **0,18 Mo** ; bras témoin SFO : 60 Mo ⇒ 64 Mo) ⇒ **la chaîne DSCP `999-9933` et
  le shaping `cake_mq` sont mutuellement exclusifs sur les flux routés** : `999-9933` ne
  s'exécute qu'en HFO, et l'HFO évince le qdisc.
  🔴 **DÉCISION 07/10/2026 — le live passe en HFO et y reste** (`flow_offloading_hw='1'` ⇒ `ft`
  à flag ; conservé par Christophe) ⇒ **règle 6 mise à jour (référence = HFO)** et la **chaîne
  DSCP est donc VIVANTE** sur les flux routés. Il observe un bufferbloat **A** (879 ↓ / 430 ↑,
  +5/+7 ms) en HFO ⇒ la mesure « contourne `cake_mq` » et son ressenti **coexistent** (le test
  bufferbloat ne sature pas la ligne ⇒ non discriminant). Backup :
  `/etc/config/firewall.bak-20261007-hfo`.
  ⚠️ **Mais `flags offload` RESTE AFFICHÉ** — voir le relevé 27/09 ci-dessous : le drapeau
  est une **requête** (bit `NF_FLOWTABLE_HW_OFFLOAD` de `flowtable->flags`, posé par nft),
  que le refus du noyau **ne retire pas**. ⛔ **NE PAS lire `flags offload` sur `fb` comme
  « HFO bridge actif »** : sous `675-15`, c'est un **faux positif**. Le seul HFO réellement
  actif serait `ft` (routé), et il n'y en a pas (`ft` est sans flag).

**Héritage (comportement par défaut, sans rien poser)** : les deux options sont déclarées
**sans valeur par défaut** (`bridge_flow_offloading: [ "bool" ]`) et fw4.uc ajoute, juste
avant `this.state.defaults = defs` :
```ucode
if (defs.bridge_flow_offloading === null)     defs.bridge_flow_offloading    = defs.flow_offloading;
if (defs.bridge_flow_offloading_hw === null)  defs.bridge_flow_offloading_hw = defs.flow_offloading_hw;
```
⇒ **absentes de l'UCI = le bridge suit exactement eth1.** Sur cette machine
(`flow_offloading='1'`, `flow_offloading_hw` absente) l'état par défaut était donc **déjà**
SFO/bridge-ON. ⚠️ Poser `bridge_flow_offloading_hw='0'` **explicitement** **découple** le
bridge de `flow_offloading_hw` : si ce dernier passait un jour à `1`, le bridge ne suivrait
plus. ✅ **État live 24/09 au soir** : `'1'`/`'0'` ⇒ `fb` émise, en **SFO** (cf. ci-dessous).

**🔎 LuCI n'affiche PAS ces options** — ce n'est pas un défaut du portage : la page
« Général » ne lit pas le schéma `defaults` de fw4, elle déclare ses propres champs en dur
(« Software / Hardware flow offloading » ⇔ `flow_offloading` / `flow_offloading_hw`). Les
options `bridge_*` n'ont **aucun widget** ⇒ visibles seulement en UCI/SSH. Les exposer
demanderait un patch **`luci-app-firewall`** (jamais fait à ce jour).

### 🔴 ÉTAT LIVE 27/09/2026 (`r41038-7ac2105d61`, uptime 44 min) — offload **ARMÉ**, et le bridge porte `flags offload`

**Relevé SSH (2 sources : `uci` = config, `nft` = noyau), lecture seule :**
- `uci show firewall | grep -i offload` ⇒ **`flow_offloading='1'`** (`flow_offloading_hw`
  **ABSENTE**) + **`bridge_flow_offloading='1'`** + **`bridge_flow_offloading_hw='1'`.
- `nft list flowtables` ⇒ `table inet fw4 { flowtable ft { devices = { "br-lan", "eth1" } } }`
  **sans** `flags offload` (⇒ **SFO routé**, règle 6 tenue) **et**
  ```
  table bridge fw4 {
  	flowtable fb {
  		hook ingress priority filter
  		devices = { "lan1", "lan2", "lan3", "lan4", "lan5", "phy0-ap0", "phy1-ap0" }
  		flags offload
  		counter
  	}
  }
  ```
  ⇒ **`fb` PORTE `flags offload`** (7 ports, identiques à `ls /sys/class/net/br-lan/brif/`).

✅ **Décision de Christophe** (confirmé 27/09 : « *c'est moi* ») — ⛔ **ce n'est pas un écart,
ne pas « corriger », ne pas enquêter** (même statut que le §Surveillances de `CLAUDE.md`).

🔴 **MAIS ce `flags offload` n'est PAS du HFO bridge actif** — c'est le point que la version
24/09 de ce fichier avait prédit à l'envers. Le refus `675-15` (`nf_flow_bridge_offload_setup()`
→ `-EOPNOTSUPP`) empêche l'**attachement du bloc matériel**, mais il **ne retire pas** le
drapeau de **requête** : `nft` affiche `flowtable->flags`, qui contient toujours
`NF_FLOWTABLE_HW_OFFLOAD` dès lors que l'option `_hw` est vraie **et** que le probe du patch
`003` (`nft_try_hw_offload(bridge_devs, 'bridge')`) n'a pas rendu faux — ce qui est le cas
ici, sinon le template n'émettrait pas le flag. ⇒ **`fb` a un flag affiché sans liaison HW**
(mesure ci-dessous : **`fb` ne porte 0 octet**). ⛔ Le drapeau affiché n'est donc **pas** un
observable de HFO pour le bridge.

✅ **POINT OUVERT TRANCHÉ le 27/09 (mesure) — lecture (a) confirmée, et c'est `701`** :
`pending-6.18/701` (`701-netfilter-nf_tables-ignore-EOPNOTSUPP-on-flowtable-d.patch`, Fietkau)
pose, dans `nft_register_flowtable_ops()` (`nf_tables_api.c:8894`) :
`if (err < 0 && err != -EOPNOTSUPP) return err;` ⇒ **le refus `.setup` du `675-15` est AVALÉ**
et **ne remonte pas à `nft add`**. Test direct le 27/09 : `nft add flowtable bridge t675 …
flags offload` sur `lan1` ⇒ **exit 0**. ⇒ **la sonde `nft_try_hw_offload` du `003` réussit
toujours ⇒ son repli est INERTE** dès que `_hw='1'` en UCI. ⛔ **Corollaire de rédaction** :
« le noyau rejette proprement (`EOPNOTSUPP`) » est **FAUX sur ce fork** — `701` neutralise le
rejet côté nf_tables.

🔴 **MESURE DE TRAFIC 27/09 — `fb` N'A PORTÉ AUCUN OCTET** (corrige la lecture « `fb` reste
en logiciel ») : transfert **Chromebook `lan5` (192.168.8.219) → Pixel `phy1-ap0`** ⇒
conntrack **SANS** `[OFFLOAD]` **ni** `[HW_OFFLOAD]`, **58 Mo vus sur 1,22 Go**. Le trafic a
été pris par le **PPE** — `ppe0/bind` : **2 entrées BND IPv4 5T**, **805 848 pkt / 1,22 Go**,
**CPU 97 % idle** — donc **programmé hors flowtable** (ni `fb`, ni `ft`). ⇒ **`675-15` n'est
PAS sollicité** dans cet état, et le **fastpath bridge logiciel n'est pas exercé** non plus.
🔎 **Décodage `ib2`** (`DEST_PORT` v2, bits 12:9) : **LAN→WiFi = port 8** (WDMA0/WED),
**WiFi→LAN = port 1** (GDM1). ⚠️ **Le programmeur du PPE n'est PAS identifié** : aucune
flowtable, aucune règle `flower` visible sur `eth0`/`br-lan`/`lan5`/`phy1-ap0`. **Discriminant
restant : `bridger stop` + transfert.** (`bridger` est actif au boot, BPF `bridger_input` sur
tous les ports ; une règle `flower` L2 `skip_sw`/`in_hw` avait été vue — Chromebook WiFi →
`lan4` — avant bascule filaire.)

---

### ⛔ ÉTAT LIVE 24/09/2026 (soir) — `ft` ET `fb`, toutes deux en SFO *(PÉRIMÉ le 27/09)*

> ⛔ **Périmé** : la prédiction « `_hw='1'` ne produira PAS `flags offload` » a été
> **démentie** par le relevé 27/09 (§ci-dessus : `fb` porte le flag). Conservé pour trace.

`uci show firewall | grep -i offload` ⇒ **`bridge_flow_offloading='1'`** +
`bridge_flow_offloading_hw='0'` + **`flow_offloading='1'`** ; `nft list flowtables` ⇒
`table inet fw4 { flowtable ft { devices = { "br-lan", "eth1" } } }` **et**
`table bridge fw4 { flowtable fb { devices = { lan1..5, phy0-ap0, phy1-ap0 } } }` —
**les deux sans `flags offload`** ⇒ **SFO sur le routé ET sur le bridge**,
`flow_offloading_hw` **absente** (règle 6 tenue, les deux clauses).
✅ **`675-15` redevient observable** : `fb` existe, en logiciel, donc le patch gouverne
réellement le fastpath bridge.

🔄 **Historique de la journée — DEUX bascules, origine NON élucidée** :
1. post-flash (uptime 7 min) : `bridge_flow_offloading='0'` + `_hw='1'` ⇒ **`fb` supprimée**
   (`resolve_bridge_devices()` sort sur **liste vide** dès `!bridge_flow_offloading` —
   `patch 003`) ; `ft` intacte, SFO.
2. entre le matin et ~10:53 : **`flow_offloading` a DISPARU de l'UCI** ⇒ **`ft` absente**
   (fw4 n'émet aucune flowtable routée sans cette option), d'où le `table inet fw4 { }` vide
   constaté — et `bridge_flow_offloading` était repassé à `'1'`/`'0'`.
3. **il l'a reposée** : `uci set firewall.@defaults[0].flow_offloading='1'` + `uci commit
   firewall` + `fw4 reload` (backup **`/etc/config/firewall.bak-20260924`**) ⇒ état ci-dessus.

⚠️ **Si l'option disparaît à nouveau, en CHERCHER l'origine avant de la reposer** (question
posée, sans réponse à ce jour).

- **Couper l'offload bridge** : `uci set firewall.@defaults[0].bridge_flow_offloading='0'`
  ⇒ **`fb` disparaît entièrement** (et non « perd son `flags offload` »). ⚠️ Action datapath
  (règle 19).
- **Ré-armer l'offload routé** (`ft`) : `uci set firewall.@defaults[0].flow_offloading='1'`
  + `uci commit firewall` + **`fw4 reload`** (⚠️ action datapath, règle 19 — vide les entrées
  de flux). **Sans cette option : `ft` n'existe pas du tout.**
- ⛔ **`_hw='1'` PRODUIT quand même `flags offload`** sur `fb` (mesuré 27/09) — la version
  du 24/09 de ce fichier affirmait le contraire. Sous `675-15`, le flag est **affiché mais
  non honoré** : le bloc matériel n'est pas attaché, `fb` reste en logiciel. C'est le
  **refus `.setup`** (`-EOPNOTSUPP`) qui ne remonte pas jusqu'à `nft`, cf. le §27/09 et son
  point ouvert.

### 📜 État posé le 22/09/2026 — **PÉRIMÉ** (éclipsé le 24/09 au matin, puis par le 27/09)

Choix explicite de Christophe (« juste sfo sur le bridge pour s'aligner comme sur eth1 »),
commité dans `/etc/config/firewall` :
```
option bridge_flow_offloading '1'
option bridge_flow_offloading_hw '0'
```
- **Backup règle 20** : `/etc/config/firewall.bak-20260922`, 3307 o, md5
  `165c1997c8329c84cc6a27d1f9bc77a8`.
- Appliqué par `fw4 reload` (**rc=0**). ⚠️ `fw4 reload` **reconstruit la flowtable du
  bridge** ⇒ c'est une action sur le datapath (règle 19).
- **Vérifié live le 23/09** : `fb` = `{ lan1, lan2, lan3, lan4, lan5, phy0-ap0, phy1-ap0 }`,
  identique à `ls /sys/class/net/br-lan/brif/` ; **aucun `flags offload`** sur `fb` ni sur
  `ft`. ⚠️ **Le 23/09 au soir la config portait `_hw='1'`** ⇒ `fb` portait `flags offload`
  = **HFO sur le bridge seul** (choix confirmé le 23/09, cf. `CLAUDE.md` §Architecture) —
  **état PÉRIMÉ** par la bascule du 24/09 au matin (`bridge_flow_offloading='0'`), puis
  **retour aux valeurs ci-dessus** le 24/09 au soir (`'1'`/`'0'`, `fb` en SFO).

## 🧹 Nettoyage des résidus de chantiers morts — 20/09/2026

But : purger l'accumulation de `.bak` que la **règle 20** proscrit (inventaire live demandé
par Christophe). **Tout a été archivé AVANT `rm` et vérifié `cmp` byte-identique.**

**Supprimé — 20 fichiers** :
- `/etc/config/` : **17** — `qosify.bak*` **×10** (paquet désinstallé depuis le 12/09),
  `dhcp.bak.connmark` + `dhcp.bak.qosify-dyn` + `firewall.bak.connmark` (incident connmark du
  22/08, mort), `firewall.bak-20260915-hw-offload` (bascule HW annulée le 16/09),
  `network.bak-20260916-irq` (chantier `14-systune` abandonné), `dnsproxy.bak.20260823*` ×2,
  `sqm.orig` (17/06).
- `/root/hairpin/` : `load.sh.bak`, `unload.sh.bak` (18/08).
- `/etc/rc.local.bak` (21/08, obsolète — `rc.local` réécrit depuis).

**Conservé (règle 20, « au plus un backup par famille »)** : `dnsproxy.bak-20260918` et
`firewall.bak-20260917-offload` — familles encore vivantes, < 3 j. (`dhcp.save` /
`system.save` = artefacts d'OpenWrt, non touchés.)

**`/etc/sysupgrade.conf` : 38 → 33 lignes.** 5 entrées **mortes** retirées (chacune vérifiée
`[ -e ]` → absente) : `/usr/lib/sqm/mq_cake.qos`, `/usr/lib/sqm/v2_mq_cake.qos` (renommés en
amont), `/etc/rc.local.bak`, `/etc/uci-defaults/99-reinstall-perl`, `xdp-forward` (rien à
`/xdp-forward`). ⇒ **plus aucune ligne morte**. **Aucun effet sur un flash** : les 5 étaient
déjà sans objet.

🔎 **Preuve que `/etc/config/` survit aux flashs** (d'où l'accumulation) : `sqm.orig` (17/06)
et `qosify.bak.20260828` étaient **encore là** après r41003 / r41004 / r41005 / r41017.

**Archive / rollback** : `~/retrait-residus-20260920/` (20 fichiers, **hors git**) + copie
`/root/retrait-residus-20260920/` — ⚠️ la copie routeur **meurt au prochain flash**
(`/root/retrait-*` n'est pas dans `sysupgrade.conf`). Rollback = recopier depuis l'archive.

**Témoins après coup** : root qdisc `cake_mq 8021:` d'`eth1` et le `pref 10 mirred →
ifb4eth1` **intacts** ; `/etc/config/sqm` non touché.

## 📥 Reçu de `CLAUDE.md` — 16/10/2026 (dégrossissage règle 21)

> Blocs rapatriés de `CLAUDE.md` §« Architecture et invariants live », où ils sont réduits à
> l'invariant + un pointeur. **Rien de nouveau** : copie à la lettre.

### sysctl des sockets LOCALES — ordonnancement de `init.d/sysctl`

`init.d/sysctl` (`START=11`) applique `sysctl.d/*.conf` **puis** `sysctl.conf` ⇒ **ce dernier
gagne** ; ⚠️ `sysctl -p` **ne ramène PAS** une clé retirée à son défaut ⇒ `sysctl -w` explicite.
⛔ `tcp_adv_win_scale` est **OBSOLETE en 6.18**. Ces clés ne touchent que les sockets
**terminées sur le routeur**, jamais un flux forwardé. État live : `## 17/09/2026 — sysctl
sockets LOCALEs` ci-dessus.

### IRQ — relevé du 29/09/2026 et piège `procd_append_param`

🔴 **Relevé 29/09** : IRQ **117** (`mt7915e`) `smp_affinity = f` (tous CPUs, compteurs sur CPU0),
119/122/137 = `2`, 120 = `1`, 121 = `8`, 123 = `4` — ⚠️ **placement NON stable** ⇒ **ne jamais
conclure d'un relevé unique** (règle 17). ⚠️ Le **numéro** d'IRQ WiFi doit rester résolu **PAR
NOM** (`awk '/mt7915e/ …'`), ⛔ **jamais hardcodé**.

🔴 **`irqbalance` TOURNE** (`enabled=1`, `/usr/sbin/irqbalance -f -c 2 -t 10 -d`), config
`/etc/config/irqbalance` = `enabled 1` + `debug 1`, **AUCUN `banmod`** ⇒ il est **libre** de
déplacer l'IRQ WiFi. 🔴 **Piège payé — `procd_append_param` ne découpe PAS ses arguments** :
`"-m $1"` = **UN argv** ⇒ `optarg` à espace initial ⇒ **ban silencieusement inopérant**
(inoffensif pour `-i`/`-c`/`-t`, `atoi()` sauve) ⇒ correctif `--banmod=$1` **présent dans
l'init mais non configuré**. **Prouver un ban par un test A/B, jamais par un log.**

### rc.local — inventaire ligne par ligne (relevé 05/10/2026, boot 03:03)

**Actif** : AQL **1500/1500** + seuil **12000** (+ AQM `fq_limit 4096` / `fq_memory_limit 32 Mo` /
`fq_quantum 300`), **lignes `ethtool` GSO/GRO (l.20-41, sauf 22-23)**, `modprobe tcp_bbr`,
`sysctl -p`, `apk add ip-full tc-full`, `ip route … ecn_low`,
`/etc/qosmark-start.sh` (l.140). ⛔ **rtt-obs retiré le 31/10** : le bloc `l.130-133` est
désormais **commenté** par la procédure de suppression (`instruments.md` §31/10).

⛔ **Commentés / confiés au service `qos-mt6000`** : **root `cake_mq`** (l.50), `sync_time_ns`
(l.44), `active_window_ns` (l.134), **`tin_share`** (l.135) → **`/etc/config/qos-mt6000`**.
✅ **`/etc/active-hold.sh` SUPPRIMÉ le 16/10** (l.141 retirée ⇒ `sh -n` rc 0) — `active_hold 16`
vit désormais en **UCI** ; `/etc/qosmark-start.sh` (l.140) **reste** (mécanisme distinct).

### `/etc/rc.local` — 14/12/2026 : persistance `dscp_learn` / `dscp_restore`
- **Pose** : avant `exit 0` (fin du fichier), boucle `printf '1'` sur
  `/sys/module/nf_conntrack/parameters/dscp_learn` et `/sys/module/sch_cake/parameters/dscp_restore`
  si le fichier est inscriptible (patches `953` + `999-733`, cf. MilkFlint post #442). `sh -n` rc 0.
- **État live (14/12)** : `dscp_learn=Y`, `dscp_restore=Y` (posés à chaud puis rendus persistants).
- 🆕 **14/12 soir — puis RETIRÉ le 15/12** : l'écriture des paramètres DSCP appartient depuis
  le 15/12 aux options UCI `global.dscp_learn`, `global.dscp_restore`, `global.dscp_restore_nf`
  de `/etc/config/qos-mt6000` (onglet LuCI « DSCP », lu/écrit ; appliquées par `S26qos-mt6000
  start`, option vide = rien, paramètre noyau absent = ignoré ; tests 302/0). **Flash
  `r43315-dfb47f4235` (15/12)** : options posées `1/1/0` en UCI, bloc `rc.local` l.164-169
  supprimé (`sh -n` rc 0 ; md5 rc.local `bb31d53c…` = état d'avant le 14/12) ; vérifié :
  `dscp_learn=Y`, `dscp_restore=Y`, `dscp_restore_nf=N`, appliqués par
  `/etc/init.d/qos-mt6000 reload`/`S26` (aller-retour 0→1→0 de `dscp_restore_nf` testé :
  `N→Y→N`). Backup : `~/retrait-rc-local-20261215/`, `~/retrait-qos-mt6000-dscp-20261215/`.
  ⚠️ `uci commit` CLI seul n'appelle pas le reload (procd trigger via LuCI/reload_config) :
  faire suivre d'un `/etc/init.d/qos-mt6000 reload`. **15/12 01:59** : `dscp_restore_nf=1`
  armé (UCI 1, live `Y`).
- **Portée** : `dscp_restore` n'agit que dans `if (wash)` d'une cake atteinte par un paquet
  `skb->redirected && from_ingress` ; `ifb4eth1` (cake 2350 Mbit `wash ingress`) ne voit que
  ~1 462 pkt / 90 Ko de trames 46-72 o depuis le boot ⇒ **aucun trafic descendant** ne
  l'atteint en SFO (PPE). Le root `cake_mq` est passé `wash` le 14/12 (choix de Christophe ; ex-`nowash` 13/12) : il n'est pas un chemin redirigé (`skb->redirected && from_ingress` faux) et wash y efface le DSCP à l'upload (qosmark `EF` compris) — `dscp_restore` reste sans effet au root.
- **Backup** : `~/retrait-rc-local-20261214/` (`rc.local.avant-20261214`,
  `rc.local.bak-20261214`, `rc.local.nouveau-20261214`) ; `.bak` sur le routeur supprimé (règle 20).

### Root `cake_mq` : `wash='1'` puis retour `wash='0'` (14/12/2026 soir)
**RETOUR À `wash='0'` le 14/12 soir** (choix de Christophe après avoir constaté que le DSCP ne
produit aucun effet ressenti : wash effaçait le DSCP sortant, `dscp_restore` sans site en SFO).
Relevé avant retour : UCI `wash=1`, `dscp_learn=Y`, `dscp_restore=Y`, root `cake_mq 8008 … nat
wash`, `ifb4eth1` `cake 8007 … wash ingress` (1 132 846 o / 18 436 pkt depuis le boot, ~61 o/pkt
= trames de contrôle). Après retour : `wash=0`, root `cake_mq 800e … nat nowash`, filtres ECN
pref 1/2 intacts. Le mécanisme `dscp_learn`/`dscp_restore` reste actif et persisté (rc.local).
Historique :
- `uci set qos-mt6000.global.wash=1` + commit + restart ; vérifié : root `cake_mq` 850Mbit
  `diffserv4 dual-srchost nat wash ack-filter split-gso rtt 10ms …` ; filtres ECN pref 1/2
  toujours en place. ⚠️ wash efface le DSCP sortant WAN (EF qosmark compris) ; `dscp_restore`
  sans effet au root (non redirigé).
- **Relevés Waveform (14/12, 2 passes)** : grade A ; passe 1 down 1 077,1 Mbps (actif méd 11,7 /
  95e 28,4 / max 40,8 ms), up 465,8 (méd 9,2 / 95e 14,3 / max 111,7) ; passe 2 down 1 191,3
  (méd 12,1 / 95e 26,4 / max 42,3), up 572,1 (méd 7,3 / 95e 13,5 / max 21,9) ; non chargé
  4,2 ms. Pic 111,7 non reproduit. Médiane conforme au meilleur SFO (11 ms), 95e ~+10 ms.
- **Backup** : `~/retrait-qos-mt6000-wash-20261214/` (`wash0` md5 `3a598701…`, `wash1`
  `8340efdb…`) ; `.bak` retiré du routeur. Rollback : `wash=0` + commit + restart.

### `/etc/qosmark-start.sh` — évolution du 14/12/2026 : `ct mark |= 0x80`
- **But** : rendre effectif le masque `flow_offloading_ctmark='128'` du gate fw4 `004`. Un flux
  dont le **bit 0x80 du `ct mark`** est posé **n'entre pas** dans la flowtable `ft` — protection
  des **deux directions** (le `ct mark` vit dans le conntrack), là où le DSCP seul ne protège que
  si les deux sens sont marqués (test A/B/C/D du 13/12 : `sante-du-fork.md` §7).
- **Pose** : chaîne `inet qosmark forward` (`priority -150`, donc **avant** les règles
  `flow add @ft` de fw4 à `priority filter`), 6 règles — `saddr`/`daddr` de **`.230`, `.231`,
  `.233`** (PC `unbuntu-home9722`, appareil `48:b0:2d`, Pixel-8a — choix de Christophe 14/12),
  chacune `ip dscp set ef ct mark set ct mark | 0x80`. Marqueur **additif** (règle 13) : OR sur
  le conntrack, aucun autre bit touché, jamais un allowlist. Liste d'hôtes en tête de script
  (`HOSTS`) pour les ajouts futurs.
- **Idempotent** : le script recrée table/chaîne à chaque exécution (rc.local l.152, chaque boot) ;
  préservé au flash (`sysupgrade.conf` l.43).
- **Dry-run** : `sh -n` rc 0 ; `nft -c -f -` sur le routeur avec les 4 règles exactes rc 0.
- **Backup** : archivé hors ligne le 14/12 dans `~/retrait-qosmark-20261214/`
  (`qosmark-start.sh.avant-20261214` md5 `2925537c…`, `…deploye-20261214`) puis supprimé du
  routeur (règle 20). **Rollback** : recopier `…avant-20261214` en `/etc/qosmark-start.sh` + lancer.
- ⚠️ **Témoin live (14/12)** : `conntrack -L` montre `mark=128` sur les flux forwardés de
  `.230` ; les flux terminés sur le routeur (SSH/LuCI) restent `mark=0` (hors `forward`, normal).
  La mécanique `ct mark` est prouvée par le bras C du 13/12 (`mark=128` ⇒ aucun `[OFFLOAD]`).
- ✅ **Résistance reboot/flash vérifiée (14/12, boot 02:29)** : après reboot, `rc.local`
  (sysupgrade.conf) recrée les **6 règles** ; `flow_offloading_ctmark='128'` revient par
  `/etc/config/firewall` ; conntrack **17/22** flux des trois hôtes en `mark=128`, **0**
  `[OFFLOAD]` (les `mark=0` restants = trafic vers le routeur, hors `forward`).
- 📌 **Vue** : `qos-mt6000.sh dscp` (lecture seule) + onglet LuCI « DSCP » (`1dccff5a21`, 14/12)
  affichent table `inet qosmark`, options fw4 du gate, règles `flow add @ft` et paramètres
  noyau `dscp_learn`/`dscp_restore`/`dscp_restore_nf` avec leur valeur UCI. Depuis le 14/12
  soir (commit `dfb47f4235`), l'onglet **édite** aussi ces 3 paramètres (options UCI
  `global.dscp_*`, appliquées par `S26qos-mt6000 start`) — cf. bloc `rc.local` ci-dessus.

### 15/12/2026 — service `qosmark` + UCI des priorités DSCP (code livré, **pas encore déployé**)

- **Code (paquet `qos-mt6000`)** : `/etc/config/qosmark` (section `global` + sections `rule` :
  `enabled`, `name`, `device` IPv4/IPv6/CIDR/MAC/`any`, `protocol` any/tcp/udp, `ports` port ou
  plage destination, `priority` normal/bulk/gaming/video/voice → CS0/CS1/CS4/AF41/EF, `protect`
  = `ct mark |= 0x80`), `/usr/lib/qosmark/qosmark.sh` (`start|stop|check|status`, lot nft
  atomique `table inet qosmark`/`delete table`/table, aucune règle `accept`/`return`, une
  règle invalide n'applique rien), `/etc/init.d/qosmark` (`START=27`, `procd_add_reload_trigger
  qosmark`), `99-enable-qosmark` (uci-defaults). Livré avec les **2** hôtes `.230/.231` en EF
  (le Pixel `.233` retiré le 15/12), `protect=1` (sémantique identique à l'actuel
  `/etc/qosmark-start.sh` : `ip saddr` + `ip daddr`).
- **Sens marqué** : sans `protocol`/`ports`, une règle IP marque `saddr` **et** `daddr` ;
  avec `protocol`/`ports` ou un `device` MAC (`ether saddr`), seul le sens **sortant** (ports =
  ports destination du service) — le retour n'est restauré par `999-736` que si `dscp_learn=1`
  **et** `dscp_restore_nf=1` (live 15/12 : oui ; fichier livré : `dscp_restore_nf '1'` depuis le 23/12). Ordre du fichier : dernière règle qui matche = DSCP final ; `protect`
  additif (règle 13). `global.enabled=0` ou aucune règle active retire la table.
- **LuCI** (`luci-app-qos-mt6000`) : section « DSCP priorities (qosmark) » — case
  d'activation, tableau des règles lecture/écriture (GridSection), snapshot `qosmark.sh status`
  en lecture. ACL rpcd : UCI `qosmark` en lecture/écriture + script `qosmark.sh` en `exec`.
  Save & Apply commit `/etc/config/qosmark`, le trigger procd relance `qosmark.sh start`.
- **Tests** : `package/qos-mt6000/tests/test-qosmark.sh` (178/0 en `sh`, `dash`, `busybox ash`) ;
  `test-qos-mt6000.sh` inchangé (302/0) ; `node --check` OK.
- **15/12 — Pixel `.233` retiré du live** : `HOSTS="192.168.8.230 192.168.8.231"` dans
  `/etc/qosmark-start.sh` (sauvegardes `~/retrait-qosmark-pixel-20261215/`), table
  `inet qosmark` remplacée atomiquement (4 règles, plus de `.233`) ; 5 entrées conntrack de
  `.233` déjà marquées `mark=128` expirent d'elles-mêmes.
- **15/12 — marqueur `ct mark` passé à `0x01` (masque gate `1`)** : `CTMARK_BITS="0x01"` dans
  `/etc/qosmark-start.sh`, table `inet qosmark` remplacée atomiquement (4 règles, `| 0x01`),
  `firewall.@defaults[0].flow_offloading_ctmark='1'` + `/etc/init.d/firewall reload` ;
  live vérifié : `ct mark & 0x00000001 == 0x00000000 flow add @ft`, `_dscp0='0'` (posé le
  15/12), `_bulk='1'`, `_hw='0'`, `ft` sain. Sauvegardes
  `~/retrait-qosmark-bit-20261215/` (`qosmark-start.sh`, `firewall`, avant/après).
  Le service `qosmark` du dépôt (non déployé) est aligné sur `0x01` et `.230`/`.231` (code,
  config livrée, tests, LuCI — **non commité** : réglage).
- **⚠️ Live inchangé pour le service** : le routeur tourne encore l'ancien `/etc/qosmark-start.sh` (appelé par
  `rc.local` l.152, préservé par `sysupgrade.conf`). À la migration (après flash) : vérifier
  `/etc/config/qosmark`, `uci commit qosmark`, `/etc/init.d/qosmark enable`, retirer la ligne
  `rc.local` + l'entrée `sysupgrade.conf` de `/etc/qosmark-start.sh`, ajouter
  `/etc/rc.d/S27qosmark` et `/etc/config/qosmark` à `sysupgrade.conf`. Rollback : remettre
  `rc.local` et l'ancien script (archive `~/retrait-qosmark-20261214/`).

- **15/12 — migration effective après flash `r43318-1abc105180`** : l'image portait le service
  `qosmark` (`S27qosmark` enable, `/etc/config/qosmark` par défaut avec `.233` + `0x80`) qui
  posait 6 règles au boot, puis `rc.local` l.152 (`/etc/qosmark-start.sh`, préservé) réécrivait
  4 règles `0x01` — double producteur. Corrigé live : script `qosmark.sh` du dépôt (arbre de
  travail, `0x01`) copié vers `/usr/lib/qosmark/qosmark.sh` ; `uci delete qosmark.pc_233` +
  `commit` (reste `.230`/`.231`) ; `rc.local` l.152 **commentée** (`#/etc/qosmark-start.sh`,
  `sh -n` OK) ; `/usr/lib/qosmark/qosmark.sh check` = 4 règles `| 0x01` ; `/etc/init.d/qosmark
  start` → `table inet qosmark appliquee (4 regles)`, table live = 4 règles `| 0x00000001`.
  Sauvegardes routeur : `/etc/config/qosmark.bak-20261215`,
  `/usr/lib/qosmark/qosmark.sh.bak-20261215`, `/etc/rc.local.bak-20261215`. `sysupgrade.conf` :
  `/etc/qosmark-start.sh` retiré, `/etc/config/qosmark` + `/etc/rc.d/S27qosmark` +
  `/usr/lib/qosmark/qosmark.sh` ajoutés (sauvegarde `/etc/sysupgrade.conf.bak-20261215`).
  Rebout vérifié 15/12 14:56 : service seul producteur (4 règles `| 0x01`, `.230/.231`), gate,
  `cake_mq`, BBR, DNS intacts.

- **15/12 — règles qosmark par service (après mesure DSCP WAN)** : la mesure 120 s sur `eth1`
  (20 331 pkt RX / 14 524 TX) montre **RX 100 % CS0** (Freebox/Free lave tout) et en TX :
  EF 95 pkt (`.230/.231` via qosmark, TTL 63), DSCP 5 289 pkt (SmartDNS DoT TTL 64 + pings
  `speed-check` SmartDNS TTL 255, socket ICMP raw de smartdns), AF21 7 (NTP routeur), CS6 5
  (ping LAN). Les deux règles « hôte entier EF » jetaient tout (80/443/993/8883/9443…) dans le
  tin Voice. Remplacées par **16 règles** par hôte : base `normal` CS0 + `protect 1` (saddr +
  daddr, garde le bit `0x01` hors `ft`), puis règles ciblées en dernier (dernière qui matche
  l'emporte) : voix UDP 3478-3481 (EF), jeu UDP/TCP 3074 et 27015-27030 (CS4), vidéo UDP
  5004-5005 (AF41). Config dépôt + `/etc/config/qosmark` routeur (sauvegarde
  `qosmark.bak-20261215`), tests 188/0 (`sh`, `dash`, `busybox ash`), `test-qos-mt6000.sh`
  302/0 ; `/etc/init.d/qosmark start` → `(16 regles)`, table live = 16 règles `| 0x00000001`.
  Code non commité (réglage). SmartDNS hors portée de qosmark (trafic local, hors forward).
  **Monitoring 15/12 ~15:27 (120 s, TX `eth1`)** : 34 256 pkt capturés (2,1 M droppés kernel,
  trafic soutenu) → **CS0 34 005**, DSCP 5 245 (DoT + pings SmartDNS), AF21 3 (NTP), CS6 3
  (ping LAN) ; **plus aucun EF** malgré des flux actifs `.230` (443 Fastly/GitHub/9443, 800+
  pkt) → le bulk n'est plus dans le tin Voice. `conntrack -L` : flux WAN `.230` `mark=1`, aucun
  `[OFFLOAD]` ; flux locaux `mark=0`. Classes ciblées (EF/CS4/AF41) non exercées pendant la
  fenêtre (pas de trafic voix/jeu/vidéo). **Test des classes ciblées 15/12 15:32** (sondes UDP
  depuis `.230` vers 1.1.1.1, capturées sur `eth1` TX, TTL 63, `mark=1`) : dport 3478 →
  `tos 0xb8` EF ; 3074 → `0x80` CS4 ; 5004 → `0x88` AF41 ; 9999 (témoin) → `0x0` CS0. Toutes


- **15/12 — ctinfo : marque `ct mark` encode DSCP en bits 26-31** (version complète) : `qosmark.sh`
  pose `ct mark |= (DSCP << 26) | 0x01` (CS0 `0x00000001`, CS1 `0x20000001`, CS4 `0x80000001`,
  AF41 `0x88000001`, EF `0xb8000001`) ; `rc.local` l.143 et filtre live : `action ctinfo dscp
  0xfc000000 0x01` (statemask = bit protect ; avant `0x01000000`, jamais testé). `tc filter
  replace` avait **ajouté** un 2e filtre pref 10 (double mirred) → supprimés et recréé un seul
  filtre (`tc filter del dev eth1 ingress pref 10` + `tc filter add …`). Sondes `.230` : marks
  conntrack `0xb8000001` (UDP 3478), `0x80000001` (UDP/TCP 3074), `0x88000001` (UDP 5004)
  conformes ; tests 188/0 (`sh`/`dash`/`busybox ash`). ⚠️ **Effet nul en l'état** :
  `tcpdump -i ifb4eth1` ne voit que **ARP/STP** (aucun paquet IP) — `DSCP set 0` sur
  `ctinfo`, les paquets IP ne franchissent pas le prédicat avant pref 10 (bpf pref 5 / pedit
  pref 1-2 : 20 M pkt comptés, 233 pkt ARP/STP dans pref 10). Les 1 480/1 693 pkt du tin Voice
  de `cake 8007` sont ces trames L2, pas du trafic IP restauré. À rouvrir si l'on veut vraiment
  que l'ifb voie l'IP. Sauvegardes routeur : `rc.local.bak-20261215`,
  `qosmark.sh.bak-20261215`. Non commité (réglage).

- **15/12 — CAUSE du « l'ifb ne voit pas l'IP »** : les filtres `ecn_ingress='clear'` de
  `qos-mt6000` (eth1 ingress pref 1 IPv4 `pedit pipe + csum iph`, pref 2 IPv6 `pedit`) se
  terminent par l'action de contrôle **`pass`** (`TC_ACT_OK` : « end classification of this
  packet », cf. tc-actions(8)) et non `continue` (`TC_ACT_UNSPEC` = filtre suivant). Ils
  consomment donc **tout l'IP** (pref1 130 818 pkt, pref2 20 144 047 pkt = `eth1` rx) avant le
  `bpf` pref 5 et le `mirred` pref 10 (qui ne voient que les non-IP ARP/STP). Cause dans
  `package/qos-mt6000/files/usr/lib/qos-mt6000/qos-mt6000.sh` l.534-535 (`ECN_IP4`/`ECN_IP6`,
  pas de `continue` en fin de chaîne). Conséquence : depuis `ecn_ingress='clear'` (14/12),
  `ifb4eth1`/`cake 8007`/`ctinfo`/`dscp_restore` ne voient **aucun paquet IP**. Correctif
  **CORRIGÉ le 15/12** : `continue` ajouté en fin d'actions (`csum iph continue` / `pedit …
  continue`), script déployé (`qos-mt6000.sh.bak-20261215`, tests 302/0 en `sh`/`dash`/`busybox
  ash`), `/etc/init.d/qos-mt6000 reload`. Vérifié : filtres `action continue` en place ;
  `eth1_rx=4 842` vs `ifb_rx=4 826` sur 10 s (**99,7 %** de l'IP passe désormais par ifb) ;
  sonde STUN UDP 3478 : `ctinfo DSCP set` 1 → 4 (+3) ; `cake 8007` Voice +6 pkt ; `cake_mq`
  rechargé à l'identique (`nowash`, 850 Mbit).
  ⚠️ **ROLLBACK le 15/12 16:05** : chute de débit descendant (`librespeed` : 77-329 Mbps au
  lieu de ~1100) attribuée par A/B (retrait du filtre pref 10 : **1102 Mbps v4**, 570 v6 ; remis :
  ~200-300) au chemin `mirred`/`ifb4eth1`/`ctinfo` désormais traversé par l'IP ; CPU ~106 % d'un
  cœur seulement, 0 drop ifb, Wi-Fi 1733 Mbps. Le mot-clé `continue` a été **retiré** (retour
  `pass`, `qos-mt6000.sh` rétabli + tests 302/0, reload) : l'IP contourne de nouveau l'ifb
  (capture pref 10 = ARP/STP seuls) ; `ctinfo`/`dscp_restore` côté ifb redeviennent inertes,
  `qosmark` DSCP<<26 + `dscp_restore_nf` restent en place (DSCP EF du fastpath intact).
  **Compromis testés 15/12 ~16:10** : (a) `ecn_ingress='keep'` (flux pref 1/2 retirés, mirred+ctinfo
  actifs) → 391/251 Mbps ; (b) filtre pref 10 `mirred` seul (sans ctinfo), `ecn_ingress='keep'`
  → 202/182 Mbps : le coût est donc le **détour `mirred`→`ifb4eth1`/`cake` lui-même**, pas le
  `pedit` ni `ctinfo`. **Rollback final** : `ecn_ingress='clear'` (UCI + reload, filtres pref 1/2
  `pass` en place), pref 10 = `ctinfo dscp 0xfc000000 0x01` + `mirred`. État = celui confirmé à
  1047/1083 Mbps ; l'IP contourne l'ifb ; ctinfo/DSCP ifb inertes ; `qosmark` DSCP<<26 reste.
  **15/12 — `sysupgrade.conf` (règle : tout changement live validé y entre)** : ajout de
  `/usr/lib/qos-mt6000/qos-mt6000.sh`, `/etc/config/firewall`, `/etc/config/qos-mt6000`
  (déjà présents : `/etc/rc.local`, `/etc/config/qosmark`, `/etc/rc.d/S27qosmark`,
  `/usr/lib/qosmark/qosmark.sh`, `/etc/rc.d/S26qos-mt6000`) ; `/etc/qosmark-start.sh` reste
  retiré (script retraité, inerte). Sauvegarde `sysupgrade.conf.bak-20261215`. Règle ajoutée
  dans `CLAUDE.md` (règle 20) et en auto-mémoire.

- **15/12 — mirred sélectif, cake allégé, PR #27039, PR #26244** :
  - **Mirred sélectif (prototype live, non persisté)** : `ecn_ingress='keep'` (UCI, filtres
    pref 1/2 retirés) ; `eth1` ingress = pref 5 `bpf` ifb-local-bypass + pref 10 `u32 match u32
    0 0 action ctinfo dscp 0xfc000000 0x01 action continue` + pref 20-27 `u32` sur le DSCP
    restauré (IPv4 TOS `0x00fc0000` : EF `0x00b80000`, CS4 `0x00800000`, AF41 `0x00880000`,
    CS1 `0x00200000` ; IPv6 `0x0fc00000` : `0x0b800000`, `0x08000000`, `0x08800000`,
    `0x02000000`) → `mirred egress redirect dev ifb4eth1` ; bulk CS0 contourne l'ifb. Testé
    fonctionnel (STUN : pref20 `Sent 1 pkt`, ifb Voice +1). Débit (librespeed `--server 50`) :
    650-904 v4 / 525-862 v6 vs 980/930 sans ctinfo, 1 047-1 083 au rollback ⇒ **non retenu** ;
    `ifb4eth1` cake restauré à la chaîne d'origine (`2350Mbit diffserv4 dual-dsthost nat wash
    ingress ack-filter split-gso rtt 10ms noatm overhead 14 mpu 64 memlimit 32Mb`, handle 8009
    après replace). ⚠️ **État live à rendre au rollback** (règle 15) : remettre pref 10
    d'origine (`ctinfo` + `mirred`), `ecn_ingress='clear'` + reload, ou persister le sélectif
    sur décision de Christophe.
  - **15/12 — variante B (PERSISTÉE, RETENUE)** : `ctinfo` limité à UDP — pref 10
    `protocol ip u32 match ip protocol 17 0xff` + pref 11 `protocol ipv6 u32 match u8 0x11
    0xff at 6` (`action ctinfo dscp 0xfc000000 0x01 action continue`), pref 20-27 et
    `ecn_ingress='keep'` inchangés. Débit librespeed `--server 50 --no-upload` : 1 115/1 072 v4,
    1 038/1 103 v6 = niveau rollback ; sonde STUN .230:3478 : `DSCP set` 0→1, pref 20 +2.
    **Persistée** dans `rc.local` l.143-163 (+ pref 12-15 TCP ciblé sport 3074 / 27015-27031,
    idempotent sur `pref 27 u32`) ; `ecn_ingress='keep'` déjà commité (UCI) et
    `/etc/config/qos-mt6000` dans `sysupgrade.conf` ; sauvegarde `rc.local.bak-20261215-b`
    archivée `~/retrait-rc-local-20261215/` puis supprimée du routeur ; `sh -n` OK ;
    filtres TCP ciblés `Sent 0` sur download 1 085 Mbit/s (bulk hors lookup). Rollback :
    ancien pref 10 `u32 0 0 … ctinfo … mirred` dans `rc.local` + `ecn_ingress='clear'`.
    **Reboot vérifié 15/12 18:45** : pref 5 bpf + pref 10-15 ctinfo + pref 20-27 mirred
    reposés par `rc.local`, `ecn_ingress=keep`, `cake_mq 850 diffserv4 dual-srchost nat
    nowash … rtt 10ms` intact, `ifb4eth1 cake 8007` (2350 ingress wash) ; sonde STUN :
    `DSCP set` 1, pref 20 `Sent 1` ; librespeed sous charge de boot (load 1.1-1.3) :
    866-970 v4 / 886-906 v6 ; **à froid (load 0.34) : 930-1 005 v4 / 1 014-1 020 v6** =
    niveau d'avant reboot (1 038-1 115).
  - **Étapes 2 (cake allégé)** : fq témoin 671/810 ; `rtt 100ms` 281-444 ; `nowash`/sans
    ack-filter/`nonat` 365-517 ⇒ confirme le coût CPU du chemin ifb/cake (verrou global, un
    cœur), pas un réglage.
  - **PR #27039 portée (arbre de travail, non commité, non compilé)** : `backport-6.18/654-01`
    + `654-02` (fraglist GSO → `skb_segment`, `skb_cow_head`), `pending-6.18/714` ré-ancré,
    `hack-6.18/999-737` (dither par tin, = 730-02), `hack-6.18/999-738` (= 730-03 rebased,
    `cake_nat_lookup` avant dissection ; 999-731 rend `cake_flow_active()` sans objet). 730-01
    (slack) déjà couvert par 999-725. 23/12 : **701-05 porté** (fix tin override `rt_tos2priority`
    sur `cake_mq`, ré-ancrage 999-733 + en-têtes suivants) ; 701-04, 708, 709 restent écartés.
    DRY-RUN : 0 offset / 0 fuzz sur arbre reconstruit. ⛔ pas de build local ; CI sur demande.
  - **PR #26244 (ouverte, non fusionnée) : ABSENTE du fork** — 732-06 (`skb_unclone` parent +
    clone/COW enfants du TX fraglist) et 732-07 (unwind DMA TX sur erreur) manquent ; notre
    732-05/732-01 exposé. Non portée (à décider).
  - `sante-du-fork.md` §10 : correction du « résidu PPE » (mesures 08/12 sous HFO, 14/12
    filtrées par `pass`).


⛔ **Commentés** : **BQL** (l.120-126), **tous les blocs IRQ**
(l.82-119), hostapd/WMM (l.57-79). ⚠️ `eth1` reste à **16 files TX** (max matériel) même sans la
ligne `-L`. ⚠️ **`rc.local` a déjà été tué par deux `done` orphelins** (11→12/09) — bouts de
`for` commentés en entier. ⚠️ **`printf`, jamais `echo`** (newline ⇒ EINVAL) — vaut aussi pour
`airtime_flags` et `qdma_tx_rate` (règle payée 2×).

## ✅ 16/10/2026 — le script INSTALLÉ = la version du dépôt (preuve par empreinte)

Méthode : **comparaison d'empreintes md5**, jamais de nom ni de résumé (une correspondance se
prouve par le hash du contenu).

| Version | md5 |
|---|---|
| **Routeur** `/usr/lib/qos-mt6000/qos-mt6000.sh` | `d68ae846fbcfec5ef6e48818499d8c9e` (9525 o, 16/10 17:31) |
| Arbre de travail / index / **HEAD `fe834c1ff6`** | `d68ae846fbcfec5ef6e48818499d8c9e` |
| `be2d8cd6c8` (« carry the remaining cake_mq tuning knobs ») | `d68ae846fbcfec5ef6e48818499d8c9e` |
| `715556bfa5` / `0abdec892e` | `8af678c80842a6809bd96400a85aa4af` |
| `37caf62d84` (création du paquet) | `9e4b4ac206fa228e076ec63d8f19797f` |

⇒ Le script du routeur est **exactement `be2d8cd6c8`**, qui est aussi l'état courant du dépôt.
Le discriminant annexe confirme : `KNOBS` = **12 réglages** (`… active_hold … rebalance ewma_shift
v1_headroom_shift v1_sat_shift v2_spare_pct`) côté routeur **et** côté `be2d8cd6c8` ; les versions
antérieures n'en ont que 7 (`715556bfa5`) et 6 (`37caf62d84`).
⚠️ **Ce que ça prouve** : l'image flashée `r41073-fe834c1ff6` porte bien le jeu de knobs courant
(le service lit 12 clés). ⚠️ **Ce que ça ne prouve pas** : quelle **valeur** porte chaque clé —
c'est l'UCI qui le dit (§ÉTAT QoS de `CLAUDE.md`).

## ✅ 18/10/2026 — clamp MSS (`inet mssforce`) : le sens entrant EST réécrit

**Contexte** : `mtu_fix` est **absent de l'UCI** (`uci show firewall | grep -i mtu` vide) ⇒ fw4
n'émet **aucune** règle `rt mtu` (`mangle_forward`/`mangle_postrouting` **vides**, aucun `maxseg`
hors `inet mssforce`). Seul clamp présent : table **`inet mssforce`** (handle 37), deux règles
`tcp flags & (fin|syn|rst) == syn tcp option maxseg size set 1460` —
`postrouting oifname "eth1"` (handle 2) et `forward iifname "eth1"` (handle 4), priorité
**`mangle + 10`** (= −140 : après fw4 `mangle` −150 vide, avant fw4 `forward` 0).

**Question** : la règle entrante agit-elle ? Trois mesures antérieures (Google v6 **1440**,
Cloudflare v4 **1400**, SYN local du routeur **1440**) ne montraient **aucune** réécriture —
la règle n'était pourtant pas en cause.

**Méthode** (test du 18/10, autorisé) : baisse temporaire de la règle `forward` à **`set 1300`**
(`nft replace rule … handle 4`, dry-run `nft -c` OK), captures simultanées `eth1` (avant
netfilter) / `phy1-ap0` (après `forward`), même flux client WiFi → `104.16.123.96:443`.

| Point de capture | MSS du SYN-ACK serveur |
|---|---|
| `eth1` (entrant) | `mss 1400` |
| `phy1-ap0` (vers le client) | **`mss 1300`** |

⇒ la règle **réécrit bien le sens entrant**, y compris en HFO : le SYN-ACK n'est **pas encore
offloadé** (chemin lent). ⚠️ Les paquets suivants d'un flux `[HW_OFFLOAD]` ne la traversent plus —
sans effet pratique, le MSS ne vit que dans SYN/SYN-ACK.

**Pourquoi `set 1460` ne réécrit rien** — source noyau, `net/netfilter/nft_exthdr.c`, **v6.18**,
fonction `nft_exthdr_tcp_set_eval`, consulté le 18/10/2026 : l'écriture n'a lieu que si la nouvelle
valeur est **strictement inférieure** à l'existante —
`case TCPOPT_MSS: /* increase can cause connection to stall */`
`if (ntohs(old.v16) <= ntohs(new.v16)) return;`
Tous les serveurs sur un chemin MTU 1500 annoncent **≤ 1460** (v4 : 1400 chez Cloudflare, 1460 natif ;
v6 : 1440) ⇒ `set 1460` est un **no-op structurel** sur cette ligne. 🔴 Une valeur de clamp ne se
déduit donc **pas** d'une capture : il faut poser une valeur **inférieure** au MSS annoncé pour
l'observer.

**État** : règle restaurée à `1460` (handle 4), table **identique** au relevé d'avant test, offload
intact (`flow_offloading=1`, `flow_offloading_hw=1`, `bridge_*` `1`), pcaps supprimés. Rollback :
`~/retrait-mssforce-test-20261018/mssforce.avant.nft` (hors git).

## ✅ 18/10/2026 — SQM `eth1` : `overhead` 38 → **44** (choix validé par Christophe)

**Contexte** : la racine d'`eth1` est posée par **SQM** (`/etc/init.d/sqm`, `enabled`), script
**`layer_cake.qos`**, UCI `sqm.@queue[0]` (`interface='eth1'`, `upload='900000'`,
`linklayer='ethernet'`, `linklayer_advanced='1'`, `tcMPU='84'`). ⚠️ **Relevé live le 18/10** : le
script actif est **`layer_cake.qos`**, pas `hw_ppe.qos` (le service `qos-mt6000` est
`global.enabled='0'`, donc inerte). Constat daté, non un écart.

**Décision** : `overhead` passe de **38** à **44** (wiki OpenWrt « Fiber/Ethernet »), `mpu` reste
**84**, `linklayer='ethernet'` (⇒ `noatm`, pas d'arrondi cellulaire).

**Mesures** (tests Waveform, 18/10 15:05→15:30, un profil à la fois, retour à 38 après chaque
essai ; JSON dans `~/retrait-bufferbloat-overhead-20261018/`) :

| Profil | Rép. | DL bloat | UL bloat | Bidi bloat |
|---|---|---|---|---|
| none | 1 | 4,6 | 74,5 | 221,1 |
| 18 | 1 | 12,5 | 27,9 | 53,0 |
| 38 | 1 | 18,6 | 50,8 | 57,2 |
| 44 | 3 | 4,2 / 4,1 / 4,6 | 22,4 / 52,3 / 27,4 | 29,2 / 31,8 / 53,5 |
| 48 | 2 | 6,1 / 21,8 | 24,2 / 55,3 | 55,5 / 82,8 |

- **Download** : seul acquis reproductible — 44 tient **4,1–4,6 ms** sur 3 passes (dispersion
  **0,5 ms**) ; 38 = 18,6 et 18 = 12,5 sur **une** passe chacun (dispersion inconnue).
- **Upload / bidirectionnel** : dispersion de 44 (29,9 / 24,3 ms) **supérieure** à tout écart
  ⇒ **non démontré**. 48 n'est pas reproductible (dispersion DL 15,7 ms).
- **Physique** : 38 → 44 déplace la comptabilité de 6 o (0,4 % à 1500 o) ; ne peut pas produire
  des écarts de plusieurs ms. La stabilité du download à 44 est retenue comme observation, pas
  comme preuve de mécanisme.

**`mpu 84` conservé** — = trame Ethernet minimale 64 o + préambule/SFD/IFG 20 o ; 44 est
précisément la valeur où `overhead` et `mpu` se rejoignent pour un ACK TCP pur (40 + 44 = 84),
donc où le plancher mpu n'a plus à corriger. Au-delà (48), cake sur-compte les ACK de 4 o.
Sources : `tc-cake(8)` (page 2026-06-01) ; wiki OpenWrt SQM (modif. 2026/09/10) ; moeller0,
forum OpenWrt 14/09/2022.

**État appliqué le 18/10/2026** : `qdisc cake 803f: root refcnt 17 bandwidth 900Mbit
diffserv3 triple-isolate nat nowash no-ack-filter split-gso rtt 100ms noatm overhead 44 mpu 84`,
`/etc/init.d/sqm enabled`. Backup de la config : **`/etc/config/sqm.bak-20261018`** (overhead 38).
Rollback : `uci set sqm.@queue[0].overhead='38' ; uci commit sqm ; /etc/init.d/sqm restart`.

## ✅ 20/10/2026 — état live `r41080-be68b1c2b3` + régression WiFi de l'encap offload

**Relevé post-flash** (`uptime` 4 min, SSH autorisé) : WiFi OK (Pixel `ca:ab:f7…` et portable
`f8:ac:65…` associés, DHCPACK `.228`/`.218`) ; sentinelle BBRv3 `version:3` + `bw_hi` +
`extra_acked` ✅ ; `flow_offloading='0'`, `bridge_flow_offloading{,_hw}='1'` (seul `fb`).

**QoS** : le root d'`eth1` est posé par **`qos-mt6000`**, pas par SQM —
`qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4 srchost nat wash ack-filter-aggressive
no-split-gso rtt 30ms noatm overhead 44 mpu 84` + 16 classes `cake` ;
`qos-mt6000.global.enabled='1'`, `S26qos-mt6000` present dans `/etc/rc.d` ;
`sqm.@queue[0].enabled=0`, `/etc/init.d/sqm` **non enable**. ⚠️ L'état décrit au §18/10
(SQM `layer_cake.qos`, 900 Mbit, `rtt 100ms`) **n'était plus l'état live** ; la décision du 18/10
reste documentée ci-dessus mais ne décrit pas la production. Rien n'a été modifié (règle 10).

**Régression WiFi (image `r41079-94f5754e90`, corrigée dans `r41080-be68b1c2b3`)** :
- Symptôme : association OK, 4-way handshake OK, puis aucun trafic de données — DHCP en boucle
  (OFFER/ACK émis par dnsmasq, jamais consommés), ARP `FAILED`, client déconnecté après ~7 s.
  `tx failed 0` et trames ACKées au niveau MAC ⇒ les clients recevaient les trames et les
  rejetaient (MPF `yes`).
- Cause : patch mac80211 `403` (« fix key selection for encap offload frames »). Il supprime le
  bloc historique qui posait `info->control.hw_key` pour `IEEE80211_TX_CTL_HW_80211_ENCAP` et le
  remplace par un appel anticipé à `ieee80211_select_key_8023()`, **gardé par
  `info->control.flags`** — alors que le flag vit dans **`info->flags`** (cf. `401`). L'appel ne
  s'exécute donc jamais, le bloc supprimé n'a pas de remplaçant, et les trames encapsulées
  AP→STA partent sans `hw_key` (non chiffrées ou mauvaise clé). mgmt/EAPOL ne sont pas encapsulés
  ⇒ association et handshake passent, les données échouent.
- Correctif : **`407`**, port de `5f2530a4df` (« Use info->flags in
  ieee80211_tx_h_select_key() », amont 08/09/2026) — une ligne. Dry-run séquentiel 32/32 patches,
  0 rejet, 0 fuzz.
- Leçon : les patches `401`→`405` forment une série amont ; `403` a un **suivi obligatoire**
  (`5f2530a4df`). Un portage partiel de série est sain à l'application et faux à l'exécution.

**Autre régression du même run** (`94f5754e90`) : mt76 `9999-37` retire `signal` de
`struct mt76_rx_status` en supposant `mt792x_mac.c` déjà migré — faux sur la source épinglée
`be5ce791` ⇒ build cassé. Compagnon `2d12f56631` porté en `9999-42`.

## ✅ 24/10/2026 — teardown fdb : alignement sur l'amont (`nf_br_utils_hook`)

**Contexte** : un flux *direct xmit* vers un port bridge (station Wi-Fi) garde l'ancien
port quand l'entrée fdb de l'hôte bouge ; avec l'offload matériel, ses paquets ne
rafraîchissent plus le flux et il ne meurt pas. Notre correctif `708-02` (Eric Woudstra,
14/09) réagissait à `SWITCHDEV_FDB_DEL_TO_DEVICE` via un workqueue ; l'amont
(`openwrt/openwrt` PR #24806, `16a663e537`, Julius Bairaktaris) vérifie l'entrée fdb
**au GC** via un nouveau hook.

**Ce qui a été fait** (commit `ea29e65c20`, puis `e1c1707bda`) :
- supprimés : `pending-6.18/708-01-netfilter-flow-Add-bridge_vid-member.patch` et
  `708-02-…teardown-direct-xmit-flows-when-.patch` (champs `bridge_vid`/`bridge_ifidx`
  sans autre consommateur — vérifié par grep) ;
- ajouté : `pending-6.18/708-01-netfilter-flowtable-teardown-direct-xmit-flows-when-the-fdb-entry-moves.patch`
  (294 l., 18 hunks) — `struct nf_br_utils` + `nf_br_utils_hook` exporté,
  `net/bridge/br_nf_utils.c` (38 l.), `br_nf_utils_init/fini` depuis `br_init`,
  `bridge_path` dans `flow_offload_tuple`, `bridge_vlan`/`port_vlans` dans `nf_flow_route`,
  contrôle `br_fdb_find_rcu` dans `nf_flow_offload_gc_step` ;
- `999-dscp-01` ré-ancré : `dscp` inséré après `u16 mtu;` (le bitfield du tuple a été
  réécrit par `708-01`, et `patch(1)` refusait l'ancien contexte long à fuzz 0).

**Preuves** : CI `40013673471` ✅ ; log : 708-01 appliqué (offsets seuls), `CC net/bridge/br_nf_utils.o` ;
live `r41089-e1c1707bda` : `br_nf_utils_init`, `br_nf_utils_fini`, `br_fdb_find_rcu` dans
`/proc/kallsyms`. Dry-run indépendant (agent) : 18/18 hunks à fuzz 0, échecs 717/718 à fuzz 0
pré-existants (le build utilise le fuzz par défaut : 717 fuzz 2, 718 fuzz 1).

**État offload relevé après flash** : `flow_offloading='1'`, `flow_offloading_hw='1'`
(valeur repassée à 1 après le `0` restauré le 22/10 — changement hors de nos actions).

## ✅ 24/10/2026 (3) — SmartDNS en service ; dnscrypt-proxy arrêté

**Contexte** : bascule de `dnscrypt-proxy` vers SmartDNS (décision de Christophe). `dnscrypt-proxy`
arrêté et désactivé ; le paquet est conservé et retiré de `persistent-packages.list`. Chaîne :
clients → dnsmasq (`127.0.0.1#6053`, `noresolv=1`) → SmartDNS (port 6053) → FDN en DoT.

**Réglages en place (UCI, vérifiés)**
- `smartdns` : `enabled=1` ; 4 serveurs `type tls` : `80.67.169.40`, `80.67.169.12`,
  `2001:910:800::40`, `2001:910:800::12` (port 853, `tls_host_verify` `ns1.fdn.fr` / `ns0.fdn.fr`).
- `smartdns` : `response_mode='fastest-ip'` ; `speed_check_mode='ping,tcp:80,tcp:443'`.
- `smartdns` domain-rule : `block_domain_set_file=/etc/dnscrypt-proxy2/hagezi-pro-onlydomains.txt`,
  `block_domain_type='all'`. Vérifié : `telemetry.001-studio.com` → NXDOMAIN ; `example.org` résolu.
- `dnsmasq` : `dnssec='0'` ; `cachesize='0'` ; `min_cache_ttl` et `use_stale_cache` supprimés ;
  `dnsseccheckunsigned` supprimé.
- `/etc/config/smartdns` ajouté à `sysupgrade.conf`.
- `/etc/persistent-packages.list` : `smartdns` et `luci-app-smartdns` présents ; `dnscrypt-proxy2` retiré.

**DNSSEC**
- La validation locale (dnsmasq) est désactivée ; la validation est faite par FDN seul.
- SmartDNS ne transmet pas les RRSIG (`dig +dnssec` : 0 RRSIG) ⇒ aucune validation locale possible avec SmartDNS.
- `www.dnssec-failed.org` : SERVFAIL sans `+cd`, NOERROR avec `+cd` (validation en amont, FDN).

**Non vérifié / à faire**
- Reboot avec la configuration complète : **non vérifié** (le dernier reboot vérifié date d'avant ces réglages).
- `dnscrypt-proxy2` reste installé. À décider : `apk del`. Ses fichiers et ses lignes de
  `sysupgrade.conf` (hagezi l.42, `dnscrypt-proxy.toml` l.52) restent.
- `99-reinstall-packages` teste la connectivité par `ping -c1 9.9.9.9` (Quad9). Quad9 quitte la
  France le **24/11/2026** : à remplacer avant cette date.

## ⚠️ 26/10/2026 — chaîne DNS live corrigée ; config dans `sysupgrade.conf`

**La chaîne décrite au §24/10 (3) est PÉRIMÉE** (FDN DoT sur 6053). ⚠️ **Ce relevé du 26/10 est
lui aussi PÉRIMÉ depuis le 05/12** (upstream Control D -> DoT joindns4.eu) — état courant :
§05/12/2026. État live relevé le 26/10 23:35 (SSH lecture) :
- `smartdns` : `port='53'`, `tls_server='0'`, écoute `:53` sur `br-lan` et `lo` ; serveurs
  `h3://freedns.controld.com/p0` et `https://freedns.controld.com/p0`
  (`tls_host_verify` `freedns.controld.com`).
- `dnsmasq` : `port='0'` (DNS désactivé), DHCP actif (`dhcp-range` 192.168.8.100-249).
- Tests client Wi-Fi : DNS 20-30 ms ; `cloudflare.com` et `google.com` 200 en ~0,1 s ; IPv4 et
  IPv6 OK ; `openwrt.org` ~7 s (côté serveur).

**Persistance** : `/etc/sysupgrade.conf` contient désormais (l.59-66) `/etc/config/smartdns`,
`/etc/config/dhcp`, `/etc/smartdns-known-good`, `/etc/dhcp-known-good`,
`/etc/smartdns/bootstrap.conf`, `/etc/dnsmasq.conf`, plus `/lib/netifd/dhcpv6.script` et
`/etc/hotplug.d/iface/99-reinstall-packages`.
⚠️ **Aucun `/etc/sysupgrade.conf.bak-*`** n'existe : backup à créer (règle 20).

**Hypothèse de la perte DHCP/internet après flash** (Christophe) : la config `smartdns`/`dnsmasq`
n'était pas conservée par sysupgrade ⇒ le flash la ramenait à l'ancien état. **Non démontré** ;
retour spontané, sans intervention. **À vérifier au prochain flash** : DHCP, DNS et Internet dès
le premier boot, sans ré-attachement manuel.

## ⚠️ 28/10/2026 — `apk list -u` non vide : cause = `customfeeds.list` (conffile préservé)

**Symptôme** : 102 puis 52 paquets « upgradables » après chaque flash, quel que soit le nombre
de builds ou le merge amont (2 builds + un merge complet n'ont rien changé).
**Cause racine** (relevé SSH du 28/10, `r41096`, uptime 9 min) :
- `/etc/apk/repositories` **n'existe pas** ; `distfeeds.list` (régénéré au flash) est **le nôtre**
  (`…/immortalwrt/targets/mediatek/filogic` + `…/packages/aarch64_cortex-a53/base`), et
  `luci`/`packages`/`routing`/`telephony` y sont **émis commentés** (feeds en `=m` dans `build.yml`,
  cf. `include/feeds.mk`).
- **`/etc/apk/repositories.d/customfeeds.list`** est un **conffile** (`package/system/apk/Makefile`
  l.75) ⇒ la copie du routeur, **datée du 21/10**, **écrase celle de chaque image**. Elle listait
  7 lignes dont **4 amont** *rolling* (`downloads.immortalwrt.org/snapshots/…` pour `packages`,
  `luci`, `routing`, `telephony`) **plus `base` ajouté à la main le 21/10** — ce dernier est la
  source des 47 paquets `base` « upgradables ».
- `apk` compare donc une image figée à l'index amont **reconstruit en continu** ⇒ la liste ne peut
  jamais se vider ; **aucun rebuild ne la corrige**.

**Correctif** :
- **Live (appliqué 28/10)** : `customfeeds.list` réécrit — `packages` et `luci` pointent sur
  `https://khristophe972-glitch.github.io/immortalwrt/packages/aarch64_cortex-a53/{packages,luci}/packages.adb`,
  ligne `base` amont **supprimée**, `routing`/`telephony` **laissés amont** (nos feeds renvoient 404 ;
  rien d'installé n'en vient). Backup : `/etc/apk/repositories.d/customfeeds.list.bak-20261028`
  (7 lignes d'origine). **Effet immédiat, sans reboot** : `apk update` puis `apk list -u` ⇒ **0**.
- **Fork** : même contenu dans `package/system/apk/files/customfeeds.list` (pour les installs
  neuves ; sans effet sur un routeur déjà flashé puisque la copie préservée gagne).

**Preuves de non-régression** (même relevé) : `apk policy luci-app-irqbalance` résout depuis **notre**
feed `luci` ; `apk search -x curl` ⇒ `curl-8.22.0-r1` (**la version de l'image**, feed `packages`
pinné) ; `kmod-tcp-bbr-6.18.55-r2` depuis le feed cible. `apk update` : 2150 paquets distincts.

**Rollback** : recopier `customfeeds.list.bak-20261028` (remet les 52 upgradables).

## 🆕 30/10/2026 (soir) — re-flash `r43041-0a873f6543` : mêmes patchs, + les 70 paquets, feeds fermés

- **Image** : `r43041-0a873f6543` (build CI `41006158068` ✅), noyau `6.18.55`. Même arbre que
  `r43038` **plus** `FLOOR_PKGS` : les 70 paquets attendus par `/etc/persistent-packages.list`
  (`xdp-loader`/`xdp-forward` compris) sont **dans l'image**, donc disponibles sans réseau.
- **Feeds apk** : notre dépôt **seul** pour `packages`/`luci` ⇒ `apk update` = 2 286 paquets et
  **`apk list -u` = 0** ; `routing`/`telephony` restent amont. Mécanique, mesures et backups :
  `chantiers-clos.md` §30/10. ⚠️ Un paquet voulu plus tard ⇒ `FLOOR_PKGS` + build.
- **Réinstallation** : `99-reinstall-packages` fait désormais **son `apk update`** (3 tentatives) ;
  run de boot terminé seul, **0 échec**, **344/344** de la liste installés.
- **QoS live (vérifié sur `r43041`)** : `cake_mq 8001:` 850Mbit **diffserv3** dual-srchost
  rtt 10ms memlimit 64Mb — inchangé. `bbr` chargé ; `br-lan` porte `xdp`.

## 🆕 30/10/2026 — flash `r43038-8d0ab8d2af` : trois piles de patchs, WiFi OK, QoS réactivée

- **Image** : `r43038-8d0ab8d2af`, noyau `6.18.55` (révision : le compteur saute de `r41096` à
  `r43038`, effet du merge de 1 930 commits amont du 27/10). Build CI `40964901332` ✅.
- **Patchs** : **1 208** (noyau 746 · mac80211 267 · hostapd 175 · mt76 20), tous vus `Applying`
  dans le log ; preuves live `mtk_wed_flow_prio` / `mt7915_post_channel_switch` (kallsyms),
  `MSCS` dans `wpad`. Détail : `patches-fork.md` §30/10.
- **Sentinelle BBRv3** : ✅ `bbr:(… version:3, bw_hi, extra_acked:5, mode:0, phase:STARTUP)`.
- 🔴 **QoS : réactivée — réglage de Christophe, confirmé le 30/10** (`enabled='1'`), live :
  `cake_mq 8001:` **850Mbit diffserv3 dual-srchost** nat wash ack-filter-aggressive no-split-gso
  **rtt 10ms** noatm **overhead 0** **memlimit 64Mb**. ⚠️ **PÉRIME** l'état du 27/10
  (`enabled='0'`, root `mq`) **et** celui du 22/10 (`diffserv8`, `rtt 30ms`, `memlimit 12Mb`).
  ⇒ Ne pas le signaler comme un écart : « c'est voulu » (30/10). Détail : `CLAUDE.md` §ÉTAT QoS.

## ✅ 31/10/2026 (4) -- DNS/DHCP : etat courant et lecons

⚠️ CHAINE DNS DE CE BLOC : **PERIMEE le 05/12/2026** (upstream Control D remplace par
DoT joindns4.eu ; `cache_size` passe de 1000 a 0). Etat courant : section **05/12/2026** ci-dessous.
Ce qui reste vrai : clients -> SmartDNS (port 53, bind_device='1', IPv4 et IPv6) ; dnsmasq
port=0 (DNS coupe, DHCP actif) ; la chaine FDN en DoT de la section 24/10 etait deja PERIMEE.

REGLAGES SMARTDNS (UCI, verifies)
  - port='53', bind_device='1', enabled='1'.
  - cache_persist='0' : pas de cache sur disque (le fichier est supprime au demarrage).
  - serve_expired='0' : pas de reponse periodee servie apres expiration du TTL.
  - force_https_soa='0' (et client-rule) : les enregistrements HTTPS (type 65) ne sont plus bloques.
  - cache_size : ⚠️ **PERIME** (valait 1000 le 31/10) ; **0 depuis le 05/12** — choix de Christophe.
  - log_file='/tmp/smartdns.log', log_level='info' : journal de diagnostic, en RAM. A remettre a 'error' et retirer log_file une fois le diagnostic fini.
  - mdns_lookup='1' : resolution des noms .local par le routeur (verifiee pour ImmortalWrt.local).
  - response_mode='fastest-ip' et speed_check_mode='ping,tcp:80,tcp:443' : ajouts non recommandes par la doc (valeurs par defaut suffisantes pour un reseau domestique) ; a retirer si on veut le standard.

REGLAGES DNSMASQ / DHCP (UCI, verifies)
  - dhcp.@dnsmasq[0].port='0'.
  - dhcp.lan.dhcpv4='server', dhcp.lan.ignore='0'.
  - dhcp.wan.ignore='1' (normal : DHCP du WAN coupe).
  - dnssec='0' (validation faite en amont par le resolveur DoT seul ; SmartDNS ne transmet pas les RRSIG).

LECON : dhcp.lan.ignore='1' COUPE LE DHCP IPv4 DU LAN (doc OpenWrt : option ignore = ignorer ce pool). Ce n'est PAS le reglage du mode primary de SmartDNS : le mode primary se fait par port='0' sur dnsmasq. Un ignore='1' pose a la main pendant les essais a casse le DHCP ; les baux en RAM (/tmp/dhcp.leases) ont masque la panne jusqu'au reboot. Le flash (keep settings) ne l'a pas cree : l'image par defaut (/rom/etc/config/dhcp) n'a pas de ignore sur le LAN. Ne jamais poser ignore='1' sur lan pour resoudre un probleme DNS.

INCIDENT AAAA (librespeed.org, 26-27/10) : une reponse AAAA vide pour librespeed.org etait conservee dans le cache de SmartDNS, et restauree au demarrage tant que cache_persist etait a 1. librespeed-cli --ipv6 echouait avec « no such host » alors que l'AAAA existe (2a01:4f8:c17:14ac::1). Correctif : cache_persist='0', puis redemarrage de SmartDNS pour vider le cache en memoire. Ce qui n'est PAS verifie : la duree exacte du cache negatif de SmartDNS (la doc ne la documente pas ; la norme RFC 2308 donne le minimum entre le TTL du SOA et son champ MINIMUM, ici 3600 s pour librespeed.org).

NON VERIFIE
  - Le comportement apres un flash reel avec la config DNS complete : non verifie. A controler au prochain flash : uci show dhcp, uci show smartdns, presence de /etc/smartdns/bootstrap.conf, ss -lunp (SmartDNS sur 53, dnsmasq sur 67).
  - Le redemarrage de SmartDNS au boot avec bootstrap : verifie une fois (reboot du 27/10), pas reproduit depuis.
  - Un reponse AAAA vide peut se remettre en cache pendant son TTL : non prouve que ca ne reviendra pas.

## 🆕 05/12/2026 — chaîne DNS live : DoT joindns4.eu, cache SmartDNS à 0

Relevé SSH (05/12) après le constat « 20 ms vers 127.0.0.1 » dans Network quality.
**Bascule Control D -> joindns4.eu et cache à 0 = choix délibéré de Christophe** (confirmé le
05/12) ⇒ ⛔ ne pas les signaler comme un écart ni proposer de les changer.

CHAINE DNS
  - clients -> SmartDNS (port 53, bind_device='1', IPv4 et IPv6) ; dnsmasq port=0 (DNS coupe,
    DHCP actif) — inchangé depuis le 31/10.
  - SmartDNS -> **DoT, port 853, vers `unfiltered.joindns4.eu`**, 4 serveurs :
    `86.54.11.100`, `86.54.11.200`, `2a13:1001::86:54:11:100`, `2a13:1001::86:54:11:200`
    (`tls_host_verify` = `unfiltered.joindns4.eu`).
  - `/etc/smartdns/bootstrap.conf` : `server 86.54.11.100 -bootstrap-dns` et
    `server 192.168.1.254 -bootstrap-dns` (PÉRIME « 1.1.1.1 / 8.8.8.8 » du 31/10).
  - ⚠️ PÉRIME le 31/10 pour : upstream (Control D https+h3), bootstrap, `cache_size` (1000 -> 0),
    et `response_mode`/`speed_check_mode` (absents de l'UCI live).

RÉGLAGES MESURÉS (UCI)
  - **05/12 (plus tard) — cache activé sur demande de Christophe** : `cache_size='100'` et
    **`prefetch_domain='1'`** (drapeau global du schéma LuCI, pas une liste de domaines).
    Appliqué par `uci set` + `uci commit` + `/etc/init.d/smartdns restart` ; conf générée :
    `cache-size 100` + `prefetch-domain yes`. Effet mesuré : 1er `dig example.com` 10 ms,
    le suivant **0 ms** ; `openwrt.org` 0 ms après le premier passage.
    ⚠️ PÉRIME le relevé ci-dessus (`cache_size='0'`, « aucun prefetch ») — c'était l'état
    d'avant la demande. **`cache_persist='0'`** (posé le 05/12 sur demande) ⇒ le cache ne vit
    qu'en RAM ; l'AAAA vide de `librespeed.org` (incident 27/10) ne peut plus être restaurée.
  - `serve_expired='0'` ;
  - `dualstack_ip_selection='0'` (**05/12** — était `'1'` ; voir la panne AAAA ci-dessous),
    `ipv6_server='1'`, `resolve_local_hostnames='1'`,
    `mdns_lookup='1'`, `force_https_soa='0'`, `auto_set_dnsmasq='0'`, `seconddns_tcp_server='1'`.
  - Entrant : `port='53'`, `tls_server='0'`, `doh_server='0'` ; `log_file='/tmp/smartdns.log'`,
    `log_level='info'`.

MESURES (05/12, `dig` sur le routeur)
  - RTT amont DoT ≈ **11,2–11,6 ms** par serveur (journal SmartDNS) ; ~**14 ms** au client (A+AAAA).
  - `openwrt.org` @127.0.0.1 répété : 10, 10, 10, 20, 20 ms ; libellé jamais vu : 10 ms
    (⇒ pas de cache : le délai est le RTT DoT, pas une panne).
  - `@1.1.1.1` en UDP : 0 ms — c'est le coût du chiffrement + de l'aller-retour, pas du routeur.
  - C'est ce chiffre que lit la page Network quality (méthode « Query time » de `dig`).
  - Depuis l'activation du cache (05/12), un nom déjà résolu répond en **0 ms** : le score DNS de
    Network quality reflète désormais surtout les noms inconnus du cache (100 entrées).

INCIDENT AAAA (05/12, `librespeed-cli --ipv6` « no such host ») — **cause : pas le cache**.
  - `dualstack_ip_selection='1'` faisait choisir à SmartDNS une famille et **supprimer l'AAAA** :
    journal `dualstack.c:228 result: librespeed.org, qtype: 28, force IPv4 preferred` ; le client
    ne recevait que l'A, Go répondait « no such host » sur la requête AAAA.
  - Prouvé par comparaison : `dig +tls @86.54.11.100 AAAA librespeed.org` rend bien
    `2a01:4f8:c17:14ac::1` (TTL 300), `@1.1.1.1` aussi ; seul SmartDNS rendait vide.
  - Correctif : `dualstack_ip_selection='0'` + restart → AAAA rendu (10 ms puis 0 ms en cache).
  - ⚠️ Ne pas réactiver `dualstack_ip_selection` : il casse toute résolution AAAA (v6-only, Happy
    Eyeballs des clients). Le cache 100 n'y était pour rien.

### 🆕 15/12/2026 — `*.home.arpa` → routeur (SmartDNS)
- **Demande** : tous les `*.home.arpa` (RFC 8375) répondent `192.168.8.1` localement.
- **Pose** (SSH autorisé) : `/etc/smartdns/address.conf` (déjà `conf-file` par la conf générée) :
  `address /home.arpa/192.168.8.1` (A, couvre home.arpa et les sous-domaines) et
  `address /home.arpa/#6` (AAAA → SOA/NODATA local, aucune requête vers joindns4.eu) ;
  `/etc/smartdns/address.conf` ajouté à `/etc/sysupgrade.conf` (`sysupgrade -l` le liste).
- **Tests** : `dig home.arpa A`, `test.home.arpa A`, `a.b.home.arpa A` → `192.168.8.1`
  (TTL 600) ; `test.home.arpa AAAA` → NOERROR 0 réponse (SOA) ; journal SmartDNS 0 ms.
- **Backup** : `~/retrait-smartdns-20261215/` (`address.conf.avant-20261215`,
  `sysupgrade.conf.avant-20261215`) ; rollback = recopier `address.conf` + restart smartdns
  (retirer la ligne de `sysupgrade.conf`).

PERSISTANCE — `/root/netquality` **ajouté à `/etc/sysupgrade.conf`** (05/12, **l.75**) : l'historique
  des mesures Netquality survivra au flash (il avait repris de zéro au flash du 05/12 : le
  répertoire n'y était pas). Backup : `/etc/sysupgrade.conf.bak-20261205`. Rollback = retirer cette
  ligne.

## 🆕 31/10/2026 — `airtime_flags` : `9901` ne l'arme pas, `rc.local` le fait

- **Symptôme** : `cat /sys/kernel/debug/ieee80211/phy{0,1}/airtime_flags` rend **0 octet**, `rc=0`.
  ⚠️ La formule « `airtime_flags` lisait VIDE le 29/09 » (30/10) **n'est pas étayée** : le journal
  montre `3` (`AIRTIME_TX|RX`) le 13/09 **et sur deux relevés**. L'état 0 commence avec `r43038`,
  quand `ecb758eb` (29/10 05:07) branche `patches/mtk/` ⇒ `9901` appliqué.
- **Ce que la lecture signifie** : `airtime_flags_read()` (`net/mac80211/debugfs.c`) n'imprime que
  les bits armés — `AIRTIME_TX\t(1)` puis `AIRTIME_RX\t(2)` — et **rien** si la valeur est 0.
  Une lecture vide = **valeur 0**, pas « illisible ».
- **Pourquoi 0** : le défaut amont est inconditionnel (`local->airtime_flags = AIRTIME_USE_TX |
  AIRTIME_USE_RX` dans `ieee80211_alloc_hw_nm()`). Le patch MTK **`9901`** le rend conditionnel à
  `wiphy_ext_feature_isset(..., NL80211_EXT_FEATURE_AIRTIME_FAIRNESS)` — or mt76 déclare cette
  ext-feature dans **`mt76_phy_init()`** (`mac80211.c:451`), appelé par `mt76_register_phy()`
  **après** `mt76_alloc_phy()` → `ieee80211_alloc_hw()` (`mac80211.c:527`). Au moment du test, la
  feature n'existe pas encore ⇒ condition fausse ⇒ **0**.
- **Conséquence** : la comptabilité airtime mac80211 (TX+RX) est **désactivée** depuis le portage
  du 30/10. mt76 garde son propre traitement (`MT_DRV_SW_RX_AIRTIME`).
- **Correctif retenu (31/10)** : `rc.local` **l.100-101** décommentées — `printf "3"` sur phy0 et
  phy1 (le bloqueaire existait déjà, commenté, « validé 13/09/2026 »). Relecture après armement :
  `AIRTIME_TX (1)` + `AIRTIME_RX (2)` sur les deux radios.
  ⚠️ `printf`, **jamais `echo`** (newline ⇒ EINVAL) ; `sh -n /etc/rc.local` = rc 0 après édition.
- **Backups** : `/root/rc.local.bak-20261031` + `~/retrait-rc.local-20261031/rc.local.bak-20261031`.
  **Rollback** : recomenter l.100-101 + reboot (ou `printf 0` sur les deux fichiers debugfs).
- **Décision de Christophe (31/10) : on laisse en l'état** — `rc.local` compense. Le patch `9901`
  reste **contre-productif** sur mt76 (il abaisse le défaut de 3 à 0) : son retrait rendrait le
  défaut amont et `rc.local` inutile, mais exige un build + un flash ⇒ reporté, sans urgence.

## 08/12/2026 — `wash` posé sur les DEUX sens (demande de Christophe)

Motif : `dscp_restore` (`999-733`, flashé dans `r43296`) n'agit **que** dans `cake_handle_diffserv()`
sous `if (wash)` ⇒ sans `wash`, le mécanisme reste inerte. `wash` est donc une condition **du code**,
pas un réglage cosmétique.

- **Egress (`eth1`, root `cake_mq`)** — posé par `qos-mt6000`, donc par l'UCI :
  `uci set qos-mt6000.global.wash='1'` + `uci commit qos-mt6000` + `/etc/init.d/qos-mt6000 reload`.
  Effet immédiat (replace, pas de reboot nécessaire).
- **Ingress (`ifb4eth1`)** — posé par `rc.local` **l.59** : `nowash` → `wash` dans le `tc qdisc
  replace … cake bandwidth 2350Mbit …`. Le `replace` live a été refusé par le classificateur ⇒
  appliqué **au reboot** par `rc.local`. `sh -n /etc/rc.local` = rc 0 après édition.
- ⚠️ **`ingress` RÉTABLI le 08/12 (préexistant à l'édition `wash`)** : au relevé post-flash, la
  l.59 portait `… dsthost nat wash …` **sans** le mot-clé `ingress` — donc **sans mode ingress**,
  et `qos-mt6000 status` levait `KO ifb4eth1 qdisc — cake SANS ingress (le clamp ne marche pas)`.
  Le `.bak` pris **avant** l'édition `wash` montrait déjà l'absence ⇒ écart antérieur, pas un
  effet du `wash`. Restauré (édition faite par Christophe en SSH, `sed -i
  's/dsthost nat wash/dsthost nat wash ingress/'`) ; après reboot : `cake 8007: … dsthost nat
  wash ingress …` et `-> chaine complete`. Rappel : c'est l'`ingress` qui fait **jeter** au lieu
  de retarder, condition du cap QDMA (voir l'invariant `ifb4eth1` de `CLAUDE.md`).
- **Relevé après reboot (`r43296-9b3830cb09`, 6.18.56)** :
  - `tc qdisc show dev eth1` → `qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4 srchost nat wash ack-filter split-gso rtt 10ms noatm overhead 14 mpu 64 memlimit 32Mb`
  - `tc qdisc show dev ifb4eth1` → `qdisc cake 8007: root refcnt 2 bandwidth 2350Mbit diffserv4 dsthost nat wash ingress ack-filter split-gso rtt 10ms noatm overhead 14 mpu 64 memlimit 32Mb`
  - Contrôles : HFO 1/1, `qos-mt6000 stats` `problems: []`, un seul `mirred`, `ss -ti` `version:3`,
    DNS OK.
- ⚠️ `wash` **écrase** le DSCP des paquets qui traversent la qdisc. Effet voulu ici ; surveiller
  tout marquage DSCP amont qu'on voudrait conserver.
- **Backups** : `/etc/config/qos-mt6000.bak-20261208` + `/etc/rc.local.bak-20261208`, archivés hors
  ligne dans `~/retrait-wash-20261208/` puis supprimés du routeur (règle 20, rétention).
- **Rollback** : `uci set qos-mt6000.global.wash='0'` + commit + reload (egress) ; restaurer
  `/etc/rc.local` depuis l'archive et remettre `nowash` dans l.59, puis reboot (ingress).

### 08/12 (soir) — campagne de mesure bornée et A/B `ecn_ingress`

Même boot (`r43296-9b3830cb09`, 6.18.56), endpoint `speed.cloudflare.com/__up`, plafond 12 Mo/s.

- **Upload** : forwardé client WiFi → Internet 100 Mo ⇒ `eth1` tx +115 078 657 o, `cake_mq`
  +79 725 o = **0,069 %** ; contrôle routeur-local 10 Mo ⇒ tx +11 216 180 o, cake +11 173 217 o
  = **99,6 %**.
- **Download** v4/v6 vers client WiFi : `mirred` voit **710 o / 77 085 o** sur 127-133 Mo ;
  `ifb4eth1` idem (résidu). Contrôle local : mirred +0 (bypass eBPF OK).
- **A/B `ecn_ingress`** : filtres ingress prio 1/2 retirés (`keep`) ⇒ **le mirred ne voit toujours
  que le résidu** (77 Ko/133 Mo) ⇒ les filtres ECN ne sont **pas** la cause du non-shaping ;
  hypothèse « collision de prio » réfutée comme cause dominante. `keep` laissé (défaut image).
- ⚠️ Le `+106 Mo mirred` du 03/12 est **une exception non reproductible** ; la règle est le résidu
  PPE. Détail et contrat de périmètre : `sante-du-fork.md`.
- **Rollback** : `uci set qos-mt6000.global.ecn_ingress='clear'` + commit + reload (état d'avant
  l'A/B, origine non tracée).

### 14/12 — `ecn_ingress` : essai `keep` puis **retour à `clear`** (choix de Christophe)

- **Contexte** : explication des deux réglages (ingress = paquets WAN→LAN, egress = LAN→WAN) ;
  `clear` remettait les bits ECN à Not-ECT via `pedit` `pref 1` (`retain 0x00030000`, IPv4) et
  `pref 2` (IPv6) sur l'ingress d'`eth1`, coupant ECN de bout en bout en descente.
- **Essai `keep`** (même journée) : `uci set … ecn_ingress='keep'` + restart ; les 2 filtres
  `pedit` disparaissent, `cake_mq` reconstruit, `ecn_egress='keep'` inchangé.
- **Témoins** : ✅ `.230` négocie ECN (paquets routeur→`.230`:80 en ECT) ; ⚠️ **pas de preuve sur
  flux forwardé** — client de test jetable (`tcp_ecn=2`) : SYN **sans** ECE/CWR vers Cloudflare,
  Google et GitHub/Fastly ⇒ aucun ECT en retour ; un ECT entrant sur les DoT du routeur
  (86.54.11.x:853) aperçu une fois mais non reproductible.
- **Verdict** : `keep` **abandonné le 14/12** (aucun bénéfice démontré) ⇒ **`ecn_ingress='clear'`
  rétabli** ; relevé : filtres `pref 1`/`pref 2` de retour, `cake_mq` 850Mbit root intact.
- **Backup** : `/etc/config/qos-mt6000.bak-20261214` (état pré-essai, `clear`) — à archiver hors
  ligne puis supprimer (règle 20). **Rollback si besoin** : `uci set … ecn_ingress='keep'` +
  commit + restart.

## 11/12/2026 — avahi : rate-limit des requêtes QU (legacy unicast)

**Symptôme** : `daemon.warn: avahi-daemon: No slot available for legacy unicast reflection,
dropping query packet.` en rafales (162 depuis le boot du 11/12 03:50, deux pics 12:37/12:38).
**Cause identifiée** (tcpdump eth1) : `192.168.1.126` (réseau Freebox) émet des rafales de
requêtes mDNS **QU** (`_googlecast._tcp` en `[2q]`→`[5q]`) ; chaque QU consomme un slot de la
file unicast d'avahi (**128 en dur**, `AVAHI_MAX_UNICAST_QUEUE_ENTRIES`), et
`enable-reflector=yes` sur `allow-interfaces=br-lan,eth1` multiplie les copies.
**Gravité** : cosmétique — le mDNS multicast n'est pas touché.

**Choix de Christophe (11/12)** : garder le reflector, borner les rafales.
**Édition** : `/etc/avahi/avahi-daemon.conf`, bloc **`[server]`** :
`ratelimit-interval-usec=1000000` et `ratelimit-burst=20` (défaut 1000/s).
⚠️ **Piège** : ces clés ne sont acceptées **ni** dans `[rlimits]` **ni** dans `[publish]` par
cette version (0.9-rc5) — « Invalid configuration key … in group … », le démon **sort**.
`avahi-daemon --check` rend **rc 0 malgré une clé invalide** (aucune validation des clés) :
le seul contrôle fiable est un depart au premier plan `avahi-daemon --no-drop-root --debug`
(« Server startup complete »).
**Application** : après correction, `/etc/init.d/avahi-daemon start` ⇒ PID 29607,
« Server startup complete » ; service `enabled`. (Un premier restart avait échoué en boucle
de crash — 6 crashes — avant la correction.)
**Persistance** : `/etc/avahi/avahi-daemon.conf` **n'était pas** dans `sysupgrade.conf` ⇒ ligne
ajoutée (avec commentaire), sinon le réglage saute au flash.
**Témoin** : fenêtre de 150 s après reload — aucune requête QU observée (la rafale est
périodique), `No slot` resté à 162 ⇒ **témoin non encore exercé**, à confirmer au prochain pic.
**Rollback** : restaurer `/etc/avahi/avahi-daemon.conf.bak-20261211` +
`/etc/sysupgrade.conf.bak-20261211` puis `avahi-daemon --reload` (ou restart du service).

### 16/12/2026 — le rate-limit avahi était inopérant : règle nftables à l'entrée

**Constat** : warning revenu en rafales le 16/12 (~01:17-01:46), **1044** occurrences depuis le
boot `r43320` — le témoin du 11/12 est enfin exercé et il est **négatif**. Le réglage
`ratelimit-*` est bien présent et le service actif ; il ne peut pas agir sur ce chemin.
**Preuve source** (avahi v0.8/0.9-rc5) : `ratelimit_interval`/`ratelimit_burst` ne sont testés
que dans `avahi_interface_send_packet_unicast()` (`avahi-core/iface.c:580`) ; or
`reflect_legacy_unicast_query_packet()` (`avahi-core/server.c`) appelle directement
`avahi_send_dns_packet_ipv4/6` **sans** ce contrôle, et `allocate_slot()` est appelé **avant**
pour chaque requête QU entrante. Slots = **100** (`AVAHI_LEGACY_UNICAST_REFLECT_SLOTS_MAX`,
`avahi-core/internal.h:43`), tenus **2 s** ⇒ saturation dès ~50 QU/s entrants soutenus
(source côté Freebox, 192.168.1.126 le 11/12).

**Correctif (option A, choix de Christophe)** : borner l'**entrée** en nftables dans
`/etc/firewall.user` (déjà dans `sysupgrade.conf` l.3) :

```
nft insert rule inet fw4 input_wan iifname "eth1" udp dport 5353 counter limit rate 40/second burst 40 packets drop comment mdns-wan-ratelimit
```

En tête de `input_wan` (avant `Allow-WAN-UDP`), 40/s < 50/s : les slots ne saturent plus ;
le reflector continue de fonctionner. ⚠️ **Piège** : un commentaire `comment "!fw4: …"` dans
`firewall.user` casse le parsing (`busybox sh` retire les quotes, nft voit `!` nu ⇒
« syntax error, unexpected ! », et **tout** le fichier `firewall.user` est abandonné — Full
Cone et connlimit avec) : utiliser un commentaire sans `!` ni quotes.

**Vérifié** : `fw4 reload` rc 0, règle en tête de `input_wan` (handle 629), `fc_map` et
`my_connlimit` intacts, dernier warning 01:46:23 (avant reload), aucun depuis.
**Backup** : `~/retrait-firewall-user-20261216/` (`.avant` md5 c3c6fb77…, `.nouveau`).
**Rollback** : recopier `firewall.user.avant` puis `fw4 reload`.

## 11/12/2026 — `packet_steering` remis à `2` et `active_window_ns` à 1000000

**Contexte** : l'audit QoS live (11/12, lecture seule) a trouvé `packet_steering='0'`
(`rps_cpus=0` sur les 4 files d'eth1) et `active_window_ns='100000'`, alors que l'état
attendu était `'2'` / `1 000 000` (Christophe avait posé 1 ms avant le reboot de 21:08).
**Demande explicite de Christophe (11/12)** : remettre les deux valeurs.

**Édition** : `uci set network.@globals[0].packet_steering=2` ;
`uci set qos-mt6000.global.active_window_ns=1000000` ; `uci commit network` ;
`uci commit qos-mt6000`. Backups `/etc/config/network.bak-20261211` et
`/etc/config/qos-mt6000.bak-20261211` (md5 avant/après non relevés).
**Application** (par Christophe, les reload étant bloqués côté harnais) :
`/etc/init.d/packet_steering reload` puis `/etc/init.d/qos-mt6000 reload`.
**Vérifié** : `rps_cpus=f` sur rx-0..3 d'eth1 ; debugfs `cake_mq/active_window_ns=1000000` ;
`problems:[]` ; root `cake_mq 8009:` 850Mbit dual-srchost wash inchangé.
**Rollback** : restaurer les `.bak` + les deux mêmes reload.

## 11/12/2026 — `qos-mt6000 stats` : ECN live + `knobs_all` (dans l'image depuis `r43309`)

**Motif** : l'audit QoS du 11/12 a montré que l'ECN n'avait aucune contrepartie live
(`stats` ne lisait pas les filtres) et que `cake_mq/` expose des knobs non pilotés
(`tin_hold`, `active_release`, `active_hold`, `ewma_shift`, `v1_*`).

**Code (repo, 3 fichiers, +107/−4)** : `ecn_live()` lit `tc filter show dev $DEV <dir>` —
`clear` = prio 1 **et** prio 2 présents, `keep` = aucun, `partial` = un seul ; le JSON `live`
gagne `"ecn":{"egress","ingress"}` et `"knobs_all"` (scalaires numériques de `cake_mq/`,
`stats` exclu, non-numériques ignorés) ; deux `problems` si l'ECN live ≠ UCI (`enabled=1`
seulement). Page LuCI : ECN live affiché, section « Other cake_mq knobs ».
Tests : 221 réussis / 0 échec, `node --check` OK. Validé contre le vrai `tc` (exécution
depuis `/tmp` avant pose).

⚠️ **Le déploiement à chaud du 11/12 ne survivait pas au flash** — il a été commité
`7c9028eaa7`, poussé, CI `48890983908` **success**, puis **flashé `r43309-7c9028eaa7` (12/12)** :
le paquet de l'image porte désormais le script et la page (vérifié post-flash : `knobs_all`
présent, `"ecn":{"egress":"keep","ingress":"clear"}`, `"problems":[]`, table LuCI en place,
`active_window_ns=80000` et `rps_cpus=f` préservés). Si la page semble inchangée : vider le
cache (Ctrl+F5).
**Rollback** : re-flasher une image antérieure à `r43309` (les `*.bak-20261211` ont été
remplacés par l'image).

## 12/12/2026 — `active_window_ns` ramené à 80000 (choix de Christophe)

Valeur **80000 ns (80 µs)** retenue : « c'est ce qui me donne la meilleure latence »
(comparée à 1 000 000 / 100 000 essayés le 11/12). C'est un **choix délibéré**, pas un écart :
ne pas proposer de la changer. UCI et debugfs concordent (relevé 12/12). Le défaut noyau reste
1 ms et le défaut du paquet 250 µs — sans conséquence, l'option est toujours posée.

## 12/12/2026 — `qos-mt6000` : pré-contrôle des files TX avant `cake_mq`

Transposition de la veille pesa1234 (revue OddBlueDog : `verify_qdisc` de `sqm-scripts`
construit un ifb de test à 1 file ⇒ `cake_mq` refusé ⇒ repli cake simple). Chez nous
« SQM » = `qos-mt6000`, qui n'appelle pas `verify_qdisc` et ne retombe jamais en cake
(échec `tc` loggué + relecture de la qdisc, l.482-493). Le seul point transposable était
le **message** : une qdisc refusée pour cause de mono-file doit être dite avant `tc`.

**Code (repo)** : `tx_queue_count()` (compte `queues/tx-*` de `/sys/class/net/$DEV`,
croise avec `numtxqueues` de `ip -d link`, garde le plus petit — leçon veth du 27/08,
0 = inconnu) ; `check_tx_queues()` refuse `qdisc=cake_mq|cake-wnd` sur un device à
**une** file, avant `tc`, dans `do_start` **et** `do_check`. Compte inconnu ⇒ ne bloque
pas (`tc` reste l'autorité). Nouvelle variable `QOS_IP` (défaut `ip`).
Tests : 229/0, 5 cas neufs (1 file sysfs, `numtxqueues 1` seul, 2 files OK,
`device=ifb4eth1` mono-file refusé, `cake` simple non concerné).

**Déploiement à chaud (12/12)** : copie sur `/usr/lib/qos-mt6000/qos-mt6000.sh`,
backup `qos-mt6000.sh.bak-20261212` ; md5 identique au repo, `sh -n` rc 0,
`check` rc 0 (eth1 `numtxqueues 16`), qdisc live **non touchée** (aucun restart).
⚠️ Commit `4831e9136c`, CI `49013254505` success, **flashé `r43310`** : le pré-contrôle fait
partie de l'image (vérifié : `check_tx_queues` présent, `check` rc 0).
**Rollback** : `cp -p /usr/lib/qos-mt6000/qos-mt6000.sh.bak-20261212 /usr/lib/qos-mt6000/qos-mt6000.sh`.

## 13/12/2026 — `bridge-nf-call-*` remis à 0 (le sysctl.d ne tenait pas)

Constat (relevé 13/12) : `net.bridge.bridge-nf-call-iptables=1`, `-ip6tables=1`, `-arptables=0`
alors que `/etc/sysctl.d/*.conf` porte bien « disable bridge firewalling by default » avec les
trois à **0**. Cause : le fichier est appliqué **avant** le chargement de `br_netfilter` (les clés
`net.bridge.*` n'existent pas encore ⇒ écriture sans effet), puis le module, chargé plus tard
(refcount 0), applique les **défauts noyau = 1**.

Conséquence corrigée : une trame seulement **bridgée** (Wi-Fi ↔ LAN) traversait iptables/
ip6tables et **conntrack** ⇒ entrées créées/confirmées pour du trafic non routé, comptées dans
`my_connlimit` (2000). C'est exactement l'attendu violé du fil Zyxel/NSS (ici sans conséquence
fonctionnelle : pas de VPN/hairpin, mais du bruit et une table inutilement remplie).

**Pose** : `rc.local` (fin de boot, après le module) —
`modprobe br_netfilter` puis `sysctl -q -w net.bridge.bridge-nf-call-$n=0` pour iptables,
ip6tables, arptables. `sh -n` rc 0 ; les trois valeurs relevées à **0** après pose.
⚠️ `rc.local` est dans `sysupgrade.conf` ⇒ la correction survit au reboot ET au flash.
**Backup** : `/etc/rc.local.bak-20261213`. **Rollback** :
`cp -p /etc/rc.local.bak-20261213 /etc/rc.local` puis reboot (ou reposer les trois à 1).

## 13/12/2026 — Avis MediaTek `mt_wifi` (SAEnguine) : **sans objet ici** (mt76 + hostapd)

Avis de décembre 2026 (Mohammed al-Ramadany / vovaprova) : contournement d'authentification
WPA2/WPA3 « zero-key », PMF bypass, reboot à 2-3 trames et ~45 défauts mémoire dans le driver
**`mt_wifi` propriétaire** de MediaTek (testé sur Flint 2 en firmware GL.iNet stock 4.11.4,
`mt_wifi` 7.6.7.1) ; 5 CVE « wlan » du bulletin MediaTek (CVE-2026-79062, -68597, -68598,
-68599, -68603) visent ce même driver fermé.

**Verdict : non concernés**, vérifié en lecture seule le 13/12 sur `r43310` :
- `mt_wifi` **absent** ; ce sont `mt76` (+ `mt76_connac_lib`, `mt7915e`) qui portent le Wi-Fi ;
- **hostapd** fait le handshake en espace utilisateur (PID 2586, en ujail) — le chemin « login
  dans le noyau » n'existe pas dans l'image ;
- 2 BSS actifs (`phy1-ap0` 5G, `phy0-ap0`).

C'est la configuration que l'avis lui-même désigne comme **non affectée** (mt76 + hostapd).
Aucune mitigation à appliquer. Si une CVE touchait un jour `mt76` lui-même, elle arriverait par
les noyaux stables (on suit 6.18.66) — à revoir à chaque montée de noyau.

- **15/12 — LuCI Software : onglet Updates = 0 (dépôts tagués masqués pour les paquets installés)** :
  `apk list -u` = 0 et `apk upgrade --simulate` = rien, mais LuCI affichait **74 faux
  « updates »** (tous `@upstream` : busybox, dnsmasq-full, firewall4, curl, banip…), car
  `/usr/libexec/package-manager-call list-available` fait `apk query --available '*'` qui
  renvoie aussi les dépôts tagués `@upstream`/`@tiers`. **Patch** : filtre `jq` dans
  `list-available` qui masque les entrées dont toutes les `repositories` sont des dépôts
  tagués (lignes `@` de `customfeeds.list`) **pour les paquets déjà installés seulement** —
  les paquets non installés des dépôts amont restent visibles (installation LuCI inchangée).
  Vérifié : 7240 → 7166 entrées, **0 update LuCI**, `3proxy` non installé toujours présent ;
  74 paquets installés uniquement depuis l'amont n'ont plus d'entrée « available » (onglet
  Installed intact). `busybox ash -n` OK. ⚠️ Fichier possédé par `luci-app-package-manager` ⇒
  ajouté à `/etc/sysupgrade.conf` (l.67) pour survivre au flash. Sauvegardes archivées
  `~/retrait-package-manager-call-20261215/` (`package-manager-call.avant`,
  `sysupgrade.conf.avant`, `package-manager-call.v2`, md5 `36056e8a9b565d2b90c9af779ccfc5a3`).

- **15/12 — GRO tune + recovery (équivalent MilkFlint `features/tuning/bin/gro`)** :
  `/usr/sbin/gro-tune.sh` fige les réglages GRO d'`eth1` pour notre config (cake
  `split-gso` ⇒ mode **fraglist** : `gro on`, `rx-gro-list on`, `rx-udp-gro-forwarding off`,
  `gro_max_size`/`gro_ipv4_max_size` 65536 — valeurs déjà par défaut), une commande par
  fonctionnalité ; si le driver en refuse une, log `gro-tune` « could not apply… Will retry
  on the next reload », code 1 et port gardé dans `/var/run/gro-tune/ports`. Rappel =
  « next reload » : ligne `[ -x /usr/sbin/gro-tune.sh ] && /usr/sbin/gro-tune.sh` dans
  `rc.local` (après `ip route change default`) + hotplug `/etc/hotplug.d/iface/99-gro-tune`
  sur `ifup` de `wan`/`eth1`. Persisté : les 2 fichiers ajoutés à `sysupgrade.conf`
  (`/etc/rc.local` déjà). Vérifié live : rc 0, log notice `GRO on eth1: fraglist, UDP GRO
  forwarding off, up to 65536 bytes`, `ethtool -k`/`ip -d link` conformes, hotplug rc 0.
  Backups archivés `~/retrait-gro-tune-20261215/`. Rollback : retirer la ligne rc.local,
  les 2 entrées sysupgrade.conf, `/usr/sbin/gro-tune.sh`, `99-gro-tune`, `/var/run/gro-tune`.

## 16/12/2026 — `ifb4eth1` multiqueue (`cake_mq`) : prototype MilkFlint déployé

**Image** : `r43321-b7383aac0f` (15/12, CI `49660402128`, `999-711` sans `ifb_select_queue`).
**Déploiement** : `rc.local` l.56-74 — `ip link add ifb4eth1 numtxqueues 4 type ifb`
(fallback mono-file), root `cake_mq 2350Mbit diffserv4 dual-dsthost nat wash ingress ack-filter
split-gso rtt 10ms noatm overhead 14 mpu 64 memlimit 32mb` (fallback `cake` simple),
`clsact`, et `xps_cpus` = `1/2/4/8` sur `tx-0..3` (RPS actif sur eth1 ⇒ sélection de file par
XPS/CPU, le hack `ifb_select_queue` qui écrasait le choix noyau a été retiré de `999-711`).
La ligne `gro-tune` (l.63-65) et tout le reste sont conservés.
**Validation avant reboot** : sonde sur un ifb jetable `mqprobe` (4 files, `cake_mq` rc 0,
parent + 4 sous-cakes, XPS OK, supprimé). `sh -n`/`ash -n` OK.
**Après reboot** (02:32) : `ifb4eth1` `numtxqueues 4` ; `qdisc cake_mq 8007: root` + 4 enfants
`parent 8007:1..4` ; XPS `1/2/4/8` ; `eth1` `cake_mq 8001: 850Mbit` intact ; 8 mirred + 2 bpf
pref 5 ; `ecn_ingress=keep` ; règle `mdns-wan-ratelimit` présente, 0 warning avahi ; gro-tune OK.
**Backups** : `~/retrait-rc-local-mq-20261216/` (`.avant`, `.mq`) ; `/etc/rc.local.bak-20261216`
supprimé après validation. **Rollback** : restaurer `rc.local.avant` + reboot.
**À mesurer** : répartition des compteurs entre les 4 sous-cakes, débit multi-flux (2,5G filaire).

### 16/12/2026 — mesure débit multi-flux sur ifb4eth1 multiqueue (test encadré, temporaire)

Test librespeed `--server 50 --ipv4 --no-upload --no-icmp --simple` depuis le PC .230 (Wi-Fi 5G,
PHY 1733) ; marquage temporaire des flux de test en CS4 (règle nft `inet qosmark forward`
`ip daddr 91.199.118.184 tcp dport 443 ct mark set ct mark | 0x80000001`, supprimée après ;
table `qosmark` rendue **identique** md5 `ae2601f6…`) + filtre tc temporaire pref 16
`ctinfo` sur `ip src 91.199.118.184 tcp src 443`. Mesures :

| Cas | concurrence | débit | répartition Q1/Q2/Q3/Q4 |
|---|---|---|---|
| baseline CS0 (hors ifb) | 4 | 963 Mbit/s | — |
| baseline CS0 (hors ifb) | 8 | 1134 Mbit/s | — |
| marqué CS4 (via ifb) | 4 | 338 Mbit/s | 0 / 34,7 / 24,5 / 40,8 % |
| marqué CS4 (via ifb) | 8 | 376 Mbit/s | 27,3 / 23,5 / 21,7 / 27,6 % |

CPU par cœur ~20-47 % (aucun cœur saturé). La perte de débit (~3×) est le coût du chemin
`ctinfo + mirred + ifb + cake_mq` déjà mesuré le 15/12, pas un problème de répartition : les
4 sous-cakes servent bien (préf 16 = pref 21 = 542 347 pkt au tir 8 flux ; drops 0,03 %).
⚠️ **Découverte** : `match tcp src PORT 0xffff` (syntaxe des pref 12-15 de la variante B)
compile en `at nexthdr+0` et **ne matche jamais** (test : 0 pkt en 212 k pkt de flux TCP 443
depuis 91.199.118.184) ; `match u32 0x01bb0000 0xffff0000 at 20` (offset IP+20, IHL 5) matche.
⇒ les filtres TCP ciblés (jeu 3074/27015-27031) de rc.local l.154-157 sont **inertes** ;
correctif à porter (offset 20 ou `match ip sport`) — en attente d'accord.

### 16/12/2026 — correctif pref 12-15 (filtres TCP ciblés inertes)

**Cause** : `match tcp src PORT [mask]` compile par tc-u32 en `at nexthdr+0` qui ne matche
aucun paquet IPv4 réel (vérifié : 0 pkt sur 212 k pkt TCP 443 avec un filtre identique en
pref 16, alors que `at 20` matchait). **Correctif** : `u32 match ip protocol 6 0xff match ip
sport PORT mask` → compile en `00060000/00ff0000 at 8` (TCP) **+ port `at 20`** (offset IP
fixe, IHL 5, identique au layout du pref 16 prouvé sur trafic réel).
**rc.local** l.169-172 (backup `~/retrait-rc-local-tcpfix-20261216/` au format `.avant` ;
`/etc/rc.local` md5 `81269f82d35c60340c266c5b248a23c7`, `ash -n` OK) ; live : pref 12-15
remplacés (`tc filter del` + add) → 3074, 27015, 27016/0xfff8 (27016-27023),
27024/0xfff8 (27024-27031). `pref 20-27` et root `eth1` intacts. Rollback : recopier
`rc.local.avant` et refaire les 4 `tc filter add` d'origine.

## 16/12/2026 — suites du multiqueue ifb4eth1 : `bandwidth 2500Mbit` + `rps_flow_cnt=4096`

- **ifb4eth1 `bandwidth 2500Mbit`** (ex-2350) : `rc.local` l.66-67 (md5 `646ad79c…`,
  `ash -n` OK), appliqué à chaud par `tc qdisc replace dev ifb4eth1 root cake_mq bandwidth
  2500Mbit …` → `rc 0`, root et 4 sous-cakes affichent `2500Mbit` (les compteurs de la qdisc
  repartent à zéro, ceux du test sont déjà consignés). Backup :
  `~/retrait-rps-bw-20261216/rc.local.avant`.
- **`rps_flow_cnt=4096`** sur eth0/eth1 rx-0..3 et les 2 radios : via `uci set
  network.@globals[0].steering_flows='4096'` + `uci commit network` +
  `/etc/init.d/packet_steering reload` (aucune bidouille sysfs ; `packet-steering.uc -l`
  écrit la valeur sur tous les `rps_flow_cnt`, `rps_cpus` reste `f`). Vérifié : 4096 sur les
  4 rx d'eth1, eth0, phy1. `/etc/config/network` dans `sysupgrade -l` (keep.d). Diff réseau :
  seule ligne `option steering_flows '4096'`. Backup : `~/retrait-rps-bw-20261216/network.avant`.
- Post-changement : `eth1` root `cake_mq 850` intact, 8 mirred, lien UP, gw OK.
**Rollback** : `rc.local.avant` + `uci delete network.@globals[0].steering_flows` + commit +
reload packet_steering (+ `tc replace` 2350 ou reboot).

**Persistance validée au reboot du 16/12 02:59** : `ifb4eth1` `numtxqueues 4`, root et
4 sous-cakes `cake_mq 2500Mbit`, XPS 1/2/4/8 ; `eth1` rx-0..3 `rps_cpus=f` +
`rps_flow_cnt=4096` (`uci get network.@globals[0].steering_flows` = 4096) ; `eth1` root
`cake_mq 850Mbit` intact ; 8 mirred + 2 bpf ; filtres TCP corrigés (`match 0c020000 at 20`,
proto 6 at 8) ; qosmark 16 règles ; règle `mdns-wan-ratelimit` ; `gro-tune` OK.

### 16/12/2026 — décision : garder `cake-wnd` (pas de retour à `cake_mq` nu)

Choix de Christophe (16/12). `qos-mt6000.global.qdisc='cake-wnd'` = `cake_mq` + `wnd_clamp=1`
(module param global) : sur-ensemble de `cake_mq` (à 0, cake est byte-for-byte stock ; coût =
un `READ_ONCE` par paquet). Avec l'ingress `ifb4eth1` multiqueue 2500 Mbit (sous la ligne,
drops/overlimits observés au test), la condition d'armement (COBALT drop/CE sur ingress →
clamp de fenêtre dans les ACK sur l'egress `eth1`) est redevenue atteignable ; avant, avec
cake simple au-dessus de la ligne, il était inerte par construction. Compteurs live depuis le
boot : `wnd_flagged/cuts/raises/clamped = 0` (inert tant qu'aucun drop n'a lieu).
Rollback si besoin : `uci set qos-mt6000.global.qdisc='cake_mq'` + commit + reload service
(le service remet `wnd_clamp=0`).


## 16/12/2026 — `qos-mt6000` : option `rx_dim_per_ring` (page LuCI « QDMA RX moderation »)

Paquet `87a4d2bfca` (noyau `999-9940`, `23ac5d8b64`), poussé, CI `49705488822` — **non flashé**.
- Option UCI `qos-mt6000.global.rx_dim_per_ring` (0/1, défaut livré `'0'` ; un
  `/etc/config/qos-mt6000` existant sans la clé lit le défaut 0). `start` l'écrit (comme
  `qdma_tx_dim`) dans `/sys/module/mtk_eth/parameters/rx_dim_per_ring` **après** le qdisc.
- `1` sans le paramètre noyau ⇒ refusé par `validate` : `check` et `start` échouent **avant**
  `tc qdisc replace` (même garde ajoutée à `qdma_tx_dim`, noyau sans `999-2731`). `0` sans le
  paramètre = no-op silencieux.
- `start`/`reload` (procd, trigger fichier config + `ifup` wan) réapplique la valeur ; `stop`
  ne remet ni `rx_dim_per_ring` ni `qdma_tx_dim` à 0 (réglages d'interface, pas un armement
  lié au qdisc — contrairement à `wnd_clamp`).
- `status` : ligne `rx_dim_per_ring=Y|N` ou « absent (noyau sans 999-9940) » ; `stats` : JSON
  `config.rx_dim_per_ring` (entier) et `live.rx_dim_per_ring` (0/1 ou `null`) ; `problems` :
  divergence config/live, ou config 1 + paramètre absent.
- Page LuCI : onglet *Root qdisc*, liste « QDMA RX moderation » (off = un DIM pour tous les
  anneaux RX / on = un DIM par anneau) + ligne dans le tableau Live.
- `1` n'a d'effet que sur SoC avec RSS + registre de délai par anneau (MT7986) ; le paramètre
  reste booléen (0644, `Y`/`N`). Témoin : `/sys/module/mtk_eth/parameters/rx_dim_per_ring`.

## 16/12/2026 — `nload` ajouté à `/etc/persistent-packages.list`
Installé par `apk add nload@upstream` (paquet amont tagué ; dépendance `libstdcpp6`), nom **nu**
`nload` ajouté à `/etc/persistent-packages.list` (l.5 ; `99-reinstall-packages` essaie nom nu,
puis `@tiers`, puis `@upstream`). Fichier préservé au flash (`sysupgrade.conf`). Backup
`~/retrait-persistent-packages-20261216/` (`persistent-packages.list.avant`). Rien d'autre à
faire : le paquet est déjà installé, la réinstallation n'a lieu qu'après un flash.

## 16/12/2026 — `overhead` 14 → **18** sur le root `eth1` (`mpu 64` inchangé)
Mesure directe sur le tronçon `eth1` ↔ Freebox (192.168.1.21 ↔ 192.168.1.254, tcpdump `-e`,
pings unitaires) : en-tête Ethernet **14 o** untagged (aucun 802.1Q/PPPoE sur notre trafic),
FCS **4 o** non comptés par `overhead 14`, trame RX minimale Freebox **64 o** (plancher Ethernet)
⇒ `overhead 18 mpu 64` = `max(IP + 18, 64)`. `eth1` annonce MTU 1600 mais la Freebox fragmente
au-delà de 1500. Appliqué live par UCI (`qos-mt6000.global.overhead='18'`) + `reload` (tc qdisc
replace, sans retrait) ; `tc qdisc show dev eth1` = `… overhead 18 mpu 64 …`, `problems:[]`.
`ifb4eth1` aligné aussi à **18** (rc.local l.66-67, `tc qdisc replace` appliqué ; `sh -n` OK ; backup `~/retrait-overhead-ifb-20261216/rc.local.avant`).

**MPU** : `mpu 64` reste correct (trame minimale mesurée 64 o FCS inclus) ; avec `overhead 18`, cake calcule `max(IP+18, 64)` ⇒ un paquet IP minimal (28/40 o) est bien ramené à 64 o, sans double comptage. Pas de VLAN mesuré ⇒ pas de `overhead 22`. Backup
`~/retrait-overhead-18-20261216/qos-mt6000.avant`. Rollback : `uci set qos-mt6000.global.overhead='14'`
+ commit + reload.

### 17/12/2026 — règle mDNS WAN : `40/s burst 40` → **`20/s burst 20`**
Après le flash `r43328` (17/12), **40 warnings avahi** restaient depuis le boot, en rafales
(02:12:55 ×8, 02:15:49 ×8, 02:16:50 ×8, 02:19:05/40/55…). La règle était bien présente et
active (compteur 2127 en 16 min) : c'est le bucket `40/second burst 40` qui laisse passer jusqu'à
~120 requêtes sur 2 s (burst 40 + recharge 80) pour 100 slots avahi tenus 2 s.
Édité `/etc/firewall.user` l.13 : `limit rate 20/second burst 20 packets` (max ~60/2 s) ;
`fw4 reload` rc 0, règle en tête de `input_wan` (compteur 0), `fc_map`/`my_connlimit` OK, SFO
intact (`flow_offloading=1`/`_hw=0`, `ft` sans `flags offload`), `cake_mq` inchangé.
Backup `~/retrait-firewall-user-20261217/firewall.user.avant`. Rollback : recopier + `fw4 reload`.

### 18/12/2026 — règle mDNS WAN : `limit` sans `over` = inversé ⇒ corrigé
**Symptôme** : 42 warnings avahi le 18/12 à 01:30:27 (58 depuis le boot). **Cause** (source noyau,
`net/netfilter/nft_limit.c` `nft_limit_eval()`) : une expression `limit` **sans** `over` ne
matche que les paquets **dans** le quota (`NFT_BREAK` au-delà) ⇒ `limit rate 20/second burst 20
packets drop` droppait les ≤ 20/s et **laissait passer toute la rafale excédentaire** vers
`Allow-WAN-UDP` → avahi. Même mécanique que la règle banIP (`limit rate over …`).
**Correctif** : `/etc/firewall.user` l.13 → `… counter limit rate over 20/second burst 20 packets
drop comment mdns-wan-ratelimit` (seuls les excédents matchent, donc sont droppés). `fw4 reload`
rc 0 ; règle en tête de `input_wan` visible avec `over`, compteur 0 (témoin à exercer au
prochain pic) ; `fc_map`/`my_connlimit` présents ; SFO intact (`flow_offloading=1`/`_hw=0`, `ft`
sans `flags offload`).
Backup `~/retrait-firewall-user-20261218/firewall.user.avant` (md5 6acab98d…). Rollback :
recopier + `fw4 reload`. **Permanent** : `/etc/firewall.user` est en `sysupgrade.conf` l.3 ; le
contenu live (connlimit + Full Cone + règle mDNS `over`) est aussi copié dans le dépôt
(`package/network/config/firewall/files/firewall.user`) pour être livré dans l'image (commit `cef79c1e78`).

## 17/12/2026 — banIP : nettoyage (500 012 → 158 912 éléments)
**Constat** : banIP 1.9.2-r1 actif (`S95banip`), 39 sets / 500 012 éléments, reload boot 2 min 12 s ;
entrant quasi muet (fw4 droppe déjà), sortant utile (hagezi, feodo, spamhaus, threat, webclient) ;
`urlhaus` sauté (« no valid auth-key ») ; `ban_country='fr'`/`ban_region='RIPE'` sans effet (feed
`country` non sélectionné) ; `ban_allowlist` en `option` + fichier parasite
`banip.allowlist192.168.8.230 ` (espace final) ; blocklist = 4 IP LAN auto-ajoutées (échecs de
login internes) ; `/etc/config/banip.apk-new` résiduel.
**Nettoyage appliqué** (UCI + fichiers + `/etc/init.d/banip reload`) : feeds retirés `firehol4`
(208k), `uceprotect1` (164k), `uceprotect2`, `uceprotect3` (53k), `bogon` (v4+v6 78k), `urlhaus` ;
options `ban_country`, `ban_region`, `ban_allowlist` supprimées ; `banip.blocklist` vidé ;
fichier parasite et `banip.apk-new` supprimés. Restent 22 feeds (dont `firehol1-3`, `becyber`,
`cinsscore`, `debl`, `dshield`, `etcompromised`, `feodo`, `hagezi`, `spamhaus`, `threat`,
`webclient`…), `ban_feedinout='hagezi'`, `ban_bcp38='1'`, `ban_autoblocklist='1'` inchangés.
**Vérifié** : `reload` rc 0, actif, **158 912 éléments / 33 sets / 68 règles**, allowlist uplink
auto conservée (`192.168.1.0/24`, v6 `/64`), `_outbound` intact (5 feeds `goto _reject`), 4 règles
`bcp38`, aucun log d'erreur.
**Backup/tarball** : `~/retrait-banip-20261217.tar.gz` (+ dossier `~/retrait-banip-20261217/` :
`banip.config.avant`, `banip.blocklist.avant`, `banip.allowlist-stray.avant`).
**Rollback** : recopier `banip.config.avant` → `/etc/config/banip`, `banip.blocklist.avant` →
`/etc/banip/banip.blocklist`, puis `/etc/init.d/banip reload`.

### 17/12/2026 — `banip` 1.9.2-r1 → **2.0.0-r1** par `apk add banip@upstream`
Simulation (`--simulate`) : seule la mise à jour de `banip` (1.9.2-r1 → 2.0.0-r1 depuis `@upstream`),
aucune dépendance. Appliqué : backend 2.0.0-r1 (frontend LuCI déjà 2.0.0-r1), config
`/etc/config/banip` conservée (conffile, défaut livré en `.apk-new` supprimé avec
`banip.allowlist.apk-new`). Apporte les **bursts réglables** (`ban_icmpburstlimit`,
`ban_synburstlimit`, `ban_udpburstlimit`, défaut 5/5/5 — visibles au `status`) et les feeds
**`abuseipdb`** / **`threatfox`** (non activés ; `threatfox`/`urlhaus` demandent une clé abuse.ch).
Après `start` (post-upgrade) : actif, **148 901 éléments / 33 sets / 68 règles**, mêmes 22 feeds,
uplink allowlist auto, `bcp38` OK. ⚠️ **Ne survit pas au flash** : l'image porte encore
`banip 1.9.2-r1` (feed fork) ⇒ refaire `apk add banip@upstream` après un flash (ou bumper le
paquet du fork). Backup : `~/retrait-banip-20261217.tar.gz` (`etc-banip-avant/` + `config-banip`).
Rollback : restaurer `/etc/banip/*` et `/etc/config/banip` depuis le dossier, puis
`apk add banip=1.9.2-r1` (version du fork) si besoin de revenir au paquet d'origine.

**17/12 — `ban_udpburstlimit='32'`** (`uci set banip.global.ban_udpburstlimit='32'`, commit).
⚠️ **`reload` ne suffit pas** : en action `reload`, `banip-service.sh` ne rappelle pas `f_nftinit`
si la table existe déjà (le `status` affiche 32 mais la règle nft restait `burst 5`). Il faut
**`/etc/init.d/banip restart`** : règle vérifiée `meta l4proto udp ct state new limit rate over
100/second burst 32 packets counter name cnt_udpflood drop`, `status` `burst (icmp/syn/udp):
5/5/32`, actif 149 555 éléments. Backup config avant : `~/retrait-banip-20261217/`
(`config-banip.avant-burst`). Rollback : remettre l'option absente/5 + restart.

## 17/12/2026 — `cake_mq` : `tin_cap` porté à **90** en UCI (`qos-mt6000`)

**Constat avant** : `tin_cap` était **absent de `/etc/config/qos-mt6000`** ⇒ jamais écrit au
debugfs ⇒ valeur live **0 = inactif** (contrairement au « 100 » qui figurait en doc le 10/12 ;
`v2_spare_pct` aussi absent de l'UCI, mais le défaut module est 100 ⇒ live 100).
**Modification** (demande explicite de Christophe) :
`uci set qos-mt6000.global.tin_cap='90'` + `uci commit qos-mt6000`, dry-run `check` OK
(`printf '90' > /sys/kernel/debug/cake_mq/tin_cap`), `/etc/init.d/qos-mt6000 reload` rc 0.
**Relevé** : `tin_cap=90`, `tin_share=1`, `rebalance=2`, `v2_spare_pct=100`, `flow_weight=1`,
`sync_time_ns=200000`, `active_window_ns=80000` ; root `cake_mq 8001:` intact (`overhead 18
mpu 64`), chaîne complète (`ifb4eth1`, mirred, qdma scheduler + cap armé, eth0 5 files).
**Rôle** : avec `tin_share=1`, plafonne le seuil des tins limités (Bulk/Voice/Video) à 90 % de
la part de l'instance ⇒ ≥ 10 % garanti pour les tins inférieurs (couple documenté Segalmen ;
à 100, quand la part passe sous 50 % — ≥ 3 files actives — Video peut prendre 100 % de
l'instance). `v2_spare_pct=100` laissé tel quel (v2 borné par construction, débit max).
**Périmètre** : n'agit que si ≥ 2 files TX actives (`new_rate < rate`).
**Rollback** : `uci delete qos-mt6000.global.tin_cap` + commit + reload, ou backup
`~/retrait-qos-tincap-20261217/config-qos-mt6000.avant`. `/etc/config/qos-mt6000` est dans
`/etc/sysupgrade.conf` (l.86) ⇒ survit au flash.
**Témoin** : `tin_capped` dans `/sys/kernel/debug/cake_mq/stats` sous charge multi-file.

**17/12 — `v2_spare_pct='100'` explicitement en UCI** (demande de Christophe, même procédure) :
`uci set qos-mt6000.global.v2_spare_pct='100'` + commit, `check` OK (`printf '100' >
/sys/kernel/debug/cake_mq/v2_spare_pct`), reload rc 0. Live : `tin_cap=90`, `v2_spare_pct=100`,
`tin_share=1`, `rebalance=2`, `flow_weight=1`, root intact, chaîne complète. Avant : knob non
listé dans l'UCI (valeur effective = défaut module 100 par chance) ⇒ désormais explicite et
persistant via `/etc/config/qos-mt6000` (`sysupgrade.conf` l.86). Rollback : backup
`~/retrait-qos-v2spare-20261217/config-qos-mt6000.avant` ou `uci delete
qos-mt6000.global.v2_spare_pct` + commit + reload.

**17/12 — `sync_time_ns` et `active_window_ns` remis à leur défaut noyau** (demande de
Christophe) : `sync_time_ns='200000'` (200 µs, déjà = défaut module `200*NSEC_PER_USEC`, inchangé)
et `active_window_ns='1000000'` (1 ms, défaut module `1*NSEC_PER_MSEC` ; ex-`80000`, choix de
Christophe du 12/12). `uci` + commit, `check` OK, reload rc 0. Live : `sync_time_ns=200000`,
`active_window_ns=1000000`, `active_hold=8`, `active_release=5`, `tin_share=1`, `tin_cap=90`,
`rebalance=2`, `v2_spare_pct=100`, `flow_weight=1` ; root `cake_mq 8001:` intact, chaîne
complète. Nota : le fichier défaut du paquet porte `active_window_ns='250000'` — ce n'est pas
le défaut noyau (1 ms) ; l'UCI live est désormais explicite à 1000000. Rollback : backup
`~/retrait-qos-sync-aw-20261217/config-qos-mt6000.avant`.

**17/12 — `bridger` : `bridge_local_rx` remis à **0** (défaut paquet)** (demande de Christophe) :
`uci set bridger.@defaults[0].bridge_local_rx='0'` + commit, `/etc/init.d/bridger reload` rc 0
(`ubus call bridger set_config`, vide les flux des ponts). Live : `bridge_local_tx='1'` (inchangé),
`bridge_local_rx='0'` ; daemon pid 2726, `respawn_count 0`, filtres BPF intacts sur `br-lan`
(`egress` : `bridger_input` pref 47872 + `snat_prog` pref 49152), `mat_status` client_bridge vide
(feature 2026-11-22 inerte). `/etc/config/bridger` dans `sysupgrade.conf` l.8 ⇒ survit au flash.
Effet : le trafic pont→routeur (local RX) n'est plus redirigé par BPF (`target_port=0` →
`TC_ACT_UNSPEC`, chemin pont noyau) ; le local TX reste accéléré. Rollback : backup
`~/retrait-bridger-rx-20261217/config-bridger.avant`.

## 18/12/2026 — A/B `active_window_ns` 1 ms vs 80 µs (upload Wi-Fi, restauré à 1 ms)
Test Waveform Wi-Fi + capture `~/bb-diag-20261218/` (`capture-05h.txt` = 1 ms, `capture-aw80000.txt` = 80 µs).
- **1 ms** (rapport 04-22-37) : A/A/A/A, bloat 10,5/15,4/24,0 ms, p95 lat 18,1/53,8/48,7, upload p95 53,8 max 94, bidi p95 48,7 max 236, débits qoo 865/599, baseline max 69,2.
- **80 µs** (rapport 04-53-41) : A/A/A/C, bloat 14,1/17,5/67,9, p95 lat 19,7/24,8/79,4, upload p95 24,8 max 33,1, **bidi p95 77,5 max 129,9**, débits qoo 831/602, baseline max 5,1.
- Capture upload : drops/s ~4,2-4,5 k et overlimits ~21-30 k dans les deux bras ; à 80 µs `overcommit` ÷4 (5 741 vs 22 503), files actives avec backlog 1,2 vs 2,2 en moyenne, mais backlog root max 612 Ko vs 392 Ko et `pk_delay` enfant max 17,2 ms vs 8,25 ms.
- Conclusion : passe unique par bras (variance) — amélioration apparente des pics upload à 80 µs mais **bidirectionnel dégradé en C** et files plus profondes ; `active_window_ns` **restauré à 1000000**. Backup `~/retrait-qos-aw-20261218/qos-mt6000.avant` ; `.bak` routeur supprimé.

## 18/12/2026 — A/B plafond montant 850 → 750 Mbit (`qos-mt6000.global.bandwidth`), REJETÉ, restauré 850
Test Waveform Wi-Fi (rapport 04-57-33) + capture `~/bb-diag-20261218/capture-bw750.txt` ; bras précédent 850/1 ms (04-22-37) et 850/80 µs (04-53-41).
- **750 Mbit** : total **C** (A/C/C/C), bloat 16,3/85,9/145,9 ms, p95 lat 24,4/186,4/254,3, upload max 323,5, bidi max 432,3 ; qoo ↓ 1 209 / ↑ **537** (vs 599 à 850) ; baseline propre (max 8,9).
- Capture upload (~10 s) : root 457 Mbit/s (vs 544 à 850), drops/s 4 740 (vs 4 519), **backlog max 1,18 Mo** (vs 392 Ko), **`pk_delay` enfant max 40,1 ms** (vs 8,25 ms), parts enfants 150 Mbit (750/5) vs 170-212 (850/4-5), `overcommit` 4 654.
- Cause : `cake_mq` divise le débit root par le nombre d'instances actives (`850/nact`, `750/nact`) ; baisser le root rétrécit la part de CHAQUE file enfant ⇒ files plus profondes, plus de drops/retransmissions, latence explosée malgré un débit offert plus bas. Le plafond agrégé n'est donc pas le levier : le problème est le **partage par file enfant** (hachage inégal des flux sur 5-7 des 16 files) et la redistribution `rebalance`/`v2_spare_pct`.
- **Restauré à `850Mbit`** (`uci set` + commit + reload rc 0, root live vérifié). Backup `~/retrait-qos-bw750-20261218/qos-mt6000.avant`, `.bak` routeur supprimé.

## 18/12/2026 — A/B `v2_spare_pct` 100 → 50 (850Mbit / 1 ms), pas de gain, restauré 100
Test Waveform Wi-Fi rapports 04-22-37 (spare 100) vs 05-00-44 (spare 50) ; capture `~/bb-diag-20261218/capture-spare50.txt`.
- **spare 50** : total **B** (A/B/A), bloat 8,4/46,5/22,1 ms, p95 lat 18,8/**64,1**/31,4, upload p95 63,6 **max 422,9**, uploadWarmup p95 17,7 max 37,2, bidi p95 32,2 max 135,9, recovery p95 12,9 max 37,3, baseline max 10,5 propre ; qoo ↓ 801 / ↑ 671 (vs 865/599 à spare 100).
- **spare 100** (réf. 04-22-37) : A/A/A/A, bloat 10,5/15,4/24,0, p95 18,1/53,8/48,7, upload max 94, bidi p95 48,7 max 236.
- Capture : trou de 26 s pendant upload/bidi (blocage de la boucle SSH de capture, probablement `iw station dump`/`tc` sous charge) — seuls baseline → début uploadWarmup exploitables : root 572 Mbit/s, drops/s 487, over/s 22 131, backlog max 1,0 Mo, `pk_delay` max 21,2 ms.
- Verdict : **pas de gain démontré** (upload B avec un pic à 422,9 ms ; bidi et recovery plus propres ; une passe par bras). `v2_spare_pct` **restauré à 100** (debugfs 100, root 850Mbit, reload rc 0). Backup `~/retrait-qos-spare50-20261218/qos-mt6000.avant`, `.bak` routeur supprimé.

## 18/12/2026 — `999-740` (split `cake_mq` cohérent) et flash `r43339-c6d4d7b6bb`

- **Commit** `c6d4d7b6bb` (`generic: 6.18: make cake_mq shared split coherent`), patch
  `target/linux/generic/hack-6.18/999-740-net-sched-sch_cake-make-cake_mq-shared-split-coherent.patch`,
  poussé sur `openwrt-6.18` ; CI **`50232712674`** (run précédent `50227437630` annulé).
- **Contenu** : échantillonnage propre par instance (`rb_last_sample`, `dt` local, hors
  `sync_lock`), vecteur de parts publié par le gagnant dans `rb_target` depuis un **seul**
  instantané d'activité (`rb_plan_state`), politique lourd/léger bornée (`spare` = part égale
  non réservée par les légères ; plus de double allocation v2 ni d'effondrement v1 à `floor`),
  lecture sérialisée sous `sync_lock`, `shared_tin_active`/`tin_nact_sum` cohérents, reset des
  champs `rb_*` dans `cake_reset`/`cake_config_replace`, reset `stats` complété (`demand`,
  `overcommit*`). Contre-expertise 2 axes : P0 (activité relue entre passes) et P1 (écrasement
  des cibles pendant lecture) corrigés avant commit ; P2 consignés dans le patch.
- **Flashé** : `r43339-c6d4d7b6bb` (noyau `6.18.66`, relevé SSH lecture seule 18/12, uptime 1 min).
- **Live vérifié** : knobs `rebalance=2`, `v2_spare_pct=100`, `flow_weight=1`, `tin_share=1`,
  `tin_cap=90`, `active_window_ns=1000000`, `active_hold=8`, `active_release=5`,
  `sync_time_ns=200000`, `ewma_shift=2` ; root `cake_mq 8001:` 850Mbit diffserv4 dual-srchost nat
  nowash ack-filter split-gso rtt 10ms overhead 18 mpu 64 memlimit 32Mb ; SFO intact
  (`flow_offloading=1`, `flow_offloading_hw=0`, `ft` sans `flags offload`).
- **Témoins de boot** : `stats` egress `syncs 4478`, **`overcommit 0`** (`overcommit_kbs_sum 0`),
  `saturated 186`, `demand 186`, `rate_kbs_sum 349896427`, `nact` majoritairement 1–2 (charge
  quasi nulle) ; ingress `syncs 0` (non exercé). ⚠️ Aucun test de charge post-flash : relire
  `overcommit` en **delta** pendant un upload réel pour valider le témoin ; les drops Cobalt BE
  (cible 500 µs × lots GSO à part d’instance) restent hors périmètre de `999-740`.

## 18/12/2026 — Options b9 armées à chaud et persistées dans `rc.local`

- **Constat initial** : les six options b9 étaient à `N` (défauts `bool=false` des patches ; aucun armement dans le repo, `/etc/modules.d`, `/etc/config`, `rc.local` ni `/proc/cmdline`).
- **Armées à chaud** (SSH, lecture de retour `Y`) : `bridge.wifi_fdb`, `bridge.defer_udp`,
  `neighbour.cached_xmit`, `nf_flow_table.upload_hash`, `mac80211.tx_segments` (tous `0644`).
  ⚠️ `defer_udp=Y` reste **inerte** tant que `br_netfilter` est chargé (présent au boot).
- **Persistance** : bloc ajouté en fin de `/etc/rc.local` (avant `exit 0`) qui écrit `1` dans les
  cinq sysfs si le paramètre est inscriptible ; `sh -n` rc 0 ; `/etc/rc.local` déjà dans
  `/etc/sysupgrade.conf` (l.2). Backup : `~/retrait-rc-local-20261218/rc.local.orig`
  (et `rc.local.new`) ; `.bak` routeur supprimé après validation.
- **Non activé** : `mt7915e.indexed_tokens` — `0444` (chargement seulement) et WED actif
  (`attaching wed device 0 version 2`) ; le patch garde `!mtk_wed_device_active`, donc reste `N`
  sans rechargement/reboot. Rollback : écrire `0` dans les cinq sysfs et retirer le bloc b9 de
  `rc.local` (copie `rc.local.orig`).

## 18/12/2026 — Flash `r43341-70d2a48bb9` et armement `999-741` (`rtt_track` / `rtt_interval` / `rwnd_clamp`)

- **Flash** : image `r43341-70d2a48bb9` (CI `50331429750` **success**, 18/12 18:59:45 UTC,
  3 h 07), noyau `6.18.66`. Contrôle SSH lecture seule : `rtt_track=N`, `rtt_interval=0`,
  `rwnd_clamp=0`, `rtt_wan` vide (défauts du portage), `banip`/`luci-app-banip` 2.0.0-r1, SFO
  (`flow_offloading=1`, `_hw=0`, `ft` sans `flags offload`), `cake_mq` root 850 Mbit et
  `ifb4eth1` 2500 Mbit, `overcommit 0` egress/ingress.
- **Armement à chaud (SSH, autorisé)** : `rtt_track=Y`, `rtt_wan=eth1`, `rtt_interval=200`,
  `rwnd_clamp=1` ; `wnd_clamp=Y` (999-723, `cake-wnd`) laissé intact — coexistence demandée.
  Lecture retour : `rtt_track=Y`, `rtt_wan=eth1`, `rtt_interval=200`, `rwnd_clamp=1`,
  `wnd_clamp=Y`.
- **Persistance** : bloc ajouté dans `/etc/rc.local` avant `exit 0` (écrit les 4 paramètres avec
  `printf` si `/sys/module/sch_cake/parameters` existe) ; `sh -n` rc 0 ; `/etc/rc.local` dans
  `/etc/sysupgrade.conf` l.2. Backup avant : `~/retrait-rc-local-20261218/rc.local.avant`
  (md5 `274a3343cded22e6afdefe7c4704abc9`) ; nouvelle copie md5
  `d6ac2aff1f94bc289dcde46b6e8070eb` ; `.bak` routeur supprimé après validation.
- **Témoin après deux `curl` router** : `rtt_stats=conns=13 ... slots=4096 iv_long=509
  iv_short=0`, `rtt_conns` liste 10+ connexions, `rwnd_stats ... ws=416 ...`. ⚠️ `wan=0 lan=0
  syn=0` et `rwnd_stats acks=0 rewritten=0` : le trafic CS0 router n’atteint pas `ifb4eth1`
  (mirred sélectif variante B, bulk hors ifb) ⇒ moitié download CAKE absente, RTT/rwnd non
  exercés sur bulk ; limite structurelle à qualifier avec trafic LAN/mirrored ou revoir le mirred.
- **Rollback** : `printf '0' > /sys/module/sch_cake/parameters/rwnd_clamp`,
  `printf '0' > /sys/module/sch_cake/parameters/rtt_interval`,
  `printf 'N' > /sys/module/sch_cake/parameters/rtt_track` ; restaurer la copie
  `rc.local.avant` (le bloc 999-741 seul peut aussi être retiré). `wnd_clamp` non touché.

### 18/12/2026 — mirred catch-all pref 30/31 : le bulk descendant entre dans `ifb4eth1` (999-741)

- **Motif** : la variante B ne dirigeait vers `ifb4eth1` que les DSCP restaurés (pref 20-27) ;
  le bulk CS0 (TCP 443…) contournait l'ifb ⇒ `rtt_stats wan=0 lan=0 syn=0`, `rwnd_stats
  rewritten=0`, `ifb4eth1` 0 paquet. `rtt_track`/`rwnd_clamp` étaient donc inertes sur le
  descendant.
- **Changement (live, SSH autorisé)** : ajout de deux filtres catch-all après pref 27 —
  `tc filter add dev eth1 ingress protocol ip prio 30 u32 match u32 0 0 action mirred egress
  redirect dev ifb4eth1` et `protocol ipv6 prio 31` idem. Pref 5 `bpf` (`ifb-local-bypass`,
  `TC_ACT_OK` pour les sockets locaux), pref 10-15 `ctinfo` et pref 20-27 restent inchangés.
  Le trafic terminé sur le routeur sort toujours avant le mirred (pref 5).
- **Persistance** : bloc autonome dans `/etc/rc.local` après le `fi` du bloc pref 10-27
  (idempotence `grep 'pref 31 u32'`, `sh -n` rc 0) ; commentaire du bloc mis à jour.
  `/etc/rc.local` md5 **`aa66f0588644f45222606c727b87b8dd`** ; `/etc/sysupgrade.conf` l.2 porte
  `/etc/rc.local`. Archive : `~/retrait-rc-local-mirred-20261218/rc.local.avant`
  (md5 `d6ac2aff1f94bc289dcde46b6e8070eb`, sans catch-all) et `rc.local.mirred-20261218`
  (md5 `aa66f0588644f45222606c727b87b8dd`). Fichiers temporaires `/root/rc.local.*` retirés
  après validation.
- **Témoin live (léger, aucun test de charge)** : `ifb4eth1` `Sent 31 642 774 bytes 24 258 pkt`
  (0 avant) ; `rtt_stats conns=1182 wan=1603 lan=1627 syn=32 evict=1 late=55 slots=4096
  iv_short=9418 iv_long=73840 iv_mean_us=6291` ; `rtt_conns` porte des `clamp` non nuls
  (ex. 2 034 688 / 4 337 664) ; `rwnd_stats conns=0 acks=376 rewritten=0 start=37 observed=2…`,
  `wnd_clamped=0`. ⚠️ `rewritten=0` sur ce trafic léger : les clamps sont calculés et posés
  (`start`, `rtt_conns`), mais aucune fenêtre annoncée > clamp n'a encore été abaissée ; un
  téléchargement LAN soutenu est nécessaire pour voir `rewritten>0`.
- **Invariants vérifiés** : pref 5 bpf + pref 10-27 présents ; root `eth1` `cake_mq 8001: 850Mbit`
  intact ; `ifb4eth1` `cake_mq 8007: 2500Mbit` ; SFO `flow_offloading=1`/`_hw=0` ;
  `ecn_ingress=keep` ; `/etc/rc.local` dans `/etc/sysupgrade.conf` ; `sh -n` rc 0 ; load 0,06.
  ⚠️ Débit descendant non re-mesuré (le chemin ifb a coûté 338-376 Mbit/s sur CS4 marqué le
  15/12) ; pas de test de charge sans accord.
- **Rollback** : `tc filter del dev eth1 ingress pref 30` puis `pref 31` (à chaud) ; restaurer
  `~/retrait-rc-local-mirred-20261218/rc.local.avant` (ou retirer le bloc catch-all pref 30/31).
- **Reboot vérifié 18/12 21:23** (uptime 0 min, load 1,05) : `rc.local` md5
  `aa66f0588644f45222606c727b87b8dd`, `sh -n` OK ; paramètres `rtt_track=Y`, `rtt_wan=eth1`,
  `rtt_interval=200`, `rwnd_clamp=1`, `wnd_clamp=Y` ; filtres pref 5 `bpf`, pref 10-15, pref 20-27
  et pref 30/31 (catch-all ipv4/ipv6) reposés ; `ifb4eth1` `Sent 1 065 905 bytes 1 730 pkt` ;
  `rtt_stats conns=90 wan=205 lan=208 syn=60 iv_short=423 iv_long=3542` ; `rwnd_stats acks=206
  rewritten=0 start=27` (fenêtres jeunes) ; root `eth1` `cake_mq 8001: 850Mbit` et `ifb4eth1`
  `8007: 2500Mbit` ; SFO `1/0`, `ecn_ingress=keep`.
- **Relevé après reboot (trafic réel accumulé)** : `rtt_stats conns=384 wan=4876 lan=4498
  syn=225 late=345 slots=4096 iv_short=50219 iv_long=17809 iv_mean_us=4683` ; `rwnd_stats
  conns=3 acks=29681 rewritten=26558 start=698 tighten=6 probe=7 dry=580 observed=1019
  elevated=19 spanned=19 single=565 single_high=169 paired=25 pair_hold=12` ; `rtt_conns`
  clamps non nuls (897 536 / 3 192 576 / 2 736 256 / 20 053 248) ; `ifb4eth1` `Sent 207 426 318
  bytes 146 814 pkt` (`dropped 0`, `overlimits 28454`). **Preuve d'action** : `rwnd_clamp` a
  abaissé 26 558 fenêtres ACK (~89 % de `acks`), les deux sens sont mesurés, le bulk descendant
  traverse bien `ifb4eth1`.

## 19/12/2026 — catch-all pref 30/31 RETIRÉ (régression débit single-flow) + retour AQL adaptatif

- **Symptôme** : librespeed single-flow plafonné (~211–239 Mbit/s IPv4, ~387–496 Mbit/s IPv6,
  Frankfurt comme Amsterdam), multi-flux 10 : 416/662 Mbit/s, Waveform ~988 Mbit/s.
- **A/B librespeed single-flow (Frankfurt, `--no-upload`)** : catch-all présent IPv4 211,14 /
  IPv6 478,30 ; catch-all retiré (seuls `pref 30/31` supprimés) IPv4 **954,11** / IPv6
  **1 032,39** Mbit/s. AQL statique vs adaptatif : aucun effet (211/478 vs 216/496) ; clamps
  ON/OFF : aucun effet en IPv4 (207/216), IPv6 dans le bruit.
- **Cause** : le catch-all faisait passer le bulk CS0 dans `ifb4eth1`/`cake_mq` ; un flux unique
  tient sur une seule file/cœur A53. Le catch-all (ajouté le 18/12 pour rendre 999-741 actif sur
  le bulk) est donc retiré ; conséquence : `rtt_track`/`rwnd_clamp` ne voient plus que les flux
  ciblés (jeux/DSCP) et sont de fait inertes sur le bulk CS0.
- **Changement (SSH autorisé, 19/12 ~01:36)** : retrait du bloc catch-all de `/etc/rc.local`
  (`sh -n` rc 0, md5 **`03a806a096e95134de2871f253a9561d`**, archive
  `~/retrait-rc-local-catchall-20261219/rc.local.avant` md5 `aa66f058…` →
  `rc.local.apres` md5 `03a806a0…`) ; `tc filter del dev eth1 ingress protocol ip prio 30` +
  `protocol ipv6 prio 31` (absents vérifiés) ; AQL remis en adaptatif : `uci delete
  qdma-autorate.main.wifi_ac_limits`, `wifi_ac_scale='50,75,100,100'`, commit + restart
  (`phy1` VO 1250/4250, VI 1875/6375, BE/BK 2500/8500) ; backup adaptatif
  `~/retrait-qdma-autorate-20261219/qdma-autorate.avant` (md5 `363aa348…`).
  `/etc/sysupgrade.conf` porte déjà `/etc/rc.local` et `/etc/config/qdma-autorate`.
- **Rollback** : remettre le bloc catch-all (archive `rc.local.avant`) ou `tc filter add` pref 30/31
  ; pour l'AQL, `uci set qdma-autorate.main.wifi_ac_limits='1500/3000,2500/5000,3000/6000,1500/3500'`.
- **Relevés** : `~/retrait-waveform-20261218/ls-*.json`,
  `~/retrait-mirred-catchall-20261219/`, `~/retrait-qdma-autorate-20261219/ls-*.json`.

### 19/12 02:18 — essai AQL 2500/5000 + radio total 6000 (valeurs page MilkFlint)

- **Appliqué (SSH autorisé)** : `uci set qdma-autorate.main.wifi_ac_limits='2500/5000,2500/5000,2500/5000,2500/5000'`
  + commit + restart (limites statiques phy1) ; écriture directe `2500/5000` pour les 4 AC et
  `aql_threshold=6000` (`printf`) sur **phy0 et phy1**. Live vérifié : `phy0`/`phy1`
  VO/VI/BE/BK `2500/5000`, `aql_threshold=6000`, `BC/MC 50000` (les writes debugfs renvoient
  `EINVAL` cosmétique, valeurs bien lues). ⚠️ `rc.local` n'est **pas** modifié : à rebooter il
  reposerait `2500/8500` + `aql_threshold=10000` sur les deux phys (le vecteur UCI statique
  garde phy1 à 2500/5000). Backup `~/retrait-aql-2500-5000-20261219/qdma-autorate.avant`
  (md5 `363aa348…`).
- **Tirs librespeed single-flow Frankfurt** (`--no-upload`) : IPv4 **840,05 Mbit/s** (ping 12,
  jitter 0,38), IPv6 **1 036,53 Mbit/s** (ping 12, jitter 0,22) — comparable à la référence
  post-catch-all (883/914 et A/B 954/1 032), pas de régression. Relevés
  `~/retrait-aql-2500-5000-20261219/ls-v{4,6}.json`.
- **Rollback adaptatif** : `uci delete qdma-autorate.main.wifi_ac_limits` + commit + restart ;
  `printf 10000 > /sys/kernel/debug/ieee80211/{phy0,phy1}/aql_threshold` et relancer
  `rc.local`/réécrire 2500/8500 (ou reboot).
- **19/12 ~02:22 — rendu persistant dans `rc.local` (demande Christophe)** : `aql_txq_limit_l=2500`,
  `aql_txq_limit_h=5000`, `aql_threshold=6000` (diff de 2 lignes, `sh -n` rc 0, md5
  **`275a54eaaf294103cde76140a85103aa`**, archive `~/retrait-rc-local-aql-20261219/rc.local.avant`
  md5 `03a806a0…` → `rc.local.apres`) ; UCI statique `2500/5000` ×4 conservée ⇒ cohérent au boot
  (phy0 et phy1 2500/5000, seuil 6000) ; live vérifié `phy0`/`phy1` 2500/5000 + `aql_threshold=6000`.
  Rollback complet : restaurer `rc.local.avant` + `uci delete wifi_ac_limits` + commit + restart.
- **19/12 ~02:35 — vecteur par AC (retour latence après « meilleur débit, hausse latence »)** :
  UCI `wifi_ac_limits='1250/2500,1875/3750,2500/4000,2500/4000'` + restart ; `phy1` VO 1250/2500,
  VI 1875/3750, BE/BK 2500/5000, `aql_threshold=6000` (`phy0` reste 2500/5000 ×4, seuil 6000) ;
  backup `~/retrait-aql-2500-5000-20261219/qdma-autorate.avant-vector-all`.
  **Librespeed complet Frankfurt** : IPv4 900,58↓/548,43↑, IPv6 930,55↓/537,64↑ Mbit/s.
  **Waveform** (`test-id 23a8d879-6b7f-4b06-b8f4-d9a775de4fb0`, grade A, unloaded 4 ms) :
  ↓ Active **+11 ms** (méd 14,1 ; 95e 30,2 ; max 56,4 ; jitter 5,6), ↑ Active **+6 ms**
  (méd 8,9 ; 95e 17,2 ; max 41 ; jitter 3), **950,7↓ / 503,4↑** — vs adaptatif 18/12 : ↓ +7 ms
  (méd 10,9 ; 95e 17,1 ; max 20,7 ; jitter 2,6), 810,9/503,8. Débit ↑ (950,7 vs 810,9) mais
  latence ↓ dégradée (un tir, variance 22 %). Relevés `~/retrait-aql-2500-5000-20261219/`.
- **19/12 ~03:05 — Waveform de contrôle (même état final, XPS `ifb4eth1` 1/2/4/8, RPS `eth1` `f`,
  catch-all absent)** : `test-id ecf355a0-c23f-4a56-b4ac-b737724bcd74`, grade **A**, unloaded 4 ms,
  ↓ Active **+6 ms** (méd 9,5 ; 95e 16,8 ; max 23,6 ; jitter 2,9), ↑ Active **+6 ms** (méd 9,2 ;
  95e 16,3 ; max 68,1 ; jitter 3), **1 029,8↓ / 529,8↑ Mbit/s** ⇒ latence download revenue au
  niveau de l'adaptatif (+7 ms, méd 10,9 ; 95e 17,1) avec le débit en plus. Relevé
  `~/retrait-aql-2500-5000-20261219/waveform-vector-final.txt`.

## 18/12/2026 soir — AQL Wi-Fi repassé en mode adaptatif (`qdma-autorate`)

- **Changement (SSH autorisé)** : `uci delete qdma-autorate.main.wifi_ac_limits` +
  `uci commit qdma-autorate` + `/etc/init.d/qdma-autorate restart`. `wifi_ac_scale='50,75,100,100'`
  redevient actif ; la base de départ est le plafond `rc.local` 2500/8500 (l'ancien démon a
  restauré `2500/8500` à son arrêt, puis le nouveau a lu `ceiling=2500/8500`).
- **Live vérifié** : UCI `wifi_ac_limits` absent, `wifi_ac_scale='50,75,100,100'`,
  `mode='scheduler'`, `wan_rate='850'` ; `phy1/aql_txq_limit` = VO `1250/4250`, VI `1875/6375`,
  **BE `2500/8500`**, BK `2500/8500` ; `phy0` = défauts `2500/8500` ; `aql_threshold=10000`.
  Logs : `limits restored to 2500/8500 (signal/service stop)`, `wifi mode: phy=phy1
  target=2000us tick=1s ceiling=2500/8500`, `depth=0us limits=2500/8500 action=inc`.
  Service `running`.
- **Invariants qdma_rl après restart** : `mode=scheduler capped=1 rate_mbps=2300 wan=1
  wan_capped=1 wan_rate_mbps=850 corrections=0 watchdog_ms=2000 trips=0` ; `sch1 en=1 wfq=1
  kbps=2300000` ; `q1 WAN max_kbps=850000` ; q3/q5 inchangés.
- **Backup / persistance** : `~/retrait-qdma-autorate-20261218/qdma-autorate.avant`
  (md5 `693b6ba32d6b262cb1eb502d03aa3533`, avec vecteur statique) et `qdma-autorate.apres`
  (md5 `363aa348cf203aa573ed74978025db65`) ; `.bak` routeur supprimé après validation ;
  `/etc/config/qdma-autorate` déjà dans `/etc/sysupgrade.conf` l.72.
- **Rollback statique** : `uci set
  qdma-autorate.main.wifi_ac_limits='1500/3000,2500/5000,3000/6000,1500/3500'` +
  `uci commit qdma-autorate` + `/etc/init.d/qdma-autorate restart`.

### 18/12/2026 soir — test Waveform en AQL adaptatif (PC .230, Wi-Fi)

- **Test** (Chrome sur le PC, Wi-Fi, `test-id=cb1069bd-548d-458c-974d-e084a207eee8`) :
  **grade A**, Unloaded **4 ms** (méd 4,0 ; 95e 4,7 ; jitter 0,6) ; **Download Active +7 ms**
  (méd **10,9** ; 95e **17,1** ; max **20,7** ; jitter 2,6) ; **Upload Active +6 ms**
  (méd **9,7** ; 95e **16,9** ; max **24,2** ; jitter 2,5) ; débit **810,9 / 503,8 Mbit/s**.
- **Tir précédent en AQL statique (même soirée)** : grade A, Unloaded 4 ms ; Download Active
  **+13 ms** (méd 16,7 ; 95e 29,5 ; max 43,1 ; jitter 5,2) ; Upload Active +6 ms (méd 8,3 ;
  95e 22,6 ; max 80,2) ; débit 873 / 611 Mbit/s. ⇒ en adaptatif, delta download réduit (+13 →
  +7 ms) au prix d'un débit un peu plus bas ; un seul tir chacun (variance 22 %).
- **Réaction AQL relevée pendant le download** : `phy1` BE `aql_pending` max **4 676 µs** ;
  station `f8:ac:65:25:46:44` BE `Q depth` **6 196 µs** ; le démon a abaissé les limites de
  `2500/8500` à `1822/6196` puis `1299/4424` (VO/VI/BK proportionnellement), puis les a
  restaurées à `2500/8500` à 23:54:56. Pendant l'upload, AQL bas (~60–300 µs) : le goulot est le
  root `eth1` (backlog 206 Ko) comme précédemment.
- **État** : mode **adaptatif conservé**, aucune modification de config ; relevés
  `~/retrait-waveform-20261218/adaptive/sample.log`.


## 19/12/2026 — A/B `cake-wnd` vs `rwnd_clamp` (3 bras, 2 tirs chacun)

- **But** : les deux mécanismes (`999-723` `wnd_clamp` et `999-741` `rwnd_clamp`) réécrivent la
  même fenêtre TCP et `cake_wnd_clamp()` s'exécute avant `cake_rtt_enqueue_skb()`. Bascules à
  chaud par `printf` sur `/sys/module/sch_cake/parameters/{wnd_clamp,rwnd_clamp}`, AQL adaptatif
  conservé, tests Waveform depuis le PC `.230` (Wi-Fi).
- **Résultats** (delta ; médiane ; 95e ; max ; jitter — download actif) :

| Config | Run | Download actif | Upload actif | Débit ↓ / ↑ |
|---|---|---|---|---|
| Les deux | 1 | +7 ms ; 10,9 ; 17,1 ; 20,7 ; 2,6 | +6 ms ; 9,7 ; 16,9 ; 24,2 | 811 / 504 |
| Les deux | 2 | +8 ms ; 11,3 ; 20,4 ; 27,3 ; 3,2 | *(Step 3 bloqué)* | 988 / — |
| `rwnd` seul (`wnd_clamp=N`) | 1 | +13 ms ; 11,8 ; 70,1 ; 134,8 ; 10,6 | +4 ms ; 8,2 ; 13,5 ; 28,0 | 1000 / 573 |
| `rwnd` seul (`wnd_clamp=N`) | 2 | +9 ms ; 12,8 ; 20,5 ; 31,8 ; 3,2 | +5 ms ; 8,6 ; 14,3 ; 27,4 | 856 / 564 |
| `cake-wnd` seul (`rwnd_clamp=0`) | 1 | +7 ms ; 9,8 ; 20,6 ; 36,1 ; 3,5 | +5 ms ; 9,1 ; 14,4 ; 23,8 | 991 / 538 |
| `cake-wnd` seul (`rwnd_clamp=0`) | 2 | +9 ms ; 11,9 ; 21,1 ; 28,9 ; 3,4 | +9 ms ; 8,5 ; 42,0 ; 127,6 | 990 / 533 |

- **Preuves de bascule** : `cake-wnd` seul ⇒ `rwnd_stats` figé (`acks=9 666 791`,
  `rewritten=1 662 221`), `wnd_clamped` 629 673 → **695 524** ; `rwnd` seul ⇒ `wnd_*` figés
  (`wnd_clamped=587 304`), `rewritten` +68 584 ; AQL adaptatif coupe/restaure ses limites dans
  les deux cas.
- **Conclusion / état** : plaque commune (médianes 9,8–12,8 ms, grade A partout, variance 22 %),
  aucun bras ne se détache ⇒ **aucun changement persistant** ; `wnd_clamp=Y` et `rwnd_clamp=1`
  restaurés, `uci qos-mt6000.global.qdisc='cake-wnd'` inchangé, AQL adaptatif inchangé.
- **Relevés** : `~/retrait-waveform-20261218/ab-wnd-off/` ; détail aussi dans
  `audit-patchs-20261101-20261218.md` §10.


## 19/12/2026 — campagne A/B jitter (leviers `cake_mq`, tous restaurés)

- **Contexte** : audit `@orchestrator` + captures synchronisées pendant Waveform (PC `.230`
  Wi-Fi) : jitter descendant = dent de scie AQL BE (0↔5000 µs, station BE max 5000), jitter
  montant = backlog/drops du root `cake_mq 8001:` par instance (partage `850/nact`, 3 instances
  actives ~605 Mbit/s < 850 ; `overcommit=0`, `saturated=demand=39 583`/44 237 ticks, drops
  +65 715, overlimits +354 671, backlog max 639 564 B sur 13 s). `qdma_rl` `corrections=0
  trips=0 wan_capped=1`.
- **A/B réalisés à chaud (debugfs, 2 tirs chacun, référence = état retenu)** :

| Levier | Essai | Résultat | Verdict |
|---|---|---|---|
| `aql_threshold` phy1 | 6000→5000 | ne borne pas (`pend`/station max 5004) ; tir1 ↓ +8 (méd 12,8 ; 95e 20,4 ; jitter 3,1), tir2 ↓ +3 (6,7 ; 11,4 ; 1,7) ↑ +4 (7,1 ; 15,8 ; 3,7) 703,5/515,7 | pas de gain, restauré 6000 |
| AQL BE/BK | 2500/5000→2500/4000 | ↓ +9 (méd 12,1 ; 95e 23,9 ; jitter 4,0) et +9 (11,8 ; 23,0 ; 4,2) malgré plafond 4004 µs | dégradé, vecteur restauré |
| `v2_spare_pct` | 100→50 | ↓ +4/+5, ↑ +7/+7 ; backlog 768 556 B, drops +170 110, overlimits +923 753 | pas de gain, restauré 100 |
| `v1_headroom_shift` | 2→1 | tir1 ↓ +6 (8,4 ; 18,6 ; jitter 4,1) ; tir2 ↓ +8 (10,2 ; 20,3 ; max 224,8 ; jitter 5,1) ↑ +7 (9,9 ; 16,3 ; max 64,7 ; 2,9) 979,9/540,3 ; drops +148 613, overlimits +699 627 | pas de gain, restauré 2 |
| `rebalance` | 2→0 (partage égal) | tir1 ↓ +8 (10,8 ; 21,7 ; 4,4) ↑ +11 (8,3 ; 46,2 ; max 322 ; 11,2) 1 065/413,8 ; tir2 ↓ +5 (8,6 ; 16,5 ; max 41,3 ; 3,0) ↑ +6 (9,3 ; 16,2 ; 2,5) 939,1/508,4 ; backlog 480 128 B, drops +95 951, overlimits +684 088 | pas de gain, restauré 2 |
| `ewma_shift` | 2→3 | tir1 ↓ +6 (9,9 ; 18,9 ; 4,0) ↑ +5 (8,0 ; 18,3 ; 3,5) 1 021,3/467,8 ; tir2 A+ ↓ +4 (7,1 ; 14,9 ; 2,8) ↑ +5 (8,2 ; 12,1 ; 2,1) 811,1/586,6 ; backlog 1 097 010 B, drops +103 897, overlimits +641 884 | pas de gain net, restauré 2 |
| `flow_weight` | 1→0 | tir1 ↓ +8 (11,8 ; 23,8 ; 4,9) ↑ effondré 40,7 Mbit/s ; tir2 ↓ +8 (12,0 ; 21,0 ; max 48,8 ; 4,0) ↑ +8 (10,5 ; 16,9 ; max 104,1 ; 3,8) 1 106,5/508,8 | dégradé, restauré 1 |

- **Conclusion** : aucun levier `cake_mq` ne bat la référence (↓ +6/+4, ↑ +6/+4, jitter 2,3–3,1）
  de façon reproductible ; le résidu d'upload est structurel (partage `850/nact` par instance,
  borné par les caps/AQM). État retenu inchangé (rebalance 2, headroom 2, ewma 2, spare 100,
  flow_weight 1, AQL vecteur + seuil 6000). Relevés : `~/retrait-rps-test-20261219/`,
  `~/retrait-aql-be4000-20261219/` (summaries `ab-*.txt`, captures `jitter-cap*.log`).


## 19/12/2026 — choix de Christophe : seuil AQL 5000 + BE/BK 4000 (appliqué)

- **Malgré l'A/B sans gain** (cf. campagne ci-dessus : seuil 5000 ↓ +8/+3, BE 4000 ↓ +9/+9),
  Christophe a demandé d'appliquer : `rc.local` `aql_threshold=5000` (md5
  `a54ebe60bc8d725dca3761e294a6e29a`, `sh -n` rc 0), UCI
  `wifi_ac_limits='1250/2500,1875/3750,2500/4000,2500/4000'` + `/etc/init.d/qdma-autorate restart`,
  seuils `phy0`/`phy1` 5000 posés à chaud.
- **Vérifié live** : `phy0` 2500/5000 ×4 ; `phy1` VO 1250/2500, VI 1875/3750, BE/BK 2500/4000 ;
  seuil 5000 sur les deux phys ; `qdma-autorate-aql phy1 … 2500/4000,2500/4000` en cours.
- **Rollback** : archives `~/retrait-aql-thr5000-be4000-20261219/rc.local.avant` (md5
  `275a54ea…`, seuil 6000) et `qdma-autorate.avant` (md5 `2bcd859a…`, BE/BK 5000/5000) :
  recopier `rc.local`, `uci set … wifi_ac_limits="1250/2500,1875/3750,2500/5000,2500/5000"` +
  `commit` + restart, `printf 6000` sur les deux seuils.

## 19/12/2026 — `v2_spare_pct` 100 → **50** appliqué (choix de Christophe)

- **Changement** : `printf 50 > /sys/kernel/debug/cake_mq/v2_spare_pct` (lu 50) + persisté
  `uci set qos-mt6000.global.v2_spare_pct='50'` + `uci commit qos-mt6000` (`/etc/config/qos-mt6000`
  dans `sysupgrade.conf` l.86 ; archive post-édition
  `~/retrait-spare50-20261219/qos-mt6000.apres` md5 `da87fe83…` ; rollback : `uci set
  qos-mt6000.global.v2_spare_pct='100'` + `commit` et `printf 100`).
- **Waveform dans cet état** (AQL seuil 5000 + BE/BK 4000 conservés, `test-id
  ce0b4350-e3b8-4510-a70f-df03da9619f1`) : grade **A**, unloaded 4 ms ;
  **↓ Active +7 ms** (méd 9,6 ; 95e 23,8 ; max 34,6 ; jitter 5,3), **↑ Active +6 ms** (méd 10,1 ;
  95e 16,5 ; max 41,7 ; jitter 2,6) ; **808,6 / 528,5 Mbit/s**. Le +5 ms de l'A/B spare 50
  (tirs 1-2 : ↓ +4/+5, med 7,7-7,8, jitter 2,4-2,7) **ne se reproduit pas** avec le seuil 5000 /
  BE 4000 actif ; cohérent avec variance 22 % et A/B initial sans gain net.
- **État retenu** : `v2_spare_pct=50` (**validé par Christophe 19/12** : « résultats en dessous des 10 ms », méd. ↓ 9,6 ms), seuil AQL 5000, BE/BK 2500/4000.

## 19/12/2026 — retour AQL seuil 6000 + BE/BK 5000 (sur demande de Christophe)

- Revert de l'essai seuil 5000 / BE-BK 4000 (appliqué 19/12 puis abandonné) : `rc.local`
  `aql_threshold=6000` (md5 `275a54ea…`), UCI `wifi_ac_limits='1250/2500,1875/3750,2500/5000,2500/5000'`
  (qdma-autorate md5 `2bcd859a…`) + restart ; seuils posés à chaud 6000.
- **Vérifié live** : `phy0` 2500/5000 ×4 ; `phy1` VO 1250/2500, VI 1875/3750, BE/BK 2500/5000 ;
  seuils 6000 ; démon `qdma-autorate-aql … 1250/2500,1875/3750,2500/5000,2500/5000`.
  **`v2_spare_pct=50` conservé** (UCI + live). Archives :
  `~/retrait-aql-retour-6000-20261219/` (`.avant` = état 5000/4000, `.apres` = 6000/5000).

### 19/12 — Waveform de contrôle : seuil 5000/BE 4000 (avant revert) puis seuil 6000/BE 5000 (état retenu)

- **Après reboot, seuil 5000 + BE/BK 4000 + `v2_spare_pct=50`** (`68a9fb70-dbfa-4cf7-a9ac-3fac2996ba4f`) :
  grade A, unloaded 4 ms ; ↓ Active +8 ms (méd 11,0 ; 95e 19,2 ; max 38 ; jitter 3,6),
  ↑ Active +7 ms (méd 9,7 ; 95e 19,2 ; max 33,6 ; jitter 3,7) ; 1 086,9 / 491,4 Mbit/s.
- **Après revert seuil 6000 + BE/BK 5000 + `v2_spare_pct=50`** (`d16417dd-3d66-46ec-82f9-f086cb61fbf4`) :
  grade A, unloaded 4 ms ; ↓ Active **+9 ms** (méd 12,4 ; 95e 24,1 ; max 35,2 ; jitter 4,4),
  ↑ Active **+5 ms** (méd 9,6 ; 95e 14,1 ; max 19,6 ; jitter 1,8) ; **1 190,8 / 516,0 Mbit/s**.
- **État retenu (19/12)** : AQL seuil **6000** + vecteur `1250/2500,1875/3750,2500/5000,2500/5000`,
  `v2_spare_pct=50` (validé). Variance 22 % : un tir ne tranche pas ; upload au meilleur niveau
  observé avec le seuil 6000.

## 19/12/2026 — `data_tx_count` (Sends per frame, mt76) = **7** validé

- **Paramètre** : `/sys/module/mt76_connac_lib/parameters/data_tx_count` (module `mt76_connac_lib`,
  1–31, défaut 15 ; patches `9999-b8`/`9999-cf`, port MilkFlint `0107`). Réglage « Sends per
  frame » de la page MilkFlint (valeurs offertes 10/7/4).
- **Essais Waveform** (AQL seuil 6000 + BE/BK 5000 + `v2_spare_pct=50`) :
  - 15 (état retenu, `d16417dd`) : ↓ +9 (méd 12,4 ; 95e 24,1 ; jitter 4,4), ↑ +5 (méd 9,6 ;
    95e 14,1 ; jitter 1,8), 1 190,8/516,0 — 1 tir.
  - 10 (`8db4dc4e`, `d3f15f5f`) : ↓ +10/+10 (méd 12,2/12,7 ; 95e 27,8/24,8 ; jitter 4,9/4,7),
    ↑ +7/+7 (méd 9,9/10,3 ; 95e 20,6/16,5), 967,3/488,5 et 1 065,7/488,1.
  - 7 (`29218645`, `628380a1`) : ↓ +8/+8 (méd 13,9/12,1 ; 95e 26,5/24,8 ; jitter 5,0/5,5),
    ↑ +4/+7 (méd 9,9/10,1 ; 95e 18,6/17,8), 1 061,1/439,3 et 936,6/484,3 (1er tir : unloaded
    rameau max 117 ms).
  - **Christophe valide 7** (19/12).
- **Persistance** : ligne `printf 7 > /sys/module/mt76_connac_lib/parameters/data_tx_count`
  dans `/etc/rc.local` après le bloc AQL (`rc.local` md5 `3c6558233e3d19139b6845f9bb6a2a2d`,
  `sh -n` rc 0, `/etc/rc.local` dans `sysupgrade.conf`) ; archive
  `~/retrait-txcount7-20261219/rc.local.avant` (md5 `275a54ea…`) / `rc.local.apres`.
  ✅ **Vérifié au reboot du 19/12 06:13** : `data_tx_count` relu **7** après démarrage (module chargé avant `rc.local`).
- **Rollback** : retirer la ligne de `rc.local` + `printf 15 > …/data_tx_count`.

## 19/12/2026 — onglet Wi-Fi LuCI + `qos-mt6000` (`dfdcaf3fb4`, **non flashé** ; CI `50486898914`)

- **But** (Christophe) : sortir de `rc.local` les réglages Wi-Fi (AQL, `aql_threshold`, AQM
  `fq_*`, `airtime_flags`, `data_tx_count`) pour les porter dans un onglet **Wi-Fi** de la page
  GL-MT6000 QoS, avec la carte complète MilkFlint (presets AQL + low/high custom, total radio
  auto/own/custom, sends per frame, switch `vo_aggr` On/Off via patch mt76 `9999-fs`, tokens
  indexés en lecture seule + note WED, table Live). `qdma-autorate.main.wifi_ac_limits` reste
  **complémentaire** : qos-mt6000 laisse `wifi_phy` (phy1) à qdma-autorate.
- **Paquet** : `qos-mt6000` options `wifi_*` (défauts livrés = prod 19/12 : `wifi_aql default`,
  `wifi_aql_threshold auto` ⇒ 6000, `wifi_data_tx_count 7`, `wifi_vo_aggr 1`, `wifi_fq_limit 4096`,
  `wifi_fq_memory_limit 33554432`, `wifi_fq_quantum 300`, `wifi_airtime_flags 3`) ; hotplug
  `ieee80211/40-qos-mt6000-wifi` (`ACTION=add`, attente 20 s du debugfs, `qos-mt6000.sh wifi`) ;
  action `wifi` (honore `enabled`) ; `stats` expose `config.wifi`/`live.wifi` et signale les
  écarts, `problems` compare les lignes nommées `VO/VI/BE/BK` du debugfs. Écritures debugfs par
  `printf`, EINVAL cosmétique ignoré, relecture jugée par `stats`.
- **LuCI** : onglet Wi-Fi (11 options `wifi_*`), option `wifi_ac_limits` dans la section QDMA,
  table Live Wi-Fi, note « WED actif » sur `indexed_tokens` (lecture seule).
- **Tests** : `package/qos-mt6000/tests/test-qos-mt6000.sh` = 487/0 (sh/dash/busybox ash),
  `node --check`, `sh -n`, `check-patch-hunks.py` rc 0 ; contre-expertise `@orchestrator`
  0 P0 / 4 P1 corrigés / P2 consignés.
- **Pas de changement live** : `r43341` inchangé, `rc.local` porte toujours les réglages
  (md5 `3c655823…`). Après flash d'une image contenant `dfdcaf3fb4` : vérifier le paramètre
  `vo_aggr` (défaut Y) et `data_tx_count=7`, poser les options UCI (déjà dans le fichier livré
  sur une install neuve ; conffile existant non régénéré ⇒ `uci set`), **puis** commenter les
  lignes Wi-Fi de `rc.local` (S95 passe après S26 et écrase l'UCI au boot). Voir README §Migration.

## 19/12/2026 — flash `r43342-dfdcaf3fb4` + fix `airtime_flags` (`6161e50e24`) + banIP 2.0.1 (`b31fde1ec0`)

- **Flash `r43342-dfdcaf3fb4`** (noyau 6.18.66) : Wi-Fi tab + patch `9999-fs` inclus
  (`/sys/module/mt76_connac_lib/parameters/vo_aggr` = 1 live). `stats` rc 0,
  `problems: []` ; `live.wifi` = `data_tx_count 7`, `vo_aggr 1`, `indexed_tokens 0`,
  `wed_enable 1` ; AQL phy0 2500/5000, phy1 vecteur qdma 1250/2500…, seuil 6000, AQM
  4096/33554432/300 ; qdisc inchangé ; `qdma-autorate` running.
- **`airtime_flags`** : debugfs se relit en symbolique `AIRTIME_TX (1)` / `AIRTIME_RX (2)` ⇒
  `airtime_val()` (TX=1, RX=2, numérique en direct) dans `stats` live et `problems` ; testé
  (491/0 sh/dash/ash), commit `6161e50e24`.
- **banIP 2.0.1** : test manuel le 19/12 (fonctions 2.0.1, sha256 `531cb5b3…`, actif 33 feeds
  ~150 770 él.) ; restauration au boot par `/root/banip-200-backup-20261219/restore-banip-functions-201.sh`
  appelé depuis `rc.local` (répertoire dans `sysupgrade.conf`) tant que le paquet est 2.0.0-r1.
  Portage commité `b31fde1ec0` (`package/net/banip/`, override local = 2.0.1-r1 repris de
  `openwrt/packages` `6a363fe6e903`) ; image suivante le livrera (LuCI afficera 2.0.1) —
  alors retirer la ligne `rc.local` et l'entrée `/root/banip-200-backup-20261219` de
  `sysupgrade.conf`.

## 19/12/2026 — migration Wi-Fi rc.local → UCI `qos-mt6000` faite en live

- UCI `qos-mt6000.global` posées (valeurs de prod) : `wifi_aql=default`, `wifi_aql_threshold=auto`,
  `wifi_data_tx_count=7`, `wifi_vo_aggr=1`, `wifi_fq_limit=4096`, `wifi_fq_memory_limit=33554432`,
  `wifi_fq_quantum=300`, `wifi_airtime_flags=3` ; `qos-mt6000.sh wifi` rc 0 (phy1 laissé à
  qdma-autorate, `qdma-autorate.main.wifi_ac_limits` inchangé).
- `/etc/rc.local` : blocs Wi-Fi retirés (AQL 2500/5000, seuil 6000, AQM fq_*, `data_tx_count=7`,
  `airtime_flags=3`), remplacés par un commentaire ; `sh -n` rc 0, md5
  `aa9118e73e3d105e128e6186967fa800`. Archive `~/retrait-wifi-rc-local-20261219/`
  (`rc.local.avant` `a4d23d10…` / `.apres` `aa9118e7…` ; `qos-mt6000.avant` `da87fe83…` /
  `.apres` `ea38f824…`).
- Relevé post-migration (image r43342) : valeurs appliquées OK ; `problems` transitoires
  `wifi_airtime_flags` (image sans `8da3081afa`) et `wifi_fq_*` (image sans `5f99d5c0f8`,
  lecture aqm réelle = `RW fq_limit 4096`). Corrigés dans les commits `8da3081afa` et
  `5f99d5c0f8` → disparaissent au prochain flash. Rebooter pour valider la persistance.

### 19/12 — AQL `wifi_aql custom 2000/4000` retenu (onglet Wi-Fi)

- 3 tirs Waveform état migré (`wifi_aql default` 2500/5000, seuil 6000, phy1 vecteur qdma) :
  ↓ +4/+3/+17 ms (méd 6,9/6,3/12,2 ; jitter 3,8/1,6/17,4), ↑ +8/+8/+7 (méd 11,2/5,6/11,1),
  débits ↓ 652/592/1 026, ↑ 513/172/502 — hétérogène (pic ↓ 318 ms, upload effondré au tir 2).
- 3 tirs `wifi_aql custom low=2000 high=4000` (`wifi_aql_threshold=auto` = 4800 ; phy1 toujours
  vecteur qdma) : ↓ +7/+6/+6 (méd 11,3/9,5/10,1 ; jitter 4,9/4,9/3,7), ↑ +6/+9/+8 (méd
  10,8/12,1/11,8 ; jitter 2,5/5,3/4,0), débits ↓ 1 023/909/1 074, ↑ 537/475/494 — bien plus
  homogène. Logs `~/retrait-wf-3tirs-20261219/`, `~/retrait-wf-custom2000-4000-20261219/`
  (`qos-mt6000.avant`/`.apres`). **Christophe garde 2000/4000** (19/12) : UCI `wifi_aql=custom`,
  `wifi_aql_low=2000`, `wifi_aql_high=4000`, `wifi_aql_threshold=auto` ; appliqué (`qos-mt6000.sh wifi`),
  phy0 AQL 2000/4000, seuil 4800 sur phy0/phy1. Retour arrière : `wifi_aql=default` + delete low/high.


## 19/12/2026 — post-flash `r43345-8da3081afa` et nettoyage des reliquats banIP

- **Flash** : image `r43345-8da3081afa`, noyau `6.18.66` ; `qos-mt6000` `stats` → `problem: null`,
  ECN `keep`/`keep`, SFO (`ft` sans `flags offload`), AQL phy0 2000/4000 + seuil 4800, phy1
  vecteur qdma, `data_tx_count=7`, `vo_aggr=Y`, `airtime_flags=3`.
- **banIP** : `banip-2.0.1-r1` livré par l'image (SHA `/usr/lib/banip-functions.sh` =
  `531cb5b3…` = `/rom`), actif 33 sets / 68 règles / 153 105 éléments.
- **Nettoyage** (19/12, sur demande) : ligne d'appel et commentaires `banIP 2.0.1` retirés de
  `/etc/rc.local` (md5 `aa9118e7…` → `2eef93a0…`, `sh -n` rc 0), entrée
  `/root/banip-200-backup-20261219` retirée de `/etc/sysupgrade.conf`, dossier
  `/root/banip-200-backup-20261219` supprimé. Archive hors ligne :
  `~/retrait-banip-reliquats-20261219/` (`rc.local.avant`, `sysupgrade.conf.avant`, dossier
  backup complet). Rollback : recopier ces fichiers + `sysupgrade.conf.avant`.

## 20/12/2026 — `ifb4eth1` passé à 16 files TX (`numtxqueues 16`, test « All »)

- **Demande** : tester l’option « IFB ingress TX queues = All » (forum pesa1234).
- **Live (20/12)** : filtres mirred `pref 20–27` retirés, `ifb4eth1` supprimé/recréé en
  `numtxqueues 16` (16 sous-files `cake` sous `cake_mq 2500Mbit`), XPS `1/2/4/8` répété sur
  `tx-0…tx-15`, `clsact` réajouté, filtres `pref 20–27` réattribués. `pref 5` eBPF et
  `pref 10–15` ctinfo intacts. Ping routeur OK.
- **`/etc/rc.local`** : `numtxqueues 16` + boucle XPS 16 files (`tx-15`), `sh -n` rc 0,
  md5 `b38d6631c6f1272a1d2f758e20e01fd6` (avant `2eef93a05454fe2bc7236a60484da760`).
  Backup routeur `/etc/rc.local.bak-20261220-ifb16` + archive hors ligne
  `~/retrait-ifb4eth1-16q-20261220/rc.local.avant`.
- **Rollback** : restaurer `rc.local.avant`, puis recréer `ifb4eth1` en `numtxqueues 4` avec
  XPS `1/2/4/8` (procédure symétrique ; filtres mirred identiques). NB : le bulk descendant
  ne traverse toujours pas `ifb4eth1` (mirred sélectif) — aucune mesure de débit associée.

## 20/12/2026 — recette nxhack persistée (RPS=0, IRQ eth réparties, mt76-tx restreint)

- **Demande** : persister la « Recette #1 » après A/B LibreQoS (PC Wi-Fi) sans gain net
  mesurable (+26,1 ms avant vs +27,8/+26,9 ms après ; bidir 16,4 vs 11,3/15,6 ms).
- **UCI** : `network.globals.packet_steering='0'` (avant `'2'`) ; `steering_flows='4096'`
  conservé. Backup `/etc/config/network.bak-20261220-nxhack` + hors ligne
  `~/retrait-nxhack-20261220/network.avant`.
- **`/etc/rc.local`** : bloc ajouté avant `exit 0` — RPS `0` sur `eth0`/`eth1`/`phy0-ap0`/
  `phy1-ap0`, IRQ `119→2`, `120/121→4`, `122/123→8`, `137→6` (IRQ 117 WiFi non touchée),
  `taskset mt76-tx phy0 → 0,1,3`. `sh -n` rc 0 ; md5 `68622c0787fe06214a1537e8649d59af`
  (avant `b38d6631c6f1272a1d2f758e20e01fd6`). Backup `/etc/rc.local.bak-20261220-nxhack` +
  hors ligne `~/retrait-nxhack-20261220/rc.local.avant`.
- **Live** : recette active (RPS 0, IRQ ci-dessus, `mt76-tx` 0-1,3). Validation post-reboot
  à faire. Rollback : restaurer `network.avant` + `rc.local.avant` (ou remettre
  `packet_steering='2'` et retirer le bloc rc.local), puis reboot.
- **Post-reboot 20/12 (23:39)** : RPS `0`, IRQ `119=2`, `120/121=4`, `122/123=8`, `137=6`,
  `mt76-tx phy0=0-1,3` bien réappliqués. ⚠️ les `napi/phy0-0` et `napi/mtk_eth-0` avaient été
  remis à `0-3` par le reload `packet_steering` post-rc.local (threads NAPI seuls concernés) :
  ajout d'un rappel différé `( sleep 5; taskset napi/phy0-0→2, napi/mtk_eth-0→0, mt76-tx→0,1,3 ) &`
  en fin de `/etc/rc.local` ; `sh -n` OK ; md5 `e2af899c170a38ddb3e72762606d7311`. Appliqué à
  chaud : `napi/phy0-0=2`, `napi/mtk_eth-0=0`, `mt76-tx phy0=0-1,3`. `ifb4eth1` 16 files,
  filtres `mirred 8` / `ctinfo 6` / `bpf 1` intacts.

## 21/12/2026 — correction nxhack du 06/12 appliquée

- **Source** : forum OpenWrt post #1388 (06/12/2024) — « Unlike ethernet napi, it seems that
  the CPU is fixed for mt76-tx » : `taskset -p -c 1 pgrep mt76-tx`, `phy0-10/12 → CPU1`,
  IRQ USB `128 → 1` (CPU0) ; `mtk_eth-5/-6` et RPS/XPS inchangés.
- **Adaptation à notre plateforme** : `mt76-tx phy0` `0-1,3 → 1` (CPU1) ; IRQ `128`
  (xhci-hcd:usb1) `f → 1` (CPU0) ; nos threads sont nommés `napi/phy0-0` (six, pas de
  `phy0-10/12`), laissés sur CPU2 ; `napi/mtk_eth-0` (pas de `mtk_eth-5/-6`) laissé CPU0.
- **`/etc/rc.local`** : `mt76-tx` passé à `-c 1` dans le bloc principal et le rappel différé ;
  ligne USB IRQ 128 `printf 1` ajoutée ; `sh -n` OK ; md5 `29e27e25200f270ce13f071111d97751`
  (avant `e2af899c170a38ddb3e72762606d7311`). Backup
  `/etc/rc.local.bak-20261221-nxhack6`.
- **Live vérifié** : `mt76-tx phy0=CPU1`, IRQ `128=1`, `napi/phy0-0=CPU2`, `napi/mtk_eth-0=CPU0`,
  ping OK.

## 21/12/2026 — variante B NAPI persistée (demande de Christophe)

- **Variante B** : `napi/phy0-0` répartis `CPU0/CPU2/CPU3` (2 threads par cœur), `napi/mtk_eth-0`
  flottant `0-3`, `mt76-tx phy0` reste `CPU1`. RPS `0`, IRQ `119=2`, `120/121=4`, `122/123=8`,
  `128=1`, `137=6`, `117=f` inchangés.
- **A/B LibreQoS** : pas de gain reproductible (B : A/B/B/B, un pic ↓ +39,6 ms) — conservée
  quand même sur demande explicite pour essais côté client.
- **`/etc/rc.local`** : blocs principal et rappel différé passés en variante B ; `sh -n` OK ;
  md5 `4cf67cfc98689bcc9b8d1d8e56898dde` (avant `29e27e25200f270ce13f071111d97751`).
  Backup `/etc/rc.local.bak-20261221-B` + hors ligne
  `~/retrait-nxhack-20261221-B/rc.local.avant`.
- **Reboot 21/12 03:03 validé** : `napi/phy0-0 = 0/2/3 (x2)`, `napi/mtk_eth-0 = 0-3`,
  `mt76-tx phy0 = 1`, `ifb4eth1` 16 sous-`cake`, `mirred 8`, ping OK.

## 21/12/2026 — `hash_type` RSS MTK forcé à `ipv4=7 ipv6=2` au boot (hotplug)

- **Demande** : appliquer `7/2` (meilleure répartition IPv6 mesurée) sans patch driver pour
  le moment, via hotplug.
- **Script** : `/etc/hotplug.d/iface/99-mtk-rss-hash` (0755), sur `ACTION=ifup` uniquement,
  si `/sys/kernel/debug/mtk_rss/hash_type` existe et diffère de `ipv4=7 ipv6=2` :
  `printf '7 2' >` + `logger -t mtk-rss-hash`. Pas de `exit` (scripts sourcés par hotplug-call).
- **Persistance flash** : ligne ajoutée à `/etc/sysupgrade.conf` ; backup hors ligne
  `~/retrait-mtk-rss-hash-20261221/` (`sysupgrade.conf.avant`, `99-mtk-rss-hash`).
- **Test** : `ACTION=ifdown` → reste `7 7` ; `ACTION=ifup` → passe à `ipv4=7 ipv6=2`.
- **Rollback** : supprimer le script + la ligne sysupgrade.conf (ou restaurer `.avant`).
  Note : le réglage debugfs n’est pas écrit dans `mtk_rss_init()`, le hotplug le rapplique à
  chaque ifup ; sans hotplug un reboot revient à `7 7`.

## 21/12/2026 — Test A persistant : `skbedit queue_mapping 12` sur `eth1` egress

- **Demande** : garder `queue_mapping 12` (parent `8001:d`) et le rendre persistant au reboot.
- **Mécanisme** : filtre `clsact` egress `eth1` `pref 100 matchall action skbedit queue_mapping 12`
  — additif, ne touche pas au root `cake_mq 8001:` de `qos-mt6000` ; `skbedit` pose
  `netdev_xmit_skip_txqueue` ⇒ contourne `mtk_tx_hash` et cible la txq 12 (parent `8001:d`).
- **`/etc/rc.local`** : bloc idempotent ajouté avant `exit 0` (création `clsact` tolérée,
  ajout seulement si `queue_mapping 12` absent ; suppression de l'ancien filtre pref 100 avant
  ajout). `sh -n` rc 0 ; md5 `0f0f7a3df1d948790735e11b61b8a500`
  (avant `4cf67cfc98689bcc9b8d1d8e56898dde`). Backups `/etc/rc.local.bak-20261221-testA12`
  + hors ligne `~/retrait-testA-12-20261221/rc.local.avant`.
- **Live vérifié** : `tc filter show dev eth1 egress` → `pref 100 matchall` +
  `skbedit queue_mapping 12 pipe` ; ping routeur OK.
- **Essai LibreQoS IPv6 (2 tirs, 21/12)** : tir 1 B +31,8 ms (↓ +31,5 B 594,7 ; ↑ +31,8 B 410,9 ;
  bidir +41,2 B) ; tir 2 B +49,7 ms (↓ +8,2 A 783,2 ; ↑ +49,7 B 359,8 ; bidir +31,2 B) —
  pas de gain franc vs variante B, forte variance. Dumps `~/lq-testA12-ipv6-{1,2}.txt`.
- **Rollback** : supprimer le bloc Test A de `rc.local` + `tc filter del dev eth1 egress pref 100`
  (ou restaurer le `.bak-20261221-testA12` et rebooter).

## 22/12/2026 — hotplug RSS passé à `ipv4=3 ipv6=6`

- **Demande** : persister `3/6` (essai live du 22/12, IPv4=3 CV 23,5 %, IPv6=6 CV 37,9 %)
  dans le hotplug.
- **Script** : `/etc/hotplug.d/iface/99-mtk-rss-hash` passe de `7 2` à `3 6`
  (comparaison `ipv4=3 ipv6=6`, `printf '3 6'`, logger `hash_type 3/6`). `sh -n` OK.
- **Backups** : hors ligne `~/retrait-mtk-rss-hash-20261222/99-mtk-rss-hash.avant-3-6` +
  routeur `/root/99-mtk-rss-hash.bak-20261222` (hors `/etc/hotplug.d/`).
- **Test** : hash forcé à `7 2`, `ACTION=ifup sh 99-mtk-rss-hash` → repasse à `ipv4=3 ipv6=6` ;
  live `3/6`, ping 0,184 ms. Ligne `/etc/sysupgrade.conf` inchangée.
- **Rollback** : restaurer `99-mtk-rss-hash.avant-3-6` dans `/etc/hotplug.d/iface/`.

## 22/12/2026 — `fc_map` retiré (Full Cone natif fw4 actif)

- **Constat live** : `firewall.@defaults[0].fullcone='1'` (LuCI-app-firewall), `nft_fullcone`
  chargé (refcount 2), règles `meta nfproto ipv4 fullcone` actives dans `dstnat_wan` et
  `srcnat_wan`. Le bloc `fc_map` de `/etc/firewall.user` faisait doublon (map 17→25 entrées,
  4 règles) → **retiré sur demande de Christophe**.
- **Suppression live non disruptive** : `nft delete rule` handles 555 (forward update @fc_map),
  556 (forward_wan accept udp dnat), 557 (dstnat dnat map @fc_map), puis `nft delete map
  inet fw4 fc_map` (map handle 86). Aucun reload fw4, aucun reboot.
- **`/etc/firewall.user`** : lignes 5-9 (bloc Full Cone `fc_map`) supprimées ; `my_connlimit`
  et règle `mdns-wan-ratelimit` conservés. Backups locaux :
  `~/retrait-fcmap-20261222/firewall.user.avant` + routeur `/etc/firewall.user.bak-20261222-fcmap`.
- **Vérifié** : plus aucune occurrence `fc_map` dans `nft list ruleset` ; règles natives
  `fullcone` toujours présentes ; `nft_fullcone` chargé ; ping 192.168.8.1 0,181 ms et
  1.1.1.1 2,662 ms OK.
- **Rollback** : recopier `~/retrait-fcmap-20261222/firewall.user.avant` dans
  `/etc/firewall.user` puis `fw4 reload` (ou `/etc/init.d/firewall reload`).

## 22/12/2026 — migration rc.local / sysupgrade.conf / hotplug RSS (post-flash r43348)

- **Point 1** : `/etc/hotplug.d/iface/99-mtk-rss-hash` retire de `/etc/sysupgrade.conf`
  (fichier désormais livré par le paquet `qos-mt6000` ; le listing sysupgrade restaurait
  l'ancien script 3/6 en masquant `/rom`). L'ancien fichier live (357 o, lignes `5-6` en dur)
  remplacé par la copie `/rom` (380 o, délègue à `qos-mt6000.sh rss-hash`, md5
  `7aa91ebd…` = `/rom`). Test `ACTION=ifup` → hash reste `ipv4=3 ipv6=6`.
- **Point 2** : `/etc/rc.d/S96qos-mt6000-system` ajouté à `/etc/sysupgrade.conf` (lien rc.d
  non recréé au flash). md5 sysupgrade.conf `456d3103…` (avant `d162f8a6…`).
- **Point 3** : `/etc/rc.local` nettoyé (md5 `9f008fc4…`, avant `0f0f7a3d…`) : blocs
  équivalents commentés/supprimés — XPS ifb4eth1 (l.56-60), variante B NAPI + RPS + IRQ +
  taskset + rappel différé + Test A (l.216-268) ; conservés : création ifb4eth1 (16 files),
  cake_mq 2500Mbit, clsact, mirred sélectif pref 10-27, bypass eBPF pref 5, b9, 999-741,
  ethtool pause, bridge-nf-call, mssforce. `sh -n` rc 0 ; `system-check` OK ; aucune ligne
  active restante `xps_cpus|smp_affinity|taskset|queue_mapping|rps_cpus` ; ping routeur OK.
- **Backups** : hors ligne `~/retrait-rc-local-sysupgrade-20261222/` (`rc.local.avant`,
  `sysupgrade.conf.avant`, `99-mtk-rss-hash.avant`, `*.apres`) + routeur
  `/root/rc.local.bak-20261222-sys`, `/root/sysupgrade.conf.bak-20261222`,
  `/root/99-mtk-rss-hash.bak-20261222` (hors `/etc/hotplug.d/`). Rollback : recopier les
  `.avant` puis re-copier l'ancien hotplug.
- **Note** : après `sysupgrade -k`, ces fichiers resteront préservés ; le service S96 reste
  seul poseur des réglages système (rc.local ne les répète plus).

## 23/12/2026 — snapshot QoS + `/etc/qos-mt6000/backup` dans sysupgrade.conf

- Snapshot pris sur le routeur (`qos-mt6000.sh snapshot`, 02:05:41) : `qos-mt6000.uci`
  (1 section, 39 options), `qosmark.uci` (15 sections, 97 options), `firewall.keys`
  (5 clés flow_offloading*), `date` ; dossier 0700, fichiers 600.
- `/etc/qos-mt6000/backup` ajouté à `/etc/sysupgrade.conf` (md5 `85f30ee0…`, avant
  `456d31038c0734d31efb198eb3d7ade7`) pour conserver la sauvegarde au flash.
  Archive hors ligne `~/retrait-sysupgrade-backup-20261223/` (`avant`/`apres`) ; copie
  `/root` retirée après validation. Ping routeur OK.

## 23/12/2026 — essai rtt 5ms puis tin_cap 0 (LibreQoS IPv6, 2 tirs chacun)

- Référence (rtt 10ms, tin_cap 90, image r43349) : tir 1 C +65,7 (↓ +9,8 A 743,3 ;
  ↑ +65,7 C 309,5 ; ↔ +27,8 A), tir 2 A +29,8 (↓ +8,9 A 700,0 ; ↑ +29,8 A 357,5 ;
  ↔ +38,8 B) — dumps `~/lq-r43349-ipv6-{1,2}.txt`.
- **rtt 5ms** (tin_cap 90) : tir 1 A +19,1 (↓ +8,2 A 733,0 ; ↑ +19,1 A 412,4 ; ↔ +17,2 A),
  tir 2 B +50,3 (↓ +10,3 A 719,6 ; ↑ +50,3 B 361,5 ; ↔ +28,9 A) — dumps
  `~/lq-rtt5-tincap90-{1,2}.txt`. Appliqué par UCI `rtt='5ms'` + reload (root replace).
- **tin_cap 0** (rtt 10ms) : tir 1 A +23,7 (↓ +8,8 A 691,2 ; ↑ +23,7 A 415,8 ; ↔ +43,4 B),
  tir 2 B +57,6 (↓ +8,4 A 667,2 ; ↑ +57,6 B 241,1 ; ↔ +47,0 B) — dumps
  `~/lq-rtt10-tincap0-{1,2}.txt`.
- Aucun gain reproductible : upload reste le facteur variable (A/C ou A/B selon tir), download
  stable A ; la variance domine. **Retour à la config de production** : rtt 10ms, tin_cap 90,
  tin_share 1 vérifiés live, ping 0,201 ms. Backup hors ligne
  `~/retrait-tincap-rtt-20261223/qos-mt6000.avant` (copie /root retirée).

## 23/12/2026 — essai bandwidth 450Mbit (upload) : 2 tirs LibreQoS IPv6

- Contexte : diagnostic montrant que la latence upload naît côté Wi-Fi montant du PC (cake_mq
  eth1 backlog=0 à 850Mbit, ping routeur 2,5-3,8 ms stable pendant l'upload).
- UCI `bandwidth='450Mbit'` + reload (root replace), 2 tirs : tir 1 **A +18,5 ms** (↓ +13,9 A
  841,5 ; ↑ +18,5 A 316,7 ; ↔ +22,7 A), tir 2 **A +16,3 ms** (↓ +10,8 A 838,3 ; ↑ +16,3 A 302,9 ;
  ↔ +35,8 B) — dumps `~/lq-bw450-ipv6-{1,2}.txt`. Upload latence faible et régulière, débit
  upload plafonné ~303-317 Mbps.
- Config restaurée : `bandwidth='850Mbit'` vérifié live, ping 0,2 ms ; backup hors ligne
  `~/retrait-bw450-20261223/qos-mt6000.avant` (copie /root retirée).

## 23/12/2026 — HFO du bridge retiré (`bridge_flow_offloading_hw='0'`)

- Contexte : essai de shaping `br-lan` (cake 800Mbit root, bridger arrêté temporairement).
- UCI : `firewall.@defaults[0].bridge_flow_offloading_hw='0'` (avant `'1'`) ; `bridge_flow_offloading`
  reste `'1'`, `flow_offloading='1'`, `flow_offloading_hw='0'`, gates inchangés. `fw4 reload`.
- Vérifié : `nft list flowtables` -> `ft` et `fb` sans `flags offload` ; ping 0,182 ms / 3,366 ms.
- `/etc/config/firewall` est dans `sysupgrade.conf` (persiste au flash). Backup hors ligne
  `~/retrait-bridge-hfo-20261223/firewall.avant` (copie `/root` retirée après validation).
- Rollback : `uci set firewall.@defaults[0].bridge_flow_offloading_hw='1'` + commit + reload.

## 23/12/2026 — fin de l'essai br-lan + règle : offload du bridge = celui du WAN

- Shaping `br-lan` retiré (`tc qdisc del dev br-lan root` → `noqueue`), `bridger` relancé :
  filtre egress `bridger_input` (pref 47872) de retour, ping 0,22 ms / 2,729 ms.
- Règle retenue (Christophe, 23/12) : **l'offload du bridge suit celui du WAN** ⇒ SFO sur les
  deux : `flow_offloading='1'`, `flow_offloading_hw='0'`, `bridge_flow_offloading='1'`,
  `bridge_flow_offloading_hw='0'` ; `ft` et `fb` sans `flags offload`. Ne jamais mettre HFO
  sur le bridge (`bridge_flow_offloading_hw='1'`).

## 23/12/2026 — `codel_target_us 10000` persistant dans rc.local

- Demande : cible CoDel Wi-Fi à 10 ms (défaut 20 ms) sur tous les phys.
- Live (puis reboot) : `printf 'codel_target_us 10000\n' > /sys/kernel/debug/ieee80211/phy*/aqm`
  ajouté dans `/etc/rc.local` avant `exit 0` (boucle sur `phy*/aqm`, `[ -w ]`).
  `sh -n` OK ; rc.local md5 `311b9b1a459fa2e0afec90f751c0ca8a` (avant `9f008fc4e7f4c1209d576d394313594c`).
  `qos-mt6000`/LuCI ne gèrent pas cette clé (seulement fq_*) ; `codel_interval_us` reste 100000.
- Backups : hors ligne `~/retrait-codel-target-20261223/rc.local.avant` (+`.apres`) ; copie
  `/root` retirée après validation. `rc.local` est dans `sysupgrade.conf` (persiste au flash).
- Rollback : retirer le bloc `codel_target_us` de rc.local (ou restaurer `.avant`), ou écrire
  20000 dans `phy*/aqm`.

## 23/12/2026 — compromis descendant filaire : `cake` LAN 950 Mbit/s (qdma-autorate)

- Contexte : audit/essais miroir global `ifb4eth1` (rejeté : 20-50 % de débit download perdu) ;
  file filaire mesurée sur `eth0` tx queue 6 (`parent 1:7`, `cake 8005 unlimited`, backlog ~941 Ko).
- Appliqué : les 5 queues LAN (`queues 3,4,5,6,8` de qdma-autorate → parents `1:4,1:5,1:6,1:7,1:9`)
  passent en `cake bandwidth 950Mbit besteffort dual-dsthost noatm overhead 18 mpu 64 rtt 10ms split-gso memlimit 32Mb`
  au lieu de `cake unlimited besteffort dual-dsthost`. Mesure port filaire 1G : ~690-710 Mbit/s
  download, LibreQoS download +19,6 à +87 ms selon tirs (contre +87/+127 ms en unlimited) ;
  pings routeur/v4/v6 inchangés (max ~10 ms).
- Persistance (hors paquet, préservée au flash via `/etc/sysupgrade.conf`) : option UCI
  `qdma-autorate.main.lan_cake_bandwidth='950Mbit'` (vidable pour revenir à unlimited) +
  `/etc/init.d/qdma-lan-shaping` (S99, après `S99qdma-autorate`) et son lien rc.d +
  `/etc/hotplug.d/iface/99-qdma-lan-shaping` (réapplique après restart qdma-autorate).
  `/etc/init.d/qdma-autorate` du paquet reste d'origine ; repo non modifié. Backups :
  `~/retrait-lan-shaping-20261223/`.
- Rollback : `uci delete qdma-autorate.main.lan_cake_bandwidth; uci commit qdma-autorate`, restaurer
  l'init, puis `tc qdisc replace dev eth0 parent 1:x cake unlimited besteffort dual-dsthost` pour
  x=4,5,6,7,9 (ou reboot).

## 26-28/12/2026 — session QoS/PC/extension, IPv6 relay + bcp38 + DNS, bridger, WED/indexed, qdma

### QoS routeur et PC
- Routeur : `qos-mt6000.global.bandwidth='790Mbit'` (90 % du plafond montant réel mesuré ~878 Mbit/s : speedtest 875/878, speedtest-go 830-849, Cloudflare direct 775-837), `memlimit='8mb'`, `rtt='20ms'`, `wash='0'`, `v2_spare_pct='75'` (UCI), `tin_cap='90'`, `ecn_egress/ingress='keep'`, `rtt_track='1' rtt_interval='200' rwnd_clamp='1'`.
- `queue_setup_script='cake_ingress'` actif (vérifié 28/12) : egress `cake_mq 8001` root 790Mbit identique + IFB **`ifb4wan` cake 100Gbit `ingress`** (`ingress_bandwidth='unlimited'`, pref **40 matchall mirred** sur eth1 ingress ; stats 4,3 Go / 3,2 M pkt). Le script `cake_ingress.qos` est dans le paquet (commit `5b9fa0cf4a`, poussé) ; `mt6000_QOS-script.sh queue-setups list` montre `cake_ingress` et `cake_mq`.
- PC : cake Wi-Fi `wlp0s12f0` **790Mbit diffserv4 triple-isolate egress nat no-ack-filter split-gso rtt20 overhead18 mpu64** actif (`cake-qos.service`, script `/usr/local/bin/cake-qos.sh` sans `ack-filter` depuis 26/12 08:43 ; backup `~/retrait-cake-pc-wifi-20261226/`). **Cake filaire `enx` DÉSACTIVÉ** (`fq`, `cake-qos-wired.service` disabled, dispatcher NM retiré ; script conservé sans ack-filter) : actif il double le shaping PC+routeur → LibreQoS navigateur upload D (+263 ms) / bidir F (+577 ms) ; sans lui A/A/A. Rollback/backups `~/retrait-pc-cake-autostart-20261226/`, `~/retrait-cake-pc-wired-noack-20261226/`.
- Extension Chrome `~/lq-override-extension` : `inject.js` = adaptateur `WebSocketPingAdapter` dont le WebSocket + RTT vivent dans un Web Worker (les longtasks JS ne gonflent plus le RTT) ; `ping()` planifié dans le worker (batch 4 streams) ; durcie 27/12 : `inject.js` top-level (class/const lexicales globales) pour que l'ancien script ne puisse plus masquer la classe même si la règle DNR ne bloque pas ; `bidir-streams.js` retiré (n'a pas corrigé l'asymétrie). Détails et mesures → `audit-bufferbloat-20261223.md` §26-28/12.

### qdma-autorate / conduit DSA eth0
- `qdma-autorate.main.lan_dev` **doit rester `eth0`** (conduit DSA 16 TX queues). Essais : `br-lan` = 1 seule queue, `lan5` = `tc qdisc replace dev lan5 root mq` → `RTNETLINK answers: Not supported`, log `LAN qdisc setup on lan5 failed`, contrôleur wired arrêté, `qdma_rl` rate retombé à 0 ; rollback `eth0` + `qdma-lan-shaping start`.
- Chaîne : `eth0` `mq 1:` + cake via `qdma-lan-shaping` (lancé par `rc.local` + hotplug iface) : `1:4` (q3=lan2) 95Mbit, `1:5` (q4=lan3), `1:6` (q5=lan4), `1:7` (q6=lan5), `1:9` (q8=lan1) 950Mbit, rtt 10ms, memlimit 32Mb ; `qdma_rl` : `mode=scheduler capped=1 rate_mbps=2300`, `sch1=2300000 kbps`, `wan_rate=850`, `weight=10`, `trips=0`.
- Mapping DSA↔QDMA : `QID = 3 + ds->index` ; p0=lan2→q3, p1=lan3→q4, p2=lan4→q5, p3=lan5→q6, p5=lan1→q8 ; p4 inexistant, p6=CPU/conduit.
- Reboot : `qdma-autorate` (S99) repose ses cake `unlimited` ; `qdma-lan-shaping` (rc.local boucle + hotplug `99-qdma-lan-shaping`) remet 95/950.

### bridger
- `/etc/config/bridger` : **`bridge_local_tx='1'` + `bridge_local_rx='1'`** (rx remis 27/12, commité ; défaut paquet rx=0). Options runtime disponibles : `bridge_local_tx`, `bridge_local_rx`, `blacklist`, `set_device_config` (`redirect`, `client_bridge`), `mat_status` (ubus) ; pas de réglage du code eBPF ni de la priorité `47872` sans rebuild. Reload : `uci commit bridger && /etc/init.d/bridger reload` (ubus `set_config`).
- Version `bridger` pin **`8c0806b72d`** (2026-11-22, bump `36e0dce529` inclus dans `r43359-244ff0d860`) : contient `7a0d64fcab83` (erreur netlink remontée `NL_STOP` → repli sur conduit) et `2a2d1261d12e` (essaie le device le plus externe de la chaîne d'abord). Vérifié live : flux ponté PC Wi-Fi ↔ clients filaires `.100/.101` → règles `flower pref 47875` sur **`eth0` ingress**, `skip_sw`, **`in_hw in_hw_count 1`**, `mirred redirect phy1-ap0`, créées/supprimées automatiquement par flux ; `bridger_input` pref 47872 sur ports LAN/br-lan ; `vlan_filtering=0`.

### WED / indexed_tokens (essais 26/12, état final Y/N)
- Fichiers de chargement : `/etc/modules.d/mt7915e` et `/etc/modules.conf` ; backups `~/retrait-wed-off-20261226/`.
- Tests : `wed_enable=N indexed_tokens=Y` → **échecs d'authentification Wi-Fi** (`hostapd: did not acknowledge authentication response`, aucun client) ; `wed_enable=N indexed_tokens=N` → Wi-Fi stable (3 stations), donc le coupable est `indexed_tokens=Y` actif, pas WED off ; `wed_enable=Y indexed_tokens=Y` → WED actif, `indexed_tokens` ignoré par conception (`!mtk_wed_device_active()`), Wi-Fi stable.
- État final : **`wed_enable=Y indexed_tokens=N`** (WED actif, param `0444` chargement seulement ; ne pas réactiver `indexed_tokens=Y`). Patch `9999-fp` porté fidèlement (diff vs MilkFlint `0265` : seules adaptations base 7.2 `dev`/`mdev` et décrément phy tokens, tests KUnit non portés).

### IPv6 relay + bcp38 + DNS (28/12, persistant après reboot)
- Backup initial : `~/retrait-ipv6-passthrough-20261228/` (`dhcp.avant`, `network.avant`, `firewall.avant`, `etat-avant.txt`) ; état conservé `etat-relay-bcp38-on/`.
- Avant : `dhcp.lan` `ra=server` (préfixe routeur `2a01:e0a:ee2:7e01::/64`, ULA) + `ban_bcp38=1` ; `wan6` avait déjà `master/relay` + `ip6prefix 7e01::/64` statique ; LAN clients recevaient `7e01` via RA serveur.
- Après : `dhcp.lan` = `ra/dhcpv6/ndp='relay'` + **`dns='fdbe:c2e9:9b6b::254'`** (réécriture RDNSS), `wan6` `master=1` + relay ; les clients récupèrent **directement le préfixe Freebox `2a01:e0a:ee2:7e00::/64`** (PC `2a01:e0a:ee2:7e00:fd5c:72f4:319d:a9c`), odhcpd NDP proxy installe les `/128 dev br-lan` ; `network.wan6.ip6prefix 7e01` conservé (adresse `7e01::254` sur br-lan).
- **bcp38** : compatible avec le relay **si** les `/128` existent (`fib saddr . iif check missing` : sans route `/128`, la route du préfixe `7e00::/64` pointe `eth1`, mauvais `iif` → drop, compteur qui grimpe ; avec `/128 dev br-lan` → passe). Constaté : compteur 8 paquets au boot avant apprentissage puis stable 0 croissance ; ping forcé source `7e00` 0 % perte, curl HTTP 200. ⚠️ bascule `ban_bcp38` = **`banip restart`** (pas `reload`, qui laissait les règles `fib` en place).
- **DNS** : sans réécriture, le RDNSS Freebox `fd0f:ee:b0::1` est relayé → clients utilisent le DNS Freebox (récursion IPv4) → test-ipv6 « ISP DNS server uses IPv6 = bad », 9/10. Avec `dhcp.lan.dns='fdbe:c2e9:9b6b::254'` (SmartDNS [::]:53), `rdisc6` n'annonce que `fdbe:c2e9:9b6b::254` ; clients reconnectés → **test-ipv6 10/10** ; librespeed IPv6 Clouvider 895,45 ↓ / 455,66 ↑ Mbit/s, ping 10 ms/jitter 0,07.
- `banIP` final : `2.0.1-r2` frontend / `2.0.1-r1` backend, 33 sets ~171k él., `ban_bcp38='1'`, `ban_nftcount='1'`, `ban_map='1'` (`cnt_bcp38` 8 pkts stable ; `banip report` et GeoIP map OK) ; le paquet `bcp38` séparé est inutile.
- Routing : table main unique, `default via 192.168.1.254 dev eth1 features ecn_low`, `table 100` + `ip rule 100` = hairpin-route uniquement (TCP/UDP depuis br-lan vers IP publique), pas de PBR/multi-WAN/VPN → symétrique.

### MTU 9000 LAN (28/12, UCI permanent + live)
- But : jumbo frames 9000 sur le LAN uniquement ; WAN `eth1` et `wan`/`wan6` inchangés (`mtu 1600` / `1500`).
- `/etc/config/network` : `@device[0]` br-lan `mtu='9000'` + `mtu6='9000'` ; `lan.mtu='9000'` ; 5 sections `config device` ajoutées pour `lan1`…`lan5` avec `mtu='9000'` ; **le `mtu` explicite de `eth0` a été retiré le 28/12** (section `device` `eth0` sans option `mtu`) pour que DSA élève le conduit et notifie le port CPU MT7530. `eth1` reste `mtu='1600'`.
- ⚠️ Détail DSA/MT7530 : `dsa_user_change_mtu()` n'appelle `dsa_port_mtu_change(cpu_dp, …)` que si le MTU du conduit change pendant le changement d'un port utilisateur ; `mt7530_port_change_mtu()` n'agit que sur le port CPU (registre GMACCR global, jumbo). Fixer `eth0` à 9004 dans l'UCI avant les ports sautait cette notification. Après retrait, dmesg au boot : `eth0 jumbo-mtu old_mtu=1504 new_mtu=9004` (DSA), `rx_buf_len=9216`.
- Live appliqué : `ip link set eth0 mtu 9000` → lan1..5 → br-lan ; liens : `eth0 9004` (driver ajoute 4), `br-lan/lan1-5 9000`, IPv6 `conf/*/mtu` = 9000 (eth1 1500). dmesg `jumbo-mtu: computed rx_buf_len=9216`, `rx_buf_len=9216` ; le changement MTU sur eth0 redémarre les anneaux partagés (eth1 flappe ~0,4 s puis revient UP, route par défaut OK).
- Note : `eth0` affiche 9004 (arrondi driver `need_update=0`), sans effet ; Wi-Fi AP `phy0-ap0`/`phy1-ap0` restent MTU 1500. **Persistance vérifiée après reboot le 28/12 19:30** : `eth0 9004`, `br-lan/lan1-5 9000`, `eth1 1600`, v6 mtu LAN 9000 / eth1 1500, dmesg `rx_buf_len=9216` (anneaux partagés ⇒ eth1 aussi à 9216), route par défaut + ping Freebox OK.
- **Test jumbo 28/12 21:15-21:19 (PC filaire `enx000ec660a532`, MTU 9000 temporaire)** : échec **au-delà de 1500 octets Ethernet** dans les deux sens (ping payload 1472 IPv4 OK ; 1500 payload / 1600 / 2000 / 4000 / 8000 / 8972 → 100 % perte). PC → routeur : les trames jumbo n'atteignent pas `eth0` (capture tcpdump sur eth0 : aucun paquet `2328`/PC MAC correspondant). Routeur → PC : `rx_crc_errors` du NIC USB augmente de **1 par trame jumbo** (0 pour ≤1500). Le NIC USB ASIX AX88179 (`ax_usb_nic` 4.1.0, `maxmtu 9216`) est donc le suspect principal côté PC (TX/RX >1500 défaillants) ; le switch MT7530/routeur ne peut pas être validé sans un autre poste jumbo. MTU PC remis à 1500 ; SSH/ICMP normaux OK.
- Persistance post-reboot avec `eth0` piloté par DSA : **vérifiée 28/12 21:15** (`uptime` neuf) : `eth0 9004`, `lan1-5`/`br-lan` 9000, `eth1` 1600, route défaut + ping Freebox OK.
- **PC (28/12 21:27 → remis à 1500 à 21:35)** : MTU 9000 avait été rendu permanent dans netplan `90-NM-008c2d41-a318-316f-92b9-ba2999e8d732.yaml` (`mtu: 9000`), puis **restauré à 1500** sur demande (`netplan apply` depuis `~/retrait-mtu9000-pc-nm-20261228/netplan-90-NM-008c2d41.yaml.avant` ; profil NM `802-3-ethernet.mtu: auto`, live `1500`, ping OK). ⚠️ les trames >1500 ne fonctionnent pas sur ce NIC USB (voir test jumbo ci-dessus) ; ne pas remettre 9000 sur ce PC sans changer d'adaptateur.
- Backups routeur : `~/retrait-mtu9000-20261228/network.avant` (md5 `8585c7ff3c20b1804c039266d4fb80ec`) et `network.avant-v2` (md5 `f65b4bc8b6472e21e7c7fd2d6611e133` avant retrait du `mtu` eth0), `/etc/config/network.bak-20261228-mtu9000` et `-v2`. Rollback : restaurer le fichier + reboot (ou remettre les MTU via `ip link`).
- 🔴 **ROLLBACK MTU 9000 — 28/12 ~22:20** : le test jumbo a cassé le lien filaire (flaps, NAPI `ax_usb_nic`, plus de DHCP/IPv6) ⇒ restauration de `/etc/config/network` depuis `~/retrait-mtu9000-20261228/network.avant` (md5 `8585c7ff3c20b1804c039266d4fb80ec`, backup pré-rollback `/etc/config/network.bak-20261228-pre-rollback-mtu9000`) + reboot. État live vérifié : `eth0=1600 eth1=1600 br-lan=1600 lan1..5=1500` ; PC `enx` MTU 1500 ; WAN OK, LAN5 1 Gbps. L’ancien MTU 9000 LAN est **abandonné** (ne pas le remettre sans autre adaptateur/validation). **Post-flash `r43363` (29/12)** : rollback conservé (`eth0/eth1/br-lan=1600`, `lan1..5=1500`). Câble filaire PC remplacé le 28/12 (débit 1 Gb/s rétabli).

### Correctif PC — réapprentissage NDP après changement d'adresse IPv6 (28/12)
- Incident post-reboot MTU 9000 : PC filaire a pris une nouvelle adresse `2a01:e0a:ee2:7e00:aff4:9f82:c442:a822`, absente de la table de voisins du routeur ; `odhcpd` (relay NDP) ne crée la route `/128 dev br-lan` qu'à partir d'un voisin appris (NS/NA). Résultat : route du préfixe via `eth1`, `bcp38` drop (`cnt_bcp38` 8→1224), DNS `fdbe:c2e9:9b6b::254` et IPv6 HS. Un NS forcé depuis l'adresse globale du PC (suppression voisin LLA routeur + ping) a recréé voisin + route `/128` ; ping/curl6 OK, compteur figé à 1224.
- Correctif durable côté PC (pas de changement routeur) : `/usr/local/sbin/ipv6-ndp-refresh` (teste `ping -6` vers `2a01:e0a:ee2:7e01::254` ; si échec avec adresse globale présente, supprime le voisin LLA du routeur puis relance un ping pour forcer un NS depuis l'adresse globale). Déclencheurs : `ipv6-ndp-refresh.timer` (systemd : `OnBootSec=20s`, `OnUnitActiveSec=60s`, activé) + dispatcher NetworkManager `/etc/NetworkManager/dispatcher.d/90-ipv6-ndp-refresh` (`up`, `dhcp4-change`, `dhcp6-change`, `connectivity-change`, délai 2 s).
- Fichiers sources/backup : `~/retrait-ipv6-ndp-pc-20261228/` (`ipv6-ndp-refresh`, `.service`, `.timer`, `90-ipv6-ndp-refresh`, `etat-avant.txt`). Installation vérifiée : service `status=0`, timer actif ; branche saine testée `rc=0`. Simulation d'échec routeur non exécutée (auto mode a bloqué `ip -6 neigh/route del` à distance et le test avec cible bidon) ; mécanisme NS déjà prouvé par le test manuel ci-dessus.
- Cause favorisante côté PC : NIC USB `ax_usb_nic` (`enx000ec660a532`) qui flappe au boot et négocie à **100 Mb/s** au lieu de 1 Gb/s — à vérifier côté câble/adaptateur. Rollback PC : supprimer les 4 fichiers installés + `systemctl disable --now ipv6-ndp-refresh.timer` + `systemctl daemon-reload`.

### banIP 2.0.1-r6 — mise à jour live du 28/12 23:45
- Repo : `package/net/banip` import local mis à jour de 2.0.1-r1 → **2.0.1-r6** depuis `openwrt/packages` commit `fc54c67dce2c173e35ba35a037705d84398ffdb5` (5 fichiers : Makefile, banip-functions.sh, banip-service.sh, banip.feeds, banip.tpl ; `sh -n` + `git diff --check` OK ; **commité `5611e3ac04`**, poussé, CI `52402431509`, **flashé `r43363-5611e3ac04`**). Feed `packages` reste épinglé `4581e7cea0c3` (2.0.0) sans effet grâce au paquet local.
- Live routeur (28/12 avant flash) : fichiers installés manuellement `/usr/lib/banip-functions.sh` (0644), `/usr/bin/banip-service.sh` (0755), `/etc/banip/banip.feeds` + `banip.tpl` (0600), hashes = repo ; sauvegarde de l’ancien état dans `~/retrait-banip-r6-20261228/actuel/` + `etat-avant.txt` (hashes r1 identiques à `HEAD`).
- `/etc/init.d/banip reload` exécuté une fois (rc 0, durée 36 s, dernier run 23:45:51) → **active**, 33 sets / 159 950 éléments / 68 règles, bcp38 OK ; `frontend_ver 2.0.1-r2`, `backend_ver` affiché `2.0.1-r1` (métadonnée apk non reconstruite) alors que les scripts sont r6. Feed urlhaus/doh non activés sur le routeur.
- **Post-flash `r43363` (29/12 03:07)** : `banip-2.0.1-r6` en image (`feeds/base/net/banip`), **backend_ver 2.0.1-r6**, active 33 sets / **160 761** él. / 68 règles, run boot 03:05:01 en 43 s, bcp38 OK ; hashes des 4 fichiers = r6.
- **urlhaus activé (29/12 03:58-03:59)** : `uci add_list banip.global.ban_feed='urlhaus'` + commit + `/etc/init.d/banip reload` (rc 0, 27 s) → **active**, 34 sets / **169 614** él. / 69 règles, `urlhaus.v4` présent + `urlhaus.v4.gz` (10 Ko) dans `/tmp/banIP-backup/` ; `doh` reste non activé. Backup config : `~/retrait-banip-urlhaus-20261229/config-banip.avant` + routeur `/etc/config/banip.bak-20261229-urlhaus`. Rollback : `uci del_list banip.global.ban_feed='urlhaus'`, commit, `/etc/init.d/banip reload`.
- Rollback binaires : recopier les 4 fichiers depuis `~/retrait-banip-r6-20261228/actuel/` aux mêmes chemins + `/etc/init.d/banip reload`.

### Thème LuCI Aether 0.6.8-r2 (29/12, installation manuelle)
- Source : `https://github.com/mindwolf80/luci-theme-aether` (release `v0.6.8-r2`). Installation par la méthode « By hand » : APK `luci-theme-aether-0.6.8-r2.apk` téléchargé, **SHA256 `c89f77168ed7c76cffecb1a9f860e6796da91d53e381e3bbd917606e95cc0fec` vérifié**, copié dans `/tmp` puis `apk add --allow-untrusted` (dépendances `luci-base`, `rpcd-mod-ucode`, `ucode-mod-rtnl` déjà présentes). Pas de feed/clé externe ajouté à `customfeeds.list`/`sysupgrade.conf`.
- Activation : `luci.themes.Aether='/luci-static/aether'` enregistré par post-install ; **`luci.main.mediaurlbase='/luci-static/aether'`** (`uci commit luci`). Vérifié : `/luci-static/aether/aether.css` OK et page `/cgi-bin/luci/` (403 login required) référence `aether.css`, `base.css`, `mobile.css`, `logo.svg`, `aether.js` v0.6.8.
- Sauvegarde/état avant : `~/retrait-aether-20261229/` (`luci-theme-aether-0.6.8-r2.apk`, `sha256sums`, `customfeeds.list.avant`, `sysupgrade.conf.avant`, `persistent-packages.list.avant`, `aether-feed.pem`, `etat-avant.txt`). Rollback : `uci set luci.main.mediaurlbase=/luci-static/footstrap` + `uci commit luci` (ou `apk del luci-theme-aether`, postrm réinitialise le thème).
- **Persistance au flash (29/12 00:11)** : clé `/etc/apk/keys/aether-feed.pem` (sha256 `1e0e20f7…`) copiée ; ligne `https://mindwolf80.github.io/luci-theme-aether/packages.adb` ajoutée à `/etc/apk/repositories.d/customfeeds.list` ; clé ajoutée à `/etc/sysupgrade.conf` ; `luci-theme-aether` ajouté à `/etc/persistent-packages.list` (déjà dans `sysupgrade.conf`). `customfeeds.list` et `persistent-packages.list` étant préservés, `99-reinstall-packages` (hotplug iface, après `apk update`) réinstallera le paquet au boot post-flash ; `/etc/config/luci` (thème actif) est conservé par sysupgrade. Vérifié : `apk update` OK avec le dépôt signé (7523 paquets, `luci-theme-aether 0.6.8-r2` listé). Mise à jour ciblée possible : `apk upgrade luci-theme-aether` (jamais de upgrade global).
- **Override barre latérale → barre supérieure (29/12 00:14)** : Aether n’a pas d’option native ; override CSS dans `/etc/aether-top.css` (media `min-width: 901px` : `.ae-side` fixe en haut 60 px, `#topmenu` horizontal, sous-menus déroulants au survol/focus, `.ae-badge` masqué, `body` padding-top 60, `.ae-top` sticky top 60 ; tiroir mobile ≤900 px inchangé). Appliqué par `/usr/sbin/aether-top-css.sh` en ajoutant un bloc balisé `>>> aether-top overrides >>>` à la fin de `/www/luci-static/aether/aether.css` (idempotent, strip+append). Hook : appel dans `/etc/rc.local` avant `exit 0` (réappliqué au boot et après `99-reinstall-packages` qui relance rc.local) ; `/etc/aether-top.css`, `/usr/sbin/aether-top-css.sh`, `/etc/rc.local` sont dans `/etc/sysupgrade.conf`. Sauvegarde : `~/retrait-aether-top-20261229/{aether-top.css,aether-top-css.sh,rc.local.avant,sysupgrade.conf.avant}` ; backup routeur `/etc/rc.local.bak-20261229-aether-top`. Rollback : supprimer `/etc/aether-top.css` + lancer `/usr/sbin/aether-top-css.sh` (retire le bloc), ou restaurer rc.local. Vérifié : CSS servi via HTTP contient l’override (2 marqueurs, 1 bloc après double exécution), `sh -n` OK.
- **Post-flash `r43363` (29/12 03:07)** : `99-reinstall-packages` a réinstallé `luci-theme-aether` à 03:04:51 depuis le feed Aether (clé/feed préservés) ; `luci.main.mediaurlbase=/luci-static/aether`, CSS servi avec override (2 marqueurs), `/etc/aether-top.css` + `/usr/sbin/aether-top-css.sh` + ligne rc.local présents ⇒ thème et barre supérieure conservés après flash.

### AQL Wi-Fi 29/12 — low 1500 sur 5 GHz (phy1)
- Christophe a baissé `qos-mt6000.global.wifi_aql_low` de 2000 → **1500** (high 4000) : n’agit que sur **phy0 (2,4 GHz)** car `qdma-autorate.main.wifi_ac_limits` réimpose les limites statiques sur **phy1 (5 GHz)**.
- Alignement 5 GHz demandé : `uci set qdma-autorate.main.wifi_ac_limits='1500/2500,1500/3750,1500/5000,1500/5000'` + commit + `/etc/init.d/qdma-autorate restart` (rc 0) + `/etc/init.d/qdma-lan-shaping start` (rc 0, les cakes eth0 sont recréés). Backup `~/retrait-aql-5ghz-20261229/qdma-autorate.avant` + routeur `/etc/config/qdma-autorate.bak-20261229-low1500`.
- Puis high aligné 4000 aussi (29/12 05:55) : `wifi_ac_limits='1500/4000,1500/4000,1500/4000,1500/4000'` + commit + restart + `qdma-lan-shaping start` (rc 0) ; backup `~/retrait-aql-5ghz-20261229/qdma-autorate.avant-high4000` + `/etc/config/qdma-autorate.bak-20261229-high4000`.
- Live vérifié (05:55) : **phy1 et phy0** : VO/VI/BE/BK = **1500/4000**, BC/MC 50000 ; seuils 24000 ; eth0 : 5 cakes (95/950 Mbit) ; eth1 root `cake_mq` 790 Mbit inchangé ; qdma_rl sch1 2300 Mbit + q1 850 ; PC Wi-Fi 5 GHz 1733 Mbit/s, ping routeur OK.
- **AQL 5 GHz baissé à 1000/3000 (29/12 07:15)** : `wifi_ac_limits='1000/3000,1000/3000,1000/3000,1000/3000'` + commit + restart `qdma-autorate` + `qdma-lan-shaping start` (rc 0) → live **phy1 VO/VI/BE/BK = 1000/3000**, phy0 reste 1500/4000 ; eth0 5 cakes + eth1 `cake_mq` 790 intacts ; ping routeur OK. Backup `~/retrait-aql-5ghz-20261229/qdma-autorate.avant-1500-4000` + `/etc/config/qdma-autorate.bak-20261229-1000-3000`. 2 tirs CLI après 1000/3000 : upload +7,8/+7,0 ms A (pas de gain vs 1500/4000 +6,5/+6,5), download +13,2/+14,3, bidir +13,0/+13,0 → retour demandé à **1250/4000**.
- **AQL 5 GHz réglé à 1250/4000 (29/12 07:22)** : `wifi_ac_limits='1250/4000,1250/4000,1250/4000,1250/4000'` + commit + restart + `qdma-lan-shaping start` (rc 0) → live **phy1 VO/VI/BE/BK = 1250/4000** ; phy0 reste 1500/4000 ; eth0 5 cakes + eth1 `cake_mq` 790 intacts ; ping routeur OK. Backup `~/retrait-aql-5ghz-20261229/qdma-autorate.avant-1000-3000` + `/etc/config/qdma-autorate.bak-20261229-1250-4000`. 2 tirs CLI Wi-Fi sur 1250/4000 : upload +8,5/+7,9 ms A (p95 12,78/13,86), download +14,9/+14,7 A, bidir +19,5/+14,4, 824/521 et 620/520 Mbit/s, 0 % perte ; **conservé à la demande de Christophe** malgré 1500/4000 légèrement meilleur sur ces tirs (+6,5/+6,5).
- **Mesure par tronçon (29/12, 2 tirs libreqos-test + pings routeur/Freebox/Internet)** : upload tir propre → Δp50/p95 = Wi-Fi/LAN (PC↔routeur) **+4,6/+7,1 ms**, WAN/routeur ≈ 0, ISP ≈ +1 ms ; tir 2 même médiane +4,8 ms mais pic local Wi-Fi p95 +73 ms (max 122). Conclusion : le bloat upload restant est **local Wi-Fi/PC**, pas WAN ; référence routeur WAN upload 0,0 ms cohérente. Fichiers `~/retrait-upload-latency-20261229/hops/`.
- Notes : A/B `data_tx_count` 15↔7 Wi-Fi (29/12, 2 tirs/bras) = aucun gain ; latence upload CLI ~+7–8 ms quand débit ~525 Mbit/s, ~+23 ms quand le débit chute ~405 Mbit/s ; rapport Waveform web Wi-Fi +19,6 ms (grade A) vs CLI +7,6/+8,1 ms (harnais différents). Aucun bridage ajouté (caps PC/WAN 790 conservés).

### qosmark IPv6 (29/12 07:49)
- `qosmark.sh` supportait déjà IPv6 (`device` IPv6/CIDR) ; il manquait les règles dans `/etc/config/qosmark` (seul `ip6 dscp set cs0` global existait).
- Dépôt `package/qos-mt6000/files/etc/config/qosmark` : ajout de `base_lan` (déjà en live) + **24 règles IPv6** (`*_v6`) en miroir de l'IPv4 (base CS0 + `protect=1` saddr/daddr, voix EF UDP 3478-3481, jeu CS4 3074 + 27015-27030 TCP/UDP, vidéo AF41 UDP 5004-5005) pour : PC `.230` Wi-Fi `2a01:e0a:ee2:7e00:fd5c:72f4:319d:a9c`, PC `.230` filaire `2a01:e0a:ee2:7e00:aff4:9f82:c442:a822`, `.231` `2a01:e0a:ee2:7e00:89c5:c32e:d2b5:e508`. Tests `test-qosmark.sh` étendus : **214 réussis / 0 échec** (`sh`, `dash`, `busybox ash`).
- Appliqué live : config copiée sur `/etc/config/qosmark`, `/etc/init.d/qosmark check` rc 0 (42 règles), reload rc 0 → table `inet qosmark` **42 règles dont 25 `ip6 dscp set`** (ip6 saddr/daddr + ports + ct mark) ; IPv4/IPv6 ping OK. Backups `~/retrait-qosmark-ipv6-20261229/config-qosmark.avant` + routeur `/etc/config/qosmark.bak-20261229-ipv6`.
- ⚠️ Adresses SLAAC stable-privacy : si l'une change, mettre à jour `device` dans ses sections `*_v6` (config repo + live) puis `qosmark.sh check` + reload. Le repo local n'est pas encore commité pour ce changement.

### vendor_vht radio 2,4 GHz (30/12, r43369-05befc2000)
- Activation demandée par Christophe : `uci set wireless.radio0.vendor_vht='1'` (radio0 = `band='2g'`, canal 6, HE40) + `uci commit wireless` + `wifi reload` (~quelques secondes de coupure Wi-Fi/SSH, autorisée). Option nécessaire pour que hostapd annonce VHT/256-QAM en 2,4 GHz (patch `9999-fu`, `hostapd.uc`/schéma `vendor_vht`).
- Vérifié après reload : `/var/run/hostapd-phy0.conf` contient `hw_mode=g`, `ieee80211ac=1`, `vendor_vht=1`, `vht_capab=[RXLDPC][SHORT-GI-80]...` ; phy1 (5 GHz, canal 116 HE160) inchangé ; `phy0-ap0`/`phy1-ap0` AP-ENABLED ; station 2,4 GHz reconnectée. `uci get wireless.radio0.vendor_vht` = `1` ; `wireless.radio1.vendor_vht` absent.
- Backup avant : `~/retrait-vendor-vht-20261230/wireless.avant` (copie du `/etc/config/wireless` avant modification ; `.bak` routeur supprimé après archivage). `/etc/config/wireless` est dans `/etc/sysupgrade.conf` (l.58) ⇒ conservé au flash. Rollback : `uci set wireless.radio0.vendor_vht='0'` (ou `uci delete wireless.radio0.vendor_vht`) + `uci commit wireless` + `wifi reload`, ou restaurer `wireless.avant`.
- État : actif (live + UCI), non commité dans le dépôt (config).

### avahi legacy unicast LAN+WAN (30/12/2026)
- Constat : messages `No slot available for legacy unicast reflection` = 118 lignes entre 08:40:13 et 08:51:13, aucun depuis (capture 120 s vide). La règle `mdns-wan-ratelimit` est bien en tête d’`input_wan` (compteur 2 633→2 717) et plafonne `eth1` à 20/s burst 20 (≤ 60 requêtes/2 s, sous les 100 slots avahi tenus 2 s) : les rafales legacy unicast (`source port != 5353`) viennent donc d’un flux non couvert, côté `br-lan`.
- Correctif : ajout dans `/etc/firewall.user` (relu par `fw4 reload`) d’une règle en tête de la chaîne `input` :
  `iifname { "br-lan", "eth1" } udp dport 5353 udp sport != 5353 counter limit rate over 20/second burst 20 packets drop comment mdns-legacy-ratelimit`.
  Table `inet` + `udp` ⇒ couvre **IPv4 et IPv6** ; le mDNS normal (sport 5353) et la règle WAN sont inchangés. Syntaxe validée par `nft -c` ; `fw4 reload` rc 0 ; règle visible en tête d’`input`, compteur initial 0.
- Backup : `~/retrait-avahi-legacy-20261230/firewall.user.avant` ; `/etc/firewall.user` est dans `sysupgrade -l` (conservé au flash) ; `.bak` routeur supprimé après archivage. Rollback : retirer la ligne + `fw4 reload`.
- Témoin : `nft list chain inet fw4 input | head -5` (compteur `mdns-legacy-ratelimit` et `mdns-wan-ratelimit`), absence de nouvelles lignes `No slot available` en cas de rafale.

### Tuya / Smart Life — radio0 sae-compat (31/12/2026)
- Incident : deux ampoules **A60 Smart Bulb RGBCW Wifi** (Tuya/Smart Life) dont une seule visible sur le routeur ; l’autre était en réalité sur le Wi-Fi de la Freebox. Les états inversés dans Smart Life venaient du mélange des deux LAN/cloud, pas d’un problème `vendor_vht` (le client Tuya déjà connecté restait en MCS7 HT).
- Tentatives d’appairage de la 2e ampoule : échec `AP-STA-POSSIBLE-PSK-MISMATCH` (`10:d5:61:b7:*`) et `did not acknowledge authentication response` (`…f8:e3`) ; tests temporaires `psk2`/`ieee80211w=0` puis `HT20` + `psk2+ccmp` + `vendor_vht=0` → **échec, rollback** (backups `~/retrait-radio0-psk2-20261231/wireless.avant`, `~/retrait-radio0-ht20-20261231/wireless.avant`).
- Solution retenue par Christophe : **`wireless.default_radio0.encryption='sae-compat'`** (mode compatibilité WPA2-PSK/WPA3-SAE ; hostapd génère `rsn_override_key_mgmt=SAE`, `rsn_override_mfp=2`, `ieee80211w=0`, `wpa_key_mgmt=WPA-PSK`), avec `radio0` conservé en `HE40`, `vendor_vht='1'`, `wmm='0'`.
- Vérifié live avant flash (31/12) : **3 clients Tuya autorisés** sur `phy0-ap0` : `10:d5:61:b7:f0:db`, `10:d5:61:b7:a6:23`, `80:64:7c:3f:43:81` ; les deux ampoules `10:d5:61:b7:*` associées et autorisées en MCS7 65 Mbit/s. Post-flash `r43370-a36f52d338` (31/12 05:01) : les 3 Tuya sont réassociés, baux DHCP `10:d5:61:b7:f0:db`=`192.168.8.235`, `10:d5:61:b7:a6:23`=`192.168.8.236`, `80:64:7c:3f:43:81`=`192.168.8.237` ; règles avahi `mdns-legacy-ratelimit` (253 pkts) et `mdns-wan-ratelimit` (130 pkts) actives. `/etc/config/wireless` dans `sysupgrade.conf` ; changement config non commité dans le dépôt.

### DSCP 46 (EF) résolution DNS (31/12/2026)
- Demande Christophe « les deux » : (1) DNS **sortant du routeur** (SmartDNS → DoT `joindns4.eu:853` v4/v6 + bootstrap DNS 53 WAN) et (2) **requêtes des clients LAN vers le routeur:53**.
- Pose dans `/etc/firewall.user` (relu par `fw4 reload`, préservé au flash — `sysupgrade.conf` l.3), 8 règles `nft insert rule` en tête des chaînes `inet fw4 output` et `input` :
  - `output oifname "eth1"` `udp/tcp dport { 53, 853 }` → `ip dscp set ef` (v4) / `ip6 dscp set ef` (v6), commentaires `dns-ef-out{4,6}-{udp,tcp}` ;
  - `input iifname "br-lan"` `udp/tcp dport 53` → `ip/ip6 dscp set ef`, commentaires `dns-ef-in{4,6}-{udp,tcp}`.
  Syntaxe validée par `nft -c -f` (les lignes `nft insert rule` ne passent qu'en CLI) ; `fw4 reload` rc 0 ; règles visibles en tête des deux chaînes avec compteurs.
- Témoin : `nslookup example.com 127.0.0.1` → compteurs `dns-ef-out4-tcp`/`out6-tcp` +20 chacun ; requête PC → `dns-ef-in4-udp` +1 ; capture `eth1` `tcp port 853` : **tos 0xba** = DSCP 46 (0xb8) + ECT(0), v4 et v6. `cake_mq` (`nowash`, diffserv4) : compteurs Voice non nuls (461+ pkt) ⇒ tin Voice.
- Backup : `~/retrait-dscp-dns-20261231/firewall.user.avant` (md5 `bb72cf8033e50c55307bfdf98e241daf`, 13 l.) ; `.bak` routeur supprimé après archivage ; `/etc/firewall.user` live md5 `ea22dd076cdf640d41a8c860cf48b7ff`. Rollback : recopier `firewall.user.avant` puis `fw4 reload`. Modification live non commitée dans le dépôt (config).

### wake_slack_us = 0 essai live (31/12/2026)
- Demande Christophe : « essaye 0 pour que je teste ». Avant : UCI `qos-mt6000.global.wake_slack_us='300'` et sysfs `/sys/module/sch_cake/parameters/wake_slack_us` = 300.
- Changé : `uci set qos-mt6000.global.wake_slack_us='0'` + commit ; écriture directe live `printf 0 > /sys/module/sch_cake/parameters/wake_slack_us` (pas de reload qos-mt6000, pas de réinstallation du qdisc → aucune coupure ; root `cake_mq 8001:` inchangé, ping OK). Après : UCI 0, sysfs 0.
- Backup : `~/retrait-wakeslack-20261231/qos-mt6000.avant` (copie PC) ; `.bak` routeur supprimé après archivage. Rollback : `uci set qos-mt6000.global.wake_slack_us='300' && uci commit qos-mt6000` + `printf 300 > /sys/module/sch_cake/parameters/wake_slack_us` (ou reload qos-mt6000). `/etc/config/qos-mt6000` conservé au flash.
- **Conservé à 0 (choix de Christophe, 31/12)** après un tir Waveform grade A partout : DL +6,0 ms / UL +11,6 ms / bidir +13,6 ms, 720/400 Mbit/s — pas de régression vs 300.

### 01/01/2027 — alignement `wnd_clamp=N` / `qdisc='cake_mq'` (choix de Christophe)
- Décision : « cake_mq fonctionne mieux que cake-wnd donc aligne sur wnd_clamp=N ». Live déjà conforme : UCI `qos-mt6000.global.qdisc='cake_mq'` ⇒ `apply_wnd()` laisse `wnd_clamp=N` ; `qos-mt6000.sh stats` = `problems:[]`.
- Alignés : `CLAUDE.md` (§ÉTAT QoS), `sante-du-fork.md` (`wnd_clamp` désarmé), `patches-fork.md` (note datée sur l'A/B du 19/12) ; la décision historique du 16/12 « garder `cake-wnd` » et l'A/B du 19/12 restent datés.
- Aucune modification routeur (le live était déjà `cake_mq` / `wnd_clamp=N`). Le défaut du paquet (`package/qos-mt6000/files/etc/config/qos-mt6000`) et le défaut LuCI restent `cake-wnd` pour l'instant (à changer dans un futur commit si on veut livrer ce choix par défaut).
- Note audit : `ifb4wan` `memory used ≈ 8,51 Mo / 8 Mb` à surveiller sous charge ; Test A `sys_egress_qm=12` ⇒ une seule des 16 classes `cake_mq` active ; `ifb4eth1` idle normal.

### 01/01/2027 — test sans Test A (`sys_egress_qm=0`)
- Retrait live du filtre `eth1 egress pref 100 matchall skbedit queue_mapping 12` (`tc filter del dev eth1 egress pref 100`, rc 0 ; root `cake_mq 8001:` intact) + `uci set qos-mt6000.global.sys_egress_qm='0'` + commit (l'option était absente ⇒ défaut script 12) ; backup `~/retrait-sans-testA-20270101/qos-mt6000.avant` + routeur `/tmp/qos-mt6000.avant-testA` (volatil). **Rollback** : `uci set qos-mt6000.global.sys_egress_qm='12'` (ou `uci delete …sys_egress_qm`) + commit + `tc filter add dev eth1 egress pref 100 matchall action skbedit queue_mapping 12 pipe` (ou `qos-mt6000-system`).
- 2 tirs `libreqos-test` sans Test A (`~/retrait-sans-testA-20270101/notesta-run{1,2}.{json,err}`) : run1 ↓865,8 / ↑521,5 Mbit/s, DL +13,8 ms / UL +6,4 / bidir +16,9, A/A/A ; run2 ↓880,9 / ↑506,0, DL +15,9 / UL +7,3 / bidir +17,8, A/A/A. Trafic réparti sur plusieurs classes `cake_mq` (a,b,c,d,e,f,9) au lieu d'une seule.
- À comparer aux tirs avec Test A (CLI 31/12 : DL +13,6/+18,7, UL +7,0/+7,5, bidir +13,5/+14,1) : débits élevés, upload légèrement meilleur, bidir ~+3 ms plus haut ; pas de coupure. **Conservé sans Test A** (choix de Christophe, 01/01/2027) : UCI `sys_egress_qm='0'`, filtre pref 100 absent, `qos-mt6000-system` ne le repose pas au boot.

### 01/01/2027 (soir) — retour à `cake-wnd` / `wnd_clamp=1`
- Christophe a remis `qdisc='cake-wnd'` (⇒ `apply_wnd()` arme `wnd_clamp=1`) ; annule l'alignement `cake_mq`/`wnd_clamp=N` de la même journée. À vérifier en SSH (`uci get qos-mt6000.global.qdisc`, `/sys/module/sch_cake/parameters/wnd_clamp`) — action déclarée par Christophe, pas encore relevée par moi.
- Rollback : `uci set qos-mt6000.global.qdisc='cake_mq'` + commit + `/etc/init.d/qos-mt6000 reload` (remet `wnd_clamp=0`).

### 02/01/2027 — protocole A/B `cake_mq` vs `cake-wnd` : conclusion mécaniste
- Lecture du patch `999-723` : `cake-wnd` = deux étages. (1) le cake **ingress** (uniquement `ifb4eth1`, flag `CAKE_FLAG_INGRESS`) **flague** un flux TCP lorsqu'un paquet subit un **drop COBALT** ou un **marquage ECN** ; (2) le cake **egress** (`cake_mq` root eth1) **clamp la fenêtre TCP dans les ACK** des flux flaggés.
- Compteurs live (cake-wnd) : `wnd_clamped=754`, `wnd_cuts=4`, `wnd_flagged=4`, `wnd_raises=11` depuis le boot (très rare).
- Test ciblé : règle nft qosmark temporaire (`ip saddr .230 tcp dport 443 ip dscp set cs4 ct mark set ct mark | 0x80000001`, handle 45) + filtre tc temporaire `eth1 ingress pref 16 tcp sport 443 → ctinfo continue` → un download TCP 10 Mo Cloudflare passe bien par `ifb4eth1` (6 965 pkt / 10,49 Mo) **mais `wnd_clamped`/`wnd_flagged` inchangés** : à 2500 Mbit ingress sans congestion, aucun drop/ECN ⇒ le clamp n'est pas déclenché.
- Conclusion : pour le bulk/trafic usuel, **`cake_mq` et `cake-wnd` sont équivalents** (le bulk CS0 ne traverse pas `ifb4eth1`, et le clamp ne se déclenche que sur drop/ECN de flux ciblés) ; la variabilité des mesures est la variance habituelle. `cake_mq` = choix simple ; `cake-wnd` inoffensif tant qu'il n'y a pas congestion ciblée.
- Nettoyage : règle qosmark handle 44/45 supprimées (`dscp set` = 42), filtre tc pref 16 supprimé ; qdisc `cake-wnd` / `wnd_clamp=Y` inchangé ; root `cake_mq 8001` intact ; ping OK.

### 02/01/2027 — retour final à `cake_mq` / `wnd_clamp=N`
- Demande Christophe « remets cake_mq » après le protocole A/B (équivalents hors congestion ciblée). `uci set qos-mt6000.global.qdisc='cake_mq'` + commit + `/etc/init.d/qos-mt6000 reload` rc 0 → `qdisc=cake_mq`, `wnd_clamp=N`, root `cake_mq 8001:` inchangé, `ifb4wan`/`ifb4eth1` intacts, `problems:[]`, ping OK.
- Backup : `~/retrait-cake-wnd-vers-mq-20270102/qos-mt6000.avant` ; `.bak` routeur supprimé. Rollback : `uci set qos-mt6000.global.qdisc='cake-wnd'` + commit + reload (remet `wnd_clamp=1`).

### 02/01/2027 — Test A réactivé (`sys_egress_qm=12`)
- Demande Christophe (comparaison latence upload Waveform : +15,8/+19,6 ms sans Test A vs +7,6/+11,6 ms avec Test A les jours précédents). `uci set qos-mt6000.global.sys_egress_qm='12'` + commit + `/usr/lib/qos-mt6000/qos-mt6000.sh system` rc 0 → filtre `eth1 egress pref 100 matchall skbedit queue_mapping 12` en place, root `cake_mq 8001:` inchangé (classe `8001:d`), `wnd_clamp=N` (`cake_mq`).
- Backup : `~/retrait-testA-restore-20270102/qos-mt6000.avant`. Rollback : `uci set qos-mt6000.global.sys_egress_qm='0'` + commit + `qos-mt6000.sh system`.
- Instrumentation `9999-02` toujours présente (r43375) : candidate à la hausse de latence upload (atomic64 par trame TX mac80211) ; à retirer après les tests PoC.

### 02/01/2027 — Test A re-testé puis re-désactivé
- Tir Waveform 04:42 avec Test A (`sys_egress_qm=12`) : DL +4,43 (A+), **UL +28,7 ms** (pire que +15,8/+19,6 sans Test A), bidir +16,1, 502/310 Mbit/s, baseline 4,90. ⇒ Test A **n'est pas** la cause de la hausse upload ; il l'aggrave. Rollback fait : `sys_egress_qm='0'` + commit + `qos-mt6000.sh system` rc 0 → filtre egress absent, root inchangé, ping OK.
- Suspect restant côté code : instrumentation debug `9999-02` (flashée dans `r43375` le 02/01 01:07 ; `atomic64_inc` sur le chemin TX mac80211 de chaque trame/ACK) — ajoutée après les bons rapports de 31/12. Conditions Wi-Fi/ligne aussi en baisse (upload soutenu 132–325 Mbit/s vs ~500).
