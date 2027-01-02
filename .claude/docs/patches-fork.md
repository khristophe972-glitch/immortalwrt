# Patches fork — catalogue kernel et wifi (GL-MT6000)

> Extrait thématique de CLAUDE.md — restructuration du 2026-09-10 (fichier allégé de 71 312 c à 9 258 c).

> Référence historique COMPLÈTE : `resume_session_gl-mt6000.txt` (racine du repo).

---

## 🆕 18/12/2026 — `999-741` : `rtt_track` / `rtt_interval` / `rwnd_clamp` MilkFlint — ✅ FLASHÉ `r43341-70d2a48bb9`, armé en live

Commit **`70d2a48bb9`** (poussé sur `origin/openwrt-6.18`), patch
`hack-6.18/999-741-net-sched-sch_cake-add-MilkFlint-rtt-tracking-and-rwnd-clamp.patch`
(3 669 lignes, hunk principal 3 271 lignes ajoutées). Comble le reliquat déclaré de `999-739` :
la série rwnd/rtt de MilkFlint patch `760-01` b8/b9 n'avait pas été portée parce qu'elle dépendait
d'une base `cake_mq` différente ; elle est ici adaptée sur notre `sch_cake.c` 6.18.66 après
`999-711…740`.

**Provenance** (OddBlueDog/openwrt, `milkflint-25.12`, patch combiné `760-01`) : `rtt_track`
(`b06bbc9af79f`), `rtt_interval` (`a583f643de9c`, `a24e2ef93cdc`), `rwnd_clamp`
(`6fe7c557f473`, `98b108a268d0`, `d4c0581aee4c`, `c6a383a448ad`, `3203a7c711ce`, `9d44d918366c`),
correctifs b9 `a3d3aa6130fb`, `c02a568a051e`, `5a275f5d3ee9`, `6174485eb28b` ; la partie COBALT de
`81b7464549d6` est déjà dans `999-739`.

**Contenu** :
- `rtt_track` (défaut **0**) : table de connexions 4096 slots (vmalloc ~860 Ko alloué seulement
  si actif), mesure les RTT WAN et LAN de chaque connexion TCP depuis les timestamps TCP et le
  handshake ; `rtt_wan` nomme jusqu'à 4 devices WAN (upload = CAKE sur le device nommé, download =
  paquet redirigé depuis son ingress/skb_iif) ; `rtt_stats` (conns/slots, wan/lan/syn, evict…),
  `rtt_conns` (une ligne par connexion : ports, RTT, idle, clamp, flags) ;
- `rtt_interval` (défaut **0**, 0..1000 %) : l'intervalle COBALT d'un flux devient
  `percent × (RTT WAN + RTT LAN) + target`, borné à [`max(2×target)`, intervalle du tin] ; lu par
  `cobalt_should_drop()` / `cobalt_queue_empty()` via `own_rtt` ; `rtt_stats` ajoute
  `iv_short/iv_long/iv_raised/iv_mean_us` ;
- `rwnd_clamp` (défaut **0**, 1..4 ms) : au CAKE download WAN, les ACKs du sens upload voient leur
  fenêtre TCP abaissée à ce que le RTT mesuré et le débit servi demandent, avec l’allowance de file
  debout donnée ; couvre aussi le slow start et les émetteurs qui ignorent les marques CE ;
  `rwnd_stats` (acks/rewritten/start/tighten/grow/probe/dry/gstop/…), clamp visible dans
  `rtt_conns` ; options `rwnd_group_stop`, `rwnd_recovery_hold`, `rwnd_stall_grant` (toutes
  consultées seulement sous la static key `cake_rwnd_on`) ;
- **adaptations fork** : `cake_rwnd_mq_busy()` lit `q->rb_cap` et `q->config->rate_bps` (même
  bande 1/256 des deux côtés, au lieu de `synced_rate`/`cake_mq_share_moved()`) ;
  `cake_tcp_timestamp()` absent de notre base est repris de MilkFlint ; `cake-wnd` (`999-723`) et
  `999-711…740` sont conservés ; `cake_flow` reste à 80 octets (`own_rtt` tient dans
  `cobalt_vars`, 32 octets ; `cobalt_skb_cb` = 20 octets exactement, aligné sur
  `QDISC_CB_PRIV_LEN`).

**Inertie / armement / témoin observable** : défauts module `rtt_track=0`, `rtt_interval=0`,
`rwnd_clamp=0` ; toutes les branches fonctionnelles derrière les static keys (`cake_rtt_on`,
`cake_rtt_iv_on`, `cake_rwnd_on`). Seul coût hors clés : marquage/remise à zéro inconditionnels du
`cb` (`cake_rtt_mark_skb()`, `flow_queue_add()`), sans effet fonctionnel.
**Armé en live le 18/12** après le flash (post-flash : `rtt_track=N`, `rtt_interval=0`,
`rwnd_clamp=0`, `rtt_wan` vide) : `rtt_track=Y`, `rtt_wan=eth1`, `rtt_interval=200`,
`rwnd_clamp=1`, en **coexistence** avec `wnd_clamp=Y` (999-723) ; persisté dans `/etc/rc.local`
(bloc 999-741 avant `exit 0`, `sh -n` rc 0, `/etc/sysupgrade.conf` l.2), backup
`~/retrait-rc-local-20261218/rc.local.avant`. Témoin après deux petits curl router :
`rtt_stats=conns=13 ... slots=4096 iv_long=509 iv_short=0`, `rtt_conns` liste 10+ connexions,
`rwnd_stats ... ws=416 ...`. ⚠️ **Limite mesurée** : `wan=0 lan=0 syn=0` et `rwnd_stats`
`acks=0 rewritten=0` — le trafic CS0 du router n’est pas vu par `ifb4eth1` (mirred sélectif
variante B, bulk hors ifb) ⇒ la moitié download CAKE manque ; le clamp et les RTT deux sens ne
sont pas encore exercés sur du bulk (à qualifier avec du trafic LAN/mirrored ou revoir le mirred).

**18/12 — mirred catch-all pref 30/31 (correctif de la limite ci-dessus)** : ajout dans
`rc.local` (et à chaud) de `protocol ip prio 30 u32 match u32 0 0 action mirred egress redirect
dev ifb4eth1` + `protocol ipv6 prio 31` idem, après pref 20-27 ; pref 5 `bpf` et pref 10-27
inchangés. Le bulk CS0 traverse désormais `ifb4eth1` ; `/etc/rc.local` md5
`aa66f0588644f45222606c727b87b8dd` (archive `~/retrait-rc-local-mirred-20261218/`). Témoin
léger : `ifb4eth1 Sent 31 642 774 bytes 24 258 pkt` (0 avant), `rtt_stats conns=1182 wan=1603
lan=1627 syn=32 iv_short=9418 iv_long=73840`, `rtt_conns` avec `clamp` non nuls (2 034 688 /
4 337 664), `rwnd_stats acks=376 start=37 observed=2 rewritten=0`, `wnd_clamped=0`. `rewritten=0`
n'est pas une inertie de calcul : les clamps sont posés (`start`, `rtt_conns`), mais aucune
fenêtre > clamp n'a encore été abaissée sur trafic léger ; `rewritten>0` demande un download
LAN soutenu. Rollback : supprimer pref 30/31 ou restaurer `rc.local.avant` (md5 `d6ac2aff…`).
**Reboot vérifié (18/12 21:23)** : paramètres et filtres pref 5/10-15/20-27/30-31 reposés ;
relevé après trafic réel : `rtt_stats conns=384 wan=4876 lan=4498 syn=225 iv_short=50219
iv_long=17809 iv_mean_us=4683`, `rwnd_stats acks=29681 rewritten=26558 start=698 tighten=6
probe=7 dry=580 observed=1019`, `ifb4eth1 Sent 207 426 318 bytes 146 814 pkt` (dropped 0) —
`rewritten=0` n'était dû qu'au trafic léger du tout début ; le clamp abaisse bien ~89 % des ACKs.

**19/12 — catch-all RETIRÉ (régression débit single-flow)** : A/B librespeed single-flow
(Frankfurt) — avec catch-all : IPv4 211,14 / IPv6 478,30 Mbit/s ; sans pref 30/31 : IPv4
**954,11** / IPv6 **1 032,39** Mbit/s (cause : bulk CS0 dans `ifb4eth1`/`cake_mq`, un flux =
une file/cœur A53). Le bloc catch-all est retiré de `rc.local` et les filtres supprimés à chaud ;
archive `~/retrait-rc-local-catchall-20261219/` (`rc.local.avant` md5 `aa66f058…` →
`rc.local.apres` md5 `03a806a0…`). Conséquence : bulk CS0 hors `ifb4eth1` ⇒ `rtt_track`/
`rwnd_clamp` ne voient plus que les flux ciblés (jeux/DSCP). AQL remis en adaptatif puis,
**19/12 (état final gardé par Christophe)**, essai `2500/5000` + radio total `6000` rendu
persistant (`rc.local` `aql_txq_limit_l=2500`, `_h=5000`, `aql_threshold=6000`, md5
`275a54ea…`, archive `~/retrait-rc-local-aql-20261219/`), puis **vecteur par AC** UCI
`wifi_ac_limits='1250/2500,1875/3750,2500/5000,2500/5000'` (statique ; `wifi_ac_scale` ignoré)
⇒ `phy1` VO 1250/2500, VI 1875/3750, BE/BK **2500/5000** ; `phy0` 2500/5000 ×4 ; seuil **6000**
(état retenu 19/12 ; l'essai seuil 5000 + BE/BK 4000 a été appliqué puis reverté ; `rc.local` md5 `275a54ea…`).
Waveform final : grade A, unloaded 4 ms, ↓ Active +6 ms (méd 9,5 ; 95e 16,8), ↑ +6 ms (méd 9,2 ;
95e 16,3), **1 029,8↓ / 529,8↑ Mbit/s** (`test-id ecf355a0-…`). Backup
`~/retrait-aql-2500-5000-20261219/qdma-autorate.avant` (md5 `363aa348…`).
**18/12 soir — AQL Wi-Fi adaptatif (choix de Christophe)** : `wifi_ac_limits` retiré de l'UCI
(`uci delete qdma-autorate.main.wifi_ac_limits` + commit + restart), `wifi_ac_scale=50,75,100,100`
actif sur base 2500/8500 ⇒ `phy1` VO 1250/4250, VI 1875/6375, BE/BK 2500/8500 ; `phy0` défauts ;
`qdma_rl` intact (`mode=scheduler rate_mbps=2300 wan_rate_mbps=850 sch1 2300000 q1 850000`).
Backup `~/retrait-qdma-autorate-20261218/`. Waveform adaptatif (deux clamps actifs) : grade A,
unloaded 4 ms, download actif +7 ms (méd 10,9 ; 95e 17,1 ; max 20,7), upload +6 ms (méd 9,7 ;
95e 16,9), 810,9/503,8 Mbit/s ; AQL a coupé BE 2500/8500 → 1299/4424 puis restauré.

**19/12 — A/B `cake-wnd` (`999-723`) vs `rwnd_clamp` (`999-741`), 3 bras × 2 tirs** : les deux
actifs (+7/+8 ms download, méd 10,9/11,3 ; 95e 17,1/20,4), `rwnd` seul (+13/+9 ms, méd
11,8/12,8 ; 95e 70,1/20,5), `cake-wnd` seul (+7/+9 ms, méd 9,8/11,9 ; 95e 20,6/21,1) ; preuves
de bascule : `rwnd_stats` figé et `wnd_clamped` 629 673→695 524 en `cake-wnd` seul ; `wnd_*`
figés et `rewritten` +68 584 en `rwnd` seul. Aucun bras ne se détache (variance 22 %) ⇒
**coexistence conservée** (`wnd_clamp=Y` + `rwnd_clamp=1`, UCI `qdisc='cake-wnd'` inchangé à l'époque) — ⚠️ **aligné le 01/01/2027** sur `qdisc='cake_mq'` et **`wnd_clamp=N`** (choix Christophe : cake_mq fonctionne mieux que cake-wnd) ;
détail `audit-patchs-20261101-20261218.md` §10, relevés `~/retrait-waveform-20261218/ab-wnd-off/`.
- **DRY-RUN** : `patch --dry-run -p1` sur l’arbre après `999-740` = **rc 0**, application sur copie
  identique à `our-new.c` ; `check-patch-hunks.py` = **rc 0** ;
- **compilation** (matrice profil OpenWrt réel `NET_SCH_CAKE=m`, `IFB=m` ⇒ `NET_REDIRECT=y`,
  `NF_CONNTRACK=m`, `SMP=y`, `64BIT=y`, `JUMP_LABEL=y`, `NET_CLS_ACT=y`, `DEBUG_FS=y`) :
  x86_64 `W=1` rc 0, `CONFIG_WERROR=y` rc 0, GCC 13.4 rc 0, **aarch64** (`ARM64_4K_PAGES`) `W=1`
  rc 0, `NF_CONNTRACK=n` rc 0, `NET_SCH_CAKE=y` rc 0, `SMP=n` rc 0, `NET_REDIRECT=n` rc 0,
  `NET_CLS_ACT=n` rc 0 ; module `sch_cake.ko` + modpost rc 0 (symboles résolus,
  `MODULE_IMPORT_NS("NET_SCHED_INTERNAL")` couvre `mq_*`, licence GPL) ;
- **contre-expertise 2 axes** : aucun P0/P1. P2 corrigés avant commit : parité haute de
  `cake_rwnd_mq_busy()` (`share > rate + band`), formulation de l’inertie dans l’en-tête, note de
  coexistence `cake-wnd`/`rwnd_clamp`, commentaire `cake_flow <= 80` ;
- **limites / P2 consignés** : `rwnd_clamp` exige `rtt_track` + `rtt_wan` (le device WAN doit être
  nommé) ; `rtt_interval` exige des estimations WAN+LAN fraîches (`CAKE_RTT_IV_AGE_MS`) ;
  `cake-wnd` et `rwnd_clamp` ont des tables d’edges séparées et `cake_wnd_clamp()` s’exécute avant
  `cake_rtt_enqueue_skb()` ⇒ ne pas armer les deux sans revue (revue A/B faite 19/12 : les deux
  restent actifs, aucun bras ne se détache, `audit-patchs-20261101-20261218.md` §10) ; `gen` u8 et premiers `right_edge`
  hérités de MilkFlint ; en `cake_mq` multi-sub-cakes (ifb4eth1 4 files + XPS), les compteurs
  `rwnd_stats`/`rwnd` mis à jour en `READ_ONCE+WRITE_ONCE` peuvent perdre des incréments ;
  BTF non simulé faute de `pahole`, GCC 14.4 OpenWrt encadré par GCC 13.4/15.2 (et 15.2 aarch64) ;
- **CI** : run **`50331429750`** `workflow_dispatch` sur `70d2a48bb9`, **success** (18/12 18:59:45 UTC, 3 h 07).
- **Flashé** : `r43341-70d2a48bb9` (noyau `6.18.66`, contrôle SSH lecture seule 18/12 : params
  `999-741` présents et inertes, banIP/LuCI 2.0.0-r1, SFO `ft` sans `flags offload`, `cake_mq`
  root 850 Mbit et `ifb4eth1` 2500 Mbit, `overcommit 0`).
- **Rollback live** : écrire `0` dans `rwnd_clamp`, `0` dans `rtt_interval`, `N` dans `rtt_track`
  (et retirer le bloc 999-741 de `rc.local` depuis `~/retrait-rc-local-20261218/rc.local.avant`) ;
  `wnd_clamp` n’est pas touché. **Rollback code** : `git revert 70d2a48bb9` (ou retirer le patch).

## 🆕 18/12/2026 — `999-740` : split `cake_mq` cohérent — ✅ **FLASHÉ `r43339-c6d4d7b6bb`**

Commit **`c6d4d7b6bb`** (CI `50232712674`), patch `hack-6.18/999-740-net-sched-sch_cake-make-cake_mq-shared-split-coherent.patch`.
Corrige les défauts relevés par la contre-expertise de la série `999-718..724` :
`cake_mq_sample_own()` échantillonne chaque instance avec son propre `dt` ; le gagnant prend un
seul instantané d'activité (`rb_plan_state`), classe lourd (`rb_saturated || rb_rate > eq`) /
léger (`min(eq, max(servi + marge, floor))`), publie `rb_target` par instance et borne la somme
à `rate_bps` (v1 `floor` et double allocation v2 supprimés ; `num_active_qs == 1` = ligne
entière) ; lecture de la génération/cible/vecteur `shared_tin_active` sous `sync_lock` ; resets
`rb_*` et `stats` (`demand`, `overcommit*`) complétés. Contre-expertise 2 axes : P0 (activité
relue entre passes) et P1 (écrasement d’une cible pendant sa lecture) corrigés avant commit ;
P2 restants consignés (repli au réveil, snapshot `rb_rate`/`rb_saturated`, `demand` gagnant
seul, pas de dump par file de `rb_target`). Flash `r43339-c6d4d7b6bb` vérifié : `overcommit 0`
au boot, knobs live `rebalance=2`, `v2_spare_pct=100`, `flow_weight=1`, `tin_share=1`, `tin_cap=90`,
`active_window_ns=1000000`, `active_hold=8`, `active_release=5`, `sync_time_ns=200000`, SFO intact ;
témoin `overcommit` à relire en delta sous upload (aucun test de charge post-flash).

- 🔧 **30/09/2026 — `739-05` corrigé** : retrait du `drivers/net/pcs/Kconfig.orig` parasite (reliquat `quilt` d'une révision antérieure de la série, `select OF_PCS`) ⇒ patch **byte-identique à l'amont** (md5 `5d252fd1`), dry-run **rc=0** sur 6.18.52 ; inerte : rien ne `source` un `Kconfig.orig`. ✅ **Commité `4fcff090da`, poussé, CI `36701695458` `success` (3 h 29), FLASHÉ le 30/09 en keep-settings ⇒ `r41041-4fcff090da`.**

## 🆕 30/11–05/12 — réglages UCI livrés par les patchs (déplacé de `CLAUDE.md`, 07/12)

- **EDCA (WMM) par l'UCI** (30/11) : `wmm_ac_*` (noms hostapd) → nl80211 → `mt7915_conf_tx` → MCU.
  🔴 Filtre = le **schéma** `wireless.wifi-iface.json` (table `get_validate`, **au boot** ; type
  **`number`**, `integer` ignoré). Live : `vo_txop_limit=1504` (2,4 **et** 5 GHz).
- **`qdma_rl mode='queue'`** (UCI, 30/11) : plafond **par file** (l'agrégat n'est plus plafonné) ;
  ⚠️ `watchdog_ms` annule en 1 s une pose manuelle (`printf`) ⇒ pose à la main = `watchdog_ms=0`.
  🔴 **`weight='5'` LIVE** (30/11, choix) : les 5 files LAN à **poids égal** (était 1:10:10:10:10) ;
  n'agit qu'entre files qui se disputent la bande, jamais entre flux.
  ⚠️ **PÉRIMÉ le 19/12** : `wifi_ac_limits` statique (`1250/2500,1875/3750,2500/5000,2500/5000`, seuil 6000)
  prime, `wifi_ac_scale` est ignoré (voir §999-741, 19/12).
  🔴 **`wifi_ac_scale='50,75,100,100'` LIVE** (01/12) : AQL par classe, ordre **VO,VI,BE,BK**
  (VO=0, ⚠️ **pas** l'ordre TC) ⇒ 1250/4250 · 1875/6375 · 2500/8500. ⚠️ `rc.local` passe
  **après** le service et reposait les 4 limites uniformes ⇒ perdu à chaque boot ; la boucle
  compare désormais le **NŒUD** à chaque tick et se répare (`5384423289`, **FLASHÉE**).
- **`qos-mt6000 chain`** (30/11) : vue lecture seule des 9 étages + onglet LuCI ; pas de garde au
  boot (S26 < rc.local < S99) ; `ifb` → `IFF_UP`, jamais `operstate`.
- **`qos-mt6000 stats`** (05/12) : état réel en JSON (lecture seule, sans verrou) pour la section
  **Live** de la page QoS (sonde 5 s) : qdisc racine + `tc -s`, knobs debugfs,
  `/sys/kernel/debug/cake_mq/stats`, `wnd_clamp`, `qdma_tx_dim`, ifb/`mirred`, et `problems` =
  écarts config ↔ live ; aucun `tc`/debugfs écrit. Contre-expertise 2 axes : 3 P0 + 2 P1 corrigés.
  ⚠️ Paramètres de module booléens lus **Y/N** (normalisés) depuis `338a433e6f`.

## 🆕 07/12/2026 — lot upstream linux-wireless : 4 patchs mt76 + 3 mac80211 (non commités)

Veille patchwork `linux-wireless` (1 200 patchs depuis le 01/11), comparés aux 176 mt76 + 136
subsys du fork. Dix candidats retenus puis **contre-expertise 2 axes** ; trois retirés pour
inertie (voir plus bas). Replay **séquentiel** sur l'arbre réel (`openwrt/mt76 0936617dc5` + les
176, `backports-7.2` + les 136) : **mt76 180/180, mac80211 139/139, 0 rejet** ; offsets de
contexte dus aux patchs du fork : `em`/`en`/`eo`/`ep` offset 0, **`505` +19, `506` +35** (ancres
intactes). Non commités au 07/12.

| patch | upstream | état patchwork | touche | effet sur MT7986 |
|---|---|---|---|---|
| `9999-em` mt7915 : OOB read `mt7915_mac_add_txs` (`skb_headlen`) | 02/12 | accepté | `mt7915/mac.c` | **aucun** : événements déjà linéarisés |
| `9999-en` mt76 : NULL `wcid` dans `mt76_tx` (`WARN_ON_ONCE`) | v2 03/12 | accepté | `tx.c` | durcissement, branche jamais prise |
| `9999-eo` mt76 : reorder RX quand WED ne prend pas le RX | 28/11 | accepté | `mac80211.c` | **équivalent** : `get_rx_capa` vrai en WED v2 |
| `9999-ep` mt76 : ids MCU négatifs non masqués | 28/11 | accepté | `mcu.c`, `mt76.h` | **aucun** : mt7603/x2 seuls concernés |
| `504` mac80211 : `fq_quantum` nul/ > INT_MAX rejeté | 19/11 | accepté | `debugfs.c` | **actif** : évite la boucle infinie fq |
| `505` mac80211 : trames monitor-only hors handlers RX | 03/12 | **new** | `rx.c` | seulement si un vif monitor est UP |
| `506` mac80211 : deadline CSA en 64 bits | 06/12 | **new** | `mlme.c` | **inerte** sur aarch64 (32 bits seul) |

**Retirés après contre-expertise (inertes, pas masqués)**
- `9999-ek` + `9999-el` (série mt76-next 26/11, compteur de replay/PN des trames **groupe**) :
  `mt76_wcid_rx_group_pn_set()` n'attache le compteur qu'aux vifs **STATION** ; le routeur est
  un **AP** ⇒ `group` toujours faux, comportement identique à avant. Justification upstream :
  « an AP receives nothing under its own group key ». Le `rx_drops` replay (~26/23 depuis boot)
  n'est **pas** ce cas (il agrège aussi l'unicast) — il ne bougera pas.
- `9999-eq` (fragment sans station, 05/12 `new`) : redondant, notre `9999-d6` ne pose `msta`
  que si `status->wcid->sta`.

**Portages à la main** : `em` (rebase sur la ligne `end` restante), `ep` (commentaires du fork
autour de `MT76_MCU_CMD_READ`), `504` (branche quantum du store aqm réécrit par `496`).

**Témoins** : seul `504` est observable (`echo "fq_quantum 0" > …/aqm` rend EINVAL). Les autres
sont défense/portabilité **sans témoin** : `mtk_wed_get_rx_capa` et `mt76_mcu_cmd_strip` sont
des `static inline` (invisibles BTF/kallsyms), `505` exige un monitor, `506` un noyau 32 bits.

⚠️ `505` et `506` ne sont **pas encore acceptés** en amont : les retirer si la version
officielle diffère.

## 🆕 04/12/2026 — portage OddBlueDog, **lots 5 → 11** : `9999-64` → `9999-bc` (71 patchs) — ✅ **FLASHÉ `r43224-210ceefd56`**

Suite du tri MilkFlint (`milkflint-25.12`, pin `openwrt/mt76 0936617dc5`) : tout le reste des
patchs fonctionnels triés est porté, lot par lot, chacun avec **dry-run séquentiel** (pin + tous
les patchs du fork en `LC_ALL=C sort`, 0 rejet, **offset 0** sur les neufs, arbre final identique)
puis **contre-expertise @orchestrator** (axes parallèles, findings typés, corrections, re-replay).

| lot | thème | patchs | commits |
|---|---|---|---|
| 5 | crash/UAF (TWT, wcid, A-MSDU, reset, RELAY, `MT76_REMOVED`) | `64`→`80` (17) | `a930c04e7f`→`ce09f6937c` |
| 6 | récupération/init (recovery, WED, efuse, BSS colour, sta_stats) | `81`→`94` (14) | `8cdcf28f39`→`2771c0a704` |
| 7 | PS/BA (reorder, tx_ps, stop rx aggr, L1 release) | `95`→`9d` (9) | `2db50d1440`→`fcbf4145c6` |
| 8 | gel TX (tx-free tronqué, scheduling DBDC, armer/désarmer txq, NAPI) | `9e`→`a4` (7) | `509497960f`→`5405d14573` |
| 9 | perf (TXS, NSS, DMA barrières, WTBL/MIB, mac_work, rings, registres) | `a5`→`b6` (18) | `7b114e04b8`→`fae12fa58d` |
| 10 | stats/debugfs (`CPTCFG_`, tx_attempts, sta associated, mutex debugfs) | `b7`→`bb` (5) | `c26b45c9e7`→`a881001f1d` |
| 11 | probe (`of_node_put` bande) | `bc` (1) | `210ceefd56` |

**Inertes / sans témoin — déclarés, pas masqués** (règle « la finalité ne doit jamais être inerte »)
- lot 8 : `a0` hunk 2 (capture `hw`) inerte sous le garde de `9999-18` ; `a4` laisse
  `MT_WCID_FLAG_RESET` sur les wcid d'interface/global (inoffensif, un seul consommateur) ;
  `a1` garde ses txqs listées pendant la fenêtre d'un full reset (trames émises vers un firmware
  sans la station ⇒ perdues puis retransmises, pas de faute mémoire).
- lot 9 : `b2` inerte sur MT7986 (toutes tailles d'anneau = puissances de 2 ; vaut pour le ring
  1536 de mt7996) ; `b4` largement absorbé par `b3` ; `a5` (`MT_TXS0_FIXED_RATE`) sans consommateur
  connac2 avant — gate ✅ **vérifiée post-flash** (§Relevé `r43224`) ; `a9` : si `rx_event_frags` reste 0 sous charge
  réelle, la linéarisation est inerte sur ce firmware ; `b0` **actif** (le DTS `&wifi` n'a pas de
  nœud `led` ⇒ la LED `mt76-phyN` perd son trigger tpt par défaut).
- lot 10 : `b7` **actif** (backports définit `CPTCFG_MAC80211_DEBUGFS`, pas `CONFIG_`) ;
  `b8` histogramme `tx_attempts` **inerte sous WED** (gardé par `!mtk_wed_device_active()`, or
  `wed_enable=Y` ici) — `data_tx_count` agit côté hôte, défaut 15 = stock, exposé sous
  `/sys/module/mt76_connac_lib/parameters/` ; null frames = type DATA ⇒ soumises à la limite.
- lot 11 : `bc` inerte sur GL-MT6000 (`&wifi` sans nœud `band@`), réel sur les cartes du fork à
  `band@N` + `nvmem-cells "mac-address"` (mt7986 ruijie/smartrg/elecom/iptime).

**Invariants de série** : suffixes **2 caractères hexa** (un `9999-100` trierait *avant* `9999-9e`),
`ff` = plafond ; dépendances d'ordre à ne pas défaire : `9999-63`→`9e`, `9999-18`→`a0`/`a1`,
`9999-95`→`a2`, `9999-55`→`b8`, `9999-78`→`b7`, `9999-a7`→`b2`, `9999-b2`→`b3`.
⚠️ `9999-a8` **remplace `9051`** (supprimé) : 9051 jetait tout morceau de longueur nulle, y
compris le dernier fragment vide d'une trame (frame suivante collée dessus).

## 🆕 05/12/2026 — portage OddBlueDog, **lot 21 hostapd** : `824`, `350`, `900` (3 patchs) — ✅ **commité `9b3011e227`**, non flashé

Arbre `package/network/services/hostapd/patches` (hostapd `831364bf0271` + 177 patchs du fork,
overlay `src/` du paquet inclus). 8 candidats triés ; **5 écartés** (voir plus bas).

| patch | source | contenu |
|---|---|---|
| `824` | `030` | revert de l'amont `1c994da117ad` (« Accept a global nl80211 event to a bridged interface ») : `nl80211_has_ifidx()` redevient `static have_ifidx`, le test `br_ifindex` de `process_global_event()` disparaît |
| `350` | `350` | `nl80211_teardown_ap()` : `wpa_driver_nl80211_del_beacon_all(bss)` remplace le seul clair de `bss->flink->beacon_set` |
| `900` | `900` | l'attente de réponse de `send_and_recv_glb()` passe par `poll()` borné à 5 s (`src/drivers/nl80211_reply_wait.h`) au lieu de boucler sur `nl_recvmsgs()` |

**Sources écartées, preuves**
- `060` (`nl80211: fix reporting spurious frame events`) : la base porte déjà `wpa_supplicant_event(bss->ctx, …)`
  (`driver_nl80211_event.c:2876`, avec `bssid` et `link_id`).
- `080` (longueurs minimales HE/EHT) : la base porte les 4 gardes (`ieee802_11_common.c:388,394,417,423`)
  et les 4 `*_MIN_LEN` (`ieee802_11_defs.h`).
- `051` (IEs de scan) et `470` (survey ACS) : **retirés par l'amont OpenWrt sur cette base** —
  commit `4fccf6885a1b` (« hostapd: drop the patches that the hostap base covers ») : `66442d1bcbf2`
  + `2fe7a2b80e9e` lisent le même attribut et filtrent **chaque** IE (`wpa_supplicant/scan.c:764-834`,
  `driver_nl80211_scan.c:239-249` avertit déjà), et `6d06b4b0781f` (ACS BSS-based) fait le fallback
  que `470` supprime (il rend `acs_survey_is_sufficient()` toujours vrai ⇒ le fallback ne tourne plus).
- `499` (ex-`192`, annulation de scan) : **inerte** — la base annule déjà le même timeout,
  inconditionnellement, à l'entrée de `wpa_driver_nl80211_if_remove()`
  (`driver_nl80211.c:9869`) ; le nouvel appel, même triplet `(handler, drv, bss->ctx)`, rend 0.
  ⚠️ La finalité annoncée (abandonner un scan en vol) **n'est pas atteinte** ; le seul UAF visé
  est déjà couvert là.

**Renumérotation `030` → `824`** : le hunk de `driver_nl80211.h` cite une ligne ajoutée par `809`
(`nl80211_get_link_id_by_freq`), et `809` cite en contexte le prototype que `030` retire ⇒ à `030`
les deux passaient avec **fuzz 1** (règle « ancre périmée »). Placé après `809` : `824`, fuzz 0 des
deux côtés.

**Contre-expertise (3 axes)** : A fidélité = diffs identiques aux sources, 5 exclusions prouvées ;
C forme = 0 problème (symboles, `= {}`, hunk counts, `-p1`), offsets dus à l'ordre (normal).
B logique = `900` sain (cas `err.err==0`, ACK custom, dumps multi-messages, sockets non bloquants,
`NL_CB_MSG_IN` équivalent à `debug_handler`, `sync_reply_handling` intact, `-ETIMEDOUT` non testé
par les appelants) ; `350` sûr (idempotent, `del_beacon` remet `beacon_set=0` avant l'envoi, pas de
double free, ordre avant `nl80211_remove_links`) ; `824` sans orphelin (EAPOL sur le pont passe par
`add_ifidx`/`have_ifidx`) ; `499` confirmé inerte. Replay final : **180 patchs, 0 rejet, fuzz 0,
arbre identique**.

**Limites / sémantique déclarées**
- `900` : un échec de transport dans `nl_recvmsgs()` finit en `-ETIMEDOUT` (la dernière erreur n'est
  que journalisée) ; l'event loop est retenu jusqu'à 5 s pendant une réponse perdue ; `pfd.revents`
  n'est pas inspecté ⇒ un socket mort tourne à vide **au plus** 5 s ; une réponse arrivant **après**
  le timeout est lue par les handlers d'événements (séquence différente) et livrée comme événement ;
  la continuation bloquante d'un dump dans `nl_recvmsgs()` reste hors de la deadline (pré-existant).
  Le header inclut `<errno.h>`/`<string.h>` lui-même (adaptation, déclarée).
- `350` : observable quand le netdev survit à hostapd (BSS non ajouté par le driver) ; quand hostapd
  possède le netdev, `nl80211_remove_iface()` a déjà tourné et les `DEL_BEACON` rendent `-ENODEV`
  (journalisé, sans danger).
- `824` : un événement global nommant l'ifindex du **pont** n'est plus routé vers son BSS ; il
  retombe sur le match wiphy/wdev, ou est ignoré. EAPOL reçu sur le pont : chemin intact.

## 🆕 05/12/2026 — portage OddBlueDog, **lot 20 mac80211** : `350`, `496`→`498` (4 patchs) — commités, non flashés

Arbre `package/kernel/mac80211/patches/subsys` (backports 7.2). Sources `350` `397` `398` `402` ;
**`394` écartée** : son correctif (round 0 → 1) est déjà apporté autrement par `406` (amont Julius
`schedule_open`), vérifié équivalent.

| patch | source | commit | contenu |
|---|---|---|---|
| `350` | `350` (sans en-tête) | `61a034e2bc` | scan/ROC sur canal radar : radio masks (`chandef`/`scan_req`/`offchannel`), `can_leave_ch` public, `scanning_busy`, `cfg80211_radio_chandef_valid` refuse un chandef invalide |
| `496` | `397` | `e57ba28908` | debugfs `aqm` : `codel_target_us`/`codel_interval_us` RW (le swap overlimit/overmemory est **déjà** correct ici ⇒ non rejoué) |
| `497` | `398` | `0de68216e8` | lire `scan_req` **avant** `ieee80211_can_leave_ch()` (corrige l'usage non initialisé introduit par `350`) |
| `498` | `402` | `f65ea3d7b4` | voix estimée selon la **session BA** (`IEEE80211_TXQ_AMPDU`), pas toujours « non agrégée » |

**Contre-expertise (3 axes)** : A 0 P0/P1 (adaptations déclarées exactes) ; C 0 P0, symboles tous
résolus ; B a établi **1 bug réel de la source** : `ieee80211_can_leave_ch()` déréférence `sdata`
(le vif qui scanne) au lieu de `sdata_iter` (celui dont le CAC est trouvé). **Corrigé dans le
port** (`sdata_iter->link[link_id], sdata_iter`) et **déclaré** dans l'en-tête de `350` — inerte à
`n_radio == 0` (notre MT7986 : `mt7915` ne remplit pas `wiphy->radio`), le garde `!n_radio`
court-circuite avant. Replay final : **136 patchs, 0 rejet**, arbre identique.

**Limites / sémantique déclarées**
- `350` : à `n_radio == 0`, masques vides ⇒ contrôles de sens **mono-radio inchangé**, sauf qu'un
  ROC pendant un scan différé démarre maintenant tout de suite au lieu d'attendre la fin du scan
  (terme radar retiré de la condition de file) ; ROC court, le scan reprend après.
- `350` : **dépend de `497`** — sans lui, `req` non initialisé passé à `can_leave_ch` (oops possible
  sur canal DFS). L'ordre de tri `350 < 497` est obligatoire.
- `496` : les boutons CoDel agissent sur `local->cparams` (lues sous `fq->lock` par le chemin CoDel) ;
  résolution 1,024 µs (5000/20000/100000 exacts) ; `buf` passe à 400 (pire cas 317).
- `498` : **inerte sans `501`** (notre 396, qui passe `ampdu` à `calc_expected_tx_airtime`) ; mt76
  agrège la voix (pas de `TX_AMPDU_SETUP_IN_HW`). Témoin : pending AQL VO par trame, plus par PPDU.

## 🆕 05/12/2026 — portage OddBlueDog, **lot 18** : `9999-eg` → `9999-ej` (4 patchs) — commités, non flashés

Thème : PS/TWT/scheduling/stats. Sources `0035` `0124` `0131` `0189` ; **4 écartées car déjà dans
l'arbre** : `0066` (= `9999-18`), `0071` (= `9999-67`/`9999-d4`), `0075` (= **base amont** du pin,
pas `9999-96` qui n'ajoute que les gardes 802.3), `0188` (couvert par `mt7915_mcu_sta_ps_wake()`
de `9999-ce`/`d6`).

| patch | source | commit | contenu |
|---|---|---|---|
| `9999-eg` | `0035` | `d03ca01b30` | station poll : sauter un wcid non publié (`published`, rcu_access_pointer) |
| `9999-eh` | `0124` | `c7c0ee961c` | rendre le txq de l'interface au re-add après full reset |
| `9999-ei` | `0131` | `81fc2debca` | station retirée après reset : ni masque/`num_sta`, ni commandes firmware/WTBL/TWT |
| `9999-ej` | `0189` | `414d6bf0a1` | `restart_pending` en bool simple (hors du byte des bitfields sku) |

**Contre-expertise (3 axes)** : A fidélité = code ajouté complet, 4 exclusions justifiées sur le fond
(attribution de `0075` corrigée) ; P2 corrigés : `eg` ne retire **aucun** test (mention retirée), `ej`
« no witness » reformulé, commentaire `ej` passe de « wiphy lock » à **`rtnl_lock`** (`reg.c` de
backports 7.2). B logique = `eg`/`eh`/`ej` sains (RCU et `return_txq` sous `dev->mutex` vérifiés,
bitfields séparés) ; **P1 déclaré** sur `ei` (voir limites). C compilation = 0 P0, offset 0, arbre
identique. Replay final : **176 patchs, 0 rejet, offset 0** (hors `9999-33`).

**Limites déclarées**
- `ei` : couvre l'ordre où le reset voit la station **encore publiée** (il pose `MT_WCID_FLAG_RESET`).
  Dans l'ordre jumeau (`mt76_sta_pre_rcu_remove` dépublie juste avant que le reset prenne
  `dev->mutex`), le walk du reset saute le slot NULL, ne pose **aucun** flag ⇒ à la suppression :
  `mt76_wcid_mask_clear()` d'un idx possiblement réattribué et `phy->num_sta--` **sous zéro (wrap)**
  de plus ; les gardes firmware/TWT/WTBL ne se déclenchent pas. Même famille : `mt7915_remove_interface()`
  après reset, non gardé. ⚠️ **Suivi ouvert** (correctif à concevoir : le signal fiable n'est pas
  « RESET posé » mais « l'emplacement n'était plus le sien » — la proposition de marquer dans
  `pre_rcu_remove` ne couvre que le cas du slot réattribué, pas cet ordre).
