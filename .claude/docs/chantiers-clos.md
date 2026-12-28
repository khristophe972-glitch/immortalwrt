# Journal — firmwares flashés, chantiers clos et veilles terminées

> Extrait thématique de CLAUDE.md — restructuration du 2026-09-10 (fichier allégé de 71 312 c à 9 258 c).

> Référence historique COMPLÈTE : `resume_session_gl-mt6000.txt` (racine du repo).

---

## 🆕 04/12/2026 — série shaper `sch_cake` `999-725` → `999-727` : flashée `r43123-dd7765784d`, A/B du slack mesuré

Trois patches noyau indépendants, tirés de MilkFlint/OddBlueDog `760-01` puis réduits et adaptés à
notre arbre (détail du catalogue : `patches-fork.md` §04/12) : `a7e99e50f2` **725** (slack du watchdog,
`wake_slack_us`, défaut 300 µs), `68d69d1fe9` **726** (tas de dépassement borné à `tin_cnt*CAKE_QUEUES`
+ correctif `mb = ib` de `cake_heapify`), `dd7765784d` **727** (compteur `pure_acks` par flux, le filtre
ACK ne relit plus toute la file).

### a) Contre-expertise (6 agents) — quatre corrections avant commit
- **727, critique** : `pure_ack` tombe sur `skb->cb[20]`, l'octet de `IPCB->flags` où `ip_forward()`
  pose `IPSKB_FORWARDED` ⇒ tout IPv4 forwardé paraissait ACK pur (compteur u8 sous-débordant,
  patch inerte sur sa cible). Corrigé par `pure_ack = false` **dans `cobalt_set_enqueue_time()`**
  (couvre le chemin simple et chaque segment GSO). Ajout `!iph` défensif.
- **726** : chiffres du message faux d'un facteur 8 (`CAKE_QUEUES` = 1024 ⇒ tas plein 8192, pas 1024 ;
  besteffort 1024, diffserv4 4096) ; + `overflow_timeout = 0` au reconfigure (un changement de
  `tin_mode` pendant une période de drops laissait les tins neufs hors du tas). `mb = ib` prouvé
  par simulation : 129 265 tas invalides / 200 000 → **0**.
- **725** : le cap 2 ms venait du contrôleur de MilkFlint ; remplacé par `READ_ONCE(g_sync_time_ns)`
  (200 µs, notre tick de re-partage) avec plancher `NSEC_PER_USEC` (nœud debugfs mis à 0).
- Les trois « faits observables » ont été réécrits (A/B par deux builds, upload **lancé sur le
  routeur**, `overlimits` comme témoin d'armement).

### b) Flash `r43123-dd7765784d` — témoins
`wake_slack_us = 300` lisible ; root `cake_mq 8001:` intact ; `ifb-local-bypass` `pref 5` re-posé ;
BBRv3 `version:3` ; `ecn_low`. 726/727 sans témoin runtime (pas de knob) — même `.ko`.

### d) 04/12 — réglages `cake_mq` : `tin_share` et `tin_cap` armés, `sync_time_ns` ramené au défaut

Relevé avant : `sync_time_ns=400000`, `active_window_ns=600000`, `active_release=1`, `active_hold=0`,
`tin_share=0`, `tin_hold=8`, `tin_cap=0`, `rebalance=2`, `ewma_shift=2`, `v1_headroom_shift=2`,
`v1_sat_shift=3`, `v2_spare_pct=55`, `flow_weight=1`. **16 TX queues** ; `cake_mq/stats` : `nact`
avec **~16 % des ticks à ≥2 instances** (2 853/1 322/877/436/352/268/328 sur 41 230) — le partage
n'est pas rare. `saturated` 1 729, `overcommit` 3 100, `demand` 8 452 (la v2 travaille).

Modification (demande explicite de Christophe) : `tin_share=1`, `tin_cap=90` (seuils par tin
partagés entre instances ; un tin prioritaire ne dépasse plus 90 % de l'instance — le couple
documenté par Segalmen, sans lui un ping partagé voit 105–217 ms) et `sync_time_ns` **200 000**
(retour au défaut du patch : la réaction du partage redevient 2× plus vive, aucun coût mesuré à
400 µs). Inertes et laissés tels quels : `v1_*` (mode 2), `tin_hold` (lu seulement avec
`tin_share=1`, défaut 8). Pose par `uci` + `/etc/init.d/qos-mt6000 reload` (qdisc replace).
**Rollback** : `/etc/config/qos-mt6000.bak-20261204` (sur le routeur).
**Témoins** : `tin_nact_sum` doit devenir non nul sous charge multi-instance, `tin_capped` compter
les ticks où le plafond s'applique ; `tc qdisc show dev eth1` intact. Nota : `cake_mq` ne voit que
le trafic **local** (forwardé = PPE) ⇒ vérifier sur un upload multi-flux **lancé sur le routeur**.

### c) A/B `wake_slack_us` 0 vs 300 (upload `speedtest-go` sur le routeur, 5 runs/bras)
Débit montant **789,7 vs 805,1 Mbit/s** (2 %, sous la variance 22 %) ; CPU **956 vs 1 027 ticks**
(signe inversé entre les deux séries) ⇒ **aucun écart établi**. Seul signal cohérent :
`overlimits` du root **172 050 vs 75 860** (le paramètre agit) — mécanisme plausible, pas un débit.
Choix : **garder 300** (aucune régression). À 850 Mbit avec des agrégats GSO (~64 Ko), le shaper
tient peu de paquets par réveil : pas de gisement CPU ici.

---

## 🆕 24/11/2026 — `qdma-autorate` en mode wifi : contrôleur AQL sur MT6000

### a) Pourquoi un second mode

Le contrôleur de pesa pilote le filaire : `kmod-qdma-rl` écrit `QTX_SCH`/`tx_sch_rate` du switch,
ePPing mesure sur `eth1`. **Rien de tout cela ne s'applique au Wi-Fi** : le WED n'a **aucun registre
de débit** (`mtk_wed_regs.h`, 815 lignes, pas un champ rate/limit/quota — seuls deux bits
`FIRST_TOKEN_ONLY`), et le PPE aiguille un flux Wi-Fi vers le WDMA (`mtk_foe_entry_set_wdma`, QID 0)
**ou** vers une file DSA (`queue = 3 + dsa_port`), jamais les deux (`goto out` dans
`mtk_flow_set_output_device`).

⇒ Adapter le contrôleur au Wi-Fi = **changer ses deux moitiés** :
`aql_txq_limit` comme actionneur, et `Q depth` par station (µs d'airtime) comme capteur — le seul
endroit où la latence de file de l'AP est exposée en clair.

### b) Ce qui est implémenté (`d178cf6ba1`, `31ed0cec8b`)

- `option target` accepte une **liste** : `wired`, `wifi`, ou `wired wifi` ⇒ une instance procd par
  entrée, nommées `wired`/`wifi`, indépendantes (chemins matériels et états distincts).
- `files/qdma-autorate-aql` : coupe 10 % au-dessus de `wifi_target_us`, remonte 10 % sous la moitié,
  borné par un plancher (400/1500) et par le **plafond lu au démarrage** (les valeurs de `rc.local`)
  ⇒ un reboot restaure toujours.
- `wifi` seul **démonte d'abord l'état filaire** (rate 0, `rmmod`, `tc qdisc del eth0`) : sans ça,
  basculer de mode laissait le module chargé et cinq qdiscs cake en place.
- `service_stopped` appelle `--restore` en plus du trap du script (kill brutal).

### c) Réglage mesuré

`wifi_target_us` **5000 → 2000** (24/11, « *beaucoup mieux à 2000* »). Justification mesurée : sous
300 Mbit/s la file plafonne à 0,39 ms, sous 650 Mbit/s à 2,6 ms ⇒ **un seuil à 5 ms ne se déclenche
quasiment jamais**, il laisse passer exactement la latence ressentie. ⚠️ Le débit de test était borné
par le générateur (`dd | nc` ≈ 55 Mbit/s par flux), pas par la radio — la valeur 2000 est un
compromis mesuré, pas une loi.

### c-bis) Flash `r43081-629e09d107` (25/11) — les deux moitiés au boot, sans intervention

`kmod-qdma-rl` passe **dans l'image** (`CONFIG_PACKAGE_kmod-qdma-rl=y` + garde, `629e09d107`).
Motif, mesuré sur `r43080` : au **premier boot après un flash**, `99-reinstall-packages` installe le
module à `ifup wan`, donc **APRÈS** `S99qdma-autorate` ⇒ la moitié filaire restait
« kmod-qdma-rl not installed: idle » (journal 08:26) jusqu'à l'installation (10:15), **sans rien
pour la relancer** ; seule la moitié wifi (qui n'a pas besoin du module) montait.

✅ **Vérifié après flash** (uptime 3 min, boot post-flash) : `apk list` = module présent,
`modinfo` le trouve, **`wifi=1 C=1 module=1`**, `capped=1 rate_mbps=2300 writes=668
corrections=0 trips=0`, `cake eth0=5`, AQL `2500/8500`, et le journal de boot ne contient
**plus** de ligne « idle ».

### d) Limite non résolue

La moitié **filaire** reste aveugle : ePPing ne voit pas les flux déchargés (`flows=0` sur un
téléchargement client). Elle agit donc sans retour — cap statique à 900 tant que rien ne remonte
dans la pile. Le mode wifi, lui, mesure ce qu'il régule.

---

## 🆕 23/11/2026 — client 2,4 GHz en boucle d'authentification : BSS SAE seul

### Symptôme

`phy0-ap0` : un client **`80:64:7c:3f:43:81`** s'authentifie toutes les ~10 s, indéfiniment.
Aucun bail DHCP, aucune entrée ARP, **absent du `station dump`** ⇒ il n'atteint jamais l'état
associé. Log type :

```
STA 80:64:7c:3f:43:81 IEEE 802.11: authenticated
STA 80:64:7c:3f:43:81 IEEE 802.11: Station tried to associate before authentication (aid=0 flags=0x40000a00)
STA 80:64:7c:3f:43:81 IEEE 802.11: deauthenticated due to local deauth request
```

### Diagnostic

La **2,4 GHz était en `encryption='sae'`** (WPA3 seul) alors que la **5 GHz est en `sae-mixed`**.
Un appareil **WPA2 uniquement** ne peut pas terminer l'échange SAE : il échoue **avant**
l'association, puis recommence. Discriminant décisif : **aucun `4-way handshake failed` ni
`invalid MIC`** dans les logs — un mauvais mot de passe produirait ces lignes, pas
« associate before authentication ». Corroboré après correction par `MFP: no` sur la station :
l'appareil n'annonce pas les PMF, signature d'un client WPA2.

### Correctif appliqué (par Christophe, 23/11)

```
uci set wireless.default_radio0.encryption='sae-mixed'
uci commit wireless
wifi reload radio0
```

**Résultat immédiat** : `associated/authenticated/authorized: yes`, `EAPOL-4WAY-HS-COMPLETED`,
`DHCPACK 192.168.8.231`. Les deux radios sont désormais en mode transition, donc cohérentes.

⚠️ **Compromis assumé** : `sae-mixed` accepte des clients **WPA2-PSK** ⇒ la 2,4 GHz redevient
attaquable comme du WPA2 pour ceux-là. Revenir à `sae` strict est possible, mais cet appareil
retombera en boucle. Config **commitée** ⇒ survit au flash.

📌 **Méthode réutilisable** : une boucle `authenticated` sans bail DHCP se lit en trois points —
présence dans `station dump`, présence d'un bail, et **absence des messages de handshake** (qui
discrimine « SAE impossible » de « mauvais mot de passe »).

---

## 🆕 23/11/2026 — CORRECTIF PESA1234 : largeur de bande de l'AP après un changement de canal

### a) Provenance

Fil OpenWrt « MT6000 custom build… kernel 6.18.x », **post 3289** (pesa1234, 23/11 13:16) :
« *maybe I have found the issue* […] *Can you compile latest next-4.14.1.rss.mtk* ». La branche
s'appelle en réalité **`next-r4.14.1.rss.mtk`** (avec le `r`). ⚠️ **Post 3288 n'est pas un rapport
de bug** (« Thanks, open his thread is more visibile ») ; le rapport d'origine n'était **pas
accessible** (forum : 403 « Crawler is not allowed » sur les pages utilisateur, 429 sur la
recherche). Deux commits d'**Andrea Pesaresi**, 23/11 02:27, tous deux **« not build tested yet »**.

### b) Les deux défauts, vérifiés dans NOS sources

| patch | défaut | preuve chez nous |
|---|---|---|
| `9999-03` → `mac80211/patches/mtk/` | `cfg80211_beacon_dup()` copie la queue du beacon mais **n'assigne jamais** `ht_oper`/`vht_oper`/`he_oper`/`eht_oper` ⇒ `ieee80211_update_ap_bandwidth()` calcule **20 MHz** après un CSA ou un changement de couleur ⇒ **toutes les stations tombent à 20 MHz** | `backports-7.2` `net/mac80211/cfg.c:4270` — la fonction se termine sans toucher ces champs |
| `9999-33` → `mt76/patches/` | après une bascule DFS zéro-attente, les stations émettent à la nouvelle largeur, l'AP garde l'ancienne jusqu'au redémarrage radio | notre `0007` fournit `mt7915_post_channel_switch` — le corps attendu par le patch **y correspond mot pour mot** |

### c) Vérifications avant portage (hunk par hunk)

- `9999-03` : série complète rejouée dans l'ordre du build (**282 patchs**, le nouveau en
  position 127) ⇒ **applique, ne casse aucun patch aval**. L'unique échec (`subsys/950-002`)
  échoue **à l'identique sans le patch** (artefact du harnais).
- `9999-33` : 5 hunks, tous appliquent sur `openwrt/mt76 @0936617d`, avec des **offsets de −141 à
  −295** (patch écrit contre le snapshot mt76 de pesa). Chaque hunk relu : ancre 1
  `mt7915_sta_vow_set_airtime_weight` (l.744), ancre 2 **`mt7915_post_channel_switch`** (l.751,
  corps identique), mcu.c après un `out:`, après `mt7915_mcu_sta_rate_ctrl_tlv`, et le bloc de
  prototypes. **Tous les symboles appelés existent** : `mt7915_mcu_add_rate_ctrl` (5 arguments,
  `mt7915.h:524`), `struct mt7915_vif` a `->phy` (l.186), `mt7915_mcu_bss_rfch_tlv` (l.569),
  `mt7915_mcu_sta_bfer_tlv` (l.1281), **les deux** helpers `__mt76_connac_mcu_alloc_sta_req` et
  `mt76_connac_mcu_alloc_sta_req`.

### d) Portage — `9a4b3d50e7`

Les deux patchs sont **copiés verbatim** (pas ré-ancrés) : leur diff contre l'amont de pesa reste
ainsi significatif, et les offsets sont assumés parce que les contextes ont été vérifiés un par un.
CI `45238833758` lancée — **c'est elle qui tranche la compilation**, les deux étant marqués « not
build tested » en amont.

### e) Résultat : `success`, image `r43074-9a4b3d50e7`, flashée le 23/11

⚠️ Premier run **échoué pour raison d'infrastructure** : `Install dependencies` en échec après
15 min 29 s, `Clone sources` `skipped` ⇒ le code n'avait jamais été lu. **Aucun log téléchargeable**
(0 ligne). Relancé tel quel ⇒ vert en 2 h 57.

**Preuves que `9999-33` est dans l'image** (deux témoins indépendants, relevés sur le routeur) :
- `strings /lib/modules/6.18.56/mt7915e.ko | grep -c "failed to update the bandwidth"` = **1**
  (le message ajouté par le patch) ;
- `grep -c mt7915_mcu_update_bss_rfch /proc/kallsyms` = **1** (la fonction non statique ajoutée est
  chargée).

`9999-03` (mac80211) **n'a pas de témoin d'exécution** : la fonction ajoutée est `static`, donc ni
chaîne ni symbole. Sa présence ne se prouve que par l'étape « Prepare sources and patches » passée
et la compilation réussie. Le dire plutôt que de faire semblant.

🔎 **Le correctif n'est PAS exerçable sur la config actuelle** (23/11). `zero_wait_dfs='1'` posé sur
radio1 puis `wifi down/up radio1` : l'AP repart **directement en 160 MHz** sur le canal 116, sans
phase à 80, et **aucun `CSA`** dans les logs. Raison : le 116 est **DFS lui-même**, donc hostapd
attend le CAC du primaire et démarre à la largeur finale. La bascule 80→160 n'existe que si le
**primaire est non-DFS** (36/40/44/48) et que la largeur 160 déborde sur 52-64 — c'est le cas
d'`alex.ntrn` (canal 36), pas le nôtre.
État relevé, sans asymétrie : `f8:ac…` tx **160** MHz / rx 160 ; `ca:ab…` tx 80 / rx 80.
Test du canal 36 **proposé puis écarté par Christophe** (« s'en tenir là »). ⚠️ `zero_wait_dfs='1'`
reste posé dans l'uci — à retirer ou à assumer explicitement.

📌 **Corroboration indépendante** : le rapport d'`alex.ntrn` (fil OpenWrt, 1 jour) décrit **mot pour
mot** le cas de `397437da3a` — MT7986, `zero_wait_dfs '1'`, HE160 sur le canal 36, bascule 80→160,
AP bloqué à 80 MHz (`tx bitrate 648-1201 MBit/s`), stations à 160, jusqu'au redémarrage radio. Il
était en `r4.14.0`, donc sans le correctif.

---

## 🆕 22/11/2026 — VEILLE `mt7986-qdma-autorate` (phase 1) + MESURE du cap QDMA sur les flux offloadés

### a) Le projet, en une phrase

`mindwolf80/mt7986-qdma-autorate` (GPL-2.0, HEAD `47fd09adc5`, 22 fichiers, 70 Ko) : shaping
**descendant** matériel pour le GL-MT6000. Un module noyau (`kmod-qdma-rl`) écrit les registres
QDMA de la puce pour plafonner les files TX des ports LAN ; un contrôleur (`qdma-autorate`) mesure
le RTT passif par **ePPing en tcx sur `eth1`** et ajuste ce plafond. Cible d'origine : OpenWrt
25.12.6 / **Linux 6.12.112**, ligne 300/30 DOCSIS.

### b) Vérifications sur notre arbre (6.18.56)

| point | résultat | preuve |
|---|---|---|
| offsets QDMA | **identiques** | `mt7986_reg_map` : `qtx_sch = 0x4404`, `tx_sch_rate = 0x4798` ; `MTK_QTX_OFFSET 0x10`, `MTK_QDMA_NUM_QUEUES 16` |
| champs `QTX_SCH` | **bit-exact** | `mtk_eth_soc.h` : `TX_SEL_V2 GENMASK(31,30)`, `MAX_RATE_WEIGHT 15:12`, `EN BIT(11)`, `MAN 10:4`, `EXP 3:0` |
| registre de page `0x45f0` | 🔴 **inexistant en 6.18.56** | `grep 0x45f` sur `mtk_eth_soc.{c,h}` = 0 ⇒ voir `page_ok()` ci-dessous |
| API noyau du module | toutes présentes | `of_iomap` (`of_address.h:65`), `strreplace` (`string.h:285`), `sysfs_emit_at`, `rtnl_lock` |
| API libbpf du contrôleur | toutes couvertes | `libbpf 1.8.0` ; `bpf_link_create(BPF_TCX_*)`, `bpf_object__*`, `bpf_map__set_initial_value` (≥1.2) |
| chaîne BPF | disponible | `tools/llvm-bpf` **22.1.3**, `include/bpf.mk`, `elfutils 0.196`, `zlib 2.3.3` |
| patchs noyau à porter | **aucun** | le module mappe la région de registres, il ne modifie pas `mtk_eth_soc.c` ⇒ **zéro dette d'ancrage** |

⚠️ **Deux écarts avec le cadrage de la mission** (à ne pas reconduire) : le Makefile compile
**avec `-g`** (mais `-DPPING_NO_CORE`, donc pas de CO-RE ni de BTF kernel), et l'objet BPF est
installé dans **`/usr/lib/qdma-autorate/`**, pas `/etc/bpf/`.

### c) 🔴 MESURE — le cap QDMA gouverne AUSSI les flux offloadés en PPE

Faite sur le routeur le 22/11, en lecture/écriture limitée au node `qdma_tx_rate` (déjà dans
l'image), avec chien de garde (`sleep 60; cap=0`) et levée inconditionnelle.

| phase | `lan2` (file 3) | compteur du flux PPE `.101` |
|---|---:|---|
| avant | 2 601 kbit/s | `packets=15512` |
| **cap file 3 = 1 Mbit/s** | **750 kbit/s** | `packets=16016` (**+504 en 8 s**) |
| après levée | 3 613 kbit/s | — |

Le débit chute sous le cap **et** le compteur PPE avance au même rythme (504 pkt/8 s ≈ 63 pkt/s
≈ 760 kbit/s) : ce ne sont pas des résidus CPU, **les paquets throttlés sont ceux du flux
offloadé**.

🔴 **Conséquence directe : le commentaire d'en-tête de `999-9926` est FAUX.** Il affirme que « les
flux offloadés PPE ne traversent jamais les files QDMA TX en NETSYSv1/v2 ». Le patch reste juste,
c'est sa justification qui est à réécrire. ⚠️ **PÉRIME (08/12)** : « ce patch n'est pas dans
l'image » — `999-9926` **et** `999-9930` y sont (module `qdma_rl` live, `mtk_mqprio_shaper_*` dans
`/proc/kallsyms`). La correction d'en-tête reste à écrire → `chantier-qos-hardware-wan.md`.

📌 **Mécanisme** : `mtk_flow_set_output_device()` (`mtk_ppe_offload.c:235`) écrit `queue = 3 +
dsa_port` dans l'IB2 (`MTK_FOE_IB2_QID_V2 = GENMASK(6,0)`, `PSE_QOS_V2 = BIT(8)`) — **la même
valeur** que `mtk_select_queue()` (chemin CPU) et que `mtk_set_queue_speed(eth, dp->index + 3)`.
Constaté sur la table live : flux LAN `.100` → `ib2=…0305` (QID 5 = lan5), flux Wi-Fi → QID 0.

### d) Attribution du trafic descendant (2 fenêtres, 90 s et 240 s)

**99,7 % vers un port filaire** (`lan2`), Wi-Fi ≤ 0,5 %, `lan4` ~0,4 %. ⇒ la limite « les files
QDMA ne couvrent pas le Wi-Fi » **ne mord pas** dans ce régime d'usage.

⚠️ **Le bufferbloat descendant reste NON MESURÉ** : trois tentatives de charge (dont 6 flux
parallèles) n'ont jamais dépassé **5 Mbit/s** — source Cloudflare bridée. Latence sous charge
3,08 ms, 0 % perte, soit l'identique du repos. Routeur innocenté : `lan5` en `noqueue`+`clsact`,
`eth0` en `mq`+`fq_codel` par défaut, `dropped 0` sur 495 736 paquets.

### e) Posé dans le fork (étape 1, **non commité**)

`package/kernel/qdma-rl/` et `package/net/qdma-autorate/`, sources à `47fd09adc5`, **une seule
modification de code** : `page_ok()` ne bloque plus sur le registre `0x45f0` (inexistant en 6.18) —
il le lit une fois en `pr_info`. Sans ça le module refusait toute écriture ⇒ inopérant.
Tout le reste est verbatim. Aucun `CONFIG_PACKAGE_` touché, aucun flash.

### f) Arbitrages ouverts (aucun tranché)

1. **`mode=queue` = doublon de `999-9926`** (`qdma_tx_rate`) ; **`mode=scheduler` recouvre
   `999-9930`** (mqprio). Un mécanisme par fonction, pas deux.
2. **Le capteur exige le SFO** (en HFO, les paquets vont au PPE et `tcx` ne les voit pas) ;
   l'**actuateur**, lui, marche dans les deux régimes (§c). SFO = levier réversible.
3. **Wi-Fi hors périmètre** du projet (files QDMA = ports filaires).
4. `enc_test.c` / `ctl_test.c` ne sont pas câblés dans notre CI.
5. ❓ `cake_mq` live affiche **`memlimit 32Mb`** là où ce fichier cite 64 Mb — question posée le
   22/11, **sans réponse** : ne pas « corriger » avant qu'il tranche.

### g) Flash `r43072-71115e39d2` (23/11) — ce que le routeur a appris

CI `45098185456` verte (3 h 02). Le **contrôleur compile** (`llvm-bpf` 22.1.3, `-target bpfel`,
`-DPPING_NO_CORE` → `pping_kern.o` ; lien statique `libbpf`/`libelf`/`libz`), il est **dans
l'image** (`(358/371) Installing qdma-autorate (5.0-r1)`) et **publié**
(`packages/aarch64_cortex-a53/base/qdma-autorate-5.0-r1.apk`).

🔴 **Deux erreurs de ma part, trouvées à la vérification post-flash** :
1. l'`uci-defaults` censé livrer le paquet **dormant n'a jamais joué** — `/etc/config/qdma-autorate`
   existe déjà quand il s'exécute, donc son garde `[ -f ... ] && exit 0` le faisait sortir. Retiré
   en `b1444387eb` ; le paquet est voulu **prêt à tester**, pas dormant.
2. **`kmod-qdma-rl` n'est pas une dépendance** du contrôleur (l'amont écrit « install that package
   too » dans sa description) ⇒ il est publié mais **absent de l'image** ⇒ le service démarre,
   `insmod qdma_rl failed` à chaque boot **et** à chaque `ifup wan` (constaté : 2 lignes dans
   `logread`). C'est **ce qui a évité l'armement** : sans module, rien n'est plafonné, `eth0`
   reste `mq`+`fq_codel`, `qdma_rl` non chargé. **Si le kmod avait été là, le descendant filaire
   aurait été plafonné à 300 Mbit/s dès le boot** (défaut amont `--start 300 --floor 150`).
   `b1444387eb` fait loguer un `notice` et rend 0 quand le module manque : plus d'échec bruyant,
   et l'état reste « prêt » — c'est `apk add kmod-qdma-rl` qui arme.

📌 **État live au 23/11** : `enabled='1'`, `S99qdma-autorate` présent, module absent, service en
échec silencieux jusqu'au prochain flash. **Ne pas s'alarmer d'un `insmod` raté dans `logread`
avant le prochain build** ; après, ce sera un `notice` explicite.

### h) 23/11 — INSTALLÉ ET ARMÉ sur le routeur (sur demande de Christophe)

Suivi des consignes du README : `apk add kmod-qdma-rl` (depuis notre dépôt, `6.18.56-r1`),
`watchdog_ms=1000` (recommandation v5), `queues='3,4,5,6,8'` (= `p0,p1,p2,p3,p5`, déjà juste),
mode `scheduler`. Les bornes de débit sont calées sur la **capacité du port WAN 2,5 G**, pas sur
les 125 % par défaut du README, faute de débit soutenu mesurable (la source bridait à 5 Mbit/s) :

```
option args '--start 2300 --floor 2000 --ceil 2400 --cut-thresh 10 --inc-thresh 5'
```

**État relevé** : `mode=scheduler capped=1 rate_mbps=2300 writes=2 corrections=0 trips=0 page=0` ;
`tx_sch_rate[0]` → `sch0:en=0` (WAN **jamais** touché), `sch1:en=1,kbps=2300000` ; les 5 files en
`sel=1` ; `cake unlimited` sur `eth0` parents `1:4/1:5/1:6/1:7/1:9` (5 qdiscs) ; **`eth1` intact**
(`cake_mq 850Mbit diffserv3 rtt 10ms`) ; service `running`.
Note : `0x45f0` lit **0** ⇒ le garde amont aurait aussi laissé passer ; notre version le journalise
au lieu de le taire.

⚠️ **Effet de bord à connaître** : l'init a trouvé une section SQM pour `eth1`
(`sqm.@queue[0]`, `enabled='0'`) et a **mis son `download` à 0**, en sauvegardant l'original
(`2 200 000`) dans `qdma-autorate.main.sqm_download_orig`. Sans effet aujourd'hui (SQM non
`enable`), et **restauré par `service qdma-autorate stop`** — mais c'est une écriture dans SQM,
faite par le paquet et non sur demande explicite.
Sauvegarde de la config : `/etc/config/qdma-autorate.bak-20261123`.

**ifb désactivé le 23/11 (sur demande)** : `rc.local` l.56-60 (`modprobe ifb`, `ip link add
ifb4eth1`, cake **5 Gbit**, clsact) et l.144 (`tc filter … mirred egress redirect dev ifb4eth1`)
sont **commentés**, pas supprimés — `sh -n` rc 0, sauvegarde `/etc/rc.local.bak-20261123`.
🔴 **DÉSAMORCÉ LE MÊME JOUR — mesure contre raisonnement.** Motif invoqué : cake à 5 Gbit
au-dessus de la capacité du port WAN 2,5 G ⇒ « ne mord jamais », et `mirred` qui « coûte du CPU ».
Après reboot, symptôme immédiat : **débit trop bas + latence persistante**. Christophe a restauré
les lignes : **le problème a disparu**. Mon raisonnement était faux sur les deux points.
**Mécanisme réel** : le `mirred` **force le chemin CPU** du descendant ; c'est ce chemin qui fait
fonctionner le cap QDMA, parce que la file s'y forme en logiciel (qdisc + BQL) au lieu de la FIFO
matérielle. Sans `mirred`, HFO envoie les paquets directement dans la FIFO du QDMA : **sans AQM**,
donc latence + débit écrasé par le cap. Corollaire cohérent avec l'essai « pareil en SFO » : avec
`mirred`, le régime HFO/SFO ne change rien au descendant — le CPU est déjà dans le chemin. ⚠️ **La prise d'effet demande un reboot** : `ifb4eth1` et
le filtre restent actifs en mémoire jusque-là — ⛔ ne PAS faire `ip link del ifb4eth1` à chaud
(leçon du 11/09). Le `tc filter del … prio 10` de la l.143 reste actif : il nettoiera au boot.

✅ **Vérifié après reboot (23/11, uptime 4 min)** : `aucun ifb` (`ip -o link`), `0` filtre `mirred`
sur `eth1` ingress, `qdma_rl` chargé, `mode=scheduler capped=1 rate_mbps=2300 writes=840
corrections=0 trips=0`, `eth1` toujours `cake_mq 8001: … 850Mbit … rtt 10ms`, `eth0` `mq 1:` +
**5 cake**. Log noyau : `saved tx_sch_rate 0x80008000`, `0x45f0 reads 0`, `scheduler 1 cap on 5
queues, 2300 Mbit/s` — aucun `insmod failed`, aucun `trips`.
📌 `writes=840` en 4 min = **normal** : le contrôleur ré-asserte le débit à chaque `--refresh-ms`
(300 ms) ; `corrections=0` signifie que rien ne réécrit les registres derrière lui.

