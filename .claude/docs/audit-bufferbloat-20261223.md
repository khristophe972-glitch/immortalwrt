# Audit bufferbloat — phase P1-P2 (23/12/2026)

Source : contre-expertise `@orchestrator` du mécanisme bufferbloat du fork
(rapport complet en session, 0 P0 / 5 P1 / 14 P2). Ce fichier consigne les
corrections et arbitrages appliqués. Règle 22 : la mesure est un diagnostic,
pas un critère de validation ; le code prime sur la config live (règle 24).

## P1 — corrections

| # | Sujet | Action | Fichiers / preuve |
|---|---|---|---|
| P1-1 | `cake_mq` enfants `handle=0` ⇒ `rt_tos2priority` (majeur 0) volait le tin (AF13→Voice, AF41→BE) | Backport upstream **`701-05`** (`7b75467462af`) : `handle = q->is_shared ? TC_H_MAJ(sch->parent) : sch->handle`. `999-733` ré-ancré (`handle` en contexte) + en-têtes des patches cake suivants alignés (+2), DRY-RUN `-F0` 0 fuzz/offset. `701-04` (annotation RCU) non porté, pas requis. Docs corrigées (`patches-fork`, `chantiers-clos`, `sante`, `systeme-routeur`). Contre-expertise : GO. | `backport-6.18/701-05-…patch`, `hack-6.18/999-733-…patch`, 26 en-têtes décalés |
| P1-2 | `999-741`/`999-723` sans site bulk CS0 après retrait du catch-all (19/12) | Pas de réintroduction du catch-all (il plafonnait un flux unique 211/478 vs 954/1 032). État documenté : armés sans site bulk. `rtt_track` suit tout TCP au CAKE WAN (`conns`/slots) mais n'échantillonne que les flux redirigés vers `ifb4eth1` (mirred ciblés) ; `rtt_interval`/`rwnd_clamp`/`wnd_clamp` n'agissent que sur ces flux. | En-tête `999-741`, `sante-du-fork.md`, `CLAUDE.md` |
| P1-3 | `726` prenait `rtnl_lock()` sous `segment_mutex` (507) ⇒ ABBA/auto-deadlock | Retour au mutex dédié upstream OddBlueDog : `static DEFINE_MUTEX(segment_lock)` + commentaire « Not RTNL… » ; `synchronize_net()` hors verrou. `check-patch-hunks` rc 0 ; DRY-RUN `-F0` 0 fuzz/offset nouveau. Contre-expertise : GO. | `pending-6.18/726-net-noqueue-segments.patch` |
| P1-4 | `728` (pending) ancré sur le contexte de `953/954` (hack appliqué après) ⇒ fuzz 1 | Split : `728` garde `nf_flow_table.h` + `neighbour.c` ; ses hunks `nf_flow_table_ip.c` passent à l'identique dans `hack-6.18/999-742` (après `953/954/955/999-736`). Aucun changement de code. DRY-RUN `-F0` 0 fuzz/offset. Contre-expertise : GO. | `pending-6.18/728…`, `hack-6.18/999-742-…patch` |
| P1-5 | Gate 004 + `qosmark` `base_*` `protect=1` garde `.230/.231` hors flowtable | Comportement conservé (choix assumé : le chemin lent expose les flux à `qosmark` et aux hooks netfilter ; en SFO les deux chemins traversent `cake_mq`, le gate ne choisit que netfilter lent vs flowtable logiciel). Commentaires corrigés : 004 ne prétend plus que le bulk reste sur le PPE ; LuCI, `qosmark.config`, README expliquent le coût CPU en SFO. Précision : `qosmark` (forward -150) est exclusif au chemin lent ; `999-736` restaure le DSCP côté netfilter **et** dans le fast-path flowtable logicielle. | `firewall4/patches/004`, `qos-mt6000.js`, `qosmark`, `README.md` |

## P2 — constats / hygiène