- `eh` : agit après un reset ; témoin : une trame broadcast/multicast en file pendant le reset part
  au retour de l'interface, sans attendre la suivante.
- `eg` : témoin par KASAN (station retirée encore sur la poll list).
- `ej` : race, pas de témoin déterministe (le test KUnit de la source vérifiait le stockage, non porté).

## 🆕 05/12/2026 — portage OddBlueDog, **lot 19** : `9999-eb` → `9999-ef` (5 patchs) — commités, non flashés

Thème : taux/airtime/PHY. Sources `0047` `0065` `0080` `0103` `0202` ; **`0070` écarté : déjà
couvert par `9001`** (même condition `dbdc_support && is_mt7915`, vérifiée équivalente).

| patch | source | commit | contenu |
|---|---|---|---|
| `9999-eb` | `0047` | `3dbe56a78c` | tx power station → auto (0) : pas de bornage multi-chaînes, offsets nuls |
| `9999-ec` | `0065` | `1ffc01f852` | `tx_failed` = trames non ackées seulement (les retries ne comptent plus) |
| `9999-ed` | `0080` | `642d312de5` | poids airtime gardé dans le msta et renvoyé au sta_add ; `vow_atf_en` par défaut dans `register_device` |
| `9999-ee` | `0103` | `8ade79d94d` | `wcid->rate` pris sur les tx status ackés seulement (`failed_txs_rate` pour le stock) |
| `9999-ef` | `0202` | `e96dd4df67` | suppression du `tx_power` mort (amont `41d5d1dd63`, Shiji Yang) |

**Contre-expertise (3 axes)** : A fidélité = conforme, adaptations déclarées (`ec` fondu dans
`mt7915_mac_tx_free_mpdu()`, `ed` sous `dev->mt76.mutex`) ; B = 0 P0/P1 (chemins complets vérifiés :
`tx_failed` lu par `mt7915_sta_statistics`, AQL via `wcid->rate`, poids sous `dev->mutex`, `vow_atf_en`
sans autre écrivain) ; C = 0 P0/P1, symboles tous résolus, offset 0 sur chaque hunk. Correction
appliquée : le commentaire de `ed` (« mac80211 renvoie le poids après reset ») est faux **dans cet
arbre** (`subsys/390` ne notifie qu'à l'insertion) ⇒ réécrit et déclaré. Replay final : **172 patchs,
0 rejet, offset 0** (hors `9999-33`), arbre identique.

**Limites déclarées**
- `ec` : **inerte sous WED** (live ici) — le bloc est sous `!mtk_wed_device_active()` ; le chemin WED
  compte MPDU en échec et retries séparément (`MT_TXS6/7`). Sans WED : témoin `iw station dump`.
- `ed` : agit sur MT7986 (pas MT7915) ; témoin : `airtime_weight` custom après full reset, `vow_atf`
  off qui reste off. Poids posé à la **création** de station : mémorisé mais envoyé au re-add suivant
  (pré-existant).