**Shapers retenus** : montée = `qos-mt6000` / `cake_mq 850Mbit` sur `eth1` (seul goulot réel,
900 M d'uplink) ; descente = **`qdma-autorate` seul**. Un seul mécanisme par direction.

🔴 **BUG `b1444387eb`, CORRIGÉ EN `644ce6731b` (23/11)** : le garde « module absent » testait
**deux fois l'état de chargement** (`[ ! -d $PARAM ]` puis `! grep -qw qdma_rl /proc/modules`) ⇒ le
`insmod` en dessous était **du code mort**. Une fois le paquet installé, le service répondait
toujours « absent: idle » et rendait 0. Conséquence : `qdma_rl` n'étant chargé par personne d'autre
(aucune dépendance, aucun modprobe au boot), le shaping restait **inactif en silence après chaque
boot et chaque flash**. Constaté par Christophe : `apk add kmod-qdma-rl` réussi, `service start`
disant encore « absent », `insmod` manuel nécessaire.
Correctif : tester le **fichier** (`modinfo qdma_rl >/dev/null 2>&1`), c'est-à-dire la présence du
paquet — ce que « armer » veut dire.
✅ **Preuve de bout en bout, sur le routeur (23/11 23:33)** : `service stop` ⇒ `lsmod=0`,
`cake_eth0=0` ; `service start` ⇒ **le service charge le module lui-même** (`qdma_rl` de retour),
`capped=1 rate_mbps=900 writes=16`, `cake_eth0=5`, log noyau `scheduler 1 cap on 5 queues,
900 Mbit/s`. Aucun `insmod` manuel.
⚠️ Le correctif est **appliqué à la main sur le routeur** (`/etc/init.d/qdma-autorate`, sauvegarde
`…bak-20261123`) en plus du dépôt : le flash suivant écrasera la copie locale par celle de l'image,
qui doit donc être reconstruite (CI `45280627209`).

📌 **Profil descendant, 23/11 — état final** :
`--start 900 --floor 850 --ceil 950 --cut-thresh 10 --inc-thresh 5` (retour au profil demandé par
Christophe après essai du plancher 600 + `--stale-ms 0` + `--cut-integral-ms 0`)
Enchaînement du même jour, gardé pour mémoire : 2300/2000/2400 (port WAN 2,5 G) → 900/**850**/950
(port 1 G) → 900/**600**/950. Pourquoi le plancher est descendu : dans `ctl.c`, `cut()` fait
`rate = base*dec` puis **`if (rate < floor) rate = floor`** ⇒ avec `floor 850`, une coupe ne retire
que **50 Mbit/s** ; si le point d'équilibre réel est plus bas, la file reste pleine et la latence
avec (symptôme « grosse latence » signalé à 850). `--stale-ms 0` désarme l'autre piège :
`step_v4()` force `rate = floor` après 2 s sans échantillon ePPing **alors que la charge est
là** — en HFO le capteur peut être aveugle, d'où un plancher permanent. `--cut-integral-ms 0` =
coupe au premier tick au-dessus de `--cut-thresh`, sans attendre l'intégrale (1.0 ms·s par défaut).
⚠️ **Non vérifié** : que ePPing reçoive effectivement des échantillons en HFO — c'est ce que
`--log /tmp/qdma.log` (une ligne/s avec `rtt_ms`, `flows`, `action`) permettrait de trancher.
🛑 **CHANTIER EN PAUSE (23/11, décision de Christophe).** Bilan des mesures du jour :
`curl` **depuis le routeur** ⇒ `flows=1`, `rtt_ms=3.1` (chaîne capteur OK) ; téléchargement
**depuis un client Wi-Fi** ⇒ **`flows=0` en continu** alors que `rx_mbps` montait à 53 Mbit/s.
Le capteur ne voit donc **pas** le trafic forwardé. Test SFO **non concluant** : la bascule n'a pas
été propre (`ft` portait encore `flags offload` au premier relevé), puis HFO a été restauré
(`flow_offloading_hw='1'`, `ft` de nouveau `flags offload`). Hypothèse restante, **non testée** :
**ePPing ne lit pas l'IPv6** (le client sort en IPv6, le `curl` du routeur était en IPv4) — test
prévu `curl -4` côté client. Ne pas rouvrir sans ce test.

📌 **`--log /tmp/qdma.log` LAISSÉ ACTIF le 23/11** (choix de Christophe, test Ethernet reporté) :
`action=noload` au repos, rotation 1 Mo + un fichier précédent. L'option est dans
`/etc/config/qdma-autorate` ⇒ le fichier est recréé au boot (il vit dans `/tmp`, tmpfs).
À lire en premier au prochain relevé : `flows` et `rtt_ms` — s'ils restent vides sous charge,
le capteur est muet et **aucun profil ne peut fonctionner** ; `action=stale` le confirmerait. Relevé après bascule : `rate_mbps=900 writes=6 corrections=0`,
`tx_sch_rate[0] sch1:en=1,kbps=900000` (man 90 exp 4, encodage exact), `sch0:en=0` (WAN intact).
⚠️ **Le cap mord maintenant pour de vrai** : 900 agrégé sur les 5 files LAN, alors qu'un client
seul sur un port 1 G peut tirer ~940. C'est le comportement voulu.
Rollback complet : `service qdma-autorate stop && service qdma-autorate disable` (+ `apk del
kmod-qdma-rl qdma-autorate` pour tout retirer).

---

## 🆕 17/11/2026 — VEILLE « dépôt de Felix Fietkau », constat `017`, 5 patchs portés

### a) Le dépôt n'existe pas sous ce nom

`nbd168/openwrt` et `nbd168/mt76` rendent **404**. Le compte `nbd168` a 11 dépôts publics ; le
seul dans notre périmètre est **`nbd168/wireless`** (« Staging tree for wireless driver changes »),
branche par défaut **`mt76`**, poussée le 11/11 — c'est un **arbre noyau complet**, d'où le bruit
(merges `net-next`, ionic, rockchip, mailbox…).

Branches : `mt76` (défaut), `mt76-fixes` (30/10), `mt76-pending` (2021), `pending` (2019),
**`mtk-flow-offload`** — celle-ci est **entièrement 2021-2022** (WED initial, `add WED support`) ⇒
**rien à en tirer**, ne pas la rouvrir.

**mt76** : `openwrt/mt76` (ce qu'on compile) est à son **HEAD `0936617d`**, inchangé depuis le
28/10. Tous les commits `mt7915` du staging (validation des longueurs MCU/EEPROM/RF/WED, `upload
the CSA beacon only once`, `honour the valid flag in efuse block reads`) sont **déjà dans
`openwrt/mt76`** ⇒ **dans notre source**. Après le 28/10, seuls mt7921/mt7925/mt7603/mt76x02/
mt7996 bougent (hors plateforme) + un générique `94c212a6a8` *clamp channel power to the s8 range*
(11/11, non porté).

**mac80211/cfg80211** : 77 commits `wifi:` dans le staging, dont **75 absents** de nos patchs —
mais ce sont des **séries wireless-next** (UHR, refontes MLO, SMD, `wiphy_rcu_work`, BA
asynchrones), non backportables en pièces détachées sur `backports-7.2`.

### b) 🔴 CONSTAT `017` — c'est le PREMIER d'une série de 6, et seul il est INERTE

Chaîne reconstruite par les `parent` de l'API :

```
2c50cd5d10 → 94ae426f03  ← notre 017 (handle missing tailroom, 26/10)
           → 94e3c3ff55  don't synchronize for key tailroom
           → 6f62f17a15  simplify tailroom accounting
           → 0beb69bfdf  don't reserve tailroom for all keys
           → 37a2d8f2be  free keys asynchronously
           → 6fa139ba8c  remove force_synchronize from ieee80211_free_keys()
```

Les 5 suivants sont absents **chez nous et chez pesa**. Dry-run séquentiel sur notre base :
`94e3c3ff55` ✅ (1 hunk, offset −1) ; **`6f62f17a15` ❌** (14 hunks, fuzz 1, hunks non appliqués —
refonte de `key.c`/`ieee80211_i.h` écrite contre l'amont 7.4) ; les trois suivants dépendent de lui
⇒ 0 hunk.

**Conséquence** : tant que `crypto_tx_tailroom_needed_cnt` reste incrémenté — ce que suppriment les
patchs 3 à 5 — le TX réserve déjà le tailroom, donc `ieee80211_crypto_tx_tailroom()` renvoie 0 et
**l'expansion ne se déclenche jamais**. `017` ne change donc **pas le comportement** : son seul
effet réel est de faire disparaître le `WARN_ON`. Il est la **prémisse** de la série, pas le gain
annoncé par son message de commit (« remove that latency »).
⚠️ **Ne pas le retirer** pour autant : c'est la dépendance d'entrée ; c'est `6f62f17a15` qu'il
faudra re-baser si la série devient un objectif. Retirer `017` ferait échouer le re-basage futur.

### c) Portés (`491`-`495`, dry-run **offset 0 / fuzz 0**, séquentiels)

| n° | upstream | sujet |
|---|---|---|
| `491` | `953c3d1439` | envoyer un nullfunc de réveil quand le bit TIM est posé alors que la STA est éveillée |
| `492` | `3b41a79718` | ignorer le bit PM des MMPDU non bufferisables |
| `493` | `8ae3ed3f70` | retirer les sections RCU redondantes |
| `494` | `032cdd3046` | déplacer le fallback flush dans `drv_flush_sta()` |
| `495` | `991a73f490` | retirer `ieee80211_rx_beacon_freq_valid` (S1G), comparer en kHz directement |

### c-bis) Flash `r43068-aeb64a9588` (17/11)

Commit `aeb64a9588`, CI **`44043940733`** : `success` en **3 h 40 min 27 s**. Étape « Prepare
sources and patches » verte (les 5 s'appliquent sur l'arbre complet) ; les `491`-`495` figurent
dans la liste `Applying …` du log. Image **`r43068-aeb64a9588`**, flashée.

📌 **Durées CI** : `r43067` = 4 h 27, `r43068` = 3 h 40, contre 2 h 38 pour `r43066`. Le run le plus
long était donc celui du **16/11**, pas celui qui portait le plus de patchs ⇒ l'hypothèse « le lot
invalide et rallonge le build » perd du poids au profit de la **variance du runner**. Non tranché
(aucun A/B à arbre constant) ; à relever au prochain lot. ⚠️ Comparer **vite** : `gh run view
--log` rend 0 ligne au bout de ~6 jours.

### d) Testés et ÉCARTÉS, avec preuve

- **`9a8c9a3c6e`** (include freq offset when comparing frequencies) : **1 hunk sur 6** s'applique —
  les 5 autres référencent `ieee80211_rx_valid_freq`, **fonction absente de notre base**
  (`grep` = 0) ; notre `rx.c` fait encore la comparaison en ligne
  (`status->freq == conf->def.chan->center_freq`, `__ieee80211_rx_handle_packet`). ⇒ non portable
  en l'état.
  🔵 **Et de toute façon inerte** : `openwrt/mt76` @ `0936617d` **n'affecte jamais**
  `status->freq_offset` (`grep` sur `mt7915/mac.c`, `mt76_connac_mac.c`, `mt76.h`,
  `mac80211.c` : seuls `status->freq` et un `phy->test.last_freq_offset` de testmode). Donc
  `ieee80211_rx_status_to_khz()` ≡ `freq * 1000` ⇒ comparaison kHz **identique** à la comparaison
  MHz. L'intérêt du patch (S1G 1 MHz, 6 GHz narrow) ne concerne pas MT7986.
- **`251a957e41`** (cfg80211 : map LE DSCP 1 → UP 1) : **0 hunk** — notre patch **`447`** a déplacé
  ce `switch` de `cfg80211_classify8021d()` vers **`cfg80211_dscp_to_up()`**
  (`net/wireless/util.c`). Ré-ancrage possible en 4 lignes… **mais inutile** :

  **`qos_map_set` live (relevé le 17/11, lecture seule, identique radio0/radio1)** :
  `0,0,2,16,1,1,255,255,18,22,24,38,40,40,44,46,48,56`

  Décodé avec **notre** parseur (`nl80211.c:18281`, `num_des = (len-16)>>1` ⇒ 18 octets = 1
  exception + 8 plages) :

  | élément | contenu | octets |
  |---|---|---|
  | exception | dscp **0** → up **0** | `0,0` |
  | up[0] | 2 – 16 | `2,16` |
  | **up[1]** | **1 – 1** | **`1,1`** |
  | up[2] | 255 – 255 (inutilisée) | `255,255` |
  | up[3] | 18 – 22 | `18,22` |
  | up[4] | 24 – 38 | `24,38` |
  | up[5] | 40 – 40 | `40,40` |
  | up[6] | 44 – 46 | `44,46` |
  | up[7] | 48 – 56 | `48,56` |

  `cfg80211_dscp_to_up()` consulte les plages **avant** le `switch` : pour DSCP 1, `i=1` matche
  (`1 ≥ 1 && 1 ≤ 1`) ⇒ **`ret = 1`**. Notre carte mappe donc **déjà** LE → UP 1 : le `switch` n'est
  jamais atteint pour ce codepoint, et le patch ne changerait rien. C'est un correctif pour les
  installations **sans** QoS Map (client Linux par défaut) — pas notre cas.
  ⚠️ Corollaire : **ne pas « corriger » `qos_map_set`** sans mesure — il porte une intention
  (up[0]=2-16, up[2] sentinelle 255) qu'il ne faut pas prendre pour une anomalie (règle « choix
  délibéré »).
- **`6f62f17a15`** et sa descendance : non backportables (§b).
- Reste du staging : hors plateforme ou séries non détachables (§a).

⚠️ Piège de méthode rencontré : `patch` sans `--no-backup-if-mismatch` laisse des **`.orig`**, qui
entrent ensuite dans le `git diff` de régénération et **corrompent le patch ré-ancré** (vu sur
`495`, corrigé). Toujours ce drapeau dans le harnais de refresh.

---

## 🆕 16/11/2026 — VEILLE pesa1234 (06/10 → 14/11), 12 patchs portés, flash `r43067-9ba4d19e25`

### a) Méthode, et une veille intermédiaire à corriger

Périmètre : `pesa1234/openwrt` branche `main`, **1 497 commits** depuis le 06/10, **382** touchant
`target/linux/mediatek` ou `package/kernel/{mac80211,mt76}`, **160 fichiers patch** après écartement
d'ath11k/ath12k/ath9k/rtl. `pesa/main` **est** OpenWrt master + ses ajouts (beaucoup de commits
signés Golle/Fietkau/Audia) : la quasi-totalité est déjà chez nous, ou déjà portée.

🔴 **Une première passe a conclu faux.** L'appariement par **nom de fichier** a échoué parce que
notre `subsys/` porte des **numéros en doublon** (`402`, `403`, `404`, `405`, `406`, `407`, `950`
existent deux fois) et parce que les `Subject:` sont **repliés sur deux lignes**. Conclusion
erronée : « `008`-`011` absents ». Ils sont en fait **`402`-`405`** chez nous (preuve par symbole :
`ieee80211_drop_unauth_port`, `ieee80211_select_key_8023`). ⇒ **Clé fiable = hash des lignes
`+`/`-` du corps**, sur les 1 033 fichiers patch des six répertoires. 109 identiques, 51 non appariés.

⚠️ Le chemin encap est **vivant** chez nous : au HEAD mt76 `0936617d`, `mt7915/init.c:451` fait
`ieee80211_hw_set(hw, SUPPORTS_TX_ENCAP_OFFLOAD)`.

### b) Ce qui est porté (`9ba4d19e25`, 13 fichiers)

`package/kernel/mac80211/patches/subsys/` : `016` (refcount filtre monitor), `017` (tailroom crypto
SW), `484` (airtime sur largeur de rate), `485`/`486` (**chanctx** : UAF `replace_ctx` — DFS canal
128), `487` (drain PS au teardown), `488` (`timer_shutdown_sync` RX BA), `489` (`extra_len` u16),
`490` (seuil RTS mono-radio).
`target/linux/mediatek/patches-6.18/` : `799-01/02/03` (pointeurs RX, libération sur reset RX
échoué, `init_rx_buf` vérifié). ⚠️ pesa les loge dans `generic/pending-6.18` ; nous, dans
`mediatek/` comme les `793-*`/`794`/`799` du même lot.

### c) `999-9913` — bug d'une ligne, corrigé

`mtk_wed_free_rx_rings()` testait `dev->tx_ring[i].flags` **pour libérer `dev->rx_ring[i]`** ⇒ un
`rx_ring` configuré est sauté si le `tx_ring` de même index ne l'est pas (fuite au detach).
Preuve : `mtk_wed_rx_ring_setup()` pose bien `MTK_WED_RING_CONFIGURED` sur **`rx_ring`** (6.18.56,
l. 2666 de `mtk_wed.c`) ; `MTK_WED_TX_QUEUES` = `MTK_WED_RX_QUEUES` = 2 (pas de débordement, donc
symptôme invisible). `mtk_wed_free_ring()` étant NULL-safe, pesa se passe de garde — la nôtre est
facultative mais devait lire `rx_ring`.

### d) écarté, avec motif

`494`-`512` : MLO / AP-VLAN (`ttlm`, EAPOL C-Tag, AP Removal Timer) ⇒ **sans objet** sur MT7986
(une seule liaison, `mt7915e` n'annonce pas ces capacités). `hwsim/*` (12) : pilote de test, inerte.
`mt76` `100`/`101` : USB (`mt76x02`/`mt76x2u`). `mediatek` `753`/`754`/`755`/`978`/`010-v7.0` :
autre matériel. `001`-`003` mt76 : **supprimés par pesa** au bump du 28/10, HEAD identique au nôtre.

### e) Vérifications

Dry-run réels, pas de raisonnement : base **`backports-7.2`** (sha256 = `PKG_HASH` de notre
`Makefile`) + nos **114** patches `subsys/` appliqués dans l'ordre ⇒ les 9 s'appliquent
**offset 0 / fuzz 0**. Base noyau **6.18.56** (`mtk_wed.c` + 8 fichiers, patches `mtk_wed.c` de
notre série) ⇒ les 3 WED en **offset 0 / fuzz 0**. Écart sémantique avec pesa : **0 ligne** sur les
12 (seuls les en-têtes `@@` bougent).
⚠️ Piège rencontré : `9999-797-01/02` **échouent** dans un arbre partiel et `patch` applique des
hunks **partiels** avant d'échouer ⇒ arbre contaminé, offsets fantômes. Base reconstruite proprement
en n'injectant que leur section `mtk_wed.c`.

CI `43916181859` : `success` en **4 h 27 min 51 s**, étape « Prepare sources and patches » passée
(les 13 fichiers s'appliquent sur l'arbre complet). Image **`r43067-9ba4d19e25`**, flashée.

⚠️ **Durée : +1 h 42 sur `Build firmware`** vs `42728649871` (2 h 28). Les trois caches ont **hit**
(toolchain 802 Mo, `dl` 1 876 Mo, ccache 1 049 Mo), aucune étape `Post Cache` manquante ⇒ ni cache
manqué ni runner perdu. Non tranché (lot invalidant `mac80211`/`mt76`/`mtk_wed` vs variance de
runner) — **abandonné par décision du 16/11**, on relèvera au prochain lot.
📌 **Leçon** : `gh run view --log` **rend 0 ligne** sur un run vieux de 6 jours ⇒ comparer deux
builds **pendant** que les deux logs sont encore téléchargeables, sinon la comparaison s'arrête au
niveau des étapes (`gh api …/jobs/<id>` reste, lui, disponible).
⚠️ La finalité post-flash n'est **pas** encore relevée : aucun témoin observable propre à ces 12
patchs (correctifs de correction, pas de fonctionnalité) — la sentinelle `ss -ti` reste celle qui
doit être revérifiée à chaque montée de noyau, pas ici.

---

## 🆕 06/11/2026 — série nf-next « stats on flow deletion » portée, budget disque de la CI

### a) Le portage (`91d86d4697`) — 744 patchs au lieu de 742

Série de **Pablo Neira Ayuso** (`nf-next v4`, 29/10/2026, patchwork.ozlabs.org projet netfilter) :

| Patch | Fichier | Effet |
|---|---|---|
| `1/2` | `net/netfilter/nf_flow_table_offload.c` (+33/−21) | `if (cmd == FLOW_CLS_STATS)` → **`if (stats)`** : les compteurs sont copiés aussi sur `FLOW_CLS_DESTROY` ; extraction de `flow_offload_update_stats()` |
| `2/2` | `mtk_ppe_offload.c` (+21/−11) | lit les compteurs **avant `mtk_foe_entry_clear()`**, là où le fork les perdait |

**Dépendance du 2/2 envers le 1/2 : fonctionnelle et stricte** — sans `if (stats)`, le cœur jette ce
que le driver écrit. Aucune dépendance de compilation : le 2/2 seul compilerait et ne servirait à rien.

**Le 2/2 a été reproduit, pas copié.** L'amont lit la MIB brute ; notre fork lit un **cache** entretenu
par `mtk_foe_entry_get_stats()` (introduite par l'amont **`736-04`**, modifiée par nos `999-3001` et
`9999-797-01/02`). Le helper porté prend un instantané, rafraîchit, puis ajoute le **delta**.

**Double comptage écarté, avec preuve** : `mtk_ppe.c:1030-1045` fait `entry->packets =
entry->prev_packets` puis `+= acct->packets` — c'est un **cumul**, jamais remis à zéro (le seul zéro est
dans `__mtk_foe_entry_commit()`, après réutilisation). Contrat non écrit, consigné dans l'en-tête du
patch : si `736-04` change, revoir le chemin `DESTROY`.

**Placement** : `9999-900-…` / `9999-901-…` trient **en dernier** dans `mediatek/patches-6.18`
(préfixe `9999-9`). ⚠️ Cet ordre dépend de `LC_ALL=C` exporté par le `Makefile` : appliqués à la main
dans une locale française, `999-9933` passerait **après** le 901.

**Vérifications** : dry-run **744/744, 0 offset, 0 fuzz** ; revue indépendante **APPROVED** (ancrages
revalidés par reverse/forward, zones disjointes de `709`/`709-01`/`999-dscp-02`).

### b) Budget disque de la CI (`564a57f77f`)

Run `41989498212` : échec après 2 h 12 sur `no space left on device` pendant `golang1.27` **hôte**.
Cause structurelle : `CONFIG_ALL_KMODS=y` + `CONFIG_ALL_NONSHARED=y` (`build.yml:105-106`) compilent
**tout le feed** — c'est ce qui publie les 2 286 paquets, et ce qui explique `qosify` et `golang`
compilés sans dépendance.

**Consommation mesurée : 36 Go** (102 → 66 Go libres). Les runs en échec tournaient sur des runners de
**72 Go**, soit 34 Go libres après nettoyage ⇒ **l'échec était arithmétique**, pas un défaut de code.

Trois mesures : libération de `/opt/hostedtoolcache`, boost, swift, ghcup (+ `docker prune`) ;
`CCACHE_MAXSIZE` 4G → **2G** ; `df -h` **avant et après** le build, plus une étape `if: always()`.
⚠️ **Le run vert a tourné sur un runner de 145 Go** : le succès ne prouve donc **pas** l'effet des
mesures — seule la consommation de 36 Go est un fait.

**ccache inutile à cette taille** : 2,0/2,0 Go saturés, **9,6 % de hits**, 7 272 évictions.

### c) Bridger — vérification, aucun portage

`de7e00a5a673` n'est pas un commit OpenWrt mais un commit du dépôt **`nbd168/bridger`** : `device.c`,
**+4**, auteur **Lorenzo Bianconi** (2026-03-20), committer Felix Fietkau ; `Fixes: f67fc970b4e3`.
Il ajoute `if (br && !br->vlan_enabled) return true;` dans `device_vlan_state_forwarding()` : sans
filtrage VLAN, la vérification VLAN du chemin de forwarding est sautée.

**Déjà dans le fork** via `befa61b1b6` (mars 2026), puis **dépassé de 30 commits** par `cc09f5b123`
(pin `2a2d1261d12e`, 2026-09-18) ; ascendance prouvée (`compare` → ahead, `behind_by: 0`).
**Live** : `vlan_filtering 0` sur `br-lan`, bridger actif (2 programmes BPF), `bridge_local_tx=1` et
`bridge_local_rx=1` — cette dernière **diffère du défaut du paquet** (rx=0) : c'est la config de
Christophe, pas celle du fichier livré.

### d) Flash `r43056-564a57f77f` (run `42076545461` = success)

`Prepare` 47 s (744 patchs) · build **4 h 09** · deploy OK. Post-flash : noyau 6.18.56, `cake_mq`
intact, ECN `clear` avec **2 filtres posés au boot**, bridger + 2 BPF, `vlan_filtering 0`, HFO 1/1,
`airtime_flags` TX|RX sur les deux radios, AQL VO 2500/8500, `rc.local` OK, `apk list -u` = 0.
**Aucun réglage à refaire après ce flash.**
⚠️ **Non vérifié** : la comptabilité conntrack apportée par `9999-900/901` n'a pas été observée en
fonctionnement — compilée et démarrée seulement.

### e) Mesure de la série : cinq essais, verdict « non mesurable sans rebuild »

**But** : vérifier que `9999-900/901` restitue à conntrack les octets déchargés en matériel, pour
un flux IPv6. Document complet : `tests_stats_flow_deletion_2026-11-06.txt` (racine du dépôt).

**1. Tracer le démontage est impossible sans rebuild** — constaté, pas supposé :
tracefs **non monté** (montage manuel temporaire), `available_tracers` = **`nop` seul** (aucun
function tracer, donc pas d'`available_filter_functions`), `mtk_flow_offload_destroy` **absente de
`/proc/kallsyms`** (noyau sans `KALLSYMS_ALL`), **kprobe refusée**. Le repli
`mtk_foe_entry_get_stats` est traçable mais appelé **par les deux chemins** (stats et destroy) —
il ne distinguerait rien.

**2. La table PPE en debugfs comme vérité terrain** — `/sys/kernel/debug/mtk_ppe/entries` expose
chaque flux déchargé avec son tuple et ses compteurs (`packets=`, `bytes=`), aller `ppe=0` et
retour `ppe=1` ; c'est le compteur matériel lui-même.

**3. Cinq essais, deux résultats opposés** (500 Mo sauf B) :

| Run | Reçu | `DESTROY` | Écart | Lecture debugfs pendant ? |
|---|---|---|---|---|
| A | 524 288 000 | 453 578 585 | **−13,49 %** | non |
| B (200 Mo) | 209 715 200 | 176 878 927 | **−15,65 %** | non |
| C | 524 288 000 | 543 575 307 | **+3,68 %** | oui (toutes les 2 s) |
| D1 | 524 288 000 | 545 481 513 | **+4,04 %** | non |
| D2 | 524 288 000 | 569 062 098 | **+8,54 %** | non |

Run C : le PPE comptait **536 696 322** octets (+2,37 % = overhead d'en-têtes attendu) et conntrack
en restituait 543 575 307 au `DESTROY` — **aucun octet perdu**.

**4. Conclusion** : le déficit **n'est pas systématique** (2 runs sur 5) ; l'**effet observateur est
écarté** (D1/D2, non instrumentés, donnent le même résultat que C) ; **le correctif n'est pas
démontré** — rien n'identifie ce qui distingue A et B. **Statut : non mesurable sans rebuild**, la
seule comparaison décisive étant celle de deux images, et le défaut étant intermittent.

**5. Décision (06/11)** : **les deux patchs restent en place** ; **aucun build A/B ne sera fait pour
ce test** — l'absence de preuve n'est pas une preuve de défaut. Risque résiduel : la **comptabilité**
d'un flux déchargé (statistiques, quotas) peut afficher 13 à 16 % d'octets en moins, par
intermittence. **Aucun paquet perdu** : ce n'est pas un défaut de service.

**6. Leçon de méthode** : une conclusion « déficit systématique » a été écrite sur **deux** essais ;
**trois** essais supplémentaires l'ont démentie. La règle « un seul écart ne vaut pas preuve »
existait déjà — elle a été appliquée trop tard.

## 🆕 05/11/2026 — fiabilité de la CI : échouer vite, et lire les échecs sans se tromper

**Quatre échecs consécutifs, ~4 h chacun, quatre causes différentes** : une vraie erreur de
compilation, un patch de paquet périmé, un runner perdu, un flake du test Python d'hôte.
Deux mesures en sont sorties.

**a) `qosify` retiré du fork** (`d0e96400eb`, 10 fichiers). Ses patches `001`/`003` ne
s'appliquaient plus : le bump du 16/10 vers `b3ee50ef` porte **déjà** le multiqueue en amont
(lignes `bool multiqueue`, `IFACE_ATTR_MULTIQUEUE` présentes dans `interface.c`). Cassure
**latente** : le run vert précédent n'avait jamais compilé `qosify` (0 occurrence dans son log),
le cache portait une estampille d'une source plus ancienne. Seul un build **froid** l'a révélée.

**b) Échouer vite** (`c94f52ed58`, `2a844ad682`). Nouvelle étape CI `Prepare sources and patches`
avant `Build firmware` : `make target/linux/prepare` puis `make <pkg>/prepare` pour chaque paquet
du fork qui porte des patches et qui est sélectionné.
- **Vérifié sur le run vert `41938484413`** : **742 `Applying`** pendant l'étape (200 backport +
  272 pending + 80 hack + 190 mediatek), **0** pendant `Build firmware`, **56 secondes**.
- Deux défauts de l'étape elle-même, trouvés en 31 s chacun : une cible `prepare` inexistante
  (`package/net/sqm-scripts` : le dossier ne porte pas le nom de son paquet) ⇒ la boucle saute sur
  `No rule to make target` **et seulement** sur ce message, tout autre échec reste fatal.

**c) Lire un échec sans se tromper** (règle, pas code) : **logs présents** ⇒ c'est le code ;
**aucun log** + étape `Build firmware` sans `completed_at` + `Post Cache` non exécutés ⇒ **runner
perdu**, relancer sans analyser.

**d) Gardée sous le coude** : le flake `test_gmtime_without_arg` (1,0 s d'écart au lieu de 0,2)
vient de `PROFILE_TASK` = `-m test --pgo`, soit la suite complète pendant le PGO du Python hôte.
Le neutraliser demande une surcharge locale du paquet `python3` — à faire seulement si le flake
se reproduit.

**e) PPE / `709`** (`1092806266`). Comparaison avec `openwrt/openwrt` `master` (`KERNEL_PATCHVER`
6.18, noyau 6.18.60) : les 14 patchs PPE/flowtable applicables à MediaTek sont présents, contenu
vérifié ; la série `967` (switch YT922x) manque mais vise un switch que le MT6000 n'a pas.
Seul écart réel : `709` n'avait pas la ligne `used_keys` du chemin `vlan_encap`. Portée, ancrée
**après `709-01`** (patch du fork, absent de l'amont) ; le décalage induit a exigé de déplacer
`999-dscp-02` en `-173,6 +176,12` — `patch` compte l'offset **côté ancien**.

## 🆕 04/11/2026 — réglage **ECN** de `qos-mt6000` : ACTIF sur le routeur (sans nouveau firmware)

**But** : effacer les bits ECN d'un sens, séparément (CAKE n'a aucun attribut ECN : il marque CE
et c'est tout). Deux options UCI `ecn_egress` / `ecn_ingress` (`keep` par défaut, `clear`), qui
posent un `clsact` + des filtres `pedit` **avant** le qdisc.

**Trois défauts trouvés en testant sur l'appareil**, aucun visible au banc local :
1. `pedit` **ne recalcule pas le checksum IPv4** ⇒ 100 % de perte sans `action csum iph`.
2. Sans le mot-clé **`pipe`**, l'action suivante ne reçoit **aucun paquet** (compteur à 0).
3. **À priorité égale, le noyau refuse de mélanger les classifieurs** : `u32` (IPv4) et `matchall`
   (IPv6) sur la même prio ⇒ `EINVAL`. Mesuré : prio 2 IPv6 seul = rc 0 ; prio 2 avec IPv4 u32
   déjà posé = EINVAL ; prio 1 + prio 2 distinctes = les deux passent.
   ⇒ **IPv4 prio 1 (`u32`), IPv6 prio 2 (`matchall`)**, suppression sur les deux prios.

⚠️ **Le banc local ne valait rien pour ça** : il tourne sous noyau 7.0.0 / `tc` 6.19, où la
combinaison `u32`+`pedit` est acceptée. Un banc ne vaut que par la version du noyau qu'il exerce.

**Preuves sur le routeur** (r43049, 6.18.56) : les deux filtres posés, compteurs 548 pkt IPv4 /
520 pkt IPv6, `ping -Q 0x03` capturé sur `eth1` en sortie avec **`tos 0x0`** ⇒ ECN réellement effacé,
0 % de perte, `dmesg` propre.

**Déploiement sans firmware** : le script installé (`/usr/lib/qos-mt6000/qos-mt6000.sh`) a été
**remplacé dans l'overlay** par la version corrigée (sauvegarde `.bak-20261104`), puis
`ecn_egress='clear'` + `reload`. Survit au reboot et à `ifup wan` (le service repose les filtres).

**05/11 — bloc et dossier RETIRÉS** (l'image `r43054` porte nativement le script corrigé, le bloc
était donc inerte) : bloc `rc.local` supprimé (`sh -n` = 0), `/root/qos-mt6000-ecn/` effacé, entrée
ôtée de `sysupgrade.conf`. Archives : `/root/retrait-ecn-20261105/` **et** copie hors routeur
`~/retrait-ecn-20261105/` (empreintes comparées). Témoins après coup : 2 filtres actifs, `cake_mq`
intact, `ecn_egress=clear`.

**Réinstallation après flash** : bloc ajouté en fin de `/etc/rc.local` (préservé par
`sysupgrade.conf`), sauvegarde du script dans **`/root/qos-mt6000-ecn/`** (ajouté à
`sysupgrade.conf`). Le bloc est **auto-désactivant** : il ne copie le script que si le fichier
installé ne contient pas `prio 2 protocol ipv6 matchall`, puis `reload`. Testé en bac à sable sur
le routeur : script ancien → restauré (correctif 0 → 3 occurrences) + reload ; script déjà bon →
**aucune action**. Dès qu'une image empaquette le correctif, le bloc devient inerte de lui-même.
Rollback : `uci set qos-mt6000.global.ecn_egress='keep'` + `reload`, ou restaurer le `.bak`.

## 🆕 03/11/2026 — BUMP **6.18.55 → 6.18.56** (CVE-2026-98432) : flash `r43046-4c9088f14c`

**Faille** : use-after-free dans la mise en place des connexions TCP IPv4 entrantes
(`ireq_opt` transféré sans copie par `tcp_v4_syn_recv_sock`, relu par un SYN retransmis).
Correctif amont `e3f33b0a1d89` (« ipv4: free inet_opt and ireq_opt after an RCU grace
period »), présent dans stable 6.18.56 sous l'id `a47406c769f7`.

**Deux commits** (le fork est **devant** l'amont, qui reste en `.55`) :
- `e406ee4a5e3` — version + hash (`4633bbda…`, sha256sums.asc), **4 suppressions**
  (`438`, `782-v7.3` USB, `787`, `863` dont la cible DTS n'existe plus) et **36 ré-ancrages** ;
- `4c9088f14c` — correctif de compilation (voir ci-dessous).

**Méthode** : dry-run **séquentiel dans l'ordre du build** (746 → 742 patchs) sur tarball vérifié
⇒ **742/742 propres, 0 offset, 0 fuzz**. La neutralité des 36 ré-ancrages a été prouvée par
**comparaison de deux arbres complets** (`diff -r` : aucune différence), pas par relecture des diffs.
⚠️ Incident de méthode : une première régénération en masse **amputait** les patchs créant un
fichier (`650` : 852 → 95 lignes) — mon parseur ignorait `--- /dev/null` ; détecté par comptage
lignes/hunks **avant** commit, restauré par `git checkout`, repris et revalidé par les deux arbres.

🔴 **Échec CI `41538731880`** : `drivers/net/ethernet/mediatek/mtk_eth_soc.c:6863`, `mtk_probe`,
`netif_napi_del(&eth->rx_napi)` reçoit `struct mtk_napi (*)[4]`. **Cause : site NEUF de 6.18.56** —
l'amont a ajouté dans `mtk_probe`/`err_deinit_ppe` un bloc `cancel_work_sync` + `netif_napi_del`
+ `free_netdev` qui n'existait pas en `.55` ; `999-2711` convertit `rx_napi` en tableau et **toutes**
les références de `.55`, mais pas celle-ci. **Aucun dry-run ne peut le voir** (patch applique par
contexte, pas par type).
**Correctif** : `999-9910` route ce bloc par le helper `mtk_napi_del(eth)` qu'il introduit déjà, et
abandonne le nettoyage redondant qu'il ajoutait à `err_unreg_netdev` (l'amont libère désormais
lui-même à `err_deinit_ppe`).
✅ **CI `41562522529` = `success`** (4 h 21, 01:52→06:13Z).

**Post-flash (`r43046-4c9088f14c`)** : `uname -r` = **6.18.56** ; sentinelle BBRv3 ✅
`version:3` + `bw_hi` + `extra_acked` + `mode` + `phase` sur 3 sockets ; `apk list -u` = 0 ;
smartdns actif, `dnsmasq port=0`, `dhcp.lan` sans `ignore` ; `bootstrap.conf` présent ;
root `eth1` = `cake_mq 8001:` 850 Mbit `diffserv3 rtt 10ms memlimit 64Mb` **`overhead 14 mpu 84`**
(⚠️ l'`overhead 0` du relevé 30/10 est périmé — valeur posée par `qos-mt6000` au boot).

**Leçons** : (1) un bump amont peut introduire des **sites neufs** que les patches ne connaissent
pas — seul le compilateur les voit ; (2) une régénération de masse se prouve par **comparaison
d'arbres**, jamais par relecture.

### 03/11 (suite) — `10-fix-clsact` RETIRÉ du routeur

Hotplug `/etc/hotplug.d/iface/10-fix-clsact` (15 l.) : sur `ifup wan`, `sleep 1` puis
`tc qdisc del dev eth1/br-wan clsact` et réécriture des `rps_cpus`/`xps_cpus`.
**Pourquoi il ne servait plus** : ses écritures RPS étaient de toute façon écrasées par
`packet_steering='0'` (relevé 16/10, ✅ voulu), et son `del clsact` n'existait que pour forcer la
recharge de `rtt-obs`, **supprimé le 31/10**. Il devenait de surcroît **hostile** : il efface le
`clsact` que les filtres ECN de `qos-mt6000` utilisent (collision d'ordre non garantie sur le
même événement `ifup wan`).
**Fait** : fichier archivé dans `/root/retrait-10-fix-clsact-20261103/` (avec
`sysupgrade.conf.avant`) **et rapatrié hors routeur dans `~/retrait-10-fix-clsact-20261103/`**
(l'archive routeur vit dans l'overlay : elle disparaît au flash), fichier supprimé,
**entrée retirée de `/etc/sysupgrade.conf`** (62 → 61 l.). Témoins après coup : `cake_mq 8001:` root intact, aucun `clsact` résiduel.
**Rollback** : recopier l'archive à sa place (⛔ jamais de `.bak` dans `hotplug.d` : il serait
sourcé), remettre la ligne dans `sysupgrade.conf`.

## 🆕 30/09/2026 — évaluation `tc-flower` / `tcfilter` (LECTURE SEULE) : **sans intérêt sur MT7986A**

Le PPE est un **convertisseur de flux**, pas un classifieur matériel : `mtk_ppe_offload` **refuse**
`classid` et `drop` (`default: return -EOPNOTSUPP`, `mtk_ppe_offload.c:443-444` ; `classid` jamais
lu) et la file d'un flux est **imposée par le port de sortie** (`mtk_ppe.c:625-648`,
`mtk_ppe_offload.c:273/275`). `tcfilter` (openwrt/packages#30447, mergé le 09/09 ; LuCI #9004
**encore ouverte**) n'est qu'un persistant de règles `tc` ⇒ **aucun consommateur d'offload** ici.
⛔ Ne pas rouvrir : **rien à installer, rien à tester.**

## 🆕 27/09/2026 (soir) — FLASH **`r41038-7ac2105d61`** : wifi `7.2` + `bridger` dans l'image, vérification post-flash

Tip **`7ac2105d61`** poussé, CI **`36303547191` = `success`** (4 h 28, 07:35→12:03Z) ⇒
**flashé le 27/09** (keep-settings, noyau **`6.18.52`**). Chaîne commitée ce jour-là :
`a6dfbe882f` (mac80211 → backports 7.2) · `f0e5ac8809` (mt76 `be5ce791`) ·
`9d88cc3e01` (`CONFIG_PACKAGE_bridger=y`) · `2dbe7ee0f5` puis **`7ac2105d61`** (patch `mwlwifi`
ajouté **puis retiré** : `@TARGET_mvebu` vs cible `filogic` ⇒ finalité **inerte**).
Runs `36302852621` et `36297814287` **annulés** sur ordre de Christophe.

**Vérification post-flash** (SSH **lecture seule**, autorisation préalable — règle 12) :
- ✅ **Sentinelle BBRv3** : `ss -ti` porte `version:3` (+ `bw_hi`, `extra_acked`, `mode`,
  `phase`) ⇒ les 18 patches `pending-6.18/010-bbr3-*` sont appliqués.
- ✅ **WiFi** : `kmod-mac80211-6.18.52.7.2-r3` + `kmod-mt76-* 2026.09.01~be5ce791`
  ⇒ la migration 7.2 est **vivante** dans l'image.
- ✅ **`bridger-2026.09.18~2a2d1261` est DANS l'image** (il n'est donc plus « hors image,
  à réinstaller après flash ») : le `=y` de `9d88cc3e01` a bien fonctionné.
- ✅ **Discriminants présents** : `708-02` v5 (chaîne `nf_flow_fdb_del` + `bridge_ifidx` dans
  `nf_flow_table.ko`) ; série `675-01→15` (`dev_fill_bridge_path`) ; `999-9931`
  (kthread `napi/mtk_eth-0`) ; plus `950-002/003`, `9999-06`, `0005`.
- ⚠️ **Limite honnête** : les **9 patchs `mtk/`** de mac80211 (constantes, contrôle de flux,
  variable locale) ne laissent **ni symbole ni chaîne** dans le binaire ⇒ **non prouvables au
  binaire** (seul quilt garantit leur application — le build échouerait sinon). **Pas un écart.**
- 🔎 **Leçon d'observable** : le nom de la workqueue du `708-02` **n'est pas** lisible dans
  `/sys/devices/virtual/workqueue/` — seules y figurent les **3 workqueues amont**
  (`nf_ft_offload_add`/`_del`/`_stats`). Cause : `alloc_workqueue("nf_flow_fdb_del", WQ_UNBOUND, 0)`
  est **sans `WQ_SYSFS`** ⇒ **faux négatif**. L'observable valide est le `grep` du `.ko`.