| # | Sujet | Action |
|---|---|---|
| 1 | `710` masquait `cake_mq_debugfs` (exit sur NULL) | `710` écrit la statique ; contexte `999-712` corrigé (revue P2-1 : GO après fix). DRY-RUN pile cake 0 fuzz/offset. |
| 2 | Défauts paquet ≠ live | `package/qos-mt6000/files/etc/config/qos-mt6000` aligné sur la config live du 23/12 : `cake-wnd`, `wash 0`, `overhead 18/mpu 64`, `rtt 10ms`, `dual-srchost`, `memlimit 32Mb`, knobs live (`rebalance 2`, `tin_share 1`, `tin_cap 90`, `v2_spare_pct 50`, `flow_weight 1`, `active_window_ns 1000000`, `active_hold 8`, `active_release 5`), `dscp_restore_nf 1`, `rtt_track/rtt_wan/rtt_interval/rwnd_clamp`, Wi-Fi `custom 2000/4000`, `threshold own`, `data_tx_count 15`, `fq_quantum 1500`. LuCI (défauts/placeholders/libellés, validateur client `rtt_wan`) et README alignés ; les replis `load_config` pour option absente restent documentés comme anciens défauts de compatibilité (le fichier livré pose les options live). |
| 3 | `999-741` hors du service | Ajoutés à `SC_PARAMS` (`rtt_track`, `rtt_wan`, `rtt_interval`, `rwnd_clamp`) avec types (bool / liste d'interfaces / u32 bornés 1000 et 4), validation, écriture `start`, `check`, `status`, `stats` JSON (live string pour `rtt_wan`), `problems`, LuCI tuning, README, tests (709/0 sous sh, dash, busybox ash). |
| 4 | Coexistence `999-723` + `999-741` | En-tête `999-741` mis à jour : coexistence revue et conservée (A/B 19/12 sans séparation au-delà de la variance) ; ordre `cake_wnd_clamp()` avant `cake_rtt_enqueue_skb()` noté. |
| 5 | Contradictions documentaires | `sante-du-fork.md` (AQL, `qdma_rl` q1 PPE vs SFO q8..q15, `dscp_restore` flux ciblés, `wnd_clamp`), `CLAUDE.md` (999-741 sans site bulk, `qdma_rl` en SFO, AQL live), `999-723` (2500 Mbit), `999-727` (SFO), `patches-fork` §04/12 (correction datée). |
| 6 | `999-733` + root `nowash` | Documenté dans `sante-du-fork.md` : `dscp_restore` n'agit qu'avec `wash` + `cake_redirected_from_ingress()` ; seul `ifb4eth1` (flux mirredés ciblés) ; `999-736` (`dscp_restore_nf`) restaure côté netfilter et fast-path flowtable (indépendant de `wash`). |
| 7 | `qosmark` base `protect=1` | Choix conservé et expliqué (config, README, LuCI) : en SFO coût CPU du chemin lent assumé pour `.230/.231`, nécessaire à `qosmark` (et aux hooks netfilter ; `999-736` agit aussi sur le fast-path). |
| 8 | `wifi_ac_limits` vs `target` de qdma-autorate | Défaut livré `qdma-autorate.config` passé à `target 'wired wifi'` et `wifi_ac_limits`/`wifi_ac_scale` alignés sur le live (`1250/2500,1875/3750,2500/5000,2500/5000`, `50,75,100,100`) ; **à confirmer en live** (SSH requiert autorisation). Cas WAN down avec `wired wifi` : le côté wired attend 60 s puis rend 1 comme avant ; noté comme suivi. |
| 9 | PR #27039 non porté | `701-04` non requis (pas de déréférencement RCU ; `sch->parent` immuable) ; `728-01/02` sans objet ; `730-01` couvert par `999-725` ; `716` couvert par `960/961`. |
| 10 | `646` = révision antérieure de PR #27552 | Patch rafraîchi sur la tête du PR (`bba4be13ef3c`, 22/12) : `NTF_USE` sans vid rafraîchit VID 0/PVID (fix VLAN filtering). DRY-RUN `-F0` 0 fuzz ; `727` s'applique après (offset préexistant). |
| 11 | `999-738` activation | Constat : le raccourci exige `skb->l4_hash` ; sur l'upload forwardé et les flux NAT IPv4 il prend le chemin complet, bénéfice réel à mesurer (surtout IPv6/sans NAT). Aucun changement de code décidé. |
| 12 | `fq_quantum` 1500 vs debugfs 300 | Résolu : cause « Save » sans « Save & Apply » (UCI non mise à jour) ; `apply_wifi` écrit correctement ; défaut livré désormais 1500. |
| 13 | `999-9935/9937/9939/9940/9942` | Commentaires/adaptations conformes ; « skip XDP » de 9942 inerte sans `page_pool`/XDP ; `mtk_foe_hash` actif sur tout RX FOE ; `999-9935` inerte sans `ethtool -C`. |
| 14 | `999-2731 = Y` | Cohérent : `999-9937` ne s'applique pas (cas `qdma_tx_dim=0`). |

## Points à vérifier en live (SSH sur autorisation explicite)

- `rtt_track/rtt_wan/rtt_interval/rwnd_clamp` présents en UCI et dans `stats` après flash.
- `qdma-autorate.main.target` contient `wifi` si `wifi_ac_limits` est posé.
- `qosmark` : flux `.230/.231` `mark=1` hors `[OFFLOAD]` (attendu, choix conservé).
- Témoin P1-1 : trafic IPv4 AF13/AF41 traversant `cake_mq` en diffserv4 → tin attendu
  (Best Effort / Streaming) et non Voice/BE.

## 23/12/2026 (soir) — compromis descendant filaire retenu : cake LAN 950 Mbit/s

- Mesures : miroir global `eth1 ingress → ifb4eth1` rejeté comme défaut (sacrifie 20-50 % de débit
  download : 1 file/850 → 568-582 Mbit/s, 2 files/1500 → 592-675, 4 files/850 → 380-402,
  CPU un cœur à 100 % en file unique, scaling `active_queues` #244). File mesurée du PC filaire :
  `eth0` tx queue 6 (`parent 1:7`, `cake 8005` alors `unlimited besteffort dual-dsthost`),
  backlog ~941 Ko.
- Diagnostic ping simultané (routeur, 1.1.1.1 v4, 2606:4700::1111 v6) : pings bas (< ~10 ms)
  en baseline comme avec queue 6 shaped 950 Mbit/s ; le ΔQ LibreQoS (+87/+116 ms → +19,6 ms)
  n'est donc pas corrélé au ping ICMP et reste d'origine à préciser (chemin TCP de test/amont).
- **Appliqué** : sur les 5 queues LAN de `eth0` (`queues 3,4,5,6,8` → parents `1:4,1:5,1:6,1:7,1:9`)
  `cake bandwidth 950Mbit besteffort dual-dsthost noatm overhead 18 mpu 64 rtt 10ms split-gso
  memlimit 32Mb` ; mesure du port filaire 1G : ~690-710 Mbit/s download, LibreQoS download
  +19,6 à +87 ms (A/C) selon tirs vs +87/+127 ms (C) en unlimited ; pings inchangés ; Wi-Fi et
  upload non touchés.
- Persistance live (hors paquet, préservée au flash via `/etc/sysupgrade.conf`) :
  option `/etc/config/qdma-autorate` `lan_cake_bandwidth '950Mbit'` ; service
  `/etc/init.d/qdma-lan-shaping` (S99, après `S99qdma-autorate`) + lien rc.d ; hotplug
  `/etc/hotplug.d/iface/99-qdma-lan-shaping` (réapplique après restart qdma-autorate).
  `/etc/init.d/qdma-autorate` du paquet restauré d'origine ; repo non modifié.
  Backups : `~/retrait-lan-shaping-20261223/`.
- Rollback : `uci delete qdma-autorate.main.lan_cake_bandwidth && uci commit qdma-autorate` ;
  restaurer l'init ; remettre chaque `parent 1:x` en `cake unlimited besteffort dual-dsthost`.

## 23/12/2026 — post-flash r43351-3b269384d9 : correction persistance shaping LAN

- Flash : image `r43351-3b269384d9`, kernel 6.18.66 ; `qos-mt6000` `problems: []`,
  `live.sch_params` conforme (`rtt_track=1`, `rtt_wan=eth1`, `rtt_interval=200`, `rwnd_clamp=1`),
  `eth1`/`ifb4eth1` intacts, `pref 30/31` absents, AQL/qdma conformes.
- **Échec constaté** : `/etc/rc.d/S99qdma-lan-shaping` n'a pas survécu au flash ⇒ le service
  n'a pas tourné au boot, et le hotplug a appliqué 950 Mbit/s avant que `qdma-autorate` (S99 /
  restart ifup) ne remette `cake unlimited` (en gardant les attributs `rtt 10ms...`).
- **Corrigé** : plus de dépendance au lien rc.d ; `/etc/rc.local` (déjà préservé) lance en
  arrière-plan un veilleur 120 s qui détecte `parent 1:7 ... unlimited` puis appelle
  `/etc/init.d/qdma-lan-shaping start` ; le hotplug iface fait de même 60 s après un ifup WAN.
  Shaping réappliqué immédiatement à la main (`service start` rc 0, 5 queues 950Mbit).
  `sysupgrade.conf` ne liste plus le lien rc.d. Backups : `~/retrait-lan-shaping-20261223/postflash/`.

## 23/12/2026 (soir) — retour des réglages Wi-Fi à l'état « grade A »

- Appliqué live : `wifi_aql_threshold='auto'` (⇒ 4800 sur phy0/phy1), `wifi_data_tx_count='7'`,
  `wifi_fq_quantum='300'`, `codel_target_us` ramené à 20000 (bloc 10000 retiré de `/etc/rc.local`),
  puis `qos-mt6000.sh wifi` rc 0. Backups : `~/retrait-wifi-gradeA-20261223/qos-mt6000.avant`
  et `rc.local.avant`.
- Tirs contrôles : Wi-Fi IPv6 **B** (DL +10,6 A 698 ; UL +59,0 B 311 ; bidir +33,7 B) et
  IPv4 **B** (DL +38,8 B 519 ; UL +57,8 B 348 ; bidir +64,9 C). Le grade A n'est pas revenu
  sur ces deux tirs ; variance ou autre facteur restant (PC/qdisc local, AP, test).

## 23/12/2026 (soir, suite) — réglages Wi-Fi précédents restaurés

- Suite à l'absence de gain du retour à l'état « grade A », restauration de l'état utilisateur :
  `wifi_aql_threshold='own'` (⇒ 24000), `wifi_data_tx_count=15`, `wifi_fq_quantum=1500`,
  `codel_target_us=10000` (bloc rc.local restauré) ; `qos-mt6000.sh wifi` rc 0 ; live vérifié
  (phy0/phy1 : AQL 24000, `fq_quantum 1500`, `codel_target_us 10000`, `data_tx_count=15`).

## 24/12/2026 — conduit DSA `eth0` : mapping, cap par file, profil de charge

- **Mapping vérifié** (qdisc + compteurs `run` qdma_rl) : `lan2` p0 100 M → `q3` parent `1:4`
  (`max_kbps=100000`), `lan4` p2 1 G → `q5` `1:6`, `lan5` p3 1 G → `q6` `1:7`
  (`max_kbps=1000000`), `lan3`/`lan1` down → `q4`/`q8`. Un port par file, aucun partage.
- **Allègement testé puis annulé** : `q3` à 95 Mbit + `no-split-gso` + `memlimit 8Mb` sur les
  5 files. Tirs filaire IPv6 : DL +38,5 B 718,8 / UL +306 D ; IPv4 : DL +38,5 B 635,4 /
  UL +164,8 C ; contrôle après rollback IPv6 : DL +48,6 B 655,0 / UL +189 C. Aucun gain
  attribuable (upload dégradé aussi au contrôle, download B dans les deux cas).
- **Retenu** : cap `q3`/lan2 à **95 Mbit** seul (cohérence port 100 M ; `q3` avait 606 k
  overlimits et 16 615 drops avec 950 Mbit). Script `/etc/init.d/qdma-lan-shaping` accepte
  `lan_cake_bw_<q>` (par file), `lan_cake_split_gso` (défaut 1) et `lan_cake_memlimit`
  (défaut 32Mb) ; UCI `qdma-autorate.main.lan_cake_bw_3='95Mbit'` ; autres files inchangées
  (`950Mbit … split-gso … memlimit 32Mb`). Backup avant : `~/retrait-lan-shaping-step2-20261224/`.
  Rollback : `uci delete qdma-autorate.main.lan_cake_bw_3 && uci commit qdma-autorate` +
  `/etc/init.d/qdma-lan-shaping start` (ou restaurer l'init d'origine).
- **Profil pendant tir filaire IPv6** (`lq-step3-profil-v6.txt`, 85 échantillons 1 s) :
  DL +57,6 B 747,0 / UL +88,1 C 432,8 / bidir +198,5 C. CPU max 39,6-46,2 % par cœur
  (moy. 14,8-19,3 %) ; NET_RX max ~20,2 k/s et NET_TX max ~18,5 k/s répartis sur les 4 CPU ;
  `eth0` XPS=0 sur les 16 files, RPS=0 (flowcnt 4096). `q6` : backlog max 1 124 647 B (~9,4 ms
  à 950 Mbit), mémoire max 3,04 Mo / 32 Mo, **53 761 drops** (3,3 % de 1,64 M pkt) et 376 794
  overlimits pendant le tir ; `q3` : 3 849 drops / 147 036 overlimits. `qdma_rl` corrections=0,
  trips=0. ⇒ le CPU du conduit n'est pas saturé ; la latence résiduelle n'est pas expliquée par
  une file `eth0` pleine (backlog max ~9 ms) ; piste restante : drops COBALT de `q6` à 950 Mbit
  (ECN/cible), XPS sans justification CPU.

## 24/12/2026 — balayage débit cake LAN (950 / 900 / 850 Mbit) : 950 retenu

- Tirs filaire IPv6 (`lq-step4-900-v6*.txt`, `lq-step4-850-v6.txt`), `q3` reste à 95 Mbit.
- **900 Mbit** : tir 1 DL +35,0 B 682,5 / UL +122,4 C ; tir 2 DL +72,5 C 685,0 / UL +418,5 F ;
  drops `q6` 37 880 (2,26 %) et 57 896 (4,0 %) ; backlog max 495 Ko (~4,4 ms) au tir 1.
- **850 Mbit** : DL +46,8 B 643,5 / UL +459,5 F ; drops `q6` 57 896 (4,0 % de 1,44 M pkt).
- **950 Mbit (référence étape 3)** : DL +57,6 B 747,0 / UL +88,1 C ; drops 53 761 (3,3 %) ;
  backlog max 1,12 Mo (~9,4 ms).
- Conclusion : aucun gain net attribuable (900 et 850 dans la variance, débit download plus bas
  et stable ~643-685 Mbit vs 635-747 à 950 ; upload très variable sur tous les tirs, y compris
  hors changement). **Rollback à `lan_cake_bandwidth='950Mbit'`** vérifié (`q3`=95Mbit, autres
  950Mbit, `split-gso`, `memlimit 32Mb`). Fichiers temporaires routeur supprimés.

## 24/12/2026 — profil upload : file `eth1` hors de cause

- Contexte : upload LibreQoS dégradé (C/D/F) alors que son débit (~450-480 Mbit) reste sous le
  shaping `eth1` (850 Mbit) et le cap `qdma_rl` q1 (850 Mbit).
- Un tir filaire IPv6 avec échantillonnage 1 s (`lq-step5-profil-v6.txt`,
  `lq-step5-prof-routeur.txt`) : DL +51,8 B 638,3 / **UL +300,9 D 477,6** / bidir +441,5 F.
  Tout l'upload forwardé passe par l'enfant `cake` `8001:d` (q13) de `cake_mq` 850 Mbit.
- Pendant la phase upload : `8001:d` tient 50-60 k pkt/s, backlog max **255 886 o (~2,4 ms à
  850 Mbit)**, `pk_delay` max **594 µs**, `av_delay` max **237 µs**, drops négligeables
  (~16 paquets sur un échantillon), marks ECN 536, `ack_drop` 726 — compteurs cumulés depuis
  le boot. `qdma_rl` q1/WAN constant (`wan_rate=850`, max_kbps=850000). En phase download,
  `eth1` ne voit que les ACKs (backlog 0, délais ~2-3 µs).
- Conclusion : la latence d'upload mesurée par LibreQoS (+300 ms) **n'est pas dans la file
  d'émission WAN du routeur** (sous-ms, quasi sans drops) ; la file `eth0`/`q6` download
  reste B. Latence d'upload à chercher en amont du routeur (Freebox/FAI/serveur de test) ou
  côté PC/test ; aucun levier routeur identifié sur `eth1`.

## 24/12/2026 — profil PC (cake local `enx`, égress) : hors de cause aussi

- Tir filaire IPv6 avec échantillonnage 1 s du `cake` local PC (`enx000ec660a532`,
  `bandwidth 800Mbit diffserv4 triple-isolate … rtt 10ms …` ; 94 échantillons,
  `lq-step6-pc-v6.txt`, `/tmp/pc-step6-prof.txt`) : DL +33,0 B 678,4 / **UL +529,8 F 441,2** /
  bidir +49,6 B.
- Pendant la phase upload (~441 Mbit, 50-66 k pkt/s) : backlog max **74 568 o (~0,75 ms à
  800 Mbit)**, `pk_delay` max **932 µs**, `av_delay` max **666 µs** puis ~80-110 µs,
  **0 drop**, marks ECN ~58 303 (cumul), mémoire 731 584 o / 4 Mo. Le débit reste sous le cap
  800 Mbit.
- Conclusion : la latence d'upload mesurée par LibreQoS (+300 à +530 ms) n'est ni dans la file
  WAN du routeur (étape 5 : backlog max ~2,4 ms, délais <0,6 ms) ni dans la file d'émission du
  PC (backlog max ~0,75 ms, délais <1 ms, 0 drop). Les deux files débitent ~440-480 Mbit sous
  leurs caps respectifs. Elle est donc en amont (Freebox/FAI/serveur de test) ou dans la mesure
  LibreQoS/TCP elle-même ; aucun levier de shaping local identifié.

## 24/12/2026 — cap WAN `eth1` aligné : 850 → 550 Mbit (upload A)

- Contexte : files locales hors de cause sur l'upload (routeur <2,4 ms, PC <1 ms) ; root `eth1`
  à 850 Mbit ne mordait jamais (upload 440-500 Mbit) ⇒ la latence naissait en amont.
- Essais filaire IPv6 via `qos-mt6000.global.bandwidth` + `reload` (root `eth1` `cake_mq`) :
  - **600 Mbit** tir 1 : DL +2,4 A+ 616,7 / **UL +34,5 B 446,8** / bidir +95,0 C ; drops `eth1` 1,05 %.
    tir 2 : DL +86,4 C 735,8 / UL +47,6 B 357,8 / bidir +55,6 B ; drops 1,57 %.
  - **500 Mbit** : DL +94,1 C 737,2 / **UL +29,0 A 357,5** / bidir +51,0 B ; drops 6,29 %.
  - **550 Mbit** : DL +137,0 C 708,0 / **UL +28,6 A 360,4** / bidir +108,3 C ; drops 3,63 %.
  - Référence 850 Mbit : UL +88 à +530 ms (C/D/F) à 441-478 Mbit ; drops ~0 ; queue <0,6 ms.
- **Retenu : 550 Mbit** (upload A +28,6 à 360 Mbit, drops 3,6 % ; 600 Mbit B +34-48 avec
  débit 358-447 ; 500 Mbit A même débit mais 6,3 % drops). Download reste très variable
  (A+ à C selon tir, indépendant du cap WAN).
- Appliqué : `uci set qos-mt6000.global.bandwidth='550Mbit'` + commit + `/etc/init.d/qos-mt6000 reload`,
  vérifié live (`cake_mq` root 550 Mbit, q6 LAN inchangé, `qdma_rl` q1/WAN 850, `problems: []`).
  Backup : `~/retrait-wan-bw-20261224/qos-mt6000.avant`. Rollback : `bandwidth='850Mbit'` + reload.

## 24/12/2026 — gate fw4 : masque `flow_offloading_ctmark` 1 → 252 (0xfc)

- Demande Christophe : mettre `0xfc` dans « Conntrack mark mask » ; LuCI/uci attend un entier
  décimal ⇒ `uci set firewall.@defaults[0].flow_offloading_ctmark='252'` + commit +
  `/etc/init.d/firewall reload` (warnings habituels reload).
- Vérifié live : `uci get` = `252` ; nft émet `ct mark & 0x000000fc == 0x00000000 flow add @ft`
  (règles bulk, TCP/UDP, original/reply).
- ⚠️ Le masque `0xfc` (bits 2-7) ne couvre pas le bit `0x01` posé par `qosmark` (`protect=1`) :
  les flux marqués `|= 0x01` ne sont plus exclus du flowtable par ce gate.
- Backup : `~/retrait-ctmark-20261224/firewall.avant`. Rollback :
  `uci set firewall.@defaults[0].flow_offloading_ctmark='1'` + commit + reload.

## 24/12/2026 — `direct_xmit` ifb persistant dans rc.local

- `rc.local` (préservé au flash via `sysupgrade.conf`) : après `modprobe ifb` (l.42), ajout
  l.43-44 : `[ -w /sys/module/ifb/parameters/direct_xmit ] && printf '1' > …` (963, off par
  défaut dans le module, écriture runtime). `sh -n` rc 0 ; live `direct_xmit = Y`.
- Tentative `/etc/modprobe.d/ifb-direct-xmit.conf` abandonnée (`/etc/modprobe.d` n'existe pas
  sur OpenWrt ; entrée retirée de `sysupgrade.conf`).
- Backups : `~/retrait-ifb-direct-xmit-20261224/rc.local.avant` et `rc.local.nouveau`.
  Rollback : retirer l.43-44 (ou restaurer `.avant`), et `printf 0 > …/direct_xmit`.

## 24/12/2026 — A/B `rtt` du cake `eth1` (upload, 550 Mbit) : 5ms / 20ms / 10ms

- Lien filaire rétabli à 1 Gbit/s (câble rebranché ; il était retombé à 100 Mb/s avec flapping).
- `rtt 5ms` (target 250us, interval 5ms) : tir 1 A +15,2 (DL A+ +2,3 694 ; UL A +15,2 422 ;
  drops eth1 d 93k/1,27M) ; tir 2 B +49,3 (DL A +10,7 670 ; UL B +49,3 302 ; drops 104k/1,24M ~8,4 %).
- `rtt 20ms` (target 1ms, interval 20ms) : tir 1 A +18,5 (DL A +18,5 727 ; UL A +11,0 326 ;
  drops 43k/1,31M ~3,3 %) ; tir 2 A +29,6 (DL A +11,3 711 ; UL A +29,6 363 ; drops 57k/1,29M ~4,4 %).
- Référence `rtt 10ms` (target 500us, interval 10ms) : UL B +40-48 ms (363-406 Mbit), drops ~6 %.
- `rtt 20ms` : upload A sur les 2 tirs, drops divisés (~3-4 %), débit ~326-363 Mbit ; download
  inchangé (A/A+). `rtt 5ms` : dégradé/variable (drops ~7-8 %, 302-422 Mbit).
- **Rollback 10ms effectué** (choix par défaut conservé en attendant décision). Backups :
  `~/retrait-rtt-step4-20261224/qos-mt6000.avant`. Résultats : `~/lq-step4-rtt{5,20}-{1,2}.txt`.

- **Décision Christophe : `rtt 20ms` conservé** (`qos-mt6000.global.rtt='20ms'`, commit + reload ;
  live `rtt 20ms`, target 1ms, interval 20ms). Rollback : `rtt='10ms'`.

## 24/12/2026 — A/B `rtt` 15ms / 30ms (upload eth1, 550 Mbit) : 20ms conservé

- `15ms` (target 750us, interval 15ms) : tir 1 B +34,7 (DL A+ +2,7 691 ; UL B +34,7 432 ;
  drops 60k/1,34M ~4,5 %) ; tir 2 A +28,2 (DL A+ +3,5 696 ; UL A +28,2 368 ; drops 75k/1,31M
  ~5,7 %) ; bidir C +125,5/+170,7.
- `30ms` (target 1,5ms, interval 30ms) : tir 1 B +43,7 (DL B +38,5 731 ; UL B +43,7 359 ;
  drops 36k/1,36M ~2,7 %) ; tir 2 B +56,7 (DL B +56,7 772 ; UL B +30,2 388 ; drops 37k/1,38M
  ~2,7 %) ; bidir C +101 / D +200.
- `20ms` reste le meilleur compromis (UL A/A aux 2 tirs, drops 3-4 %, DL A/A aux tirs de
  référence, bidir C). `30ms` réduit encore les drops (~2,7 %) mais dégrade le bidir (C/D) et
  la latence DL/UL.
- **Rollback 20ms effectué et vérifié** (`target 1ms`, `interval 20ms`).
  Résultats : `~/lq-step5-rtt{15,30}-{1,2}.txt`.

## 25/12/2026 — download cake LAN passé à rtt 20ms

- `/etc/init.d/qdma-lan-shaping` : option `qdma-autorate.main.lan_cake_rtt` (défaut `10ms`),
  remplace le `rtt 10ms` codé en dur ; UCI `lan_cake_rtt='20ms'` + `qdma-lan-shaping start`.
- Live : les 5 files `eth0` (q3 95Mbit, autres 950Mbit) `cake ... rtt 20ms` (target 1ms,
  interval 20ms) ; `eth1` root déjà `rtt 20ms` (target 1ms/interval 20ms). `ifb4eth1` et cake
  local PC restent `rtt 10ms` (non modifiés).
- Backup : `~/retrait-lan-rtt-20261225/{qdma-lan-shaping.avant,qdma-autorate.avant}`.
  Rollback : `uci set qdma-autorate.main.lan_cake_rtt=10ms` + commit + `qdma-lan-shaping start`.

## 25/12/2026 — A/B `lan_cake_rtt` 20ms → 10ms : LAN download conservé à 10ms

- Contexte : 4 tirs upload B (+32-45ms) après passage de `eth0` LAN à `rtt 20ms` (upload `eth1`
  et PC `enx` restant à 20ms) ; download A/A+.
- A/B `lan_cake_rtt='10ms'` seul (eth1 20ms, PC enx 20ms) : tir 1 A +26,5 (DL A+ +3,8 724 ;
  UL A +26,5 364 ; bidir B +59,8) ; tir 2 A +18,6 (DL A +14,4 721 ; UL A +18,6 386 ;
  bidir D +240,3) ⇒ upload revient A.
- **Décision Christophe : LAN download conservé à `10 ms`** (`qdma-autorate.main.lan_cake_rtt='10ms'`) ;
  `eth1` upload et PC `enx` restent à `20 ms`. Résultats : `~/lq-ab-lanrtt10-{1,2}.txt`.

## 25/12/2026 — A/B retrait temporaire de Test A (queue_mapping 12) : remis

- Retrait live `tc filter del dev eth1 egress pref 100` (rc.local non modifié ; service
  `qos-mt6000-system` / `sys_egress_qm=12` repose le filtre au boot).
- Sans Test A : tir 1 B +46,7 (DL A +15,7 704 ; UL B +46,7 393 ; bidir C +76,7) ; tir 2
  B +40,7 (DL B +40,7 721 ; UL A +11,4 399 ; bidir B +51,4). Trafic réparti sur **2 files
  seulement** (`8001:1`/txq0 et `8001:9`/txq8), pas 16 ; drops sur q8 uniquement
  (57,6k/7,2k). Avec Test A (q13) : UL 360-373 Mbit, drops 3-6 %.
- Gain non concluant (débit +~25 Mbit, latence upload/similaire, download variable) ; **filtre
  Test A remis** (`pref 100 matchall skbedit queue_mapping 12 pipe`, vérifié). Résultats :
  `~/lq-notesta-{1,2}.txt`.

## 25/12/2026 — BQL `limit_max=65536` sur `eth0` (aligne sur `eth1`)

- `rc.local` : bloc BQL `eth1` réactivé par Christophe (l.127-133 ; ligne de commentaire
  corrigée avec `#`) + bloc identique ajouté pour `eth0` (l.135-142 ; 16 files TX,
  `limit_max=65536`, logs `logger`, alerte si !=16). `sh -n` rc 0.
- Live appliqué : `eth0` 16/16 files `limit_max=65536` ; `eth1` 16/16 `65536`.
  (`limit` dynamique DQL inchangé ; `hold_time=1000`, `limit_min=0`.)
- Backup : `~/retrait-bql-eth0-20261225/rc.local.avant`. Rollback : retirer le bloc `eth0`
  (ou restaurer `.avant`), et remettre `limit_max` par défaut au reboot.

## 25/12/2026 — A/B coalescing RX/TX (eth0/eth1) : frames 64 retenu

- Protocole : 2 tirs par bras (LibreQoS filaire IPv6, `~/lq-coal-*-20261225.txt`), lien PC vérifié
  1000 Mb/s. Témoin `adaptive-rx/tx on` vs `adaptive-rx/tx off`, usecs fixes 40/140, frames 64
  puis 32 (`ethtool -C eth0`, registres partagés eth0/eth1 via 999-9935).
- Résultats : témoin DL 717-721 Mbit +8,6/+22,4 ms, UL 364 +16,0/+31,5 ms, bidir C/D +196/+234 ms ;
  frames 64 DL 703-720 +11,4/+13,3, UL 387-423 +26,4/+40,1, bidir A/B +19,5/+38,8 ;
  frames 32 DL 720-755 +17,9/+31,5, UL 387-432 +17,7/+30,8, bidir B/C +37/+123.
- **Décision : frames 64 retenu** (bidirectionnel nettement meilleur dans les 2 tirs, débit
  upload +11 %) ; frames 32 rejeté (latence DL dégradée) ; variance élevée.
- Appliqué live : `ethtool -C eth0 adaptive-rx off adaptive-tx off rx-usecs 40 rx-frames 64
  tx-usecs 140 tx-frames 64` (idem eth1, registre partagé). Persisté dans `/etc/rc.local`
  (bloc l.143-151, md5 `047d5148…`, `sh -n` rc 0). Backup :
  `~/retrait-coalesce-20261225/rc.local.avant` + `coalesce.avant.txt`.
  Rollback : `ethtool -C eth0 adaptive-rx on adaptive-tx on` + retirer le bloc rc.local.

## 25/12/2026 — coalescing : frames 96 retenu par Christophe (rc.local)

- A/B 96 : `~/lq-coal-f96-{1,2}-20261225.txt` (tir 1 DL A +10,4 ; tir 2 DL C +78,5).
- **Choix de Christophe : frames 96 conservé** ; live `ethtool -C eth0 adaptive-rx off adaptive-tx off
  rx-usecs 40 rx-frames 96 tx-usecs 140 tx-frames 96` et bloc `/etc/rc.local` l.143-150 passé à 96
  (md5 `a23184ba…`, `sh -n` rc 0). Backup : `~/retrait-coalesce-96-20261225/rc.local.avant`.
  Rollback : `ethtool -C eth0 adaptive-rx on adaptive-tx on` + retirer le bloc.

## 25/12/2026 — audit critique et exécution du plan de correction

- **Audit** : 239 fichiers `lq-*` dépouillés (19 inexploitables : 5 bas débit — `tier0` 87,8,
  `stepA-1` 87,8, `restore-rttY-wake300-4` 87,8, `dsa-audit-2` 116,3, `coal-f64-apres-2` 123,0 —
  2 tronqués `wake0-1`/`ab-bbr-1`, 12 non-résultats). Bras valides (médianes DL/BI) : adaptive
  +15,5/+215 ms (n=2) ; f64 initial +12,4/+29,1 (n=2), f64 post-application +30,7/+47,2 (n=3) ;
  f32 +24,7/+79,8 (n=2) ; f96 +44,5/+74,8 (n=2). Aucun gain reproductible.
- **Essais non tracés** : 14 fichiers `lq-wake*`/`lq-restore-rttY-wake300*` du 25/12 02:47–04:54
  (wake300 BI médian 327 ms ; wake100 DL 48,5 ; wake500-rttN DL 12,3 ; restore n=3 DL 35,3).
  BBR vs CUBIC filaire n=2 : CUBIC meilleur (DL +8,4 vs +80,5 ms ; BI +65 vs +111) ⇒ conclusion
  « pas de différence » non établie. `direct_xmit` : 1 seul tir `lq-directxmit-v6.txt`, sans
  témoin (DL A +6,3/722 ; UL A +10,6/431 ; BI D +315).
- **Vérité live 25/12 06:28 (r43353-b2a48bc373, up 1 h 07, SSH lecture seule)** : eth0/eth1
  2500 Mb/s ; cakes WAN 550 Mbit rtt20 et LAN q3 95 / q4-6,8 950 rtt10 ; BQL 16/16×65536 ;
  coalescing 96 avant correction ; `direct_xmit=Y`, wake 300, rtt_track Y/eth1/200/rwnd 1 ;
  `tx_dim_max_us`/`napi_weight` absents ; `ctmark=252` (`ct mark & 0xfc == 0`), `qosmark` actif
  16 règles (`ct mark |= 0x01` + DSCP bits 26-31).
- **Correction historique ctmark** : le backup avant 252 (`~/retrait-ctmark-20261224/firewall.avant`)
  contient **`0`**, pas `1` ; `~/retrait-bridge-hfo-20261223/firewall.avant` contenait `1`
  (donc 1 → 0 non documenté → 252). Rollback réel avant 252 = `0`.
- **Plan exécuté (choix validés : ctmark 252 conservé ; coalescing → adaptatif ; dépôt aligné live)** :
  - Backup live : `~/retrait-audit-20261225/` (`rc.local.avant`, `firewall.avant`,
    `qos-mt6000.avant`, `qdma-autorate.avant`, `qosmark.avant`, `sysupgrade.conf.avant`,
    `etat-live-avant.txt`).
  - `rc.local` : blocs coalescing frames 96 et doublon `rtt_track/rtt_wan/rtt_interval/rwnd_clamp`
    retirés (remplacé par commentaire UCI) ; `sh -n` rc 0 ; md5 `a44aac1bb78a8d5fd809c8d905315a21` ;
    sauvegarde `rc.local.nouveau`.
  - Live coalescing : `ethtool -C eth0 adaptive-rx on adaptive-tx on rx-usecs 40 rx-frames 127
    tx-usecs 140 tx-frames 127` → adaptatif on, DIM réactivé (`999-9937`/`999-9940`).
  - Dépôt aligné : `qos-mt6000` 550Mbit/rtt20ms ; `qdma-autorate` weight 10 / wan_rate 850 /
    args 2300-2200-2400 ; `firewall.config` SFO+bridge+bulk+dscp0+ctmark 252 (non commité).
  - Banc : `~/bin/lq-test.sh` refuse désormais un tir si `enx000ec660a532` n'est pas à 1000 Mb/s
    avant/après, et écrit `.meta` (lien, ethtool -C/-k, qdisc PC, sysctl) ; backup
    `~/retrait-lq-bench-20261225/lq-test.sh.avant`.
  - Docs : `CLAUDE.md` (r43353, rtt20, gate 252, rc.local) et ce journal mis à jour.
- **Reste ouvert** : A/B ≥6 tirs entrelacés sur lien stable ; CI `51697630342` toujours
  in_progress (Build firmware) au 25/12 06:28 ; `999-9944` non poussé ; réglages non mesurés
  (BQL, direct_xmit, LAN shaping, wake/rtttrack) à revalider ou rollback.

## 25/12/2026 — revalidation coalescing A/B (12 tirs entrelacés, banc durci)

- Protocole : 6 tirs/bras entrelacés A/B (A = adaptive on 40/127/20-140 ; B = adaptive off
  40/96/140), `lq-test.sh` durci (lien `enx` 1000 Mb/s pré/post obligatoire, `.meta`).
  12/12 tirs à lien 1000 Mb/s avant/après ; `~/lq-reval-coal-{01..12}-*-20261225.txt`.
- A (adaptive, n=6) : grades B×3/C×3 ; DL lat 64,7 ms [0,0–110,3] (77,5 hors tir 01 à 92,2 Mbps),
  DL 692 Mbps ; UL lat 38,2 ms [27,9–77,3], UL 367 Mbps ; BI 121,2 ms [29,8–298,9].
- B (frames 96, n=6) : grades B×2/C×2/D×1/F×1 ; DL lat 31,9 ms [7,5–125,9], DL 683 Mbps ;
  UL lat 60,9 ms [18,1–493,8], UL 386 Mbps ; BI 105,5 ms [38,5–227,1].
- Lecture : 96 abaisse la médiane DL mais dégrade la médiane UL et surtout la queue (1 F à
  +493,8 ms ; aucun D/F sous adaptive) ; pas de gain net → **adaptive conservé**. Live remis
  adaptive on / frames 127 ; `rc.local` inchangé (md5 `a44aac1b…`, sans bloc coalescing).

## 25/12/2026 — activation live `tx_dim_max_us=25` (r43354-351d35d551)

- Live : `printf '25' > /sys/module/mtk_eth/parameters/tx_dim_max_us` (runtime seul, non persisté ;
  retombe à 0 au reboot). Contexte : `adaptive-tx on`, `qdma_tx_dim=Y`.
- Témoin : `qdma.delay_irq` moitié TX = `(val >> 16) & 0xff` × 20 µs. Au moment de l'activation,
  `0xff02ff01` ⇒ TX PTIME=2 = 40 µs (= plafond matériel arrondi de 25 µs), `ethtool -c eth0`
  tx-usecs=40 ; plafond actif sous charge (sans cap, DIM peut monter jusqu'à 13 = 260 µs).
- Rollback : `printf '0' > /sys/module/mtk_eth/parameters/tx_dim_max_us`.

## 25/12/2026 — test `tx_dim_max_us=25` sous charge (LibreQoS filaire IPv6)

- Témoin `qdma.delay_irq` (moitié TX, pas 20 µs), échantillonné toutes les 2 s pendant 4 tirs :
  - cap 25 : TX PTIME **20–40 µs** uniquement (2 tirs, 84 échantillons).
  - cap 0 : TX PTIME **20–140 µs** (20/40/80/140 ; 2 tirs, 84 échantillons) ⇒ le plafond agit bien.
- Tirs (2 par bras, cap25 vs cap0), banc durci, lien 1000 Mb/s :
  - cap 25 : #1 A/DL A+ +2,9 (729,7) / UL A +21,2 (342,5) / BI B +55,1 ;
    #2 B/DL A +6,7 (710,1) / UL B +33,7 (387,1) / BI C +126,0.
  - cap 0 : #1 A/DL A +9,1 (709,2) / UL A +27,4 (412,0) / BI C +184,2 ;
    #2 A/DL A +6,7 (696,2) / UL A +26,3 (416,6) / BI D +211,1.
- Lecture : plafond TX confirmé ; tendance DL/BI latence meilleure avec 25, débit upload plus bas
  (~365 vs 414 Mbps) ; n=2 par bras, non conclusif. Fichiers : `~/lq-txcap25-{,1,2}` /
  `~/lq-txcap0-{1,2}` + `~/lq-txcap*-witness-*.log`. `tx_dim_max_us=25` laissé actif en live
  (non persisté ; retombe à 0 au reboot).

## 25/12/2026 — `tx_dim_max_us=25` persisté dans `rc.local`

- Bloc `rc.local` l.46-52 après `direct_xmit` : `printf '25' > /sys/module/mtk_eth/parameters/tx_dim_max_us`
  + `logger` (condition `[ -w ... ]`). `sh -n` rc 0 ; md5 `1792dfae9f895e33a494ea3c5c7edf8f`.
  Live déjà à 25 ; appliqué au prochain boot. Backup :
  `~/retrait-txdim25-20261225/rc.local.avant` + `rc.local.nouveau`.
  Rollback : retirer le bloc et `printf '0' > /sys/module/mtk_eth/parameters/tx_dim_max_us`.
- `CLAUDE.md` mis à jour (rc.local / tx_dim_max_us=25).

## 25/12/2026 — paliers `tx_dim_max_us` 41 (60 µs) et 65 (80 µs)

- Témoin TX (`qdma.delay_irq`, pas 20 µs) : cap41 → TX PTIME 20/40/60 µs (max 60) ;
  cap65 → 20/40/80 µs (max 80) ; 84 échantillons par cap, 2 tirs chacune.
- Tirs (2/bras, lien 1000 Mb/s) :
  - cap41 (60 µs) : #1 C/DL C +87,9 (828,4) / UL B +48,3 (392,9) / BI C +61,7 ;
    #2 B/DL B +36,3 (733,0) / UL A +24,1 (418,1) / BI C +99,7.
  - cap65 (80 µs) : #1 C/DL B +36,0 (731,1) / UL C +73,0 (409,4) / BI C +107,7 ;
    #2 C/DL C +76,3 (734,2) / UL B +45,3 (363,2) / BI B +40,9.
- Comparaison n=2 : cap25 (40 µs) restait le meilleur DL (méd +4,8 ms, grades A/B), cap41/65
  débit UL un peu plus haut mais DL/BI dégradés ; aucune tendance nette vu la variance.
  → live remis à `tx_dim_max_us=25` (conforme `rc.local`). Fichiers `~/lq-txcap41-*`,
  `~/lq-txcap65-*` + `~/lq-txcap{41,65}-witness-*.log`.

## 25/12/2026 — revalidation WAN A/B/C (18 tirs entrelacés, 6/bras, banc durci)

- Bras : A `550Mbit/rtt20` (référence), B `550Mbit/rtt10`, C `850Mbit/rtt20` ;
  `tx_dim_max_us=25`, coalescing adaptatif, 18/18 tirs lien 1000 Mb/s pré/post.
  Fichiers `~/lq-reval-wan-{01..18}-*-20261225.txt` (+ `.meta`).
- Résultats (médiane [min–max]) :
  - A (550/20) : grades A×2/B×3/C×1 ; DL 19,0 ms [7,2–91,0] 720 Mbps ; UL 30,7 ms [14,2–55,4]
    378 Mbps ; BI 97,2 ms [54,6–264,9].
  - B (550/10) : grades A×2/B×3/C×1 ; DL 28,0 ms [13,2–43,0] 706 Mbps ; UL 34,7 ms [27,6–69,5]
    395 Mbps ; BI 86,9 ms [23,4–235,9].
  - C (850/20) : grades C×2/D×3/F×1 ; DL 26,6 ms [2,0–78,1] 694 Mbps ; UL **210,2 ms
    [173,8–401,0]** 489 Mbps ; BI 299,0 ms [59,3–341,0].
- Conclusion : 850 Mbit rejeté (latence upload catastrophique, +~4-7×, malgré +110 Mbps) ;
  550/20 et 550/10 indistinguables sur 6 tirs (mêmes grades, écarts DL/UL dans la variance) →
  **550 Mbit + rtt 20ms conservé** (déjà live et persisté UCI). Live vérifié après campagne :
  550Mbit/20ms, `tx_dim_max_us=25`, `rc.local` md5 `1792dfae…`.

## 25/12/2026 — piste P6 eth0/q6 : variables restantes (2 tirs chacune)

- Référence q6 950Mbit/rtt10/memlimit32/split-gso (contrôle cake_mq, 19:45-19:47) :
  #1 A DL A +8,8 721,6 / UL A +20,1 416,3 / BI C +127,1 ; #2 A DL A +20,9 729,6 /
  UL A +17,5 431,9 / BI D +274,2.
- q6 980Mbit (21:06-21:08) : #1 B DL A +9,7 752,4 / UL B +51,1 364,4 / BI C +127,7 ;
  #2 B DL B +48,2 678,7 / UL B +30,1 362,7 / BI C +94,9 ; drops +39 297. Rejeté, retour 950.
- q6 memlimit 8Mb (21:18-21:20) : #1 B DL A +6,6 735,2 / UL B +38,5 381,9 / BI B +34,6 ;
  #2 B DL A+ +4,8 725,6 / UL B +48,2 363,2 / BI C +101,6 ; drops +116 268. Pas de gain net.
- q6 rtt 5ms (memlimit 32, 21:21-21:23) : #1 B DL A +6,1 701,7 / UL B +33,9 362,9 / BI B +56,3 ;
  #2 A DL A+ +3,9 690,2 / UL A +23,2 427,9 / BI C +63,7 ; drops ~4,7 % ; débit DL en baisse.
- q6 no-split-gso (21:24-21:26) : #1 B DL A+ +2,5 651,4 / UL B +38,4 363,1 / BI D +237,9 ;
  #2 B DL A+ +4,2 637,5 / UL B +53,6 393,3 / BI C +75,9 ; débit DL -10 %.
- COBALT : pas de variable UCI dédiée dans `qdma-lan-shaping` (rtt/memlimit couvrent les
  paramètres exposés ; `besteffort dual-dsthost` est codé en dur). Variables UCI q6 épuisées :
  **aucun réglage ne bat la référence 950Mbit/rtt10/memlimit32/split-gso** → tout restauré
  (UCI supprimée des overrides, reload). Backup `~/retrait-q6-vars-20261225/`.

## 25/12/2026 — q6/eth0 : options codees en dur (besteffort, dual-dsthost)

- Script live `/etc/init.d/qdma-lan-shaping` etendu (backup `~/retrait-q6-hardcoded-20261225/qdma-lan-shaping.avant`) :
  options UCI optionnelles `lan_cake_diffserv` (defaut besteffort) et `lan_cake_flow_isolation`
  (defaut dual-dsthost) ; defauts inchanges.
- diffserv4 (dual-dsthost, 21:30-21:32) : #1 A DL A +6,2 733,1 / UL A +29,3 363,1 / BI B +51,1 ;
  #2 B DL A +6,9 722,5 / UL B +51,6 363,0 / BI C +63,9 ; UL ~363 Mbps vs ~415 baseline (baisse).
- triple-isolate (besteffort, 21:32-21:34) : #1 A DL A +25,6 759,2 / UL A +17,5 413,3 / BI C +101,2 ;
  #2 A DL A +11,8 733,6 / UL A +22,5 414,9 / BI D +265,1 ; equivalent baseline (pas de gain net).
- Conclusion : conserver **besteffort + dual-dsthost** (defauts) ; aucun gain des variables codees
  en dur. Options UCI supprimees apres test, reload, baseline verifiee (950Mbit/rtt10/split-gso/
  memlimit32). Resultats `~/lq-audit-q6-{ds4,triple}-{1,2}-20261225.txt`.

## 25/12/2026 — confirmation référence cake_mq / q6 950 (2 tirs)
- Lien PC retombé à 100 Mb/s au 1er essai (tirs refusés par le banc), câble rebranché -> 1000 Mb/s.
- #1 21:38 : A ; DL A+ +4,0 715,8 / UL A +17,0 432,0 / BI D +276,6.
- #2 21:39 : A ; DL A +10,5 725,8 / UL A +16,6 424,4 / BI C +196,8.
- Référence confirmée : DL A/A+ ~716-726 Mbps, UL A ~424-432 Mbps, BI C/D.
  Fichiers `~/lq-ref-confirm-{1,2}-20261225.txt`.

## 25/12/2026 — axe Politique de files : wash / ECN in-out / DSCP (2 tirs chacun)

- Contexte : PC filaire = **192.168.8.219**, alors que `qosmark` cible `.230`/`.231` -> le trafic
  de test n'est **pas marque DSCP** par `qosmark` (qosmark/dscp_learn/dscp_restore non exerces) ;
  a signaler comme drift de config.
- `wash=1` (equivalent squash DSCP egress, 21:54-21:56) : #1 A DL A+ +4,4 730,7 / UL A +28,0
  364,5 / BI C +111,3 ; #2 B DL A+ +3,0 735,5 / UL B +40,7 363,7 / BI C +120,5 ; UL ~364 vs
  ~428 baseline -> **rejete**, retour `wash=0`.
- `ecn_egress=clear` (21:57-21:59) : #1 A DL A +9,1 738,9 / UL A +24,8 426,4 / BI A +17,1 ;
  #2 A DL A +6,3 731,7 / UL A +9,4 441,8 / BI D +200,4 ; deux A/A, BI mixte -> **piste a
  revalider**, pas de conclusion n=2.
- `ecn_ingress=clear` (22:00-22:02) : #1 A DL A+ +3,0 719,9 / UL A +21,3 415,5 / BI B +44,8 ;
  #2 A DL A +9,3 736,3 / UL A +14,9 431,9 / BI C +173,5 ; deux A/A, equivalent/legerement
  meilleur BI -> **piste a revalider**, pas de conclusion n=2. Filtres pref1/2 ingress posent
  pedit+pass (bypass mirred selectif) ; internet OK, restauré keep.
- Etat final : wash=0, ecn_egress/ingress=keep, filtres pref1/2 absents, eth1 cake_mq 550/rtt20,
  q6 950/besteffort/dual-dsthost. Resultats `~/lq-audit-{wash1,ecneg-clear,ecnig-clear}-*`.

## 25/12/2026 — qosmark : base globale LAN `device any` (protect=0)

- Ajout en tête de `/etc/config/qosmark` (avant les règles .230/.231) :
  `base_lan` enabled=1, name 'LAN global (base CS0, any)', device=any, protocol=any,
  priority=normal, protect=0. Generation nft : `meta nfproto ipv4 ip dscp set cs0` et
  `meta nfproto ipv6 ip6 dscp set cs0` (pas de ct mark).
- `qosmark.sh check` rc 0 ; `/etc/init.d/qosmark restart` -> table inet qosmark appliquee
  (18 regles) ; `qosmark status`/`nft` confirment la base en tete ; ping PC OK.
- Anciennes regles base_230/base_231 conservent protect=1 (sans effet avec ctmark=252) ;
  regles de service .230/.231 inchangees (a migrer/retirer plus tard).
- Backup : `~/retrait-qosmark-lan-20261225/qosmark.avant` (+ qosmark.nouveau).
  Rollback : restaurer qosmark.avant + `/etc/init.d/qosmark restart`.

## 25/12/2026 — diagnostic shaper upload (monitor CPU/qdisc, 2 tirs/bras)
- Base 550Mbit : #1 B DL A+ 719,4 / UL B +39,1 364,4 / BI C +69,6 ; #2 A DL A 737,3 /
  UL A +16,2 412,4 / BI D +233,9.
- Cap 350Mbit : #1 A DL A 720,7 / UL A+ +0,0 243,0 / BI B +59,5 ; #2 A DL A+ 721,0 /
  UL A +18,8 242,9 / BI C +63,9 ; retour 550 verifie.
- Monitoring 2s (40 ech.) : CPU max par coeur 46-48 % (base) / 45-46 % (350), moy 15-21 % :
  pas de saturation CPU. eth1 root : overlimits ~1,33-1,38M et drops ~75-79k/79s a 550 ;
  ~0,95M overlimits / ~74-84k drops a 350 ; le shaper mord des le debut de la phase upload
  (t~43s du tir) ; q6 eth0 drops/overlimits pendant la phase download (t~20-35s).
- Lecture : a 550 le shaper est actif mais le debit utilisable (~365-430) reste sous le cap,
  pics 200-300 ms surtout en bidirectionnel (BI D +234) ; a 350 la latence upload tombe A+/A et
  BI C/B mais debit 243 ; pas de saturation CPU sans IFB.
- Volet IFB : reactivation temporaire de cake_ingress bloquee par l'auto-mode (script abandonne)
  -> pas de mesure CPU avec ifb4wan actif ; donnees anterieures : ingress unlimited/1000 ->
  upload C/B ou A/B et BI degrade. Logs `~/retrait-diag-shaper-20261225/mon-*.log`.

## 25/12/2026 — diagnostic IFB + upload avec cake_ingress corrige (2 tirs, CPU/qdisc)
- Activation temporaire du cake_ingress corrige (ingress keyword, marqueur, numtxqueues1,
  teardown sur) ; restauration cake_mq verifiee ensuite (pas d'ifb4wan, pref40 0, ping ok).
- #1 : B DL A +5,5 729,3 / UL B +30,5 363,1 / BI C +68,7 ; #2 : A DL A +6,0 734,5 /
  UL A +25,1 400,8 / BI A +16,3.
- Monitoring 2s : CPU max par coeur 50,7-55,5 % (moy ~20-30 %), pas de saturation ;
  ifb4wan total drops 217/281, overlimits 0 (cake 100Gbit) ; eth1 overlimits ~1,28-1,45M,
  drops 80-92k ; q6 drops 22-34k. Pas de degradation systemique de l'upload avec IFB actif
  dans cet etat corrige ; les episodes catastrophiques anterieurs venaient de l'ancien etat
  IFB (cake egress sans `ingress`, mono/multi-file) et/ou de la variance/upstream, pas d'un
  CPU sature ici.
- Logs : `~/retrait-diag-shaper-20261225/mon-ifb-{1,2}.log` ; resultats `~/lq-diag-ifb-{1,2}-20261225.txt`.

## 25/12/2026 — cap upload 350Mbit maintenu, 2 tirs
- #1 22:31 : C DL C +71,5 830,3 / UL A +14,5 288,3 / BI F +426,3.
- #2 22:32 : A DL A +16,5 728,9 / UL A+ +2,7 230,8 / BI C +110,9.
- Cap 350 laisse actif (bandwidth=350Mbit) ; upload A/A+ et latence basse, debit 231-288 Mbps,
  BI variable (F/C), DL variable (C/A). Backup `~/retrait-bw350-20261225/qos-mt6000.avant` ;
  rollback 550 `uci set ... bandwidth='550Mbit'` + reload.

## 25/12/2026 — upload : 3 approches AQM (2 tirs chacune, cap routeur 350Mbit)
- Baseline cap 350 (lq-cap350-{1,2}) : #1 C DL C +71,5 830,3 / UL A +14,5 288,3 / BI F +426,3 ;
  #2 A DL A +16,5 728,9 / UL A+ +2,7 230,8 / BI C +110,9.
- Option 1 — AQM sur cake_mq eth1 existant, memlimit 8mb : #1 A DL A+ +4,9 734,3 /
  UL A +8,9 274,5 / BI B +41,3 ; #2 A DL A +24,3 715,1 / UL A+ +0,0 243,0 / BI C +117,8.
  Memlimit retabli 32mb. Piste (BI/DL meilleurs sur 2 tirs, upload A/A+), n=2.
- Option 3 — cake PC enx 300Mbit (routeur 350) : #1 C DL C +88,9 791,4 / UL A +14,9 216,4 /
  BI C +138,6 ; #2 A DL A +11,1 717,0 / UL A+ +2,9 212,6 / BI A +16,8 ; PC restaure 800Mbit.
  Upload A/A+ mais 213-216 Mbps ; pas mieux que l'option 1.
- Option 2 (IFB sur upload) : non executee — un mirred ingress sur le port DSA/LAN pour
  rediriger l'upload vers un IFB risque de casser la connectivite LAN/SSH et n'est pas
  supporte sans validation dediee.
- Resultats `~/lq-aqm-up-mem8-*`, `~/lq-aqm-pc300-*` ; backup `~/retrait-aqm-upload-20261225/`.

## 25/12/2026 — revalidation memlimit 8mb upload (2 tirs de plus)
- #1 23:00 : A DL A +21,0 740,9 / UL A +9,2 280,8 / BI B +49,7.
- #2 23:02 : A DL A+ +9,9 739,8 / UL A+ +0,0 233,0 / BI B +51,1.
- 4 tirs memlimit 8mb (cap 350) : overall A x4 (vs baseline cap350 C/A et BI F/C) ; upload A/A+
  (233-281 Mbps), DL A/A+ (715-741), BI B/B/C (41-118 ms). Memlimit 8mb laisse actif sur eth1 ;
  backup `~/retrait-aqm-upload-20261225/qos-mt6000.avant-revalidation` ; rollback 32mb.

## 25/12/2026 — Option 2 : deuxième IFB sur l'upload (lan5 ingress -> ifb4up) avec rollback
- Montage temporaire (watchdog 110s) : `ifb4up` 1 file, `cake 350Mbit diffserv4 dual-srchost
  nat nowash ingress ack-filter split-gso rtt 20ms overhead 18 mpu 64 memlimit 8Mb`, filtre
  `lan5 ingress prio 50 matchall mirred redirect ifb4up` (avant `bridger_input` bpf pref 47872).
- #1 : A DL A +9,5 725,5 / UL A+ +3,1 242,9 / BI C +101,1 ; #2 : A DL A +7,4 722,1 /
  UL A+ +0,0 242,9 / BI C +136,3. ifb4up drops 1049/2353, overlimits 441k/884k ; eth1
  overlimits 8,0-9,2M ; débit upload bloqué à 243 Mbps, BI C/C.
- Teardown vérifié : ifb4up supprimé, pref 50 0, eth1 cake_mq 350Mbit memlimit 8Mb, ping OK.
- Conclusion : aucun gain vs Option 1 (memlimit 8mb sans IFB : 4 tirs A×4, UL A/A+ 233-281,
  BI B/B/C) ; superposition de shapers + coût mirred + `tc_skip_classify` qui court-circuite
  `bridger_input` sur lan5 -> rejeté, Option 1 conservée.

## 25/12/2026 — Option 1 (memlimit 8mb) avec cap upload 600Mbit
- #1 23:09 : A DL A +12,8 737,7 / UL A +27,7 393,3 / BI B +30,1.
- #2 23:11 : A DL A +18,3 736,9 / UL A +26,3 393,1 / BI B +48,1.
- Cap 600 + memlimit 8mb laisse actif : overall A×2, upload A ~393 Mbps, BI B/B ; vs 350 :
  upload +~120 Mbps, BI B/B au lieu de B/C, upload latence A (+26-28 vs +0-9) ; DL stable A.
- Backup `~/retrait-bw600-20261225/qos-mt6000.avant` ; rollback 350 (`bandwidth='350Mbit'`) ou 550.

## 25/12/2026 — cap upload 700Mbit + memlimit 8mb : rejete
- #1 23:45 : D DL A +5,9 736,8 / UL D +204,3 500,3 / BI C +70,7.
- #2 23:46 : C DL A+ +2,9 722,2 / UL C +146,7 531,8 / BI D +225,5.
- 700 Mbit depasse le goulot amont : upload 500-532 Mbps mais latence D/C (147-204 ms) et BI C/D.
  Retour 600Mbit + memlimit 8mb (meilleur compromis : A/A, UL A 393, BI B/B).
  Backup `~/retrait-bw700-20261225/qos-mt6000.avant` ; resultats `~/lq-cap700-mem8-{1,2}`.

## 25/12/2026 — cap upload 650Mbit + memlimit 8mb : rejete vs 600
- #1 23:54 : B DL A+ +3,3 721,4 / UL B +59,7 455,4 / BI C +142,7.
- #2 23:55 : C DL A +6,1 739,1 / UL C +87,9 490,7 / BI C +129,4.
- 650 depasse deja le compromis : upload 455-491 Mbps mais latence B/C (+60/+88) et BI C/C,
  contre 600 : A/A, upload A +26-28 393 Mbps, BI B/B. Retour 600Mbit + memlimit 8mb.
  Backup `~/retrait-bw650-20261225/qos-mt6000.avant` ; resultats `~/lq-cap650-mem8-{1,2}`.

## 26/12/2026 00:06 — rapport LibreQoS utilisateur (cap 600 + memlimit 8mb)
- Fichier `~/Téléchargements/bufferbloat-test-report-2026-12-25T23-09-26.json` (IPv6, Paris) :
  global B ; DL A +5,8 ms 672,9 Mbps ; UL B +55,6 ms 414,3 Mbps ; BI D +329,8 ms.
- Compare a nos 2 tirs cap600/mem8 (A/A : DL A 737 +12,8/+18,3 ; UL A 393 +26,3/+27,7 ;
  BI B +30,1/+48,1) : meme config mais upload plus haut (414) et BI catastrophique (D +330).
  Confirme que 600+memlimit8 n'est pas stable en bidirectionnel et que la variance reste
  dominante ; 600 n'est pas un plancher sur (piste 550/500 + memlimit 8mb a tester).

## 26/12/2026 — audit Freebox / réseau Free (cap 600 + memlimit 8mb)
- Chemin : routeur WAN eth1 192.168.1.21/24, MTU 1600 -> Freebox 192.168.1.254 (double NAT) ->
  Free (traceroute hop3 194.149.174.114, hop4 212.27.35.0 ~2 ms) -> 1.1.1.1 (~3 ms).
  Base repos : Freebox 0,48 ms ; 1.1.1.1 3,29 ms ; IPv6 CF 3,05 ms. eth1 : 1 erreur checksum RX,
  0 overflow, 7 drops TX depuis le boot.
- 2 tirs avec ping monitor 1 s (routeur -> Freebox / 1.1.1.1 / IPv6 CF) :
  #1 B DL A+ 724,2 +2,9 / UL B 393,3 +46,5 / BI D +257,8 ;
  #2 A DL A 712,5 +5,9 / UL A 363,8 +20,6 / BI C +69,9.
  Ping Freebox 0,5 ms med (max 1,4), 1.1.1.1 3,1 ms med (max 4,0), IPv6 2,9 ms med : aucun pic
  (les flux ICMP sont isoles/priorises par cake et Freebox).
- Stats cake actif 800d:d : `pk_delay` BE max observe 3,16 ms, `av_delay` 2,84 ms, backlog 0,
  drops 664k, overlimits 23,6M ; memoire 5,5 Mo / 8 Mo : la file du routeur reste ~3 ms alors
  que LibreQoS mesure +46 ms en upload et +258 ms en bidir -> **la latence hors routeur (Freebox
  et/ou reseau Free en amont)**, pas la qdisc du routeur a cap 600.
- Limite : pas d'acces admin Freebox/Free dans cet audit (ni qdisc/CPU Freebox ni buffer
  OLT/BRAS lisibles) ; les sondes ICMP ne voient pas la file TCP amont. Pistes : tester cap
  550/500 + memlimit 8mb (faire coincider le goulot avec cake), verifier mode Freebox (double NAT
  / bridge) et options QoS/gestion de trafic cote Freebox ; l'upload Free reel ~400-500 Mbps.

## 26/12/2026 — audit Freebox v8 : TCP local Freebox vs TCP externe sous charge
- Freebox identifiee : Freebox v8 (r1), fbxgw8-r1, Freebox OS API 16.1, 192.168.1.254.
- 2 tirs (cap 600 + memlimit 8mb) avec sondes TCP toutes les ~1s depuis le routeur :
  curl HTTP local Freebox `/api_version` (time_connect/time_total) et curl HTTPS 1.1.1.1
  (time_connect/time_total).
  - #1 : B DL A +13,0 746,9 / UL B +30,1 408,1 / BI C +75,3 ; #2 : B DL A +19,0 761,6 /
    UL B +37,6 466,5 / BI D +281,1.
  - Freebox local : med 4,0 ms, max 5,1 / 6,4 ms, connect 0,7 ms -> aucun pic.
  - Externe TCP : connect 3,4 ms stable, total med 75/78 ms, max **105 / 295 ms** (pics
    pendant la charge, tir2); upstream path sature.
- Conclusion : Freebox (CPU/OS/route locale) reste reactive ; la file se forme sur la chaine
  WAN **apres la Freebox / dans le reseau Free** (ou file de sortie WAN Freebox), pas dans
  le routeur cake (~3 ms) ni dans la Freebox locale. Limite : impossible de separer file WAN
  Freebox vs OLT/BRAS Free sans acces Freebox/Free ; prochaine piste cap 550/500 + memlimit8.

## 26/12/2026 — 2 tirs Wi-Fi IPv6 (PC wlp0s12f0, 192.168.8.230, cap 600 memlimit 8mb)
- `lq-test.sh` etendu pour accepter une interface Wi-Fi connectee (backup `~/retrait-lq-wifi-20261226/`).
- #1 00:50 : B DL B +35,9 829,7 / UL B +43,2 303,8 / BI C +61,7.
- #2 00:52 : B DL B +44,0 732,6 / UL B +43,9 315,0 / BI B +48,7.
- Wi-Fi n'est pas epargne : upload B ~+43 ms (mais 304-315 Mbps vs 393-466 filaire), BI B/C +49-62
  (vs C/D +70-281 filaire), DL B +36-44. Le phenomene existe aussi en Wi-Fi, attenue avec un
  debit upload plus bas ; coherent avec un seuil/rafale, pas avec une immunite Wi-Fi.

## 26/12/2026 — filaire cap 400Mbit + memlimit 8mb (upload apparié au Wi-Fi ~304)
- #1 01:09 : A DL A +5,6 728,3 / UL A +10,9 330,7 / BI D +217,1.
- #2 01:10 : A DL A +28,2 758,4 / UL A +5,8 314,1 / BI D +281,1.
- Upload A ~314-331 Mbps (meme ordre que Wi-Fi 304) : latence upload A comme en Wi-Fi
  -> la latence upload seule suit le debit/cap, pas un defaut du chemin filaire.
- En revanche BI reste D/D (+217/+281) en filaire a cap 400, alors que Wi-Fi utilisateur A +22
  (et mes 2 tirs Wi-Fi B/C +49/+62) ; download 728-758 plus haut que Wi-Fi utilisateur 616.
  Cap 400 laisse actif ; backup `~/retrait-bw400-20261226/qos-mt6000.avant`.

## 26/12/2026 01:15 — rapport LibreQoS utilisateur filaire cap 400 + memlimit 8mb
- Fichier `~/Téléchargements/bufferbloat-test-report-2026-12-26T00-16-46.json` :
  total B ; DL B +41,2 717,9 Mbps ; UL A+ +4,9 314,0 Mbps ; BI B +57,4 ; hostMix tier1 gate 745,4.
- Confirme a debit apparié (~314 Mbps) : upload A+ comme Wi-Fi (304 A) -> upload regle par cap.
- Reste : download filaire B +41,2 vs Wi-Fi utilisateur A +9,5, et BI B +57 vs Wi-Fi A +22 ;
  piste download filaire : q6 eth0 cake 950 memlimit 32Mb / DSA, ou absence de shaping ingress PC
  filaire (PC Wi-Fi a ifb4wlp ingress 1G). Mes 2 tirs lq-test au meme moment : DL A, BI D (harnais
  different du navigateur). Prochain test cible : q6 memlimit 8Mb (deja vu DL A+/A +4,8/+6,6
  lors du test q6 mem8 a cap350) a cap 400.

## 26/12/2026 — PC filaire cake dual-srchost : rapport utilisateur
- `bufferbloat-test-report-2026-12-26T00-23-49.json` (01:21 Paris, cap 400 + memlimit 8mb) :
  total A ; DL A +9,3 613,0 ; UL A +7,6 323,7 ; BI C +80,2 ; duree 116 s, gate 609,3.
- Avant (triple-isolate, 01:15) : total B ; DL B +41,2 717,9 ; UL A+ +4,9 314,0 ; BI B +57,4.
- DL nettement meilleur (A vs B), UL stable, BI C vs B ; un seul rapport, conditions/debit DL
  differents (613 vs 718, 116 s vs 80 s) -> a confirmer par 1-2 rapports supplementaires.

## 26/12/2026 — filaire cap 400 + PC dual-srchost : 2 tirs lq-test
- #3 01:24 : A DL A +12,5 741,9 / UL A+ +2,0 242,6 / BI B +57,5.
- #4 01:26 : A DL A +8,3 709,2 / UL A +17,4 273,1 / BI A +7,4.
- Avant dual-srchost (memes cap400/mem8) : BI D/D (+217/+281), UL ~314-331 ;
  avec dual-srchost : BI B/A (+57/+7), UL 243-273, DL A/A. 2 tirs contre 2, variance possible,
  mais coherent avec le rapport utilisateur (global A).

## 26/12/2026 01:30 — rapport utilisateur (PC actuellement filaire, enx)
- `bufferbloat-test-report-2026-12-26T00-32-04.json` : total A ; DL A +10,3 621,3 ;
  UL A+ +4,0 279,3 ; BI C +62,1 ; duree 68 s.
- PC en filaire (enx default, wlp DOWN) : ifb4wlp dual-dsthost n'est pas exerce ; rapport
  reflete cap400 + memlimit 8mb + cake PC filaire dual-srchost.
- Reproductibilite : 2 rapports filaire dual-srchost (01:21 et 01:30) : A/A (DL A ~613-621
  +9-10, UL A/A+ 279-324 +4-8, BI C +62-80) -> stable.

## 26/12/2026 01:38 — rapport Wi-Fi PC (wlp dual-srchost + ifb dual-dsthost)
- `bufferbloat-test-report-2026-12-26T00-39-25.json` (PC Wi-Fi) : total A ; DL A +18,9 640,8 ;
  UL A +23,6 242,2 ; BI B +56,6 ; duree 70 s.
- Avant (Wi-Fi 00:56, PC triple-isolate/ifb) : A/A/A/A ; DL A +9,5 616,1 ; UL A +26,1 304,0 ;
  BI A +22,4. Apres changement : DL +18,9, UL 242 (baisse), BI B +56,6 -> un seul rapport,
  a confirmer ; les 2 reglages PC Wi-Fi (root dual-srchost + ifb dual-dsthost) sont actifs.

## 26/12/2026 — Wi-Fi dual-srchost/dsthost : 2 tirs lq-test
- #1 01:40 : B DL B +47,2 669,4 / UL A +18,3 304,2 / BI B +39,3.
- #2 01:41 : B DL B +39,2 851,2 / UL B +45,5 242,9 / BI B +56,4.
- Avant changements PC (Wi-Fi, triple-isolate) : B DL B +35,9 829,7 / UL B +43,2 303,8 /
  BI C +61,7 ; #2 B DL B +44,0 732,6 / UL B +43,9 315,0 / BI B +48,7.
- Aucun gain net des reglages PC Wi-Fi (DL B/B, UL A/B, BI B/B) ; coherent avec le rapport
  navigateur A/A/A/B a 242/304. Resultats `~/lq-wifi-dualsrc-{1,2}-20261226.txt`.

## 26/12/2026 — Wi-Fi PC triple-isolate explicite (root + ifb) : 2 tirs propres
- Remarque : `tc qdisc replace` sans mot-cle de flow isolation a conserve dual-dsthost sur ifb4wlp
  lors du 1er essai de restauration ; script rendu explicite `triple-isolate` sur wlp root ET
  ifb4wlp, service redemarre, verifie sur les 2 qdiscs. Les tirs 01:44/01:45 (ifb encore
  dual-dsthost) sont ecartes.
- #1 01:47 : A DL A +9,1 737,4 / UL A +28,3 294,3 / BI B +42,7.
- #2 01:48 : B DL A +24,4 683,5 / UL B +33,3 181,9 / BI A +23,9.
- Resultats `~/lq-wifi-triple-clean-{1,2}-20261226.txt`. Variance upload forte (294 vs 182),
  DL A/A, BI B/A.

## 26/12/2026 — Wi-Fi PC triple-isolate, cap routeur 600 + memlimit 8mb
- #1 02:01 : C DL A +19,2 779,9 / UL C +74,8 363,0 / BI B +32,4.
- #2 02:03 : B DL B +44,0 716,6 / UL B +39,7 343,4 / BI B +45,5.
- vs cap 400 (Wi-Fi triple-isolate) : upload 182-294 A/B vs 343-363 B/C ; BI B/B stable ;
  DL A/B. Cap 600 laisse actif ; backup `~/retrait-bw600-wifi-20261226/qos-mt6000.avant`.

## 26/12/2026 — cap upload 500Mbit (sans tir)
- `bandwidth='500Mbit'`, `memlimit='8mb'`, reload OK. Backup `~/retrait-bw500-20261226/qos-mt6000.avant` ;
  rollback 600/400 par uci.

## 26/12/2026 — unlimited refuse par tc cake -> 10000Mbit
- UCI bandwidth=unlimited : reload echec `tc qdisc replace : Illegal "bandwidth"` (cake refuse
  unlimited), ancien qdisc 400Mbit conserve. Remplace par bandwidth='10000Mbit' (memlimit=8mb),
  reload OK, qdisc eth1 10000Mbit. Backup `~/retrait-bw10000-20261226/qos-mt6000.avant`.

## 26/12/2026 — filaire cap 10000Mbit (10Gbit) + memlimit 8mb : 2 tirs
- #1 03:00 : D DL A +17,2 690,5 / UL D +399,4 478,2 / BI C +170,6.
- #2 03:02 : B DL A +9,6 697,5 / UL B +47,0 439,8 / BI B +59,4.
- Sans cap routeur effectif (10Gbit), l'upload monte a 440-478 Mbps et la latence explose (D/B,
  +399/+47) -> confirme que le cap est necessaire ; BI C/B. Resultats `~/lq-wired-10g-{1,2}`.

## 26/12/2026 — plafond upload sans cap routeur (10Gbit)
- 2 tirs filaire IPv6, latence ignoree : upload **467,4** puis **498,3 Mbps** (LibreQoS).
- Max observe dans tous les tests : 531,8 Mbps (cap 700) ; PC cake enx 800Mbit non limitant,
  lien 1000, routeur 10Gbit. Resultats `~/lq-upload-max-{1,2}-20261226.txt`.

## 26/12/2026 — plafond upload reel (PC cake enx retire temporairement, routeur 10Gbit)
- speedtest (Ookla CLI) : 875,1 / 878,2 Mbps upload (download 841/828 ; serveurs Free Vitry/Scaleway Paris).
- speedtest-go : 106,1 / 103,7 Mo/s = ~849 / ~830 Mbps upload (download 815/747 ; Meudon/Vitry).
- librespeed-cli --ipv6 : 732,3 / 423,6 Mbps (Frankfurt/London Clouvider) ; --ipv4 : 657,4 / 682,0 Mbps
  (London Clouvider ; download bas ~285-319, serveur).
- Restauration : cake PC enx remis (800Mbit dual-srchost) ; routeur 10Gbit inchange.
- Conclusion : le plafond upload reel est ~875-880 Mbps (proche des 900 annonces), pas 498 ;
  les ~500 Mbps de LibreQoS etaient le plafond de son upload multi-endpoints, pas la ligne.
  80-90% de 878 = ~700-790 Mbps ; les plafonds 350-600 etaient donc tres conservateurs
  (mais la latence LibreQoS aux caps eleves reste a re-expliquer). Resultats `~/retrait-upload-ceiling-20261226/`.

## 26/12/2026 — upload Cloudflare direct (curl POST /__up, 256 Mo, PC cake enx retire)
- IPv6 : 96,8 Mo/s = 774,6 Mbps ; 104,6 Mo/s = 836,9 Mbps.
- IPv4 : 98,4 Mo/s = 786,8 Mbps ; 82,6 Mo/s = 660,8 Mbps.
- Cloudflare direct atteint 661-837 Mbps -> pas de plafond peering Free<->Cloudflare a 500 ;
  les ~500 Mbps de LibreQoS viennent de son test upload (requetes cf-upload multiples/aborts),
  pas de la ligne ni de Cloudflare. PC cake restaure (800Mbit), routeur 10Gbit.

## 26/12/2026 — cap upload 790Mbit (90% du plafond 878,2 Mbps)
- Plus haut plafond mesure : 878,2 Mbps (speedtest). 80% = 702,6 ; 85% = 746,5 ; 90% = 790,4.
- Cap choisi : **790Mbit** (90%), memlimit 8mb, reload OK. Backup `~/retrait-bw790-20261226/qos-mt6000.avant` ;
  rollback 400/600/10Gbit par uci.

## 26/12/2026 — filaire cap 790Mbit (90% de 878) : 2 tirs
- #1 03:59 : F DL A +12,5 672,1 / UL F +598,6 454,6 / BI F +483,4.
- #2 04:00 : C DL A+ +3,1 661,0 / UL C +164,6 495,5 / BI D +326,8.
- Upload 455-496 Mbps (chemin LibreQoS/Cloudflare ~500) mais latence F/C catastrophique :
  le cap 790 n'est pas le goulot du test ; le 80-90% de la ligne (878) ne protege pas le
  chemin LibreQoS. Cap 790 laisse actif (a remettre 400/450).

## 26/12/2026 — Waveform bufferbloat (filaire, cap 790 + memlimit 8mb, PC dual-srchost)
- Grade A ; unloaded 4 ms (med 3.7) ; Download Active **+2 ms** (med 4.1, 95e 19.7, max 33.8,
  jitter 3) ; Upload Active **+11 ms** (med 13.1, 95e 25.3, max 51.4, jitter 4.6) ;
  Speed 725.5 down / 414.1 up Mbps ; test-id 73299f29-def0-4741-ac2b-0042c5cdbc7c.

## 26/12/2026 — Waveform filaire x2 (cap 790, memlimit 8mb, PC cake 790)
- #1 grade A : unloaded 4 ms ; DL Active +0 ms (med 3.9, 95e 6.1, max 7.6) ;
  UL Active +11 ms (med 13.8, 95e 19.2, max 143.2, jitter 4.8) ; 783.7 down / 459.3 up ;
  test-id 3ba9371e-e023-40fa-b247-4af5c09bf37a.
- #2 grade A : unloaded 4 ms ; DL Active +0 ms (med 4.0, 95e 5.9, max 8.0) ;
  UL Active +10 ms (med 13.8, 95e 20.8, max 36.2, jitter 3) ; 778.9 down / 472.8 up ;
  test-id 13fae95c-49d6-431a-858c-5f8bc9c6517f.

## 26/12/2026 — Waveform Wi-Fi x2 (cap 790, memlimit 8mb, PC Wi-Fi 790 triple-isolate)
- #1 grade A : unloaded 10 ms (med 4.5, 95e 60.3, jitter 10.3) ; DL Active +9 ms (med 7.1,
  95e 98.5, max 135.5, jitter 19.8) ; UL Active +20 ms (med 15.3, 95e 117.4, max 182.1,
  jitter 24.8) ; 623.2 down / 434.5 up ; test-id dff57a4f-6ebe-4851-8b73-9e9eadfa76ae.