- `ee` : **actif sous WED** (PPDU) — la validité des bits 16-18 en format PPDU n'est pas établie ;
  un témoin (débit TX d'une station pendant des échecs) le dira. Les statuts MPDU sont le chemin
  testé.
- `eb` : une limite positive que le delta de chaînes amène à 0 (ex. 6 dBm, 4 chaînes) programme
  désormais une vraie limite là où elle était ignorée ; une limite explicite de **0 dBm** reste
  confondue avec « auto » (pré-existant, étendu au multi-chaînes).
- `ef` : **inerte par construction** (calcul jamais lu) — pas de témoin ; le pin précède l'amont.

## 🆕 05/12/2026 — portage OddBlueDog, **lot 17** : `9999-e5` → `9999-ea` (6 patchs) — commités, non flashés

Thème : MU/OFDMA/spatial reuse/efuse. Sources `0060` `0088` `0134` `0190` `0185` `0092`.

| patch | source | commit | contenu |
|---|---|---|
| `9999-e5` | `0060` | `f32fe75787` | LED mux : MT7916 reconnu par `0x7906` (et non `0x7916`, 2ᵉ fonction PCIe du MT7915) |
| `9999-e6` | `0088` | `ca6ef13de3` | DL MU-MIMO seulement si l'AP est beamformer (`vht_mu_ebfee` ne compte plus) |
| `9999-e7` | `0134` | `2d8ddc0beb` | debugfs `spatial_reuse` par radio : auto/fixed/off, `wiphy_locked_debugfs_write`, ré-application au restart (`spr_vifs` par bande) |
| `9999-e8` | `0190` | `5dfc7d7fcb` | reset des états SPR (`spr_vifs`, `spr_dpd_off`, `spr_forced_off`) au full reset, `spr_mode` gardé |
| `9999-e9` | `0185` | `b1759ec131` | MURU live : params `muru_ofdma_dl`/`muru_mimo_ul` (+ `muru_ofdma_ul` minimal de `0091`), `MURU_CTRL` subcmd 81, debugfs `muru`, DL MU-MIMO de bande seulement si un AP MU beamforme |
| `9999-ea` | `0092` | `761df3495c` | `MURU_SET_PLATFORM_TYPE` envoyé au MT7915 seul ; `muru_platform_type` (-1 par chip) |

**Contre-expertise (3 axes)** : A fidélité = 0 P0, code ajouté identique aux sources (seul ajout hors
source : `muru_ofdma_ul`, déclaré) ; P1 corrigé = le merge du bloc RESTART de `0134` avec le
`mt7915_bss_color_restore` local (`9999-91`) désormais déclaré. B concurrence = 0 P0, aucun
deadlock (ordre wiphy → `mt76.mutex`, identique au patron flashé `9999-91` ; `restart_work` tient le
wiphy sur tout `ieee80211_reconfig`) ; champs SPR tous sous `mt76.mutex`, `spr_mode`/`muru_en` sous
le wiphy seul. C compilation = 0 P0/P1, API toutes résolues, checkpatch 0 erreur. Replay final :
**167 patchs, 0 rejet, offset 0** (hors `9999-33` pré-existant), arbre identique.

**Limites déclarées (règle « la finalité ne doit jamais être inerte »)**
- `e5` : **inerte sur cette cible** (MT7986 = `0x7986`, pas de case MT7916) ; corrige les pins des
  cartes MT7916. ⚠️ `coredump.c` garde le **même** `case 0x7916` mort — bug pré-existant du pin,
  hors périmètre.
- `e6` : agit quand l'AP n'est pas MU beamformer (hostapd `mu_beamformer=0` **et**
  `he_mu_beamformer=0`), avec `mu_beamformee=1` par défaut ; en mode STA rien ne change (caps -1).
- `e7` : agit dès l'écriture du fichier ; `sr_scene_detect` reste un paramètre de module lu à
  chaque `mt7915_mcu_add_obss_spr` — le passer avant le mode « auto » ; ré-écrire « auto » sans
  changer de mode ne ré-applique rien si la valeur a changé après coup.
- `e9` : (1) la capacité HE `UL_MU_FULL_MU_MIMO` suit `muru_mimo_ul` **au setup radio only** ⇒ un
  `mimo_ul=1` à chaud fait programmer l'UL MU-MIMO par le firmware sans que le BSS l'annonce ;
  (2) un refus depuis `start_ap` laisse `muru_unapplied` armé (coût : un re-send) ; (3) le flag de
  bande `MIMO_DL` n'est pas ré-évalué quand le dernier AP beamformer s'arrête (jusqu'au prochain
  `start_ap`/écriture/restart). `MURU_DL_UL_TYPE_QUERY` défini sans consommateur (fidélité source).
- `ea` : par `is_mt7915()` comme la source ⇒ le **MT7916** non plus ne reçoit plus le type ;
  sur MT7986, témoin = absence de `MURU_CTRL` subcmd 25 sur la trame MCU au boot.
- ⚠️ MURU et SPR : `wiphy_locked_debugfs_write` exige le wiphy lock, et `mt7915_spr_apply` /
  `mt7915_muru_apply` prennent `dev->mt76.mutex` eux-mêmes ⇒ ordre **wiphy → mt76.mutex**, le
  patron flashé de `9999-91` ; aucun chemin inverse dans le driver (à ne pas défaire).

## 🆕 05/12/2026 — portage OddBlueDog, **lot 16** : `9999-dc` → `9999-e4` (9 patchs) — non flashés

Thème : HE/radiotap/beamforming. Sources `0061` `0055` `0056` `0054` `0089` `0213` `0048` `0058` `0059`.

| patch | source | commit | contenu |
|---|---|---|---|
| `9999-dc` | `0061` | `3739f9ac3b` | MT_MIB_SDR33 = 0x08c (iBF MT7915) |
| `9999-dd` | `0055` | `0afe196788` | pas de STA_REC_BF vide pour station HE-only |
| `9999-de` | `0056` | `f8485fddc0` | `ibf_nrow` par défaut avant le mode (VHT 160) |
| `9999-df` | `0054` | `79d96600eb` | STBC >80 MHz effacés au changement de chaînes |
| `9999-e0` | `0089` | `82bbe282bf` | streams HE au-delà de `rx_nss` non supportés |
| `9999-e1` | `0213` | `13a30625c3` | masque LDPC STA_REC_HT/VHT (upstream nbd) |
| `9999-e2` | `0048` | `fee8e966ab` | MCS HE sans bits DCM/ER_SU dans le tx status |
| `9999-e3` | `0058` | `6c421d2a65` | gabarit radiotap HE-MU `const`, bits dans la trame |
| `9999-e4` | `0059` | `ffb87dd60e` | bande SIG-A réelle, MU décodé avant le RU |

**Contre-expertise (3 axes)** : A = 8/9 byte-identiques au source, `e1` adapté (le fork a déjà le `cap`
SMPS de `9999-c0`) ; B = logique correcte, un P1 (inertie `e1` mal décrite) ; C = API toutes résolues,
0 P0/P1. Corrections appliquées : `e4` **agit sur le MT7986** en monitor (C-RXV groupe 5, pas de garde
`is_connac2`), `e3` ferme une fuite **inter-pilotes** (statique partagé de `mt76-connac-lib`), `df`
efface les bits 6-7 de `phy_cap_info[7]`, `e4` laisse le 2ᵉ canal d'une trame 40 MHz. Replay final :
**161 patchs, 0 rejet, offset 0** (hors `9999-33`), arbre identique.

**Limites déclarées**
- `dc` : **inerte sur MT7986** (le MT798x lit SDR32 haute moitié ; SDR33 n'est lu que sous `is_mt7915`).
- `dd`/`de` : n'agissent qu'avec l'iBF activé (debugfs `implicit_txbf`, défaut 0) ; `de` en plus sur
  un VHT 160 MHz.
- `df` : inerte à masque d'antennes fixe ; agit sur `set_antenna` descendant à 1 chaîne.
- `e1` : **inerte avec les défauts du fork** (netifd pose `ldpc:1`/`rxldpc:1`) ; agit si hostapd est
  configuré `ldpc 0` / `rxldpc 0`.
- `e2` : l'effet dépend du choix DCM/ER_SU du RC firmware (le driver ne pose pas ces bits dans le
  txwi) ; côté RX mt7915, `he_dcm` reste 0 — **bug pré-existant** (`idx & GENMASK(3,0) & BIT(4)`).
- `e0` : toutes les largeurs coupées à `rx_nss` ⇒ sur-coupe théorique si HT/VHT < HE80 (hors de nos
  bandes) ; masque sûr car `max_nss` est borné à 4.
- `e3`/`e4` : monitor/STA seulement ; `e4` atteint aussi la radio intégrée.

## 🆕 05/12/2026 — portage OddBlueDog, **lot 15** : `9999-d8` → `9999-db` (4 patchs) — non flashés

Sources du lot : `0018`, `0053`, `0210`, `0206`, `0207`, `0129`. **`0018` et `0053` étaient déjà
dans le pin** (gardes de longueur MCU/THERMAL/MIB/WA et EEPROM/MU-RU/free-block mot pour mot ;
`0018` y rend `-EINVAL` là où la source rend `-EAGAIN`, équivalent) ⇒ sans objet.

| patch | source | commit | notes |
|---|---|---|---|
| `9999-d8` | `0206` A-MSDU partiel libéré à la désinscription | `b3dac75241` | upstream Eason Lai, cherry `9a5227284c` |
| `9999-d9` | `0207` PN pour CCMP-256/GCMP/GCMP-256 | `1d3ab31eab` | upstream nbd, cherry `3c17c4d96e` |
| `9999-da` | `0129` fenêtre BA `win` vs slots `size` | `fee4649985` | complète `9999-98` (source `0121`/`0124` renumérotée) |
| `9999-db` | `0210` longueurs RX, verrou PN, silent hold | `960433d91e` | sans amont ; seams KUnit et `record.c` écartés |

**Contre-expertise (3 axes)** : A fidélité = 0 P0/P1 (3 imprécisions d'en-tête corrigées) ;
B concurrence = 0 P0, aucun deadlock (ordre RCU d'`aggr_stop` **meilleur** qu'`rcu_replace_pointer`),
`win/size` sans consommateur oublié ; C compilation/forme = 0 P0/P1, API toutes résolues
(backports 7.2 + 6.18.56). Replay final **152 patchs, 0 rejet, offset 0** (hors `9999-33`
pré-existant), arbre identique.

**Limites déclarées (règle « la finalité ne doit jamais être inerte »)**
- `d8` : le flush court **avant** la suppression de la NAPI RX ⇒ une NAPI déjà dans
  `mt76_rx_release_burst()` peut toucher le slot libéré (fenêtre de désinscription, pas l'état
  stable) ; non corrigé pour rester fidèle à l'amont. Sur MT7986, `mt76_dma_cleanup()` libère déjà
  les A-MSDU parqués par file, après `netif_napi_del()` : le site neuf est la phy étendue
  (`mt7915_unregister_ext_phy()`). `mt7663u/s` inertes ici (pas d'USB/SDIO).
- `d9` : témoin inobservable aujourd'hui (AP en CCMP seul) ; élargit une course pré-existante de
  `mt76_wcid_key_setup()` (copie sous `dev->mutex` vs RX sous `tid->lock`).
- `da` : inerte avec les pairs courants (fenêtre puissance de 2 : `win == size`) ; il faut un pair
  qui demande 65.
- `db` : le verrou PN ferme l'arrêt de session ; une session installée entre le lookup et le verrou
  échappe encore (chemin de démarrage) ; lookups sous le RCU de l'appelant ; champs de sonde du
  silent hold écrits sans verrou (une sonde en retard d'un tick, jamais une tenue perdue).

## 🆕 04/12/2026 — portage OddBlueDog, **lots 12 → 14** : `9999-bd` → `9999-d3` (23 patchs) — ✅ **FLASHÉS `r43251-8da02c9cb2`** (05/12, CI `47441109280`, 3 h 28 ; relevé post-flash à faire)

Même méthode que 5→11 (dry-run séquentiel, contre-expertise par axes, corrections, re-replay).
Chaque lot : 0 rejet, arbre rejoué identique à l'arbre visé.

| lot | thème | patchs | commits |
|---|---|---|---|
| 12 | MCU lecture seule (bit 30, retry), SMPS, BF (largeur/NSS), rx STBC, NAPI RX, trames RX gardées | `bd`→`c4` (8) | `a127af8ebf`→`40699bd847` |
| 13 | log FW au reload, clamp puissance, BIP, bande du BA, VoW, phy FILS, CCA, HE radiotap, BF colonnes | `c5`→`cd` (9) | `f1ed1e3e9f`→`62c3bd465f` |
| 14 | record PS, `tx_tries`, pacing, silent hold, sonde minrate, TWT | `ce`→`d3` (6) | `eea58a50be`→`09b06e8d56` |

**Inertes / limites — déclarés, pas masqués**
- lot 12 : `c0` (SMPS) relu seulement ; `c1` corrigé en `IEEE80211_RC_SUPP_RATES_CHANGED` (un
  `RC_BW_CHANGED` dupliquait le STA_REC_BF) ; `c8` (bande du BA) à éprouver si `band_idx` ≠ 0 ;
  `cd` inerte sans eBF ; `c9` ajoute une commande MCU par BSS au boot.
- lot 13 : `c7` (BIP) **inerte en AP** (aucune robust mgmt de groupe reçue ; bénéfice STA mt7981) ;
  `ca` (FILS) non configuré par défaut ; `cb` agit à chaque changement de canal 5 GHz.
- lot 14 : 🔴 **`d1`/`d2`/`d3` inertes sous WED** — `mt76_tx_result()` n'a qu'un site
  (`mt7915_mac_tx_free_mpdu()`), atteint seulement quand le tx-free pose `mpdu_wcid`, ce qu'il ne
  fait qu'hors `mtk_wed_device_active()` (`wed_enable=Y` ici) ; vivants avec `wed_enable=N`.
  `cf` et `d0` sont opt-in (défaut 0, debugfs `tx_tries`/`tx_pace`) ; `d0` n'agit que sur le chemin
  hôte (le forwardé PPE/WED y échappe, comme HFO contourne `cake_mq`).
  🔴 **`ce` — CORRECTION DU 05/12 (relevé `r43251`)** : le FW livré est le **build 2026-05-15**
  (`mt7986_wa.bin` = `DEV_00000020260515120626`, `rom_patch` = `20260515120441a` ; dmesg WM/WA
  `Build Time 20260515120459/120626`) ⇒ **layout v2** (`skb->len ≥ 44`, flag en octet 6). Il est
  donc **PAS « monitoring only »** : `mt76_sta_ps_transition(dozing)` retient réellement les trames
  (défaut amont `ps_sync` on). Témoin : `ps` compte de vrais dozes (station endormie : `dozing 1`,
  `dozes 73`, `longest_ms 33040`). ✅ **En-tête corrigé** (`2e20385c8b`, note seule, aucun hunk).
  `d1` ajoute `mt76_tx_silent_stop()` à `mt76_free_device()` (fidélité 0149, hunk d'abord omis).

🆕 **`9999-d4` — refonte TWT** (OddBlueDog `0135`, commit `a4b0cba308`, ✅ flashé `r43251`) :
scheduling des accords par bande, unités TU acceptées, politique `twt_policy`
(max 60 s par défaut), parse du Teardown (all/flowid), `lost_mask` + trame Teardown
après restart firmware, exclusion des stations TWT du hold PS.
🔴 **P0 évité par la contre-expertise** : le patch amont est écrit contre l'en-tête
**noyau** ; mt76 compile contre **backports 7.2** où `IEEE80211_MIN_ACTION_SIZE(type)`
est fonctionnelle et l'union `action` anonyme (`u.action.action_code`,
`u.action.s1g.variable`) ⇒ adapté (sinon build cassé). Garde `chandef.chan` ajoutée.
⚠️ Le hold PS de d4 **agit sous WED** (événement MCU PS_SYNC + setup/teardown), mais
**TX hôte seulement** : le forwardé offloadé WED/HFO n'y passe jamais — ⛔ ne pas
reconduire « inerte sous WED » (ça, c'est d1/d3). Réserve : `0144` (phase DEMAND,
u64) et `0211` (verrous TWT/debugfs) ; `0215` non portable sans adapter 3 hunks `mcu.c`.

🆕 **`9999-d5` — demande TWT répétée** (OddBlueDog `0144`, commit `c327eb7143`, ✅ flashé `r43251`) :
`mt7915_mac_twt_param_equal()` compare **la phase de chaque temps** au lieu du reste de
leur différence u64, qui débordait quand le temps demandé était passé (le reste n'était
nul que si l'intervalle était une puissance de deux) ⇒ un renvoi identique provoquait
teardown + ADD au lieu d'un ACCEPT. Ferme la réserve de `d4`. Témoin : `twt_status`,
`repeated` qui monte sans `replaced` (seulement avec un appareil qui rejoue une DEMAND ;
inerte sinon). Dépend de `d4` (ancre).

🆕 **`9999-d6` — verrous PS/TWT, RX, debugfs** (OddBlueDog `0211`, commit `15f3af12a8`,$
✅ flashé `r43251`) : record PS refactoré (`__…` interne, wrappers verrouillés `ps_record`/`ps_set`/`ps_wake`,
`sta_ps_update` sous le même verrou), politique TWT **point fixe** (les termes suggérés reviennent
inchangés ⇒ ACCEPT au 2ᵉ échange), remplacement de flux testé avant teardown, gardes RX
(`hdrlen`, wcid `sta`, C-RXV), fwlog/fw_debug_bin sous mutex, `twt_policy` décimal-only,
`twt_teardown` mots vérifiés + RCU, `fixed_rate` borné, split `unregister_hw`/`_device`
(IRQ libérée avant le device), `wfsys_off` (handler muet WFSYS éteint), timeout MCU conditionné
à `hw_init_done`. ⚠️ **Inertes déclarés** : la copie C-RXV est **non atteignable** (`GROUP_5`
seulement avec un monitor, qui coupe `RX_HDR_TRANS_EN`) ; les rejets RX sont **silencieux** ;
`wfsys_off` à sens unique (aucun reset ne passe par `stop_hardware`). `ps_record` n'a pas encore
d'appelant (0215 les apporte). Hand-merges : `mac_ps_release`, chemin d'échec d'enregistrement,
debugfs sans les ancres amont.

🆕 **`9999-d7` — update de débit retenu pendant le sommeil** (Felix Fietkau `0215`, commit
`8da02c9cb2`, ✅ flashé `r43251`) : un `STA_REC_RA` (OMN, `set_bitrate_mask`, SMPS) vers une station
`dozing` **sans TWT** attend son réveil (`mt7915_sta_rc_held()` dans `rc_work`), libéré par
`mt7915_mac_sta_rc_release()` au réveil PS, à un début/fin d'accord TWT et après une L1. ⚠️
**Limites déclarées** : les `STA_REC_RA` **directs** (`mt7915_update_bss_bw()` au changement de
largeur du BSS, chemins `sta_state`/4-address, debugfs `fixed_rate`) ne passent pas par la
retenue ; un « enter » vu entre le test et la commande passe quand même ; un réveil perdu sans L1
laisse l'update en attente ; `changed` non effacé au reset/ré-assoc ⇒ un update redondant possible.
Pas de témoin direct (pas de compteur) : `tx_attempts`/retries plats pendant `dozing 1` puis au
réveil. `mt7915_mcu_sta_ps_record()` (wrapper public de `d6`) reste sans appelant non-test.

### Relevé post-flash `r43224-210ceefd56` (04/12 — 79 commits `87d92a20e0..210ceefd56`, CI `47383184310` **success**, noyau 6.18.56, `uptime` 2 min, boot_id `55b6d860-8a00-45b2-964e-cabbab13bed2`)

| témoin | relevé | lecture |
|---|---|---|
| dmesg | propre — aucun WARN, aucun `err: reg_map is null`, `registering led 'mt76-phy0'`/`'mt76-phy1'` | `b1` (registres par page) OK ; `b0` (LED tpt) **actif** comme déclaré |
| `/sys/module/mt76_connac_lib/parameters/data_tx_count` | **15** | `b8` chargé, défaut stock |
| `rx_event_frags` (phy0, phy1) | **0** / **0** | `a9` inerte sur ce firmware (déclaré) |
| debugfs station (`80:64:7c:3f:43:81` phy0 ; `ca:ab:f7:7a:6b:0d`, `f8:ac:65:25:46:44` phy1) | `fixed_rate`, `hw-queues`, `tx_attempts` lisibles | `b8` déboguefs créés |
| `tx_attempts` | 5 seaux **tous 0** ; `failed` 650 / 307 / 1 | `b8` histogramme **inerte sous WED** (gardé par `!mtk_wed_device_active()`, `wed_enable=Y`) — cohérent avec le déclaré ; ⚠️ `failed` bouge quand même : `tx_failed` est aussi incrémenté par le chemin TXS (`mt76_connac_mac.c:664`), donc son mouvement ne prouve **pas** l'exécution du bloc tx-free |
| `sys_recovery` / `vow_atf` / `muru_debug` | lisibles ; `vow_atf`=1, `muru_debug`=0 | `ba`,`bb` mutex debugfs OK |
| airtime RX/TX | non nuls (ex. 6 863 127 / 5 245 003 µs) | trafic réel, compteurs station cohérents |
| **`a5`** — `hostapd_cli -i phy1-ap0 sa_query f8:ac:65:25:46:44` puis `poll_sta` | débit TX station **inchangé : 1560,0 MBit/s VHT-MCS 9 160 MHz NSS 2** (le débit RX a bougé à part, sans rapport) | ✅ porte `MT_TXS0_FIXED_RATE` **vérifiée** : la requête n'altère pas le rate de la station |


## 🆕 04/12/2026 — lot mt76 « PS + radar » : `9999-34` → `9999-38` (portés d'OddBlueDog, commits `24c4d48ce4` → `5f049c227b`) — ✅ **flashé dans `r43224`**

Cinq correctifs mt76 absent de `openwrt/mt76 0936617dc5`, triés par symptôme parmi les 141
fonctionnels de MilkFlint. Contre-expertise 4 agents : symboles tous présents (A), APPLIQUER (B),
aucun inerte (C), 5/5 PASS (D). Dry-run séquentiel (34→38) : offset 0, fuzz 0.
- `9999-34` radar conservé pendant un scan sw (AP DFS) : `MT76_SCANNING` ne compte que si
  `phy->offchannel` — DORMANT (fenêtre de scan seulement) ; enjeu réglementaire canal 128.
- `9999-35` ré-armement des txqs PS **après** `ieee80211_tx_status_ext()` (helper
  `mt76_tx_ps_rearm`, suppression de l'ancien bloc, ajout chemin TXS) — ACTIF (clients en PS).
- `9999-36` une rafale s'arrête dès que la station s'endort (mt76 #1163) — ACTIF.
- `9999-37` `MT_WCID_FLAG_PS` effacé au reset complet — DORMANT (récupération firmware).
- `9999-38` `non_aql_packets` remis à zéro dans `mt76_wcid_init` — DORMANT ; seuil de blocage
  = `MT_MAX_NON_AQL_PKT` (16), un résidu ne bloque pas seul.
⚠️ Le pin appelle `ieee80211_txq_aql_pending()`, fourni par NOTRE patch
`mac80211/patches/subsys/321-…` — ⛔ ne pas le retirer. Le retrait des hunks KUnit est inerte
(`tests/` absent du pin, rien ne le compile). Reste du tri : PRÉSENT `0101` (couvert par `9999-33`),
SANS OBJET `0110`/`0004` ; candidats suivants non portés : `0018/0019/0186` (MCU), `0024/0025/0093`
(SER), `0026` (WFDMA), `0152/0030/0153` (WED), `0098/0130` (BA), `0069/0036/0102`.

## 🆕 04/12/2026 — série shaper `999-725` → `999-727` (provenance MilkFlint/OddBlueDog `760-01`, réduite) — ✅ **flashée dans `r43224`**

Trois patches `sch_cake` indépendants, chacun écrit pour nommer son fait observable.
Commits : `a7e99e50f2` (725), `68d69d1fe9` (726), `dd7765784d` (727). Dry-run séquentiel
725→726→727 sur 6.18.56 + série `999-710/711..724` : 22 hunks, **offset 0, fuzz 0**,
résultat identique au fichier d'intention.

- **`999-725` — slack du watchdog** (`wake_slack_us`, module_param, **défaut 300 µs — choix de
  Christophe**) : `qdisc_watchdog_schedule_range_ns()` sur les 4 sites ; en partagé (`is_shared`),
  la cible du réveil est plafonnée à `g_sync_time_ns` (200 µs, plancher `NSEC_PER_USEC` si le
  nœud debugfs `sync_time_ns` est mis à 0) ; le slack s'ajoute **par-dessus** le cap ⇒ réveil
  réel jusqu'à tick + slack. Le défaut s'applique à **tout** cake de l'image (cake simple
  compris, sans cap). A/B sur la **même image** : `wake_slack_us` 0 vs 300, upload **lancé sur
  le routeur**, `overlimits` comme témoin d'armement.
- **`999-726` — tas de dépassement borné à `tin_cnt * CAKE_QUEUES`** : besteffort 1024 au lieu
  de 8192, diffserv4 4096 ; boucles bornées par `overflow_heap_len` ; repli = rebuild complet
  une fois puis abandon ; `overflow_timeout = 0` au reconfigure (le jeu de tins change) ;
  **correctif `mb = ib`** de `cake_heapify()` — vrai bug d'amont, prouvé par simulation (tas
  invalide 129 265/200 000 → 0 après correction). Gain CPU sous le bruit : A/B par **deux
  firmwares**.
- **`999-727` — filtre ACK éclairé par un compteur** : `u8 pure_acks` par flux (saturant à 255,
  `cake_flow` garde 80 o), flag `pure_ack` dans `cobalt_skb_cb` **remis à `false` dans
  `cobalt_set_enqueue_time()`** — 🔴 indispensable : `cb[20]` tombe pile sur `IPCB->flags`
  (`IPSKB_FORWARDED`, `ip_forward.c`) et sur `frag_max_size` IPv6 ; sans l'init, tout IPv4
  forwardé paraissait ACK pur ⇒ underflow du compteur, patch **inerte sur sa cible**. Wrapper
  à seuil (1 agressif / 2 conservateur, = condition amont), saut des non-marqués jusqu'à
  candidat, parse du tail seulement au seuil ou petit paquet. Écarts bénins assumés : saturation
  >255 ACK en file, et ACK à flags exotiques non marqués ⇒ jamais plus de drops qu'à l'amont.
  A/B = **deux builds** (ancien filtre vs nouveau, ack-filter ON des deux côtés), `ack_drops`
  comparés à ceux de l'amont.

**A/B `wake_slack_us` 0 vs 300 (04/12, `r43123`, mesuré)** : `speedtest-go --no-download -t 8`
lancé **sur le routeur**, 5 runs par bras entrelacés. Débit montant **789,7 vs 805,1 Mbit/s**
(écart 2 %, sous la variance historique 22 %) ; CPU **956 vs 1 027 ticks** par run (7 %, signe
inversé entre les deux séries) ⇒ **aucun écart établi** ni en débit ni en CPU. Seul signal
cohérent, les deux séries : **`overlimits` du root 172 050 vs 75 860** (~2,3× moins de tenues du
shaper) — mécanisme plausible (réveils groupés), témoin que le paramètre agit, mais ce n'est ni
un débit ni une latence. Conclusion : garder 300 (aucune régression mesurée), ne pas en attendre
un gain CPU à ce débit — les files comptent des agrégats GSO (~64 Ko) et le shaper tient peu de
paquets par réveil. Détail de la méthode : 3 paires puis 2 paires, ordres alternés, restauration
à 300 vérifiée.

⚠️ **Siège live des trois (relevé du 04/12, ère HFO) : le trafic LOCAL au routeur** (forwardé
déchargé au PPE ; l'upload mesuré à 871 Mbit > 850 le prouvait). Depuis SFO (09/12) le forwardé
upload traverse `cake_mq` (~99,7 %), donc 725/727 voient aussi ce trafic ; `ifb4eth1` reste
`ingress` avec le mirred sélectif (flux ciblés). Ne pas conclure depuis un test LAN. Contre-expertise du 04/12 : 6 revues (substrat, une par patch, portage, inertie,
croisée) — le code a été corrigé avant commit sur quatre points (init `pure_ack`, `!iph`,
`overflow_timeout`, cap `g_sync_time_ns` + plancher) et les faits observables réécrits.

## 🆕 30/10/2026 — socles **pesa1234** + **SCS/MSCS** : **1 208 patchs** en trois piles — ✅ **FLASHÉE** (`r43038-8d0ab8d2af`, puis **re-flashée le même soir en `r43041-0a873f6543`** — même code, + les 70 `FLOOR_PKGS` dans l'image ; voir `chantiers-clos.md` §30/10)

**Commits** : `2bc71bb5` (mtk_wed) → `ecb758eb` (`mtk/` branché) → `193195e6` (mac80211) →
`c93bd6ef` (hostapd) → `4e14d197` (couche noyau) → `577a56a4` (overlay hostapd) →
`259024cd` (bump mt76) → `8d0ab8d2` (fix `0007`). CI `40964901332` ✅, flashée, **WiFi OK**.

### Trois piles, un seul compte

| Pile | Patchs | Détail |
|---|---|---|
| **Noyau** | **746** | + `797-00` (`enum cfg80211_flow_field`, `cfg80211_flow_key/info`) et `9999-797-01/02` en `mediatek/` (ops `flow_prio`/`flow_flush`, `mtk_foe_entry_get_flow`, idle time) |
| **mac80211** | **267** | socle **47** (TID-to-link 423-427/476-477/479, AP-VLAN 451-462, UAPI 013/014) + **SCS 26** (431-483) |
| **hostapd** | **175** | socle **66** dont SCS (853-862/869/885) + **overlay** `src/ap/ubus*`, `ucode*`, `src/utils/ucode.c` |
| **mt76** | **20** | bump `467ae2e3` → **`0936617d`** (28/10) + 8 ancres rafraîchies |

`mtk/` (9 patchs, airtime/timeouts/TX queues) est **branché pour la première fois** : il n'était
listé dans **aucun** `PatchDir` (ni chez nous, ni chez immortalwrt/master, ni chez pesa) ⇒ inerte
depuis son ajout du 16/08. Le `PatchDir` est posé par **`ecb758eb`** (29/10 05:07) ⇒ appliqué dans
`r43038` puis `r43041`. ⚠️ **Ne pas reconduire** « airtime_flags lisait VIDE le 29/09 » : le journal
montre `3` (`AIRTIME_TX|RX`) le 13/09 et sur **deux** relevés ; c'est `9901`, appliqué depuis
`r43038`, qui le fait passer à **0** (verdict au §30/10). Garde
`$(if $(CONFIG_TARGET_mediatek_filogic),…)` après `subsys/`, répliquée dans `Quilt/Refresh/Package`.

### Méthode qui a marché

Comparer par **`Subject` normalisé + empreinte exacte des lignes `+`/`-`**, jamais par nom :
sur mac80211, 53 « manquants » par nom n'étaient que **47** réels (les `008-015` de pesa sont nos
`402-407`, adaptés à ±1 ligne) ; sur hostapd, 66 par nom = 66 réels.

### Les trois échecs CI — trois classes que le dry-run ne voit pas

| # | Erreur | Cause | Correctif |
|---|---|---|---|
| 1 | `implicit declaration 'hostapd_ubus_notify_adv_ttlm'` | l'**overlay du paquet** (copié avant les patchs) était resté à l'amont : les patchs appellent des fonctions ajoutées par pesa | adopter ses 5 fichiers d'overlay |
| 2 | `mtk_wed_device_ppe_check requires 5 arguments, but only 4 given` | `797-01` passe la macro à **5 args** ; notre mt76 (`467ae2e3`) appelait avec 4 | **bump** `0936617d`, pas de patch maison |
| 3 | `expected expression before '.'` | **mon** ré-ancrage de `0007` avait posé `.post_channel_switch` dans `mt7915_reconfig_complete()` au lieu de `mt7915_ops` ; le script de régénération avait rediffé contre un état déjà fautif | hunk ré-écrit sur `.set_sar_specs`/`.get_stats` |

⚠️ `build.yml` tourne avec **`IGNORE_ERRORS=m`** : un paquet en échec n'arrête pas le build. Au
dépouillement, chercher **`ERROR: package`** — pas une impression générale.

### Preuves que les 1 208 patchs sont dans l'image

1. **Log du build vert** : chaque patch a sa ligne `Applying … using plaintext` ⇒ **746 + 267 +
   175 + 20 = 1 208 vus, 0 manquant**. Seul `Patch failed!` du log : `qosify/001-add-multiqueue-option`
   (paquet inutilisé, toléré) ; seul autre `.rej` : `ltmain.sh` du libtool hôte.
2. **Live (SSH)** : `mtk_wed_flow_prio`, `mtk_wed_flow_flush`, `mtk_foe_entry_get_flow`,
   `mt7915_post_channel_switch` à **1** dans `/proc/kallsyms` ; **13** chaînes `MSCS…` dans
   `/usr/sbin/wpad` ; **67** occurrences de `scs` dans `mac80211.ko`.

### Non vérifié

- 🔴 **La fonctionnalité SCS/MSCS elle-même : INERTE SUR MT6000, CAUSE IDENTIFIÉE** (constaté le
  30/10 au soir). Toute la chaîne hostapd est gardée par `drv_flags2 & WPA_DRIVER_FLAGS2_SCS/_MSCS`
  (`853` l.28 et l.38, `885` l.29/58), drapeau posé par hostapd depuis
  `NL80211_EXT_FEATURE_SCS/_MSCS` (`870`, `wiphy_info_ext_feature_flags()`). Or **aucun driver de
  l'arbre ne l'annonce, sauf `hwsim`** (`445` l.107-108) ; **`mt7915e` — notre radio — ne contient
  aucun « scs »**. ⇒ les bits d'Extended Capabilities **54** (SCS) et **85** (Mirrored SCS) ne sont
  jamais annoncés (`858`), aucune requête n'est traitée. Confirmé live :
  `iw phy phy0 info | grep -i scs` ⇒ **vide**, alors que `strings /usr/sbin/wpad | grep -c MSCS` ⇒
  **13** (« présent » ≠ « utilisé », et cette fois l'écart est localisé : couche driver).
  - **Amont `openwrt/mt76`** : HEAD = `0936617dc5` (24/10) = **notre snapshot `2026-10-28`** ⇒ rien
    de plus récent à porter. L'API 802.11 SCS n'y existe que pour **`mt7996`**
    (`mt7996/init.c:533-534` pour les deux ext-features, `.sta_set_scs = mt7996_sta_set_scs`
    `mt7996/main.c:3457`), via des commandes MCU propres à ce chip.
  - **Fork `mediatek/mtk-openwrt-feeds`** (poussé le 30/10) : l'API standard n'y est aussi que pour
    **`mt7996`** (`0038-mtk-mt76-mt7996-enable-SCS-feature-for-mt7996-driver.patch`) ;
    `NL80211_EXT_FEATURE_SCS` = **0 résultat** dans tout le dépôt.
  - ⛔ **Deux homonymes à ne pas confondre** : `mt7615_mac_set_scs(phy, bool)` (`scs_en`) = la
    **réutilisation spatiale** des anciens chips ; et
    `1040-wifi-mt76-mt7915-support-scs-feature.patch` (MTK, 2023) = une **remontée de statistiques
    vers le firmware** (debugfs `scs_enable`, `mt7915_mcu_set_scs_stats()` chaque seconde, limité
    aux apsoc 7986/7981, SDK 5.4) — **pas** le Stream Classification Service.
  - ⇒ Support `mt7915` = **développement original** (driver + firmware), hors méthode upstream ;
    changer de version de mt76 n'y changerait rien.
  - 🔴 **PREUVE CÔTÉ FIRMWARE (30/10)** — l'interface d'installation d'une règle SCS est
    **propre à mt7996** : `mt7996_mcu_set_scs()` émet `MCU_WMWA_UNI_CMD(MURU)` avec le tag
    `UNI_CMD_MURU_SET_QOS_CFG` et `MURU_QOS_FLAG_UPDATE`=20 / `MURU_QOS_FLAG_DELETE`=21, en
    transportant `scs_id` et `qos_ie[44]` (l'élément QoS Characteristics). Or la **seule** commande
    « SCS » de `connac2`/`mt7915` est `MCU_EXT_CMD_SCS_FEATURE_CTRL = 0x82`, ajoutée par le patch
    MTK `1040` : elle **active** la fonctionnalité et **pousse des statistiques** toutes les
    secondes — elle **n'installe aucun descripteur**. ⇒ le firmware mt7915 **n'a pas** de chemin
    d'installation SCS : ce n'est pas un manque de driver, c'est une **capacité firmware absente**
    (blob fermé ⇒ hors de nos mains). Réserve honnête : l'absence d'une commande dans les sources
    ouvertes ne prouve pas qu'un blob n'en cache pas une ; mais MediaTek lui-même, pour le 7986, a
    choisi `0x82` pour l'homonyme statistiques.
- **Effet des 9 patchs `mtk/`** (airtime, timeouts d'association, TX queues) : modifient du code
  existant sans créer de symbole ⇒ pas de discriminant binaire — **une exception mesurée,
  `9901`** : son effet EST observable (`airtime_flags`) et il est **contre-productif**. Il rend le
  défaut amont (`TX|RX`) conditionnel à `NL80211_EXT_FEATURE_AIRTIME_FAIRNESS`, testée dans
  `ieee80211_alloc_hw()` — donc **avant** que mt76 ne déclare la feature (`mt76_phy_init()`,
  `mac80211.c:451`, appelé par `mt76_register_phy()` après `mt76_alloc_phy()`) ⇒ **0** au lieu de
  **3**. Mesuré le 31/10 : lecture debugfs vide. Compensé par `rc.local` l.100-101
  (`printf "3"`) ; **décision du 31/10 : laissé en l'état**. Détail : `systeme-routeur.md` §31/10.

## 🆕 27/10/2026 — bump noyau **6.18.52 → 6.18.55** + refresh complet de l'arbre de patches — ✅ **FLASHÉE** (`r41096-6f78758e62`)

**Déclencheur** : l'amont ImmortalWrt est passé à `LINUX_VERSION-6.18 = .55` (commit `db9616b9af`,
04/10) alors que le fork, sans merge amont depuis le **23/08**, restait `.52` — d'où les ~52 paquets
`apk list -u` résiduels après flash.

**Commits** : `0552b0928b` (conteneur : `luci-app-irqbalance` dans l'image) → **`a88095a9b2`**
(bump + refresh) → **`6f78758e62`** (retrait de `890`). CI `40473532683` ✅, flashé `r41096`.

**Méthode (sans build local, règle 7/9)** — harnais de dry-run, à refaire tel quel à chaque bump :
1. `target/linux/generic/kernel-6.18` = `.55` + **hash amont** `f4106380…`.
2. Récupérer **les fichiers ciblés par nos patches** à `v6.18.55`
   (`raw.githubusercontent.com/gregkh/linux/v6.18.55/<chemin>` ; `git.kernel.org/plain` renvoie
   **403 à `urllib` sans `User-Agent`**).
3. **Copier d'abord les overlays du build** : `target/linux/generic/files/` **et**
   `target/linux/mediatek/files-6.18/` — sans eux on voit de faux échecs (`863` sound-wm8960 cible
   un dts absent du noyau stable).
4. Rejouer **dans l'ordre OpenWrt** : `backport-6.18` → `pending-6.18` → `hack-6.18` →
   `mediatek/patches-6.18`, séquentiellement (`patch -p1 --forward --batch`).
5. Ré-ancrer : snapshot des cibles avant application, `diff` après, réécriture
   `préambule d'origine + corps neuf`. ⚠️ **dédupliquer les cibles** (`--- a/` **et** `+++ b/`
   produisent sinon des hunks dupliqués).

**Résultat** : **641/641 CLEAN — 0 offset, 0 fuzz** (166 patches réécrits, `+1080/−1049`).

| Patch | Sort | Raison |
|---|---|---|
| `890-serial-8250-…-UPIO_AU` | **supprimé** | 6.18.55 porte déjà `case UPIO_AU: break;` ⇒ `8250_port.c:462: duplicate case value` (1ᵉʳ échec CI) ; l'amont a retiré le même patch |
| `706-v7.2-bus-mhi-…round-up-nr_irqs` | **supprimé** | `.55` a déjà `roundup_pow_of_two(...)` |
| `751-v7.2-net-dsa-qca8k-…-force-mode` | **supprimé** | `.55` a déjà le mode forcé + `QCA8K_PORT_PAD_SGMII_FORCE_MODE` |
| `737-10`, `795-05`, `750` | **adopté la version amont** | `diff` = `@@` seuls, sémantique identique |
| `942-04` (rename realtek) | **régénéré** | l'amont a modifié `rtl8365mb.c` (2222 l. au lieu de 2294) : le hunk de suppression ne matchait plus |
| `700` (flowtable netdev events) | hunk `module_exit` ré-ancré | `.55` ajoute `rcu_barrier()` |
| `999-2711` (RSS) | ancre `MT7981_CAPS` corrigée | `MTK_GMAC_EEE` ajouté par un autre patch |
| `999-9910` (NAPI order) | hunk `mtk_unreg_dev` **retiré** + boucle re-ancrée | `.55` a déjà le garde `reg_state` |

⚠️ **Leçon (classe `890`)** : **un dry-run ne la voit pas** — un patch qui *ajoute* un `case`/`#define`/
une fonction **déjà présent** s'applique proprement et ne casse qu'à la compilation. Le seul crible
pré-CI est de comparer les **symboles ajoutés** aux fichiers de la version visée. Fait ici sur 640
patches : 91 collisions brutes → 29 après exclusion des réécritures → **1 vraie** (`890`), le reste
étant des `switch`/fonctions neufs ou des variantes `#ifdef` (`732-00`, `902`, `704`, `747`, `750`,
`737-10`, `010-bbr3-0016`). Aucun `EXPORT_SYMBOL` dupliqué.

**Preuves post-flash (`r41096`, uptime 5 min)** : `uname -r` = `6.18.55` ; `kernel-6.18.55~2400fd2b1f…` ;
**sentinelle BBRv3 ✅** `bbr:(… version:3, bw_hi:79072192bps, extra_acked:4, mode:2,
phase:PROBE_BW_UP)` ; HFO `1`/`1`. Root `eth1` = `mq` car `qos-mt6000.global.enabled='0'`
(**choix délibéré du 27/10** — voir `CLAUDE.md` §ÉTAT QoS) ⇒ `cake_mq` **non exercé** sur `.55`.

**Rollback** : `~/retrait-patches-20261027/patches-before-refresh-20261027-0654.tgz` (arbre de
patches d'avant, 1,1 Mo, **hors git** ⇒ c'est l'unique retour en arrière).

## 🆕 15/10/2026 — série `cake_mq` `999-718` → `999-722` : split de débit à la demande (portage Segalmen) — ✅ **FLASHÉE**

**Tip = `r41068-b640494e81`** = `r41063` ➕ 5 commits du 15/10 (`6d603135b8` `607188e56e`
`1cf196fa9d` `e97cced858` `b640494e81`) ; CI **`38682522464`** ✅ (4 h 10) ; noyau `6.18.52` inchangé.

**Provenance** : dépôt **`Segalmen/cake-mq-patches`** (`tools/rss-port-pick.py`,
`instrumentation/712`, `instrumentation/713`, `instrumentation/714`, `patches/720`, `patches/729`).
Notre `999-714` portait **déjà** son `713` verbatim (la mesure servie) ⇒ le port ne porte que le
**split**.

| Nôtre | Commit | Rôle | Son original |
|---|---|---|---|
| `999-718` | `6d603135b8` | **v1** : une instance non saturée réserve `servi + 25 %`, les saturées se partagent le reste ; knob debugfs `rebalance` (**défaut 0**) | son `712` |
| `999-719` | `607188e56e` | knobs runtime (`active_hold`, `ewma_shift`, `v1_headroom_shift`, `v1_sat_shift`, `v2_spare_pct`) + **v2** (jamais sous la part égale) + compteur `overcommit` dans `stats` | son `714` |
| `999-721` | `1cf196fa9d` | **drapeau `demand`** armé au refus du shaper ; ligne `demand` dans `stats` | (le nôtre) |
| `999-722` | `e97cced858` | **bloc d'application** : relit `q->rb_cap` + étend la garde au tick en mode rebalance | (le nôtre) |
| — | `b640494e81` | correction de l'**en-tête** de `999-718` (le hoist est **nôtre**, pas le sien) | — |

**Trois adaptations, écrites dans les en-têtes** :

1. **La mesure est déjà nôtre** : `999-714` embarque son `713` verbatim ⇒ `999-718` n'ajoute que le split.
2. **Échantillonnage** : son `712` ancre sur `q->last_checked_active`, **sans écrivain depuis notre
   `999-711`** (lit `0`) ⇒ sa garde `if (q->last_checked_active && dt)` laisserait `r = 0` **pour
   toujours** et le mécanisme **inerte**. Le port garde notre bloc d'échantillonnage (ancré sur le
   tick publié) et ne consomme que sa sortie.
3. **Le hoist est nôtre** : son `712` calcule **et** applique `new_rate` à **un seul** site ; notre
   `999-714` en avait **deux** consommateurs (bloc stats + bloc d'application). Le port calcule
   **une fois**, dans le bloc de synchro ⇒ `rb_cap` **égale** enfin le débit appliqué au même tick
   (avant, il dérivait de `active_queues` relu **avant** l'hystérésis ⇒ **un tick de retard** sur le
   débit réellement posé). ⚠️ Ce hoist **retire la déclaration** que le bloc d'application se
   faisait ⇒ `999-718` **ne compile pas seul**, il faut `999-722` (constaté : la CI **échouée** sur
   `net/sched/sch_cake.c:2401:42: error: 'new_rate' undeclared`).

**Pourquoi `999-721` existe.** Le critère de saturation non-v1 du `714` de Segalmen s'écrit
`sat = throttled && sch->q.qlen`. Ce terme **ne peut pas** faire ce que dit son commentaire : la
mesure tourne dans `cake_dequeue` **après** la garde de tête `if (!sch->q.qlen) return NULL;`, et
`qlen` n'est décrémenté que **plus loin** (`cake_dequeue_one`) ⇒ il vaut **≥ 1** sur tout le bloc,
le terme est **toujours vrai** et le critère retombe sur « `throttled` ». Impossible à réparer sur
place : `overlimits` n'a que **deux** sites d'incrément — `cake_enqueue` sous `if (!sch->q.qlen)`
(la **file est VIDE**) et `cake_dequeue` au début (**le shaper refuse**) — et l'information
discriminante n'est **pas** dans la longueur de file au point de synchro. ⇒ armer un drapeau
**là où c'est vrai**.

**Pourquoi `999-722` existe.** Le port laissait `new_rate` **non déclaré** hors du `spin_trylock`
⇒ compilation **échouée**. Ma vérification de chaîne était **circulaire** : `tree/` et le patch
portaient le **même** défaut, donc `diff -q` concordait (leçon :
[[feedback-dryrun-ne-prouve-pas-compilation]]). `999-722` répare **deux** choses — la
**déclaration** (relecture de `rb_cap`, avec repli qui reproduit le calcul pré-`999-718` quand
`rebalance = 0` ou `rb_cap = 0` ⇒ **mode 0 bit-identique**) et la **garde** (en mode rebalance le
bloc repasse **une fois par tick**, sinon le water-filling serait **inerte** entre deux transitions
du compte d'instances).

**Preuves post-flash** (`r41068-b640494e81`, relevé 15/10) :

- `cake_mq/rebalance` **présent**, `0644`, **`0`** ⇒ `999-718` dans l'image.
- ligne **`demand`** dans `cake_mq/stats` (egress **41**) ⇒ `999-721` dans l'image.
- `v1_headroom_shift 2` / `v1_sat_shift 3` / `v2_spare_pct 100` / `ewma_shift 2` / `active_hold 0` ⇒ `999-719`.
- `demand 41` **=** `saturated 41` : en mode 0 le patch pose `sat = demand` ⇒ l'égalité **stricte**
  est la signature que le chemin est cohérent, pas une coïncidence.
- root `eth1` = `cake_mq` `850Mbit diffserv4 triple-isolate nat wash ack-filter-aggressive
  no-split-gso rtt 30ms …`, `rebalance = 0` ⇒ **datapath bit-identique** à la série précédente.

**Offsets d'application (log CI `38682522464`)** — la série s'applique dans l'**ordre du glob** et
**deux fois à l'identique** (passage headers toolchain, puis build cible) : `999-714`/`715`/`716`/`717`
et **`999-722` = offset 0** ; `999-711` (−4, +1), `999-712`/`713` (−1), `999-718` (−1), `999-719`
(−1), `999-721` (−1). ⇒ **`999-722` est le seul à coller pile** : son en-tête de hunk avait été calé
sur la **numérotation réelle du build** (`@@ -2395`). Le `-1` des aînés est le drift pré-existant.
**0 rejet, aucun fuzz** dans tout le bloc `hack-6.18`.

⛔ **`rebalance` reste à `0`** : ce flash **n'active rien**. Le passer à `1` ou `2` est une
**décision de Christophe**, jamais un effet de bord.

## 🆕 27/09/2026 — migration `mac80211` → backports **7.2** (chantier CLOS, flashé)

**Couple adopté** : `backports 7.2` + mt76 `be5ce791`, **même noyau 6.18**. Le répertoire
`patches/` de mac80211 a été **remplacé** (pas fusionné) ⇒ **170 patches = 158 amont + 12
nôtres** (`mtk/` 9 + `subsys/950-00x` 3). `PKG_VERSION:=7.2`. Commits **`a6dfbe882f`**
(mac80211) et **`f0e5ac8809`** (mt76), poussés, CI **`36303547191` = `success`**, ✅ **flashé
`r41038-7ac2105d61`**. Détail complet et preuves : **`chantier-wifi-7.2.md`** (première autorité).

- **Retirés** : `mtk/0015` (obsolète) et `mtk/0022` (absorbé par 7.2). **`mtk/9901` CONSERVÉ** —
  7.2 pose `airtime_flags` **inconditionnellement**, notre garde sur
  `NL80211_EXT_FEATURE_AIRTIME_FAIRNESS` doit rester.
- ⛔ **`0028-0037` n'existent PLUS** (absorbés) : tout renvoi à ce token est périmé.
- 🔴 **Leçon de méthode — l'ORDRE D'APPLICATION est ÉCRIT** : `mac80211/Makefile:344-353` =
  `build/` → `subsys/` → `mtk/` → `ath*`, **chaque répertoire trié par `ls | sort`**
  (`quilt.mk:61`) ⇒ **`subsys/950-002` passe AVANT `mtk/9901`** (essentiel : `9901` encadre
  d'un `if` une **ligne de contexte** du hunk `main.c` de `950-002`). mt76 est un **kmod**,
  répertoire **plat** ⇒ simple `ls | sort` (`quilt.mk:87`). Validation : mac80211 **12/12**,
  mt76 **20/20**.
- 🔴 **Un dry-run par patch ISOLÉ ne prouve RIEN sur un jeu ORDONNÉ** : `9906` avait été déclaré
  « à jeter » à tort — il est **couplé à `0036`** (les deux patchent la **même ligne**
  `jiffies + IEEE80211_ASSOC_TIMEOUT_SHORT`). Isolé contre l'arbre vierge (`*1`), son contexte
  (`*4`, posé par `0036`) n'existe pas ⇒ faux échec. **Jouer séquentiellement, dans l'ordre du build.**
- 🔴 **Le dry-run ne voit pas une absorption SÉMANTIQUE** (cas `0020`, côté mt76) : la cible
  fait **la même chose autrement** (amont `c0af238844`), et **mieux** (garde `dbdc_support`).
- ⚠️ Les **9 patchs `mtk/`** restent **non prouvables au binaire** (constantes, contrôle de flux,
  variable locale) — cf. §« Ce qui est prouvable d'un patch dans une image » — **sauf `9901`**,
  observable via `airtime_flags` et **contre-productif** (cf. §30/10, verdict du 31/10).

---


## 🆕 18/09/2026 — rebase noyau 6.18.44 → 6.18.52 (+ série netfilter)

**Branche `bump-6.18.52`, 6 commits `6a2a4ab98b` → `fb83c59137`, fusionnés en
fast-forward dans `openwrt-6.18` (`20cb8de79f` → `fb83c59137`) et poussés. CI run
35387580353 → 🔴 **ÉCHEC** (`737-02`, arbre de patches resté en `.44`). **Correctif =
`3d1c7b46a1`** (alignement sur l'amont `.52`, 62 fichiers). **CI run 35402808190 →
🔴 ÉCHEC à son tour**, cause **distincte** : `pending-6.18/891-usb-xhci-…` est **obsolète**
(le fix `xhci_get_usb3_hcd` est **déjà** dans 6.18.52, l. 2043) ⇒ **2ᵉ correctif =
`77411b05fc`** (suppression du seul `891-*`) ; **CI run `35411939736`**.
Aucun flash.**

Cause racine de **tous** les conflits de ce chantier : notre fork est **ImmortalWrt**, pas
openwrt/main ⇒ chaque cherry-pick et chaque refresh de patch diverge.

### Versions
- `target/linux/generic/kernel-6.18` : `.44` → **`.52`** (`LINUX_KERNEL_HASH-6.18.52 =
  2b69564f7d4fea0c859b1959ba33709ee6e9139bd100e30a853b57159a8221b8`).
- Échelle **amont** de référence, suivie **dans l'ordre, sans sauter la .50** : `5edc3c1b`
  (.45) → `87e52899` (.46) → `af76d8e9` (.47) → `f42e9340` (.48) → `02f267cb` (.49) →
  `f1e0c4ac` (.50) → `829a6e6f` (.51) → `ddbf9c85` (.52). Chez nous le bump tient en **un
  commit** (`6a2a4ab98b`) + **trois commits de refresh** (`91bd22973c`, `e4be351340`,
  `9941ace7a8`).
- ⚠️ **Style de patch** : les nôtres sont **quilt** (`--- a/` + `+++ b/`, **sans**
  `diff --git`/`index`) ; l'amont porte ces lignes. Le commit de refresh du tip du PR
  (`db25d8281e68`) les **retire** et tronque le contexte ⇒ il produit exactement notre style.
- `git apply --numstat <patch>` valide la **cohérence interne** d'un patch **sans arbre
  source** — utilisé systématiquement comme contrôle de structure.
- ⚠️ **Sémantique des `@@`** : le numéro *ancien* est la position dans la source **telle
  qu'elle existe quand CE patch s'applique** (donc après tous les patchs antérieurs de
  l'ordre de build). `generic/pending-6.18/` s'applique **avant** `generic/hack-6.18/`, et
  le tri est **alphabétique sur le nom** (`675-14` < `699` < `700` < `708-*`).

### `699-*` — portage de l'amont `aa9479b0` (commit `fe915fb1a6`) — ⛔ **RETIRÉ le 07/10 (`74fc086d3c`)**
`target/linux/generic/pending-6.18/699-netfilter-flowtable-set-out-ifindex-when-the-forward.patch`,
59 l. : dans `nft_dev_forward_path()`, quand `info.outdev` est nul, poser
`route->tuple[dir].out.ifindex = dst->dev->ifindex;`.
⛔ **Ce patch n'existe PLUS dans l'arbre** : `74fc086d3c` (07/10) l'a **supprimé**, subsumé par
`676-02` (qui, à l'inverse, **fait échouer** la découverte du chemin forward au lieu d'écrire un
`out.ifindex` incomplet). Le paragraphe ci-dessous est **historique** (rebase du 18/09).
- ⛔ Le jumeau amont `1b7bda66` (« xt_FLOWOFFLOAD: always set the flow output ifindex »)
  est **écarté — inerte** : `xt_FLOWOFFLOAD` n'est construit dans **aucun** de nos configs.
- ⚠️ C'est le **même correctif logique** que le rafraîchissement amont de notre `650`, mais
  transposé dans `xt_FLOWOFFLOAD.c` ⇒ là aussi **inerte** chez nous.

### Les 8 fichiers `675-*` réalignés (commit `fb83c59137`)
`chbgdn` a **force-pushé** le PR #24038 sur 6.18.52 et rafraîchi la série : **6 des 14**
fichiers restent byte-identiques, **8 divergent** — adoptés **verbatim dans NOS noms de
fichiers** (jamais de doublon au nom amont).

| fichier | nature de l'écart |
|---|---|
| `675-02` | ajoute `nf_reset_ct(skb)` sur la branche *untracked*, + en-têtes |
| `675-04` | **déplace** `info->ingress_vlans \|= BIT(info->num_encaps);` **APRÈS** le contrôle `num_encaps >= NF_FLOW_TABLE_ENCAP_MAX` ⇒ **vrai correctif de débordement** |
| `675-05` | **contexte** `@@` : `-1616 const struct net_bridge_vlan *range_end);` → `-1617 u16 pvid);` |
| `675-11` | supprime un `memset(tuple->encap, …)` redondant, **déplace les includes** (`etherdevice.h`/`ppp_defs.h` → `nf_flow_table_path.c`) et **réordonne les sections** du patch |
| `675-06`, `675-07`, `675-10`, `675-13` | **en-têtes `@@` seuls**, aucun contenu |

⚠️ **Le `675-05` n'était pas cosmétique** : les deux baselines portent un **contexte
différent** sur `br_vlan_can_enter_range()` (`*range_end);` chez nous, écrit pour la
baseline .44, vs `u16 pvid);` au tip, rafraîchi pour .52) ⇒ notre copie n'aurait tenu que
par le **fuzz**. C'est l'illustration de la règle : un en-tête périmé **seul** est
inoffensif, c'est un **contexte** qui change qui casse l'application.

⚠️ **Méthode de mesure obligatoire** : comparer le **payload seul** (à partir de la 1ʳᵉ ligne
`--- a/` ou `diff --git`). Sinon les lignes du message de commit (`From:`, `Subject:`,
`Based on`, `Signed-off-by:`) polluent le compte et font croire à des divergences qui
n'existent pas.

⚠️ **Piège des noms** : l'amont **dérive le nom du fichier du sujet du commit**
(`675-02-…-double-vlan-and-pppoe.patch` vs notre `…-double-vlan-pppoe.patch`, idem
`675-07`, `675-10`, `675-11`, `675-13`) ⇒ apparier **par le préfixe `675-NN`, jamais par le
nom** — même classe de piège que le renommage `701-03 v7.0` → `v7.2`.

### Effets de bord mesurés sur les patchs appliqués APRÈS `675-*`
- `include/net/netfilter/nf_flow_table.h` : apport net de la série **+10 → +10** ⇒ l'en-tête
  `@@ -303,6 +303,11 @@` de notre **`650`** reste calé.
- `net/netfilter/nf_flow_table_path.c` : **+1 ligne nette** ⇒ les en-têtes de **`699`**,
  **`708-01`**, **`708-02`** sont décalés d'au plus **1 ligne**. **Vérifié : 0 ligne de
  contexte de `699` ne tombe dans un bloc ajouté** par `675-04/11/13` ⇒ **décalage pur**,
  absorbé par la recherche de contexte (`patch` traite les numéros de `@@` comme des
  **indications**, pas comme des adresses).
- **`650`** : fusion **3-way** (`git merge-file -p --diff3`). Notre contenu fork-local
  (**per-netns DSA flowtable roaming**) préservé à **100 %**, le fix .52 de l'amont repris,
  le hunk de création recompté à **N = 766** (760 nôtres + 6), et le hunk
  `nf_flow_table.h` gardé **chez nous** (`@@ -303,6 +303,11 @@` — le `302` amont ne voit pas
  notre série `708-*`).

### Contexte PR #24038 au 18/09/2026
Tip **`db25d8281e68`** (12 commits), `state: open`, **`draft: true`**, `mergeable: true`.
CI du tip **3/3 verte**, dont **`Build Kernel` = success** (run 35371538962) ⇒ la série
`675-*` du tip **s'applique et compile** sur 6.18.52.

### 🆕 24/09/2026 — portage de l'amont `675-15` (bridge flow software forwarding)

Suite du PR #24038 : l'amont a poussé **`c46bef18`** (« generic: fix bridge flow software
forwarding », `Link:` → `pull/24038#issuecomment-5790185621`) le **23/09 à 16:36 UTC**,
**un seul fichier**, **+262/−0**.

- `target/linux/generic/pending-6.18/675-15-netfilter-fix-bridge-flow-software-forwarding.patch`
  — installé **verbatim** de l'amont, sha256
  `c1e9d13ef45331b84eea388da598e2c517e031c17d7b41550e28c663e4bbcd40` (reste comparable par hash).
- **Placement** : juste après `675-14` ⇒ il s'applique **avant** `699-*` et `708-*`, les seuls
  autres patchs touchant ces 3 fichiers (tri **lexical** : `675-15` < `699` < `708-*`) ⇒ aucun
  de ceux-ci ne peut décaler ses ancres. Les `675-01..14` avaient par ailleurs été vérifiés
  **byte-identiques à l'amont** au commit parent ⇒ le patch voit la base pour laquelle il a été écrit.
- **Ce qu'il change** : validation des adresses Ethernet (`h_source`/`h_dest`) **avant** de
  consommer un hit de flux logiciel sur un bridge (la même connexion peut traverser le bridge
  sur un autre segment L2) ; `memset` des clés d'encapsulation (le hash couvre **tout** le
  tableau) ; restauration du **seul tag 802.1Q** depuis le tuple inverse ; **saut des
  transformations routées** (TTL/hop-limit/NAT/DSCP) sur le trafic bridge, TTL/hop-limit **1
  désormais autorisé** sur bridge ; **rejet des flux NAT** (`-EOPNOTSUPP`) ; admission bridge
  limitée au **non-encapsulé + 802.1Q simple** (suppression du `switch` 802.1Q/PPPoE) ;
  **refus de la flowtable bridge en HFO** — `nf_flow_bridge_offload_setup()` renvoie
  `-EOPNOTSUPP` quand `nf_flowtable_hw_offload()`.
- 🔴 **Conséquence datapath** — ⚠️ **prédiction fausse, puis rétablie** : l'effet du patch est
  aujourd'hui **observable** (voir « état live 24/09 au soir »).
  ⚠️ **Prédit (24/09, avant flash)** : `fb` **perd `flags offload`** ; fw4 (avec notre patch
  compagnon `003-harden-bridge-offload-lifecycle`) **réessaie sans** flags offload ; `ft`
  inchangé.
  🔄 **Post-flash (uptime 7 min)** : **`table bridge fw4 { }` totalement VIDE — `fb` avait
  disparu**, mais **pour une autre cause** : `bridge_flow_offloading='0'` faisait que
  `resolve_bridge_devices()` (patch `003`) **retournait une liste vide d'emblée** ⇒ le
  template n'émettait **aucune** flowtable bridge. **Indépendant de `675-15`.**
  ✅ **État live 24/09 au soir (uptime ≈ 2 h, après son `fw4 reload`)** : `bridge_flow_offloading='1'`
  + `_hw='0'` ⇒ **`fb` = les 7 ports membres, en SFO, sans `flags offload`** ; `ft` (`br-lan`,
  `eth1`) en SFO. ⇒ **`675-15` gouverne de nouveau réellement le fastpath bridge** (son objet
  existe, en logiciel) — c'est **le seul état où il est vérifiable**.
  ⛔ **Aucun de ces états n'est une régression ni un écart** : `bridge_flow_offloading='0'`
  était **son choix** du 24/09 (§`systeme-routeur.md`), l'état du soir est un **retour** aux
  valeurs du 22/09 (cf. `feedback_choix_delibere_pas_anomalie`).
  🔴 **État live 27/09 (`r41038-7ac2105d61`) — LA PRÉDICTION DU 24/09 EST DÉMENTIE** : avec
  `bridge_flow_offloading='1'` + **`_hw='1'`** (choix de Christophe, « c'est moi »), `fb`
  = les 7 ports **AVEC `flags offload`** — elle ne « perd » donc **pas** le flag.
  🔴 **MÉCANISME TRANCHÉ le 27/09 (mesure) — c'est `701` qui l'explique** : le `-EOPNOTSUPP`
  du `675-15` est **AVALÉ** par **`pending-6.18/701`** (`nft_register_flowtable_ops()`,
  `nf_tables_api.c:8894` : `if (err < 0 && err != -EOPNOTSUPP)`) ⇒ `nft add flowtable bridge …
  flags offload` rend **exit 0** (**testé le 27/09**, `lan1`) ⇒ **le flag est COSMÉTIQUE, sans
  liaison HW**, et la sonde `nft_try_hw_offload` du `003` **réussit toujours** ⇒ son repli ne
  se déclenche **jamais**. ⛔ **« le kernel rejette proprement (`EOPNOTSUPP`) » est FAUX *sur
  ce fork*** — `701` neutralise le rejet côté nf_tables.
  ⛔ **Et `fb` n'est PAS non plus sollicité en logiciel** : mesure 27/09 (Chromebook `lan5`
  → Pixel `phy1-ap0`) ⇒ `fb` a porté **0 octet** (conntrack **sans** `[OFFLOAD]` ni
  `[HW_OFFLOAD]` ; 58 Mo vus sur 1,22 Go) — le trafic a été pris par le **PPE**
  (`ppe0/bind` : 2 entrées **BND IPv4 5T**, 805 848 pkt / 1,22 Go, **CPU 97 % idle**) programmé
  **hors flowtable** (programmeur **NON identifié**). ⇒ **`675-15` n'est PAS sollicité** dans
  cet état. ⚠️ Discriminant restant : `bridger stop` + transfert (cf. `systeme-routeur.md`).
- **DRY-RUN (règle 1)** — refait **le 24/09** : base = **vanilla v6.18.52** (fichiers
  individuels depuis git.kernel.org stable ; ⚠️ l'arbre local `/var/tmp/p1check` est en
  **6.18.44** et **2 des 3 fichiers** diffèrent entre `.44` et `.52` ⇒ la base se recalcule,
  on n'utilise pas « l'arbre qui traîne ») **+ nos `675-03/04/08/11/13`**, les seuls patchs
  d'index inférieur touchant ces 3 fichiers (`ip.c` ressort **identique au vanilla** : aucun
  prédécesseur ne le touche). Les 5 prédécesseurs : **rc=0, 0 fuzz** chacun. Puis
  `patch -p1 -F0 --dry-run` sur `675-15` → **rc=0, offset 0, 0 fuzz, aucun `.rej`/`.orig`**
  (le hunk de `path.c` tombe exactement sur sa ligne annoncée **339**, ancre
  `if (!info.indev || info.indev != dst_dev)`) ; **2ᵉ mesure indépendante**,
  `git apply --check -p1` → **rc=0**.
  **Témoins de contenu** post-application : `nf_flow_bridge_offload_setup` (2),
  `nf_flow_bridge_encap_push` (3), `ctx->bridge` (6), `clear_tstamp:` (2),
  `ether_addr_equal` (4 = v4 + v6), `memset(…encap)` (1), ancien `switch (eth_hdr…)` = **0**.
  Le seul `ETH_P_PPP_SES` subsistant est une occurrence **légitime d'une autre fonction**,
  pas un retrait raté.
- **Commit `bf7960b197`** — remplace `50e2766281`, **réécrit le 24/09** à la demande de
  Christophe (son message affirmait à tort « *no local dry-run was possible* ») ; tree
  **inchangé** (`27e4accf…`, seul le message diffère), 1 fichier, **+262**. Poussé en
  `--force-with-lease` sur `origin/openwrt-6.18` ; la CI `35942540016` (sur l'ancien sha) a
  été **annulée**. **Non bâti, non flashé** au 24/09.

---

## 🆕 29/09/2026 — série `cake_mq` partagé : `999-712` → `999-715` (⛔ **aucun flashé**)

Quatre patchs `hack-6.18/`, tous sur `net/sched/sch_cake.c`, qui touchent le **diviseur
partagé** de `cake_mq` : une instance cake par file TX, une seule `struct cake_sched_config`
partagée (`cfg->is_shared`), et un cap agrégé qui repose entièrement sur
`new_rate = cfg->rate_bps / num_active_qs`. `999-711` (pesa1234) a réécrit le bloc de
synchro ; **c'est lui qui a supprimé l'écrivain de `q->last_checked_active`** ⇒ ce champ
vaut **toujours 0** et ne doit **jamais** servir d'ancre (ni de `dt`, ni de fenêtre).

| patch | commit | nature | hunks |
|---|---|---|---|
| `999-712` fix the shared-shaper divisor | `dde7003c04` | fenêtre d'activité **découplée du tick** : `g_active_window_ns` = **1 ms** (debugfs), `WRITE_ONCE(q->last_active, now)` **à l'enqueue**, critère `other_last_active > active_since` (au lieu de `> last_checked`) | 3 |
| `999-713` hysteresis | `296f707623` | `g_active_release` = **1** (debugfs) : le compte **monte immédiatement** (jamais de sous-estimation de la concurrence) et **ne redescend que de `g_active_release` par tick** ⇒ ne recopie plus le bruit d'échantillonnage du backlog | 3 |
| `999-714` sync stats | `01389db9d1` | compteurs **lecture seule** `/sys/kernel/debug/cake_mq/stats` : `syncs`, `nact[8]`, `nact_changes`, `saturated`, `rate_kbs_sum`, indexés par direction (0 = egress, 1 = ingress/IFB) | 8 (+130/−1) |
| `999-715` per-tin share | `38b9449a90` | `g_mq_tin_share` (**défaut 0** = comportement inchangé) + `g_mq_tin_hold` (défaut 8), debugfs ; `shared_tin_active[8]` publié par le gagnant du tick ; `tin_nact_sum[8]` ajouté à `stats` | 11 (+107/−1) |

**Ce que `999-714` (reduced port du 713 de Segalmen) porte réellement.** Le 713 de Segalmen est
un *addendum au 712* : ses compteurs dépendent du **corps de mesure** du 712 (champs `rb_bytes`,
`rb_rate`, `rb_cap`, `rb_overlimits`, `rb_saturated`, `cake_mq_light_cap()`). Notre arbre
**n'ayant ni le 712 de Segalmen ni le rebalance à la demande**, le port réduit **embarque la
moitié mesure** (l'échantillonnage servi : `q->rb_bytes += len` aux **deux** sites
`cake_advance_shaper` de `cake_dequeue`) et **jette** la moitié split. Trois écarts assumés :
`rb_cap` gardé comme **5ᵉ champ** (le 713 définit `saturated` comme « ≥ 7/8 de **son propre**
débit local ») ; `#include <linux/atomic.h>` **ajouté** (le fichier n'utilise aucun atomic64,
Segalmen s'appuyait sur un include transitif) ; `dt` ancré sur `last_checked` **relu sous le
verrou**. Deux limites : la mesure est prise **une fois par tick par le seul gagnant** ⇒ sur les
**16** files du WAN, `saturated` ne voit qu'**une** instance sur 16 ; `nact` enregistre le compte
**publié après hystérésis**, pas le bruit brut. `CAKE_MQ_NACT_BINS` = **8** ⇒ un compte > 8
s'écrase dans la dernière case.

**`999-715` — pourquoi l'option A.** Le problème : en diffserv8 chaque instance dérive ses huit
seuils de tin de `new_rate` (**sa part**) et non de l'agrégat ⇒ un tin servi par N instances est
shappé contre **N fois** sa juste part. Règle : quand `tin_share = 1`, le gagnant du tick compte
les instances ayant déqueué de chaque tin dans `tin_hold × g_sync_time_ns`, publie le vecteur,
et chaque instance configure ses tins sur l'agrégat **divisé par ce multiplicité**, puis
**restaure son shaper dur à sa part locale** via `cake_mq_set_shaper_rate()` ⇒ **le cap agrégé
est inchangé**, seuls les seuils de tin bougent.
- **Option A retenue** : le gagnant scanne **une fois** et publie `cfg->shared_tin_active[8]` ;
  chaque instance relit et applique **une fois par tick** — la **génération** est le compteur
  `shared_last_checked` lui-même (gratuit), comparée à `q->last_synced_tick`.
  **Option B rejetée** : chaque instance lisant les `tin_last_active` de **toutes** les autres
  ⇒ 2048 `READ_ONCE` par tick sur les cachelines d'autres cœurs (rebond de cacheline).
- **Coût avec le knout à 0** : **une seule** branche par dequeue ; l'estampille
  `WRITE_ONCE(q->tin_last_active[q->cur_tin], now)` est **conditionnée à `g_mq_tin_share`**
  (sinon coût par paquet avec la fonctionnalité éteinte). Avec le knout à 1 : ≈ 17 `div64_u64`
  par instance et par tick (≈ 272/tick sur 16 files ≈ 1,4 M/s à 200 µs) ⇒ **~2-3 % d'un cœur A53**.
- **Bornes vérifiées** : `tin_cnt ≤ CAKE_MAX_TINS (8)` = largeur du vecteur (`tin_cnt ∈ {1,3,4,8}`)
  ⇒ pas de débordement ; `cake_set_rate(b, rate, mtu = 0, …)` **retourne tôt** après avoir écrit
  `flow_quantum`/`tin_rate_bps`/`tin_rate_ns`/`tin_rate_shft` — exactement la partie utile ici ;
  la division par tin **saute un débit nul** (= « unlimited », délai zéro, l'ancien piège du
  `rate == 0`) ⇒ aucun tin ne peut être silencieusement dé-shappé.
- **Conflits résolus vs le 720 de Segalmen** : dossier debugfs `cake_mq` du **710** conservé (pas
  de `cake_mq_dbg` ni de restructuration `cake_module_init/exit`) ; **aucun** nouvel include ;
  `cfg->sync_time` → `g_sync_time_ns` ; `active_hold` **abandonné** (subsumé par notre
  `active_since`/`g_active_window_ns`) ; `cfg->rate_flags` ; `stats` reste **0444 lecture seule**
  (la variante writable/remise à zéro du 720 est abandonnée).
- **DRY-RUN** : `patch -p1 --fuzz=0 --batch` sur base reconstituée (vanilla 6.18.52 + notre pile
  + `999-714`) ⇒ **rc=0, aucun offset** ; application réelle **byte-identique** à la copie
  attendue (`cmp` + sha256). **Ni bâti, ni flashé.**

---

## Patches custom appliqués (ordre chronologique)
- 999-9927 net: ethernet: mtk_wed: reserve CDM TX FIFO entries for WDMA on WED v2
  (09/09, commit 3a19c555ea, push 09/09, flashés r40987/r40988, CONFIRMÉ — voir
  §Patchs fork 999-9926/999-9927 ci-dessous)
- 999-9926 net: ethernet: mtk_eth_soc: add QDMA TX queue rate limit control
  (09/09, commit 97a90f6010 + fix robustesse 5a67f8f871, push 09/09, flashés
  r40987/r40988, CONFIRMÉ — voir §Patchs fork 999-9926/999-9927 ci-dessous)
- 999-9925 net: ethernet: mtk_eth_soc: ethtool get/set_channels (08/09, commits
  a755cb406f + fix 80a382e273, flashés r40982/r40983 — voir §Chantier ethtool
  channels en tête de liste)
- 999-9920/9921/9922 (anciens) : RX performance
- 6 patches mt76 pesa1234 (lot initial) : DFS, tokens TX DMA, RSSI
  DBDC, ADIE XO_08, fix UAF clé BIP, txq 32MiB
- RSS actif (patch 999-2711)
- 4 patches pesa1234 (22-23/08) : 9999-17 (stranded frames), 999-9923
  (MDIO timeout), 999-9924 (SGMII syscfg0), 9999-18 (kernel panic
  dual-band, patch orphelin porté après protocole de vigilance V1-V4)
- Backport 701-03 sch_cake (27/08, commit 4acb66f359, poussé + CI
  #33082114238 SUCCÈS, flashé r40959 27/08 soir) :
  skip clearing unused tins during rate adjustment (upstream
  a3729e0df, Fixes 15c2715a5264 = notre 701-02). Bug : la boucle de
  nettoyage des tins inutilisés corrompt q->cur_tin/q->cur_flow dans
  cake_configure_rates() en rate_adjust=true. Notre mode diffserv8
  (tin_cnt=8=MAX_TINS) bypass le bug, mais patch requis pour les
  autres modes. Backport-6.12 NON touché. VALIDÉ FONCTIONNELLEMENT
  27/08 : test diffserv4 veth 8q (netns), caps 10→20→5→10 Mbit, débit
  reçu 9,71/19,4/4,86/9,72 Mbit (97% du cap, constant sur 4 runs),
  tc qdisc change ré-applique diffserv4, 0 warning sch_cake,
  production intacte (détail : resume_session).
  + PREUVE KPROBE (Phase E, 27/08) : 2 seuls sites d'appel de
  cake_configure_rates() dans tout le module — cake_dequeue+0x668
  (rate_adjust=TRUE) et cake_walk+0x924 (FALSE). Le binaire a un
  garde (0x3704-3708) absent de nos sources : rate_adjust=true ne
  tire QUE sur transition num_active_qs. Mesuré : 0 appel en
  mono-queue, 11/12 en 4 queues réelles. eth1 = 16 TX queues →
  rate_adjust=true TIRE en production multi-connexions → le chemin
  protégé par 701-03 est réellement exécuté.
- 9010-wifi-mt76-mt7915-reduce-dma-ring-size (29/08, commit
  f1bcad3907, flashé r40962) : TX 2048→512 / RX 1536→256 (choix
  option 3, marge vs 256/128 romanovj). SURVEILLANCE CLÔTURÉE 29/08
  soir — VERDICT : patch INNOCENTÉ (voir §Test de débit).
- Patch wifi-scripts interworking UCI (29/08, commit 714f916fd9,
  flashé r40962) : voir section dédiée ci-dessous.
- 197-arm64-dts-mediatek-mt7986-correct-timer-frequency.patch (30/08,
  commit 444d67c0a8, flashé r40964) : timer architecturé MT7986
  cadencé à 12 986 200 Hz et non 13 MHz — CNTFRQ_EL0 fourni par
  u-boot est faux, drift ~1062 ppm > limite de correction NTP 500 ppm.
  DTS `clock-frequency = <12986200>` dans mt7986a.dtsi override
  CNTFRQ_EL0 ; couvre mt7986b (dtsi inclus). openwrt#24789.
  PREUVE D'ACTIVATION POST-FLASH : dmesg = "arch_timer: cp15 timer
  running at 12.98MHz" (avant : 13.00MHz).
- 0028-wifi-mt76-mt7915-send-sta-rec-before-vow-group-setup.patch
  (30/08, commit e92d358ca5, flashé r40964) : upstream mt76
  7f4a3b710a98 (Felix Fietkau 29/07/2026) — __mt7915_mcu_add_sta()
  doit envoyer STA_REC_UPDATE AVANT add_group (SET_DRR_CTRL assigne le
  groupe VoW) ; return si ret ou CONN_STATE_DISCONNECT. Notre pin
  59676919ea a un double vow_band (add_interface + init_vif après
  mutex_unlock) → le fix amont le rend inoffensif. Le 9999-08 de pesa
  (main.c) ne s'applique PAS à notre arbre (vow_band déjà en init_vif).
  DRY-RUN -F0 OK, offset -8.
- 0029→0037 (9 backports mt76 post-pin 59676919ea, 30/08, commit
  f962474556, flashé r40965) : veille mt76 147 commits → 47 candidats
  → 44 revus → verdict 28 PORTER / 1 INVESTIGUER (43fa7d4a9e4a
  chanctx) / 15 IGNORER. Top 6 sélectionnés par Christophe = 9 commits
  (ordre amont) :
  - 0029 (142daad2c26b) set MT76_SCANNING sur hw scan (active checks
    DFS, Fixes 31083e38548f)
  - 0030 (498e5ee81537) serialize scan-link teardown dev->mutex (fix
    race omac/vif_mask)
  - 0031 (90f731f6c90d) clear offchannel si pas de canal à restaurer
    (fix stall TX silencieux phy sans canal opérant)
  - 0032 (2c84469c8fc8) non-AQL frames comptées par peer (inerte
    mt7915, MLO) — ajoute mt76_wcid_primary()/def_wcid
  - 0033 (af601a725f01) watchdog L1 SER sur PLE MDP RIOC hang (fix
    hang RX firmware WM, détection de transition une fois/occurrence)
  - 0034 (b1f962a838c7) config noise floor après reset dual-phy (DBDC)
  - 0035 (130273a947ce) fix TX queues bloquées après SER sans VAP up
    (wake_queues avant restart_hw)
  - 0036 (cdc6c0d07c10) fix masque RSSI 4e chaîne ACK (GENMASK(31,14)→
    (31,24)) dans sta_poll — pas de conflit avec 0020/9999-05 (zones
    disjointes vérifiées)
  - 0037 (f67ffb60cd4f) autorise agrégation TX sur file VO (lien VoW/
    DSCP — suppression skip TID 6-7)
  DRY-RUN : git apply --check strict 9/9 sur pin + simulation build
  complète 29/29 (patch -p1 fuzz défaut, ordre trié). Les 9 s'appliquent
  SANS fuzz (plus propres que 0007 fuzz1 + 9999-05 fuzz2, pré-existants
  prouvés en isolation sur pin pur). PREUVE POST-FLASH : chaine "PLE
  error" (0033) trouvée dans mt7915e.ko. Détail complet : resume_session
  §SESSION 30/08.
- fbe151a69a + 4d948973db (04/09 soir, POUSSÉS, CI #33919273155 SUCCÈS,
  **FLASHÉS r40977-4d948973db 05/09 ~04:05**). Veille RESUME_PESA « 5
  patches à trancher » → verdicts : 9999-19 PORTÉ + 4 ÉCARTÉS. **fbe151a69a** (3 fixes wcid lifecycle, +109) : 9999-23
  (Ryan Leung, sérialise wcid->pktid idr_destroy() sous status_lock dans
  mt76_wcid_cleanup — aligné mt76_tx_status_skb_add, openwrt#24594) +
  0005 (MediaTek 05/21, garde msta->vif dans mt7915_sta_rc_update — vif
  non initialisé quand un STA en auth envoie une notif bandwidth) +
  9999-24 (Ryan Leung, publie dev->mt76.wcid[idx] AVANT add_bss_info/
  add_sta dans mt7915_add_interface — event TX status/free trouvent
  toujours un WCID publié ; adapté d'init_vif, notre arbre n'a PAS le
  refactor testmode, openwrt#24594/PR#24810). **4d948973db** = 9999-19
  (Joshua Klinesmith, lore 20260407, move sta_poll hors TX-free NAPI →
  mac_work 5e tick sous dev->mt76.mutex — élimine les lectures MMIO WTBL
  haute-fréquence en race avec les ops WTBL firmware = classe 9999-05/
  SER ; NB : 5e tick = 0,5 s chez nous, MT7915_WATCHDOG_TIME=HZ/10, PAS
  « ~5 s » du message amont ; hunk 2 re-basé, DRY-RUN -F0/-F2 OK).
  ÉCARTÉS (preuves code) : 0018 (cmd FW SET_QOS_MAP 0xb4 absente du
  master + connac upstream, jamais validée mt7986, wait_resp timeout),
  9603 (garde PPDU DÉJÀ en pin mt76_connac_mac.c:755, enum MPDU/PPDU
  seulement), 0012 (fenêtre théorique — ne couvre ni NULL mt76_tx:380 ni
  UAF post-lib), 0014 (base divergée — wfsys2conn bus-sleep-protect,
  power-cycle wmac jamais exercé chez nous). Détail : resume_session
  §SESSION 04/09 (5e partie).
- WED : l'OVERLAY non-mainline (patches mt76 2000/2011 + 9999-08 + 736-06,
  revert ac1b2692de 17/08) est ABANDONNÉ DÉFINITIVEMENT — ne plus retenter,
  ne plus proposer. NUANCE ÉTABLIE 04/09 (veille + preuve runtime) : le WED
  MAINLINE de base (CONFIG_NET_MEDIATEK_SOC_WED=y, mtk_eth_soc → mtk_wed_add_hw)
  est ACTIF en production depuis le revert — 3 semaines sans incident, coexiste
  stablement avec flow_offloading_hw=1 + PPE. Preuve code : mt7915_tx (CPU) ne
  passe JAMAIS par les rings WED (aucun mtk_wed_device_tx_ring_setup/callback
  .tx dans le pin) ; le WED TX ring n'est alimenté que par la PPE via
  mt7915_net_fill_forward_path (DEV_PATH_MTK_WDMA, ndo_fill_forward_path) →
  flux offloadés downlink vers clients WiFi. Preuve runtime 04/09 : wed0 TX+RX
  rings vivants, WED_TX_MIB(1) cumul ~3,2 M, avance corrélée aux flux PPE vers
  clients WiFi (.218/.228). Debugfs WED = /sys/kernel/debug/wed0|wed1/
  (nom "wed%d", PAS mtk_wed). Détail : resume_session §SESSION 04/09.
- DSA flowtable roaming — `708-01`/`708-02` en `pending-6.18`, `650` en `hack-6.18`
  (**remplacent 290/291**). **v4** porté du PR openwrt#23123 → 13-14/09, commit
  `2cb9b122f9`, poussé, CI run 34787505601 vert, **flashé r41003, CONFIRMÉ LIVE**.
  Puis **`708-02` repris en v5** (PR openwrt#25174) → 14/09, commit `45fedb9c1b`,
  poussé, **CI 34877116896 lancée, NON flashé** — voir §DSA flowtable roaming et
  §708-02 v5 en fin de fichier.

---

## Chantier ethtool channels 999-9925 — get/set_channels mtk_eth_soc (08/09, CLÔTURÉ)
Objectif : `ethtool -l/-L eth1` (voir/tester les files TX) sur MT7986A.
Patch 999-9925 (`net: ethernet: mtk_eth_soc: implement ethtool get/set_channels`)
= kernel mtk_ethtool_ops + `.get_channels/.set_channels` (2 fonctions avant
`mtk_ethtool_ops` + 2 membres entre `.set_rxnfc` et `.get_eee` — ancrage sans
contexte aval, les membres RSS 999-2711 sont APRÈS `.set_rxnfc`). get_channels
rapporte max/current depuis alloc_etherdev_mqs (num_tx 16 / rss_num RX 4) ;
set_channels délègue netif_set_real_num_tx_queues (réduction effective : mq_attach,
change_real_num_tx 700-03, cake_mq_queue_count 999-711 suivent real_num).
- **Commit INITIAL a755cb406f (r40982)** : `set_channels` testait
  `if (rx_count || combined_count) return -EOPNOTSUPP`. `ethtool -l` OK mais
  **E2 LIVE = `ethtool -L eth1 tx 4` → « Not supported »**.
- **CAUSE RACINE (preuves code, v6.18.44)** : les DEUX setters transmettent le
  rx_count COURANT pour une requête TX-only — netlink
  (net/ethtool/channels.c ethnl_set_channels l.120-131/181) pré-remplit depuis
  get_channels ; ioctl (net/ethtool/ioctl.c ethtool_set_channels l.2277) exige
  un rx_count non nul → `rx_count || combined` = VRAI à chaque appel. Le seul
  test correct = `rx_count != dev->real_num_rx_queues` (un rx_count=0
  n'atteint jamais le driver par l'ioctl).
- **FIX commit 80a382e273 (r40983, CI #34237924842 SUCCÈS ~3h27)** :
  discriminateur `combined_count || rx_count != real_num_rx_queues` +
  garde no-op `tx_count == real_num_tx_queues → return 0` (`-L tx 16` ne
  resette pas les files pour rien). VALIDÉ : application pristine v6.18.44
  byte-identique à la cible + placement correct sur sim_real (membres RSS
  présents) ; fuzz 2 hunk2 = artefact GNU patch identique à l'ancien patch
  (prouvé CI). **POST-FLASH r40983 CONFIRMÉ** : `-L eth1 tx 4` rc=0 → TX 4
  → `-L tx 16` rc=0 → TX 16, cake_mq root intact (cf. en-tête).
- DRAFT non commité : DRAFT_999-9925-ethtool-channels.md (règle 16).
- Méthode (mémorisée) : LIRE LE CONTRAT DE L'APPELANT (net/ethtool/) avant de
  finaliser la logique d'un patch d'interface — l'ancien set_channels bugué
  a été committé+CI+flashé (r40982) et attrapé au test live (feedback_patch_review_method).

## Patchs fork 999-9926 + 999-9927 (09/09, commits 97a90f6010/3a19c555ea + fix robustesse 5a67f8f871 — FLASHÉS r40987 puis r40988-5a67f8f871, CONFIRMÉS)
Deux patchs kernel portés le 09/09 (méthode : raw des 2 fichiers master/notre-base →
delta fonctionnel → DRY-RUN 2 moteurs offset 0 contre flash-state reconstitué → diff montré →
GO → écriture repo → commit → GO → push). Flashés en 2 temps le 09/09 : **r40987-3a19c555ea**
(~14:16, CI #34320685882, SANS fix robustesse) puis **r40988-5a67f8f871** (~18:47, CI
#34369380881, + fix robustesse). ⚠️ INCIDENT 09/09 sur r40987 : le test d'acceptation de
999-9926 a laissé un cap MAX_RATE résiduel file TX 1 → débit LAN effondré (détail :
resume_session §SESSION 09/09 + feedback_qdma_tx_rate_cleanup). **CONFIRMÉS post-flash
r40988** : 999-9927 = wed0 GLO_CFG 0x2ec0000f champ 23:16=0xc0 (0x80 = notre fix) vs wed1=0 ;
999-9926 = node actif + 16/16 `echo` lift rc=0 (fix robustesse). Détail complet :
resume_session §SESSION 09/09.
- **999-9926 (97a90f6010) `mediatek: mtk_eth_soc: add QDMA TX queue rate limit control`** :
  expose au runtime le cap MAX_RATE du scheduler QDMA TX via debugfs `ppe0/qdma_tx_rate`
  (write `<queue> <rate_mbps>`, 0 = lift cap). Registres non-NETSYSv3
  (`MTK_QTX_SCH_MAX_RATE_EN` BIT(11), MAN GENMASK(10,4), EXP GENMASK(3,0), encodage
  MAN×10^EXP kbps), paging `idx/MTK_QTX_PER_PAGE` → `qdma.page`, ofs
  `MTK_QTX_OFFSET×(idx%16)` ; RMW ne touchant que les bits MAX_RATE (MIN_RATE/LEAKY_BUCKET
  posés au TX ring setup préservés). NETSYSv3 (MT7988) rejeté. **Ne gouverne QUE le chemin
  logiciel CPU** (les flux offloadés PPE ne traversent jamais les files QDMA sur
  NETSYSv1/v2) = exactement le périmètre de mtk_set_queue_speed(). Placement :
  `mtk_qdma_rate_encode` + `mtk_qdma_set_queue_max_rate` après `mtk_set_queue_speed`
  (mtk_eth_soc.c), prototype après `mtk_m32` (mtk_eth_soc.h), include uaccess + handlers
  `.open`/`.write` + fops + `debugfs_create_file("qdma_tx_rate", S_IWUSR)` (mtk_ppe_debugfs.c).
  GOTCHA debugfs : `debugfs_create_file` stocke data dans `inode->i_private` → handler
  `.open` OBLIGATOIRE pour faire passer i_private→file->private_data. **⚠️ Fix robustesse
  5a67f8f871 (09/09, flashé r40988)** : le write-handler tolère les writes whitespace-only
  (= no-op success au lieu de -EINVAL) — certains shells (bash builtin) émettent le `\n`
  final d'un echo en write séparé → sur r40987 un `echo "$i 0" > node` échouait
  cosmétiquement (1er write OK, rc non fiable) ; depuis r40988, `echo` = fiable rc=0
  (16/16 vérifié post-flash). ⚠️ Le node reste **write-only + persistant** : un cap posé
  survit jusqu'au reboot ou à un write `<idx> 0` → TOUJOURS lever les 16 caps après usage
  (feedback_qdma_tx_rate_cleanup — incident 09/09).
- **999-9927 (3a19c555ea) `mediatek: mtk_wed: reserve CDM TX FIFO entries for WDMA on WED
  v2`** : portage du fix upstream **c0ef04232f9f** (2026-08-19, tiré de mtk-openwrt-feeds
  07c87502e8) = SEUL delta fonctionnel master-torvalds-vs-6.18.44 dans mtk_wed.c (le reste =
  refactor mémoire kzalloc). Le WDMA TX (WED v2 = MT7986/MT7988) peut HANG quand le CDM TX
  FIFO est plein → programmer `RESV_BUFF` (GENMASK(23,16)) de `MTK_WDMA_GLO_CFG` = 0x80
  dans `mtk_wed_dma_enable()` quand `mtk_wed_is_v2(dev->hw)` (= valeur firmware vendor).
  2 hunks : mtk_wed.c (bloc après le `}` du else wdma_set TX_DMA_EN, avant
  `wed_set(MTK_WED_GLO_CFG, TX/RX_DMA_EN)`) + mtk_wed_regs.h (macro après `RX_DMA_BUSY
  BIT(3)`). **CONFIRMÉ LIVE post-flash r40988** : `echo 0x204 > /sys/kernel/debug/wed0/regidx`
  + `cat regval` = wed0 GLO_CFG **0x2ec0000f** (champ 23:16 = **0xc0** = 0x40 baseline
  firmware vendor | 0x80 notre fix) vs wed1 = 0x00000000 (jamais DMA-enabled = le contraste
  prouve que la valeur vient du driver, pas d'un pré-programme u-boot). Confirmé ABSENT du fork (grep RESV_BUFF vide sur tous les patches). Flash-state
  reconstitué (vanilla 6.18.44 + patches 944 + 999-9911/12/13/14/16/18 = les seuls qui
  touchent mtk_wed.c) : DRY-RUN VERT 2 moteurs offset 0. Contexte vérifié :
  mtk_wed_is_v2(dev->hw) déjà utilisé à 4 sites, FIELD_PREP via linux/bitfield.h (mtk_wed.c:8).

## Checklist post-flash r40988-5a67f8f871 (09/09) — TOUTE VERTE
(Déplacée depuis CLAUDE.md le 10/09 pour alléger le cadrage ; chronologie complète :
resume_session §SESSION 09/09.)
- **999-9927 CONFIRMÉ** : wed0 GLO_CFG `0x2ec0000f`, champ 23:16 = `0xc0`
  (0x40 firmware vendor | 0x80 notre fix) ; wed1 = 0 (jamais DMA-enabled).
- **999-9926 CONFIRMÉ** : node `ppe0/qdma_tx_rate` présent, 16/16 `echo "$i 0"`
  de lift en rc=0 (le fix robustesse 5a67f8f871 fonctionne).
- `ethtool -l eth1` → RX4/TX16 et `-L eth1 tx 4` rc=0 (fix set_channels conservé).
- SCTP : module + outils (`checksctp`/`sctp_darn`/`sctp_status`/`sctp_test`).
- QoS/DSCP verrouillé intact, instruments auto-repartis, 0 watchdog TX.

## DSA flowtable roaming — portage du PR openwrt/openwrt#23123 (13-14/09, commit `2cb9b122f9` — FLASHÉ r41003, CONFIRMÉ LIVE)
> ⚠️ **Section datée (13-14/09) : elle décrit le `708-02` en version v4**, qui est bien ce
> que porte le firmware **r41003**. Le 14/09 ce patch a été remplacé par le **v5** →
> voir §« 708-02 v5 » en fin de fichier. Le reste de cette section (le `650`, le DRY-RUN,
> la CI, les preuves post-flash, le piège kallsyms) **reste valable tel quel**.

Provenance : **PR openwrt/openwrt#23123** (commit de référence `771c5db97d`, auteurs Eric
Woudstra / Qingfang Deng). Objet : corriger le **roaming L2** (ex. 802.11r) en
forward-fastpath / bridge-fastpath — la fdb change de destination mais les flux à
transmission directe gardent l'ancien `h_dest` et continuent d'être émis vers le mauvais
port ; l'offload matériel reste en outre actif sur un tuple devenu invalide.

**3 fichiers** :
- `target/linux/generic/pending-6.18/708-01-netfilter-flow-Add-bridge_vid-member.patch`
  (2471 o, 73 l., 3 hunks) : ajoute `u16 bridge_vid` à `flow_offload_tuple->out`
  (`include/net/netfilter/nf_flow_table.h`), à `nf_flow_route->tuple[dir].out`, et à
  `nft_forward_info` (`nf_flow_table_path.c`) ; le remplit depuis
  `path->bridge.vlan_id` (cas `DEV_PATH_BRIDGE`) et le recopie dans
  `route->tuple[dir].out.bridge_vid` (`nft_dev_forward_path`) ; consommé par
  `flow_offload_fill_route` (`nf_flow_table_core.c`).
- `target/linux/generic/pending-6.18/708-02-netfilter-nf_flow_table_core-teardown-direct-xmit-when.patch`
  (5564 o, 171 l., 3 hunks) : sur `SWITCHDEV_FDB_DEL_TO_DEVICE`, marque pour teardown
  (`flow_offload_teardown`) les flux **directs** dont `iifidx` + `out.bridge_vid` +
  `out.h_dest` correspondent à l'entrée fdb supprimée (test symétrique sur les 2
  directions du tuple). Mécanique : `struct flow_cleanup_data`, workqueue **dédiée**
  `alloc_workqueue("nf_flow_fdb_cleanup", WQ_UNBOUND, 0)` (l'ancien 291 utilisait
  `system_long_wq`), notifier switchdev `register_switchdev_notifier`
  (`IS_ENABLED(CONFIG_NET_SWITCHDEV)`), filtre netns
  `net_eq(read_pnet(&flowtable->net), dev_net(cud->dev))`, `dev_hold()`/`dev_put()`,
  délai 0 (`mod_delayed_work(..., &flowtable->gc_work, 0)`) car le fastpath HW est encore
  en effet. Labels de sortie `out_wq`/`out_sw_noti` correctement enchaînés.
- `target/linux/generic/hack-6.18/650-netfilter-add-xt_FLOWOFFLOAD-target.patch` :
  de-static et **EXPORTE** `nf_flow_table_iterate` (`EXPORT_SYMBOL_GPL`) + son prototype
  dans `include/net/netfilter/nf_flow_table.h` (retire aussi l'include
  `net/netfilter/nf_tables.h`) ; déclare `config NETFILTER_XT_TARGET_FLOWOFFLOAD` dans
  `net/netfilter/Kconfig` + la ligne `Makefile` correspondante.
- `hack-6.18/290-…` et `291-…` **SUPPRIMÉS** (`git rm`) — repris/remplacés par
  708-01/708-02 (renames R083/R074 dans le commit).

**DRY-RUN (règle 1)** : 12 patchs, **rc=0 partout, 0 `.rej`**, base = vanilla 6.18.44.
Ordre conforme à `include/quilt.mk:102-105` (`GENERIC_BACKPORT_DIR` → `GENERIC_PATCH_DIR`
→ `GENERIC_HACK_DIR` → `PATCH_DIR` mediatek) ; **aucun fichier `series`** dans les 3
répertoires génériques ⇒ ordre **lexical** via `scripts/patch-kernel.sh`
(`${patchdir}/${patchpattern}` puis `patch -f -p1`). Aucun `files/` n'écrase les 3
sources. Fidélité établie par **grep exhaustif** : exactement **10 patchs génériques**
touchent ces 3 fichiers, tous présents dans le bon ordre. État de sortie vérifié
(`bridge_vid` en `nf_flow_table.h:152/219`, `nf_flow_table_path.c:85/174/239`,
`nf_flow_table_core.c:131` ; machinerie switchdev avec `iifidx` ; `xt_flowoffload_net`,
`table->hooks_lock`, `register_pernet_subsys` pour le 650).
⚠️ **Seul fuzz du run = notre propre `999-dscp-01`** : en-tête de hunk périmé (annonce 6/7,
corps à 7/8). Aucun `.rej`, le `dscp` est inséré au bon endroit. **Mécanisme du fuzz NON
ÉTABLI** — l'hypothèse « en-tête périmé » a été testée (`patch -F0` sur un arbre
reconstitué) et **les deux variantes échouent aussi à fuzz=0** ⇒ aucune théorie avancée.
⚠️ Notre script maison `hunkchk.py` a rendu un **faux « OK »** sur les 4 patchs (contrôlé
par un décompte octet-à-octet) — **ne pas s'y fier**.

**CI** : run **34787505601** (`gh workflow run build.yml --ref openwrt-6.18`, head
`2cb9b122f9`, **UN SEUL run**), SUCCÈS en **3 h 19** (22:40:41Z → 01:59:56Z), job
10380555124, artifact `immortalwrt-mt6000` (177 Mo). **Flash r41003-2cb9b122f9** le
14/09 ~04:16 (keep-settings, jamais `-n`), kernel 6.18.44 bâti `Sun Sep 13 22:39:47` =
**timestamp exact du commit**.

**PREUVES POST-FLASH (lecture seule)** — les 3 patchs sont prouvés présents :
- **708-02** → `nf_flow_fdb_cleanup` (nom de la workqueue dédiée) présent dans
  `nf_flow_table.ko` (l'ancien 291 n'avait pas de WQ dédiée).
- **650** → `nf_flow_table_iterate` porte la **signature d'un symbole exporté**.
  Méthode **calibrée dans la même image** : dans un `.ko` strippé, un symbole *exporté*
  apparaît **4×**, un *statique* **1× ou 0×**. Calibrage : `nf_flow_table_cleanup` /
  `_init` / `_free` / `flow_offload_teardown` / `flow_offload_lookup` = 4 ;
  `flow_offload_fill_route` / `nf_flow_offload_gc_step` = 1 ;
  `nf_flow_table_do_cleanup_addr` = 0. Mesure : **`nf_flow_table_iterate` = 4**.
- **708-01** → transitif (708-02 lit `out.bridge_vid`).
- ⚠️ **PIÈGE DE VÉRIFICATION PAYÉ** : la **casse** kallsyms (`t` vs `T`) **ne discrimine
  rien** pour les symboles de module — les **54** symboles `[nf_flow_table]` sortent tous
  en minuscule. Le verdict inverse (« `t` ⇒ non exporté ⇒ 650 absent ») a été **rétracté
  en séance**. Retenu : calibrer le discriminant sur des symboles de statut connu **dans
  la même image** (cf. `feedback_verif_patch_dans_image`).
- ⚠️ **`xt_FLOWOFFLOAD` n'est PAS construit dans cette image** (`/sys/module/
  xt_FLOWOFFLOAD` absent, aucun `.ko`, `NETFILTER_XT_TARGET_FLOWOFFLOAD` activé nulle part
  dans la cible) ⇒ la refonte per-netns du 650 dans `xt_FLOWOFFLOAD.c` n'a **aucun pied au
  runtime**. **Pas une régression** : le datapath utilise les flowtables nft
  (`kmod-nft-offload`, `nf_flow_table` chargé avec 3 réfs).

Effet fonctionnel attendu : teardown des flux directs au changement de fdb en L2 (roaming
802.11r) — **non exercé en mesure à ce stade** (aucun test de roaming conduit).
Hors périmètre et non touché : la moitié 6.12 du PR (`hack-6.12/650`,
`pending-6.12/708-01/02`).

## 708-02 v5 — reprise du PR openwrt/openwrt#25174 (14/09, commit `45fedb9c1b` — poussé, CI lancée, NON flashé)
Provenance : **PR openwrt/openwrt#25174** (auteur Julius Bairaktaris, branche
`JuliusBairaktaris:flowtable-roam@e1dedd60`) — **ouvert, draft, non mergé** au 14/09.
Les 3 fichiers du PR ont été récupérés en raw (règle 7) et leur sha256 comparé à celui
du fichier PR : `/tmp/708-02.patch` == le `708-02` du PR **byte pour byte**.

**Périmètre retenu = 1 seul fichier** (décision explicite de Christophe) :
- `target/linux/generic/pending-6.18/708-02-netfilter-flowtable-teardown-direct-xmit-flows-when-.patch`
  — **NOUVEAU**, 237 l. / 8015 o, sha256
  `646330e8a9916f37d5649cab91e2a929b54343ef3aac034c4838dad95e42d4f7`. Remplace
  `708-02-netfilter-nf_flow_table_core-teardown-direct-xmit-when.patch` (v4, 171 l.),
  **supprimé** (`git rm`).
- `708-01-…` : **byte-identique** au nôtre ⇒ **non touché** (un « update » y serait un no-op).
- **notre `650` est gardé volontairement** — le `650` du PR ne fait que **rebaser la version
  amont** (+5/−5, simple rafraîchissement de lignes de contexte) et **reverterait notre
  refonte per-netns** (`xt_flowoffload_net_id`, `struct xt_flowoffload_net`,
  `table->hooks_lock`, `register_pernet_subsys` → retour au `DEFINE_SPINLOCK(hooks_lock)`
  global + `flowtable[2]` global). Sans effet fonctionnel ici puisque `xt_FLOWOFFLOAD`
  **n'est pas construit** — mais on ne défait pas notre travail pour un rebase.

**Delta v4 → v5** (le vrai, relevé au diff — la description du brief de mission était
fausse sur 4 points) :
- un flux à transmission directe **porte désormais le port bridge dans le tuple**
  (`bridge_ifidx` dans le tuple / route / forward-info, **nouveau**, à côté de
  `bridge_vid`) ⇒ le match ne repose plus sur `iifidx` ; il est extrait dans
  **`nf_flow_tuple_fdb_match()`**.
- workqueue renommée **`nf_flow_fdb_cleanup` → `nf_flow_fdb_del`** ;
  `nf_flow_table_do_cleanup_addr` → `nf_flow_table_do_fdb_del` ;
  `nf_flow_table_switchdev_event_work` → `nf_flow_table_fdb_del_work`.
- `dev_hold`/`dev_put` → **`netdev_hold`/`netdev_put`** avec `netdevice_tracker dev_tracker`.
- `kzalloc` → **`kzalloc_obj(*fw, GFP_ATOMIC)`**.
- nouveau filtre **`fdb_info->is_local`** (les entrées fdb locales sont sautées).
- **tous les gardes `IS_ENABLED(CONFIG_NET_SWITCHDEV)` sont retirés**.
- ⚠️ Le patch du PR porte un trailer `Assisted-by: LLM` : c'est celui de **l'auteur amont**,
  **délibérément absent de notre message de commit**.

**DRY-RUN (règle 1)** : chaîne complète `675-03 → 675-04 → 675-07 → 675-10 → 675-12 → 700
→ 708-01 → 708-02 v5 → 999-dscp-01 → notre 650` appliquée sur un **arbre vanilla 6.18.44
reconstitué** (fichiers individuels `gregkh/linux` v6.18.44, hors repo) → **rc=0 partout,
zéro `.rej`** (979 lignes en sortie). **Bras témoin = la même chaîne en v4** dans le même
arbre → également propre (981 l.) ⇒ le harnais reproduit le résultat CI connu-bon.
Contrôles sur l'arbre de sortie : `nf_flow_fdb_del`, `nf_flow_tuple_fdb_match`,
`bridge_ifidx`/`bridge_ifindex`, `netdev_hold` + `dev_tracker`, `is_local` **présents** ;
**aucun résidu v4** ; notre **650 per-netns préservé** (`xt_flowoffload_net_id`,
`register_pernet_subsys`). `kzalloc_obj()` existe bien en 6.18 — prouvé en arbre par
`target/linux/realtek/patches-6.18/816-01-…patch:741`.

**Commit `45fedb9c1b`** — « generic: update the DSA flowtable roaming teardown patch to the
v5 rework » — auteur/committer `khristophe972-glitch`, **2 fichiers, +237/−171**.
Poussé `2cb9b122f9..45fedb9c1b` sur `origin/openwrt-6.18` (ahead 0). **CI run 34877116896**
(`gh workflow run … --ref openwrt-6.18`, head `45fedb9c1b`, **UN SEUL run** — vérifié),
lancée le 14/09 17:50 UTC, durée attendue ~3 h 20 (le v4 avait pris 3 h 19).
**NON FLASHÉ** au 14/09 : le routeur porte toujours r41003, donc le **v4**.

⚠️ **Discriminant de vérification post-flash : `nf_flow_fdb_del`** — et **plus**
`nf_flow_fdb_cleanup`, qui n'existe plus dans le v5 (cf.
`feedback_verif_patch_dans_image`). Le reste de la méthode de preuve (calibrage
exporté = 4×, statique = 0/1×) est inchangé.

---

## 📇 Index des patches custom — état au 15/10/2026

> **Table déplacée depuis `CLAUDE.md`** (dégrossissage du 20/09/2026, règle 21) : ce fichier
> est désormais **la seule autorité** sur l'état patch par patch ; `CLAUDE.md` n'en garde
> qu'un résumé court. Les entrées marquées ➕ n'existaient **que** dans `CLAUDE.md`.
> ⚠️ **Flashé au 15/10 = `r41068-b640494e81`** (noyau `6.18.52`) ⇒ les mentions « flashé
> r409xx / r410xx » ci-dessous sont **historiques** (lignée, pas état courant).

| Patch | Commit(s) | État |
|---|---|---|
| 999-9926 QDMA TX queue rate limit (debugfs) | `97a90f6010` + `5a67f8f871` | flashé r40988, CONFIRMÉ |
| 999-9927 RESV_BUFF WDMA WED v2 (fix hang, upstream `c0ef04232f9f`) | `3a19c555ea` | flashé r40988, CONFIRMÉ |
| 999-9925 ethtool get/set_channels mtk_eth_soc | `a755cb406f` + `80a382e273` | CLOS, CONFIRMÉ LIVE |
| mqprio HW offload (999-9929) + `kmod-sched-mqprio` | `106f44a354` + `66253697dd` | code dans le repo et dans r40997 ; ⛔ **inutilisé** (mqprio retiré du routeur) |
| qosify egress `skb->priority = dscp >> 3` | `a896c2da07` | dans r40997 ; ⛔ **sans objet** (qosify désinstallé) |
| qosify `service_running()` — amont + borne `-t 2` | `68fd3bf426` + `4a98d13a20` | ⛔ **sans objet** ; reste **2 écarts délibérés à l'amont** dans `files/qosify.init` : `-t 2` et le hook `service_started()` |
| 999-9930 shaper mqprio par classe | `39f366c825` | ✅ **commité ET dans l'image** (`mtk_mqprio_shaper_*` dans `/proc/kallsyms`, relevé 08/12) ; `999-9926` aussi (module `qdma_rl` live). ⚠️ PÉRIME « non commité, non construit » → chantier `chantier-qos-hardware-wan.md` |
| 999-9920/9921/9922 RX performance ; 999-dscp-01 (inerte MT7986) | — | en place |
| 999-9923 MDIO timeout, 999-9924 SGMII syscfg0, 9999-17/18 pesa1234 | — | en place |
| fw4 `003-qosify-video-flow-exclusion` (Option B) | `6a8cf6a5ed` → **RETIRÉ par `062a660b66`** | **SUPPRIMÉ DU REPO le 12/09** ; **absent de r41003** — le flash du 14/09 l'a évacué (vérifié) |
| mt76 : **jeu 7.2 = 20 patches** (pin `be5ce791`, 2026-09-01) — ⛔ **PÉRIME** « backports `0028-0037` + 9 commits » (les 13 absorbés — `0020`, `0028-0037`, `6013`, `9999-17` — ont été **retirés** par `f0e5ac8809`) | `f0e5ac8809` (27/09) | ✅ **flashé `r41038-7ac2105d61`** ; 20/20 appliquent. `be5ce791` = revision validée en amont contre backports 7.2 / noyau 6.18. ⚠️ `0020` n'était **pas** « à re-baser » mais **absorbé sémantiquement** (amont `c0af238844`, + garde `dbdc_support`) |
| 197-arm64 timer MT7986 12.98 MHz (DTS override) | `444d67c0a8` | flashé r40964, PROUVÉ dmesg |
| ➕ MTK `9901` airtime_flags (dépend de `NL80211_EXT_FEATURE_AIRTIME_FAIRNESS`) | `5ee63b1d58` | flashé ; c'est **lui** qui arme l'accounting ATF sur `mt7915e` ⇒ `airtime_flags=3` utilisable dès le boot |
| 701-03 sch_cake (skip clearing unused tins) ; `675-01→14` bridge-fastpath (garde `thoff==0` du PR #24038) | `4acb66f359` + `20cb8de79f` | flashé r40959 ; ⚠️ les **8 fichiers `675-*` divergents** ont été **réalignés** sur le tip du PR le 18/09 (`fb83c59137`) ⇒ payload identique 14/14 |
| ➕ **`675-15`** netfilter : bridge flow software forwarding (suite du PR #24038, amont `c46bef18`) | **`bf7960b197`** (24/09) | installé **verbatim** (sha256 `c1e9d13e…`) ; DRY-RUN **rc=0, offset 0**, 2 moteurs indépendants ; **bâti + flashé** (CI `35943195312`, live `r41030-bf7960b197`) ; ✅ **effet OBSERVABLE depuis le 24/09 au soir** (`bridge_flow_offloading='1'` + `_hw='0'` ⇒ `fb` = 7 ports en SFO) : il gouverne alors réellement le fastpath bridge ; ⚠️ **refuse la flowtable bridge en HFO** (`nf_flow_bridge_offload_setup()` → `-EOPNOTSUPP`) — ⛔ **MAIS ce refus est AVALÉ par `701`** (cf. ligne `701` ci-dessus) ⇒ **`flags offload` reste COSMÉTIQUE** et `fb` ne porte **0 octet** (mesure 27/09) — **pas un écart** |
| ➕ **`pending-6.18/701`** nf_tables : **ignore `-EOPNOTSUPP`** au `setup` de flowtable (OpenWrt amont, Felix Fietkau, 31/08/2023) | (amont) | 🔴 **C'EST LUI qui rend le refus du `675-15` invisible** : `nft_register_flowtable_ops()` (`nf_tables_api.c:8894`) teste `if (err < 0 && err != -EOPNOTSUPP)` ⇒ `nft add flowtable bridge … flags offload` rend **0** ⇒ **`flags offload` cosmétique**, aucune liaison HW ; la sonde du `003` réussit toujours ⇒ son repli ne se déclenche jamais. ⚠️ **Sur un noyau SANS `701`, le refus remonterait à userspace** (≠ comportement de ce fork) |
| `699-*` netfilter : set the out ifindex when the forward path is unknown (portage de l'amont `aa9479b0`), 59 l. en `pending-6.18` | `fe915fb1a6` | ⛔ **RETIRÉ le 07/10 par `74fc086d3c`** (subsumé par `676-02`) — **absent de l'arbre** (flashé `r41057`+). Historique : commité le 18/09 (rebase 6.18.52), **compilé** par la CI verte du 19/09 sur `c1417bfb2e`. ⛔ Le jumeau amont `1b7bda66` (« xt_FLOWOFFLOAD: always set the flow output ifindex ») était **ÉCARTÉ — inerte** : `xt_FLOWOFFLOAD` n'est construit dans **aucun** de nos configs |
| DSA flowtable roaming : `708-01`/`708-02` en `pending-6.18`, `650` en `hack-6.18` — **remplacent 290/291**. `708-02` **v4** = PR#23123 (`771c5db97d`) ; **v5** = PR#25174 (`e1dedd60`) | `2cb9b122f9` (v4, r41003) → `45fedb9c1b` (v5, CI verte, flashé r41004) | ⚠️ notre `650` **per-netns gardé volontairement** (celui du PR#25174 **reverterait** cette refonte ⇒ **rejeté**) ; `708-01` du PR = byte-identique ⇒ non touché ; discriminant post-flash **`nf_flow_fdb_del`** (v5 ; v4 = `nf_flow_fdb_cleanup`) ; ⚠️ `xt_FLOWOFFLOAD` non construit ⇒ le per-netns du 650 est **inerte** ici |
| ➕ **`708-03`** netfilter : flowtable **porte `skb->priority`** dans l'offload | `3687a36411` (08/10) | portage Bairaktaris (`d00911ea`) en `pending-6.18/`. Stocke la priorité du paquet créateur dans `struct flow_offload`, l'applique au **fast-path logiciel** (`nf_flow_offload_forward`/`_ipv6_forward`) et l'**émet** en `FLOW_ACTION_PRIORITY` ⇒ une priorité posée **avant** `flow add` atteint aussi le forwardé ; airoha et mtk **acceptent** l'action (comme `FLOW_ACTION_CSUM`). Rebasé : inclut le label `clear_tstamp:` de `675-15` + un `return 1;` final (contexte 4/4, **sans fuzz**). 🔴 **NEUTRE par absorption** : aucune règle ne portait l'action **avant** lui ⇒ **même ensemble de flux offloadés**. ⚠️ Résidu : `rt_tos2priority` (2/4/6) atteignait le `sch->handle = 0` des enfants `cake_mq` et **volait le tin** (`TC_H_MAJ == 0`) — corrigé par **`701-05`** (23/12, cf. §backport 701-05) ; un handle de `cake_mq` étant `8001:`, la priorité majeure 0 n'est plus un override. |
| ➕ **`719-01`** 8021q : `vlan_dev_sw_netstats_rx_add`/`_tx_add` | `c8c19406ed` (08/10) | fichier **verbatim** de l'arbre de Bairaktaris (`d00911ea`). 🔴 **COMPAGNON OBLIGATOIRE de `719-02`** : sans lui ses appels sont des déclarations implicites ⇒ **`nf_flow_table_ip.o` ne compile pas** (`3687a36411`). Les VLAN comptent par `struct vlan_pcpu_stats` (**pas** `dev->tstats`) ⇒ `dev_sw_netstats_*` inutilisable. `include/linux/if_vlan.h`, **0 rejet / 9 fuzz** (baseline). |
| ➕ **`719-02`** netfilter : flowtable **comptabilise les devices au-dessus** dans le fast-path | `3687a36411` (08/10) | portage Bairaktaris : stocke les ifindex **au-dessus** du device de la flowtable, met à jour leurs compteurs depuis le fast-path (`nf_flow_upper_stats_add`) ⇒ **restaure les stats bridge/VLAN/PPPoE/tunnel** qui s'arrêtaient après les premiers paquets. ⚠️ Rebasé : `num_uppers` sorti du **bitfield** de `flow_offload_tuple` en `u8` plain ⇒ préserve l'ancre **`in_vlan_ingress:2`** dont `999-dscp-01` (`248dabf798`) dépend. 🔴 **Aucun vecteur d'offload** — comptabilité (coût par paquet). |
| ➕ **`797`** net/ipv4/ipmr : ne plus jeter les paquets **GSO** qui tiennent dans le MTU après segmentation | **`011371b142`** (10/10) | portage netdev **Bairaktaris** (`julius@bairaktaris.de`), en `pending-6.18/` — **non fusionné amont** (absent de torvalds/net/net-next/linux-next, critère `skb_gso_validate_network_len`). Crible `skb->len+encap > dst4_mtu() && IP_DF` → `mtu = dst4_mtu() - encap` puis `skb->len > mtu && IP_DF && !(skb_is_gso() && skb_gso_validate_network_len(skb, mtu))` ⇒ un paquet **GSO** dont les segments tiennent dans le MTU n'est plus jeté. Ancres prises sur notre `ipmr.c` **post-`670`** (qui décale la fonction d'une ligne) ⇒ **offset 0**, **0 rejet / 9 fuzz** (baseline). ⚠️ **Correctif de code** : aucun effet attendu sur ce routeur (chemin multicast IPv4 DF). ✅ flashé `r41062-011371b142` (CI `38059547087`). |
| ➕ 940-946 import Daniel Golle (WO) + 9910-9918 fixes WED | — | audit 10/09 : **NON inertes** |
| ➕ mtk_ppe : backport vendor PPE fixes + PPE cache rework | `7aebef4e44` | inclus dans r41003 (le CI compile toute la branche) ; **jamais vérifié fonctionnellement** |
| ➕ **999-9931** re-enable threaded NAPI mtk_eth_soc | **`777a8f6b83`** (21/09) | **créé le 21/09** ; restaure les 2 lignes que `999-2711` (sync pesa `2b0188985c`) supprime à `702` ; DRY-RUN `fuzz=0`, **offset 0**. ⚠️ **doit rester le dernier patch touchant ce bloc** ⇒ ✅ **flashé `r41023-777a8f6b83`, CONFIRMÉ LIVE** |
| ➕ **999-712** cake_mq : fenêtre d'activité (`g_active_window_ns` = 1 ms) | `dde7003c04` (21/09) | découple la fenêtre du tick + estampille à l'enqueue ⇒ un flux unique lit `num_active_qs = 1`. ✅ **flashé** (`r41040`+) ; ⚠️ live `active_window_ns 250000` = **réglage UCI**, pas le défaut du patch ; détail §29/09 |
| ➕ **999-713** cake_mq : hystérésis du compte (`g_active_release` = 1) | `296f707623` (21/09) | montée immédiate, descente ≤ 1/tick ⇒ ne recopie plus le bruit d'échantillonnage. ✅ **flashé** (`r41040`+) |
| ➕ **999-714** cake_mq : compteurs de synchro (lecture seule) | **`01389db9d1`** (29/09) | port **réduit** du 713 de Segalmen : embarque la **mesure servie** (le 713 en dépendait), jette le split. `debugfs/cake_mq/stats`. ✅ **flashé** (`r41040`+). 🔴 **C'est lui qui fournit à `999-718` la mesure qu'il consomme** |
| ➕ **999-715** cake_mq : seuils de tin partagés (`tin_share`, défaut **0**) | **`38b9449a90`** (29/09) | port **adapté** du 720 de Segalmen, **option A** (le gagnant publie `shared_tin_active[8]`, chaque instance applique 1×/tick). ✅ **flashé** et **ACTIF** (live `tin_share 1` depuis le 13/10 — le défaut du paquet reste 0) |
| ➕ **999-716** cake_mq : `tin_cap` (défaut **0**) | `65c222f6ac` (29/09) | plafond de la part par tin ; ✅ **flashé**, live `tin_cap 0` = défaut |
| ➕ **999-717** cake_mq : `cake_mq/stats` en **0644**, remis à zéro sur écriture | `67d43173d0` (29/09) | ✅ **flashé** |
| ➕ **999-718** cake_mq : **split à la demande v1** (+ knob `rebalance`, défaut **0**) | **`6d603135b8`** (15/10) | port de son `712`, **3 adaptations** (la mesure est déjà nôtre ; échantillonnage gardé — le sien ancre sur un champ **sans écrivain** ⇒ inerte ; **le hoist est nôtre**) ⇒ ⚠️ **ne compile pas seul** (cf. `999-722`). ✅ **flashé** `r41068` ; détail §15/10 |
| ➕ **999-719** cake_mq : **knobs runtime + v2** | **`607188e56e`** (15/10) | port de son `714` ; `active_hold`/`ewma_shift`/`v1_headroom_shift`/`v1_sat_shift`/`v2_spare_pct` + compteur `overcommit` dans `stats`. ✅ **flashé** |
| ➕ **999-721** cake_mq : **drapeau `demand`** armé au refus du shaper | **`1cf196fa9d`** (15/10) | rend réparable le critère de saturation non-v1 (toujours vrai) ; en mode 0 `sat = demand`. ✅ **flashé**, ligne `demand` dans `stats` |
| ➕ **999-722** cake_mq : **bloc d'application** (`rb_cap`) + garde au tick | **`e97cced858`** (15/10) | **répare la compilation** de la série ; mode 0 **bit-identique**. ✅ **flashé**, appliqué à **offset 0** |

### ➕ 999-9931 — threaded NAPI `mtk_eth_soc` rétabli (21/09/2026)

**Symptôme** : aucun kthread `napi/mtk_eth-*` en live (seuls les `napi/phy0-*` du WiFi).

**Cause — ce n'est PAS le changement d'API `dev_set_threaded(enum)` de 6.18** :
- `generic/pending-6.18/702` ajoute `eth->dummy_dev->threaded = 1;` + `strcpy(..., "mtk_eth");`
  **avant** les `netif_napi_add*()`, puis `mediatek/patches-6.18/999-2711` (rework RSS, import
  pesa `2b0188985c`) **les retire** — son hunk `@@ -5822,13 +6123,17 @@` les porte en `-`.
- Ordre = **generic puis platform** (`include/quilt.mk:102-105`) ⇒ la suppression gagne. Preuve
  d'ordre interne : `999-2711` change aussi `"allocated"` → `"allocate"`, il diffe donc contre
  l'arbre **post-702**.
- Le champ reste **`u8 threaded`** (`include/linux/netdevice.h`) et `netif_napi_add_weight()`
  crée toujours le kthread quand il est posé (`net/core/dev.c`, « Create kthread for this napi
  if `dev->threaded` is set ») ⇒ l'écriture directe de `702` est **toujours valide** en 6.18.52.
- ⚠️ **Les deux lignes vont ensemble** : sans le `strcpy`, le netdev s'appelle `dummy%d` ⇒ pas
  de `napi/mtk_eth-*` **même si** le threading est armé.

**Correctif** : `999-9931` (n° libre après 9910 — 9911→9930 sont pris) ré-insère les deux
lignes **après `999-9910`**, qui est le **dernier** patch touchant ce bloc (grep : seuls
`999-2711`, `999-2719`, `999-9910` touchent `dummy_dev`/`netif_napi_add`) ⇒ **aucune cascade**.
Posées **avant** les `netif_napi_add_weight()`, elles couvrent `tx_napi`, `rx_napi[0]` **et**
tous les rings RSS, comme `702` l'entendait.

⚠️ **Contrainte structurelle** : `999-2711`, `999-2719` et `999-9910` sont **des imports pesa**
(fidélité de ré-import) et leurs contextes attendent le bloc **sans** ces lignes ⇒ **ni éditer
l'un d'eux, ni insérer avant `999-9910`** (casserait `999-2719` et `999-9910`). Toute nouvelle
synchro pesa doit re-vérifier ce point.

**Preuve** : `patch --fuzz=0` contre l'état post-`999-9910` **reconstruit des octets de
`999-9910` lui-même** ⇒ `Hunk #1 succeeded`, **offset 0**. ⚠️ Le hunk tapé à la main a été
**rejeté** (« `Hunk #1 FAILED at 6265` ») : il a été **régénéré par `diff -u`** — les
tabulations d'alignement de `mtk_eth_soc.c` ne survivent pas à une saisie manuelle.
**✅ CONFIRMÉ LIVE le 22/09/2026** — flashé **`r41023-777a8f6b83`** (build CI `35616083781`,
noyau 6.18.52), relevé à **uptime 6 min** :
`for p in /proc/[0-9]*; do cat $p/comm; done | grep napi` ⇒ **5 × `napi/mtk_eth-0`**
(1 `tx_napi` + les 4 rings RSS) **contre 0 avant le flash**, à côté des 6 `napi/phy0-*` (WiFi).
🔎 Les 5 threads portent tous le suffixe **`-0`** : plausiblement parce que `napi_id` n'est
attribué qu'aux netdev **enregistrés**, ce que le dummy device n'est pas — **non vérifié**
(`napi_kthread_create()`, `net/core/dev.c`).
⚠️ Le dummy device n'étant pas enregistré, `/sys/class/net/mtk_eth` **n'existe pas** : la
liste des kthreads est la **seule** preuve exploitable de ce patch.

### ➕ Verdict sur le patch `709` (flowtable priority, Bairaktaris) — RETIRÉ, ne pas re-porter

Jamais committé ; fichier **déplacé hors dépôt** le 15/09 (`~/retrait-709-20260915/`).
**RETIRÉ le 15/09/2026 sur contre-expertise** : cake classe par **DSCP**, pas par priorité —
`sch_cake.c` : `cake_select_tin()` ne lit `skb->priority` que si `TC_H_MAJ == handle` **et**
`TC_H_MIN <= tin_cnt` ; or la priomap QosMate posait des minors **11-15** contre `tin_cnt` = **8**
en `diffserv8` (et depuis `701-05` un handle `cake_mq` majeur non nul ferme l'override par
`rt_tos2priority`, de majeur 0).
⇒ **inutile sur ce datapath** ; ne le re-porter qu'après avoir relu ce verdict.

### ➕ Ce qui est prouvable d'un patch dans une image

- **Discriminant nominal** = chercher un **symbole** (kallsyms) ou une **chaîne** propre au patch
  dans le `.ko` / son `.BTF`. Ex. série `675-*` : `dev_fill_bridge_path` (kallsyms) prouve la
  **série** — mais `675-09` (la garde `thoff==0`) n'a **aucun** discriminant nominal dans
  l'image : ni symbole ni chaîne. La garde elle-même ne se prouverait que par
  **désassemblage de `nft_flow_offload.ko`**.
- ⚠️ La **baseline de calibrage change d'une image à l'autre** (r41003 = 4×, r41004 = 2×) ⇒
  toujours recompter la référence sur l'image courante (cf. `feedback_verif_patch_dans_image`).
- 🔴 **Un discriminant « workqueue » n'est PAS lisible en sysfs** (payé le 27/09, flash `r41038`) :
  `/sys/devices/virtual/workqueue/` ne liste **que** les workqueues créées avec **`WQ_SYSFS`**.
  Le `708-02` fait `alloc_workqueue("nf_flow_fdb_del", WQ_UNBOUND, 0)` — **sans** ce flag ⇒ le
  sysfs ne porte que les **3 workqueues amont** ⇒ **faux négatif**. L'observable valide est le
  **`grep` du `.ko`** (`nf_flow_fdb_del` = 2, `bridge_ifidx` = 1, témoin amont `nf_ft_offload_add` = 1).
- ⚠️ **Choisir le bon module** : un marqueur `mt7915` se cherche dans **`mt7915e.ko`**, pas
  `mt76.ko` — lire le `--- a/` du patch d'abord (payé le 27/09 sur `0005`).
- ⚠️ Un **`0`** sur un marqueur de fonction **statique** peut vouloir dire **INLINÉE**, pas
  absente (ex. `ieee80211_check_same_ctrl_channel`, `mtk/0014`, un seul appelant).
- ⚠️ **Limite structurelle** : une famille de patchs peut ne laisser **NI symbole NI chaîne**
  (constantes, contrôle de flux, variable locale) ⇒ **non prouvable au binaire** — ex. les
  **9 patchs `mtk/`** de mac80211. Le dire, plutôt que conclure à une absence.
- ✅ Marqueurs wifi utiles (validés sur `r41038`) : `ieee80211_sta_recalc_pending_airtime_ps`
  (`950-002/003`, = 2) ; `"radar detection for channel"` (`9999-06`) et `"Un-initialized STA"`
  (`0005`) dans `mt7915e.ko` ; kthread **`napi/mtk_eth-0`** (`999-9931`, via `/proc/*/comm`).

### ➕ Ordre d'application des patchs noyau — et le **fuzz** du build (constaté le 30/09/2026)

Relevé en reconstruisant hors dépôt (`/tmp`, règle 7) `mtk_ppe_offload.c` / `mtk_ppe.{h,c}`
depuis `gregkh/linux@v6.18.52` + nos patchs.

- **Ordre réel du build** : `backport-x.y/` → **`pending-6.18/` (generic)** → `hack-6.18/` →
  `mediatek/patches-6.18/` — imposé par les quatre `PatchDir` de `include/quilt.mk:102-105`
  (variables définies en `include/target.mk:168-171`), itérés par `scripts/patch-kernel.sh:25`
  (`for i in ${patchdir}/*`, ordre **alphabétique**).
- 🔴 **`patch-kernel.sh` n'impose PAS `--fuzz=0`** : il lance `${PATCH:-patch} -f -p1 -d …`
  (`rules.mk:319` → `KPATCH` ; `rules.mk:333` → `PATCH`) ⇒ le **fuzz par défaut de GNU patch (2)**
  s'applique. Conséquence : **un patch qui échoue à `--fuzz=0` peut passer dans le build réel**.
  Cas mesuré : **`mediatek/patches-6.18/999-3013`, hunk 8** (sur `mtk_ppe.c`) **exige `fuzz 1`**
  (ancre périmée) — il échouait à mon `--fuzz=0`, il passe au fuzz par défaut.
  ⇒ Ne jamais conclure « patch cassé » depuis un `--fuzz=0` : **rejouer au fuzz par défaut**
  (= la condition réelle du build).

### ➕ Série `706-01/02/03` (+ `subsys/394`) — relogée en `pending-6.18` sous `676-01/02/03` (07/10/2026)

Origine : **PR openwrt/openwrt#25679** (Pablo Neira Ayuso, adapt. 6.18 par Julius Bairaktaris).
Sujet : « bail out if forward path cannot be discovered » (+ restauration du chemin
`ieee80211`), correctif `Fixes: 871df5007eda`. Remplace `699-*` (supprimé par la série).

🔴 **État au 08/10/2026 — la série est RÉDUITE à `676-01/02`.** `676-03` **et** son jumeau
mac80211 `subsys/394` sont **RETIRÉS** par le commit **`4bd0ac7967`** (`r41060`, `4bd0…`).
Raison : ensemble ils rendaient le chemin forward d'un client **WiFi** **résolvable**
(`DEV_PATH_IEEE80211`, `indev = phyX-ap0`) ⇒ la paire à MAC valide passait le contrôle
`is_valid_ether_addr()` de `mtk_ppe_offload.c:398` ⇒ le flux routé WiFi partait au **PPE** et
**contournait `cake_mq`** (root qdisc d'eth1). Or **`675-03`** rend **déjà** `DEV_PATH_MTK_WDMA`
résolvable ⇒ `indev` WiFi ⇒ `xmit_type = DIRECT` ⇒ **`676-03`/`394` sont redondants** (le WiFi
était **DÉJÀ** au PPE **avant** la série — **pré-existant**, pas une régression). `676-01`
(refactor de signature) et `676-02` (bail out) **restent**, ainsi que l'API `int` mirée par le
`650` `hack-6.18`. Le retour arrière reproduit **exactement** `248dabf798` (`r41056`). Détail du
verdict : `chantiers-clos.md` §« CLOS — dégradation WiFi ressentie à r41057 ».

- 🔴 **Placement amont ≠ place tenable ici.** L'amont met les trois patchs noyau en
  **`backport-6.18/`**, mais l'**adaptation 6.18 suppose l'état `675-*` DÉJÀ appliqué** :
  `706-01` appelle `dev_fill_forward_path_common()` / `dev_fill_bridge_path()` (**créés par
  `675-06`**, pending) ; `706-02` attend le `case DEV_PATH_BR_VLAN_KEEP_HW:` (**ajouté par
  `675-04`**, pending). Or l'ordre réel est **backport → pending** (cf. section ci-dessus).
- **Rejets mesurés** dans l'ordre du build (tarball `linux-6.18.52` vierge, hors dépôt) :
  `706-01` → **`include/linux/netdevice.h` @3352** + **`net/core/dev.c` @809** ;
  `706-02` → **`nf_flow_table_path.c` @149** (hunk #3). **= 2 rejets, 13 fuzz** (baseline : 0/9).
  ⚠️ Un rejet **laisse l'arbre à moitié patché** ⇒ **cascade** : `675-03`/`675-11` fuzzent
  **par contrecoup** — le compte de rejets **sous-estime** la portée.
- ✅ **Correctif retenu (option a)** : déplacer les trois patchs en **`pending-6.18/`,
  renommés `676-01/02/03`** (juste après `675-*`), **corps inchangés**. Re-mesuré :
  **0 rejet, 9 fuzz — exactement la baseline**. `676-01` et `676-03` appliquent à **offset 0**.
- 🔧 **Hunk #8 de `676-02` régénéré à la main** : son contexte citait
  `route->tuple[dir].out.bridge_vid = info.bridge_vid;`, ligne **ajoutée par `708-01`** —
  qui tourne **APRÈS** `676` ⇒ **fuzz 1**. Réécrit contre l'état **pré-`676`** réel
  (`… out.hw_ifindex = info.hw_outdev->ifindex;`). Résultat : **plus aucun fuzz propre**.
- 📎 **`394-netfilter-flowtable-restore-ieee80211-forward-path.patch`** (partie mac80211) :
  **RETIRÉ** le 08/10 par `4bd0ac7967` (avec `676-03`). Il vivait en
  `package/kernel/mac80211/patches/subsys/` (l'arbre noyau ne le voit pas).
  Validé **à part** : source `backports-7.2` (`github.com/openwrt/backports`, sha256
  `6ec76a4c…`), **171 patchs** dans l'ordre réel du `Build/Patch`
  (`build/ → subsys/ → mtk/ → ath*/ → rt2x00/ → …`, `package/kernel/mac80211/Makefile:343-359`)
  ⇒ **0 rejet, 0 fuzz** ; `394` applique à **offset 0**.
- 🔁 **Réconciliation si #25679 fusionne en amont** : notre `676-*` **EST** le code amont +
  l'adaptation 6.18 + la position relogée. Si l'amont fusionne tel quel, **ne reprendre son
  `706-*` (backport) que si l'ordre de SON arbre le permet** — sinon **conserver notre
  adaptation**. Le relogement est **propre au fork** (l'amont n'a pas nos `675-*` en pending).
- Le **commit** de la série est **`74fc086d3c`** (amendement du `550bf369132c` initial, qui portait les 706-* en `backport-6.18`). Il **retire aussi `pending-6.18/699`**, subsumé par `676-02`. ⚠️ Un commit **ultérieur** `4bd0ac7967` (`r41060`) en **retire `676-03`+`394`** ⇒ l'état **courant** de la série = `74fc086d3c` **moins** `676-03`/`394`.
- ⛔ La **garde `NUD_VALID`** (`nf_flow_table_ip.c`) reste **hors série** : commit **séparé**,
  à part, **candidat** — ne pas la mêler à ce remaniement.

## 📥 Reçu de `CLAUDE.md` — 16/10/2026 (dégrossissage règle 21)

> Ces blocs vivaient dans `CLAUDE.md`, sections « Patchs custom — index » et « ARCHITECTURE
> ABANDONNÉE ». Ils y sont réduits à un pointeur. **Rien de nouveau ici** : rapatriement à la
> lettre, sans réécriture.

### Index patch par patch — état au 16/10/2026

- **En place** : `999-9920..9927` (RX perf, MDIO, SGMII, ethtool channels, QDMA rate, RESV_BUFF),
  `9901` (airtime_flags), `197-arm64` (timer MT7986), `701-03` (sch_cake), mt76 **20 patchs (jeu 7.2)**,
  WED/WO `940-946` + `9910-9918`, `676-01/02`, mtk_ppe (**jamais vérifié fonctionnellement**),
  ➕ **`999-9931`** (threaded NAPI, **flashé + validé live**).
- **Série `cake_mq`** (`hack-6.18/`, ✅ **FLASHÉE** `r41040`→`r41044`, puis `r41068`) : `999-712` ·
  `999-713` (hystérésis) · `999-714` `01389db9d1` (compteurs RO) · `999-715` `38b9449a90`
  (**`tin_share`**, **live à `1`** depuis le 13/10 — défaut `qos-mt6000` = `0`) · **`999-716`**
  `65c222f6ac` (**`tin_cap`**) · **`999-717`** `67d43173d0` (**`cake_mq/stats` 0644, reset sur
  écriture**) · ➕ **`999-718`** `6d603135b8` (split à la demande **v1**, `rebalance`, défaut **0**) ·
  **`999-719`** `607188e56e` (knobs + **v2**) · **`999-721`** `1cf196fa9d` (**drapeau `demand`**) ·
  **`999-722`** `e97cced858` (bloc d'application, **offset 0**). Discriminant : debugfs `cake_mq/`
  `rebalance`/`tin_share`/`tin_hold`/`tin_cap`/`active_release`/`stats` (**ligne `demand`**).
- **Discriminants post-flash** : `708-02` v5 ⇒ **`nf_flow_fdb_del`** ⚠️ **string du `.ko`**,
  **PAS** une entrée `/sys/devices/virtual/workqueue/` (`alloc_workqueue` **sans `WQ_SYSFS`** ⇒
  faux négatif) ; `675-01→15` (le `15` = `c46bef18`, **refuse la flowtable bridge en HFO**) ⇒
  **`dev_fill_bridge_path`** ; `999-9931` ⇒ kthread **`napi/mtk_eth-0`**. ⛔ **PÉRIMÉ** :
  « `708-02` + notre `650` per-netns » (aucun `650` n'y contribue). ⚠️ **Apparier `675-NN`
  par préfixe, jamais par nom**.
- ✅ **Portages récents** — **Gemtek** (25/09, `9b50584834`) :
  3 fichiers de `Gilly1970/Gemtek-W1700K-6.18` dans `files/` (`50-flow-offload-wifi` **adapté**
  `ft`→`fb` + gate `bridge_flow_offloading`, `50-nf-bridge-call`, `13-nf-bridge.conf`) ;
  `packet-steering.uc` **rejeté** (capte le **worker TX mt76**). **`6c03a267b0`** (27/09) :
  reproductibilité BTF (`fremap` + `BPF_IREMAP_CFLAGS`, `bpf.mk` byte-identique à l'amont).
- ⛔ **Retirés / sans objet** : `999-9929` (mqprio HW), qosify, Option B fw4 `003`, `709`
  (**RETIRÉ** — cake classe par DSCP). ⚠️ **`999-9930` n'est PLUS « non construit »** : commité
  `39f366c825` et présent dans l'image depuis le relevé 08/12 → `chantier-qos-hardware-wan.md`.

### ⛔ ARCHITECTURE ABANDONNÉE — mqprio + qosify (12/09/2026)

> Ne rien en réactiver ni en reproposer. **Leçon** : changer le **propriétaire du root qdisc** a
> suffi à diviser la latence chargée ⇒ « la latence résiduelle est en aval d'eth1 » est **RÉFUTÉE**.
> **Piège structurel** : un fichier installé par un **paquet de l'image** faisait
> `tc qdisc del dev eth1 root` ⇒ `sysupgrade.conf` ne le gouvernait **pas**.

## 🆕 08/12/2026 — cake MilkFlint : COBALT/ECN/hash + `dscp_restore` (flashés `r43296`)

Source : `OddBlueDog/openwrt` branche `milkflint-25.12`, patch squashe
`target/linux/generic/pending-6.12/760-01-net-sched-sch_cake-MilkFlint-changes.patch`
(72 commits) et `pending-6.12/717-netfilter-conntrack-keep-the-DSCP-each-direction-left-with`.
Extraction par sous-ensembles, après reconstruction exacte de la base du fork
(vanilla 6.18.56 + backports `v7.0` cake_mq `700/701` + `710` + `999-711…727`).
Commits `07662564ff` (lot 1) et `9b3830cb09` (lot 2), CI `47959911506`, flashés `r43296`.

**Lot 1 — `hack-6.18/999-728…732`** (règles : replay séquentiel, 0 offset/0 fuzz) :

| Patch | Commits MilkFlint | Contenu | Témoin |
|---|---|---|---|
| `999-728` | 12a4f/5aa6d9/90a149 | COBALT : décroissance bornée, saut par halving (>64) | CPU ; saut dès count 65 |
| `999-729` | 326ba2/224b40/f3d81d/5995ec + groundwork 340b9d/05305f | ECT(0) jeté d'un flux qui ignore les CE (`ecn_fail_count=8`, GSO entier) | drop au lieu de mark ; aucun émetteur de ce type sur la ligne |
| `999-730` | 340b9d/68553a/05305f | rampe L4S ECT(1) par flux (`l4s_ramp=100`), `share_mtu_time` par tin (rafraîchi après `tin_share`/`tin_cap`) | ECT(1) seul ; **aucun pair L4S ici** ⇒ sans témoin live |
| `999-731` | 562971 | hash des hôtes seulement à l'allocation d'une file | actif par défaut (`triple-isolate`) : moins de SipHash |
| `999-732` | 8771f4/aa253b/3a702f/071bfe/49753a/8867f2 + quantum init | READ_ONCE, somme GSO égaux, fls64 ; fix autorate (`last_reconfig_time`) ; `sch_tree_lock` dans `cake_change` ; clear_tin vide + backlog parent | `tc qdisc change` ne perd plus le débit configuré |

**Lot 2 — `hack-6.18/953` + `999-733`** :

- `953` : conntrack garde le DSCP que **chaque direction** a quitté le routeur avec
  (`nf_conntrack.dscp_learn`, static key, **OFF**), appris dans `nf_confirm()` et le chemin
  rapide flowtable ; `nf_ct_get_peer_dscp()` via `nf_ct_hook`. KUnit écarté (fichier absent en 6.18).
- `999-733` : `sch_cake dscp_restore` (**OFF**) — un paquet redirigé depuis l'ingress reçoit le
  DSCP de la **direction opposée** au lieu d'être washé ; mémo par file en besteffort
  (1 lookup / 32 paquets ou 100 ms) ; `cake_handle_diffserv(skb, wash, to)` + checksums.

**Contre-expertise 2 axes × 2 lots** : 0 P0. Corrigés : dépendances d'en-tête (729→728,
730→729), `share_mtu_time` périmé pour un tin recapé (`tin_share`/`tin_cap`), témoins de
729/730/731 reformulés, provenance complétée, offsets régénérés à 0. **Limites déclarées** :
sous **HFO** le chemin rapide flowtable n'est pas parcouru (apprentissage par `nf_confirm`,
début de connexion ; pas de rafraîchissement en cours de flux) ; flux **bridge** sautés ;
`dscp_restore` n'agit que sur un CAKE portant **`CAKE_FLAG_WASH`** (⚠️ **précondition levée le
08/12 : `wash` posé sur les DEUX sens** — root via UCI `qos-mt6000`, `ifb4eth1` via `rc.local`
l.59, voir `systeme-routeur.md` §08/12 ; `dscp_learn`/`dscp_restore` restent OFF, non demandés) ;
`nf_ct_get_peer_dscp()` ne distingue pas « pair muet » de
DSCP 0, zone par défaut seulement, ICMP = RELATED seul, « dernier paquet gagne » ; mémo +12 Ko
par instance, non purgé par `cake_change` (≤ ~100 ms) ; « 2 octets dans un trou » avec
`SECMARK=n`.

**Discriminants post-flash** : `/sys/module/sch_cake/parameters/` → `ecn_fail_count` (8),
`l4s_ramp` (100), `dscp_restore` (N) ; `/sys/module/nf_conntrack/parameters/dscp_learn` (N).
**Rollback** : `git revert` des deux commits (ou retirer les 7 fichiers).

## 10/12/2026 — conntrack sur le fast-path flowtable (`954`/`955`, port MilkFlint 707/709)

**Commit** `d96664cf9f` ; fichiers `target/linux/generic/hack-6.18/954-…`, `955-…` (auteur
MilkFlint conservé). **Provenance** : OddBlueDog/openwrt `milkflint-25.12`, `pending-6.12`
patches `707`/`709` ; aucun équivalent amont jusqu'à v7.4-rc6 (`b5964aac51e0` n'absorbe rien) ;
motif identique seulement dans `net/sched/act_ct.c`.

**Rôle** : le fast-path logiciel laissait les paquets sans entrée conntrack ⇒ le mode `nat` de
cake (`srchost nat`) ne distingue plus les hôtes LAN (tous voient l'IP du routeur ; 20/80 au
lieu de 50/50 pour 1 vs 4 flux). `954` l'attache (`nf_ct_set`, ESTABLISHED/_REPLY) ;
`955` restreint aux IPv4 utiles (SNAT en original, DNAT en réponse, flux sans NAT) et supprime
les atomiques inutiles du descendant. Sous **HFO** les deux patches sont **inertes**.

**Position imposée** : `generic-hack` **après `953`** (ancres exactes seulement là — en pending
fuzz 1 + casse de 953). Dry-run séquentiel 0 offset/0 fuzz sur vanilla 6.18.66 + 675-15 + 708
+ 717 + 719-02 + 953. Hunks KUnit retirés (fichier absent en 6.18, `CONFIG_KUNIT` non posé).

**Contre-expertise 2 axes** : aucun défaut trouvé ; refcount exact par segment
(`skb_segment_list` recopie `_nfct` avec sa référence) ; `NF_FLOW_TABLE`/`NF_CONNTRACK` = modules
déjà dans l'image. **Réserves** : flux bridge IPv4 (675-15 les garde sans NAT) reçoivent
l'entrée sans lecteur (surcoût) ; `ctinfo` ESTABLISHED vs `IP_CT_NEW` d'act_ct avant
`IPS_SEEN_REPLY` (sans effet sur cake) ; downstream sans amont ⇒ **re-valider à chaque bump**
(7.3 réorganise le xmit).
**Fait observable** : sous SFO, deux IP LAN en upload (1 et 4 flux) ⇒ ≈50/50 par hôte au lieu
de 20/80 (part de chaque IP dans `tc -s qdisc` de `cake_mq`). **Rollback** : `git revert`.


## 10/12/2026 — lot ifb/flowtable : `714`, `708`/`724`, `713`, `962` (FLASHÉS `r43307`)

**Provenance** : série MilkFlint d'OddBlueDog (aucun équivalent amont), portée en deux vagues.
**Motif** : le descendant shappé n'atteignait pas le flowtable logiciel — le retour d'ifb pose
`tc_skip_classify`, que `__netif_receive_skb_core()` teste avant **tc et** `nf_ingress`
(`net/core/dev.c:6028-6063` en 6.18.66).

| Patch | Commit | Rôle |
|---|---|---|
| `714-net-gso-fraglist-segments-get-the-head-s-TTL-and-TOS` | `75b4a51a30` | les membres d'un lot fraglist portent TTL/TOS de leur propre en-tête (`include/net/gso.h` + `tcp/udp/tcpv6_offload.c`) ⇒ wash/ECN/TTL redeviennent effectifs sur eux |
| `960-net-ifb-run-the-netfilter-ingress-hook-on-what-it-hands-back` | `0e61af9c2d` | `ifb_nf_ingress()` dans le tasklet d'ifb : le flowtable de l'interface d'origine voit le trafic shappé |
| `961-net-ifb-what-the-netfilter-ingress-hook-forwards-leaves-without-skips` | `0e61af9c2d` | lève `tc_skip_classify` + `nf_skip_egress` autour du hook, les remet pour le chemin de réception |
| `962-net-ifb-pass-fraglist-GRO-batches-whole` | `59d2e603f4` | `NETIF_F_GSO_FRAGLIST` dans `IFB_FEATURES` |
| `954`/`955` conntrack fast-path | `d96664cf9f` | voir section précédente |

**Écartés** : `715` (second type `NFPROTO_BRIDGE`, conflit avec `675-08/11/15`) ; `716`
(intake tc-ingress, sans objet sur un WAN Ethernet simple, aveugle aux flux DIRECT) ; `722`
(`direct_xmit` ifb, off par défaut). **Non porté** : `725` (`gro_udp_fwd_fraglist`) — redondant
avec `600-net-enable-fraglist-GRO-by-default` (la branche `else if` du sysctl est inatteignable),
bornage sans effet au défaut 65536, le reste KUnit.

**Dry-run** : séquentiel, 6.18.66, 0 offset/0 fuzz ; `960/961` ancrés sur un arbre
backports+pending (l'ordre du build applique `999-711` en hack **après** pending, +2 lignes).
**Contre-expertise 2 axes** avant commit, 0 P0.

**Témoins post-flash `r43307`** : 714 = `tcpdump -i phy1-ap0` sur une rafale, `ttl 113` /
`tos 0x0` uniformes sur 60/60. 708/724 = un téléchargement Wi-Fi de 183 Mo porte `[OFFLOAD]`
dans `/proc/net/nf_conntrack`. ⚠️ **708 reste SANS témoin direct** : le volume n'a pas traversé
l'ifb (`mirred` 733 pkt / 34 Ko depuis le boot) ⇒ c'est le « forwardé hors cake, résidu PPE » de
`sante-du-fork.md` ; le cas corrigé (flux **shappé** atteignant le flowtable) n'est pas exercé
dans la config actuelle. **Rollback** : `git revert 75b4a51a30 0e61af9c2d d96664cf9f 59d2e603f4`.

## 10/12/2026 — lot mt76 `93391c2d0a` : `9999-eq` → `fo` (commité `dc436d5f24`, CI `48658453568`)

**Provenance** : branche pending de Felix Fietkau telle que publiée par OddBlueDog (lot
`93391c2d0a`) ; **aucun** des 15 hachages amont n'est dans notre pin
`0936617dc529ff9da0385221d3fa6de732231177`. **25 patchs fonctionnels** ; les KUnit seuls
(`0225`, `0241`, `0242`, `0243`, `0244`, `0252`) sont restés dehors avec les tests.

| # | 9999- | Sujet | # | 9999- | Sujet |
|---|---|---|---|---|---|
| 0222 | `eq` | mt7915 : trame traduite < en-tête 802.3 | 0236 | `fd` | mt7915 : autres entrées d'une station hors du RX |
| 0223 | `er` | connac : HE au-delà de MCS 11 jeté | 0237 | `fe` | TXQ d'un wcid bornées aux trames en vol |
| 0224 | `es` | dma : un buffer jeté emporte le reste | 0238 | `ff` | mt7915 : TWT tenu à la limite WM |
| 0226 | `et` | connac : sémaphore relâché au timeout | 0239 | `fg` | Dissociation bufférisée (poste PS) |
| 0227 | `eu` | connac : décodage canal hors rx_status | 0240 | `fh` | trames de déconnexion bufférisées |
| 0228 | `ev` | mt7915 : canal de réception de la trame | 0245 | `fi` | mt7915 : rx PN initialisés une fois par clé |
| 0229 | `ew` | status TX remis à zéro entre trames | 0246 | `fj` | mt7915 : creux du timer TX |
| 0230 | `ex` | mt7915 : pas négatif du compteur firmware | 0247 | `fk` | status TX d'une trame jetée avant TX |
| 0231 | `ey` | connac : BIP de l'IGTK sans lire de clé | 0248 | `fl` | dma : trame dont le premier buffer n'a pas de skb |
| 0232 | `ez` | mt7915 : IGTK sans clé CCMP | 0249 | `fm` | mt7915 : rx PN de la première clé d'un wcid |
| 0233 | `fa` | rx PN d'une clé paire sous verrou | 0250 | `fn` | une déconnexion passe devant les trames |
| 0234 | `fb` | PN robustes hors ordre RX | 0251 | `fo` | status TX des trames libérées |
| 0235 | `fc` | mt7915 : Action protégée mal routée marquée | | | |

**Adaptations au fork** : `0233` ajoute `#include <kunit/static_stub.h>` (macro no-op sans
`CONFIG_KUNIT`, mais la déclaration doit être en portée) ; `0237`/`0238` adaptés à notre
`mt76.h` et à `mt7915_mac_ps_release` ; `0234` ancré sur `pn_wcid`.

**P0 corrigé avant commit (contre-expertise axe 1)** : `9999-fb` était amputé (113 lignes de
`mt76_rx_pn_gap_*` perdues par l'outil de strip) et l'ordre `advance`/`update` inversé
(`start == end` ⇒ intervalles vides ⇒ patch INERTE). Reconstruit depuis l'original amont
(`db66b9ab798e`), ancres `fb..fo` régénérées ; rejeu base fraîche 25/25, 0 offset/fuzz/rejet.

**Limites déclarées** : `0246` teste `is_mt7915` ⇒ **inerte sur MT7986** ; `0232` ne vaut qu'en
GCMP ; `0237` compte chaque trame de station (2 atomiques/trame) dès que
`MT_DRV_TX_INFLIGHT_LIMIT` est posé ; `0228` change `freq`/`band` de **toutes** les trames RX
(à confronter à HE160 canal 116) ; `0238` lit `p->limit` au-delà de la longueur validée par
`pskb_may_pull` (quirk amont, inerte, gardé par `if (v2)`) ; `0236` un poste ré-associé sans
`sta_remove` pendant qu'il est sorti du RX n'est pas remis ; `0239/0240/0250` une Dissociation
vers un poste PS part en BE (écart assumé).

**Témoins après flash** : `0234` = aucun `pn_replay` sur trames Action protégées d'un client
PMF ; `0237/0238` = client TWT sans perte sous charge ; `0228` = `status->freq` en HE160.
**Rollback** : `git revert dc436d5f24`.

## 12/12/2026 — veille pesa1234 (a338bc05→9314674d) : `999-734` (split-gso), `9915` réécrit, `9938` (IRQ partagée)

Source : comparaison pesa1234/openwrt `a338bc05` → `9314674d` (14 commits, 09-11/12), revus par
OddBlueDog. Tout le reste du lot est **déjà chez nous** (`999-716` = nos `960/961`, `999-715` =
nos `954/955`, `999-9926/9927` = nos `999-9936/9938`, mac80211 `9999-06` = nos `subsys/498`+`501`,
flashés), **inerte** (`sqm_compat`/fw4 VLAN : WAN PPPoE/VLAN seulement, `eth1` est nu ;
`direct_xmit` : off par défaut et l'ifb ne voit plus le descendant, A/B 11-12/12), ou sans objet
(scripts `luci-app-advanced`, WireGuard).

| Patch | Contenu | Provenance | Vérification |
|---|---|---|---|
| **`999-734`** (nouveau, hack-6.18) | `sch_cake` `split-gso` : le lot entier va sur la file, compteurs une fois par lot (`cake_calc_overhead`), `pure_ack` absent | pesa `01f7ae9deb` ← MilkFlint `220adc625b54` | rejoué sur 6.18.66 + série `999-711..733` : hunk à **0 offset / 0 fuzz** |
| **`999-9915`** (réécrit) | queues TX hors plage DSA réparties entre conduits non-DSA (`txq_base`/`txq_count`), map recalculée au probe | pesa `cfb38cd512` | rejeu COMPLET generic+mediatek (755 patches) : 0 échec ; `9918..9939` et `9999-797` appliquent toujours |
| **`999-9938`** (complété) | `rx_events` compté **après** le test que l'IRQ est celle du ring (IRQ PDMA partagées) | pesa `8f4de09434` ← MilkFlint `990-16` | corps régénéré sur le **vrai** baseline pré-`9938` ; rejeu complet 0 échec |

**Contre-expertise 2 axes (12/12)** — axe 1 a trouvé un **P0 réel** : le premier corps de `999-9938`
avait été régénéré sur l'arbre **post-`9939`** (dont le commentaire `pdma_stag` sert de contexte
à `.h`) ⇒ hunk `.h` rejeté en ordre de build. Corrigé par régénération sur un arbre rejoué
jusqu'à `999-9937` seulement. `999-9915` régénéré de même (ses hunks portaient des offsets de
-4/+34/+32 dus à l'écart entre l'arbre de pesa et le nôtre). Vérification finale : rejeu
**complet** (755 patches, generic puis mediatek) ⇒ **0 rejet**, et `9915`/`9938` sondés au
`-F0 --verbose` à **0 offset / 0 fuzz**. Axe 2 : **aucun P0** — compteurs de `999-734` démontrés
identiques au bit près (qlen, backlog, buffer_used, tin, `avg_netoff`, `adjusted_len` : le cache
par plage est idempotent), bornes du hash de `9915` garanties (`netdev_cap_txqueue` en garde-fou),
incrément déplacé de `9938` sans effet NAPI/DIM.

**Laissé hors lot, volontairement** : `999-717` (`direct_xmit`, off par défaut) ; l'IRQ status
réservée au ring 0 (un ring 0 calme la retarderait — motif déjà consigné dans `9938`).

**Témoins** :
- `999-734` : **aucun compteur ne bouge** (démontré) ⇒ témoin = coût CPU seulement
  (`perf top`/kprobe `skb_gso_segment` sous upload GSO chargé). À énoncer comme gain CPU.
- `9915` : sous upload, `tc -s class show dev eth1` — les files utilisées passent en **8..11+**
  au lieu de 0..3 (files 1 = cap `qdma_rl` et 3 = port DSA lan2 rate-limité jusqu'ici).
  ⚠️ Conséquence : le cap matériel q1 ne couvre plus que l'injecté PPE ⇒ **re-mesurer le 850**
  après flash.
- `9938` : le **déplacement seul est inerte sur cette box** (4 IRQ PDMA distinctes sur MT7986,
  aucun autre nœud sur 189..192) — le reste de `9938` (compteurs par ring, `set_rxfh` atomique)
  est déjà flashé et observable (`ethtool -c/-x eth1`).
**Rollback** : `git revert` du commit du lot (aucun état persistant : patches noyau seulement).

**Suite (13/12)** : commité `4831e9136c`, CI `49013254505` **success**, **flashé `r43310`**.
Relevé : `tc -s class show dev eth1` ⇒ **q8..q15 portent tout le trafic CPU, q0..q7 à 0**, deux
campagnes d'upload distinctes (1,20 Go puis 852,5 Mo) ⇒ témoin de `9915` tenu ; aucun
« selects TX queue » au dmesg ; cap `wan_capped=1 850`, `trips=0`.
**Cap q1 sur le forwardé : TRANCHE (13/12) — non mesurable sur cette ligne.** Quatre uploads
(librespeed 577 IPv6 / 415 IPv4, Ookla **629** Iliad Free Vitry, Ookla **619** Scaleway Paris) :
deux serveurs Ookla indépendants donnent le **même plateau ~620-630 Mbps** ⇒ c'est l'**uplink
réel** de la ligne Free, **sous** les 850 du cap. Aucune voie (CPU q8..q15, PPE q1) ne peut donc
l'atteindre : le cap ne peut pas mordre, point clos (pas une régression).
⚠️ Les uploads librespeed avaient été lancés **depuis le routeur** (chemin CPU), pas depuis un
poste LAN : le forwardé n'a pas été exercé pour autant — sans conséquence, la ligne < cap partout.

## 14/12/2026 — `999-735` (hack-6.18) : `mq_bulk_ahead` réécrit sur notre lignée — commité `df67d89cce`
**Source** : `OddBlueDog/openwrt` `milkflint-25.12`, `588f319843` (sous-commits `66b19601a502`,
`3f182e184547`, `9eae312e8215` : `mq_bulk_ahead`, `mq_bulk_split`, ACK shortcuts, etc.). Le
variant MilkFlint s'appuie sur le réwork `cake_mq` de MilkFlint (`mq_sparse`, `cake_mq_ewma`,
`cake_mq_share`, `cake_mq_bid`, `cake_mq_rescale_wait`, `CAKE_MQ_UNIT`, `mq_seen_tins`),
**absent** de notre lignée (`tin_share`, `tin_cap`, `rebalance`, `flow_weight`,
`active_window_ns`). Portage direct impossible ; le contrat est **réécrit** sur nos primitives.
**Fichier** : `target/linux/generic/hack-6.18/999-735-net-sched-sch_cake-cake_mq-let-small-Voice-and-Video-packets-pass-a-Bulk-hold.patch`
(269 lignes de diff, 9 hunks ; rejeu sur `s733`+`999-734` reconstitué : **0 offset / 0 fuzz**).
- **Ce que fait `mq_bulk_ahead`** (paramètre module `mq_bulk_ahead`, défaut **on**, comme
  amont) : en `cake_mq` (`is_shared` + `rate_ns`), sous attente du shaper (`time_next_packet >
  now`), un petit paquet isolé Voice ou Video (flot `new_flows` avec un seul skb de tête,
  non-GSO, `qdisc_pkt_len` **et** `adjusted_len` ≤ 512 o, `deficit > 0`, 8 flots examinés)
  passe l'attente Bulk. Il reste chargé au débit de son tin, aux **deux horloges** du shaper
  (`cake_advance_shaper`), à son flot ; le budget anticipé le borne : (a) au plus une trame
  Ethernet (`1514` o) de dette sur l'attente Bulk d'origine (`mq_bulk_due`, figée pendant les
  envois anticipés) ; (b) entre deux attentes, **quart** du débit partagé entre les
  `real_num_tx_queues` files TX, rafale d'une trame par file (`mq_bulk_next`). Les deux tins
  prioritaires partagent ce budget.
- **Adaptation à NOS tins** (layout cake standard, vérifié dans `diffserv4[]`/`diffserv3[]`
  et `cake_config_diffserv4/3`) : `0` = **Best Effort** (DF, débit plein), `1` = Bulk
  (LE/CS1, `rate>>4`), `2` = Streaming/Video en diffserv4 (`rate>>1`) ou Latence en diffserv3
  (`rate>>2`), `3` = Latency/Voice en diffserv4 (`rate>>2`). La boucle parcourt
  `tin_cnt - 1` → `2` (le plus prioritaire d'abord), **jamais 0 ni 1** ; saute un tin à
  `tin_rate_ns == 0` ; `bypass = held` (pendant la tenue Bulk d'origine, regarde au-delà d'un
  flux actif/gros/GSO) ; aucun envoi anticipé si le shaper d'instance est au débit plein
  (`cake_mq_shaper_is_full`, même encodage que `cake_mq_set_shaper_rate`) ; `b->time_next_packet`
  ramené à `now` avant l'envoi ; `ahead`/`ahead_flow` réinitialisés à `begin:` ;
  `mq_bulk_due`/`mq_bulk_next` effacés aussi dans `cake_reconfigure` ; budget
  `(rate>>2)/txqs` (refus si nul), durées sans le `+ rate - 1` débordant ;
  `cake_mq_queue_count()` au lieu de `real_num_tx_queues` brut.
  ⚠️ **Contre-expertise 14/12 avant commit** : la 1re version avait un **P0** (layout de tins
  inversé : BE admis, Voice/Video ratés) et un **P1** (`bypass` manquant) — corrigés ;
  rejeu `s733`+`999-734` : 9 hunks, **0 offset / 0 fuzz**.
- **`mq_bulk_split` : OMIS — sans objet sur notre lignée.** Il corrige deux effets du
  `mq_bulk_share` de MilkFlint sur une pondération inter-files (seuil Bulk et poids sparse
  « hôte »), qui n'existent pas ici. Notre pondération (`cake_mq_bulk_flows` + `flow_weight`)
  somme le compte de flots Bulk de **chaque sous-cake** ; un 5-tuple peut être haché par la NIC
  sur plusieurs files TX et apparaître dans plusieurs sous-cakes, mais aucune formule ne compte
  un flot deux fois (formulation dans l'en-tête du patch).
- **Divergence déclarée** : notre lignée n'a pas `priority_wake` (MilkFlint `90d08c25166c`) ⇒
  un réveil qui repose sur le watchdog peut être retardé de `wake_slack_us` (~300 µs).
- **KUnit** omis (pas de suite KUnit pour cake dans cet arbre).
- **Témoin** (à énoncer avant commit) : `mq_bulk_ahead` param présent (`/sys/module/sch_cake/
  parameters/mq_bulk_ahead` = `Y`) et, sous attente Bulk avec un ping/VoIP EF ≤ 512 o, sortie
  anticipée sans avancer `mq_bulk_due` (observable via `tc -s` + latence EF sous charge Bulk).
- **État** : commité `df67d89cce` (14/12), poussé, CI `49305409817` **success**, **flashé
  `r43312-df67d89cce`** ; relevé au boot (up 2 min, 14/12 18:33) : param `mq_bulk_ahead=Y`,
  `dscp_restore=N`, root `cake_mq` 850Mbit `diffserv4 dual-srchost nat nowash ack-filter
  split-gso rtt 10ms noatm overhead 14 mpu 64 memlimit 32Mb`, `dscp` live (qosmark 6 règles,
  gate `1/0/1/-/-/1/128`, 4 `flow add @ft` avec `ct mark & 0x80 == 0`, `dscp_learn=N`).
  Témoin fonctionnel du passage anticipé Voice/Video (EF sous charge Bulk) : **pas encore
  exercé**. L'onglet DSCP LuCI est commité à part (`1dccff5a21`, `qos-mt6000.sh dscp`, tests 249/0).

## 14/12/2026 soir — `999-736` (hack-6.18) : restauration DSCP en descente côté netfilter — commité `205b38f21c`
**Constat** : en SFO le forwardé descendant n'atteint pas `ifb4eth1` (même hors flowtable :
`.230/.233` `mark=128` non `[OFFLOAD]`, compteurs `ifb4eth1` = contrôle ~61 o/pkt) ⇒
`dscp_restore` de sch_cake sans site. **Voie retenue** (étude 2/3) : restaurer dans les deux
sites où `953` apprend déjà — `nf_confirm()` POST_ROUTING (chemin lent) et
`nf_flow_offload_forward()`/`nf_flow_offload_ipv6_forward()` (fast-path) — direction reply,
depuis `ct->dscp[IP_CT_DIR_ORIGINAL]`, via `ipv4_change_dsfield()`/`ipv6_change_dsfield()`
(`INET_ECN_MASK`, ECN conservé) ; ICMP related et bridge sautés ; paramètre
`dscp_restore_nf` (nf_conntrack, défaut off, static key) + `dscp_learn` requis.
**Patch** : `999-736-netfilter-restore-the-peer-DSCP-on-forwarded-replies.patch`, 4 fichiers,
9 hunks ; rejeu sur 6.18.66 + pending 675-15/708/717/719-02 + 953/954/955 : **0 offset / 0
fuzz**. Commit `205b38f21c` (14/12), non compilé ; témoin après flash : réponse LAN en EF + UP6/AC_VO.
**Corrections contre-expertise (14/12 soir, dans le commit amendé `205b38f21c`)** : `953` pose un
bit de validité `NF_CT_DSCP_LEARNED=0x80` dans `ct->dscp[]` (`nf_ct_get_peer_dscp` masque
`0x3f`) ⇒ `999-736` ne réécrit plus à 0 un original jamais appris ; `nf_ct_dscp_reply` saute
`IPS_DST_NAT_BIT` (port-forward/hairpin) ; restauration lente déplacée dans un hook
`POST_ROUTING` dédié à `NF_IP_PRI_MANGLE - 20` (le mangle postrouting des replies prime,
`nf_confirm` ne fait que apprendre) ; `CHECKSUM_COMPLETE` IPv6 ajusté, `skb->priority` IPv4
lent recalculé (`rt_tos2priority` si `IPSKB_FORWARDED` + `ip_fwd_update_priority`), écriture
sautée si DSCP déjà égal, garde static key au fast-path ; limite bridge slow documentée
(`br_netfilter`) ; `Limits:` + `Signed-off-by` dans l'en-tête.
Alternative écartée pour « tous les flux » : `ctinfo dscp` egress + exclusion ft par hôte
(chemin lent seul ; `act_ctinfo` exige `skb->_nfct`, que 955 ne pose pas sur les downloads
IPv4/6 déchargés).

## 14/12/2026 — onglet « DSCP » LuCI (`1dccff5a21`) + contre-expertise
`qos-mt6000.sh dscp` = vue **lecture seule** : table `inet qosmark`, options fw4
`flow_offloading{,_hw,_bulk,_bulk_bytes,_bulk_avgpkt,_dscp0,_ctmark}` (lues via `uci -q get`),
règles `flow add @ft` de la chaine `inet fw4 forward`, paramètres noyau `dscp_learn`
(nf_conntrack) / `dscp_restore` (sch_cake) ; `nft` introuvable ⇒ « (nft indisponible) ».
Onglet LuCI `DSCP` (DummyValue+rawhtml, `escHtml` partagé). README du paquet à jour (249 tests).
**Contre-expertise 14/12** : ACL rpcd déjà en place (`exec` du script), noms fw4/UCI et sysfs
conformes à `004`/`953`/`999-733`, lecture seule vérifiée (faux `nft`/`uci` journalisent, md5
des fichiers lus comparés), 249/0 en `sh` et `busybox ash`. Rollback : `git revert 1dccff5a21`.
**Évolution 14/12 (commit `f02cbdb2a2`, CI `49350533248`)** : formulaire « Flowtable gate (fw4) » (`form.Map('firewall')`,
`TypedSection defaults`) éditant `flow_offloading`, `_hw`, `_bulk`, `_bulk_bytes`,
`_bulk_avgpkt`, `_dscp0`, `_ctmark` ; ACL rpcd élargie à `firewall` (read+write uci) ; Save &
Apply commit `/etc/config/firewall` puis le trigger procd de l'init `firewall` recharge fw4.
**14/12 soir (commit `dfb47f4235`, poussé)** : onglet DSCP passe en **lecture + écriture** pour les paramètres
noyau des patchs `953`/`999-733`/`999-736` — options UCI `global.dscp_learn`,
`global.dscp_restore`, `global.dscp_restore_nf` (cases LuCI), appliquées par
`qos-mt6000.sh start`/reload aux sysfs correspondants (validation 0/1, option vide = rien,
paramètre absent ignoré — `dscp_restore_nf` avant flash) ; `dscp` affiche live + UCI ; tests
302/0. Persistance reboot : poser les options UCI puis retirer le bloc `rc.local` du 14/12
sur le routeur (sinon il écrase à `1`) ; options par défaut dans le fichier livré
`files/etc/config/qos-mt6000` (1/1/0). Contre-expertise 14/12 : `check` dry-run étendu à
`enabled=0` et aux paramètres absents/non inscriptibles, échec d'écriture = `start` rc 1,
`stats` compare live vs UCI (`problems`), valeurs UCI liste jointes par espace.
**Flashé `r43313-f02cbdb2a2` (14/12 22:44, CI `49350533248` success)** : seul le formulaire gate
LuCI est dans l'image ; post-flash vérifié : `dscp_learn/restore=Y` (rc.local), gate
`1/0/1/-/-/1/128` + 4 `flow add @ft`, `cake_mq` nowash, `dscp_restore_nf` absent. `999-736`
(`205b38f21c`) + cases DSCP LuCI (`dfb47f4235`) non flashés (CI `49399847436`).
**Flashé `r43315-dfb47f4235` (15/12, CI `49399847436` success)** : `dscp_restore_nf` présent
(défaut N) ; options UCI `dscp_learn=1`, `dscp_restore=1`, `dscp_restore_nf=0` posées ; bloc
`rc.local` l.164-169 retiré ; appliqué par le service (`reload`, aller-retour N→Y→N testé) ;
`dscp_restore_nf` ARMÉ à 1 le 15/12 (UCI 1, live Y).


## 16/12/2026 — port MilkFlint 990-17 : `999-9940` `rx_dim_per_ring` (+ correction `999-9938`)

**Commits** : `04ed933c90` (correction `999-9938`), `23ac5d8b64` (noyau `999-9940`),
`87a4d2bfca` (paquet qos-mt6000 + LuCI), poussés ; CI **`49705488822`** lancée (verdict à
relever). Non flashé.

| Patch | Contenu | Provenance |
|---|---|---|
| **`999-9940`** (nouveau, mediatek) | `rx_dim_per_ring` : un Net DIM par anneau RX, chaque anneau échantillonne ses seuls compteurs et n'écrit que son registre de délai (`lro_rx1_dly_int + (ring_no-1)*4` ; anneau 0 aussi la moitié RX de QDMA) ; bascule dynamique via `rx_dim_gen`/`rx_dim_ring_regs` ; off = comportement antérieur | OddBlueDog `990-17` (milkflint-25.12) |
| **`999-9938`** (corrigé) | `mtk_handle_irq_rx()` comptait `rx_events` **deux fois** (ancien `eth->rx_events++` laissé avant la garde `IRQ_NONE` + `WRITE_ONCE` après) ⇒ cycle DIM de 64 clos en ~32 IRQ ; seul l'incrément après la garde reste | bug introduit au portage du 12/12 |

**Adaptations au fork** (6.18.66) : `qdma_tx_dim` (999-2731) et le plafond `rx_dim_max_us`
(999-9937, désormais appliqué au DIM qui écrit) isolés dans `mtk_dim_rx_val()` /
`mtk_dim_rx_qdma()` ; le pin ethtool `rx_coalesce_static` (999-9935) bloque aussi le DIM d'un
anneau ; `net_dim()` 6.18 prend un pointeur (vers le `struct dim` de l'anneau) ; helpers placés
avant `mtk_poll_rx()` ; `mtk_stop()` annule les 4 `rx_dim.work` ; probe initialise les 4 DIM.
`No upstream equivalent` (l'amont n'a qu'un DIM pour tous les anneaux).

**Paquet `qos-mt6000` + LuCI** : option UCI `rx_dim_per_ring` (0/1, défaut `0`, conffile
préservé au flash ; fichier existant sans la clé = défaut 0), écrite après le qdisc dans
`/sys/module/mtk_eth/parameters/rx_dim_per_ring` ; `check`/`status`/`stats` (config + live) et
`problems` ; LuCI onglet *Root qdisc* : « **QDMA RX moderation** » + ligne d'état. Garde dans
`validate` : `1` sans paramètre noyau est refusé par `check` ET `start` avant de toucher au
qdisc (appliquée aussi à `qdma_tx_dim`) ; `0` sans paramètre = no-op silencieux. `stop` ne
remet pas les `*_dim` à 0 (réglages d'interface, pas un armement du qdisc). Tests 330/0
(`test-qosmark.sh` 188/0 ; README corrigé 330 et 188).

**Contre-expertise 2 axes (16/12)** : axe A — aucun P0 ; a trouvé le double incrément `999-9938`
(corrigé, ancres `999-9940` réalignées de -1 ligne) et deux courses bénignes documentées
(`rx_dim_ring_regs` lu sans `dim_lock`, `dim->state` de `mtk_dim_rx_apply`) ; axe B — aucun P0 ;
P1 = `check` validait `1` sans paramètre alors que `start` échouait après le qdisc (corrigé par
la garde `validate`). P2 laissés : libellé LuCI « QDMA RX moderation » (nom demandé par
Christophe, alors que le paramètre gouverne les anneaux RX du PDMA), titre `status` « clamp
(sch_cake) », `ethtool -C rx-adaptive on` n'incrémente pas `rx_dim_gen` (momentané).
Rejeu complet séquentiel sur 6.18.66 vierge : **762 patchs, 0 échec**, `999-9938` et `999-9940`
à **0 offset / 0 fuzz**.

**Limites** : `1` n'agit que sur un SoC avec `MTK_RSS` et un registre de délai par anneau
(MT7986) ; ailleurs il s'écrit sans effet. RSS répartit dès le probe dans ce fork ⇒ en mode
par anneau la moitié RX de QDMA suit le trafic de l'anneau 0 (LAN + sa part WAN), pas le total.
`rx_dim_max_us` plafonne chaque DIM. `mtk_hw_init()`/reset passent par `mtk_dim_rx()` qui
incrémente `rx_dim_gen` ⇒ resynchronisation des anneaux au poll suivant.

**Témoin** : `/sys/module/mtk_eth/parameters/rx_dim_per_ring` = `Y` ; sous RSS chargé, les
registres `lro_rx1_dly_int + n` (PDMA) suivent leur propre anneau, là où `N` les met tous à la
valeur de l'anneau le plus chargé — observer `ethtool -c eth1` (9935) ou les compteurs DIM par
anneau (9938). **Rollback** : option UCI `rx_dim_per_ring='0'` + reload (ou `git revert
87a4d2bfca 23ac5d8b64`, et `04ed933c90` si le comptage double est à rétablir).


## 16/12/2026 — veille PR #24038 (bridge flow offload) rebased `65af4a6c58` : rien à porter, 2 alignements

PR openwrt/openwrt#24038 (chbgdn, « generic: add nft_flow_offload bridge offload »), force-push
16/12 00:57–01:37 UTC sur **6.18.67** (10 commits, toujours ouverte, non fusionnée). Analyse
`orchestrator` → `openwrt-filogic` (lecture seule), comparée à l'arbre et au live documenté.

- **`675-01…14`** : code identique aux nôtres (seuls en-têtes `From:`/`Based-on` et ancres
  6.18.67 diffèrent) ; refresh des ancres à reprendre au prochain bump noyau.
- **`675-15` absent du PR** : c'est lui qui refuse le HFO bridge (`-EOPNOTSUPP`), vérifie
  l'identité MAC en logiciel, refuse NAT/multi-encap et restaure le tag 802.1Q — les bugs
  remontés par les testeurs W1700K/Airoha (5-tuple traversant le bridge deux fois, tag VLAN
  perdu, pertes). À **conserver** impérativement. Le PR laisserait le HFO bridge activable
  sans garantie L2 ; sur MT7986 `nf_flow_rule_match()` n'émet jamais `ETH_ADDRS` et
  `mtk_flow_offload_replace()` ne prend `MTK_PPE_PKT_TYPE_BRIDGE` que si `addr_type == 0`
  (jamais produit par nft) ⇒ FOE en HNAPT 5-tuple seulement (déduit du source, non mesuré).
- **firewall4** : nos `002`/`003` = commits `c32ffe5ce8`/`bb974b2ee7` ; la version PR fait suivre
  le bridge à `flow_offloading`/`flow_offloading_hw` tandis que notre `003` garde les options
  indépendantes `bridge_flow_offloading*` (live 1/0 = même datapath aujourd'hui). À
  réadapter seulement si le PR fusionne. Bump firewall4 `3722eadc` (2026-11-08) : `002/003/004`
  passent, mais **`001` fullcone casse** (3 hunks) ⇒ rebaser `001` d'abord, pas lié au bridge ;
  apporte ports WDS `.sta*` et `related_l3devs`.
- **HFO bridge (`bridge_flow_offloading_hw='1'`)** : ⛔ ne pas activer (bénéfice nul sur
  MT7986 où le PPE lie déjà le L2, risques boucle/pertes/tag VLAN). **`bridger`** : ne pas
  le retirer au profit de `fb` (effet NUL mesuré le 27/09 : `fb` 0 octet, PPE fait le L2).
- **`nf_reset_ct`** dans `675-02` : déjà présent chez nous (contexte). **`xt_FLOWOFFLOAD`
  `DEV_PATH_BR_VLAN_KEEP_HW`** : sans objet tant que `kmod-ipt-offload` n'est pas embarqué —
  **aligné par acquis** dans `hack-6.18/650` (16/12, `case DEV_PATH_BR_VLAN_KEEP_HW: break;`
  après `KEEP`, hunk `+1,736`) ; DRY-RUN complet 762 patchs, 0 échec.
- **`target.mk` filogic** (16/12) : retrait de `kmod-nf-conntrack-bridge`, doublon de
  `kmod-nft-bridge` (`include/netfilter.mk:303` affecte `nf_conntrack_bridge` à `NFT_BRIDGE`) —
  alignement PR `f279f8b598`.
- **Piste de fond (recherche, non ouverte)** : faire émettre à `nf_flow_rule_bridge()` une clé
  L2 (`addr_type=0` + `FLOW_DISSECTOR_KEY_ETH_ADDRS` + VLAN) pour que `mtk_flow_offload_replace()`
  accepte `MTK_PPE_PKT_TYPE_BRIDGE` — seul HFO bridge sûr sur MT7986 ; effort élevé.
- Témoins routeur (SSH sur autorisation) : `nft list flowtables`, `nft list flowtable bridge
  fw4 fb` (bytes actuellement 0), `bpftool prog show` (2 progs bridger), `apk info -L
  kmod-nft-bridge | grep nf_conntrack_bridge`. Hypothèses non mesurées : ordre tc ingress
  bridger avant netfilter ingress expliquant le 0 octet ; chemin XDP/hairpin sans bridger.

**Flashé `r43325-a70b27f4ed` (16/12, CI `49714573169` success, 4 h 50)** : `999-9940` +
`999-9938` corrigé + option LuCI « QDMA RX moderation » + alignements PR #24038 (`a70b27f4ed`).
Post-flash : `rx_dim_per_ring=N`, `rx_dim_max_us=40`, `qdma_tx_dim=Y` ; LuCI neuf ; `stats`
`rx_dim_per_ring:0` / `live:0` / `problems:[]`. ⚠️ **Piège corrigé le même jour** : le script
`qos-mt6000.sh` live était resté celui du 15/12 (sans `rx_dim_per_ring`) car
`/etc/sysupgrade.conf` le listait (l.86) ⇒ restauré depuis l'overlay, masquant `/rom` (pourtant
neuf). Entrées scripts du paquet retirées du `sysupgrade.conf` (`qos-mt6000.sh`, `qosmark.sh`),
fichier restauré depuis `/rom`, `problems:[]` ; backup `~/retrait-sysupgrade-conf-20261216/`.

**`999-9941` debugfs `rx_delay` (lecture seule, 16/12)** — `77508b9f26` puis corrigé
`e221139fe4` après contre-expertise : `From:`/`Signed-off-by:` khristophe972-glitch (et non
OddBlueDog), création du nœud gardée par `MTK_RSS && RX_DESC_OFS(eth, 1) == sizeof(struct
mtk_rx_dma)` (même porte que `mtk_rx_dim_per_ring()` ; sans ça MT7987/7988 exposeraient le
mauvais registre ring 0), commentaire QDMA (`delay_irq` brut, moitié choisie par `qdma_tx_dim`).
Contenu : `/sys/kernel/debug/mtk_rss/rx_delay` (0400) = `rx_dim_per_ring`, `rx_dim_gen`,
`rx_dim_ring_regs`, `qdma.delay_irq`, `ringN` (en, ptime en pas de 20 µs, pint) des 5 registres
de délai RX lus sous `dim_lock`. Aucun effet datapath. DRY-RUN complet 763 patchs, 0 échec
(`999-9940`/`999-9941` 0 offset/0 fuzz ; 87 offsets préexistants). Témoin attendu au flash :
lecture de `/sys/kernel/debug/mtk_rss/rx_delay` avec `rx_dim_per_ring=1`. CI initiale
`49813472612` annulée ; nouvelle CI `49815347764` sur `e221139fe4`.

**Flashé `r43327-e221139fe4` (16/12, CI `49815347764`)** : `r43325` + `999-9941` corrigé.
Vérifié live (uptime 2 min) : `rx_dim_per_ring=Y` (UCI `1`, persisté), `rx_dim_max_us=40`,
`qdma_tx_dim=Y` ; `/sys/kernel/debug/mtk_rss/rx_delay` présent (0400) et lisible :
`rx_dim_per_ring=1 rx_dim_gen=1 rx_dim_ring_regs=1`, `qdma.delay_irq=0xff01ff02`,
`ring0=0xff01ff02` (en=1, ptime 40 µs, pint=127), `ring1=0x0000ff02` (40 µs), `ring2/3=0x0000ff01`
(20 µs) — preuve que les anneaux sont pilotés séparément. `stats` : `problems:[]`, root `cake_mq`
850 et `ifb4eth1` 2500 intacts ; `ecn` keep/keep ; `upnpd` enabled=0/use_stun=1 ; `nload` présent
et dans `persistent-packages.list` ; `sysupgrade.conf` sans entrée de fichier paquet ; dmesg sans
erreur. Witness `999-9941` : ✅ exercé.

## 🆕 17/12/2026 — portage PR openwrt#27552 (`646`) + bump `bridger` 2026-11-22

**`target/linux/generic/pending-6.18/646-net-bridge-treat-NTF_USE-as-a-learned-frame.patch`**
— commit **`1d109f9907`** (NON flashé, NON poussé au 17/12). Provenance : openwrt/openwrt
**PR #27552** (ouverte, non fusionnée, **pas envoyée à netdev**), auteur Andrea Pesaresi,
copie exacte depuis `pesa1234/openwrt` commit `8aad81ef47` (branche next-r5.0.0.rss.sfo-sqm.mtk).
Motif : bridger rafraîchit ses FDB avec `RTM_NEWNEIGH+NTF_USE` ; le marqueur
`BR_FDB_ADDED_BY_USER` empêchait `br_switchdev_fdb_notifies()` de notifier DSA ⇒ MT7531 gardait
un client Wi-Fi revenu d'un AP derrière lan1 jusqu'à ~5 min (témoin pesa : 2,8 s après, ping
~4 min, RxFiltering lan1 +204 → +0 / 200 pings). Changement : `br_fdb_update(..., 0)` + hors VLAN
filtering un NTF_USE sans vid ne rafraîchit que VID 0 (n'ajoute plus une entrée par VLAN).
Dry-run sur arbre 6.18.66 entièrement patché : **0 offset / 0 fuzz** ; aucun autre patch generic
ne touche `br_fdb.c`. Contre-expertise `@orchestrator` 17/12 : **APPLIQUER**, 0 P0 / 0 P1 ;
P2 : `br_switchdev_fdb_find_port()` renvoie désormais un port pour ces entrées.
Témoin post-flash : entrées FDB de bridger sans marqueur `user`, client Wi-Fi joignable en
quelques secondes.
**23/12/2026 — révision rafraîchie** sur la tête actuelle du PR #27552 (`bba4be13ef3c`, 22/12,
titre « fix stale switch entries with bridger ») : hunk `br_fdb_add` réécrit — un `NTF_USE`
sans vid rafraîchit l'entrée VID 0 (ou le PVID si VLAN filtering, `-EINVAL` sans PVID) au lieu
d'une entrée par VLAN ; l'ancienne révision divergeait sous VLAN filtering actif. Dry-run `-F0`
sur `br_fdb.c` 6.18.66 : 0 fuzz ; `727-bridge-udp-wifi-fdb` s'applique après (offset +19,
préexistant +9 avant ce changement).

**Bump `bridger`** (commit **`36e0dce529`**, NON flashé) : `package/network/services/bridger/
Makefile` aligné sur openwrt main = `7039432f86` (PR #27318 : 2026-09-18 `2a2d1261d12e` →
2026-11-22 `8c0806b72d3f`, miroir `d46b5b0c…`) + `4ebd95bbb0` (« build the client bridge » :
option `BRIDGER_CLIENT_BRIDGE` défaut y, `+kmod-tun`, `MAT_SUPPORT`, `bridger-mat-bpf.o`).
Feature `client_bridge` inerte ici (aucun wifi-iface `client_bridge`). `build.yml` : preuve
`CONFIG_BRIDGER_CLIENT_BRIDGE=y` après defconfig + commentaire périmé sur `DEFAULT_PACKAGES`
corrigé. Risque résiduel CI : compilation de la révision bridger + `bridger-mat-bpf.c` non
testable localement.

## 🆕 19/12/2026 — onglet Wi-Fi LuCI + `qos-mt6000` Wi-Fi, patch mt76 **`9999-fs`** (`vo_aggr`) — ✅ **commité `dfdcaf3fb4`**, CI `50486898914`

- **`9999-fs-wifi-mt76-connac-add-a-vo_aggr-switch-for-the-voice-queue.patch`** (48 lignes) :
  port du hunk `vo_aggr` de MilkFlint `0091-wifi-mt76-mt7915-send-like-stock-mt76-no-VO-aggregat.patch`
  (OddBlueDog), hunks `ps_sync`/`vow_stock`/`vow_fw_quanta`/`muru_ofdma_ul` non pris (VoW absent
  de notre arbre), KUnit retiré. `mt76_connac_mac.c` : `static bool vo_aggr = true;
  module_param(vo_aggr, bool, 0644);` puis `if (tid >= 6 && !READ_ONCE(vo_aggr)) return;` dans
  `mt76_connac2_tx_check_aggr`. **Défaut `true` = comportement actuel** (notre arbre agrège VO,
  upstream `f67ffb60cd`) ; `0` = stock OpenWrt (ne démarre plus de session BA TID 6/7 pour les
  trames suivantes ; une session en cours reste jusqu'à `tx stop 6`/`tx stop 7` sur `agg_status`,
  que seul `qos-mt6000` envoie). Paramètre : `/sys/module/mt76_connac_lib/parameters/vo_aggr`.
  Sans équivalent amont pour le paramètre de module. Dry-run séquentiel : `9999-fs` 0 offset /
  0 fuzz, trié après `9999-b8`/`9999-cf` (régions disjointes), `check-patch-hunks.py` rc 0.
  Contre-expertise `@orchestrator` : 0 P0, 4 P1 corrigés (deux writes `agg_status` séparés,
  lecture AQL par noms `VO/VI/BE/BK` dans `stats`, valeurs de prod dans la config livrée + §Migration
  README, tests du skip qdma/agg_status/divergences).
- **`qos-mt6000`** (`dfdcaf3fb4`) : options `global.wifi_aql` (default/off/custom + `_low`/`_high`),
  `wifi_aql_threshold` (auto/own/custom + `wifi_aql_threshold_us`, ou nombre), `wifi_fq_limit`/
  `_memory_limit`/`_quantum`, `wifi_airtime_flags`, `wifi_data_tx_count`, `wifi_vo_aggr` ;
  `validate_wifi`/`apply_wifi`/`wifi_check_cmds`, action `wifi` (respecte `enabled`), hotplug
  `/etc/hotplug.d/ieee80211/40-qos-mt6000-wifi` (attente 20 s debugfs puis `qos-mt6000.sh wifi`),
  `stats` JSON `config.wifi`/`live.wifi` + `problems`, table Live LuCI. **phy tenu par
  `qdma-autorate.main.wifi_ac_limits`** (défaut `phy1`) : `apply_wifi` l'écarte du socle AQL et
  `stats` ne le compare pas (qdma-autorate repose son vecteur au tick). LuCI : onglet Wi-Fi,
  option `wifi_ac_limits` dans la section QDMA (regex 4 paires + `low <= high`), défauts
  `data_tx_count 7`, `airtime_flags 3`. Tests `qos-mt6000` : **487/0** (`sh`/dash/busybox ash).
  ⚠️ **Non flashé** : live encore piloté par `rc.local` ; migration après flash (poser l'UCI puis
  commenter `aql_txq_limit`/`aql_threshold`/`data_tx_count`/`airtime_flags`/`aqm` dans `rc.local`)
  → README §Migration, `systeme-routeur.md` §19/12.

## 🆕 29-30/12/2026 — Airoha PR #24038, CVE-2026-157840, veille pesa (mt76 `9999-ft`…`fy`, `vendor_vht`)

### Airoha PR #24038 — `d9049bb542` + `fa4e3bb0e9` (29/12)
- **`d9049bb542`** `airoha: align bridge offload support with openwrt PR #24038` : import des 2 commits Airoha du PR (`383afefd` / `11506ffc`), `kmod-nft-bridge` dans `an7581/target.mk`, adaptation de `915-01-net-netfilter-flowtable-Add-the-capability-to-offloa.patch`.
- **`fa4e3bb0e9`** `airoha: re-anchor 915-01 DSCP offload patch on 6.18.66 stack` : hunks re-ancrés sur la pile 6.18.66 (`@@ -9,6 +9,7 @@`, `@@ -21,6 +22,27 @@`, `@@ -137,6 +159,9 @@`) ; `check-patch-hunks.py` rc 0.
- **Portée : Airoha (AN7581) uniquement, aucun effet GL-MT6000** ; commités/poussés, dans `r43369`. Docs `618dd3e436` (image `r43366-618dd3e436`).

### CVE-2026-157840 — backport `2cecc9f85d` (29-30/12)
- Sujet : erreurs ICMP IPv4 routées vers des sockets IPv6-only (route.c, tcp_ipv4.c, udp.c, mptcp protocol.h/subflow.c). Amont `10d1066aa67c`, stable 6.18 `3def4b95fc3d`, première version 6.18.71 ; notre 6.18.66 ne l'avait pas.
- Patch `target/linux/generic/backport-6.18/947-v7.4-net-ipv4-ignore-ICMP-errors-for-IPv6-sockets-tha.patch` (200 l.) adapté à 6.18.66 (upstream 6.18.71 différait sur tcp/udp). Dry-run fuzz 0 / offset 0, `check-patch-hunks.py` rc 0 ; contre-expertise APPROVED ; commit `2cecc9f85d` poussé, CI `52651000053` `success` → image `r43367-2cecc9f85d` (flashée avant le build mt76 ; ne contient pas les patchs ci-dessous).

### Veille pesa1234 — référence `7e7c8b7a0ca4` (29/12), 5 patchs mt76 + `9999-fy` (30/12)
- Branches revues : `next-r5.0.1.rss.sfo-sqm.mtk` `7e7c8b7a0ca4` (29/12), `next-r5.0.0` `8c4a08e69fcd`, `next-r4.20` `aba2854bda82`, `MT6000_cust_build` `7bf070d0491a` (image usteer seulement). Référence précédente de veille : `9314674d` (12/12).
- **Déjà chez nous / sans objet** : `646` NTF_USE identique (branche PR `bba4be13ef3c`), `721-03` encore nécessaire sur 6.18.66, `0071` encore nécessaire (notre arbre n'a pas `subsys/590`), 0022/1012/9510/9903 absents, `advanced_setup` absent, `dnsmasq` reload sans objet (`73fb6cce` absent), firewall4/feeds/VHT-1024QAM (reverté) sans objet.
- **`9999-ft`** `wifi-mt76-mt7915-report-the-tx-guard-interval-from-the-firmware` (581 l.) — port pesa `9999-42` (`e29873af0f43` + `fe5f1cf45c49`) : demande au firmware (`MCU_EXT_QUERY(GET_TX_STAT)` catégorie `MCU_GET_TX_RATE`) le GI TX (~1 s) pour les stations ayant émis ; retire la lecture WTBL DW7 du `mt7915_mac_sta_poll` réécrit ; coordonne `9999-ae` (short GI VHT) ; ajoute `mt7915_mcu_get_tx_rate()` et la liste `stats_list` par PHY, drainée au full reset. Contre-expertise APPLIQUER (0 P0/P1 ; P2 : timeout MCU 5 s + retry ⇒ jusqu'à 10 s de `dev->mutex` si firmware muet, course résiduelle `stats_add`/reset, `mt76_wcid_ptr` possible, branche v1 MT7915 non exercée ; référence 9999-37→9999-ae corrigée).
- **`9999-fu`** `wifi-mt76-mt7915-send-256-QAM-to-the-2.4-GHz-stations-that-receive-it` (61 l.) — port pesa `9999-46` (`9cd3b66ac749`) : pose `ra->gband_256=1` pour les stations 2,4 GHz dont le MCS map VHT 1SS indique 0-8/0-9. **Volet mac80211 pesa `9999-07` non porté** : notre `subsys/600` + `0000_100` autorisent déjà VHT 2,4 GHz (`vht_supported=true`, MCS map copié) ; son retour anticipé les annulerait. **P1 corrigé** : support ucode `vendor_vht` ajouté dans `package/network/config/wifi-scripts/files-ucode/usr/share/ucode/wifi/hostapd.uc` (`ieee80211ac=1` + `vendor_vht=1` + `vht_capab` en `hw_mode=g`) et schéma `wireless.wifi-device.json` ; actif seulement avec `wireless.<radio>.vendor_vht='1'`. Contre-expertise : APPLIQUER, P1 levé.
- **`9999-fv`** `wifi-mt76-report-the-antenna-mask-as-configured-antennas` (40 l.) — port pesa `9999-51` (`f732ab5285c3`) : `mt76_get_antenna()` renvoie `antenna_mask` (et `chainmask` seulement si `n_radio`), corrige MT7986 DBDC (`Configured Antennas TX 0xf` au lieu de `0xf0`) et le `-EINVAL` de `set antenna`. APPLIQUER, 0 P0/P1.
- **`9999-fw`** `wifi-mt76-mt7915-apply-iBF-only-to-the-PHY-that-asks` (147 l.) — port pesa `9999-45` (`1a00df8ba268`) adapté : `mt7915_set_ibf()` + `ibf_phy_mask` par PHY, debugfs `implicit_txbf` par PHY, `mt7915_mcu_sta_bfer_tlv()` lit le bit du PHY ; hunks `vendor.c` omis (absent de notre arbre). APPLIQUER, 0 P0/P1 ; seul témoin debugfs par PHY.
- **`9999-fx`** `wifi-mt76-mt7915-round-the-noise-floor-to-the-nearest-dBm` (27 l.) — port pesa `9999-50` (`dcc67214e1a8`) : `DIV_ROUND_CLOSEST(sum, n)` dans `mt7915_phy_get_nf()` (cosmétique ±1 dB survey). APPLIQUER, 0 P0/P1.
- **`9999-fy`** `wifi-mt76-connac-start-a-tx-ba-session-from-a-ppdu-tx-s` (102 l., commit `05befc2000`) — 1er lot de la série BA/WED (`f2d639dd821c`) : backport openwrt/mt76 `8ff5a5a13ace` (`mt76_connac2_tx_ba_start()` + appel dans la branche PPDU de `mt76_connac2_mac_fill_txs()` sous `mt76_is_mmio && WED`), partage retry `9999-42` et `vo_aggr` `9999-fs` via refactor de `mt76_connac2_tx_check_aggr()`. Hors lot : reste de 0022 (PPDU TXS hors WED, suppression `msta->jiffies`, signature `fill_txs`) et rework stats `9999-43` (à prévoir). APPLIQUER, 0 P0/P1 ; P2 EAPOL/QoS-Null sans filtre `ETH_P_PAE` (hérité upstream), double appel concurrent, provenance corrigée.
- **Séries laissées :** EDCCA (dépend du framework vendor MTK `1001/1002/1004/…` absent + hostapd `0012/0013` + wifi-scripts EDCCA), ZWDFS/background CAC (`999-005…015`, mac80211 `9999-01/02/08`, mt76 `9999-29/9999-30/1011` absents), airtime (`9510/9512/9999-03/11/12/13/14/15/16/31/48` + mac80211 `508` `DEFERRED_AIRTIME_REPORT` absents ; remplace notre polling WTBL), RX3 MT7981 **clos** (MT7981 only, sans objet MT7986).
- **Dépôt** : `ccc4c1de09` (ft..fx + wifi-scripts `vendor_vht`), `05befc2000` (`9999-fy`) ; push `2cecc9f85d..05befc2000`, CI `52674234604` → **`r43369-05befc2000`**.
- **Post-flash `r43369-05befc2000` (30/12)** : `mt7915e.ko` contient `"tx rate query failed (%d), tx GI not reported"` ; `/proc/kallsyms` : `mt7915_mcu_get_tx_rate`, `mt7915_set_ibf` ; `iw phy` phy1 `Configured Antennas TX 0xf RX 0xf` (avant `0xf0`) ; `hostapd.uc` 5 occurrences `vendor_vht`, schéma 1 ; debugfs `implicit_txbf` phy0/phy1 = 0 ; dmesg propre ; QoS (`cake_mq` 790, `ifb4wan` 100G, `ifb4eth1` 2500), AQL (phy0 1500/4000, phy1 1250/4000), banIP, Aether, `qosmark` 42/25, SFO 1/0 conservés.
- **Activation live `vendor_vht` (30/12)** : `wireless.radio0.vendor_vht='1'` (radio0 = `band=2g`, canal 6, HE40) + uci commit + `wifi reload` ; `/var/run/hostapd-phy0.conf` contient `hw_mode=g`, `ieee80211ac=1`, `vendor_vht=1`, `vht_capab=…` ; phy1 5 GHz inchangé ; APs réactivés, station 2,4 GHz reconnectée. Backup `~/retrait-vendor-vht-20261230/wireless.avant` ; `/etc/config/wireless` listé dans `/etc/sysupgrade.conf` l.58. Rollback : `uci set wireless.radio0.vendor_vht='0'` + commit + `wifi reload` ou restaurer l'archive. Doc `systeme-routeur.md` §vendor_vht.

## 🆕 31/12/2026 — CVE-2026-157642 (« Bunkerbuster ») `948-v7.4-netfilter-nf_conntrack_reasm`

- **`948-v7.4-netfilter-nf_conntrack_reasm-do-not-set-transport-header-to.patch`** (103 l.) : backport de `netfilter: nf_conntrack_reasm: do not set transport header to fragment header` (amont `e048a66805d89abb1694a6cdb3353a0ec2322792`, stable 6.18.y `5b1d2f82437906aecf69178af5439055a8e92bfa` / v6.18.69), ré-ancré offset 0 sur 6.18.66 (hunks renumérotés, logique inchangée). Ferme le contournement firewall IPv6 par en-tête d’extension précédant le Fragment Header (CVE-2026-157642, « Bunkerbuster » ; à ne pas confondre avec `947`/CVE-2026-157840).
- Dry-run `patch -F0` + `git apply --check` rc 0 offset 0 ; `check-patch-hunks.py` rc 0. Contre-expertise APPLIQUER (0 P0/P1 ; P2 : hash stable corrigé vers `5b1d2f82`, commit voisin `2de216ea` limite d’en-têtes d’extension non inclus car indépendant). Commit **`a36f52d338`**, push, CI **`52869682733`** `success` 31/12 03:54Z, **flashé `r43370-a36f52d338`** (vérifié 31/12 05:01, noyau 6.18.66). ⚠️ dmesg boot : warning `eth1 received packet on queue 14, but number of RX queues is 4` (`get_rps_cpu` via `ifb_xmit`), sans impact apparent (RPS/ifb existant).