### 🔄 ÉTAT OFFLOAD — **ARMÉ** (et c'est un choix)
`flow_offloading='1'` + `flow_offloading_hw` **ABSENTE** ⇒ **SFO** sur `ft` (`table inet fw4`,
`{br-lan, eth1}`) **sans** `flags offload` ; **ET** `bridge_flow_offloading='1'` + `_hw='1'` ⇒
`fb` (`table bridge fw4`, **7 ports**) **AVEC** `flags offload`.
Christophe a confirmé « **c'est moi** » ⇒ **choix délibéré**, ne pas le signaler comme un écart.
⇒ ⛔ **PÉRIME** la section « 25/09 — plus AUCUNE flowtable » ci-dessous (l'état du 25/09
n'est plus le live).

🔴 **Important — `flags offload` sur `fb` est COSMÉTIQUE, pas du HFO bridge actif**
(mécanisme tranché le 27/09 par mesure). Ce flag est la **requête**
(`NF_FLOWTABLE_HW_OFFLOAD` posé par nft) ; `675-15` la **refuse**
(`nf_flow_bridge_offload_setup()` → `-EOPNOTSUPP`) — **MAIS `pending-6.18/701` AVALE ce refus** :
`nf_tables_api.c:8894` porte `if (err < 0 && err != -EOPNOTSUPP)` ⇒ `nft add … flags offload`
rend **0**. Test live : `nft add flowtable bridge t675 … flags offload` sur `lan1` = **exit 0**.
⇒ **bloc matériel non attaché**, drapeau affiché, et la sonde HW du patch `003` réussit
**toujours** ⇒ son repli logiciel est **inerte**.

🔴 **Correction du 27/09 (mesure) — « le chemin bridge logiciel EST exercé, donc `675-15` EST
sollicité » est FAUX** : transfert Chromebook→Pixel (58 Mo vus) ⇒ `fb` a porté **0 octet** ;
`conntrack` **sans** `[OFFLOAD]`/`[HW_OFFLOAD]` ; et le trafic est pris par le **PPE**
(`ppe0/bind`, BND IPv4 5T, 805 848 pkt / 1,22 Go, **CPU 97 % idle**) **hors flowtable** ⇒
**`675-15` n'est PAS sollicité**. ⚠️ **Le programmeur du PPE n'est PAS identifié** (discriminant
restant : `bridger stop` + transfert). Détail et décodage `ib2` : `systeme-routeur.md`
§Bridge flow offload.

## 🆕 27/09/2026 — bumps de paquets : `bridger` fait, `mt76`/`mac80211` = mur backports

Mission : bumper `bridger`, `mt76`, `mac80211` (brief du 27/09). **Un seul est un bump
d'identifiant de source ; les deux autres engagent un jeu de patches.**

### ✅ `bridger` → `2a2d1261d12e` (2026-09-18) — commit **`cc09f5b123`**, ✅ poussé
Source réelle = `nbd168/bridger` (notre `PKG_SOURCE_URL`, sans `patches/`). Delta = **30
commits, 12 fichiers, userspace + BPF uniquement** (aucune API noyau) :
`bridger-bpf: fix off-by-one in skb_ptr bounds check`, `preserve vlan priority when
retagging`, `flow: fix offload ifindex truncation`, `evict the least active flow when the
offload map is full`, refonte `nl`/`device` (fuites, `resync`, fdb âgés), `nl: offload on the
outermost device of the chain first`.
**`PKG_MIRROR_HASH` = `a87c8620ff83d8a1a96b2dba5ef248a3b0ea9c4ea5cac206c05b9c7232c37320`**,
obtenu par `scripts/dl_github_archive.py` (le mécanisme *exact* qu'`include/download.mk`
emploie pour une URL `github.com`, cf. `DownloadMethod/github_archive`), puis **revérifié par
`sha256sum` indépendant** (2 mesures concordantes). Tarball 16 916 o.

🔴 **CORRECTION 27/09 (soir) — l'affirmation « prend effet au prochain build CI » était FAUSSE.**
Elle disait : « `bridger` n'est pas dans l'image ⇒ prend effet au prochain build CI (feed de
paquets) + `99-reinstall-packages` ; aucun flash requis ». Les deux premières étapes étaient
justes (hors image ⇒ il doit venir d'un paquet), la **troisième était sautée** : « la CI publie
le feed » ≠ « la CI construit `bridger` ». Constat aux **trois portes** :
- `DEFAULT_PACKAGES` : `bridger` n'y est que pour **mt7622**, absent de **filogic** (notre cible) ;
- `.config` : **aucune** ligne `CONFIG_PACKAGE_bridger` dans `build.yml` ;
- feed publié : **aucun** `bridger` dans les **2 717** chemins de `gh-pages`.

⇒ Le bump était **inerte** : committé/poussé, mais jamais compilé. **Corrigé** par le commit
**`9d88cc3e01`** (« build: select bridger in the CI config ») : `CONFIG_PACKAGE_bridger=y`
ajouté avant le 1ᵉʳ `defconfig` **et** après le 2ᵉ (comme `kmod-sched-cake`/`red`, que kconfig
y avait déjà mangés), **+ une garde** qui fait **échouer le build** si kconfig jette bridger.
Statut : ✅ **CONSTATÉ** (27/09, run **`36303547191`** = `success` sur `7ac2105d61`, 4 h 28) —
le feed porte **`packages/aarch64_cortex-a53/base/bridger-2026.09.18~2a2d1261.apk`** ; `=y` ⇒
**dans l'image** (l'artefact `immortalwrt-mt6000`, 166 Mo, est disponible). Le maillon n'est plus
inerte ; `99-reinstall-packages` (qui **saute** un paquet déjà `apk info -e`) ne l'écrasera plus.
Rollback : `git revert 9d88cc3e01 cc09f5b123`.

### 🔴 `mt76` / `mac80211` — aucun bump d'identifiant possible ; c'est un chantier de patches
**Preuve, par l'amont lui-même** (relevé API le 27/09) :

| | noyau (mediatek) | mac80211 | mt76 | patches mt76 | patches mac80211 |
|---|---|---|---|---|---|
| **nous** (`openwrt-6.18`) | 6.18 | `6.18.39` | `59676919ea` (07-01) | **33** | **184** (13 dirs, dont `mtk`/11) |
| **immortalwrt `master`** | **6.18** | **`7.2`** (`PKG_SOURCE_VERSION`) | **`be5ce791`** (09-01) | **1** | 158 (12 dirs, pas de `mtk`) |
| openwrt `main`/`master` | 6.18 | `7.2` (`PKG_HASH:6ec76a4c…`) | `be5ce791` (`d1d0f758…`) | 0 | 158 |

⇒ **Le couple « backports `7.2` + mt76 `be5ce791` » est validé sur noyau 6.18** (c'est l'état
livré par immortalwrt `master`, notre `upstream` git). Donc :
- **Pourquoi le bump du 04/09 (`575aaa1b94` → revert `3a8774b563`) a échoué** : il bumpait
  **mt76 SEUL** en gardant `backports 6.18.39`. `be5ce791` consomme la pile sans-fil **7.2**
  (action codes `d49721c2`, templates par link ID `67c5f7ae`/`254a3442`, constantes EMLSR/EMLMR
  `9abd11a8`, NAN sched). Ce n'était **pas** le noyau : c'était **l'ordre**. Le hash miroir
  correct (`d1d0f7588c5b9ceafcac341ce19dd206ed9ec106847e672ab77e48bacb57f81a`) est **déjà** dans
  notre histoire (`db7708613a`) et **confirmé** par openwrt `main`.
- **Nos patches 0029–0037 SONT le backport de ces commits** (sujets identiques, un pour un :
  `142daad2`, `498e5ee8`, `90f731f6`, `2c84469c`, `af601a72`, `b1f962a8`, `130273a9`,
  `cdc6c0d0`, `f67ffb60`) — dont `90f731f6`/`2c84469c` datés **08-18**. ⇒ le lot visé par le
  brief est **déjà présent fonctionnellement**, sous forme de patches, et **inbuildable** en
  l'état.

**Ce que coûterait la migration** (couple `7.2` + `be5ce791`) : mt76 **33 → ~1** patch ;
mac80211 **184 → ~158**, avec notre dir **`mtk` (11 patches) absente de l'amont** et nos
`9999-*`/`9602`/`9604` à re-baser. C'est un **remplacement de jeu de patches**, à faire avec
analyse de conflits patch par patch (interdit par le brief « sans analyse préalable »), puis
**une** passe CI (3 h 30). ⛔ **Rien n'a été modifié** sur `patches/`.
Rollback : néant (aucune écriture).

---

## 🆕 27/09/2026 — portage `6c03a267b0` : reproductibilité BTF des objets BPF (build-system)

Commit **`d9daf9834b`** « build: bpf: remap build paths in BTF line info », porté depuis
`pesa1234/openwrt` (OpenWrt **PR #25359**, Paul Spooren). **Rien à voir avec le noyau** :
c'est `rules.mk` + `include/bpf.mk`. ✅ **Poussé** (`9b50584834..d9daf9834b`) ; CI
**`36297814287`** lancée le 27/09 à `05:39:07Z` (~3 h 30 attendues, référence 3 h 28).
⛔ **Au 27/09 : ni flashé, ni validé live.**

### Le problème visé
`CompileBPF` appelle clang avec `-g` **sans aucune prefix-map**. Le strip retire le debug,
mais **conserve `.BTF`/`.BTF.ext`** (libbpf en a besoin) — et la *line info* de ces sections
porte le **chemin absolu** de chaque source. Un objet comme `qosify-bpf.o` dépendait donc du
répertoire de build ⇒ non reproductible (`/builder/…` vs `/tmp/rebuilderd-openwrt.XXXX/…`).
`IREMAP_CFLAGS` ne suffit pas : sans `CONFIG_REPRODUCIBLE_DEBUG_INFO` il ne pose que
`-fmacro-prefix-map` (qui laisse la line info intacte), et il est **vide** en toolchain
externe, laquelle n'a aucun pouvoir sur le clang de l'hôte.

### Le portage — **forme B**, choisie par Christophe
Amont : `fremap` (`-ffile-prefix-map`, **toujours**) + `remap_staging_dir = $(call
$(1),$(STAGING_DIR),staging_dir/$(notdir $(STAGING_DIR)))` + `IREMAP_STAGING_DIR = $(call
remap_staging_dir,iremap)` ; `include/bpf.mk` gagne `BPF_IREMAP_CFLAGS` et l'injecte dans
l'appel clang de `CompileBPF`.
⚠️ **Le bloc que le hunk 2 modifie n'existait PAS chez nous** : ni `fremap`, ni
`remap_staging_dir`, ni `IREMAP_STAGING_DIR`, ni le commentaire « A header taken from the
staging directory » (`git log -S` : vide — la brique **n'a jamais existé** sur notre branche).
Ce **n'est pas** notre fork qui dévie : `immortalwrt/immortalwrt` branche **`openwrt-6.18`**
est **exactement comme nous** ; `IREMAP_STAGING_DIR` (et ses consommateurs
`include/package.mk:42`, `include/kernel.mk:104-105`) n'existe que sur **master**
(ImmortalWrt et OpenWrt). ⇒ Le patch amont **ne s'applique pas verbatim**.
**Forme B retenue** : `fremap` + `remap_staging_dir` dans `rules.mk`, **`IREMAP_STAGING_DIR`
OMISE** (aucun consommateur local ⇒ aucune variable morte, une ligne de moins que l'amont).

### Vérifications (3 axes indépendants)
1. **Forme** : `git apply --check` **rc 0**, **aucun offset**, deux hunks « appliqués
   proprement ». `17 insertions / 1 suppression`.
2. **Sémantique make** : lignes **réellement extraites des fichiers** puis évaluées par
   `make` ⇒ `-ffile-prefix-map=<PKG_BUILD_DIR>=<notdir> -ffile-prefix-map=<STAGING_DIR>=staging_dir/<notdir>`.
   Rejoué avec `CONFIG_EXTERNAL_TOOLCHAIN=1` (`iremap` **non défini**) ⇒ même résultat : notre
   code n'appelle **jamais** `iremap`.
3. **Identité amont** : `include/bpf.mk` → blob **`82025eb9a92347915ca6f422b9dd6b97df7b892b`**
   = **hash post-image exact** du commit amont ⇒ fichier **byte-identique**. `rules.mk` →
   `2da2d90c06` (≠ amont `82b83dcc55`) : l'écart est **la seule ligne omise** (`IREMAP_STAGING_DIR`),
   `grep -rn IREMAP_STAGING_DIR` ⇒ **0 occurrence** dans le dépôt.

### Rollback
Deux fichiers **trackés** ⇒ `git revert d9daf9834b` (aucun `.bak` règle 20 dû : **aucune**
connexion SSH dans cette session, rien de live touché).

### À savoir
- Le commit amont porte un `Signed-off-by: Paul Spooren` (+ `Link:` vers le PR #25359),
  conservés ; `Co-Authored-By: Claude` ajouté (convention des commits du fork).
- Le commit de la série précédente (**Gemtek**, `9b50584834`) n'est **plus le tip flashé** —
  ⛔ **périmé** (tip = **`7ac2105d61`**, flashé `r41038`, cf. section du haut).

---

## ⛔ 25/09/2026 — RÉGIME D'OFFLOAD : plus AUCUNE flowtable (état **PÉRIMÉ le 27/09**)

> ⛔ **PÉRIMÉ** : le live du **27/09** porte au contraire un offload **ARMÉ** (SFO routé +
> `fb` 7 ports avec `flags offload` — flag **COSMÉTIQUE**, `fb` porte **0 octet**, cf. section du
> haut). Cette section ne décrit plus l'état courant —
> elle est conservée pour la **traçabilité** de la décision du 25/09.

**Relevé live** (25/09 `18:40`, uptime 8 min, image `r41031-9b50584834`) : `flow_offloading`
**absente** de `firewall.@defaults[0]` **et** `bridge_flow_offloading='0'` (+ `_hw='1'`, sans
effet) ⇒ `nft list flowtables` ne rend que des tables **VIDES** (`inet fw4` **et**
`bridge fw4`) ⇒ **ni `ft` ni `fb` : le datapath n'est pas offloadé du tout** (tout par le
chemin lent, donc par `cake_mq`).

✅ **DÉCISION DE CHRISTOPHE, 25/09/2026** — verbatim : « **on n'y touche pas** ». ⇒ L'état est
**voulu** : ne pas le signaler comme une non-conformité, ne pas le « corriger », **ne pas
enquêter**. ⚠️ « Régime de référence = SFO (`flow_offloading='1'`) » n'était vrai que jusqu'au
**24/09** ; la règle 6 garde son contrôle pour le cas où l'offload est **réarmé** (cible SFO),
mais l'**absence** d'offload n'est **pas** un écart.

⚠️ **Fait conservé** : la config **livrée** par le paquet porte `flow_offloading 1` +
`flow_offloading_hw 1` (patch `001`, hunk sur `root/etc/config/firewall`) ; leur absence du
live est donc un **retrait**, pas un défaut de livraison — et **il est voulu**. Les bascules
et disparitions observées les 23-24/09 ne sont donc **plus un chantier ouvert**.

## ✅ PORTÉ (3 sur 4) — `Gilly1970/Gemtek-W1700K-6.18` (25/09/2026)

**Issue (25/09, soir)** : **commit `9b50584834`** (`files:` — 3 fichiers, 79 insertions) :
`etc/hotplug.d/net/50-flow-offload-wifi` (**adapté**, cf. infra), `etc/hotplug.d/net/50-nf-bridge-call`
et `etc/sysctl.d/13-nf-bridge.conf` (verbatim ; `0755` sur les 2 hotplugs). `packet-steering.uc`
**rejeté** (item 4 infra). ✅ **Poussé, construit** (CI `36138054889`, `success`, 25/09 `16:26:16Z`,
≈ 3 h 28) **et FLASHÉ le 25/09** ⇒ live **`r41031-9b50584834`**. **Relevé post-flash** : les
3 fichiers sont **intacts** (sha256 live = repo) ; `50-flow-offload-wifi` **silencieux** dans
`logread` ⇒ le gate `bridge_flow_offloading` fait bien un **no-op** (aucune relance fw4, aucun
WARNING) ; les 2 clés `bridge-nf-call-*` sont à `1` (et `1` sur `br-lan`). ⚠️ Réserve : sans
`fb`, cette activation bridge-nf ne sert aucun offload et fait traverser netfilter aux trames
pontées.

Décision de Christophe : garde-fou de l'item 1 corrigé (`ft`→`fb` — **3 occurrences**, pas 2 :
l.21, l.34 **et** l.37, le contrôle post-reload, dont l'oubli aurait fait tomber systématiquement
dans le `else`, donc le WARNING) **+ gate `bridge_flow_offloading`** repris de l'idiome du patch
`003`. Raison du gate : il a **déclaré `bridge_flow_offloading='0'`** (non relevé) ; or à `'0'`,
`resolve_bridge_devices()` (`fw4.uc` l.36-37 du patch `003`) sort tôt ⇒ **aucune `table bridge
fw4`** ⇒ le contrôle post-reload ne peut pas réussir et le WARNING part à **chaque boot**, le
`ft`→`fb` seul ne suffisant donc pas. Le gate rend le hotplug no-op à `'0'` et actif à `'1'`.

**Demande** : porter 4 fichiers depuis `Gilly1970/Gemtek-W1700K-6.18` (branche `main`) dans
`~/iwrt-2512/files/`, sans modifier leur contenu, puis committer. Téléchargement par l'**API
GitHub `contents?ref=main`** (raw donnait un 404 intermittent), intégrité prouvée par
`git hash-object` contre le blob du tree.

**Décision de Christophe (25/09, matin)** : backlog ⇒ « les obstacles identifiés sont réels et
nécessitent chacun un chantier propre ».

| # | Fichier | Verdict |
|---|---|---|
| 1 | `etc/hotplug.d/net/50-flow-offload-wifi` | ✅ **PORTÉ** (adapté : `ft`→`fb` ×3 + gate `bridge_flow_offloading`) |
| 2 | `etc/sysctl.d/13-nf-bridge.conf` | ✅ **PORTÉ** verbatim (knobs globaux) |
| 3 | `etc/hotplug.d/net/50-nf-bridge-call` | ✅ **PORTÉ** verbatim (redondant avec 2, qui annule son scoping br-lan) |
| 4 | `usr/libexec/network/packet-steering.uc` | ⛔ **REJETÉ** |

### Item 4 — REJETÉ, et c'est un fait, pas une affaire de config

Notre `packet-steering.uc` est **byte-identique à `openwrt/openwrt@main` SAUF 2 lignes**
(le fallback `mt76-tx (phy\d+)`, cf. `sha1 b963beaf…` après retrait), introduites par
l'amont `a205a5734e` (nbd, 12/04/2024). L'item 4 **retire ces 2 lignes**.

Elles ne sont **pas du code mort** — prouvé **live le 25/09** (routeur up 3 h 43) :

```
      1 mt76-tx phy0
      5 napi/mtk_eth-0
      6 napi/phy0-0
```

- `mt76-tx phy0` = **PID 1468**, kthread, pile `__mt76_worker_fn+0x100/0x114 [mt76]`.
- Nom **composé**, pas littéral : `mt76-util.h:71` →
  `kthread_run(__mt76_worker_fn, w, "mt76-%s %s", name, wiphy_name())`, appelé par
  `mt76-mac80211.c:792` avec `"tx"` ⇒ `mt76-tx phy0`.
  ⚠️ **Le littéral `mt76-tx` n'existe nulle part dans la source** ⇒ un grep du nom observé
  ne peut rien trouver (erreur commise **2×** le 25/09, cf. auto-mémoire).
- **Aucun autre motif ne capte ce thread** ⇒ le retrait le laisse **sans affinité**.

**Valeur réelle de l'item 4, à conserver** : il répartit les **6 × `napi/phy0-0`** un par CPU
— ils partagent tous le même nom (id `0`), donc `assign_dev_cpu` les **empile aujourd'hui sur
un seul CPU**. ⇒ **Portage correct = ses AJOUTS, sans le retrait** — chantier à part,
**relecture ligne à ligne avant toute écriture**.

### Items 1/2/3 — les 2 obstacles réels

- **Item 1** : notre image livre **déjà** `50-fw4-bridge-reload` (patch `firewall4` `003`).
  Deux hotplugs `50-*` rechargeant fw4 au boot = **double reload**. Son apport propre :
  couvrir une interface WiFi placée en **zone** (donc dans `ft`) — cas que le nôtre ne couvre
  **pas** (il sort faute de `brport`). ⇒ **étendre le nôtre**.
- **Items 2/3** : redondants **entre eux** (même effet, `sysctl.d` vs sysfs). Ils renversent
  un défaut amont **délibéré** : `kmod-br-netfilter` livre les trois
  `net.bridge.bridge-nf-call-*` à **`0`** (`package/kernel/linux/files/sysctl-br-netfilter.conf`),
  et un `13-` **gagne** sur le `11-` (ordre lexical, `etc/init.d/sysctl:41`). Coût : le trafic
  **ponté** repasse par la chaîne forward netfilter. ⇒ **arbitrage conscient**, pas un
  copier-coller.

### Ne pas faire

- ⛔ Ne **pas** retirer le fallback `mt76-tx (phy\d+)` de `packet-steering.uc` — ni par
  l'item 4, ni par un « nettoyage de dérive » (failli le 25/09).
- Mécanique si portage : `/files` est **gitignoré** (`.gitignore:16`) ⇒ **`git add -f`
  obligatoire**, sinon la CI ne voit rien.

---

## 🆕 22/09/2026 — portage amont `6daa7bbe` : `firewall4` durcit le bridge offload (patch `003`)

**Demande explicite de Christophe** (22/09, GO donné après DRY-RUN + présentation du diff
complet). **État : posé dans le dépôt, NON commité, NON construit, NON flashé.**

### Origine et motivation
- **Commit amont** : `6daa7bbe61a5fdaa90af438ca701e167a84b278d` — *« firewall4: harden bridge
  offload configuration and lifecycle »* (Daniel Pawlik, 22/09/2026).
- 🔑 **Notre patch `002-add-bridge-flowtable-support.patch` EST la version antérieure que ce
  commit durcit** : l'amont réécrit `resolve_bridge_devices` en supprimant *exactement* les
  lignes que notre 002 avait introduites. Ce n'est pas un patch parallèle, c'est son
  successeur.
- **Recouvrement avec la série noyau `675-01→14` : AUCUN.** `675-*` vit dans
  `target/linux/generic/pending-6.18/` (netfilter noyau) ; `6daa7bbe` ne touche que
  `package/network/config/firewall4/` (userspace). Vérifié sur la liste de fichiers du
  commit, pas supposé.

### Vérifications préalables
- `target/linux/mediatek/filogic/base-files/etc/hotplug.d/net/50-fw4-bridge-reload` :
  **déjà supprimé** par notre `8eed714c31` (19/09) — même fichier, même contenu (19 lignes)
  que celui que l'amont supprime. Le fichier airoha (`an7581`) est également **absent** de
  l'arbre. ⇒ **les 2 suppressions du commit amont sont déjà satisfaites**, rien à retirer.
- `firewall4` : `PKG_RELEASE:=2`, source pinnée `b6e5157527d361f99ad52eaa6da273cb0f2dfd59`
  (2025-03-17), `PROJECT_GIT` = `openwrt/firewall4` (**pas** `immortalwrt/firewall4`, 404).

### DRY-RUN (dans `/tmp/fw4-port`, hors dépôt)
Source pinnée récupérée en **4 fichiers individuels** (`raw.githubusercontent`, règle 7) :
`root/usr/share/ucode/fw4.uc`, `root/usr/share/firewall4/templates/ruleset.uc`,
`root/sbin/fw4`, `root/etc/config/firewall`. Pile rejouée `001` → `002`, puis patch amont.
- **Résultat brut** : tous les hunks passent, **mais** offsets `2/21/51/56` **et
  `Hunk #4 … fuzz 2`** ⇒ 🔴 **ancre périmée** (même leçon que le bump noyau). **Cause
  identifiée** : notre patch `001` (fullcone) insère un bloc `if (!nft_try_fullcone())` entre
  `delete defs.syn_flood;` et `this.state.defaults = defs;` — pile là où l'amont place son
  contexte. Les offsets seuls viennent de l'empilement de nos propres patches ; **le fuzz,
  non**.
- **Correctif** : patch **ré-ancré** en régénérant un `diff -u` contre **notre** arbre
  (contenu amont intégralement préservé, `From:` / `Subject:` / `Signed-off-by:` conservés).
- ✅ **Contre-épreuve** : `patch --dry-run` sur un arbre propre `base+001+002` ⇒ **rc 0,
  0 offset, 0 fuzz**, 4 fichiers / 9 hunks.

### Ce qui a été écrit (2 fichiers, tous deux **trackés** ⇒ rollback = `git`)
- ➕ `package/network/config/firewall4/patches/003-harden-bridge-offload-lifecycle.patch`
  — md5 `80354d9deafd8b6e4bcb2b19bbe0dfaa`, 5 779 octets. Numéroté **`003`** (l'amont le
  nomme `002`, numéro **déjà pris** chez nous) — même motif que `32496f5122` pour le `001`.
- ✏️ `package/network/config/firewall4/Makefile` : **`PKG_RELEASE:=2` → `:=3`**.
  ⚠️ **3**, pas **4** : l'amont bump `3→4` sur *sa* lignée ; le numéro est relatif à notre
  arbre.

### Contenu du portage — 4 fichiers
1. `fw4.uc` — `nft_try_hw_offload(devices, family)` (`family ||= 'inet'`, test HW en famille
   `bridge`) ; `resolve_bridge_devices()` **sans argument** : récursion sur les `lower_*`,
   ne retient que les devices ayant `brport` (donc **jamais le master**), garde les VLAN
   esclaves d'un bridge, `sort(uniq())`, sonde le HW bridge et retombe en software ;
   nouveaux `defs` `bridge_flow_offloading` / `bridge_flow_offloading_hw`, **hérités** de
   `flow_offloading` / `flow_offloading_hw` s'ils ne sont pas posés.
2. `ruleset.uc` — appel sans argument ; le `flags offload` de `fb` dépend désormais de
   `bridge_flow_offloading_hw` (plus de `flow_offloading_hw`).
3. `sbin/fw4` — `fw4 stop` supprime **aussi** `table bridge fw4` (avant : `inet fw4` seule).
4. ➕ `root/etc/hotplug.d/net/50-fw4-bridge-reload` **livré par le PAQUET `firewall4`** :
   garde réelle (`nft -j list flowtable bridge fw4 fb` → `jsonfilter` → `grep -Fxq`), attente
   **bornée à 10 s** de l'appartenance au bridge, **file d'attente sous verrou** (pas de
   `flock -n` qui perd l'événement), relecture de l'état sous le verrou `fw4.lock`.
   ⚠️ Mode 644 après application du patch : **sans conséquence**, `/sbin/hotplug-call` fait
   `. $script` (sourçage, pas d'exécution directe).

### 🔴 Conséquences — à savoir avant flash
- **Datapath** : la flowtable `fb` passe de `devices = { br-lan }` aux **ports membres
  résolus**. Traçé dans la source : `related_physdevs` est rempli avec `net.physdev`
  (`fw4.uc:2136-2148`) et notre `fb` live valant `br-lan` **prouve** que `physdev` = `br-lan`
  ici ; l'ancien code poussait tout device ayant `/sys/class/net/X/bridge` (⇒ **le master**),
  le nouveau ne retient que ceux ayant `brport` (⇒ **les membres**). C'est le but affiché du
  commit (« le master du bridge pouvait rester en software »). **À re-valider en datapath
  après flash**, jamais avant (règle 22).
- **SFO préservé (règle 6)** : ton live = `flow_offloading='1'` + `flow_offloading_hw`
  **absente** ⇒ héritage = bridge offload **ON**, bridge HW **OFF**. Rien à changer dans la
  config, aucun `hw` armé.
- **`8eed714c31` — question CLOSE, malgré les apparences.** Le fichier
  `/etc/hotplug.d/net/50-fw4-bridge-reload` **revient** après flash, mais : (a) *autre
  paquet* (firewall4, pas `base-files` mediatek), (b) *autre contenu* (plus de
  `case "${DEVICENAME}" in phy*-ap*`, plus de `sleep 2` fixe), (c) **garde vivante** — elle
  ne pouvait jamais matcher avant (notre `fb` listait le master), elle le peut désormais.
  ⇒ Notre retrait était **juste à l'instant où il a été fait** ; il ne couvre simplement pas
  le nouveau fichier. **Ce n'est pas une réouverture du chantier, c'est un remplacement.**
  Les deux entrées correspondantes de `CLAUDE.md` ont été corrigées.
- **Aucune action routeur** n'a été faite pour ce portage (règle 12) : aucun backup règle 20
  côté `/etc` n'est requis, le changement est purement dans l'arbre de build.

### Rollback
`git checkout -- package/network/config/firewall4/Makefile` + `rm` du patch `003`
(les deux fichiers étant trackés, `git status` les liste). Le patch amont n'est **pas**
appliqué au routeur : rien à défaire côté live.

### ✅ Résultat live — 22/09/2026, après flash de l'artefact `35721554181`
Poussé (`55825c2e3b`) puis construit : CI **`35721554181`, `success`** (11:27→14:23Z, 2 h 56),
artefact `immortalwrt-mt6000` (176 237 628 o), `gh-pages` **`c79ae07a`**. Preuve du portage
dans les paquets publiés : **`firewall4-2025.03.17~b6e51575-r3.apk`** (`r3` = notre
`PKG_RELEASE:=3` ; le run précédent publiait `r2`).

Christophe a flashé l'artefact (uptime 7 min au relevé de 16:36). **Les deux attendus du
portage sont vérifiés** :
- **Le patch est bien dans l'image** : fw4 **reconnaît** `bridge_flow_offloading` — aucune
  ligne « unknown option » au `fw4 reload`, alors que le même reload signale par exemple
  `unknown option 'masq'`. Une option née du patch `003` ne peut être reconnue que par le
  fw4 patché.
- **Le datapath a bien basculé** : `nft list flowtables` → `fb`
  `devices = { "lan1", "lan2", "lan3", "lan4", "lan5", "phy0-ap0", "phy1-ap0" }`, **exactement
  `ls /sys/class/net/br-lan/brif/`** — donc les **ports membres**, plus `br-lan`. `ft` reste
  `devices = { br-lan, eth1 }`. **Aucun `flags offload`** sur les deux ⇒ **SFO conservé**
  (règle 6).

**Réglage posé explicitement** (choix de Christophe, 22/09) sur `firewall.@defaults[0]` —
la paire d'options est **globale à tous les ports du bridge**, fw4 n'a pas de réglage par
interface :
```
option bridge_flow_offloading '1'
option bridge_flow_offloading_hw '0'
```
Backup règle 20 : `/etc/config/firewall.bak-20260922`, 3307 o, md5
`165c1997c8329c84cc6a27d1f9bc77a8`. Cible : **SFO sur le bridge, aligné sur eth1**.
Rollback live : reposer `bridge_flow_offloading='0'` (la table `fb` disparaît) ou revenir à
l'héritage en retirant les deux options, puis `uci commit firewall` + `fw4 reload`.

⚠️ **Bruit du `fw4 reload`, sans rapport avec le portage** : `unknown option 'masq'` (option
préexistante de la config de Christophe, fw4 l'ignore — **pas de relevé d'avant** pour dire
si le message est nouveau) et `bcp38 specifies unreachable path '/usr/lib/bcp38/run.sh'`
(paquet installé sans ses scripts).

---

## 🆕 18/09/2026 — rebase noyau 6.18.44 → 6.18.52, fusion dans `openwrt-6.18`, CI lancée

**Chantier mené en session, sur validation explicite à CHAQUE étape (règles 3 et 5).**

- **Branche `bump-6.18.52`** : **6 commits** `6a2a4ab98b` → `fb83c59137` — le bump
  (`kernel: bump 6.18 to 6.18.52`), **3 commits de refresh** des patchs, le portage
  netfilter **`699-*`**, puis l'**alignement de la série `675-*`** sur le tip du PR #24038.
- **Fusion en fast-forward** dans `openwrt-6.18` : `20cb8de79f` → **`fb83c59137`**, poussée.
  `openwrt-6.18`, `bump-6.18.52`, `origin/openwrt-6.18` et `origin/bump-6.18.52` portent le
  **même sha** `fb83c591374d1f61f282a5dc3759e3b0653d2aa1`.
- **CI relancée** — workflow **`dispatch-only`**, un push n'enclenche **rien** : **run
  35387580353** sur `fb83c59137`.
  🔴 **VERDICT : ÉCHEC.** Point d'arrêt = `737-02` hunk #5 ⇒ `toolchain/kernel-headers`
  (`Error 1` / `Error 2`). **Cause** : le rebase avait sauté `.44 → .52` **d'un bloc**, sans
  rejouer les **9 commits amont de rafraîchissement de patches** (`.45` → `.52`) ⇒
  **54 fichiers de l'arbre restés à l'état `.44`**, dont `737-02` que l'amont a réécrit
  (`.num_available_pcs` → `.num_possible_pcs`, cycle de vie PCS déplacé de
  `phylink_start/stop()` vers `phylink_create/destroy()`). Défaut **du rebase**, pas de
  l'amont. ⚠️ L'étape `Deploy packages to gh-pages` **force-push** le dépôt de paquets de
  production ; elle n'a **pas de `if:`** mais reste conditionnée par le succès des étapes
  précédentes ⇒ **build rouge = gh-pages intact** (vérifié : étape sautée).
- **CORRECTIF — commit `3d1c7b46a1`** (« kernel: realign the 6.18 patch tree on the upstream
  .52 refresh »), poussé : rejeu des 9 rafraîchissements sur les **seuls** fichiers
  **byte-identiques à l'amont en `.44`** (= retard amont pur, aucun travail de la fourche) ⇒
  **62 fichiers alignés, 62/62 vérifiés par empreinte sur `openwrt@ddbf9c8557`**,
  **138 patches de la fourche intacts** (garde-fou `s44 == notre blob`, appliqué par
  construction). 67 fichiers au total (+5265/−2321) : 27 réécritures sur place, 27
  suppressions, 1 renommage (`799-v7.0-mtd-physmap…` → `440-v7.0-…`, blob
  `4aac6430f2d1…` identique), familles **phylink `737-*`** et **`mxl862xx` (`760-*`/`781-*`)**
  réalignées. Dont **`500-gsw-rtl8367s-mt7622-support.patch` supprimé** (retiré par l'amont
  `70c61a29e5`) — ⚠️ `mediatek/mt7622/config-6.18` sélectionne encore
  `CONFIG_RTL8367S_GSW=y`, **inerte pour filogic** (`config-6.18:476` : `# … is not set`).
- 🔴 **2ᵉ ÉCHEC CI — run `35402808190` sur `3d1c7b46a1`** (`Build firmware` →
  `toolchain/kernel-headers`), **cause DISTINCTE de la 1ʳᵉ** :
  `pending-6.18/891-usb-xhci-handle-port-events-when-there-is-one-roothub.patch` rend
  `Hunk #1 FAILED at 2026` dans `drivers/usb/host/xhci-ring.c`, puis
  `ERROR: toolchain/kernel-headers failed to build.`
  **Cause** : le correctif que ce patch pose est **déjà dans le noyau 6.18.52** —
  `v6.18.44:2029` porte `… && xhci->shared_hcd == NULL`, `v6.18.52:2043` porte déjà
  `… && xhci_get_usb3_hcd(xhci) == NULL`, soit exactement la transformation demandée ⇒
  le hunk n'a **plus rien à modifier** ⇒ patch **obsolète**. Patch **de la fourche** (absent
  d'`openwrt@ddbf9c8557` en `.44` comme en `.52` ; ajouté par `f6bc2a3b29`, auteur Semih
  Baskan, il ne concerne que **Broadcom Northstar** — pas notre MT7986A).
  - **CORRECTIF — commit `77411b05fc`** (« kernel: drop the xhci single-roothub patch,
    fixed upstream in 6.18.52 ») : **suppression** de ce seul fichier — **1 hunk, 1 fichier**,
    donc rien d'autre n'est perdu. Poussé ; **CI run `35411939736`**.
  - ⚠️ **Jumeau `pending-6.12/891-*` laissé intact** (posé par le même commit `f6bc2a3b29`) :
    la CI ne construit que `mediatek/filogic` (`target/linux/mediatek/Makefile:11`
    `KERNEL_PATCHVER:=6.18`) ⇒ **rien ne l'exerce**, il ne peut pas faire échouer ce build.
    Sa validité sur noyau 6.12 **n'a pas été vérifiée** — question ouverte, non traitée.
  - ⚠️ `Deploy packages to gh-pages` **sautée** ⇒ **flux de production intact**.
  - **Vérification indépendante** : harnais local de DRY-RUN (rejoue **toute** la pile,
    fichier par fichier, ordre exact du build `backport-6.18` → `pending-6.18` → `hack-6.18`
    → `mediatek/patches-6.18`, tri lexical — **aucun des 4 dossiers n'a de `series`** —
    avec `patch -f -p1`, fuzz 2 comme `scripts/patch-kernel.sh:40`) :
    | bras | jeu de patches | noyau | fichiers | échecs |
    |---|---|---|---|---|
    | **témoin** | `20cb8de79f` (dernière CI verte) | `v6.18.44` | 60 | **0** |
    | mesure | `3d1c7b46a1` (avant correctif) | `v6.18.52` | 60 | **1 — `891-*`, hunk #1 @2026** |
    | post-correctif | idem, `891` exclu | `v6.18.52` | 59 | **0** |
    Le bras témoin rend 0 là où 0 est attendu ⇒ le harnais n'a **pas de faux négatif** ;
    il reproduit la CI **au hunk et à la ligne près**.
  - **Angle mort vérifié** : aucun fichier **créé** par un patch n'est modifié par un second.
    Les 20 cas « créés puis modifiés » (familles `mxl862xx`, `rtl8365mb`, PCS) appartiennent
    tous à des patches **de l'amont**, hors de nos 66 fichiers ⇒ le `continue` du harnais sur
    les fichiers créés (6 cas) ne masque rien.
  - ⚠️ **La « liste de suspects » d'un 1er DRY-RUN était un ARTEFACT** : son parseur de
    sections ne découpait pas sur `+++ b/<path>` et fusionnait tous les fichiers d'un patch
    **quilt-style** dans le premier ⇒ échecs bidons (`include/net/tcp.h` « Hunk #2 FAILED at
    4141 » sur ~600 lignes). **Disculpés** : `650-netfilter-add-xt_FLOWOFFLOAD-target.patch`,
    `710-sch_cake-sync_time-debugfs`, `721-net-add-packet-mangeling` (tous **`hack-6.18`**,
    donc **jamais atteints** par la CI, mais harnais OK) ; `699`, `708-01`, `708-02`, `731`,
    `739-05`, `812` (tous `pending-6.18`, triés **avant** `891` — qui est l'entrée **n°211**
    du dossier, juste après `890-*` — donc **franchis sans erreur par la CI elle-même**).
    ⚠️ Le « voisinage chaud » `699`/`708`/`675` est ainsi **disculpé par la CI** :
    `net/netfilter/nf_flow_table_path.c` est touché par **7** patches (`675-03/04/11/13`,
    `699`, `708-01`, `708-02`), `nf_flow_table_core.c` par **4** — tous passés.
- 🔴 **LEÇON STRUCTURELLE 1** : **sauter une version de noyau saute les rafraîchissements de
  patches intermédiaires** ⇒ après tout bump, **aligner l'arbre de patches sur le tip amont
  du noyau visé**, jamais sur celui d'où l'on part. Notre `LINUX_KERNEL_HASH-6.18.52`
  (`2b69564f7d4f…`) étant **byte-identique à celui d'`openwrt/openwrt`** — et immortalwrt
  n'ayant **aucune** branche 6.18 (`master`, 21.02, 23.05, 24.10, 25.12) — **c'est le
  rafraîchissement d'`openwrt` qui fait foi**.
- 🔴 **LEÇON STRUCTURELLE 2 — la garde d'alignement est AVEUGLE aux patches de la FOURCHE** :
  ne toucher qu'aux fichiers **byte-identiques à l'amont en `.44`** ne détecte **pas** un
  patch **maison** dont le correctif a été fusionné en amont **entre `.44` et `.52`**. Pour
  ces patches il n'existe **aucun arbre amont 6.18 de référence** (immortalwrt n'en a pas) ⇒
  le fix amont les **invalide silencieusement**, et ils échouent **au build**, pas avant.
  ⇒ **rejouer TOUTE la pile, fichier par fichier**, dans l'ordre exact du build, et
  **valider le harnais par un bras témoin** (jeu de la dernière CI verte sur SON noyau).
- ⚠️ **Ce que la CI NE prouve PAS** : elle meurt au **premier** échec ⇒ les dossiers
  appliqués **après** le point de mort ne sont **jamais** exercés. Ici elle mourait dans
  `pending-6.18` ⇒ **`hack-6.18`** et **`mediatek/patches-6.18`** n'ont **jamais** été
  atteints sur `.52`. Un build vert ne vaut donc que pour ce qu'il a effectivement franchi.
- **NON FLASHÉ** : le firmware en production reste **r41005-`20cb8de79f`**.
- Ce chantier fait passer le noyau de **6.18.44 à 6.18.52** et apporte la **première
  compilation de `699-*`** (absent du run 35027512595) — ⚠️ **toujours pas obtenue à ce
  stade** : les deux CI meurent à l'étape `toolchain/kernel-headers`, **avant toute
  compilation de modules**. ⚠️ Nuance : `699-*` **a bien été *appliqué*** par le run
  `35402808190` (trié avant `891`) — c'est la **compilation** qui n'a jamais été atteinte.
  C'est la relance sur `77411b05fc` qui l'apportera, ou révélera l'échec suivant.
- Détail technique (les 8 fichiers `675-*`, effets de bord mesurés sur `699`/`708-*`,
  état du PR #24038) : → `patches-fork.md` §18/09/2026.
- **Dette documentaire soldée le 18/09** : `CLAUDE.md` portait encore le tip `20cb8de79f`
  comme tip courant, et la mention « série `675-*` **en 1:1 avec le PR** » — **périmée**
  depuis le force-push de `chbgdn` (6 fichiers sur 14 identiques avant alignement).

### 🔴 3ᵉ ÉCHEC CI — run `35411939736` sur `77411b05fc` — cause : **MON réalignement**
- `Build firmware` → **`target/linux/mediatek/patches-6.18/173-dts-mt7988a-Add-built-in-ethernet-phy-firmware-node.patch`**,
  `Hunk #1 FAILED at 418` dans `arch/arm64/boot/dts/mediatek/mt7988a.dtsi`.
- **Cause racine** : le commit **`3d1c7b46a1`** (« realign the 6.18 patch tree on the
  upstream .52 refresh ») a importé les versions **`.52` d'`openwrt@ddbf9c8557`** de **`173`**
  **et `188`**. Or le **contexte** de ces deux patches avait été **décalé en amont** par des
  patches **frères** que la fourche **ne porte pas** — notamment
  **`046-v6.19-arm64-dts-mediatek-mt7988a-bpi-r4-pro-add-dts.patch`**, qui ajoute le label
  **`ssusb0:`** devant `usb@11190000` dans `mt7988a.dtsi` et **trie avant `173`**.
  ⇒ le `.52` amont de `173` attend `ssusb0: usb@11190000 {`, notre arbre a `usb@11190000 {`
  (vérifié : `.44:421` **et** `.52:421` portent la forme **sans label**) ⇒ **hunk insoluble**.
  Corollaire : la CI verte du `20cb8de79f` portait donc **forcément un `173` différent**.
- 🔴 **LEÇON STRUCTURELLE 3 — le réalignement au niveau FICHIER est INSUFFISANT** : prendre
  le fichier `.52` d'un patch amont n'est correct que si **son voisinage** n'a pas été
  déplacé par un patch frère absent. Il faut apparier par le **jeu de changements**
  (le patch + ses dépendances d'ordre), et **rejouer chaque hunk** sur la base vanilla —
  jamais copier le fichier. La garde « byte-identique à l'amont en `.44` » (leçon 2) **ne
  couvre pas** ce cas : `173`/`188` **étaient** byte-identiques en `.44`, c'est bien pour
  cela qu'ils ont été réalignés.
- **CORRECTIF — commit `cd7302ad2e`** (« mediatek: revert two patches the .52 realignment
  broke ») : retour aux blobs **`.44`** de `173` (`bbc18bb123…`) et `188`
  (`b075a1d0be…`) ; 2 fichiers, 5 insertions / 5 suppressions. ⚠️ L'échec sur **`188`**
  était **latent** — il n'a **pas** été attendu : il a été trouvé par **rejeu**, `188`
  triant **après** `173` et la CI mourant au premier échec.
- **BALAYAGE EXHAUSTIF « mêmes erreurs ailleurs ? » (19/09)** — 4 angles :
  1. **Analyse de rayon d'impact CROISÉE** (`blast2.py`, ordre-aware, **inter-dossiers**) :
     **21 paires** (patch amont **absent** trié **avant** un patch **réaligné**, touchant le
     **même** fichier noyau) — vs 9 en intra-dossier. ⇒ **6 fichiers** noyau désignés :
     `phy_device.c`, `include/linux/phy.h`, `realtek_main.c`, `mtd/nand/spi/core.c`,
     `mt7988a.dtsi`, `mediatek/Makefile` — **tous rejoués, 0 échec**.
  2. **Rejeu de TOUT `mediatek/patches-6.18`** : **133 fichiers, 133 OK, 0 échec,
     0 non-testable** (bases vanilla `.52` récupérées fichier par fichier, 30 `404`
     **légitimes** = fichiers *créés* par un patch).
  3. **Comparaison `files-6.18` à l'amont, au niveau blob** (API git trees récursive) :
     **13 vs 13**, aucun manquant, aucun en trop.
  4. **Balayage au niveau SYMBOLE** (définitions réelles : `#define` + définitions de
     fonctions) : **92** définitions introduites par les patches amont **absents** ;
     **2** réutilisées par un patch réaligné — `rtl826x_phy_patch_sds_get/set`
     (`742` ← défini par `743-*` amont absent). 🔎 **FAUX POSITIF vérifié** : le `742` **amont**
     (`ddbf9c8557`) porte **6** occurrences comme le nôtre — il **définit lui-même** ces
     fonctions en `static` (`phy_patch_rtl826x.c`) ; le `743` amont ne fait que les
     **dé-staticiser/exporter** (`-static int` → `+int` + prototypes .h) pour un SerDes
     RTL8261N **qu'on ne porte pas**. ⇒ **aucun symbole indéfini**. Un 1er heuristique
     (`symbols.py`) avait été **écarté comme inexploitable** (il attribuait `ARRAY_SIZE`,
     `container_of`, `GENL…` — des macros *utilisées*, pas *définies*).
- ⚠️ **LIMITE HONNÊTE DE LA COUVERTURE** — deux niveaux, à ne pas confondre :
  - **APPLICATION (prouvée)** : tout ce qui **précède** `mediatek/173` est prouvé **par la
    CI** (le run a franchi `backport` → `pending` → `hack` → `mediatek/173`) ; le reste est
    prouvé **par rejeu** (133/133 + les 6 fichiers du rayon d'impact). Les 468 fichiers
    génériques non rejoués sont **déjà couverts par la CI** ⇒ les rejouer serait redondant
    (et heurterait l'esprit de la règle 7).
  - **COMPILATION (non prouvable hors CI)** : un patch peut **s'appliquer proprement et ne
    pas compiler** (symbole appelé mais absent, signature changée entre `.44` et `.52`). Le
    balayage de définitions (angle 4) traite **une** sous-classe de ce risque et rend
    **zéro** hit réel ; une **dérive de signature** `.44`↔`.52` n'a **pas** pu être testée
    (le cache `.44` ne contient qu'**1** fichier) ⇒ **seule la CI tranche**.
- **État** : `cd7302ad2e` = **LOCAL, NON POUSSÉ, NON FLASHÉ** ; **CI non relancée**
  (le dispatch **force-push `gh-pages`**, irréversible ⇒ accord explicite requis, garde-fou 5/6).

### ➕ Port de l'amont `db25d82` — commit `7feabfea4f` (19/09/2026)
- **Objet** : porter `db25d82` (« generic: refresh kernel 6.18 patches », PR #24038,
  chbgdn) et lui écrire un message de commit **exact** pour **notre** arbre.
- 🔴 **Le brief annonçait 6 fichiers — `db25d82` en touche 20** : les **14 `675-*`**
  (déjà byte-identiques chez nous depuis `fb83c59137`) s'ajoutent aux 6 listés.
- **État mesuré** (`patch -R --dry-run` = déjà appliqué ? / `-f --dry-run` = s'applique
  encore ?) : **14 déjà identiques** · **4 mécaniques** (`699`, `700`, `721`, `731` —
  ancres `@@` seules, + la ligne `From 0000… Mon Sep 17 00:00:00 2001` pour `699`/`700`) ·
  **2 divergents** (`650`, `915-01`).
- 🔎 **DÉCOUVERTE — nos ancres `@@` étaient PÉRIMÉES, et `patch` le cachait.** Notre refresh
  (`e4be351340`, `91bd22973c`) a tourné **avant** l'alignement de la série `675-*`
  (`fb83c59137`) ⇒ ses numéros **ne comptent pas** ces insertions. `patch` ne dit mot : il
  retrouve le hunk **par contexte** et le pose ailleurs. Mesuré à **`patch --verbose`** :
  **offset 18** (`699`), **14** (`700`), **1/1/1** (`721`/`netdevice.h`), **40**
  (`721`/`net/core/dev.c`), **1** (`731`). Adopter la numérotation amont ⇒ **offset 0
  partout**. ⇒ **Détecteur : `patch --verbose`, offset ≠ 0 = ancre périmée** — angle mort
  **silencieux**, qu'un build vert **ne révèle pas**.
- ⚠️ Les jumeaux **6.12** de `700`/`721`/`731` **existent** chez nous mais `db25d82` n'en
  touche **aucun** (`grep -c '6.12'` = 0) et aucune cible 6.12 n'est construite ⇒ laissés.
- **Porté — `7feabfea4f`** : 4 fichiers, **9 insertions / 7 suppressions**. Rejeu de contrôle
  des **11** fichiers noyau cibles contre les sources vanilla **v6.18.52** : **11/11
  appliquent, résultat identique à la baseline**.
- ⛔ **Écartés, et pourquoi** :
  - **`650-netfilter-add-xt_FLOWOFFLOAD-target.patch`** : chez nous `@@ -303,6 +303,11 @@`,
    chez `db25d82` `-302,6 +309,11` ⇒ l'amont compte **7 lignes déjà insérées** avant ce
    hunk, que nous n'avons pas. Renuméroter le nôtre exigerait un vrai
    `make target/linux/refresh` — **interdit en local (règle 9)**.
  - **`airoha/patches-6.18/915-01`** : notre copie est restée à l'état **6.18.40**
    (`7105bec48f`) et n'a **jamais** reçu le commit amont **séparé** `a8f51037bb5a`
    (« airoha: fix 915-01 DSCP offload patch for bridge fastpath changes ») ⇒ le hunk de
    `db25d82` présuppose ce fix (il attend `#include <linux/if_vlan.h>` là où nous avons
    `<linux/spinlock.h>`). Le porter **seul** laisserait le fichier **incohérent**.
    Impact build **nul** : **aucune CI n'exerce airoha** (seul `mediatek/filogic` est
    construit).
- ⚠️ Le port est **cosmétique** — aucun changement de contenu de hunk — mais il **supprime
  une dérive d'ancre réelle** et rend le prochain `diff` contre l'amont exploitable.
- **État** : `7feabfea4f` **POUSSÉ le 19/09** (`77411b05fc..7feabfea4f`), **CI LANCÉE** — run
  **`35420405726`** — **NON FLASHÉ** (le routeur tourne toujours `20cb8de79f`).

---

## 🆕 18/09/2026 — REFONTE QoS : SQM DEVIENT LA RÉFÉRENCE, `cake-shaper` OBSOLÈTE

> ⛔ **PÉRIMÉ le 22/09 puis le 24/09/2026 — bloc historique.** « SQM EST la référence » est
> **faux** (le root d'eth1 est posé par **`rc.local`**, règle 10), et le **jeu de paramètres**
> a changé le 24/09 : live = `diffserv8 triple-isolate nonat nowash no-ack-filter split-gso
> rtt 60ms noatm overhead 38 mpu 64`. **Autorité** : `CLAUDE.md` §ÉTAT QoS.

**Décision de Christophe, consignée (aucun SSH de ma part — règle 12).**

- **SQM `layer_cake.qos` EST la référence de shaping** ; **`cake-shaper` est
  OBSOLÈTE**.
  - **Config SQM active** : `cake_mq` root, **`bandwidth 900Mbit`**, `diffserv3` (ex-`besteffort`, changé le 20/09),
    `triple-isolate`, `nat`, `nowash`, **`no-ack-filter`**, `split-gso`, `rtt 100ms`,
    `noatm`, `overhead 38`, `mpu 84`.
  - ⚠️ Deux différences avec `cake-shaper` : **retour à `no-ack-filter`** (le script du
    17/09 portait `ack-filter`) et **cap explicite** (`900Mbit`) au lieu d'`unlimited`.
- **Recette de datapath qui l'a rendu viable** : **`GSO off` ET `GRO off` sur TOUTES les
  interfaces + `packet_steering=2` + SFO** ⇒ **WAN > 1600 Mbps** et **IPv6 LAN OK**.
  - 🔴 **RÉVISÉE le 20/09/2026** : le placement du **18/09** — qui remettait **`eth1` en
    `GRO ON`** (seule interface dans ce cas) et **supplantait** alors celui du **17/09**
    (`GRO off` sur **5** interfaces : `eth1`, `phy0-ap0`, `phy1-ap0`, `eth0`, `br-lan`) —
    **effondre le débit WiFi DESCENDANT sur le noyau 6.18.52** (**33-45 Mbps** contre
    **~800** sur r41005 ; upload normal à 571). ⇒ **`eth1` repasse en `GRO off`** : c'est
    **le placement du 17/09 qui est de nouveau courant**, et il est **compatible IPv6**
    (même mécanisme GRO). ⚠️ **Correctif** : `ethtool -K eth1 gro off` dans `rc.local` —
    **ajout spécifique à 6.18.52**, absent du fix du 18/09. ⚠️ **Point ouvert** : la
    « **condition supplémentaire : backup settings nécessaire** » signalée par Christophe
    n'est **pas démêlée** ⇒ **durabilité non établie**. Détail : `systeme-routeur.md`.
  - ⚠️ **`packet_steering='2'`** ⇒ **renverse deux couches** : le brief de la mission IRQ
    (e) du 16/09 qui déclarait `'2'`/`rps_cpus=f` **INCOMPATIBLES avec SFO** (démenti **en
    pratique**), et le geste du 17/09 qui l'avait **désactivé**. 🔎 **Convergence** : le
    13/09 avait déjà mesuré **SW offload + `packet_steering=2`** comme le **meilleur
    download de la session** (~1800 Mbps, Grade A+) ⇒ **jamais incompatibles sur mesure**,
    seulement écartés **sur déclaration**.
- ✅ **`cake-shaper` : EFFACÉ le 18/09/2026** (liste de Christophe, exécutée en SSH sur sa
  **demande explicite**) — les **2 fichiers** `rm` · ligne retirée de `/etc/sysupgrade.conf`
  (**42 → 41** l., la l.41 est `/etc/init.d/irqbalance`) · `cake-shaper` retiré du loop
  `svc` de `/etc/hotplug.d/iface/99-reinstall-packages` (`for svc in hairpin hairpin-route;
  do`, `sh -n` rc=0, sha256 `97e23908…` = **byte-identique** au backup
  `/root/99-reinstall-packages.bak-20260916`) · `rc.local` **déjà propre**. **SQM intact**
  (root `cake_mq 800a:`), **`stop()` jamais appelé**. Rollback
  `/root/retrait-cake-shaper-20260918/` + copie locale, **hors `/etc/`**.
  ⚠️ **Deux écarts liste ↔ réel** : **aucun symlink `/etc/rc.d` n'existait** (`disable`
  rc=0, `enabled` rc=1 avant) et `/etc/init.d/cake-shaper.bak-20260915` (documenté,
  sha256 `75f9f680…`) était **absent du routeur**.
  ⚠️ Restent **2 backups préexistants** portant la ligne (`/etc/sysupgrade.conf.bak-20260916`
  et `-b`, sauvegardes du retrait de `14-systune`) — **laissés**, sur GO seulement.
- ⚠️ **`qosify` / `mqprio` / `QosMate` : « inutiles dans le contexte actuel, pas
  interdits »** (ses mots) ⇒ **assouplit** l'ancien « ⛔ ne rien réinstaller » : ce n'est
  plus une interdiction, c'est une **absence d'utilité**.
- ⚠️ **Règle 10 RÉÉCRITE** — l'ancienne « JAMAIS toucher/réactiver/proposer SQM, décision
  définitive » est **PÉRIMÉE** : elle interdisait ce qui est l'état voulu.
  (backup `chantiers-clos.md.bak-20260918` — ⚠️ **depuis purgé** du repo le 18/09/2026 ;
  l'archive est `~/retrait-backups-20260918/iwrt-2512-bak-restants-20260918.tar.gz`.)

---

## Contexte
Fork ImmortalWrt (khristophe972-glitch/immortalwrt, branche openwrt-6.18)
pour GL.iNet GL-MT6000 (MediaTek MT7986A, Filogic 830, 4× Cortex-A53).

- Repo local : ~/iwrt-2512/
- Accès routeur SSH : root@192.168.8.1 (NE JAMAIS utiliser 192.168.1.1, no route)
- Ligne : FTTH Free SAS, 5 Gbps down / 900 Mbps up
- Réseau : eth1 = WAN 2.5G, br-lan = LAN 1G (192.168.8.x), 2e port 2.5G aussi en LAN
- 📜 **État au 16/09/2026 (soir) — SUPPLANTÉ par le §18/09 ci-dessus** (shaper, RPS,
  GSO/GRO). La référence est **`CLAUDE.md`** ; ce fichier est un **journal**. Firmware
  **r41005-20cb8de79f** (flashé 16/09, keep-settings), branch tip
  **`20cb8de79f`** poussé, **CI 35027512595 verte** (portage `675-09` + renumérotation
  `675-10`→`675-14`) ;
  🔴 **régime de production = SFO (SW offload)** depuis le 16/09/2026 au soir —
  `flow_offloading='1'` + **`flow_offloading_hw` ABSENTE** (règle 6 réécrite ; **la journée
  HFO du 15/09 est abandonnée**), **affinité IRQ manuelle supprimée** (`14-systune` retiré,
  `irqbalance` en place ; 🔴🔴 **`packet_steering` : DÉSACTIVÉ PAR CHRISTOPHE le 17/09/2026**
  — motif verbatim « **ça fonctionne mieux avec SFO** » ⇒ **son choix délibéré**, à ne pas
  présenter comme une anomalie ni « corriger » ; ⚠️ **forme exacte non vérifiée et
  volontairement non précisée** (il a refusé la question) ⇒ **aucune valeur en dur**, et si
  un jour il faut trancher, **lire l'UCI** — ⚙️ seul `case '0'` du `.uc` désactive vraiment,
  une clé **retirée** ne désactive rien (heuristique `rps_cpus=1` sur eth1) ; 📜 **état
  d'AVANT (16/09 → 17/09) = `'1'` EN UCI** — la clé a été
  posée à `'2'` par la mission IRQ (d) ⇒ `rps_cpus=f` sur eth1, **puis RAMENÉE à `'1'` par
  la mission (e) le même soir** ⇒ heuristique : `rps_cpus=1` sur eth1 ; ⛔ le brief (d) la
  disait « `=1` dans `rc.local` » : **faux sur la valeur comme sur le support**) ⇒
  « meilleure config IPv6 trouvée empiriquement » ;
  **shaper custom
  `/etc/init.d/cake-shaper`** : `cake_mq` root **egress eth1 seul** — le script pose
  **`unlimited`** (aucun `bandwidth`) et c'est **ce que porte le live** depuis le reboot
  de ~21:45 ; le cap `840Mbit` posé à la main le 16/09 — **sans effet sous le seul régime
  HFO** (upload mesuré **882 Mbps avec le cap**) — a été **effacé par ce reboot** ⇒
  **script et live concordent**, ingression
  non shappée. ⚠️ Ce flash a **encore** coûté à `cake-shaper` son
  symlink `/etc/rc.d` (`/etc/rc.d` hors liste de sauvegarde) : corrigé le 16/09 par
  `enable`+`start` et par l'ajout de `cake-shaper` à `99-reinstall-packages:46`
  ✅ **l'`enable` a survécu au reboot de ~21:45** (rc=0 au relevé de 22:12).
  QosMate **désinstallé le 15/09** (mqprio et qosify retirés le 12/09), remplacé par ce
  script. ✅ **Les changements du 16/09 au soir (SFO, `irqbalance`, RPS) ont été
  RE-MESURÉS EN SSH le 16/09/2026 à 22:12** — les trois sont **confirmés** dans leur
  effet, mais **deux d'entre eux différaient de la lettre du brief** (l'option d'offload
  est *absente* et non `='0'` ; `packet_steering` n'était *pas posée* du tout, ni en UCI
  ni dans `rc.local`). **`packet_steering='2'` a été POSÉ le soir même** (mission IRQ (d),
  GO « Durable complet ») ⇒ `rps_cpus=f` sur eth1 — ⛔ **puis RAMENÉ à `'1'` par la mission
  IRQ (e), quelques minutes plus tard** ⇒ **état d'alors = `'1'`** (heuristique).
  📜 **DÉPASSÉ le 17/09/2026 puis le 18/09/2026** : `packet_steering` a d'abord été
  **DÉSACTIVÉ par Christophe** (« ça fonctionne mieux avec SFO » — son choix, forme non
  vérifiée), **puis repassé à `'2'` le 18/09/2026** dans la recette validée post-reboot
  (`GSO off` + `GRO off` partout — le `GRO on eth1` du 18/09 a été **abandonné le
  20/09/2026**, cf. le §18/09 en tête de fichier — + `'2'` + SFO ⇒ WAN >1600 Mbps,
  IPv6 LAN OK).
  ⇒ 🔴 **Seul `'2'` est l'état courant** (cf. le §18/09 en tête de fichier et `CLAUDE.md`).
  ✅ Et **`'1'` SURVIT AU REBOOT** : re-vérifié à **23:32**, après le reboot du 16/09
  demandé par Christophe ⇒ clé **`'1'`** en UCI **et** `rps_cpus = 1` sur les 4 files RX
  d'eth1 (la branche heuristique est **ré-appliquée au boot**).
  ✅ **Le reliquat `14-systune` a été RETIRÉ le 16/09/2026 à 22:24** (sur GO
  explicite) : l'entrée de `/etc/sysupgrade.conf` (ligne 41 d'un fichier de 42) est
  supprimée — fichier **42 → 41**, backup `/etc/sysupgrade.conf.bak-20260916`
  (sha256 `94c7709b…`, iso). ✅ **Re-vérifié à 22:53** : fichier de **42 lignes**
  (l'ajout d'`irqbalance` l'a regonflé de 1), **0 occurrence de `14-systune`**.
  ✅ **Plus AUCUN point ouvert sur cette bascule** : le **masque `f` de l'IRQ 117** — le
  seul qui restait — a été **résolu par la mission IRQ (d)** (ban par nom `banmod=mt7915e`
  + pin `smp_affinity=1`, prouvé A/B ; cf. le volet détaillé plus bas). ⇒ Tout ce qui suit
  dans §Contexte est **daté (09/09 et avant)** et conservé comme historique.
- Branch tip 09/09 (hist.) : 5a67f8f871 (fix robustesse qdma_tx_rate — au-dessus de
  3a19c555ea patch 999-9927 RESV_BUFF WDMA WED v2 — au-dessus de
  97a90f6010 patch 999-9926 QDMA TX rate debugfs + commits SCTP f6e221ba38/766b96d1c9).
  Commit + push 09/09. **FLASHÉ r40988-5a67f8f871 09/09 ~18:47 keep-settings**
  (5 commits au-dessus de r40983, CI #34369380881 SUCCÈS). Détail :
  resume_session §SESSION 09/09.
- Branch tip 08/09 : 80a382e273 (fix ethtool set_channels — au-dessus de
  a755cb406f ethtool channels + f567cbe868 procps). Push 08/09 + CI
  #34237924842 SUCCÈS ~3h27 → **FLASHÉ r40983-80a382e273 08/09** (voir
  §Chantier ethtool channels).
- Firmware flashé au 09/09 (hist.) : r40988-5a67f8f871 (fix robustesse qdma_tx_rate 5a67f8f871
  AU-DESSUS des 2 patchs fork — flashé 09/09 ~18:47 keep-settings, CI #34369380881
  SUCCÈS ~3h21, kernel 6.18.44. Checklist post-flash TOUTE VERTE : **999-9927
  CONFIRMÉ = wed0 GLO_CFG 0x2ec0000f champ 23:16=0xc0 (0x40 firmware | 0x80 fix),
  wed1=0** (lecture debugfs wed0/regidx=0x204 + regval) ; **fix robustesse CONFIRMÉ
  LIVE = 16/16 `echo "$i 0"` rc=0** (r40987 : échec cosmétique sur `\n` final) ;
  node ppe0/qdma_tx_rate présent ; SCTP module+outils (checksctp/sctp_darn/
  sctp_status/sctp_test) ; ethtool -l eth1 RX4/TX16 (fix r40983 conservé) ; état
  QoS/DSCP verrouillé intact (pref 272 ingress ABSENT, DNS 273-276, egress
  qosify+rtt, Option B down, flow_offloading_hw=1) ; instruments repartis
  (qosify-dyn 1 instance procd + sous-shell logread, cake-ctrl running, rtt-obs
  frais p50 16 ms) ; 0 watchdog TX. Détail : resume_session §SESSION 09/09) —
  au-dessus de r40987-3a19c555ea (2 patchs fork 999-9926/999-9927 + SCTP SANS le
  fix robustesse — flashé 09/09 ~14:16, CI #34320685882 SUCCÈS ~2h48. ⚠️ INCIDENT
  09/09 ~15:16-15:21 sur ce firmware : test d'acceptation qdma_tx_rate = cap MAX_RATE
  résiduel file TX 1 → débit LAN effondré (6× NETDEV WATCHDOG eth1 TX queue 1) → lift
  16 caps ~15:25 → débit revenu normal, 0 watchdog post-lift. Leçon mémorisée
  feedback_qdma_tx_rate_cleanup) — au-dessus de r40983-80a382e273 (fix ethtool set_channels —
  flashé 08/09 ~21:46 keep-settings, CI #34237924842 SUCCÈS ~3h27, kernel
  6.18.44. Checklist post-flash VERTE : **`ethtool -L eth1 tx 4` rc=0 = fix E2
  CONFIRMÉ** (r40982 : « Not supported »), retour `-L tx 16` rc=0, cake_mq
  8009: unlimited diffserv8 intact sous TX=4, QoS/DSCP verrouillé conservé
  (pref 272 ingress ABSENT, DNS 273-276, egress qosify 272 + rtt 200, Option B
  down, flow_offloading_hw=1), instruments repartis (rtt-obs running log frais
  p50 16 ms, cake-ctrl running, qosify-dyn 1 instance procd reader),
  **mission 3 packages = 3/3** (watch /bin/watch ✅ = fix procps base
  f567cbe868 enfin atterri, coreutils-nohup ✅, sftp-server
  /usr/lib/sftp-server ✅). Détail : resume_session §SESSION 08/09) —
  au-dessus de r40982-a755cb406f (ethtool channels INITIAL — flashé 08/09 en
  session précédente, CI SUCCÈS ; E2 = `ethtool -l eth1` OK mais `-L tx 4`
  « Not supported » = set_channels bugué `rx_count || combined`, voir
  §Chantier ethtool channels) — au-dessus de r40980-494705f7c5 (mission 3
  packages — flashé 07/09 ~00:30 keep-settings, CI #34046668843 SUCCÈS,
  kernel 6.18.44.
  Checklist post-flash : A firmware OK / B ⚠️ 2/3 packages (openssh-sftp-server
  + coreutils-nohup ✅, procps-ng-watch ❌ = dropé au defconfig, cause racine :
  sous-package DEPENDS:=procps-ng = base libproc2 jamais activée → symbole
  forcé à n, 0 compile feed dans le log CI — fix f567cbe868 poussé sans CI) /
  C QoS/DSCP verrouillé TOUT VERT (pref 272 ingress absent natif, DNS 273-276,
  egress qosify_egress_eth + rtt, cake_mq unlimited diffserv8, flow_offloading_hw=1) /
  D instruments repartis (cake-ctrl v2 running, rtt-obs log frais p50 11-16 ms,
  qosify-dyn 1 instance ppid=1 ; ⚠️ écart mineur récurrent = 2e mount bpffs
  `none` empilé, état sain pins visibles, PAS de umount risqué, à corriger à
  la source load.sh rtt-obs). Détail : resume_session §SESSION 07/09) —
  au-dessus de r40979-6ba5c17a2e (fix racine pref 272 — flashé
  06/09 ~18:25, CI #34017471461 SUCCÈS ~4h29, checklist post-flash TOUTE
  VERTE : pref 272 ingress ABSENT au 1er boot ET après restart qosify manuel
  = preuve fix actif, 2 mesures, détail §Garde downlink DSCP MAJ 06/09) —
  au-dessus de r40978-43cda5c69d (bump iproute2 6.18.0 →
  7.2.0 — flashé 06/09 ~aube, settings conservés, CI #33986115543 SUCCÈS,
  checklist post-flash A-F TOUT VERT, détail §Bump iproute2 7.2.0),
  r40977-4d948973db (les 2 commits du 04/09 soir : fbe151a69a 3 fixes wcid
  lifecycle + 4d948973db 9999-19 sta_poll → mac_work — flashé 05/09 ~04:05,
  CI #33919273155 SUCCÈS),
  r40965-f962474556 (9 backports mt76 post-pin 59676919ea : scan/DFS,
  L1 SER, noise floor, TX queues, RSSI 4e chaîne, VO agg — flashé
  30/08 ~21:19), r40964-e92d358ca5
  (timer MT7986 12.98MHz + VoW mt7915 STA_REC, 30/08 ~01:54),
  r40962-f1bcad3907 (mt76 ring TX512/RX256 + interworking UCI, 29/08
  soir), r40960 (XDP double-load) 28/08, r40959 (backport 701-03) 27/08
- ⚠️ DÉCOUVERTE 05/09 (1er boot avec la garde downlink du 04/09) : la garde
  rc.local `tc filter del dev eth1 ingress pref 272` perdait la course
  (attach ASYNCHRONE du filtre par qosify après `qosify restart`) →
  CORRIGÉE en boucle bornée 15 s (détail : resume_session §SESSION 05/09)
- IP publique : 82.65.116.152 — **double NAT confirmé** : masquerade du routeur (`masq='1'` sur la
  zone wan) **remis le 09/12** après un bref passage `masq='0'` ; WAN `192.168.1.21`
  (home9722.hd.free.fr)



---

## sqm-gov — mission 28/08 ÉCHOUÉE, script SUPPRIMÉ
Objectif (un « shaper compatible PPE flowtable ») non atteint de
principe : le PPE hardware offload contourne ~100 % du trafic, le cake
ne gouverne que le résidu logiciel (~0,1 %). Test A/B : script INERTE
(innocenté). Décision Christophe « mission échoué on supprime le script
on revient a la config qui fonctionnait » : /usr/sbin/sqm-gov +
/usr/lib/sqm/sqm-gov.qos + /usr/lib/sqm/sqm-gov.qos.help SUPPRIMÉS,
lignes 34-39 retirées de /etc/sysupgrade.conf (lignes SQM stock
préservées). Sources locales conservées en backup non commité
~/iwrt-2512/sqm-gov{,.qos,.qos.help} + /tmp/sqm-gov-ab-backup/.
Retour à la règle 10 (SQM interdit), ne pas relancer la mission.
⚠️ 18/09/2026 : la règle 10 a été RÉÉCRITE — SQM EST désormais la référence
de shaping ; « SQM interdit » ne vaut plus (garder le GOTCHA : sqm-scripts
faisait `tc qdisc del dev eth1 root`).
GOTCHAS retenus : root d'ifb-eth1 indélétable (del = ENOENT,
intermittent) → réparation = tc qdisc replace (règle 14) ; tc
normalise les unités (2.5gbit ↔ 2500Mbit) ; tr '[:upper:]' cassé sur
busybox (utiliser tr A-Z a-z).



---

## CI GitHub Actions
Build complet volontairement conservé (allègement proposé puis
EXPLICITEMENT REFUSÉ, ne plus reproposer). Sync-upstream réparé le
23/08 (permissions actions+contents+issues).
Incident Pages 27/08 : build legacy bloqué ~10 min puis errored ×2 sur
le commit bf912cc02e (contenu sain, arbre c11a357). Fix validé : re-commit
du même arbre sous SHA neuf 7a62aac0 + force-push → built en ~43 s.
gh-pages pointe sur 7a62aac0. apk update OK (index.json HTTP 200, hash
servi == local). Réflexe si récidive : re-committer même arbre, SHA neuf.
IGNORE_ERRORS=m (04/09) : les échecs de packages =m HORS image sont
TOLÉRÉS (package/Makefile:23-33). rtpengine (header xt_RTPENGINE.h
jamais installé dans l'uapi par le feed telephony) + kselftests-bpf
échouent MÊME sur les runs verts (ex. #33317998228 30/08) = bruit
PRÉ-EXISTANT, pas un bloqueur. SEUL un package =y de l'image (mt76 via
mt7915e) fait échouer world. Bump mt76 be5ce791 = incompatible kernel
6.18 (API action-code mt7925/mt7996 + constantes NAN) → revert
3a8774b563 (arbre = r40965, byte-identique f962474556 vérifié
git diff = vide). ⚠️ PUSHÉ le 04/09 (accord Christophe, nettoyage
origin) : fast-forward aadade1bdb→3a8774b563, origin/openwrt-6.18 =
local (synchro). CI NON relancée (décision 04/09 ; arbre déjà validé
#33317998228 SUCCÈS — workflow dispatch-only, un push n'enclenche pas
de build). L'historique du bump (10 commits) reste dans le log — le tip
est sain.
**18/09/2026 — run 35387580353** (`workflow_dispatch` sur `fb83c59137`) : premier run bâti
sur le noyau **6.18.52**, et premier embarquant **`699-*`**. Rappel de mécanique : workflow
**dispatch-only** (un push ne déclenche rien), la CI est le **seul** validateur (règle 9),
et son étape finale **force-push** le gh-pages (paquets de production) — sautée si le build
échoue. 🔴 **VERDICT : ÉCHEC** (`737-02` hunk #5 ⇒ `toolchain/kernel-headers`) — **arbre de
patches resté en `.44`**.
**Suite** : le run **`35402808190`** (`3d1c7b46a1`) a **aussi échoué** (`891-*`, patch obsolète
car le fix est déjà en 6.18.52) ⇒ corrigé par **`77411b05fc`**, **CI run `35411939736`**.
⚠️ **Aucun run n'a encore compilé `699-*`** : les deux meurent à `toolchain/kernel-headers`,
**avant** toute compilation de modules. Détail : §18/09/2026 en tête de ce fichier.

## 🆕 30/10/2026 — `FLOOR_PKGS` : deux classes de noms fautifs, et le guard qui les révèle
Trois runs morts en ~7 min au step `Import config` (`41002362676`, `41004942041`), donc **avant**
toute compilation : la liste des 70 paquets recopiée de `/etc/persistent-packages.list` dans
`build.yml` doit porter des **symboles kconfig**, et deux familles de noms n'en sont pas.
- **`kmod-nf-log6`** — paquet **supprimé en amont** : `313889ee5c6` (PR #26067). Depuis Linux 5.13
  IPv4 et IPv6 sont loggés par `nf_log_syslog`, le paquet était **vide** ; `kmod-nf-ipt6` dépend
  désormais de `kmod-nf-log`. Entré chez nous par **`8b2b7c70287`** (*Merge upstream ImmortalWrt
  master 13376a71128*, **27/10 19:40**), **PAS** par le bump `6.18.55` (`a88095a9b23`, 27/10
  06:58) qui ne le contient pas — les deux sont indépendants, à 13 h d'écart. Absent **déjà** au
  flash `r43038` (`8d0ab8d2af4`) ⇒ la ligne de `persistent-packages.list` était **périmée sans
  que rien ne le signale**. Remplacement : **`kmod-nf-log`** (`package/kernel/linux/modules/
  netfilter.mk:160`, alimenté par `CONFIG_NF_LOG_SYSLOG`).
- **`libltdl7` / `libxdp163`** — aucun changement du tree : ce sont les noms **tels qu'apk les
  installe**, suffixés par l'**ABI** (`libltdl` `ABI_VERSION:=7` ; `libxdp`
  `PKG_ABI_VERSION:=abi_version_str(1.6.3)`=`163`). Symboles kconfig : `PACKAGE_libltdl`
  (`package/libs/libtool/Makefile:34`), `PACKAGE_libxdp`
  (`package/network/utils/xdp-tools/Makefile:28`). Erreur de transcription dans `9b1720ba8de`.

⇒ **RÈGLE** : `/etc/persistent-packages.list` donne des noms **apk**, `build.yml` exige des noms
**kconfig** ; les deux mondes sont séparés par le **suffixe ABI**. Un nom à chiffres finaux est
suspect : le confronter à `tmp/.config-package.in` (qui, après `defconfig`, contient **tous** les
symboles de **tous** les feeds), jamais à l'intuition.
⚠️ **Le guard s'arrêtait au PREMIER manquant** ⇒ un cycle CI de 7 min **par** nom fautif. Il
énumère maintenant **tous** les manquants, avec la cause — `nom-inconnu (candidats : …)` = aucun
symbole dans `tmp/.config-package.in`, `dependency` = symbole présent mais jeté par `defconfig` —
et échoue à la fin avec le total (`0a873f65435`). Ce guard est passé sur `0a873f65435` (run
`41006158068`) ⇒ **les 70 noms sont validés** contre les feeds épinglés, en **un seul** run.

## 🆕 30/10/2026 — feeds apk : amont rétabli, et `apk update` dans le script de réinstallation
**Symptôme** : `99-reinstall-packages` échoue sur presque tout ; 16 paquets de
`/etc/persistent-packages.list` restent absents après un run complet, et ils n'apparaissent pas dans
« package available ».
**Cause** : `9a468bb8e55` (28/10) a repointé `packages`/`luci` vers **notre** gh-pages pour rendre
`apk list -u` vide. Un index apk ne liste que ce qui a été **empaqueté** ⇒ notre dépôt ne portait
que la **clôture du build** (1 600 `.apk` mesurés : 1 370 cible+kmods, 168 base, 43 packages,
25 luci). Tout le reste sortait de « disponible » **et** de la portée du script. Second trou, plus
grave au flash : l'index vit dans `/var/cache/apk` (tmpfs, vidé au boot) et **aucun** service ne
fait `apk update` au démarrage (`grep` sur `init.d/`, `rc.local`, `hotplug.d/` : rien) — le script
enchaînait donc ses `apk add` sans index.
**Correctif (décision Christophe, commit `9376fd2d0ba`, poussé)** :
1. `customfeeds.list` : nos deux lignes **restent en tête**, les deux lignes amont
   (`downloads.immortalwrt.org/snapshots/…` packages + luci) sont **remises après**. Coût accepté :
   `apk list -u` redevient bavard. ⛔ **`base` amont reste dehors** (busybox, libs, base-files =
   seul mélange vraiment risqué) ⇒ ce qui en dépend (`libltdl7`, donc `collectd*`) attend notre
   propre build.
2. `99-reinstall-packages` : `apk update` (3 tentatives, `sleep 10`) après le `ping`, avant la
   boucle — le script devient autonome au premier boot après flash.
3. `/etc/persistent-packages.list` : purge des **3 noms périmés** qui exigeaient une
   **rétrogradation** (`kmod-nf-log6` ; `libubus20260628` et `libucode20230711` alors que l'image
   porte `libubus20260925` / `libucode20261009`).
**Mesures** : `apk update` ⇒ **10 745 paquets** disponibles (contre ~1 600). Run de réinstallation :
**16 manquants / 344**, en 3 familles — 3 noms périmés (purgés), 8 publiés seulement par notre build
(tous dans `FLOOR_PKGS` : `libltdl7`, `libxdp163`, `xdp-forward`, `xdp-loader`, `bpftool-minimal`,
`rpcd-mod-rpcsys`, `ucode-mod-math`, `hostapd-utils`), 5 bloqués en cascade par ceux-là
(`collectd*` ← `libltdl7` ; `banip`, `luci-app-banip` ← `rpcd-mod-rpcsys`). ⇒ **13 des 16 se
résolvent seuls** au `Deploy packages to gh-pages` du build `41006158068` — **sans flash**.
**PARITÉ RÉTABLIE (30/10, `7da45a5c778`)** : `target-packages` et le feed tiers `fwlive` sont
désormais dans le fichier versionné ⇒ repo et live portent **les 6 mêmes URLs, dans le même ordre**
(`diff` vide). Une install propre part donc avec la même offre que le routeur.
**État live et sauvegardes** : le fichier du routeur **divergence du repo** (il porte en plus
`…/immortalwrt/target-packages/packages.adb` et le feed tiers `lucas-albers-lz4/fwlive-packages`,
clé `fwlive-feed.rsa.pub`) ; il est **préservé** par `sysupgrade.conf` l.8 — donc l'édition du repo
ne gouverne **pas** le routeur, elle ne sert qu'à une install propre. `persistent-packages.list`
est préservé l.28. Backups : `/root/customfeeds.list.bak-20261030`,
`/root/99-reinstall-packages.bak-20261030` (⚠️ **hors** de `/etc/hotplug.d/` : `hotplug-call`
**source tout**), `/root/persistent-packages.list.bak-20261030`.
**✅ VÉRIFIÉ le 30/10 (fait observable)** : build `41006158068` **vert + déployé** ; le script lancé
à la main fait son `apk update` (⇒ **10 762** paquets) puis installe tout ⇒ **344/344 de
`persistent-packages.list` installés, 0 manquant**, dont les 13 attendus (`libltdl7`, `libxdp163`,
`xdp-forward`, `xdp-loader`, `bpftool-minimal`, `rpcd-mod-rpcsys`, `ucode-mod-math`,
`hostapd-utils`, `collectd*`, `banip`, `luci-app-banip`).
**DÉCISION FINALE, CONFIRMÉE PAR CHRISTOPHE le 30/10 (« garde 2286 et 0 upgradable »)** — commit
`156e5af9201` : les deux lignes amont `packages`/`luci` sont
**retirées** — « `apk list -u` vide » et « offre amont large » sont **incompatibles** sur apk 3.0.5.
Live : `apk update` ⇒ **2 286 paquets**, **`apk list -u` = 0**, et les 10 ex-upgradables **plus** les
paquets du tree (`xdp-loader`, `rpcd-mod-rpcsys`…) résolvent tous à leur version installée.
`routing`/`telephony` restent amont (rien d'installé n'en vient). Sans risque cette fois, contrairement
au 28/10 : les 70 sont **dans l'image** (`r43041`) **et** republiés sur gh-pages. ⚠️ Un paquet voulu
plus tard ⇒ `FLOOR_PKGS` + build, **jamais** ce fichier. Backup live :
`~/retrait-customfeeds-20261030/customfeeds.list.bak-avant-purge` (+ `9376fd2d0ba` annulé).
⛔ **ÉPINGLAGE DU WORLD = INERTE sur apk 3.0.5 (mesuré le 30/10, ne pas reproposer)** : les 10
« upgradables » (`banip`, `collectd*`, `curl`, `libcurl4`, `dnsproxy`, `miniupnpd-nftables`,
`openssh-sftp-server`, `sqm-scripts` — notre CI est **pinnée** sur une révision de feed, l'amont
avance) ont été écrits en `pkg=version` dans `/etc/apk/world` : `apk list -u` continue de les
lister **et** `apk add 'libcurl4=8.23.0-r1'` passe sans conflict (`Upgrading …`), donc la
contrainte n'est ni affichée ni appliquée. World restauré à l'identique
(`/root/apk-world.bak-20261030`). ⇒ **`apk list -u` vide et offre amont sont incompatibles** avec
cet apk : la protection réelle est la **règle 8** (jamais d'upgrade global), pas une épingle.
Aucun flash nécessaire pour ça : le
routeur lit gh-pages. ⚠️ L'artefact de ce build ne contient **pas** `9376fd2d0ba` (lancé sur
`0a873f65435`) — sans conséquence, `customfeeds.list` et `99-reinstall-packages` étant **préservés**
par `sysupgrade.conf`.

## Bump iproute2 6.18.0 → 7.2.0 (06/09, commit 43cda5c69d, flashé r40978)
Dernière version upstream ; versionnage 7.x désormais INDÉPENDANT du
kernel (série 7.0.0/7.1.0/7.2.0 confirmée kernel.org). MAKEFILE :
PKG_VERSION 7.2.0, PKG_RELEASE 1, PKG_HASH
4c2fa124c2cf0afd7ca34d1eeacba6ba048a56f6374e2aab93dafbdbd4eea9c0.
InstallDev vérifié dans 7.2.0 (include/bpf_elf.h + include/{libgenl,
libnetlink}.h + lib/libnetlink.a présents → recette inchangée). **3
patches SUPPRIMÉS (fusionnés upstream, vérifiés au CONTENU de l'arbre
7.2.0)** : 001-0 (kernel headers), 001-1 (tc cake_mq → q_cake.c NATIF —
notre qdisc de production eth1), 301 (UINT_MAX musl). 130-no_netem_
tipc_man_vdpa REFRESHÉ (7.2.0 ajoute `dpll` à la ligne `SUBDIRS += tipc
devlink rdma dcb vdpa netshaper`). 19 patches conservés dont
400-bbr3-0001/0002/0003 (ss diag BBRv3 + ecn_low RTAX_FEATURE_ECN_LOW).
GOTCHA dry-run : `patch -f` force « non inversé » → classer les patches
au CONTENU (grep des fixes dans l'arbre), pas au drapeau. CHECKLIST
POST-FLASH A-F TOUT VERT (06/09) : ip-full/tc-full-7.2.0-r1 installés,
cake_mq 8009: unlimited diffserv8 16 enfants parse OK (preuve du support
natif), route `features ecn_low` OK (BBRv3), état QoS/DSCP verrouillé
intact (garde downlink pref 272 absente, Option B sets vides, qosify-dyn
1 instance reader, cake-ctrl sans dérive), dmesg propre. Détail :
resume_session §SESSION 06/09. Surveillance : rien d'attendu côté
tc/ip/ss (userspace, validé au boot) — comportement cake_mq/cake-ctrl
inchangé.



## 📦 Sections archivées — 19/09/2026

Ces sections décrivaient des **architectures ABANDONNÉES** (aucune n'est en vigueur
sur le routeur) et faisaient 55 % du fichier (52 722 car. pour un seul chantier) du fichier. Elles ont été **retirées le 19/09/2026**
et vivent désormais **uniquement** dans **`~/retrait-docs-20260919/`**
(copie intégrale des 5 docs d'avant ce dégrossissage — dossier **ignoré par git** ⇒
l'archive est le **seul** exemplaire). **Rollback** : recopier le fichier depuis
l'archive. ⚠️ **Règle 21** : `CLAUDE.md` fait de ce dossier la destination du détail —
on n'y retire donc **que** les strates mortes, **jamais** une référence en vigueur.

Sections retirées :

- `Chantier Tailscale LAN→Cloudflare (07/09) — ROLLBACK COMPLET le 07/09 au soir`
  → monté, validé, puis **entièrement défait le jour même**, **0 trace sur le routeur**.
  Le verdict et les raisons sont dans l'auto-mémoire `project_tailscale_cf_vps.md`.
## Mécanisme BBRv3 — bascule v1 → v3, sentinelle et régression silencieuse (17/09/2026, lecture seule)

Mission : « comment le fork fait-il la bascule BBRv1 → BBRv3 ? le `kmod-tcp-bbr` chargé est-il
vanilla ou recompilé ? » ⇒ **Recompilé. Il n'existe qu'UN SEUL arbre noyau, patché in-place avant
compilation. Aucun BBRv1 n'a jamais été dans l'image.**

### 1. Chaîne de build — un seul arbre, aucun module séparé
| Étape | Preuve |
|---|---|
| Détarage + patch **in-place** dans `$(LINUX_DIR)` = `build_dir/.../linux-6.18.44` | `include/kernel-defaults.mk:25-28` (`Kernel/Prepare/Default`), `include/quilt.mk` (`Kernel/Patch/Default`) |
| Le `.ko` empaqueté est **celui de cet arbre** | `package/kernel/linux/modules/netsupport.mk:1053` — `FILES:=$(LINUX_DIR)/net/ipv4/tcp_bbr.ko` |
| **Aucun overlay de fichier** | `find target/linux -name tcp_bbr.c` = **0** |
| `not set` → `m` | `include/kernel-defaults.mk:120` : `package-metadata.pl kconfig … > .config.override` (mode `kconfig` = `gen_kconfig_overrides()`, `scripts/package-metadata.pl:53`, dispatch `:849`) émet `CONFIG_TCP_CONG_BBR=m` depuis `CONFIG_PACKAGE_kmod-tcp-bbr` ; `:121` fusionne par `kconfig.pl 'm+' '+'` (override **prioritaire**) |
| Déclencheur de la sélection | `DEFAULT_PACKAGES` filogic — `target/linux/mediatek/filogic/target.mk:8` |
| Garde-fous (rien n'est muet) | `include/kernel.mk:243-255` : `.ko` absent ⇒ `ERROR: module … is missing` + `exit 1` ; built-in ⇒ `NOTICE: module … is built-in` |

### 2. Le `tcp_bbr.c` de l'arbre EST v3
- Arbre patché (`/var/tmp/k18b/linux-6.18.44/net/ipv4/tcp_bbr.c`) : **2402 lignes**,
  `#define BBR_VERSION 3` (l. 72), `MODULE_VERSION(__stringify(BBR_VERSION))` (l. 2402).
- **Contrôle arithmétique** : 1199 (vanilla v6.18) − 479 + 1664 (`0016`) + 15 (`0010` : +26/−11)
  + 3 (`0017`) = **2402** ✓ (`git apply --numstat` sur les patches).
- **Patché ligne à ligne** (hunks), **pas remplacé** : aucun `new file mode` dans les 18 patches.
- Seuls **3 patches sur 18** touchent `tcp_bbr.c` (`0010`, `0016`, `0017`).

### 3. Aucun BBRv1 ne peut être chargé (mesuré)
- `CONFIG_TCP_CONG_BBR` n'est **jamais** `=y` ; `DEFAULT_TCP_CONG="cubic"` (built-in).
- **Un seul** fichier bbr dans `/lib/modules` (`tcp_bbr.ko`, 20968 o) ; `tcp_bbr` chargé **1×**.
- **Les 13 symboles `bbr` de `/proc/kallsyms` sont TOUS dans la plage du module** (base
  `0xffffffc0799fe000` + `20480` ⇒ fin `0xffffffc079a03000` ; symboles de `…e0a0` à `…032c`)
  ⇒ **zéro code BBR compilé en dur**. C'est la réponse *rigoureuse* à « conflit built-in vs
  module » — pas une déduction.
- Collision de nom impossible : un seul fournisseur de `bbr` ; un doublon échouerait par
  `EEXIST`, bruyamment.

### 4. Chaîne de chargement (relevé SSH du 17/09, lecture seule)
- `/etc/modules.d/tcp-bbr` = `tcp_bbr` (une ligne, via `AUTOLOAD:=$(call AutoProbe,tcp_bbr)`).
- `/etc/sysctl.d/12-tcp-bbr.conf` = `net.ipv4.tcp_congestion_control=bbr` (iso repo).
- `modinfo tcp_bbr` : `filename: /lib/modules/6.18.44/tcp_bbr.ko`, `intree: Y`,
  `vermagic: 6.18.44 SMP mod_unload aarch64`, **pas de champ `version:`** (cf. §5, piège 1).

### 5. Preuve binaire que le `.ko` live vient de la source patchée
Littéral **de code** ajouté par `0016` dans `net/ipv4/tcp_bbr.c` : `"negative delivered: %d
interval_us: %ld\n"` ⇒ **1** dans le `.ko`, **0** dans le vanilla v6.18. Témoins **calés dans le
même appel** : positif `license=Dual BSD/GPL` = 1, négatif `ZZZabsentZZZ` = 0.

⛔ **Trois pièges payés** :
1. **`CONFIG_MODULE_STRIPPED=y`** (`target/linux/generic/config-6.18:3964`) efface
   `version`/`author`/`description`/`srcversion` du `.modinfo` (gardés : `license`, `name`,
   `vermagic`, `intree`, `depends`) ⇒ **`MODULE_VERSION()` est inutilisable comme discriminant
   dans l'image**, et **`modinfo` ne montrera JAMAIS `version:3`** — son absence **ne prouve rien**.
2. `grep -c "BBR_VERSION 3"` rend **0** : le source est en **tabulations**
   (`#define BBR_VERSION\t\t3`). Utiliser `grep -c "BBR_VERSION"` (= 3).
3. `tr -c "[:print:]" "\n"` est **cassé** dans le busybox de l'image — il complémente un jeu
   *littéral* (`[:print:]` est lu comme les 8 caractères `[ : p r i n t ]`) ⇒ sortie en bouillie
   (`rtt`, `init`, `nt:`…) et **tous les comptes à 0, témoin positif compris**. `grep -ac
   "<chaîne>" fichier` marche directement. ⇒ **Aucun `0` ne se lit sans témoins ± dans le même
   appel.** ⚠️ Et le `.BTF` du `.ko` **porte bien les noms de fonctions** (27 noms `bbr_*` dans
   `tcp_bbr.ko`, dont `bbr_init`, `bbr_main`, `bbr_skb_marked_lost`, `bbr_tso_segs`) : un `0` sur
   un nom de fonction veut dire **inlinée**, pas code absent (`bbr_ecn_cut` en est le cas).

### 6. 🔴 RISQUE — la régression silencieuse à venir
`GENERIC_PATCH_DIR` est indexé sur la version du noyau : `include/target.mk:169`
(`pending$(if $(wildcard …/pending-$(KERNEL_PATCHVER)),-$(KERNEL_PATCHVER))`), avec
`target/linux/mediatek/Makefile:11` `KERNEL_PATCHVER:=6.18`. ⇒ **au passage à 6.19+, `pending-6.18`
n'est plus lu et les 18 patches disparaissent sans aucune erreur** : le module redevient BBRv1,
**le `sysctl` dira toujours `bbr`** et **`modinfo` ne dira rien**.
⇒ **Seul détecteur : la sentinelle** — présence de `version:3` **+** `bw_hi` + `extra_acked` +
`mode` + `phase` dans `ss -ti`. **À rejouer après CHAQUE montée de noyau.**

**Verdict : solide par construction** (arbre unique, patches avant compilation, aucune copie
vanilla, built-in impossible) ; **fragile en visibilité** (une perte de patches est muette).
Aucune correction à apporter — BBRv3 est conforme et actif. Aucune modification de code.

---

## 🔴 Leçons du réalignement de patches (19/09/2026)

> **Déplacé depuis `CLAUDE.md`** (dégrossissage du 20/09/2026, règle 21). Quatre runs CI
> rouges, **quatre causes distinctes**, avant la verte `35426480094` (19/09, `c1417bfb2e` —
> `build` **et** `Deploy packages to gh-pages` passés ; les 4 rouges mouraient **avant
> `dtc`**). Détail des runs : §18/09/2026 en tête de ce fichier.

1. **Aligner sur le tip amont VISÉ**, pas sur celui qu'on croit courant — le tip du PR
   #24038 avait bougé (force-push de `chbgdn`) et nos 8 fichiers `675-*` divergents ont dû
   être recalés sur `db25d8281e68`.
2. **La garde est aveugle aux patches de LA FOURCHE** : le sweep automatique ne voit que
   ce qu'il sait comparer à l'amont.
3. **La CI meurt au premier échec** ⇒ un run rouge ne prouve rien sur les patches situés
   **en aval** du point d'arrêt (d'où « `699-*` toujours pas compilé » alors que 4 runs
   l'avaient « traversé »).
4. **Le réalignement au niveau FICHIER est insuffisant** : il faut apparier par le **jeu de
   changements** et **rejouer chaque hunk**.
5. 🔴 **Un rejeu `patch` prouve l'APPLICATION, pas la cohérence SÉMANTIQUE** — un label
   **défini** dans un patch et **référencé** dans un autre est **invisible** au rejeu (le
   sweep « 133/133 OK » du 19/09 ne pouvait pas le voir) : il ne tombe qu'au **`dtc`**.
   ⇒ Après tout réalignement, **recenser les `&label` et vérifier que chacun a encore son
   `label:`** dans l'arbre.

🔎 **Signal faible à ne jamais ignorer** : `patch --verbose` avec un **offset ≠ 0** = ancre
`@@` **périmée**, appliquée **en silence**. Constaté jusqu'à **40 lignes** de décalage sur
`699`/`700`/`721`/`731` (port de l'amont `db25d82`, commit `7feabfea4f`) ; `650` et `915-01`
avaient été **écartés** (fourche assumée).

⚠️ **NOMS de fichiers `675-*` divergents** de ceux de l'amont ⇒ apparier **par le préfixe
`675-NN`, jamais par le nom**.

## 📜 Série `675-*` — ce qui est prouvable dans l'image flashée

**Tip flashé = `20cb8de79f`** (r41005, CI verte run `35027512595`) : portage de la garde
`thoff==0` du PR openwrt#24038 en **`675-09`**, suivants renumérotés `675-10`→`675-14`
⇒ série à **14 patchs**. ⚠️ Sa mention « **en 1:1 avec le PR** » est **PÉRIMÉE** (elle datait
d'avant le force-push) — mais le **payload est identique 14/14** depuis le réalignement.

- **Seule la SÉRIE est prouvable** dans l'image : `dev_fill_bridge_path` dans kallsyms.
- **`675-09` n'a AUCUN discriminant nominal** (ni symbole ni chaîne) : la garde elle-même ne
  se prouverait que par **désassemblage de `nft_flow_offload.ko`**.
- `708-02` **v5** : discriminant **`nf_flow_fdb_del`**, hack `710` présent, `qosify`/`qosmate`
  absents de l'image.

## ⛔ CLOS — « dégradation WiFi ressentie à `r41057` » (08/10/2026) — aucun vecteur identifié

Contexte : `74fc086d3c` (`r41057`, série `676-01/02/03` + `subsys/394`) a été ressenti comme une
régression WiFi. Le diagnostic initial (« `676-03`/`394` fait passer le WiFi au PPE ») est
**RÉFUTÉ**.

**Trois preuves indépendantes** :
1. `675-03` (« Add DEV_PATH_MTK_WDMA », **antérieur** à `r41056` : `7c1e28453d`, `6a1b7631c9`) rend
   `DEV_PATH_MTK_WDMA` **résolvable** ⇒ `info->indev` = netdev WiFi ⇒ `nft_is_valid_ether_device()`
   ⇒ `xmit_type = FLOW_OFFLOAD_XMIT_DIRECT` — **côté base**, sans `676-03`.
2. Doc interne (`patches-fork.md`, **04/09**, image ≪ `r41056`) : le WED TX ring est alimenté par
   la PPE via `mt7915_net_fill_forward_path` ⇒ flux WiFi au PPE **bien avant** la série.
3. `74fc086d3c` **supprime `699`** (fork-local : offload même à chemin **inconnu**,
   `out.ifindex = dst->dev`) et le **remplace** par `676-02` (**refus** d'offload) ⇒ **moins** de
   flux offloadés, jamais plus.

**Analyse de code `r41056` → `HEAD`** — 4 commits, 7 fichiers patch, **aucun dans `mt76`/`mac80211`** :

| delta | effet sur l'offload HW |
|---|---|
| `676-01` (ctx refactor) | **neutre** — ctx dupliqué à l'identique (`ctx.dev = dev`, `ctx.daddr ← ha`) ; seul écart : `ether_addr_copy` (6 o) au lieu de `memcpy(…, 32 o)` ⇒ padding `daddr` à zéro, sans objet en Ethernet/WiFi ; `mtk_flow_get_wdma_info` : même ctx |
| `676-02` (bail-out, remplace `699`) | **−** — chemin indécidable ⇒ plus offloadé du tout |
| `676-03` + `394` | **redondant** de `675-03` ⇒ **retirés** par `4bd0ac7967` |
| `708-03` (priorité) | **neutre par ABSORPTION** — émet `FLOW_ACTION_PRIORITY` dans `nf_flow_rule_route_common()` **et** l'accepte dans `mtk_ppe_offload` (`case` ajouté) **dans le même commit** ⇒ sur `r41056` le champ n'existe pas, donc **aucune règle ne porte jamais l'action** ⇒ **même ensemble de flux offloadés**. Résidu : le fast-path SW écrit `skb->priority = rt_tos2priority(tos)` (2/4/6, `sysctl_ip_fwd_update_priority` **défaut 1**, `inet_init_net`) ; avec le `sch->handle = 0` des enfants `cake_mq`, ce majeur 0 **volait le tin** (AF13 → Voice etc.) — corrigé par **`701-05`** porté le 23/12, pas par `708-03` (jamais actif, neutre par absorption) |
| `719-01`/`719-02` (upper stats) | comptabilité seule ; coût `dev_get_by_index_rcu` **par paquet** sur le fast-path SW |
| `650` (`xt_FLOWOFFLOAD` vendored) | recopie **fidèle** de `676-02` (`err_dst_release`, `return -ENOENT`) ⇒ **−** ; chemin iptables-legacy, **non emprunté en fw4/nft** |

⇒ **Aucun commit de `r41056→HEAD` n'AUGMENTE l'offload HW.** Seul candidat restant = `676-02`
(plus de forwarding logiciel ⇒ softirq/horloge), **non tranché** : il ne se prouve que par un
**A/B reflash `r41056`** (règle 19, coupure réseau). **Classé sans suite** — décision Christophe,
08/10/2026.

**Relevé de contrôle** (08/10, 21:09 UTC, `r41060`, **WiFi**, IPv6, Waveform) : note **A** partout,
**0 perte**, base 5,3 ms ⇒ bloat médian **+5,5 / +6,9 / +13,5 ms** (down / up / bidirectionnel),
**423 Mb/s** down / **157 Mb/s** up. ⚠️ Goulot = **le lien WiFi lui-même** (ligne 5 Gb/900 Mb,
shaper `850Mbit`) ⇒ l'uplink **n'est jamais saturé** ⇒ ce relevé **n'exerce pas `cake_mq`** : il
constate un WiFi sain, il ne valide **ni ne réfute** le shaping. Pire cas = **bidirectionnel**
(18,8 ms médian, 60 max) et **démarrage** d'upload (15,4 ms) = contention de lien radio.

⚠️ **Dettes documentaires ouvertes (non traitées ici)** : `patches-fork.md` §676 dit encore que
`676-03` est **en place** et que `394` « **reste** » en `subsys/` — **faux** depuis `4bd0ac7967` ;
`708-03`, `719-01`, `719-02` n'y sont **pas catalogués**.

## 📥 Reçu de `CLAUDE.md` — 16/10/2026 (dégrossissage règle 21)

> Blocs rapatriés de `CLAUDE.md` §« Contexte » (récit du pin), §« Surveillances actives »
> (chantiers clos) et §« Architecture » (mécanique BBRv3 6.19+), où ils sont réduits à un
> pointeur. **Rien de nouveau** : copie à la lettre.

### ⛔ Clos — ne pas rouvrir (liste consolidée au 16/10/2026)

DANGER FLASH mqprio (levé r41003) · `50-fw4-bridge-reload` (**revient** par le paquet `firewall4`
amont durci = **remplacement, pas réouverture**) · « black box » immi803 = **ATF + SMC
propriétaire**, indisponible ici · « Playback Prime réel » (en suspens) · ressenti WiFi `r41057`
(**08/10 : aucun vecteur**, `676-02` seul candidat, A/B `r41056` non retenu).

### 🆕 16/10/2026 — pin du feed `packages` : le récit du run rouge

Le **16/10 à 03:02**, le feed amont est passé à **miniupnpd 2.3.11** (merge `dd29469e22`,
« Merge Official Source ») **sans re-baser nos patches fork** ⇒ `020-descr-filter-fix.patch`
casse (**5 hunks sur 7 en échec**) ⇒ `package/stamp-compile` échoue
(`package/Makefile:192`) ⇒ `make world` meurt **avant** `target/stamp-install`
(`Makefile:133` : les images sont produites **en dernier**) ⇒ **aucune image produite**.

⚠️ **Un artefact de run rouge n'est pas flashable** — prouvé sur le log de 102 Mo de
`38850767014` : `squashfs-sysupgrade` = **0** occurrence, marqueurs post-image
(`make -r package/index`, `json_overview_image_info`, `make -r checksum`, `sha256sums`) = **0**,
seuls des `.apk` (~1045× `fakeroot … apk mkpkg`) et des blobs u-boot/TF-A dans `bin/`. L'archive
n'existe que parce que l'étape d'upload est en `if: always()`.

**Remède retenu** — un **PIN**, pas une réparation de patch : `feeds.conf.default` porte
`src-git packages https://github.com/immortalwrt/packages.git^0d7620f1ab7d660c2e285cddbec85372989e591`
(`0d7620f1ab7d` = `sing-box: Update to 1.14.3`, 15/10 09:30). Commit du pin = **`fe834c1ff6`**,
CI `38925214031` ✅ (4 h 29 min 36 s), flashé le 16/10 vers 22:10 (`r41073-fe834c1ff6`).
⚠️ Seule la ligne **`packages`** est épinglée ; `luci`/`routing`/`telephony`/`video` restent
**flottantes** ⇒ elles peuvent dériver et casser un build de la même façon.
⚠️ **Piège de méthode** : `gh api 'commits?until=<date>'` liste par date de **committer** sur
tout le DAG fusionné ⇒ il désigne un commit du **côté amont** au lieu du tip immortalwrt.
L'autorité est le **log de la CI**, ou la topologie de fusion (`dd29469e22^1`).
Mécanique du pin : syntaxe `^<sha>` (`scripts/feeds:228` `split(/\^/, …)`), clone `--depth 1`
puis `git fetch --depth=1 origin <sha>` (`scripts/feeds:166`) ; `feeds.conf` primerait sur
`feeds.conf.default` (`:91`) et n'existe pas ici ; `customfeeds.list` (apk) est **indépendant**.

**✅ Vérification dans le log du run vert (16/10, run `38925214031`, job `build`, étape 9
« Update feeds » = `success`)** — le pin est **effectif**, prouvé par trois lignes brutes :

```
Updating feed 'packages' from 'https://github.com/immortalwrt/packages.git^0d7620f1ab7dd660c2e285cddbec85372989e591' ...
 * branch            0d7620f1ab7dd660c2e285cddbec85372989e591 -> FETCH_HEAD
HEAD is now at 0d7620f1 sing-box: Update to 1.14.3
```

Le SHA épinglé apparaît **deux fois** (URL du feed + `FETCH_HEAD`) et le feed est réglé sur
`0d7620f1`. ⚠️ **Méthode de lecture du log** : `gh run view --job <id> --log` ne rend **rien** sur
ce run (log de **110 Mo**) ⇒ passer par l'archive de l'API
(`gh api repos/…/actions/runs/<id>/logs > logs.zip`, 6,9 Mo) puis `unzip` + `grep`. Le zip contient
un seul fichier `0_build.txt` (toutes les étapes concaténées).
⚠️ **Push** : au 16/10, `fe834c1ff6` était **déjà sur `origin/openwrt-6.18`** (HEAD == origin après
`git fetch`) ⇒ l'étape « push » est un **no-op** ; la CI du tip avait **déjà tourné** et était verte.

### 🔴 BBRv3 — mécanique de la régression silencieuse (complément de §6 ci-dessus)

⛔ **Régression silencieuse à 6.19+** : `pending-6.18` n'est plus lu (`GENERIC_PATCH_DIR` indexé
sur `KERNEL_PATCHVER`, `include/target.mk:169`) ⇒ BBRv3 **disparaît sans erreur** (`sysctl` dit
toujours `bbr`, `modinfo` est muet par `CONFIG_MODULE_STRIPPED=y`) ⇒ **la sentinelle `ss -ti`
est le SEUL détecteur**. Détail du mécanisme : §« Mécanisme BBRv3 » plus haut.

---

## 🆕 07-08/11/2026 — iproute2 7.3.0, l'épisode de la sentinelle, et la PR #24038

Trois chantiers clos le même week-end, dont un **incident de méthode** qui a coûté deux flashs.

### a) Lot de paquets : odhcpd, uhttpd, ucode, iproute2 (`25687f19cb`)

| Paquet | Avant | Après |
|---|---|---|
| odhcpd | `2026-06-28` / `68f38269` | `2026-10-28` / `26aa64a0` |
| uhttpd | `2026-10-19` / `ca796d7d` | `2026-11-05` / `93b05e0b` |
| ucode | `2026-10-23` / `aabdeb4f` | `2026-10-28` / `dfc64d41` |
| iproute2 | 7.2.0 | **7.3.0** |

Quatre patchs stock ré-ancrés (130, 140-keep_libmnl_optional, 150-keep_libcap_optional,
200-drop_libbsd_dependency) : **en-têtes de hunk seulement**, comparés à la version 7.3.0.
`PKG_HASH` d'iproute2 vérifié **contre l'archive téléchargée** (sha256 `5c1789d2…`).
`apk list -u` = 0 après flash.

### b) 🔴 L'INCIDENT : trois patchs supprimés sur une preuve circulaire

Les `400-bbr3-0001..0003` (affichage BBRv3 et `ecn_low` dans `ss`, parseur `ip route …
features ecn_low`) ont été **supprimés** au motif que « 7.3.0 les avait absorbés ».

**Pourquoi c'était faux** : en testant ces patchs contre 7.3.0, un `patch -p1 --batch`
a été lancé **sans `--dry-run`** dans l'arbre qui servait de **référence brute**. Il est devenu
l'arbre patché. Les vérifications suivantes (« 7.3.0 contient déjà `bbr_phase_to_str` »,
« 81/81 lignes ajoutées présentes ») lisaient **nos propres patchs** : preuve circulaire, du
pire type — elle produit un résultat, jamais une erreur. Une extraction fraîche de l'archive
(sha256 vérifié) donnait **0 occurrence** de `version:%u`, `bw_hi`, `ecn_low`,
`RTAX_FEATURE_ECN_LOW`.

**Conséquences mesurées sur `r43062`** : `ss -ti` privé de `version:3`, et **`rc.local:62`
(`ip route change default … features ecn_low`) rejeté au boot** ⇒ BBRv3 tourne sans
l'indication ECN basse latence. Le noyau, lui, n'a jamais été en cause : sonde netlink
statique cross-compilée ⇒ **`BBRINFO payload=52 octets`** ; BTF du module `tcp_bbr` ⇒ structure
étendue. **Le défaut était côté affichage/parseur, pas côté congestion control.**

**Réparation** (`7f1b4db1a6`) : les trois patchs restaurés et **ré-ancrés en chaîne** — arbre
brut 7.3.0 **plus les 16 patchs stock déjà appliqués** (l'état réel du build), sinon il reste
un offset. 19/19, 0 offset, 0 fuzz. Les hunks de manuel d'`ecn_low` réécrits pour la page
7.3.0, dont la section « features » a été restructurée.

**Leçons** : (1) l'arbre de référence est **en lecture seule** — copie + `--dry-run` ;
(2) `patch --batch` applique **à l'envers** un patch déjà présent, **sans erreur** (`assume -R`) ;
(3) les fichiers « plain » de `git.kernel.org` pour `?h=vX` **ne sont pas** ceux du tag
(6 fichiers sur 6 différaient de l'archive).

### c) La garde CI « Prepare sources and patches » était aveugle

Deux pièges mesurés, tous deux **silencieux** :
- `find … -maxdepth 3` ratait **40 dossiers** de la forme `package/<cat>/<sous-cat>/<nom>` —
  dont `hostapd`, `dnsmasq`, `firewall4`, `iptables`, `nftables` et **`iproute2`** ;
- le **nom kconfig n'est pas celui du dossier** (iproute2 → `ip-full`/`ip-tiny`/`tc-*`) ⇒
  même à la bonne profondeur, le paquet était sauté sans un mot.

Corrigé (`d51cb23ea5`) : lecture de `PKG_NAME` + `define Package/<nom>` + `BuildPackage,<nom>`
dans le `Makefile`, et **plus de borne de profondeur**. Second correctif (`8d4ca49c6d`) :
sauter les paquets qui incluent `include/bpf.mk` (`xdp-tools` exige `llvm-bpf`, construit bien
plus tard — ce n'est pas une ancre périmée).
**Résultat** : 34 paquets préparés contre 12, en ~2 minutes, et les patchs de paquets validés
à la **15ᵉ minute** au lieu de la 4ᵉ heure.

### d) PR openwrt#24038 « bridge offload » — examinée, un seul manque, effet nul

PR **ouverte**, jamais fusionnée (auteur `chbgdn`, 10 commits, +2 743/−31). Les 10 commits ont
été départagés par les **ensembles de lignes** (pas par titre ni hash ; `patch-id` inutilisable
entre arbres différents) :

- `675-01..10`, `675-12`, `675-14` : **identiques** aux nôtres — déjà portés par `7c1e28453d` ;
- **`675-11`** : le seul manque — `.ieee80211 = true` dans le contexte de chemin,
  contrôle d'erreur de `nft_dev_path_info()`, champs `bridge_path`/`bridge_vlan`/`port_vlans` ;
- **`675-13`** : indissociable du `675-11` (le prendre seul casse `675-13`, `Hunk #1 FAILED at 373`) ;
- `firewall4` 001/002 : **versions concurrentes** des nôtres (la PR suit `flow_offloading*`,
  nous gardons `bridge_flow_offloading*`) ; son en-tête dit que la flowtable bridge **remplace
  `bridger`**, que nous faisons tourner ;
- airoha (2 commits) : **hors plateforme** ; `filogic/target.mk` : **déjà plus complet** ;
- `case DEV_PATH_BR_VLAN_KEEP_HW` : **sans effet** (notre `switch` n'a ni `case` ni `default`).

**Porté** (`ee3783cd8a`) : `675-11` + `675-13` de la PR, et **`675-15`** (le nôtre) ré-ancré —
la nouvelle `675-11` ajoute 4 lignes qui décalaient ses 4 hunks. 3 fichiers, +15/−20.
Dry-run **745/745, 0 offset, 0 fuzz** ; CI verte ; flash `r43064`.

🔴 **Effet mesuré : NUL.** Sur `r43062`, **avant** le portage, la table PPE contenait déjà une
entrée vers `f8:ac:65:25:46:44`, MAC d'un client WiFi. Les flux WiFi étaient donc déjà déchargés
sans le drapeau. **C'est un alignement amont pour les noyaux futurs, pas un gain** — ne pas le
présenter comme une amélioration de l'offload WiFi.

### e) Vérification en six points, sur le routeur (`r43063`/`r43064`)

| Point annoncé | Verdict |
|---|---|
| RSS v5 / stats XDP | ✅ `/sys/kernel/debug/mtk_rss/hash_type` = `ipv4=7 ipv6=7`, compteurs `rx_xdp_*` par file |
| deferred setup + affinité IRQ | ✅ 5 IRQ Ethernet + `mtk_eth`, 12 threads `napi/mtk_eth`, `irqbalance` actif |
| packet steering | ✅ `0` partout, cohérent avec le choix |
| horloge MT7986 | ✅ 90 s distant = 90,29 s hôte — **pas de dérive mesurable** |
| WED | ✅ 51 symboles `mtk_wed_*`, aucune erreur, PPE actif |
| RX descriptor ordering, page pool leak, mt7530 | ⚪ **aucun témoin d'exécution possible** |
| Démontage des flux au roaming | ⛔ **test préparé puis abandonné** (décision de Christophe) |

⚠️ `ethtool -L eth0/eth1 tx 4` (`rc.local:29-30`) = **choix délibéré** ; l'avertissement
`selects TX queue 5, but real number of TX queues is 4` en découle et **ne se signale pas**.

---

## 🆕 10/11/2026 — `tcfilter` : paquet installé, aucune règle active

**Origine** : `openwrt/packages` → `net/tcfilter/`, commit `acdc070b06` (06/09/2026), auteur
Mark Abe. Présent dans notre feed épinglé `immortalwrt/packages` @ `0d7620f1ab`, mais **absent
de la clôture du build** (arbre `gh-pages` complet : 3 057 entrées, non tronqué, aucune
occurrence) ⇒ `apk add tcfilter` aurait échoué. Ajouté à **`FLOOR_PKGS`** (`67e47d3849`), build
`42728649871`, image **`r43066`** : le paquet est **dans l'image** *et* **publié**
(`packages/aarch64_cortex-a53/packages/tcfilter-1.0-r1.apk`).

**Ce qu'il est** : un front-end UCI mince (`Build/Compile` **vide**, `PKGARCH:=all`) qui installe
un init procd (272 l.), `/etc/config/tcfilter` (conffile) et deux hotplugs `30-tcfilter`
(`iface`, `net`). Il découpe `spec` par `set -f` + `set -- $spec` puis l'exécute en
`tc filter add dev … ingress pref … "$@"` : **aucun `eval`**, pas d'exécution de shell, mais des
**arguments `tc` arbitraires en root**.

**État relevé sur `r43066`** : service **`enable`** (le `default_postinst` d'OpenWrt active tout
script d'init installé — ce n'est pas un réglage manuel), **aucun filtre tcfilter actif** (aucun
`pref 49152-49154` sur aucune interface, `/var/run/tcfilter.state` = 0 ligne), configuration =
**exemples livrés, tous `enabled='0'`**. Les filtres ingress présents viennent d'ailleurs :
`bridger_input` sur `lan1` (pref 47872), chaîne `ctinfo` + `mirred` vers `ifb4eth1` sur `eth1`
(pref 10).

🔴 **Piège** : les exemples du paquet sont `skip_sw … action drop`. Or le PPE MediaTek
**refuse `gact`** (`mtk_ppe_offload.c:393-394`, `default: return -EOPNOTSUPP`), et `skip_sw`
rend le refus **visible** (`cls_api.c:3649-3650`). Activer un de ces exemples produira donc une
**erreur `tc`** — comportement voulu par le paquet, mais calibré pour un matériel qui délègue le
`drop` (PIE Realtek), pas pour le nôtre.

**`sysupgrade.conf`** : le paquet n'installe **aucun `/lib/upgrade/keep.d/`** ⇒ les liens
`/etc/rc.d/{K10,S99}tcfilter` n'étaient pas préservés. Ajoutés le 10/11 (sauvegarde
`/etc/sysupgrade.conf.bak-20261110`), vérifié par `sysupgrade -l` qui liste désormais les trois
entrées (`/etc/config/tcfilter` l'était déjà, par `conffiles`).

**Non porté** : `luci-app-tcfilter` (branche `luci-app-tcfilter` de `mab-wien/luci`,
**openwrt/luci#9004 ouverte, non fusionnée**). Son ACL `write: uci tcfilter` donnerait à un
utilisateur rpcd des arguments `tc` exécutés en root ; le **paquet seul n'installe aucune ACL**.

---

## 🆕 10/11/2026 — compteur `nftables` en tête de `forward` (diagnostic du contournement PPE)

**Ajout** : une ligne dans `/etc/firewall.user` (sauvegarde `firewall.user.bak-20261110`, 715 o)
et son application à chaud :

```
nft insert rule inet fw4 forward iifname "br-lan" oifname "eth1" meta l4proto tcp counter
```

**Pourquoi `insert`** : `fw4` place `meta l4proto { tcp, udp } flow add @ft` dans `chain forward`.
Une règle ajoutée en **queue** passe après elle et ne voit rien des flux déchargés. Insérée en
tête (handle 410, avant le handle 350 du flowtable), elle voit les paquets d'avant déchargement.

**Mesure du 10/11** : compteur passé de `packets 5 / 1639 o` à `packets 26 / 20060 o` en 25 s,
avec **7 entrées PPE** au même instant. ⚠️ **Correction d'une affirmation trop forte** : j'avais
annoncé « ≈ 1 paquet par flux » ; la mesure montre plusieurs paquets par flux (poignée de main
et premiers paquets avant que le matériel prenne le relais), plus les flux qui ne sont jamais
déchargés. La règle ne compte donc **pas** une fois par flux, mais **les paquets pré-déchargement**.

**Ce que la règle ne fait pas** : aucun verdict — elle compte et laisse passer. Ni le shaper, ni
les filtres ECN, ni le root d'`eth1` ne sont touchés (table `inet fw4`, pas `tc`).

**Retrait** : `nft -a list chain inet fw4 forward` → `nft delete rule inet fw4 forward handle 410`,
**et** restaurer le fichier (`cp -a /etc/firewall.user.bak-20261110 /etc/firewall.user`), sinon la
ligne revient au prochain `fw4 restart`.

**⛔ RETIRÉ le 10/11** — le compteur a été enlevé à la demande de Christophe : `nft delete rule
inet fw4 forward handle 410`, `/etc/firewall.user` restauré depuis la sauvegarde (9 lignes,
vérifié), sauvegarde supprimée. `chain forward` repart directement sur
`update @fc_map` puis `flow add @ft` : plus aucune règle de diagnostic sur le chemin des
premiers paquets. Les filtres ECN (2 `pedit` en egress) et le root `cake_mq` sont intacts.

---

## 🆕 12/11/2026 — dépôt amont ImmortalWrt ré-ouvert, **taggé `@upstream`**

**Problème** : depuis le 30/10 (`9b1720ba8`), le routeur ne pointait que sur les feeds du fork ;
or le fork ne publie que ce que sa CI compile (cœur + kmods + `FLOOR_PKGS`). Un paquet absent de
l'image était introuvable, et `99-reinstall-packages` ne pouvait plus le restaurer.

**Cause exacte, citable** : `include/feeds.mk:49-62` émet une ligne **commentée** pour tout feed
réglé à `m` — et `build.yml:105-109` met les cinq feeds à `m`. Et `scripts/package-metadata.pl:372-374`
n'ajoute `ALL_NONSHARED` **qu'aux paquets sans champ `repository`**, donc **jamais** aux paquets de
feed : `CONFIG_ALL_NONSHARED=y` ne les sélectionne pas. D'où `tcfilter` absent de l'index jusqu'à
son passage en `FLOOR_PKGS` (10/11).

**Solution retenue** : deux lignes dans `/etc/apk/repositories.d/customfeeds.list` (fichier
**préservé au flash**, contrairement à `distfeeds.list` qui est régénéré) :

```
@upstream https://downloads.immortalwrt.org/snapshots/packages/aarch64_cortex-a53/base/packages.adb
@upstream https://downloads.immortalwrt.org/snapshots/packages/aarch64_cortex-a53/packages/packages.adb
```

**Pourquoi ça marche** — lu dans la source d'apk-tools 3.0.5 (`b5a31c0d8`) :
- `repoparser.c:145,177-209` : un mot commençant par `@` dans le fichier de dépôts est un **tag** ;
- `solver.c:1089` : `default_repos = apk_db_get_pinning_mask_repos(db, APK_DEFAULT_PINNING_MASK)`
  et `apk_database.h:165-166` : le masque par défaut ne contient que le tag **0**, non tagué
  ⇒ un dépôt tagué **n'est pas candidat** aux opérations ordinaires ;
- `app_add.c:169` : la syntaxe `name(@tag)([<>~=]version)` est officielle.

**Vérifié sur le routeur le 12/11** (tout en `--simulate` d'abord, sur un `--repositories-file`
jetable, puis après application) :
- `apk update` → **7585** paquets disponibles ;
- `apk add --simulate tmux@upstream` → `libevent2-core7@upstream` **(1/2)** puis `tmux@upstream` **(2/2)**
  ⇒ **les dépendances héritent du tag** ;
- `apk add --simulate tmux` (sans tag) → **`masked in: @upstream`** ⇒ isolement prouvé par apk lui-même ;
- `apk upgrade --simulate` → **0 ligne `upgrading`** ⇒ `ip-full`, `tc-full`, `ss` (7.3.0-r1) **hors d'atteinte**.

⚠️ **Le feed `base` amont est indispensable** : sans lui, `tmux@upstream` échoue sur
`libevent2-core7 (no such package)` — première tentative du 12/11, corrigée en ajoutant `base`.

⚠️ **Fait constaté au passage** : `customfeeds.list` portait **déjà** deux dépôts amont **sans tag**
(`routing`, `telephony`). L'isolement n'était donc pas complet avant aujourd'hui ; rien de patché
n'y vit, mais c'est un candidat à taguer si l'on veut fermer complètement.

**Limites connues** : les `kmod-*` amont **ne s'installeront pas** (ABI noyau `6.18.56`) ; un paquet
installé via `@upstream` **survit au reboot mais pas au flash**.

**Sauvegarde** : `/etc/apk/repositories.d/customfeeds.list.bak-20261112` (540 o).
**Retrait** : restaurer la sauvegarde, puis `apk update`. Les paquets déjà installés depuis l'amont
se retirent par `apk del PAQUET`.

### 12/11/2026 (suite) — `routing` et `telephony` tagués à leur tour

Ces deux feeds amont étaient présents **sans tag** : `apk upgrade` pouvait donc y prendre des
paquets. Taguer était sans risque — **aucun paquet installé n'en venait** (`apk list -I | grep -E
"feeds/(routing|telephony)"` → 0).

Vérifié après coup :
- `apk update` → toujours **7585** paquets ; `apk upgrade --simulate` → **0 upgrading** ;
- `apk add --simulate bird2` → **`masked in: @upstream`** ; `bird2@upstream` → s'installe ;
- `apk add --simulate miniupnpd-nftables@upstream` → propose **2.3.9-r3 → 2.3.11-r1** : le dépôt
  reste joignable **sur demande explicite**, et seulement ainsi.

**Reste non tagué** : les trois dépôts du fork (`target-packages`, `packages`, `luci`) — c'est
voulu — et **`lucas-albers-lz4`**, un feed **tiers**, qui conserve donc un droit de mise à jour.
À taguer aussi si l'on veut un isolement complet.

**Sauvegarde** : `customfeeds.list.bak-20261112` (540 o) — antérieure aux deux changements du jour,
donc rollback valable pour l'ensemble.

### 12/11/2026 (fin) — le feed tiers `lucas-albers-lz4` tagué `@tiers`

Seul dépôt non-fork encore non tagué. Un paquet installé en venait : `luci-app-fwlive-0.1.55-r1`
(noarch). Conséquence assumée : **`apk upgrade` ne le mettra plus à jour** ; il faudra
`apk add luci-app-fwlive@tiers`.

**Tag distinct, pas `@upstream`** : ce n'est pas ImmortalWrt, et les confondre rendrait la
configuration menteuse. Deux tags, deux provenances.

Vérifié : `apk policy luci-app-fwlive` liste la version depuis `lib/apk/db/installed` **et** depuis
`@tiers` ; `apk policy tmux` la liste depuis `@upstream`. `apk upgrade --simulate` → **0 upgrading**.
⚠️ La simulation `apk add luci-app-fwlive[@tiers]` ne discrimine pas ici (la version installée est
déjà la plus récente de ce feed) — c'est `apk policy` qui atteste le tag.

**État final de `customfeeds.list`** : trois dépôts **non tagués**, tous au fork
(`target-packages`, `packages`, `luci`) ; le reste est tagué (`@upstream` ×4, `@tiers` ×1).
Le périmètre par défaut — celui qu'`apk upgrade` peut toucher — est donc **exactement le fork**.

### 12/11/2026 — `/usr/sbin/apk-install` : installer depuis un dépôt tagué, sans risque

**Pourquoi** : avec les dépôts tagués, LuCI ne sait plus installer les paquets amont. Son
`/usr/libexec/package-manager-call` fait `apk query --available '*'` **sans tag** (donc il les
*liste*) et `apk add <paquet>` **sans tag** (donc l'installation **échoue**, `masked in: @upstream`).
Constat mesuré : 7 479 paquets distincts visibles, installation impossible pour ceux qui viennent
d'un dépôt tagué.

**Ce que fait le script** (POSIX sh, busybox) : `apk-install [-t TAG] [-y] PAQUET…`
1. ajoute `@upstream` (ou le tag donné en `-t`) aux noms qui n'en portent pas ;
2. **simule** (`apk add --simulate`) et s'arrête si la simulation échoue, en suggérant `apk update` ;
3. **refuse** si la sortie contient `upgrading|downgrading|reinstalling|purging|removing` —
   c'est le garde-fou : on n'installe que du **nouveau** ;
4. affiche le plan, demande confirmation (`-y` pour passer) ;
5. installe.

**Tests du 12/11, sur le routeur** :
- `apk-install miniupnpd-nftables` → **refus**, rc=1 : « la transaction toucherait un paquet déjà
  installé : (1/1) Upgrading miniupnpd-nftables@upstream (2.3.9-r3 -> 2.3.11-r1) » ;
- `apk-install nload` → « rien à installer », rc=0 ;
- `apk-install cowsay` → simulation en échec, message + suggestion `apk update` ;
- `apk-install -y tmux` → **installation réelle** : `libevent2-core7@upstream` + `tmux@upstream`,
  `tmux -V` → 3.7c ; puis `apk del tmux` → les deux purgés, retour à 388 paquets.
  ⚠️ `apk del` **purge aussi les dépendances orphelines** (comportement apk 3, confirmé par
  `--simulate` avant de lancer).

**Persistance** : `/etc/sysupgrade.conf` porte `/usr/sbin/apk-install` (vérifié par
`sysupgrade -l`) — sans quoi le script disparaîtrait au flash. Sauvegarde du fichier :
`sysupgrade.conf.bak-20261112b`.

**Limite** : le script n'installe que ce que les dépôts tagués contiennent ; il ne remplace jamais
un paquet existant, même si c'est ce qu'on voudrait. Pour une mise à jour assumée d'un paquet
précis : `apk add PAQUET@upstream` directement.

### 12/11/2026 — helper LuCI patché : installer un paquet amont depuis l'interface

**Problème** : `luci-app-package-manager` appelle `/usr/libexec/package-manager-call`, qui fait
`apk add <paquet>` **sans tag** ⇒ tout paquet d'un dépôt tagué échoue (`masked in: @upstream`),
alors que la liste, elle, les affiche (`apk query --available` ignore les tags).

**Patch** (une insertion après la ligne 94, `stderr=$(cat /tmp/ipkg.err)`) : si `apk add` échoue
**et** que l'erreur contient `masked in: @`, réessayer en suffixant chaque argument de `@upstream`
— **après une simulation** qui refuse `upgrading|downgrading|reinstalling|purging|removing`.
Même garde-fou que `apk-install`, appliqué dans le helper.

**Appliqué** (`6f93e1c5…`, 3339 o) ; sauvegarde `/usr/libexec/package-manager-call.bak-20261112`
(`eee1d90b…`, 2542 o) ; ajouté à `/etc/sysupgrade.conf` (vérifié par `sysupgrade -l`).

⚠️ **Piège rencontré** : `cp /tmp/pmc.new /usr/libexec/package-manager-call` a **perdu le bit
exécutable** (755 → 644). rpcd n'aurait plus pu lancer le helper, et LuCI aurait échoué **sans
message clair**. Corrigé par `chmod 755` — mais toujours vérifier le mode après un `cp` sur un
fichier exécutable.

**Tests du 12/11** :
- `/usr/libexec/package-manager-call install tmux` → `{"code":0,"pkmcmd":"apk add tmux@upstream", …}`
  et les deux paquets installés ⇒ **le chemin visé fonctionne** ;
- `install miniupnpd-nftables` → `{"code":0,"pkmcmd":"apk add miniupnpd-nftables"}` : **le test
  n'exerce pas le refus**, car le premier essai réussit (paquet déjà installé, aucun candidat dans
  les dépôts non tagués ⇒ no-op). Le garde-fou n'a donc **pas** été déclenché ici ; sa logique est
  identique à celle d'`apk-install`, où le refus a été **mesuré** (miniupnpd 2.3.9→2.3.11 refusé).
- Nettoyage : `apk del tmux` → 388 paquets, `apk list -u` = 0.

⚠️ **Risque de maintenance** : le fichier appartient au paquet `luci-app-package-manager`. Une
mise à jour de ce paquet écrasera le helper — mais comme il est dans `sysupgrade.conf`, c'est la
version **modifiée** qui reviendra au flash suivant. Après toute mise à jour de LuCI : comparer
`md5sum /usr/libexec/package-manager-call`.

### 13/11/2026 — bouton « Upgrade » de LuCI corrigé (helper, 2ᵉ patch)

**Le défaut** : `pkgmgr.js:1081` envoie la **même** commande pour « Installer » et « Mettre à
jour » (`data-command: install`). Or `apk add PAQUET` sans tag, sur un paquet **déjà installé**,
réussit sans rien faire (aucun candidat dans les dépôts non tagués) ⇒ LuCI annonçait un succès
et rien ne changeait.

**Correction** — ajout d'un second bloc dans `/usr/libexec/package-manager-call`, après celui du
12/11 : quand `apk add` rend **0** et que l'action est `add`, on **re-simule** avec `@upstream` ;
si la simulation propose une action :
- `Downgrading`, `Reinstalling`, `Removing`, `Purging` ⇒ **refus systématique** ;
- `Installing`, `Upgrading`, `Replacing` ⇒ accepté **seulement** pour les paquets explicitement
  nommés par l'appelant (liste blanche construite depuis `"$@"`) ;
- sinon `code=1` + `stderr="Refuse (transaction hors perimetre) : …"`, pour que LuCI **affiche
  l'échec** au lieu d'un faux succès.

**⚠️ Bug de ma première version** : la condition extérieure ne testait que
`Installing|Upgrading|Replacing` — une transaction de **downgrade** n'entrait donc jamais dans le
bloc, et le refus ne se déclenchait pas (mesuré : `install ip-full` → `code 0`). Corrigé en
ajoutant les quatre verbes à la condition d'entrée.

**Tests du 13/11** :
| Cas | Résultat |
|---|---|
| `install ip-full` | **`code 1`**, `"Refuse (transaction hors perimetre) : Downgrading ip-full"` |
| `install nload` (à jour) | `code 0`, no-op — comportement inchangé |
| `install bird2` (neuf) | `code 0`, `apk add bird2@upstream` → installé, puis `apk del` → 388 paquets |
| `install miniupnpd-nftables` (upgrade réel) | **non exécuté** — l'état changerait ; la branche est la même que les cas acceptés |

Fichier : **4 759 o**, mode **755** (vérifié — le `cp` avait déjà perdu le `+x` la veille).
Sauvegardes : `package-manager-call.bak-20261112` (2542 o, avant le 1ᵉʳ patch) et
`.bak-20261113` (3339 o, avant celui-ci). Déjà dans `sysupgrade.conf`.

---

## 🔴 13/11/2026 — CLOS : `miniupnpd` 2.3.11 est INUTILISABLE avec STUN sur ce routeur

**Constat** : `miniupnpd-nftables` 2.3.11, mis à jour depuis `@upstream`, **démarre puis quitte
immédiatement**. 2.3.9 fait tourner exactement la même configuration depuis le 09/10.

**Ce qui a été éliminé, par `diff` et non par supposition** :
- la **configuration livrée** est identique — `net/miniupnpd/files/upnpd.config` de `master`
  (`PKG_VERSION:=2.3.11`) vs le `.apk-new` écrit par 2.3.9 : **diff vide** ;
- le **script d'init** est identique — 225 lignes de part et d'autre, `diff` vide ;
- le **binaire fonctionne** : avec `use_stun=0`, 2.3.11 **tourne** (mesuré : `running`, ports
  5351/UDP et 5000/TCP en écoute).

**La cause, lue au premier plan** (`/usr/sbin/miniupnpd -f /var/etc/miniupnpd.conf -d`) :

```
STUN: Performing with host=stun.l.google.com and port=19302
wait_for_stun_responses: received responses: 4
parse_stun_response: XOR-MAPPED-ADDRESS 82.65.116.152:47248   (×4, IP publique correcte)
STUN server not supported, not returning OTHER-ADDRESS / support CHANGE-REQUEST's
    required for endpoint-independent (1:1) CGNAT filtering tests per RFC 5780.  (×4)
STUN: Performing STUN failed: No such device or address        ← ENXIO, c'est ICI que ça meurt
Performing STUN failed. EXITING
```

⚠️ **Deux échecs distincts, à ne pas confondre** : le test **CGNAT RFC 5780** (Google ne fournit
pas `OTHER-ADDRESS`/`CHANGE-REQUEST`) n'est qu'un **avertissement** ; ce qui tue le démon est
l'**`ENXIO`** de `upnpstun.c`, non établi.

✅ **Re-confirmé le 09/12/2026** (masquerade du routeur réactivé, test `-d` au premier plan) :
les 4 requêtes STUN réussissent (`XOR-MAPPED-ADDRESS 82.65.116.152`), puis `STUN: Performing
STUN failed: No such device or address` → `EXITING`. ⇒ **le réseau et la chaîne de NAT sont sains ;
c'est le démon 2.3.11 qui est inutilisable avec STUN**. Retiré `external_ip` ⇒ démon refuse la
combinaison puis meurt ; **`use_stun=0` + `external_ip='82.65.116.152'` restaurés** (service
`running`, `ext_perform_stun=no`).

**`ext_perform_stun=allow-filtered` NE SAUVE PAS** — mesuré : l'init patché transmet bien la
valeur (`ext_perform_stun=allow-filtered` dans `/var/etc/miniupnpd.conf`, vérifié), et le démon
**quitte quand même**. Le changelog amont (2025/04/16, dans 2.3.9 : « allow-filtered would allow
failed STUN CGNAT filter check to be ignored » ; 2025/05/26, 2.3.10 : « Fix false negative filtered
STUN CGNAT test for unsupported servers #825 ») ne couvre donc **pas** l'`ENXIO`.

**Conséquence pratique** : entre 2.3.9 et 2.3.11, il faut **choisir** —
- **rester en 2.3.9** (état actuel) et garder STUN, donc la découverte de l'IP publique en
  **double NAT derrière la Freebox** (confirmé : `masq='1'` depuis le 09/12) ;
- ou passer en 2.3.11 **avec `use_stun=0`**, et annoncer aux clients UPnP l'adresse de
  l'interface (`192.168.1.21`) au lieu de `82.65.116.152`.

⛔ **NE PAS mettre à jour `miniupnpd-nftables` vers l'amont** sans refaire ce test : cela casse
l'UPnP du routeur. C'est le premier paquet `@upstream` dont la mise à jour est **nuisible**.

**Détail technique utile** : l'init stock ne sait pas transmettre `allow-filtered` —
`upnpd_write_bool` passe par `config_get_bool`, qui l'aplatit en `1`, et la ligne suivante teste
`[ "$use_stun" -eq 0 ]` (arithmétique, planterait sur une chaîne). Le patch préparé le 13/11
(trois lignes + un `-eq` → `=`) fonctionne : il a été appliqué, vérifié, puis **retiré** — inutile
puisqu'`allow-filtered` ne résout pas le problème.

**État final** : `miniupnpd-nftables 2.3.9-r3`, service `running`, init **stock**, `use_stun=1`,
3 règles nft, aucun résidu `.apk-new`, rien ajouté à `sysupgrade.conf`.
Sauvegardes `.bak-20261113` (init et config) **supprimées le 13/11** une fois l'état vérifié —
il ne reste que `/etc/config/upnpd` et `/etc/init.d/miniupnpd`, tous deux d'origine.

---

## 13/11/2026 — `luci-app-speedtest-ng` installé (paquet TIERS NON SIGNÉ)

**Origine** : `vad-b/luci-app-speedtest-ng`, release `v1.0.1`, asset
`luci-app-speedtest-ng-1.0.1-r1.apk` (19 503 o). Annoncé sur le forum OpenWrt (fil 255465).
Interface LuCI de tests de débit avec historique — s'appuie sur **`speedtestcpp`**.

**⛔ Le paquet n'est PAS signé par une clé connue, et l'auteur n'en publie aucune** (ni dans le
dépôt, ni dans la release). L'installation exige donc **`--allow-untrusted`** : apk ne peut
vérifier ni l'origine ni l'intégrité. C'est le **seul paquet du routeur dans ce cas**.

**Ce qui a échoué d'abord, et pourquoi** — deux causes distinctes :
1. le script de l'auteur fait `apk add --allow-untrusted --upgrade /tmp/….apk` ; il échoue sur
   `libspeedtestcpp` et `speedtestcpp` : **`masked in: @upstream`**. Les dépendances n'existent
   que dans les dépôts tagués, et un `apk add` sans tag ne les voit pas. Le script ne les nomme
   jamais avec le tag — il est écrit pour un système sans dépôts tagués ;
2. `wget` vers `github.com:443` **expire depuis le routeur** (vérifié : `Connection timed out`
   vers 20.250.119.67). C'est `curl` qui passe — le script prévoit ce repli, pas ma première
   tentative manuelle.

**Procédure qui fonctionne** (vérifiée le 13/11) :

```
apk add libspeedtestcpp@upstream speedtestcpp@upstream
```

```
curl -fLsS --max-time 40 -o /tmp/st.apk https://github.com/vad-b/luci-app-speedtest-ng/releases/download/v1.0.1/luci-app-speedtest-ng-1.0.1-r1.apk
```

```
apk add --allow-untrusted /tmp/st.apk
```

```
rm -f /tmp/st.apk
```

**État après installation** : `luci-app-speedtest-ng 1.0.1-r1`, `speedtestcpp` et
`libspeedtestcpp` 1.20.3-r1 → **391 paquets**. Menu `/usr/share/luci/menu.d/luci-app-speedtest-ng.json`,
vue `speedtest-ng`, binaire `/usr/bin/speedtest` (options `--latency --download --upload
--output json`).

⚠️ **Rien de tout cela ne survit à un flash** — ni l'app, ni ses deux dépendances. Les trois
commandes ci-dessus sont la procédure de réinstallation post-flash ; si l'outil devient
indispensable, passer par `FLOOR_PKGS` + build (seules les dépendances sont dans le feed, l'app
ne l'est pas).

⚠️ **Hors périmètre des garde-fous** : cette application n'est couverte ni par `apk upgrade`, ni
par `apk-install`, ni par le helper LuCI patché. Une mise à jour de l'app se fait à la main, en
relisant la release.

---

## 🆕 25/11/2026 — `cake-wnd` porté, puis QUESTION OUVERTE : IPv6 descendant en SFO

### a) `cake-wnd` (`999-723`) — porté, prouvé, et **inerte en HFO**

Clamp de fenêtre TCP de `mindwolf80/cake-wnd` @ `ef18fc80da`, greffé en patch additif (le fichier
amont est bâti sur 6.12.112 + les backports cake_mq `700-0{2,3,4,5,7}` / `701-0{1,2}` : il porte
déjà `cake_mq`, ce qui manquerait est la couche `999-71x`). Trois accroches dans `cake_enqueue` :
drop COBALT, marque CE, et l'egress qui réécrit les ACK. `wnd_clamp=0` par défaut.

⚠️ **Dépendance empaquetage** : le clamp appelle `nf_conntrack_find_get()` / `nf_ct_put()` ⇒
`KernelPackage/sched-cake` exige `+kmod-nf-conntrack` (`57196395b2`). Sans elle :
`Package kmod-sched-cake is missing dependencies … nf_conntrack.ko`.
⚠️ **`cake-wnd` n'est pas une qdisc** : c'est `cake_mq` + le paramètre de module (`2e67805e21`,
choix LuCI `cake-wnd` ⇒ `root cake_mq` + `wnd_clamp=1`).

Mesures (r43083, `ifb4eth1` à 100 Mbit ingress, client LAN) : `wnd_flagged` +11, `wnd_clamped`
+1 442 ⇒ **le clamp fonctionne quand le trafic traverse l'`ifb`**.
Mais en **HFO** : 5,4 Go téléchargés, `ifb4eth1` +1,3 Mo, `wnd_*` **+0** ⇒ les flux routés sont
déchargés dans la PPE et **aucune qdisc ne les voit**. `cake-wnd` est donc inerte en HFO (seul le
trafic propre du routeur est clampé : 181 447 ACK lors des `speedtest-go`).

⚠️ **Contrôle après toute mise à jour de paquets noyau** : `modinfo sch_cake | grep parm` doit
montrer les dix `wnd_*` (`wnd_clamp`, `wnd_min_bytes`, `wnd_hold_ms`, puis les compteurs). C'est
le témoin que le module en place est bien **le nôtre** (clamp + backports + `999-71x`), pas un
`sch_cake.ko` stock. `/etc/modules.d/sched-cake` ne porte **aucun** paramètre depuis le 25/11 :
c'est `qos-mt6000` qui écrit `wnd_clamp` à chaque démarrage, donc ce fichier n'est plus le
témoin à surveiller (le README de cake-wnd demande l'inverse — valable pour son `.apk` hors
arbre, pas pour un module compilé dans l'image).
⚠️ Risque résiduel borné : `kmod-sched-cake` est dans `/etc/persistent-packages.list` ⇒
`99-reinstall-packages` le réinstalle **depuis notre dépôt** (même `.ko`). Seul un
`apk add kmod-sched-cake@upstream` apporterait un module stock — la garde de `qos-mt6000`
refuserait alors `cake-wnd` (message explicite, `eth1` sans qdisc jusqu'au prochain choix).

### b) QUESTION OUVERTE — IPv6 descendant en SFO : 58 à 287 Mbit/s

`flow_offloading=1`, `flow_offloading_hw=0` (option absente), `ifb4eth1` = cake 2200 Mbit
`ingress`, clamp **N comme Y** :

| mesure | résultat |
|---|---|
| IPv6 descendant (librespeed) | **287** (clamp Y) puis **58** (clamp N) Mbit/s |
| IPv6 montant | 409-444 Mbit/s — **OK** |
| IPv4 descendant en HFO (référence) | 1 123-1 937 Mbit/s |
| `ifb4eth1` | 1,97 Go / 1,7 M paquets, drops 0,1 %, **requeues 171 431 (10 %)** |

Le montant est bon : ce n'est pas IPv6, c'est **le chemin descendant** (l'`ifb`), seul acteur
apparu avec le retour du SFO. Deux hypothèses non départagées :

1. **le chemin `ifb` lui-même** (coût CPU de réinjection, requeues) — IPv4 s'écroulerait aussi ;
2. **les agrégats GRO IPv6 face à une instance cake `ingress`** — mécanisme du 17/09, jamais
   confronté à `ingress` + `no-split-gso` (chaque agrégat de 64 Ko payé comme un paquet).

🔴 **La mesure qui tranche et qui n'a JAMAIS été faite : IPv4 descendant en SFO, `ifb` en place.**
Si IPv4 tient ⇒ hypothèse 2. S'il s'écroule ⇒ hypothèse 1, et le « GRO a résolu l'IPv6 » du 17/09
demande à être revu pour le régime SFO.

État laissé : HFO restauré, `qos-mt6000` `enabled=1` / `qdisc=cake_mq`, `ifb4eth1` 2200 Mbit
`ingress` (`rc.local` l.59, backup `/etc/rc.local.bak-20261125`), `wnd_clamp` = valeur par défaut.

---

## 🆕 28/11/2026 — `qdma_tx_dim` : portage `999-2731`, mesure, et ce qu'elle ne dit pas

### a) D'où vient le paramètre

Cherché d'abord partout où il **n'était pas** : absent du fork (0 occurrence, `git log -S` vide),
absent de l'amont 6.18.56 (`mtk_eth_soc.c` n'a qu'un `module_param_named(msg_level, …, 0)`),
absent de la recherche de code GitHub (0 résultat tous dépôts publics). Il vient de
**`OddBlueDog/openwrt`, branche `milkflint-25.12`**, patch
`990-16-…-QDMA-s-delay-interrupt-halves-RX-events-only-for-a-ring-s-own.patch` (23/11/2026),
dans des images **MilkFlint pour GL-MT6000** (0.87a et 0.91a ; absent en 0.861a).
Son compagnon `990-14` (`rx_dim_max_us`, 40 µs, 29/10) apparaît dès la **0.3a**.

### b) Pourquoi il a un sens ici

`999-2711` (notre RSS) a introduit **le même agencement divergent** que leur `990-03` :
`mtk_dim_rx()`/`mtk_dim_tx()` écrivent QDMA `delay_irq` avec le profil RX dans la moitié TX et
inversement, là où l'amont écrit le même `val` dans les deux registres. Sur MT7986 **la CPU émet
par QDMA** ⇒ les complétions TX sont modérées par le profil RX.

### c) Le portage — `999-2731`

Gardé : le `module_param` (`bool`, 0644, défaut **off**) et les **deux sites d'écriture**.
**Écarté : le hunk « `rx_events` par ring »** de `mtk_handle_irq_rx` — il vise une version par-ring
de la fonction que notre arbre n'a pas, et il est étranger au réglage. C'est écrit dans l'en-tête
du patch et dans le message de commit.
⚠️ **`990-14` (`rx_dim_max_us`) n'est PAS porté** : c'est lui qui permettrait de déplacer le
plafond RX et donc de **départager les deux agencements**. Sans lui, la question « lequel le
silicium a » reste ouverte.

### d) Mesure (2 passages par bras, `speedtest-go` depuis le routeur)

| | N (défaut) | Y |
|---|---|---|
| interruptions ethernet / paquet TX | **0,234** (0,220 · 0,248) | **0,187** (0,192 · 0,181) |
| débit descendant | ≈ 2 053 Mbit/s | ≈ 2 070 Mbit/s |
| débit montant | ≈ 790 Mbit/s | ≈ 790 Mbit/s |
| latence sous charge (ping 192.168.1.254) | 0,728 ms | 0,727 ms |

⇒ **−20 % d'interruptions par paquet émis**, stable sur les deux passages de `Y`, **sans** effet
mesurable sur débit ni latence. État retenu : **`Y`** (`option qdma_tx_dim '1'`, appliqué par
`qos-mt6000` à chaque `start`, donc durable).

### e) Côté WiFi : il n'y a pas d'équivalent

Vérifié : `mtk_wed.c`/`mtk_wed_regs.h` **aucun `net_dim`**, pas de registre de modération (seulement
des masques et `WDMA_INT_GRP1/2` fixes) ; `mt76.h` **0** `net_dim` ; les **21 fichiers `mt7915/`
téléchargés : 0 DIM, 0 coalescence**. Le seul levier WiFi reste **AQL** (mac80211), déjà piloté par
`qdma-autorate` mode wifi. Il n'y a donc rien à porter côté WDMA.

### f) Trois pièges payés en route

1. **`/sys/module/mtk_eth` absent** ne veut pas dire « pas de paramètre possible » : `mtk_eth` est
   `builtin` **et** son unique paramètre (`msg_level`) est en permission **0** ⇒ aucun répertoire.
   Un `module_param` en 0644 en crée un — prouvé sur le routeur par `ubifs`, `overlay`, `pstore`,
   `ramoops`, `cryptomgr`, `dmatest`, tous `builtin` avec `parameters/`.
2. **`/proc/net/dev` champ 10 = `tx_bytes`**, champ **11** = `tx_packets`. J'ai d'abord comparé des
   interruptions à des **octets** — ratio absurde, presque pris pour un résultat.
3. **`ping` de BusyBox refuse `-i 0.2`** (« invalid number ») : trois mesures de latence vides
   avant de lire l'erreur, que je redirigeais vers `/dev/null`.

---

## 🆕 29/11/2026 — huit patchs étrangers portés, et la leçon de provenance

Image **`r43092-808e33cc34`**. Quatre commits : `d8bdc5af06` (noyau `744`), `7e5c6dc310`
(mac80211 `500`-`503`), `845982d7ce` (hostapd `076`/`077`), `808e33cc34` (ca-certificates `0003`).

### a) Le piège de numérotation, à connaître

La liste de candidats (« mac80211 395/396/399/401, netfilter 704, hostapd 081/082,
ca-certificates 0003 ») **ne venait pas de pesa1234** : chez lui, `395`-`401` sont des patchs
4-address/MLD, son `704` est le DSA EPROBE_DEFER et ses hostapd s'arrêtent à `075`. La
numérotation était celle d'**OddBlueDog/openwrt `milkflint-25.12`**. Vérifier le dépôt d'origine
**avant** de chercher un numéro, même quand la liste cite un auteur.

### b) Deux familles de provenance, à ne jamais confondre

**Adossés à de l'amont :**

| patch | commit | statut |
|---|---|---|
| `744` | `48d522b65fb0` (Jérémy Jean, commité par Pablo Neira) | mainline **v7.4-rc1**, rétroporté en **7.3.y** ; **absent de 6.18.y au moment du portage** (v6.18.56, v6.18.64 **et** HEAD) et **sans `Cc: stable`** ⇒ rien n'arrivera seul. 🔴 **MAJ 06/12** : c'est le fix du **CVE-2026-139281** (CVSS 9.1), désormais **rétroporté en 6.18.65** (`c6168a32eb25`) ⇒ **au prochain bump ≥ 6.18.65, RETIRER `744`** (redondant/conflictuel ; vérifier `int prev_nhoff` dans `nf_conntrack_reasm.c`) |
| `076` | `6cf41afd5bb7` (Brandon Arrendondo → Jouni Malinen) | postérieur à notre hostapd `831364bf` (07/08/2026) |
| `077` | `8a2611102d6f` (Daniel Gabay) | idem ; notre expression `IEEE80211_HDRLEN + 2` ≡ `24 + sizeof(auth_alg)` |
| `0003` | prémisse vérifiée sur mozilla-central | C1 / ECC C3 / ECC G3 retirés ; **G1 conservé** avec `SERVER_DISTRUST_AFTER` au 16/11/2026 — champ que `certdata2pem.py` **ignore** |

**Sans aucune provenance amont : `500`-`503`.** `From: MilkFlint <milkflint@localhost>` est une
**identité fictive** (aucun utilisateur GitHub, 404). Recherche par sujet sur torvalds = 0. Le code
a été vérifié dans v6.18, v7.0, v7.2-rc4, v7.3, v7.4-rc4 **et wireless-next HEAD** : les quatre
correctifs sont **absents partout**. Les commits réels (OddBlueDog `de3a6294d690`, `56759c6c7796`,
`a83f43977123`, `c2bc69efb501`) sont **co-signés « Claude Opus 5.5 »**, et l'un affirme
« Both upstream code. » — **démenti par le code amont**.
⇒ En-têtes **réattribués** à OddBlueDog, avec dans chaque corps : « downstream patch, no upstream
equivalent: absent from mainline (v6.18, v7.0, v7.2-rc4, v7.3, v7.4-rc4) and from wireless-next
HEAD on 2026-11-28 … drop it by hand if a real fix lands ».

### c) Revue en trois passes

`@orchestrator` → aiguillage (phase 1 factuelle, phase 2 sémantique + provenance) ; puis
`code-explorer` (forme, collisions, symboles), `patch-reviewer` (sémantique) et un troisième agent
(provenance amont) en parallèle.

- **Forme** : huit patchs arithmétiquement justes (contexte + `-` = old), chemins conformes.
- **Collisions : aucune.** `500` (util.c:373) loin de 1379/1744/4094 ; `501` seul autre que
  360/484 sur airtime.c ; `502` libre face à `320` (@147) et `950-002` (@149) ; `503` face à
  `402` (qui décale sans modifier le bloc) et `950-003` (@4462, très en aval).
- **Sémantique : 8/8 TENIR**, aucun CORRIGER. Le point critique de `502` — `tid_rx_timeout` non
  effacé au stop — est couvert par l'invariant « timeout valide ⟺ `agg_session_valid` armé »,
  écrit et lu sous le même mutex wiphy. `076` : `IEEE80211_HE_CAPAB_MIN_LEN` = **17**, la garde
  finit exactement sur le dernier octet du champ `i`. `503` : `queue_stop_reasons[q]` est **relu
  sous le verrou** ⇒ pas de fenêtre. `744` : le `u8`→`int` corrige **aussi** `prev_nhoff = start`.
- Recommandations non appliquées (fidélité à l'amont) : effacer `tid_rx_timeout` au stop ;
  mirroir du réordonnancement sur la branche `txq_mgmt` (MLO).

### d) Témoins post-flash — deux sur huit

```
502  → strings /lib/modules/6.18.56/mac80211.ko | grep -c tid_rx_timeout  =  1
       (le champ ajouté par le patch est dans la section BTF du module compilé)
0003 → « emSign Root CA - G1 » ABSENT du bundle /etc/ssl/certs/ca-certificates.crt,
       alors que certdata la contient et que certdata2pem.py ignore son SERVER_DISTRUST_AFTER
```

Les **six autres n'ont aucun témoin** : type local d'une fonction `builtin` (`744`), comparaisons
et verrous (`500`, `501`, `503`), gardes de longueur (`076`, `077`). Leur présence ne se prouve que
par « Prepare sources and patches » + la compilation. Le dire plutôt que laisser croire à une preuve.

### e) Ce qui a failli être commité sans l'être

Deux fautes corrigées avant écriture, à garder comme réflexe :

1. **`From:` inventés** sur `076`/`077` (j'avais écrit deux noms au lieu de reprendre ceux des
   patchs d'origine). Lire l'en-tête source, jamais le deviner.
2. **`MilkFlint <milkflint@localhost>`** laissé tel quel : ce n'est pas une identité, et un patch
   commité chez nous sous un pseudonyme fictif est un piège pour la relecture.

### f) Vérification du 29/11 — correspondance, défauts, et la vraie source

**Correspondance numéros → correctifs**, lue dans les en-têtes de nos patchs (le journal ne la
portait pas) :

| milkflint | nôtre | correctif |
|---|---|---|
| `395` | `500` | `__ieee80211_wake_txqs()` : réveiller le txq d'interface sur **sa** passe d'AC |
| `396` | `501` | trames **voix** estimées non agrégées (airtime → AQL) |
| `399` | `502` | ADDBA **répété** accepté quand le driver réordonne |
| `401` | `503` | txq **marqué sous le verrou** d'arrêt de file |

**Les défauts, testés sur la base réelle du build** (`~/veille-port-20261116/backports-7.2/`, dont
le `sha256` = `PKG_HASH` du Makefile) et les patchs appliqués dessus :

```
395  util.c:376-379   if (!test_and_clear_bit(TXQ_DIRTY, …) || (ps && …) || ac != vif->txq->ac)
     après 500        if (ac != vif->txq->ac || !test_and_clear_bit(…) || (ps && …))
396  après notre 360  airtime.c:830  ieee80211_rate_expected_tx_airtime(…, band, true, len)
     après 501        (…, band, ampdu, len)
399  agg-rx.c:384     if (tid_rx && tid_rx->timeout == timeout)
     après 502        ternaire sur sta->ampdu_mlme.tid_rx_timeout[tid] + u16[16] dans sta_info.h:292
401  tx.c:3899-3903   q_stopped = …; spin_unlock_irqrestore(…); if (q_stopped) set_bit(TXQ_DIRTY…)
     après 503        if (READ_ONCE(local->queue_stop_reasons[q])) { …marquage sous le verrou… }
```

**Le maillon manquant du `399` est établi** : mt76 pose `SUPPORTS_REORDERING_BUFFER`
(`mac80211.c:490`) ⇒ il réordonne lui-même ⇒ mac80211 ne lui alloue pas de `tid_rx` ⇒ toute
répétition d'ADDBA était refusée. La prémisse du patch est vraie chez nous.

⚠️ **Réserve, la même que pour les témoins** : tout cela est vérifié **au niveau du code**.
Qu'un patch change la bonne ligne ne prouve pas son effet observable ; pour le `399`, il faudrait
un client qui rate notre réponse ADDBA.

### g) pesa1234 et milkflint : deux séries qui se ressemblent par le numéro

La liste attribuait ces correctifs à « pesa1234 ». Ses `396`/`399` sont **d'autres patchs** :

```
pesa 396 = « use link address as TA for non-MLO 4-address »
           commits : « fix the addresses of 4-address frames on an MLD » (30/09),
                     « backport the encap offload TX fixes » (27/10)
pesa 399 = « look up the AP station by the AP MLD address »
           commits : « add the MLO client patches for AP station lookup, CSA and debugfs » (03/10)
```

Quand il annonce avoir ajouté « 396 et 399 », il parle de **sa** série MLO/4-address. Les quatre
correctifs viennent de **milkflint**, et les deux séries **cohabitent maintenant chez nous** :
`subsys/395-401` = pesa (MLO, 4-address), `subsys/500-503` = milkflint renumérotés.
⚠️ C'est ce qui rendait l'auto-mémoire ambiguë : « `401` porté » y désignait celui de **pesa**,
sans rapport avec le verrou de stop de milkflint.

### h) Le plafond SFO (~300 Mbit/s) — ce qui est éliminé, ce qui reste

Mesures du 29/11, `librespeed-cli` depuis le client **WiFi** `192.168.8.230` :

```
IPv4 SFO : 300,05 · 217,73 · 244,92 · 264,88 Mbit/s      IPv6 SFO : 296,13
IPv4/IPv6 HFO : 1 123 / 848 Mbit/s
```

| hypothèse | test | verdict |
|---|---|---|
| IPv6 spécifique | IPv4 en SFO | **éliminée** — même plafond |
| CPU / softirq | `/proc/stat` par cœur, `irq`+`softirq` inclus | **éliminée** — ~9 % de la capacité totale |
| cake `ingress` (ajout du 25/11) | `del`+`add` sans `ingress` | **éliminée** — 244,92 |
| boucle AQL | `target='wired'`, limites figées 2500/8500 | **éliminée** — 264,88, Q depth 0 |
| `GRO/GSO/TSO off` | lecture d'`rc.local` | **éliminée** — lignes **commentées**, `rx-gro-list: on` |
| capacité du chemin `ifb` | test routeur, même chemin | **éliminée** — 1 576 Mbit/s |
| fast path bridge manquant (`715`) | analyse + contre-expertise | **éliminée** — le flux est **routé**, pas ponté |

⚠️ **Reste non tranché** : la **sortie WiFi sans déchargement matériel** (CPU → mt76 → PCIe →
WDMA, contre PPE → WED en HFO) ou le forward lui-même. **Test qui les sépare** : débit
WiFi-client ↔ **hôte filaire du LAN** (ponté, hors forward WAN). Si les deux plafonnent ⇒ sortie
WiFi ; si seul le WAN plafonne ⇒ forward. *Non fait à ce jour.*

⚠️ **Deux corrections d'invariants trouvées en route** : `packet_steering` était documenté `'0'`
alors qu'il vaut **`'2'`** (`rps_cpus = f` sur les 4 files d'eth1) — corrigé dans `CLAUDE.md` ;
et les lignes `ethtool -K … off` d'`rc.local` (l.22-43) sont **toutes commentées**, alors que
`CLAUDE.md` les donne **actives** et « choix délibéré » — **à corriger** (non fait).

### i) Patch `715` (fast path bridge) — étudié, **écarté**

`OddBlueDog/openwrt milkflint-25.12`, `From: MilkFlint` (même identité fictive que `500`-`503`).
2 143 lignes dont 1 232 de test ; ~756 utiles : `nf_flow_table_bridge.c` (669, nouveau),
`nf_flow_table.h` (23), `nft_flow_offload.c` (34), `br_fdb.c` (3), Kconfig/Makefile (27).

**Deux raisons le condamnent, une le rend inutile :**

1. **Périmètre** — il n'accélère que les trames qu'un **bridge** transfère entre deux de ses
   ports. Un client WiFi qui télécharge depuis le WAN est **routé** (`br-lan` → `eth1`) : le fast
   path ne le voit jamais. Il aiderait un WiFi-client ↔ NAS filaire, **pas notre symptôme**.
2. **Second `nf_flowtable_type` de famille `NFPROTO_BRIDGE`** — le nôtre est déjà enregistré
   (`nf_flow_table_inet.c`, `flow_offload_bridge_init()`, série `675`). `nft_flowtable_type_get()`
   prend le **premier** de la liste ⇒ le comportement dépendrait de l'**ordre de chargement**.
   Porter `715`, c'est **remplacer** la série `675`, pas l'ajouter.
3. Notre fork a **déjà** un fast path bridge, et `675-09` couvre déjà le garde `thoff == 0` que
   `715` réintroduit.

Deux de mes craintes tombaient à l'examen : la **régression DSCP** n'existe pas (chaîne
routée/PPE, les trames pontées n'y passent jamais) ; et l'effort était **sous-estimé** (type
concurrent, `nf_flow_table_iterate` exporté seulement par notre `650`, `br_fdb_find_rcu` à
exporter).

### j) ⚠️ L'arbre de référence « dryrun » est CONTAMINÉ — leçon de méthode

`/home/khris972/dl-kernel/dryrun/linux-6.18.56/` **n'est pas** un 6.18.56 nu :
`net/netfilter/nft_flow_offload.c` y fait **318 lignes contre 291 en amont**, et porte déjà
`routing = flowtable->type->family != NFPROTO_BRIDGE` (`675-11`) et `nft_flow_set_dscp`
(`999-dscp-01`). J'y ai mesuré « les 3 hunks de `715` échouent sur 6.18.56 » : **artefact**,
même preuve circulaire que le 07/11.

⇒ Base vierge = `raw.githubusercontent.com/gregkh/linux/v6.18.56/<fichier>` dans un répertoire
**neuf** sous `/tmp`, et **contrôle en une ligne** avant de conclure : `wc -l` doit égaler
l'amont. C'est la contre-expertise qui l'a relevé, pas moi.

### k) Statut amont de la série `675` — **hors arbre, non fusionnée**

Vérifié le 29/11/2026, parce que la question « pourquoi `flow_offload_bridge_init()` plutôt qu'un
crochet de type ? » oblige à savoir ce que vaut notre design.

**Noyau : la partie bridge n'est PAS en amont.**

```
dev_fill_bridge_path        absent de v6.18.56 ET de master (torvalds)
nf_flow_rule_bridge         absent de nf_flow_table.h amont
flow_offload_bridge_init    absent de nf_flow_table_path.c amont
nf_flow_table_path.c        PRÉSENT en amont (277 lignes)   ← l'infrastructure générique, elle, est passée
```

**OpenWrt : PR #24038 ouverte, non fusionnée.**

```
« generic: add nft_flow_offload bridge offload »
state=open · merged=false · ouvert le 02/07/2026 · dernière activité 16/11 · 10 commits
robimarko (mainteneur), 12/08 : « What is the status of these patches upstream?
                                 … it started back in 2025? »
Headcrabed, 12/08 : « The original patch series has been broken into multiple smaller
                     series, some are merged and some not »
danpawlik, 15/08 : « PR just requires rebase » (branche rebasée chez lui)
```

**Eric Woudstra (auteur d'origine)** : compte `ericwoud`, 26 dépôts, **dernier push le
04/07/2026**, aucun dépôt flowtable — son travail vit sur les listes de diffusion.

⇒ **Notre `675-08..15` est un portage hors arbre**, comme le `715` d'OddBlueDog : ni l'un ni
l'autre n'est en amont. La différence est la **trajectoire**, pas la légitimité : la série d'Eric a
déjà fait accepter son infrastructure (`nf_flow_table_path.c`) et se découpe en morceaux
acceptables ; `715` est une branche unique, non soumise, signée d'une identité fictive.
⛔ **Ne pas présenter `675` comme « aligné amont »** : `CLAUDE.md` le dit pour `675-11`/`675-13`
(ré-ancrage sur PR #24038), ce qui est vrai **du PR**, pas d'un commit de mainline.

### l) openwrt/openwrt PR #24806 — étudiée, **close** (rien à porter)

**Fusionnée le 28/10/2026** (53 commits, 42 fichiers) : « qualcommax: qca_ppe: host-driven PPE
offload (routing, NAT, PPPoE, shaping, QoS, classification) ».

**Répartition des 53 commits** — lue commit par commit, pas déduite du titre :

```
44  qualcommax     qca_ppe (offload, mqprio, VLAN/VSI, PPPoE, devlink, FDB) ;
                   qca_edma (performances : softirq, sync, prefetch, descripteurs) ;
                   1 fix pcs-qca-uniphy
 4  qca-ppe-qos    le paquet : règles de marquage, préférence 509, PSH exclu du small-packet
 4  generic        FLOW_ACTION_PRIORITY, VLAN match, DSA host fdb, fix flowtable VLAN
 1  kernel         backport du fix VLAN de la flowtable
```

⚠️ **Les deux commits `generic` utiles sont nos `708` et `709`**, portés en octobre : la PR
n'apporte, côté générique, **rien que nous n'ayons déjà**.

**Pourquoi son shaping ne se transpose pas** : il vit **dans le matériel** (tbf sur port
programmé en token bucket, bande mqprio + `cpu_port_rate` sur le port CPU, ACL du switch pour le
DSCP) parce que les flux offloadés ne revoient jamais le CPU. Or chez nous :

- `mt753x_setup_tc` ne traite que `TC_SETUP_QDISC_TBF` (`mt7530.c:3364`) ;
- **aucun handler `TC_SETUP_CLSFLOWER` pour mt7530 n'existe en amont, aujourd'hui ni jamais**
  (master, historique du fichier, recherche GitHub : les seuls DSA à flower sont motorcomm et
  **airoha** — c'est-à-dire le groupe MediaTek, mais pas le MT7986) ;
- le **DSCP des flux offloadés, nous l'avons déjà** : `999-9933` écrit `MTK_FOE_IB2_DSCP`, exactement
  comme le fait `915-02` d'Airoha upstream (`AIROHA_FOE_IB2_DSCP`) — même architecture, deux siliciums ;
- `info.queue` côté WiFi n'est **pas classifiant** : mt7915 le remplit avec
  `phy->mt76->band_idx` (l'indice de bande), et côté filaire `queue = 3 + dsa_port` — la file **est**
  le port. Il n'y a de place pour une classe DSCP ni d'un côté ni de l'autre.

**Le seul manque identifié chez nous — et il ne vient pas de cette PR**

Un commit sort du lot : « qca_ppe: **run CoDel's control law on the shaped queues** ». Là où ils
font tourner une loi de contrôle **dans** les files matérielles, notre `qdma_rl` n'applique qu'un
**débit fixe** (`QTX_SCH`, « every queue in `queues` gets the same max rate »). Le seul asservissement
est **externe** : `qdma-autorate` ajuste le débit d'après ePPing — or ePPing est **aveugle sur les
flux offloadés** (`flows=0`, mesuré) ⇒ la moitié filaire agit **en boucle ouverte**, sur un cap
statique. C'est le vrai écart, et il est structurel : sans AQM dans la file QDMA, il n'y a aucun
signal par paquet à asservir.

⛔ **Ne pas rouvrir** : ni SQM, ni l'ACL mt7530 (personne ne l'a écrite), ni le remplacement de
`qdma_rl` — seul un AQM dans la file QDMA apporterait quelque chose, et ce serait un chantier neuf.

### m) « Pas d'AQM dans la file QDMA » — **fermé** : la plateforme n'expose aucun observateur

Question posée trois fois ; vérifiée cette fois dans le **SDK MediaTek lui-même**
(`mediatek/mtk-openwrt-feeds`, branche `main`, maj 27/11/2026), pas seulement chez nous.

**Ce que le feed expose** (`autobuild/unified/filogic/24.10/files/…/files-6.6/…/mtk_eth_dbg.c`,
2 613 lignes) :

```
« qdma_txq%d:  %5d Mbps  %8d refcnt »     ← débit et nb d'utilisateurs, PAS une occupation
champs scheduler : TX_SEL, MIN_RATE_EN/_MAN/_EXP, MAX_RATE_*   (variantes _V3 récentes)
```

et dans le header : `grep "QTX.*(CNT|DROP|STAT)"` → **0**. Aucun compteur de file, aucune perte.

**Le seul compteur de congestion ajouté par MediaTek** —
`25.12/…/patches-6.12/999-eth-29-mtk_eth_soc-add-tx-ring-full-event-counter.patch`
(Mason Chang, 07/10/2025) — l'est **dans le chemin d'émission de la CPU** :

```c
/* mtk_start_xmit() */
	netif_tx_stop_all_queues(dev);
+	atomic_inc(&ring->full_count);
…
-	if (unlikely(atomic_read(&ring->free_count) <= ring->thresh))
+	if (unlikely(atomic_read(&ring->free_count) <= ring->thresh)) {
		netif_tx_stop_all_queues(dev);
+		atomic_inc(&ring->full_count);
+	}
```

`mtk_start_xmit()` est le **chemin CPU** : un paquet que la PPE envoie n'y entre jamais (PPE → anneaux
QDMA directement). Le compteur est donc **aveugle à l'offload**, comme ePPing.

| signal potentiel | existe ? |
|---|---|
| occupation de file QDMA | **non** — ni amont, ni dans le SDK |
| compteur de pertes QDMA | **non** |
| `tx ring full` | oui, **CPU seulement** ⇒ aveugle à l'offload |
| RTT (ePPing) | oui, **aveugle à l'offload** (`flows=0`, mesuré 22/11) |
| stats par flux PPE (`9999-900/901`) | octets **à la destruction du flux**, pas une profondeur |

⇒ **Ce n'est pas un manque de code du fork, c'est le contrat du silicium.** `qdma_rl` fait ce que la
puce permet (plafond ; `MIN_RATE` existe dans les layouts `_V3` récents, non utilisé) et
`qdma-autorate` ne peut asservir que le trafic **non offloadé**.

⛔ **Ne pas reposer la question « et si on ajoutait un AQM au QDMA ? »** : il faudrait d'abord que le
matériel expose une profondeur ou une perte, et MediaTek ne l'a pas fait dans son propre SDK. Les
seules voies restantes sont hors plateforme (SFO avec cake, mesuré à ~300 Mbit/s pour un client
WiFi) ou hors sujet (mt7530 sans handler flower, cf. §29/11 i).

### n) Trois constructeurs, trois réponses au shaping des flux déchargés — et l'AQM matériel existe ailleurs

Vérifié dans les sources, pas déduit des titres : `accel_mode` **0 = NSS firmware, 1 = PPE**
(`qca/src/qca-nss-clients/nss_qdisc/nss_qdisc.c:1043-1054`, source NSS lue via
`SpaceExplorationTechnologies/starlink-wifi`) :

```c
/*
 * nss_qdisc_mode_get()
 *	Returns the operating mode of nss_qdisc, 0 = nss-fw, 1 = ppe.
 */
uint8_t nss_qdisc_accel_mode_get(struct nss_qdisc *nq)
{
	if (nq->mode == NSS_QDISC_MODE_PPE)
		return TCA_NSS_ACCEL_MODE_PPE;
	return TCA_NSS_ACCEL_MODE_NSS_FW;
}
```

⇒ dans `qosmio/sqm-scripts-nss` (`files/nss-zk.qos`), les `accel_mode 0` signifient **« dans le
firmware NSS »** : le script n'orchestre que des qdiscs qui s'exécutent sur les cœurs
d'accélération — `nsstbl`, `nssprio`, `nssred`, **`nssfq_codel`**, et `nssmirred` pour le miroir
entrant. Le titre « HW Accelerated » est littéral.

| plateforme | shaping | **AQM sur le trafic déchargé** |
|---|---|---|
| Qualcomm **NSS** (IPQ807x) | `nsstbl` matériel | **`nssfq_codel` — fq_codel matériel** ; cake refusé (`cake_egress()` sort en erreur) |
| Qualcomm **qca_ppe** (PR #24806) | tbf port + bande mqprio | loi de CoDel sur les files du switch |
| MediaTek **MT7986** (nous) | `qdma_rl` (QDMA, débit unique) | **aucun** |

**Ce que ça change dans la lecture de nos limites** : l'AQM matériel **existe** dans l'écosystème —
il n'est simplement pas dans notre silicium. Ce n'est donc pas une impossibilité théorique mais une
capacité absente du MT7986, et nous n'y pouvons rien côté noyau (§29/11 m : aucun observateur de file).

⚠️ **Ne pas confondre les deux « PPE »** : celui de `accel_mode` (le moteur de paquets NSS de
Qualcomm) et le PPE MediaTek (`mtk_ppe`) n'ont de commun que le sigle. Le premier est un mode
d'exécution de qdisc, le second une table de flux en matériel.

## 30/11/2026 — EDCA (WMM) réglable : trois fausses pistes, un schéma

**Résultat mesuré** : `uci set wireless.default_radio0.wmm_ac_vo_txop_limit=1504` +
`wifi down/up radio0` ⇒ `/var/run/hostapd-phy0.conf` porte `wmm_ac_vo_txop_limit=1504`,
hostapd redémarre sans erreur. Idem sur `radio1` après `wifi` complet. Les deux radios tournent
avec **1504** (TXOP voix, défaut hostapd 47), posé en UCI donc durable au reboot **et** au flash.
Commits : `2008350b45` (clés dans `ap.uc`), `16ef3ca04e` (schéma). Build `46323993198`.

**État live au 30/11, image `r43100-12a3318f1e`** (vérifié dans les `.conf` générés) :

```
wireless.default_radio0.wmm_ac_vo_txop_limit='1504'   (2,4 GHz)
wireless.default_radio1.wmm_ac_vo_txop_limit='1504'   (5 GHz)
wireless.default_radio1.wmm_ac_bk_aifs='9'            (5 GHz, défaut hostapd = 7)
```

🔴 **Le `bk_aifs=9` n'est pas de cette session** : changement **initié par une session Claude
Desktop** et **validé par Christophe**. Effet : contention du trafic *background* sur le 5 GHz.
⚠️ **Plusieurs agents écrivent sur ce routeur** ⇒ avant de traiter une valeur UCI inconnue comme un
résidu de test, se demander si une autre session ne l'a pas posée ; ce journal est la seule source
qui dit **qui a posé quoi et avec quel accord**.

### Le mécanisme, de bout en bout

```
hostapd   wmm_ac_{bk,be,vi,vo}_{aifs,cwmin,cwmax,txop_limit,acm}   (21 occ. dans hostapd.conf)
   ↓ nl80211 set_txq_params → mac80211 cfg.c:3744 ieee80211_set_txq_params()
mt7915    main.c:525 mt7915_conf_tx()  → queue_params[] stocké
   ↓ BSS_CHANGED_QOS
mt7915    main.c:671-672 mt7915_mcu_set_tx() → FIRMWARE
```

Contrairement à SCS/MSCS, **le pilote implémente** `conf_tx` : le chemin est réel, pas inerte.

Injection : `wireless.wifi-iface.json` (schéma) → table `get_validate` de netifd, construite **au
boot** → script ucode `mac80211.sh` → liste `append_vars` de `wifi/ap.uc` (celle qui porte déjà
`wmm_enabled`, `qos_map_set`) → ligne `wmm_ac_*` dans le `.conf`.

### Les trois fausses pistes (chacune coûteuse)

1. **`hostapd.uc` (`bss_info_fields`)** — piège : cette liste alimente la méthode ubus **`bss_info`**
   qui *retourne* la config ; y mettre les clés est **inerte** (ajouté puis retiré).
2. **Un patch C de netifd** — faux : `strings /sbin/netifd` ne contient **aucun** de ces noms
   (`qos_map_set`, `uapsd`, `wmm`, `radios` : tous à 0). La table `get_validate` n'est pas du C.
3. **La croyance que netifd ne filtre pas** — démentie par instrumentation du script ucode (dump
   de `keys(v.config)` au démarrage de la boucle) : radio0 ne reçoit que **13 clés**
   (`network, device, mode, encryption, ieee80211w, interworking, key, qos_map_set, ssid,
   time_advertisement, time_zone, uapsd, radios`) — une sonde inventée (`zzz_probe`) n'y figure
   pas, et n'arrive donc jamais au validateur ucode (qui, lui, ne fait que journaliser).

### Les deux pièges du schéma

* ⚠️ **La table est en cache** : elle est construite **au démarrage**. Copier un schéma modifié sans
  redémarrer ne change **rien** (`get_validate` reste muet) — c'est ce qui a fait échouer le premier
  test.
* 🔴 **Le type doit être `number`, pas `integer`** : `integer` est **ignoré en silence** — seuls les
  quatre booléens `acm` passaient (`"boolean"` → `"bool"`), les 16 numériques disparaissaient.
  Rappel du type attendu : `"number"` → `"uinteger"` dans `get_validate`.

### Ce que ça ne prouve pas

Aucune mesure d'**effet** : on a prouvé l'**injection** (la ligne est dans le `.conf`, hostapd
l'accepte, le MCU est appelé). L'impact réel sur la contention (voix, airtime, débit) reste à
mesurer. Et rien ne dit que le firmware applique tout — seul un test de trafic le dira.

### Leçons de méthode

* Un **zéro** ne vaut que si la requête a abouti : `grep -c` sur une réponse **404**
  (`openwrt/backports` ne porte pas `net/mac80211/tx.c`) ne prouve rien — vérifier le code HTTP.
* Distinguer **méthode de statut** et **chemin de configuration** : `bss_info` vs génération.
* « Le fichier n'a pas changé » n'est pas « la config n'a pas changé » : en 25.12 la config part
  en mémoire par `ubus hostapd config_set`, le `.conf` n'est réécrit qu'au montage de la radio.

## 30/11/2026 (b) — Pondération par flux : ce qu'elle coûte, mesure et limites

**Contexte** : PR openwrt/openwrt **#27039** de Julius Bairaktaris, patch `707` « sch_cake: share the
cake_mq rate by backlog and flow weight ». Le patch est dans `hack-6.18/707-…`, **582 lignes /
+324**, un seul fichier (`net/sched/sch_cake.c`), **aucun `Link:`** ⇒ conception propre, pas un
backport (contraste avec les autres patchs du PR qui portent un `Link:` amont).

### Ce que 707 fait, et où il heurte notre série

| | notre série `999-712..722` | 707 |
|---|---|---|
| critère « a besoin d'une part » | rétroactif : le shaper **a refusé** (`rb_saturated`, `999-721`) | anticipé : émet ≈ son débit **ou** file > 1 ms |
| ce que garde une instance légère | débit servi **+ 25 %**, plancher `rate >> 5` (`999-718`) | son estimation **+ 1/16** |
| partage du reste | **égal** entre saturées (`999-719` v2 : `v2_spare_pct`) | **proportionnel aux flux bulk**, pondéré par le quantum |
| flux / hôtes | ignorés | au cœur : compte les flux bulk, croise les hôtes entre instances (graine globale) |
| fenêtre d'activité | tick de synchro + hystérésis (`999-712/713`) | **4 ms** constant |
| réglages | 12 knobs debugfs | aucun |

🔴 **Dry-run contre notre arbre** : base reconstituée = `sch_cake.c` de **6.18.56 vierge**
(`gregkh/linux v6.18.56`) + nos 21 patchs dans l'ordre ⇒ **17 hunks sur 20** ; échecs **#7**
(`cake_get_flow_quantum`/`cake_host_load`), **#15 et #16** (`cake_dequeue`, calcul du `weight`) —
exactement les zones que `999-712/714/715/718/719` réécrivent. **707 n'est pas un ajout, c'est une
alternative** : il faut choisir un critère de saturation et une pondération.

### Le coût de l'absence de pondération, sur nos données

Relevé live (`tc -s qdisc show dev eth1`, champ *active queues* par instance) : **16 files,
34 flux**, de **1 à 5 flux par file** ⇒ avec le partage égal, la part **par flux** va de
`R/(16×1)` à `R/(16×5)` : **ratio max/min = 5,0×**. Pondéré par flux, chaque flux toucherait `R/34`
(25,0 Mbit à 850) au lieu de 53,1 / 10,6.

⚠️ Le **débit agrégat n'est pas en cause** tant que toutes les instances sont saturées ; c'est la
**fairness inter-flux**. La perte d'agrégat vient de l'**utilisation** — que notre `rebalance` traite
déjà. Les deux correctifs sont **orthogonaux**.

### La mesure de bout en bout : partielle, et pourquoi

Montage retenu : root abaissé **temporairement à 100 Mbit** (autorisation explicite), 3 flux TCP
sur 3 serveurs publics, sports fixés, dirigés vers 2 files par `flower`+`skbedit` sur **clsact
egress**. Mesuré sur 30 s :

```
t1 (iperf.he.net)              41,9 Mbit/s  ┐ file 12
t2 (fra.speedtest.clouvider)   48,7 Mbit/s  ┘ total 90,6 Mbit sur la part de 100
t3 (ping6.online.net)          ECHEC : « server is busy »
```

⇒ **les deux flux d'une même instance se partagent bien sa part** (90,6 / 100), mais **la référence
manque** : sans le troisième flux seul sur une autre file, le ratio 2:1 n'est pas établi.

### Pièges de méthode payés

1. 🔴 **`cake_mq` hérite de `mq`** : la file est choisie par **`skb->queue_mapping`**. Un
   `tc filter … flowid` sur le root est **refusé** (un `mq` n'a pas de classifieur) ; `skbedit
   queue_mapping` doit être posé sur **`clsact egress`**, qui s'exécute **avant** le qdisc.
2. 🔴 **Aucun device virtuel multiqueue** ici : `veth numtxqueues 16` annonce 4 mais n'expose que
   `tx-0` ; `dummy`/`ifb` refusent le paramètre ⇒ **le labo en netns est impossible**, d'où le test
   sur le WAN réel.
3. ⚠️ **Les serveurs iperf3 publics n'acceptent qu'un client à la fois** (« server is busy ») ⇒ le
   montage « 16 files actives par un filet » est mort-né.
4. 🔴 **La fenêtre d'activité est de 600 µs** : un filet à 2 Mbit ne dépose pas un paquet par
   fenêtre ⇒ ses files ne comptent pas. Élargir `active_window_ns` à 50 ms fonctionne, mais c'est un
   **écart live** à restaurer (fait le 30/11).
5. ⚠️ À 850 Mbit avec 2 instances actives, la part est **425 Mbit** : un test « borné » à 150 Mbit
   **ne déclenche jamais** le partage. Il faut abaisser le root (règle 10 ⇒ accord explicite) ou
   saturer réellement.
6. ⚠️ Une ligne `tc` longue **coupée par le terminal** exécute une commande tronquée
   (« overhead: command not found ») — restaurer par `/etc/init.d/qos-mt6000 reload`, pas à la main.

### État final (30/11, vérifié)

`bandwidth 850Mbit`, `skbedit 0`, filtres ECN `2` intacts, `active_window_ns 600000`,
`iperf3 0`. **Rien ne reste du test.** La comparaison d'algorithmes et la mesure partielle sont
consignées ; **707 n'est pas adopté** — alternative, pas correctif.

## 30/11/2026 (c) — A/B `rebalance` 0 / 1 / 2 en charge : v2 gagne

**Protocole** : `iperf3 -c iperf.he.net -P 8 -t 20` (8 flux TCP montants, seul trafic qui charge
`cake_mq`, qui shape l'**egress** d'`eth1`). Compteurs du root **remis a zero a chaque bras**
(`/etc/init.d/qos-mt6000 reload` ⇒ `tc qdisc replace` ⇒ deltas propres). Deux passages par bras.
Métrique retenue : **`dropped` / paquets** — le débit est trop bruité par le serveur (le bras
témoin a varié de 210 à 156 Mbit/s entre deux passages identiques).

| bras | config | passages | volume | `dropped` | retrans. | iperf |
|---|---|---|---|---|---|---|
| **v1** | `rebalance=1`, `flow_weight=1` | 2 | 549 Mo | 1 016 | 569 | 112 Mbit/s |
| **témoin** | `rebalance=0` | 2 | 872 Mo | 154 | 242 | 210 / 156 |
| **v2** | `rebalance=2`, `v2_spare_pct=100`, `flow_weight=1` | 2 | 667 Mo | **9** | **51** | 160 / 122 |

**Taux de perte** : v1 **0,19 %** · témoin **0,017 %** · v2 **0,0013 %** ⇒ **v2 < témoin < v1**,
écart d'un facteur **146** entre les extrêmes, très au-delà de la variance mesurée (22 %).

### Pourquoi v2 est borné et v1 ne l'est pas

```c
// v2 : eq = rate / num_active
spare    = (num_light * eq - light_rate) * v2_spare_pct / 100
new_rate = min(eq + spare / num_sat, rate)
// Σ = num_sat*eq + spare + Σlight_rate(≤ num_light*eq − spare) = rate   ⇒ SUR-ENGAGEMENT IMPOSSIBLE
```

v1 réserve `servi + 25 %` à chaque instance légère puis divise le reste : **rien ne borne la somme
des plafonds**. Les compteurs le montrent et le mécanisme l'explique.

⚠️ **`overcommit` ne prédit PAS les pertes** : v1 39-45 %, v2 36-41 %, témoin 35-37 % — compteurs
quasi identiques, pertes dans un rapport de 146. Il mesure le désaccord entre plafonds calculés et
débit global, pas le dommage.

### Piege de configuration paye

🔴 **`v2_spare_pct='0'` rend `rebalance=2` IDENTIQUE à `rebalance=0`** (`spare × 0 = 0` ⇒
`new_rate = eq`). La config live était à `0` (défaut du paquet : **100**) : le premier essai de v2
aurait comparé le partage égal à lui-même et conclu « v2 ne change rien ». **Vérifier le facteur
avant de conclure sur le mode** — même leçon que « la finalité ne doit jamais être inerte », cette
fois côté configuration.

### Etat live retenu (choix de Christophe, 30/11)

```
rebalance = 2      v2_spare_pct = 100      flow_weight = 1
```

### Limites, a ne pas oublier

Un seul serveur (HE, qui coupe les sessions à 8 flux), un seul profil de charge, **2 passages par
bras**. L'ordre est stable et le mécanisme est prouvé par le code ; ce n'est pas une campagne. Pour
aller plus loin : 5-6 passages par bras, médianes, et si possible un serveur sous contrôle.

## 30/11/2026 (d) — Pic de latence en fin de test Waveform montant : OBSERVÉ, NON EXPLIQUÉ

**Symptôme rapporté par Christophe** (test **WiFi**, Waveform) : la latence montante reste **sous
10 ms pendant 90 % du test**, puis **monte à 25-35 ms en fin de test**. Config au moment du constat :
`rebalance=2`, `v2_spare_pct=100`, `flow_weight=1`.

**Suite** : passage à `v2_spare_pct=50` ⇒ **deux tests consécutifs propres**, aucun pic.

| | observé |
|---|---|
| `v2_spare_pct=100` | pic de fin **1 fois** |
| `v2_spare_pct=50` | pic **0 fois sur 2** |

🔴 **Aucun lien de causalité établi** : un cas contre zéro sur deux, sur un défaut manifestement
**intermittent**. Le choix de garder `50` est une décision de prudence, pas une conclusion.

### Les hypothèses, AUCUNE vérifiée

1. **Drain de la file** à l'arrêt du test (cake retient pendant la saturation, libère à la fin) ;
   témoin attendu : `backlog` et `overlimits` d'`eth1` qui montent à la fin.
2. **Transition saturée → légère** en v2 quand le débit du test s'effondre : la redistribution change
   au tick suivant, le plafond saute. Témoin : `nact_changes` / `overcommit` en fin de test.
3. **Boucle AQL** (le test est en WiFi) : elle met un tick à redescendre `aql_txq_limit` quand la
   charge tombe. Témoin : `aql_sta` qui grimpe alors qu'`eth1` est calme.

### Deux échantillonnages RATÉS (leçons)

* ❌ **pipe en arrière-plan** (`… | head -300` sous `run_in_background`) : le fichier est resté
  **vide** — l'échantillonneur n'a rien écrit. Écrire dans un fichier, **sans pipe**.
* ❌ **fenêtre décalée** : relancé sans savoir quand le test démarrait ; sur 100 s, le trafic
  plafond observé est **0,3 Mo/2 s** (~1,2 Mbit) là où un test montant pousserait ~225 Mo/2 s ⇒
  le test n'était **pas dans la fenêtre**. Ne rien conclure d'un échantillon qui ne contient pas
  l'événement.

### Pour reprendre le sujet

1. échantillonnage **synchronisé** : Christophe annonce le lancement, la capture démarre **avant**
   le clic, 3 min pour couvrir descendante + montante ;
2. relever `tc -s qdisc show dev eth1` (Sent/backlog/dropped/overlimits),
   `/sys/kernel/debug/cake_mq/stats`, et `.../stations/<mac>/aql` + `phy1/aql_txq_limit` ;
3. le tableau ci-dessus dit quelle hypothèse chaque observation tue.

**État live retenu (30/11)** : `rebalance=2`, `v2_spare_pct=50`, `flow_weight=1`.

## 30/11/2026 (e) — CLOS : capteur de délai TCP par eBPF **impossible par construction**

🔴 **VERDICT (contre-expertise `network-expert`, 30/11) : NON.** Un estimateur `TSval`/`TSecr`
crocheté sur `ifb4eth1` s'exécute **avant** la root qdisc : tout ce qui est en aval (enqueue cake,
forwarding, file AQL, client) est émis **après** l'estampille et n'entre pas dans l'intervalle. La
file locale n'est pas « convoluée », elle est **structurellement invisible**. Le client ne brouille
rien non plus : il n'apparaît que dans la branche `UPLOAD`, qui exige un `departure_ns` (nul sur cet
ifb) et un `TSecr` renvoyé — or les ACK forwardés sont volés par la PPE. Ce que le capteur mesurerait
est la **variation du délai aller WAN** (tampon de l'ISP) au-dessus d'un plancher par flux : du
bufferbloat réel, mais **sur le chemin**, pas sur le routeur. Pour couvrir la file locale il faudrait
une estampille **après** la file (egress client) — et sans seconde horloge, aucune décomposition
local/chemin n'est possible.

**Le constat qui clôt définitivement** : là où la file se forme, un compteur direct existe déjà —
AQL pour le WiFi (µs d'airtime par station), `tc -s` pour le cake, ePing/ICMP pour le chemin.
Et `ifb4eth1` est en mode **`ingress`** : cake **jette au lieu de retarder**, son backlog est ≈ 0 par
construction — ce qui prouve que le bufferbloat observé n'est **pas** une file locale de notre côté. Aucune piste de « capteur » ne peut battre un compteur direct.

---
Historique de la piste (conservé : il explique pourquoi elle a semblé bonne)


**Origine** : `huydoan94/cake-adapt` v1.0.5, `src/tcpdelay/estimator.c` (272 lignes, GPL-2.0) et
`docs/design/EBPF_LATENCY_PLAN.md`. Le paquet lui-même (`net/cake-adapt`, PR openwrt/packages
#31451) **n'est pas retenu** : il écrirait le root d'`eth1` (règle 10, un seul écrivain), il vise
des qdiscs cake posés par sqm-scripts que nous n'utilisons pas, et le HFO routé contourne
`cake_mq` — il réglerait un shaper que la majorité du trafic montant ne traverse pas.

**Ce qui mérite une session dédiée : le capteur, pas le paquet.**

### Le principe, vérifié dans le code

Mesure **passive** des timestamps TCP : `TSval` au départ, `TSecr` à l'écho. Cinq mécanismes, tous
lisibles dans `estimator.c` :

1. **horloge distante déduite** — la période du timestamp diffère selon l'OS (1 ms Linux/BSD, jusqu'à
   100 ms) ; l'avance des `TSval` est comparée aux quatre standards avec tolérance (`fit_tick`) ;
2. **sens séparés** — `DOWNLOAD = écoulé_local − avance_distante` ; `UPLOAD = avance_distante −
   départ_local` (ce dernier inclut le chemin montant **et** l'attente du répondeur) ;
3. **plancher par flux et par sens** — la file = valeur − minimum observé ; borné, un dépassement
   relève le plancher pour ne pas absorber une file qui grossit ;
4. **fenêtrage** — fenêtre courante + précédente seulement ; « l'âge n'est pas une preuve de
   non-congestion » ;
5. **garde-fou** — une file au-delà de `TCPDELAY_IMPLAUSIBLE_QUEUE_NS` **redémarre le flux**, et les
   planchers de deux flux ne se mélangent jamais.

### Disponibilité sur notre box (VÉRIFIÉE le 30/11, r43100)

```
CONFIG_BPF=y  BPF_SYSCALL=y  BPF_JIT=y  DEBUG_INFO_BTF=y   (filogic/config-6.18)
/sys/kernel/btf/vmlinux : 4 329 169 octets        ⇒ CO-RE possible
cls_bpf, act_bpf : chargés, .ko présents
libbpf : /usr/lib/libbpf.so* présents
```

Rien à activer, rien à ajouter à l'image.

### Ce que ça donnerait — et ce que ça ne peut pas

⚠️ **HYPOTHÈSE NON PROUVÉE** — et contestée par une contre-expertise du 30/11 : « un signal de
délai sur le descendant filaire, sur les vrais flux TCP ». Trois objections :

1. 🔴 **le crochet est placé AVANT la file qu'il prétend mesurer** : sur `ifb4eth1`, un filtre
   s'exécute **avant l'enqueue** du `cake ingress`. Le `TSval` vient de l'émetteur distant et le
   `TSecr` le renvoie ; **aucun timestamp n'est produit après la file locale**. L'estimateur mesure
   donc le **RTT du chemin**, pas la profondeur de la qdisc — sauf à apparier un même paquet
   avant/après la qdisc, ce qu'il ne fait pas par construction ;
2. 🔴 **la prémisse « ePing est aveugle sur le descendant » est douteuse** : notre corpus dit que
   c'est le **`mirred` qui force le chemin CPU du descendant** et que « HFO/SFO ne change rien au
   descendant ». L'aveuglement d'ePing (`flows=0`, mesuré 22/11) est un fait du **montant**. Si
   ePing voit déjà le descendant, **la piste n'a aucune zone utile** : montant aveugle (prouvé),
   descendant déjà couvert, WiFi couvert par l'AQL ;
3. ⚠️ **granularité** : `TSval` avance en **millisecondes** sur la plupart des piles, quand le
   réglage est `rtt 10ms` ⇒ la zone d'intérêt est au niveau du quantum de mesure.

**Test discriminant, FAIT le 30/11 (instance `qdma-autorate -p - --csv`, dry-run, aucun cap écrit)** :

| téléchargement | ticks avec `n_flows > 0` |
|---|---|
| **du routeur lui-même** (`iperf3 -R` vers he.net) | **126 / 600** (21 %) |
| **d'un client LAN** (le routeur n'émet plus le flux) | **8 / 600** (1,3 %) |

⇒ **ePing ne suit que les flux que le routeur ORIGINE** (sa connexion de contrôle) : dès que le
téléchargement vient d'un client, il ne reste que du bruit (signaux 0-1,7 ms). **L'objection
« ePing voit déjà le descendant grâce au `mirred` » est donc RÉFUTÉE par la mesure** — le `mirred`
rend le descendant visible à la **pile**, pas au modèle « timestamp en sortie, acquittement en
entrée » d'ePing. La piste garde donc une zone utile réelle.

⚠️ **Mais l'objection n°1 tient toujours** : un capteur `TSval`/`TSecr` crocheté sur `ifb4eth1`
s'exécute **avant l'enqueue** du `cake ingress` ; aucune estampille n'est produite après la file. Le
délai local apparaît bien dans l'intervalle observé (comme dans tout RTT), mais **mêlé au temps de
réponse du client** — ce que l'estimateur tente de démêler par son plancher par flux. C'est là que
se joue la validité du capteur, pas dans la visibilité.

❌ **le montant reste aveugle** : un flux routé et déchargé par la PPE ne produit **aucun** paquet
visible de la CPU. Ce n'est pas une limite du capteur, c'est `mtk_ppe` (voir §30/11 (b) et le
verdict de faisabilité : pas de shaper device possible).

❌ **le WiFi est déjà couvert, mieux** : la boucle AQL lit la profondeur de file en **µs d'airtime
par station** — une mesure directe qu'aucun RTT ne peut isoler.

⚠️ **couverture** : QUIC (YouTube, Meta, Cloudflare), UDP, jeux, VPN, et les hôtes **Windows** qui
ne négocient pas les timestamps ⇒ **aucun échantillon** pour ces flux. Le document de conception
l'admet et laisse la politique ouverte (repli sur fping : veille ou à la demande ?).

### Le coût, pour cadrer la session

| pièce | volume | risque |
|---|---|---|
| programme eBPF de capture (TSval/TSecr par flux) | quelques centaines de lignes C | moyen : attache `tc`, CO-RE, cycle de vie |
| portage de `estimator.c` | quasi copie, 272 lignes, GPL-2.0 | faible |
| intégration dans `qdma-autorate` | un **troisième capteur** à côté d'ePing et de l'AQL | **le vrai travail** : contrat, priorité, anti-oscillation |

### Points d'entrée pour la session dédiée

1. lire `src/tcpdelay/capture.c` (10 Ko) **et** `estimator.c` — le plan dit « nothing implemented »
   alors que le code existe : le document a vieilli, ne pas s'y fier ;
2. décider **où attacher** : `ifb4eth1` (descendant visible) — et surtout **pas** `eth1` egress,
   où le déchargement fait disparaître les paquets ;
3. définir le **contrat du capteur** dans `qdma-autorate` : que fait la boucle quand le signal est
   absent (QUIC seul) ? Et comment il coexiste avec `ePing` sans osciller ;
4. toute mesure live ⇒ autorisation SSH préalable (règle 12).

## 30/11/2026 (f) — `ifb4eth1` : le mode `ingress` ne coûte rien (A/B), mais le clamp n'a pas été exercé

**Question** : faut-il retirer `ingress` du cake d'`ifb4eth1` ? (Il fait **jeter** au lieu de retarder ;
c'est aussi ce dont le clamp `cake-wnd` a besoin, cf. README.)

**Méthode** : téléchargement identique de 1 Go (`https://proof.ovh.net/files/1Gb.dat`) dans les deux
bras, compteurs `wnd_flagged`/`wnd_clamped` avant/après.

| bras | débit | `wnd_clamped` |
|---|---|---|
| A — avec `ingress` | **1 114 Mbit/s** (7,71 s) | 625 → 625 |
| B — sans `ingress` | **1 124 Mbit/s** (7,64 s) | 625 → 625 |

**1. Le mode `ingress` ne coûte rien en débit chez nous** : −0,9 %, dans le bruit. Les ~8 % que
Julius mesure sur son `ppe_cake` viennent de l'imputation des drops au débit ; à 1,1 Gbit sur une
ligne de 2,3 Gbit, notre cake ne jette pas.

**2. Le test n'a PAS exercé le clamp** : compteurs figés **dans les deux bras**. Or un premier essai
avec `iperf3` vers he.net (29 Mbit) avait fait monter `wnd_clamped` de **+166** : le clamp y agissait.
La différence entre un flux `iperf3` qui déclenche le clamp et un `curl` HTTPS qui ne le déclenche
pas est **NON EXPLIQUÉE** — à comprendre avant toute conclusion sur le coût réel du clamp.

🔴 **Piège confirmé** : `tc qdisc replace` **ne retire pas** le drapeau `ingress` (`cake_change` ne
touche au drapeau que s'il est explicitement transmis). Seul `del` + `add` le fait — deux coupures de
quelques millisecondes sur le descendant, assumées.

**État restauré** : `cake 800d: root bandwidth 2350Mbit diffserv4 dual-dsthost nat nowash ingress
no-ack-filter no-split-gso rtt 10ms noatm overhead 14 mpu 84 memlimit 32Mb`.

**Décision** : on **garde `ingress`** — aucun coût mesurable en débit, et le clamp en dépend.

## 01/12/2026 — Pin du feed `packages`, miniupnpd 2.3.11, et le mystère « cake et l'IPv6 »

### a) Pin bumpé : `0d7620f1ab` → `7a34fbb3596b` (`72c68260dc`)

Motif : le routeur avait été mis à jour à chaud depuis `@upstream` (banip 1.9.1, curl 8.23.0,
dnsproxy 0.86.0), mises à jour **perdues à chaque flash** car notre feed épinglé restait sur des
versions plus anciennes (banip 1.9.0, curl 8.22.0, dnsproxy 0.84.2).

🔴 **`FLOOR_PKGS` n'y pouvait rien** : la liste est concaténée en `CONFIG_PACKAGE_x=y`, elle force
l'**inclusion dans l'image**, pas la version — et les neuf paquets concernés y étaient déjà (vérifié
par les fichiers de `/rom`). Seul le **pin** commande les versions.

Résultat vérifié dans l'image `r43114` : `banip 1.9.2-r1`, `curl/libcurl4 8.23.0-r2`,
`dnsproxy 0.86.0-r1`, `collectd 5.12.0-r59`. ⚠️ Le bump embarque **tous** les changements de paquets
des 24 derniers jours — c'est le risque qui avait justifié l'épinglage, et il s'est matérialisé.

Premier essai : échec à « Install dependencies », `security.ubuntu.com` en **503** pendant 17 min
(50 ko/s). Rien à voir avec le pin — vérifié ensuite : `security.ubuntu.com` répondait en 11-20 s,
`archive.ubuntu.com` en 0,04 s. Relance = succès.

### b) Collatéral : `miniupnpd` 2.3.11, UPnP mort — et le palliatif qui tient

Le bump a fait entrer `miniupnpd-nftables 2.3.11`, la version que la surveillance du 13/11 interdisait.
Reproduit exactement :

```
STUN: Performing STUN failed: No such device or address
Performing STUN failed. EXITING
```

🔴 **CHOIX de Christophe (01/12) : PAS d'épinglage à 2.3.9.** Palliatif retenu, **deux** réglages :

```
uci set upnpd.config.use_stun='0'
uci set upnpd.config.external_ip='82.65.116.152'
```

⚠️ **Le second n'est pas décoratif** : sans STUN, le démon voit `192.168.1.21` (WAN derrière la
Freebox, double NAT) et le **rejette** — `IGNORED : Reserved / private IP address 192.168.1.21 on ext
interface eth1` — donc il n'annonce **aucune** adresse externe. Vérifié dans `/var/etc/miniupnpd.conf` :
`ext_ip=82.65.116.152`. (`masq='1'` depuis le 09/12 : **double NAT confirmé** ; le WAN reste
privé `192.168.1.21`, donc le rejet du démon serait le même.)

Les deux vivent dans `/etc/config/upnpd`, **préservé au flash** ⇒ le palliatif survit aux builds.
⚠️ **Seul risque** : une IP publique qui change (Free) périme `ext_ip` — **première valeur à vérifier**
si l'UPnP casse sans raison. `igdv1='1'` est son réglage, pas une régression.

### c) `99-reinstall-packages` : les feeds TAGGÉS (`5d01f4a768`)

Au flash précédent, un seul paquet de `/etc/persistent-packages.list` manquait : `luci-app-fwlive`,
et pour une raison qui ne pouvait pas guérir — `masked in: @tiers`. Le script réessayait **trois fois
le même appel impossible**. Chaque tentative essaie désormais nom nu → `@tiers` → `@upstream`, l'ordre
qu'emploie `/usr/sbin/apk-install`. ⚠️ Sa sauvegarde est allée dans **`/root/`** : un `.bak` dans
`/etc/hotplug.d/iface/` serait **sourcé** à chaque événement (règle 20).

### d) « cake mord moins bien en IPv6 » — le code, la donnée, et ce qui reste ouvert

**Le code d'abord.** `sch_cake.c` n'a **qu'un** test de famille en dur, l.582, dans
`cake_update_flowkeys` :

```c
if (skb_protocol(skb, true) != htons(ETH_P_IP))
        return false;                 /* IPv6 : pas de substitution d'adresse */
```

C'est le mode **`nat`** — il ne touche que la **clé d'hôte**, jamais le débit. Tout le reste (ECN l.1624
et l.1644, dissecteur, GSO l.1786, avancement du shaper) est **family-agnostique**. ⇒ **aucune branche
de cake ne peut expliquer une différence de shaping v4/v6.**

**La piste RFC 4941 est morte par la donnée.** Sur `unbuntu-home9722`, `ip -6 addr` ne montre **aucune**
adresse `temporary` : une par préfixe, IID stable (stable-privacy). Rien à diluer pour `dual-srchost`.

**Et la mesure qui compte**, faite par accident : un upload de **3,9 Go** depuis un client LAN en IPv6
n'a laissé que **3,5 Mo** dans `cake_mq` (bornes relevées sur 5 min : 2 099 455 820 → 2 103 008 523
octets). **Le PPE décharge, cake ne voit rien.**

Les règles sont pourtant **family-agnostiques** (`table inet fw4`, `meta l4proto { tcp, udp } flow add
@ft`) et `mtk_ppe` gère l'IPv6 (`MTK_PPE_PKT_TYPE_IPV6_ROUTE_5T`) ⇒ **l'asymétrie v4/v6 n'est PAS
établie**. La question reste ouverte, et la mesure qui la trancherait est simple : les compteurs du
root pendant un **même** upload en v4 et en v6.

### e) Script tiers examiné, non retenu

`Last-times/CAKE-QoS-Script-OpenWrt` (`cake.sh`, 1 410 lignes) : script tout-en-un — presets
overhead/atm, cake egress sur le WAN, cake ingress sur un **veth** + route politique (à la place de
l'IFB), gros jeu de règles DSCP v4 **et** v6, réglages qdisc/congestion/ECN/irqbalance. Non retenu :
il **supprime le root** (`tc qdisc del dev $WAN root`) — conflit direct avec la règle 10 —, il ne
connaît pas `cake_mq`, et **il ne touche pas au flow offloading** : même cécité sur les flux déchargés.
Seul intérêt : ses règles DSCP symétriques v4/v6, comme référence face à `qosmark`.

## 02/12/2026 — Le shaping descendant : coût mesuré, §25/11 corrigé, `rc.local` rendu non destructif

### a) La question de départ, et ce qu'elle est devenue

Symptôme rapporté : « cake mord moins bien en IPv6 ». Après une journée de mesures, la
formulation juste est : **le descendant n'est shappé nulle part en HFO** (le PPE décharge, cake ne
voit rien), et **la seule configuration qui le shape coûte 4 à 5 fois le débit**. L'IPv6 n'y est
pour rien.

### b) Les six bras, tous au même client et au même outil (`librespeed-cli`)

| configuration | desc. v4 | desc. v6 | montant |
|---|---|---|---|
| HFO (production) | ~1100 | **1147** | ~520 |
| SFO sans ifb ni mirred, **filaire** | **895** | **903** | ~540 |
| SFO sans ifb ni mirred, **Wi-Fi** | 631 | 829 | ~425 |
| SFO + ifb + cake 1 file | 237 | 180 | ~500 |
| SFO + ifb + `cake_mq` 4 files (XPS+RPS) | 176 | 143 | ~500 |
| SFO + ifb + mirred **sans `ctinfo`** | 140 | 83 | ~410 |
| SFO + ifb + filtre **`matchall`** | 209 | 213 | ~430 |
| SFO + cake 800Mbit sur **l'egress de `phy1-ap0`** | 232 | 325 | ~420 |

### c) 🔴 §25/11 est CORRIGÉ : l'IPv6 était innocent

La note du 25/11 disait *« IPv6 descendant en SFO = 58-287 Mbit/s ; c'est le chemin ifb, pas IPv6 ;
la mesure qui tranche (IPv4 descendant en SFO) manque »*. La mesure existe désormais :

**SFO, sans ifb ni mirred : v4 = 895, v6 = 903 Mbit/s (filaire) ; 631 / 829 (Wi-Fi).**

Les deux familles sont au même niveau. **Il n'y a jamais eu de problème IPv6 descendant** : ce
qu'on mesurait, c'était le plafond du chemin de shaping, qui frappe les deux familles. ⛔ Toute
session qui relirait « IPv6 descendant lent » doit repartir d'ici.

### d) Le coût du shaping descendant, et les six leviers éliminés

Tout ce qui passe par `mirred → ifb → cake → réinjection` plafonne à **140-240 Mbit/s**, contre
895-903 sans lui. Écarté, chacun par une mesure :

- **CPU / parallélisation** : `softnet_stat` = 0 drop, 0 `time_squeeze` ; 4 files (`mq`/`cake_mq`
  avec XPS et RPS) ne changent rien — légèrement pire (176/143) ;
- **`ctinfo`** (lecture conntrack par paquet) : retiré → 140/83, pire ;
- **classificateur** : `matchall` au lieu de `u32 match u32 0 0` → 209/213, identique ;
- **RPS** : `packet_steering=2` + `rps_cpus=f` sur les 4 files d'`eth1` → 199/219, dans la variance ;
- **`TC_ACT_REINSERT`** : **déjà actif** dans 6.18.56 (`dont_clone` dans `act_mirred.c`) — sans objet ;
- **Wi-Fi** : le plafond est le même en filaire → ce n'est pas la radio.

Référence externe : Moeller mesure **~5 %** de coût pour ifb+mirred. Nous perdons **83 %**. C'est
donc spécifique à ce montage (mt7986 / `mtk_eth_soc` mainline), pas au mécanisme.

### e) 🟢 La piste qui reste ouverte : shaper sur l'egress LAN/Wi-Fi

Poser `cake` **directement sur l'egress de `phy1-ap0`** (le vrai chemin des paquets vers les
clients), sans ifb ni mirred — c'est là que Moeller mesure ses ~5 % :

```
tc qdisc replace dev phy1-ap0 root cake bandwidth 800Mbit diffserv4 dual-dsthost nat wash \
        rtt 10ms noatm overhead 14 mpu 84 memlimit 32Mb
```

Résultat : **325 Mbit/s (v6) / 232 (v4)** — le meilleur des bras shappés, et le débit **monte à
~500 puis s'effondre**. Compteurs : `overlimits 739 972` pour 1,19 Go (~68 % des paquets retenus),
`backlog 0`, `memory 3,2 Mo / 32`. Lien Wi-Fi au même moment : −53 dBm, TX 1200 Mbit/s (HE-M80 2SS).

⚠️ **Préalable non négociable : SFO.** En HFO les flux descendants sont déchargés (PPE → WED →
WDMA) et **aucun qdisc logiciel ne les voit** — ni l'ifb, ni `phy1-ap0`.

Non tranché : débit de shaper trop haut pour la capacité réelle, ou interaction avec l'AQL de
`mt76`. Piste suivante : caler par paliers (450 / 600 / 700) pour trouver le débit soutenable.

### f) 🔴 Correctif durable : `rc.local` ne détruit plus son propre état

`/etc/hotplug.d/iface/99-reinstall-packages` exécute `sh /etc/rc.local` **une fois par boot**, quand
le réseau arrive (le 2/12 : à 12:29, bien après le démarrage). Or ce re-run refaisait
`tc qdisc replace` sur l'ifb et `tc filter del` + `add` sur `eth1` ⇒ **qdisc recréé (handle
`8019`→`801a`), compteurs remis à zéro, shaping réinitialisé**, et un `cake` posé ailleurs effacé.

Corrigé par deux gardes dans `/etc/rc.local` (`sh -n` rc=0, sauvegarde `/root/rc.local.bak-20261202`) :

```sh
tc qdisc show dev ifb4eth1 2>/dev/null | grep -q '^qdisc cake' || tc qdisc replace dev ifb4eth1 root cake …
tc filter show dev eth1 ingress 2>/dev/null | grep -q 'mirred.*ifb4eth1' || tc filter add dev eth1 ingress … mirred egress redirect dev ifb4eth1
```

Vérifié par l'expérience : rejouer `sh /etc/rc.local` laisse le handle (`800b`) et le nombre de
filtres (1) **inchangés**.

⚠️ **Limite assumée** : le garde protège un état établi, pas une suppression volontaire — un test
qui retire le `mirred` se le fait reposer au re-run suivant. La sortie propre serait de confier
l'ifb au service `qos-mt6000` (qui a déjà la garde du root) : **chantier à ouvrir**, pas fait ici.

### g) Leçons de méthode (payées cher ce jour)

1. **Exclure une famille de la flowtable ≠ SFO.** Ça produit « aucun fast path » (chemin lent
   complet), pas « flowtable en logiciel ». Quatre mesures (138/168/156/172) ont été prises dans ce
   régime en croyant mesurer autre chose, et une conclusion (« ce n'est pas le CPU ») en a été
   tirée à tort. **Le régime se change par `flow_offloading_hw`, jamais par une règle nft.**
2. **Les « drops » des files 1 et 16 de `cake_mq` ne sont pas un désaccord de débit** : paquet
   moyen 122-133 octets = des ACK, et le root porte `ack-filter` — qui les jette par conception.
   Une redondance de compteur lue comme une anomalie.
3. **La PR openwrt#22303 (`cake_mq` : sync overhead, diffserv rates) est déjà dans notre arbre** —
   `701-01`, `701-02` **et** `701-03`. Cf. `backport-6.18/`.
4. **Le concept du bras multi-queues est de mindwolf** (`mq_cake.qos`, fil « MT6000 custom build »
   du forum OpenWrt) : IFB `numtxqueues` + `mq` + un cake par file + RPS/XPS, avec l'avertissement
   que `dual-`/`triple-isolate` ne fonctionnent pas en multi-queues (`flows` seulement). Notre
   variante `cake_mq` n'a rien apporté de plus ; à créditer comme sien.

### h) 02/12 (soir) — `dhcp.script` GL.iNet résiduel, et `netifd` retiré de la liste persistante

Au journal : `dhcp.script: .: line 2: can't open /lib/functions/kmwan.sh` puis `gl_util.sh`.
Un `/lib/netifd/dhcp.script` **de facture GL.iNet** traînait dans la **couche overlay** (résidu d'un
firmware GL ou d'un paquet depuis retiré) : sa ligne 2 source deux helpers du vendeur, absents
d'ImmortalWrt. Le bail DHCP n'a pas été perdu — les `source` échouent, le reste du script continue.

**Auto-réparé** : `netifd` figurant dans `/etc/persistent-packages.list`, le script de réinstallation
a fait `apk add netifd` (19:19), ce qui a **supprimé la copie overlay** ; le fichier est désormais
servi par le squashfs (stock), et aucun paquet installé ne référence `kmwan`/`gl_util` (0 dans
`/lib/apk/db/installed`, 0 paquet `gl-*`). Rien ne le réécrit au boot ⇒ **il ne peut pas revenir**.

🔵 **`/etc/persistent-packages.list` RESSERRÉ le 02/12 : 346 → 3 lignes.** Relevé fait contre
`/rom/lib/apk/db/installed` : sur 345 entrées, **342 étaient déjà dans l'image** (donc inutiles —
`apk info -e` les sautait, mais ils masquaient la vraie liste). Restent les trois seuls paquets
absents du squashfs :

```
kmod-fs-ntfs3
luci-app-fwlive      (le seul « masked in: @tiers »)
ntfs3-mount
```

⚠️ **Le fichier ne tolère pas de commentaire** : `99-reinstall-packages` lit chaque ligne non vide
comme un nom de paquet (`while read -r pkg` … `apk info -e`). ⛔ Ne pas y ajouter d'en-tête `#`.
⚠️ **Réserve** : si une image future retirait un des 342 de sa construction, il ne serait plus
réinstallé — l'image étant la nôtre (`FLOOR_PKGS` de `build.yml`), risque faible et assumé.
Sauvegarde (346 lignes, version d'origine) : `/root/persistent-packages.list.bak-20261202`.

🔵 **18 configs GL.iNet orphelines retirées (02/12)** : `/etc/config/` portait encore
`gl-black_white_list gl-cloud gl-dns-v2 gl-tertf gl_block gl_category gl_ddns gl_dpi
gl_dpi_content_protection gl_dpi_flow_statistics gl_dpi_qos gl_led gl_logread gl_s2s gl_timer
glconfig glipv6 glmodem` (13,5 Ko) — résidus du firmware GL, conservés de flash en flash parce que
`/etc/config` est préservé. **Inertes** : 0 paquet `gl-*`, aucun `/etc/init.d`, aucune référence
dans `/etc/hotplug.d`, `rc.local`, `/usr/bin`, `/usr/sbin`, `/lib/netifd`.
Archivées **puis** supprimées : **`/root/retrait-gl-configs-20261202.tar.gz`** (2 041 octets,
18 fichiers) — c'est le **seul rollback** (hors git, hors `/tmp`). Après retrait : `uci show glconfig`
⇒ *Entry not found*, `ping 1.1.1.1` 3,4 ms, smartdns/dnsmasq/miniupnpd actifs, `S26qos-mt6000` en place.
⚠️ **`glipv6` et `glmodem`** sont les deux dont l'absence se remarquerait si un paquet GL revenait :
c'est dans le tarball.
**Inventaire terminé le 02/12 — plus aucun résidu GL** : `/etc/uci-defaults/` (0), `/etc/board.d/`
(8 fichiers, tous OpenWrt), `/etc/*gl*` (0), `/usr/share` et `/www` (0), `/etc/rc.d` (0),
`/etc/sysupgrade.conf` (0), `/lib/functions` (0), paquets `gl-*` (0), `/usr/lib` (0).

## 🔵 03/12/2026 — RELEVÉ POST-FLASH `r43118-7229a68b46` : les quatre patches RSS sont LIVE et prouvés

Image flashée le 03/12, dernier commit `7229a68b46` (`999-9938`). Contient les quatre
patches du chantier ouvert le même jour : `999-9935` (ethtool coalesce), `999-9936`
(mode PSE + retrait de `999-9901`, donc **CDMP tag OFF sur netsys v2**), `999-9937`
(`rx_dim_max_us`), `999-9938` (compteurs DIM par anneau + `set_rxfh` atomique).
Étape CI **« Prepare sources and patches » = success** (ancres acceptées par le vrai build).

### (a) Présence dans l'image
- `rx_dim_max_us` présent dans `/sys/module/mtk_eth/parameters/` (à côté de `qdma_tx_dim`=Y).
- `ethtool -c eth1` **répond** : adaptive RX/TX on, `rx-usecs 20`, `rx-frames 127`, `tx-usecs 80`.
- Table RSS étalée `0 1 2 3` sur 4 anneaux ; HFO intact (`flow_offloading=1` + `_hw=1`,
  `ft` porte `flags offload`) ; `mirred` pref 10 flowid 1:1 présent ; `99-reinstall-packages`
  passé (`/tmp/pkg-reinstall-done`) ; **aucun warning noyau**.

### (b) Le plafond mord — mesuré
Sous charge (300-500 Mbit/s), `rx-usecs` se stabilise à **40** (trois échantillons, deux à 40).
Sans cap, net_dim montait à **260 µs** (profil 256 + arrondi). `tx-usecs` suit son propre DIM
(80 → 20), cohérent avec `qdma_tx_dim=Y`.

### (c) La répartition RSS est réelle — et le témoin n'est PAS `mtk_eth`
🔴 **Leçon de témoin** : les IRQ sont enregistrées sous `dev_name(eth->dev)`, donc
**`15100000.ethernet`** — `grep mtk_eth /proc/interrupts` est **MUET** (`mtk_eth` n'est que le
dummy netdev de 999-9931, nom des kthreads `napi/mtk_eth-N`). Les messages de `999-9936`/`999-9937`
portaient d'abord ce témoin faux ; corrigé en `grep -i ethernet /proc/interrupts` avant commit.
Lignes : **119-122 = les quatre anneaux**, **123 = IRQ partagée** (⚠️ ne pas la lire comme un anneau).

Mesure, `ethtool -X eth1 equal 4`, deltas sur `/proc/interrupts` :

| IRQ | repos 20 s | 4 connexions parallèles (25 s) |
|---|---|---|
| 119 | +280 | +393 |
| 120 | +31 | **+35 740** |
| 121 | +49 | +76 |
| 122 | +67 | **+33 507** |
| 123 | +1981 | +276 427 |

**Les flux WAN ne sont plus collés à ring 0** : c'est le fait observable du retrait du tag CDMP.
⚠️ **Deux pièges de méthode** : (1) un **flux unique** ne se répartit pas — le premier test (1 flux,
500 Mo) montrait des deltas comparables au bruit, non attribuables ; c'est le bras **4 flux** qui
tranche ; (2) `speed.cloudflare.com` a renvoyé **403** après quelques essais (rate limit) —
la source qui marche : `https://proof.ovh.net/files/1Gb.dat`.
⚠️ Le hachage n'est pas uniforme : 2 anneaux sur 4 ont absorbé les 4 flux (ring 0 et 3 au repos).

### (d) Décision qui suit
Pas de build dédié pour l'A/B tag on/off : la configuration actuelle est la plus défendable
(tag off = texte natif 6.18.56 ; PSE = mode correct), et le « pourquoi » ne change aucune décision.
`999-9939` (`pdma_stag`, instrument dormant, off par défaut) est **commité `4a0cf87fc8`, non poussé,
non construit** : il voyagera avec le prochain build fait pour une autre raison, et l'A/B se fera
dans le relevé post-flash (`printf 1 > /sys/module/mtk_eth/parameters/pdma_stag` — ⚠️ risque de
coupure WAN, retour `printf 0` au poll suivant, SSH sur le LAN).

## 🔵 03/12/2026 — DESCENDANT LOCAL : sortie du mirred par filtre eBPF (FLASHÉ `r43120-070bb78584`)

**FAIT** — Le `mirred` d'`eth1` → `ifb4eth1` sert au forwardé (cap QDMA + AQM) mais coûte **3,7×**
au trafic **terminé sur le routeur** (556 vs 2 092 Mbit/s, même serveur). Paquet `ifb-local-bypass`
(commit `070bb78584`) : un `cls_bpf` posé par `rc.local` en **`pref 5`** (sous le mirred `pref 10`,
au-dessus des filtres ECN ingrès de `qos-mt6000` en 1-2) ; `bpf_sk_lookup_tcp/udp` sur le 4-tuple,
`TC_ACT_OK` si un **socket connecté** du routeur possède le paquet (sortie de chaîne), `TC_ACT_UNSPEC`
sinon (tombe sur le mirred).

**Pourquoi pas `bpf_fib_lookup`** : sous double NAT, *tout* le descendant arrive avec
`dst = 192.168.1.21` (la DNAT est en PREROUTING, après le hook tc ingress) ⇒ fib répond `RTN_LOCAL`
pour les deux classes. Seule la table des sockets distingue.
⚠️ **09/12** : bref passage `masq='0'` puis masquerade **remis** ⇒ **double NAT confirmé** ; la
justification par `fib` reste valable, et le filtre **reste** `bpf_sk_lookup` (seule distinction
fiable dans tous les cas) — ⛔ ne pas le remplacer.
⚠️ **Règle UDP** : un socket UDP wildcard (53, 67, 547…) est en `TCP_CLOSE` et matche n'importe quel
4-tuple — l'accepter ferait sauter le bouclier d'un flux DNATé sur le même port. Seul
`TCP_ESTABLISHED` (posé par `connect()`) compte ; côté TCP, LISTEN est exclu et TIME_WAIT rend déjà
`NULL` (`sk_to_full_sk`).

**PREUVE (relevée le 03/12, boot de 2 min, compteurs avant/après)** :

| téléchargement 100 Mo | `eth1` RX | mirred `Sent` | cake `ifb4eth1` |
|---|---|---|---|
| **terminé sur le routeur** | +111,4 Mo | **+1,1 Ko** (fond) | **+1,2 Ko** |
| **client LAN** (192.168.8.230) | +111,6 Mo | **+106,2 Mo / 74 085 pkt** | **+111,5 Mo** (+7 303 olimits, +6 071 requeues) |

Le filtre est **JITé** au chargement (`tc filter show` : `pref 5 bpf direct-action not_in_hw
id 74 … jited`) — le vérificateur l'accepte sur le noyau réel.

**DÉBIT** — Ookla `speedtest -s 76639` (même instrument et serveur que l'A/B) **sur le routeur** :
**2 322,64 / 870,73 Mbit/s**, latence chargée 8,4 ms, perte 0. Rappel des bras : mirred sans
filtre **556** ; mirred retiré **2 092**. Donc le local retrouve sa vitesse *et* le forwardé garde
son bouclier. `speedtest-go` au même serveur donne 2 293 — cohérent.

**ÉTAT LIVE** — `r43120-070bb78584` (CI run 47115555286, 3 h 08). `/lib/bpf/ifb-local-bypass.o`
dans l'image (5 208 o). `rc.local` **l.145-150**, `sh -n` = 0, backup
`/etc/rc.local.bak-20261203-avant-ifb-bypass`. Le dormant `999-9939` est dans cette image :
`/sys/module/mtk_eth/parameters/pdma_stag` = `N`.

**ROLLBACK** — `tc filter del dev eth1 ingress pref 5` (à chaud) ; pour la persistance,
`cp -a /etc/rc.local.bak-20261203-avant-ifb-bypass /etc/rc.local`.

**03/12 (soir), réglage `cake_mq` CHANGÉ PAR CHRISTOPHE** (relevé `r43120`, uptime 41 min) : root
`cake_mq 8001: 850Mbit diffserv4 srchost nat nowash ack-filter no-split-gso rtt 10ms noatm
overhead 14 mpu 84 memlimit 32Mb`. **PÉRIME** `diffserv3 dual-srchost wash ack-filter-aggressive
memlimit 64Mb` (03/11). Le fichier `/etc/config/qos-mt6000` a été préservé au flash (les valeurs
ne sont **pas** les défauts du paquet : `triple-isolate`, `rtt 30ms`, `overhead 38`, sans memlimit).
`CLAUDE.md` §ÉTAT QoS réaligné.

**SIGNAL EXTERNE — gel RX Ethernet silencieux (openwrt#26976, 26/11/2026, OUVERT)** : sur GL-MT6000
et Acer W6 (même MT7986), le RX des deux GMAC se fige **sans aucun message** ; TX, liens et WiFi
continuent. Deux occurrences spontanées sous charge faible (8 j et 36 j d'uptime), IRQ
`15100000.ethernet` (ligne RX) **figée** pendant que la ligne TX avance ; `mtk_hw_check_dma_hang()`
**ne se déclenche pas**. Vérifié dans notre arbre 6.18.56 : ce moniteur (`mtk_eth_soc.c:5020`)
ne teste que le **TX** (WDMA busy, FSM QDMA TX, ADMA) — **aucune** détection RX n'existe, donc rien
à porter ; rapporté en 6.12.94, **aucun correctif ni PR** à ce jour. Chez nous le gel se
diagnostiquerait avec les compteurs DIM **par anneau** (`999-9938`) et `ethtool -c eth1` : un
anneau figé pendant que les autres avancent = DMA RX bloqué, tous figés = NAPI perdu.
⚠️ Le rapportant a tout le RX (eth0 + eth1) sur **ring 0 / une seule IRQ** — configuration que
notre retrait de `999-9901` (tag CDMP OFF) n'a plus côté WAN. Outil de l'auteur : `mtk-fe-dump`
(lecture des registres FE + reset du driver sans reboot).

**PHY du WAN — relevé 03/12 (`r43120`)** : `mdio-bus:01` (phy@1, `attached_dev -> net/eth1`) est
lié au driver **`RTL8221B-VB-CG 2.5Gbps PHY`** (`DRIVER=` dans son `uevent`), pas au « Generic
Clause 45 PHY ». Le DTS ne déclare que `compatible = "ethernet-phy-ieee802.3-c45"` — c'est
l'**ID lu en C45** qui fait le matching, garanti par `drivers/net/phy/realtek/realtek_main.c`
(6.18.56). `mdio-bus:07` (2e 2,5G) idem ; `mdio-bus:1f` = `mt7530-mdio`. ⇒ Nous sommes sur le
chemin du snapshot, pas celui du 25.12.5 qui a servi au rapport #26976.
⚠️ `readlink` sur `driver` peut rendre vide : le nom du driver contient des **espaces** (le
`basename` non quoté casse) — lire `uevent` (`DRIVER=…`) ou `ls -l`.

**OUVERT** — (a) `speedtest` (Ookla) est **réinstallé au boot** par `/etc/install-speedtest.sh` ;
au premier relevé `command -v speedtest` le disait absent — l'installation est asynchrone, relire
plus tard dans la même session. (b) Le faux positif TPROXY (un flux terminé localement et renvoyé)
sortirait de la chaîne : aucun service de ce type ici, à garder en tête.


## 🔵 16/12/2026 — RSS/DIM : `999-9940` (`rx_dim_per_ring`, port 990-17) + correction `999-9938`

Commits `04ed933c90` (`9938` : `rx_events` compté une seule fois — il l'était deux fois depuis
le portage du 12/12, doublant la cadence DIM), `23ac5d8b64` (noyau `999-9940`) et `87a4d2bfca`
(qos-mt6000 : option UCI `rx_dim_per_ring` + LuCI « QDMA RX moderation » + garde `validate`
pour les deux `*_dim`), poussés sur `openwrt-6.18`. Dry-run séquentiel sur 6.18.66 vierge :
762 patchs, 0 échec, `9938`/`9940` à 0 offset / 0 fuzz ; contre-expertise 2 axes : aucun P0,
P1 corrigés avant commit. Tests paquet : 330/0 (sh, dash, busybox ash), `qosmark` 188/0.
**CI `49705488822` lancée le 16/12** (résultat à relever, ne pas surveiller). **Non flashé** :
après flash, vérifier `/sys/module/mtk_eth/parameters/rx_dim_per_ring` présent (défaut `N`),
option UCI absente du fichier existant ⇒ défaut 0 (live `null` = paramètre absent avant flash,
sans faux écart), puis essai `uci set qos-mt6000.global.rx_dim_per_ring='1'` + reload si
Christophe veut tester le témoin par anneau (`lro_rx1_dly_int + n`). Détail :
`patches-fork.md` §16/12.


## 🔵 16/12/2026 — veille PR #24038 (bridge flow offload, tête `65af4a6c58`) : verdict « rien à porter »

PR rebased sur 6.18.67 le 16/12, analyse `openwrt-filogic` comparative avec l'arbre/live :
`675-01…14` code-identiques ; `675-15` absent du PR (à garder : refus HFO bridge + fixes L2
SW) ; HFO bridge nocif/inefficace sur MT7986 (FOE 5-tuple) ; ne pas toucher `bridger`
(effet NUL du 27/09) ; bump firewall4 2026-11-08 en attente de rebase de `001` (3 hunks).
Deux alignements sans risque posés dans l'arbre (non commités à l'écriture) : retrait du
doublon `kmod-nf-conntrack-bridge` de `filogic/target.mk` ; `case DEV_PATH_BR_VLAN_KEEP_HW`
dans `hack-6.18/650`. Détail et tableau des pistes : `patches-fork.md` §16/12.


## 🔵 16/12/2026 — UPnP : `use_stun=1` + `external_ip` = erreur de config, puis `enabled='0'`

Christophe a modifié `/etc/config/upnpd` via LuCI (06:00, login .230) : `use_stun='1'` +
`external_ip='82.65.116.152'` ⇒ `miniupnpd 2.3.11` refuse : « Error: options ext_ip= and
ext_perform_stun=yes cannot be specified together ». `external_ip` retiré (backup
`~/retrait-upnpd-20261216/upnpd.avant`) ⇒ l'erreur disparaît, mais le daemon retombe sur le bug
connu du 2.3.11 : 4 réponses STUN (`XOR-MAPPED-ADDRESS 82.65.116.152:…`), puis
`STUN: Performing STUN failed: No such device or address` → `Performing STUN failed. EXITING`
(reproduit en avant-plan 06:03). **Choix de Christophe (16/12)** : décocher « Start service /
Start autonomous port mapping service » (`upnpd.config.enabled='0'`), garder `use_stun='1'`,
sans `external_ip`. État live vérifié : aucun processus miniupnpd, rien en écoute 5000/5351,
chaîne `upnp_forward` vide ; config -> `~/retrait-upnpd-20261216/upnpd.apres`. Le palliatif
`use_stun='0'` + `external_ip` statique (01/12) n'est donc plus l'état live ; ne pas réactiver
la case avec STUN tant que l'`ENXIO` du 2.3.11 n'est pas corrigé.


## 🔵 16/12/2026 — FLASH `r43325-a70b27f4ed` (CI `49714573169` success) + piège `sysupgrade.conf`

`999-9940` (`rx_dim_per_ring`) + `999-9938` corrigé + « QDMA RX moderation » + alignements
PR #24038 dans l'image. Post-flash : `rx_dim_per_ring=N`, `rx_dim_max_us=40`, `qdma_tx_dim=Y`,
`kmod-nft-bridge` fournit `nf_conntrack_bridge` (doublon absent), SFO/`fb`/queue inchangés,
upnpd `enabled=0`/`use_stun=1`. **Écart trouvé** : `/usr/lib/qos-mt6000/qos-mt6000.sh` live =
version du 15/12 (sans `rx_dim_per_ring`) alors que `/rom` était neuf — cause : ligne
`/usr/lib/qos-mt6000/qos-mt6000.sh` dans `/etc/sysupgrade.conf` (ajoutée le 15/12), sysupgrade
restaure le fichier de l'overlay par-dessus le paquet. Corrigé : entrées `/usr/lib/qos-mt6000/
qos-mt6000.sh` et `/usr/lib/qosmark/qosmark.sh` retirées de `sysupgrade.conf` (backup
`~/retrait-sysupgrade-conf-20261216/`), script recopié depuis `/rom` (md5 `44e98e14…`), `stats`
expose `rx_dim_per_ring:0` / `live:0`, `problems:[]`. Leçon ajoutée à `CLAUDE.md`
§Surveillances actives.


**16/12 14:50 — essai `rx_dim_per_ring=1` armé live** (choix de Christophe, après flash
`r43325`) : backup `~/retrait-rx-dim-20261216/qos-mt6000.avant`, `uci set
qos-mt6000.global.rx_dim_per_ring='1'` + commit + reload `qos-mt6000`. Vérifié : sysfs `Y`,
`stats` config 1 / live 1, `problems:[]`, root `cake_mq 850` et sous-cakes intacts, `dmesg`
sans avertissement `mtk_eth`, log `rx_dim_per_ring=1`. Rollback : `uci set ...='0'` + commit
+ reload. `/etc/config/qos-mt6000` est dans `sysupgrade.conf` ⇒ option tenue au flash.
Témoin par anneau (registres `lro_rx1_dly_int + n` distincts selon la charge) : non exercé
(pas de charge).