- #2 grade A : unloaded 8 ms (med 4.1, 95e 26.3) ; DL Active +7 ms (med 7.3, 95e 79.4,
  max 129.1, jitter 13.2) ; UL Active +12 ms (med 11.8, 95e 56.6, max 122.9, jitter 13.4) ;
  680.2 down / 432.9 up ; test-id 002bc705-12aa-469d-ad64-e238aa165bbf.

## 26-28/12/2026 — extension Web Worker LibreQoS, cakes PC, Waveform/LibreQoS, IPv6 relay

### Artefact de mesure LibreQoS (navigateur) vs CLI
- L'UI web LibreQoS mesure la latence par **WebSocket** avec `performance.now()` côté page (handler `ws.onmessage` sur le thread principal) : les longtasks JS (flux download/upload + graphes) gonflent le RTT → pics 470-847 ms en bidirectionnel, alors que le CLI natif est symétrique (~470/480 Mbit/s) et l'ICMP stable (p95 13-17 ms).
- Extension Chrome `~/lq-override-extension` : adaptateur `WebSocketPingAdapter` avec WebSocket + calcul RTT dans un Web Worker (`inject.js`), `ping()`/4 streams planifiés dans le worker, `disconnect()` résout proprement les lots en vol. Durcie 27/12 : `inject.js` top-level en MAIN (class/const lexicales globales) pour que l'ancien script ne masque plus la classe si la règle DNR ne bloque pas ; `bidir-streams.js` (égalisation 4/4) testé et retiré (n'a pas corrigé l'asymétrie).
- Vérifié : avec worker, bidirectionnel C +92,4 ms → A +10-20 ms (p95 15-21) ; la cadence de la boucle `setInterval` de la page reste sur le thread principal (peut espacer les échantillons, pas fausser le RTT).
- Waveform n'a pas cet artefact : sondes **HTTP + Resource Timing** (`responseStart − requestStart`, horodatées par la pile réseau), pas de `performance.now()` autour d'un callback ; et pas de phase bidirectionnelle.

### Cakes PC (station) — résultats
- Cake PC filaire actif = double shaping (cake PC 790 + `cake_mq` routeur 790) : LibreQoS navigateur upload D (+263 ms), bidir F (+577 ms, max 1337 ms, download 0-20 Mbit/s) ; sans `ack-filter` B/F vs avec F +728 ms. Désactivé : A/A/A (DL +2,6, UL +28,5, BI +23,7 le 26/12 ; DL +6,25, UL +8,35, BI +14,2 le 27/12 23:48).
- CLI filaire : symétrique avec ou sans cake PC (sans : down 413-526 / up 382-548, B +31 ; avec : down 413-550 / up 317-514, A +23,1) → le chemin réseau/CPU/Freebox n'est pas le facteur limitant.
- Cake PC Wi-Fi : actif sans `ack-filter` (790 Mbit) = bon compromis ; Waveform : sans cake DL +25 (méd 30) / UL +26 (méd 25) ; avec cake no-ack : DL +12 (méd 15,7, p95 94) / UL +1 (méd 9,9, p95 51) ; dernier tir 28/12 avec cake no-ack : unloaded méd 3,8 p95 4,5 jitter 0,4 ; ↓ +9 (méd 12, p95 22,3, jitter 3,9) ; ↑ +5 (méd 9,3, p95 12,7, jitter 1,4) ; 994/506 Mbit/s. Les pics unloaded antérieurs (p95 79-97, jitter 15-20) venaient du chemin WAN/Cloudflare (ping routeur 0,9 ms, Cloudflare v6 max 92 ms), pas du cake.
- État PC retenu : cake Wi-Fi actif sans `ack-filter`, cake filaire désactivé (`fq`), `cake-qos.service` active/enabled, `cake-qos-wired.service` inactive/disabled, dispatcher retiré ; backups `~/retrait-cake-pc-wifi-20261226/`, `~/retrait-pc-cake-autostart-20261226/`, `~/retrait-cake-pc-wired-noack-20261226/`.

### Autres repères
- Plafond montant réel ~878 Mbit/s (speedtest 875/878, speedtest-go 830-849, Cloudflare direct 775-837) ; LibreQoS `cf-upload` limité ~500-532 Mbit/s (harnais/endpoint), pas la ligne ; cap routeur retenu 790 Mbit/s.
- `qos-health` (monitoring routeur+PC, notifications critiques) créé puis retiré à la demande (aucun service/script restant).
- IPv6 relay + bcp38 + DNS : détail dans `systeme-routeur.md` §28/12 ; résultats : test-ipv6 10/10, librespeed IPv6 895/456 Mbit/s, ping 4 ms.

## 28/12/2026 — Waveform filaire (câble remplacé, PC MTU 1500, Chrome)
- Rapport `bufferbloat-test-report-2026-12-28T21-52-16.json` (IPv6, Free SAS, Paris) : **grade global A**.
- Baseline 4,34 ms ; **download A+ (bloat 0 ms**, p95 6,74 ms) ; **upload A (+16,38 ms**, p95 28,45 ms) ; **bidirectionnel A (+19,48 ms**, p95 27,02 ms) ; **0 % perte** ; débits 713,8 ↓ / 530,3 ↑ (QoO 848/690) ; QoO 100/100 sur web, streaming, appels, audio, backup, gaming.
- Liens : `eth0`/`eth1` 1 Gb/s ; `enx` MTU 1500, Wi-Fi de secours du PC coupé.
