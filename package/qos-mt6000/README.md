# qos-mt6000 et luci-app-qos-mt6000

Gestion du qdisc racine `cake_mq` du port WAN du GL-MT6000 : un paquet backend
(`qos-mt6000`) et sa page LuCI (`luci-app-qos-mt6000`, menu Reseau > GL-MT6000 QoS).

## Contenu

| Fichier | Role |
|---|---|
| `package/qos-mt6000/files/usr/lib/qos-mt6000/qos-mt6000.sh` | programme : start, stop, check (dry-run), status, stats (JSON pour LuCI), chain, dscp, wifi, snapshot, undo, snapshot-status, owner-status, owner-adopt, owner-clear, system, system-check, system-status, rss-hash, poc status\|on\|off, poc-boot |
| `package/qos-mt6000/files/etc/init.d/qos-mt6000` | script de demarrage procd (START=26), recharge sur changement de `/etc/config/qos-mt6000`, de `/etc/config/firewall` (realignement `ppe_wifi_xdp`) et sur `ifup` de l'interface declenchante |
| `package/qos-mt6000/files/etc/init.d/qos-mt6000-poc` | service precoce (START=18, avant firewall S19) : aligne `ppe_wifi_xdp` sur l'UCI HFO au boot (`poc-boot`) |
| `package/qos-mt6000/files/etc/init.d/qos-mt6000-system` | service procd (START=96, apres rc.local) : applique les reglages systeme `sys_*` au boot et sur commit UCI |
| `package/qos-mt6000/files/etc/hotplug.d/iface/99-mtk-rss-hash` | hotplug `ifup` : rappelle `qos-mt6000.sh rss-hash` (hash RSS MTK depuis `sys_rss_hash`) |
| `package/qos-mt6000/files/etc/hotplug.d/ieee80211/40-qos-mt6000-wifi` | hotplug `add` : attend le debugfs du phy puis rappelle `qos-mt6000.sh wifi` |
| `package/qos-mt6000/files/etc/config/qos-mt6000` | configuration UCI, valeurs par defaut = config live du 23/12/2026 |
| `package/qos-mt6000/files/usr/lib/qosmark/qosmark.sh` | programme du marquage DSCP : start, stop, check (dry-run), status |
| `package/qos-mt6000/files/etc/init.d/qosmark` | script de demarrage procd (START=27), recharge sur changement de `/etc/config/qosmark` |
| `package/qos-mt6000/files/etc/config/qosmark` | configuration UCI des priorites DSCP (regles `rule`, global `enabled`) |
| `package/qos-mt6000/files/etc/uci-defaults/99-enable-qosmark` | active les services qosmark, qos-mt6000-poc et qos-mt6000-system a l'installation |
| `package/qos-mt6000/tests/test-qos-mt6000.sh` | 709 tests avec faux tc/uci/nft/logger (`sh tests/test-qos-mt6000.sh`, ou `busybox ash`) |
| `package/qos-mt6000/tests/test-qosmark.sh` | 188 tests du generateur nft qosmark avec faux uci/nft (`sh tests/test-qosmark.sh`, `dash`, `busybox ash`) |
| `package/luci-app-qos-mt6000/` | page LuCI : menu, ACL rpcd, vue JavaScript |

## Comportement

* `start` valide TOUTES les valeurs UCI avant de construire la commande ; une valeur invalide
  arrete l'operation sans toucher au qdisc (aucune injection possible : chaque valeur est
  comparee a une liste ou a un motif strict).
* **Proprietaire du root** : avant tout `tc`, `start` lit le qdisc racine live. Un root pose par
  un autre outil (`cake`, `cake_mq`, `hfsc`, `htb`, ou tout kind hors defauts noyau `mq`,
  `mqprio`, `pfifo_fast`, `fq_codel`, `noqueue`) n'est **jamais remplace** : `start` journalise
  « remplacement refuse » et s'arrete (rc 1) sans toucher au qdisc. Seuls les defauts noyau et
  notre propre root sont remplacables. `start` ecrit le marqueur `/var/run/qos-mt6000.started`
  (`DEV=eth1`, `ROOT=cake_mq`, `LINE=<ligne tc>` apres pose, mode 600) avant le `replace` ;
  si le `replace` echoue, les marqueurs precedents sont restaures (un root a nous toujours en
  place n'est pas orphelin). `stop` ne supprime le root que si ce marqueur (ou l'empreinte
  `STATE` ecrite par un `start` anterieur, pour adopter un root pose avant cette version) designe
  le device et le kind live — et la meme ligne `tc` si `LINE` est connue ; changer `qdisc` dans
  l'UCI avant `stop` supprime bien l'ancien root. Sinon il journalise « non pose par
  qos-mt6000 » et ne supprime rien ; il ne desarme alors ni `wnd_clamp` ni les filtres ECN.
  Les root par defaut ou d'un autre kind restent intacts. `ifb4eth1`, le `clsact` d'`eth1` et
  les filtres (bpf, ctinfo, mirred, Test A) restent hors de son perimetre.
* Le qdisc est remplace par `tc qdisc replace` (jamais `change`), puis verifie par `tc qdisc show`.
  Si `start` retrouve le meme qdisc deja pose a l'identique (memes entrees device/kind/arguments
  et meme ifindex, et ligne de `tc qdisc show root` identique a celle relevee au dernier
  `replace`, empreinte dans `/tmp/qos-mt6000.qdisc`), il **saute le `replace`** : un Save &
  Apply qui ne touche que des knobs, l'ECN ou le DSCP, ou un declencheur d'interface sans
  changement, ne remet plus a zero les compteurs et les flots de `cake_mq`. Les reglages
  (wnd, DIM, knobs, ECN, DSCP) sont reappliques dans tous les cas. Un echec de verification
  apres `replace` retire le qdisc (`tc qdisc del`) ; un echec d'un reglage posterieur laisse
  le qdisc pose et le journal dit « reglages incomplets : stop pour defaire ».
* `qdisc` prend trois valeurs :
  - `cake-wnd` (defaut du fichier livre) : `cake_mq` avec le clamp de fenetre TCP (voir ci-dessous) ;
  - `cake_mq` : une instance cake par file, partage du shaper entre elles ;
  - `cake` : une instance unique ;
  - `cake-wnd` : `cake_mq` **avec le clamp de fenetre TCP**. Ce n'est pas un kind a part :
    `cake-wnd` remplace `sch_cake.ko` et expose le parametre de module `wnd_clamp`
    (`999-723`). Le service pose donc `root cake_mq` (les 4 files, le shaper partage et les
    reglages `999-71x` restent) et ecrit
    `/sys/module/sch_cake/parameters/wnd_clamp=1`. Trois gardes :
    `start` refuse `cake-wnd` si ce parametre est absent (module sans le clamp), tout autre
    choix le remet a `0` (c'est un parametre GLOBAL, qui survit a un redemarrage du service),
    et `stop` le remet a `0` aussi.
    ⚠️ Le clamp ne fait rien sans une instance cake **`ingress`** qui jette : c'est
    `ifb4eth1`, pose par `rc.local`, qui doit porter `ingress` et un `bandwidth` sous le
    debit reel de la ligne. Mesure du 25/11 : `ifb` a 100 Mbit ⇒ `wnd_flagged` et
    `wnd_clamped` montent sur du trafic route malgre HFO.
* Les reglages debugfs de cake_mq (`sync_time_ns`, `active_window_ns`, `active_release`,
  `active_hold`, `tin_share`, `tin_hold`, `tin_cap`, `rebalance`, `ewma_shift`,
  `v1_headroom_shift`, `v1_sat_shift`, `v2_spare_pct`) sont ecrits avec `printf` apres le
  qdisc. Une option absente ou vide n'est pas ecrite.
* `flow_weight` : `1` (defaut livre) pondere par le nombre de flux bulk de chacune ; `0` partage
  egal entre instances saturees ;
  de flux bulk de chacune (compteur `bulk_flow_count` de cake). Sans effet si `rebalance = 0`.
  Corrige l'ecart par flux quand deux flux partagent une instance et un seul en occupe une autre.
* `rebalance` : `2` (defaut livre) v2 (une instance saturee ne descend jamais sous la part
  egale), `1` v1 (une instance non saturee
  reserve sa marge disponible), `0` partage egal amont. Hors `0`, le partage est recalcule
  a chaque synchronisation.
* Reglages fins du partage : `ewma_shift` (1 a 8), `v1_headroom_shift` (1 a 8) et `v1_sat_shift`
  (1 a 8) reglent le lissage et les seuils de `rebalance 1` ; `v2_spare_pct` (0 a 100) regle la
  part rendue aux instances saturees en `rebalance 2`. Sans effet hors du mode concerne.
  `active_hold` et `active_release` reglent l'hysteresis de l'activite ; le noyau ne les borne
  pas, mais le paquet borne `active_hold` : `active_hold` x `sync_time_ns` (le `hold` de
  999-719, ajoute au compteur u64 `last_active`) ne doit pas depasser 1 000 000 000 ns.
* `sync_time_ns` est borne a 1 a 1 000 000 000 ns (1 s). C'est la cadence de resynchronisation
  du diviseur, et ce plafond ferme le produit `u32 x sync_time_ns` des deux autres u32
  (`active_hold`, `tin_hold`) sous 2^64.
* ECN, par sens : `ecn_egress` et `ecn_ingress` valent `keep` (defaut) ou `clear`. `clear` pose
  un qdisc `clsact` (qui ne remplace pas le qdisc racine) et deux filtres `pedit` a des
  priorites distinctes (1 IPv4, 2 IPv6 : a priorite egale le noyau refuse de melanger u32 et matchall),
  l'un IPv4 (`protocol ip` + `u32 match u32 0 0`, `clear retain 0x00030000` + `csum iph`),
  l'autre IPv6 (`protocol ipv6 matchall`, `clear retain 0x00300000`, sans csum : IPv6 n'a pas
  de checksum d'en-tete). Sous 6.18.56 la combinaison `u32` + `pedit` est refusee en IPv6
  (EINVAL) alors que `matchall` + `pedit` passe (verifie sur l'appareil).
  Le DSCP et le Traffic Class sont preserves ; seuls les 2 bits ECN sont effaces. Les filtres
  passent AVANT le qdisc : cake ne voit plus l'ECN et ne marque plus CE sur ce sens.
  Un filtre impossible a poser est journalise et n'empeche pas le qdisc (fail-open) ; `stop`
  ne retire le sens que s'il est configure `clear` (un sens `keep` n'a rien pose), et le
  retour a `keep` les retire. Cout : `pedit` force le chemin lent (skb modifiable).
* `qdma_tx_dim` et `rx_dim_per_ring` (0/1, parametres de module de `mtk_eth`, globaux) :
  `start` les ecrit apres le qdisc (`/sys/module/mtk_eth/parameters/`). Sans le patch noyau
  correspondant (`999-2731`, `999-9940`) le parametre est absent : 0 est alors un no-op
  silencieux, 1 est refuse explicitement par `validate` (donc par `check` et par `start`
  AVANT de toucher au qdisc). `stop` ne les remet pas a 0 (ce sont des reglages d'interface,
  pas un armement lie au qdisc, contrairement a `wnd_clamp`). `rx_dim_per_ring=1` n'a d'effet
  que sur un SoC avec RSS et un registre de delai par anneau (MT7986) ; ailleurs il s'ecrit
  sans effet. Un `/etc/config/qos-mt6000` deja present sans l'option lit le defaut 0.
* Parametres de module `sch_cake` des patchs portes (globaux au module, ecrits par `start`
  quand l'option UCI est posee ; option absente ou vide = valeur runtime laissee) :
  `wnd_min_bytes` (999-723, plancher du clamp de fenetre, octets), `wnd_hold_ms` (999-723,
  duree du drapeau, ms), `wake_slack_us` (999-725, retard du watchdog du shaper, us),
  `ecn_fail_count` (999-729, nombre d'echecs ECN avant de jeter un flux qui ignore l'ECN),
  `l4s_ramp` (999-729, debut du ramp L4S en % de la cible), `mq_bulk_ahead` (999-735,
  0/1 : les petits paquets Voice/Video passent un Bulk hold), `rtt_track` (999-741, 0/1 :
  suit le RTT par connexion TCP ; une estimation exige un flux redirige vers `ifb4eth1`),
  `rtt_wan` (999-741, 1 a 4 noms d'interfaces WAN separes par des virgules, ex. `eth1` ;
  laisser vide ne l'efface pas, mettre `rtt_track` a 0 pour arreter),
  `rtt_interval` (999-741, 0..1000 % : intervalle COBALT de chaque flux TCP depuis son
  aller-retour), `rwnd_clamp` (999-741, 0..4 ms : le CAKE upload abaisse la fenetre annoncee
  dans les ACKs qu'il renvoie, d'apres le RTT et le debit mesures du CAKE descendant). Les cinq premiers et `rtt_interval`/`rwnd_clamp`
  sont des u32 (bornes 0..1000 et 0..4 pour ces deux derniers, zeros de tete retires avant
  ecriture), `mq_bulk_ahead`/`rtt_track` des booleens 0/1, `rtt_wan` une chaine. Meme
  contrat que les parametres DSCP : parametre absent = ignore et journalise,
  present mais non inscriptible = `start` echoue (journal « reglages incomplets
  (sch_cake) : stop pour defaire »). `stop` ne les remet pas a leur defaut, `enabled '0'`
  ne les ecrit pas. Les compteurs `wnd_*` (0444) sont en lecture seule.
* `enabled '0'` : le qdisc n'est pas modifie (aucun `tc`) ; les parametres noyau DSCP
  (`dscp_*`) sont valides et appliques comme avec `enabled '1'`. `stop` supprime le qdisc
  racine (retour au qdisc par defaut) ; il ne remet pas les parametres DSCP a 0 (ce sont
  des options UCI, pas un etat du qdisc).
* **Snapshot / undo** : `snapshot` ecrit dans `/etc/qos-mt6000/backup/` (0700, fichiers 600)
  la configuration effective de `qos-mt6000` et `qosmark` (`uci show`) et les options
  `flow_offloading*` + `bridge_flow_offloading*` de `firewall` (liste blanche) ; `undo` restaure les sections et options
  sauvegardees (listes via `uci add_list`), supprime les sections et options ajoutees depuis
  dans ces deux configs et restaure les options firewall, puis `uci commit` (le trigger procd
  recharge les services). Les sections anonymes (`@rule[N]`) sont ignorees et signalees
  (indices instables). Les autres configs (`qdma-autorate`, etc.) ne sont pas touchees ; les
  commentaires UCI ne sont pas conserves (seules les valeurs sont restaurees). Sauvegarde
  absente ou vide, config illisible : `undo` echoue (rc 1) sans rien modifier. `snapshot` et
  `undo` prennent le verrou et n'appellent jamais `tc`. Le dossier `/etc/qos-mt6000/backup`
  n'est pas dans `sysupgrade.conf` (perdu au flash sauf ajout explicite). La page LuCI expose
  deux boutons « Sauvegarder la configuration » / « Restaurer la derniere sauvegarde »
  (confirmation pour `undo` ; ACL `exec` deja ouverte).
* Un verrou (`/var/run/qos-mt6000.lock`) evite deux applications simultanees : `flock` sur un
  fichier (le noyau le libere a la mort du processus, SIGKILL compris), avec repli `mkdir`
  si `flock` est absent. `stop` sur une interface disparue ne fait rien et le dit ; il ne
  remet `wnd_clamp=0` que si `cake-wnd` est configured ou qu'un root `cake_mq` etait pose.
* `stats` : etat reel en JSON pour la page LuCI (`config`, `live`, `problems`). LECTURE SEULE
  et sans verrou : il lit le qdisc racine et ses compteurs (`tc -s qdisc show`), les knobs
  debugfs de cake_mq, `/sys/kernel/debug/cake_mq/stats`, `wnd_clamp`, `qdma_tx_dim`, `rx_dim_per_ring`, l'ifb
  et son `mirred` ; aucun `tc` ni `debugfs` n'est ecrit. `problems` liste, quand le service
  est actif, les ecarts entre `/etc/config/qos-mt6000` et le live : kind du qdisc racine,
  qdisc encore pose avec `enabled=0`, `enabled` hors 0/1, knob configure mais absent du
  debugfs ou different (comparaison numerique : un zero de tete n'est pas un ecart),
  `wnd_clamp` arme sans `cake-wnd` ou parametre absent quand `cake-wnd` est demande,
  `qdma_tx_dim` divergent ou parametre noyau absent quand il vaut 1, `rx_dim_per_ring`
  divergent ou parametre noyau absent quand il vaut 1 (999-9940), `dscp_learn` /
  `dscp_restore` / `dscp_restore_nf` configures mais divergents ou parametre absent,
  `wnd_min_bytes` / `wnd_hold_ms` / `wake_slack_us` / `ecn_fail_count` / `l4s_ramp` /
  `mq_bulk_ahead` / `rtt_track` / `rtt_wan` / `rtt_interval` / `rwnd_clamp` configures mais
  divergents ou parametre absent, `bridge_flow_offloading_hw=1`
  (HFO du bridge alors que SFO attendu) (les parametres de module
  booleens s'affichent `Y`/`N` dans sysfs : normalises en 0/1 avant comparaison et dans le
  JSON ; le JSON expose `config.sch_params`, `live.sch_params` normalises et
  `live.wnd_counters` en lecture seule). Les valeurs de config
  sont normalisees pour rester du JSON valide (une option UCI de type liste sort une valeur
  par ligne : les lignes sont jointes par une espace). La page QoS le sonde toutes les 5 s
  dans sa section « Live ».

### Wi-Fi (onglet « Wi-Fi »)

Options de section `global`, appliquees par `start` apres le qdisc et reappliquees par le
hotplug `/etc/hotplug.d/ieee80211/40-qos-mt6000-wifi` (action `add`) quand un phy apparait
(le service peut demarrer avant le driver) ; une option absente n'est pas ecrite :

* `wifi_aql` : `default` (socle 2500/5000, `aql_txq_limit` des 4 AC), `off` (5000/12000) ou
  `custom` avec `wifi_aql_low`/`wifi_aql_high` (500..50000, low <= high). Le phy tenu par
  `qdma-autorate` (`qdma-autorate.main.wifi_phy`, quand `wifi_ac_limits` est pose) est
  **laisse a qdma-autorate** : son vecteur par AC n'est pas ecrase.
* `wifi_aql_threshold` : total radio (`aql_threshold`), `auto` (= `high` x 6/5, soit 4800
  avec high 4000 en mode `custom` ; 6000 avec le socle 5000), `own` (24000, valeur live),
  `custom` avec `wifi_aql_threshold_us` (1..50000) ou un nombre direct (1..50000). Une valeur
  explicite (`custom`, `_us` ou nombre) doit être >= `high` ; `low`/`high` ne sont validés
  qu'en mode `custom`. Ecrit sur **tous** les phy (qdma-autorate n'y touche pas).
* `wifi_fq_limit`, `wifi_fq_memory_limit`, `wifi_fq_quantum` : parametres `aqm` (fq_*) sur
  tous les phy.
* `wifi_airtime_flags` : 0..3 (3 = TX|RX), sur tous les phy. Le debugfs se relit en
  symbolique (`AIRTIME_TX (1)` / `AIRTIME_RX (2)`, vide = 0) ; `stats` le decode en 0..3.
* `wifi_data_tx_count` : 1..31, paramètre `mt76_connac_lib.data_tx_count` (sends per frame) ;
  absent du module = ignore et journalise.
* `wifi_vo_aggr` : 1/0, paramètre `mt76_connac_lib.vo_aggr` (patch mt76 `9999-fs`, defaut 1 =
  agrégation VO comme avant) ; a `0`, ecrit `tx stop 6` puis `tx stop 7` (un write par TID,
  `agg_status` ne lit qu'une commande par write) aux stations pour couper l'agrégation en
  cours. Un paramètre posé à la main par sysfs ne coupe pas les sessions BA déjà ouvertes :
  seul `qos-mt6000` envoie les `tx stop`. Absent du module = ignoré et journalisé.

Les ecritures debugfs rendent un EINVAL cosmetique apres avoir stocke la valeur : le code
retour est ignore, la relecture est jugee par `stats` (`problems`). `qos-mt6000.sh wifi`
applique ces seules options (appele par le hotplug). L'onglet « Wi-Fi » de la page LuCI edite
ces options, expose `qdma-autorate.main.wifi_ac_limits` (vecteur par AC, regex 4 paires
low/high) et affiche une table Live (AQL, total, sends per frame, vo_aggr, indexed_tokens en
lecture seule, AQM, airtime). L'onglet QDMA edite aussi `qdma-autorate.main.wan_rate`
(cap materiel WAN de la file QDMA 1, 0 = inactif) et `wifi_ac_scale` (echelle AQL adaptative
par AC, 4 pourcentages VO,VI,BE,BK).

### Portage QoS-Ex (onglet « QoS-Ex »)

Reglages en lecture/ecriture des mecanismes portes de QoS-Ex :

* `ownership_guard` (defaut 1, onglet QoS-Ex) : 1 = `start` refuse de remplacer un root
  non pose par `qos-mt6000` et `stop` ne supprime que celui designe par `OWNER`/`STATE`
  (toujours avec le controle avant tout `tc`, marqueur `/var/run/qos-mt6000.started`
  `DEV/ROOT/LINE` 600, restauration si replace en echec) ; 0 = ancien comportement.
* `ownership_protected_kinds` (defaut `cake cake_mq hfsc htb`) : kinds dont le root n'est
  remplace/supprime que s'il est a nous ; `ownership_default_kinds` (defaut
  `none mq mqprio pfifo_fast fq_codel noqueue`) : kinds par defaut noyau toujours
  remplacables ; `ownership_strict` (defaut 1) : tout kind hors listes est etranger.
* **Lecture** : `owner-status` (garde, listes, OWNER, root live, kind, verdict
  nous/etranger/defaut/none), affiche dans l'onglet ; `snapshot-status` (date, sections,
  options, cles firewall de la sauvegarde) ; `qosmark.sh check` (dry-run de la transaction
  nft atomique `table` + `delete table` + `table { … }`).
* **Ecriture** : `ownership_*` par le formulaire (Save & Apply = commit UCI + trigger procd) ;
  boutons « Adopt current root » (`owner-adopt` ecrit `OWNER` depuis le root live ; refuse un
  kind par defaut noyau), « Clear owner marker » (`owner-clear` retire `OWNER`/`STATE` sans
  toucher au qdisc — apres un clear, un root a nous devient etranger : start/stop le refusent
  jusqu'a « Adopt current root » ou remplacement/suppression du root), « Backup
  configuration » (`snapshot`), « Restore last backup » (`undo`).

### Reglages systeme (onglet « System »)

Options de section `global` (prefixe `sys_`), validees puis appliquees par
`qos-mt6000.sh system` (service `/etc/init.d/qos-mt6000-system`, START=96 : apres rc.local
S95, recharge sur commit UCI de `qos-mt6000` ; le hotplug `99-mtk-rss-hash` lit aussi
`sys_rss_hash`). L'action ne touche jamais au root qdisc ni a `ifb4eth1` ; l'onglet affiche
l'etat live via `qos-mt6000.sh system-status` :

* `sys_ifb_xps` (defaut `1,2,4,8`) : masques hex cycles sur les files `tx-*` d'`ifb4eth1` ;
* `sys_ifb_queues` (defaut 16) : nombre attendu de files TX d'`ifb4eth1` — controle seulement,
  la recreation de l'interface n'est pas automatique (regle 18) ;
* `sys_rps` (defaut `0`) : valeur ecrite dans `rps_cpus` des anneaux RX d'eth0, eth1,
  phy0-ap0, phy1-ap0 (vide ou absente = defaut) ;
* `sys_irq_affinity` (defaut `119:2 120:4 121:4 122:8 123:8 128:1 137:6`) : paires
  `irq:masque_hex` ecrites dans `/proc/irq/<irq>/smp_affinity` ;
* `sys_napi_phy0` (defaut `0,2,3`) : CPU en tourniquet pour `napi/phy0-0` ;
  `sys_napi_mtketh` (`0-3`) : cpuset pour `napi/mtk_eth-0` ; `sys_mt76_tx_cpu` (`1`) : CPU
  des threads `mt76-tx*` ;
* `sys_rss_hash` (defaut `3 6`) : type de hash RSS MTK (`mtk_rss/hash_type`), relu apres
  ecriture ; le hotplug `ifup` appelle `qos-mt6000.sh rss-hash` ;
* `sys_egress_qm` (defaut `12`) : filtre `tc` egress `eth1` pref 100 `skbedit queue_mapping N`
  (0 = retire le filtre, 8..15 = file TX, Test A).

Contrat : option absente ou vide = valeur par defaut du script (meme valeur que le fichier
livre) ; le formulaire LuCI porte ces defauts (`rmempty = false`). `system` collecte les
echecs (fichier absent/non inscriptible, `taskset` absent, thread introuvable, filtre non
verifie), journalise chacun et renvoie 1 en cas d'echec partiel ; `system-check` est le
dry-run (aucune ecriture). `system` ne regarde pas `enabled` (reglages systeme independants
du service ; `system-check` / `system` n'appellent jamais `tc qdisc replace|del`).

### PoC PPE Wi-Fi XDP (handoff FOE -> ADMA -> mac80211)

Boutons ON/OFF dans la page LuCI (bloc « PoC PPE Wi-Fi XDP (handoff) »), adosses a
`qos-mt6000.sh poc status|on|off` (verrou qos-mt6000 pour on/off, lecture seule pour
status) :

* `on` : exige `firewall.@defaults[0].flow_offloading=1` et le parametre module
  `mtk_eth/parameters/ppe_wifi_xdp` present ; pose `flow_offloading_hw=1` + commit +
  `fw4 reload`, verifie `flags offload` sur le flowtable, puis ecrit `ppe_wifi_xdp=1`
  (relu). Toute erreur restaure `flow_offloading_hw` et recharge fw4 ;
* `off` : ecrit d'abord `ppe_wifi_xdp=0`, puis `flow_offloading_hw=0` + commit +
  `fw4 reload`, verifie le retour SFO (flowtable sans `flags offload`) et l'etat relu ;
* `status` : etat live (`active=`, `state=active|inactive|inconsistent`, parametre module,
  UCI `flow_offloading*`, flowtable live).

`ppe_wifi_xdp` est runtime, mais son etat est **persiste par l'UCI `flow_offloading_hw`** :
`apply_poc_param` ecrit `ppe_wifi_xdp=1` si `flow_offloading=1` et `flow_offloading_hw=1`,
sinon `0` (no-op si deja aligne ; parametre absent = noyau sans PoC, ignore ; echec
journalise sans bloquer le qdisc). Il est appele :
- au boot par le service precoce `qos-mt6000-poc` (START=18, avant firewall S19, commande
  `poc-boot`) pour que le flowtable HFO ne tourne jamais sans le handoff, et par l'etape 10
  de `qos-mt6000` (START=26) sur start/reload/ifup ;
- sur changement de `/etc/config/firewall` (`procd_add_reload_trigger firewall` dans
  `qos-mt6000`), ce qui realigne le parametre apres un Save & Apply du formulaire
  « Flowtable gate » ou un `uci commit firewall`.

Un PoC active reste donc actif apres reboot, et desactive reste en SFO ; `check` (dry-run)
montre l'ecriture `printf '<0|1>' > .../ppe_wifi_xdp` et `status` affiche la valeur live.
`stats` signale encore un `problem` si l'etat refuse d'etre coherent (ex. ecriture sysfs
impossible, parametre absent avec HFO en UCI). La page LuCI active les deux boutons en
etat `inconsistent` pour revenir en SFO (Disable) ou reactiver le handoff (Enable). Apres
une action reussie, la page est rechargee pour que le formulaire « Flowtable gate » relise
`flow_offloading_hw` (evite qu'un Save & Apply reecrive l'ancienne valeur).

## Commandes

    /etc/init.d/qos-mt6000 check     # valide et affiche les commandes, sans rien appliquer
    /etc/init.d/qos-mt6000 reload    # applique
    /etc/init.d/qos-mt6000 status    # configuration, qdisc reel, reglages debugfs
    /usr/lib/qos-mt6000/qos-mt6000.sh system        # applique les reglages systeme (sys_*)
    /usr/lib/qos-mt6000/qos-mt6000.sh system-check  # dry-run des reglages systeme
    /usr/lib/qos-mt6000/qos-mt6000.sh system-status # etat live des reglages systeme (lecture seule)
    /usr/lib/qos-mt6000/qos-mt6000.sh rss-hash      # reapplique sys_rss_hash (hotplug ifup)
    /usr/lib/qos-mt6000/qos-mt6000.sh poc status    # etat du PoC PPE Wi-Fi XDP (lecture seule)
    /usr/lib/qos-mt6000/qos-mt6000.sh poc on        # HFO + ppe_wifi_xdp=1 (bouton LuCI)
    /usr/lib/qos-mt6000/qos-mt6000.sh poc off       # ppe_wifi_xdp=0 + retour SFO (bouton LuCI)
    /usr/lib/qos-mt6000/qos-mt6000.sh wifi    # applique les seules options Wi-Fi
    /usr/lib/qos-mt6000/qos-mt6000.sh stats   # meme etat, en JSON (page LuCI)
    /usr/lib/qos-mt6000/qos-mt6000.sh chain   # vue de la chaine du descendant (lecture seule)
    /usr/lib/qos-mt6000/qos-mt6000.sh dscp    # marquage qosmark, gate flowtable et parametres DSCP (lecture seule)
    /usr/lib/qos-mt6000/qos-mt6000.sh snapshot # sauvegarde ciblee (qos-mt6000, qosmark, flow_offloading* firewall)
    /usr/lib/qos-mt6000/qos-mt6000.sh undo     # restaure la derniere sauvegarde (cles sauvegardees seulement)
    /usr/lib/qos-mt6000/qos-mt6000.sh snapshot-status # etat de la sauvegarde (lecture seule)
    /usr/lib/qos-mt6000/qos-mt6000.sh owner-status    # garde, listes, OWNER, root live, verdict (lecture seule)
    /usr/lib/qos-mt6000/qos-mt6000.sh owner-adopt     # ecrit OWNER depuis le root live (adoption explicite)
    /usr/lib/qos-mt6000/qos-mt6000.sh owner-clear     # retire OWNER/STATE (le qdisc n'est pas touche)
    /etc/init.d/qosmark check        # valide /etc/config/qosmark et affiche les commandes nft (dry-run)
    /etc/init.d/qosmark reload       # applique la table inet qosmark
    /etc/init.d/qosmark status       # regles UCI et table live (lecture seule)
    logread -e qos-mt6000            # journal

La page LuCI a un onglet « DSCP » qui affiche la sortie de `qos-mt6000.sh dscp` (table
`inet qosmark`, options `flow_offloading_*` de fw4, regles `flow add @ft` vivantes, parametres
`dscp_learn`/`dscp_restore`/`dscp_restore_nf` avec leur valeur UCI). Trois cases de ce meme
onglet editent les options `dscp_learn`, `dscp_restore` et `dscp_restore_nf` de la section
`global` de `/etc/config/qos-mt6000` (0/1) : Save & Apply commit l'UCI, le trigger procd de
`qos-mt6000` relance le service, et `start` ecrit les parametres noyau correspondants
(`nf_conntrack/parameters/dscp_learn`, `nf_conntrack/parameters/dscp_restore_nf`,
`sch_cake/parameters/dscp_restore`) ; une option absente ne change rien, un parametre absent
du noyau (ex. `dscp_restore_nf` avant un noyau avec 999-736) est ignore et signale, un echec
d'ecriture (present mais non inscriptible) fait echouer `start`. Le fichier livre contient
ces trois options (`1`/`1`/`1`) ; un `/etc/config/qos-mt6000` existant (conffile) n'est pas
regenere au flash et doit etre complete (voir Migration). Le declencheur procd du service
reapplique tout le formulaire : changer un parametre DSCP reapplique les parametres noyau ;
le qdisc racine n'est remplace que si ses entrees ont change (sinon l'empreinte le fait
sauter, sans coupure ni remise a zero des compteurs). Cote noyau, `nf_conntrack` est charge par fw4
avant `S26qos-mt6000` ; `sch_cake` est charge par `tc qdisc replace` quand `enabled=1` (si
`enabled=0`, `dscp_restore` est ignore tant que le module n'est pas charge). Un
formulaire « Flowtable gate (fw4) » edite les options du gate dans `/etc/config/firewall`
(`flow_offloading`, `_hw`, `_bulk`, `_bulk_bytes`, `_bulk_avgpkt`, `_dscp0`, `_ctmark`, et
`bridge_flow_offloading` / `bridge_flow_offloading_hw` — le bridge suit le WAN : SFO sur les
deux, defauts 1/0 ; `stats` signale un probleme si `bridge_flow_offloading_hw=1`) :
Save & Apply commit le fichier, le trigger procd de l'init `firewall` recharge fw4 ; l'ACL
rpcd du paquet LuCI inclut `firewall` en lecture/ecriture pour cela. Pour chaque cas (sens et
`dscp0`), fw4 emet deux regles : une pour UDP (`meta l4proto udp`) et une pour TCP qui exclut
SYN/FIN/RST (`meta l4proto tcp tcp flags & (syn | fin | rst) == 0`) — un paquet de poignee de
main ou de fermeture n'atteint jamais l'expression `flow add @ft` (patch fw4 `004`).
En SFO (regime retenu), le flowtable logiciel et le chemin lent netfilter traversent tous deux
`cake_mq` : le gate ne retire donc pas le trafic de cake, il choisit le chemin netfilter lent
(ou `qosmark` s'execute ; `999-736` restaure le DSCP cote netfilter et aussi sur le
fast-path flowtable) contre le flowtable logiciel. Les
flux proteges par `protect=1` (regles de base `.230`/`.231`, y compris le bulk CS0) restent sur
le chemin lent et paient ce cout CPU ; c'est un choix assume, a reviser si le gate `ctmark`
n'est plus utile.

L'onglet « cake_mq tuning » edite aussi les dix parametres de module `sch_cake`
(`wnd_min_bytes`, `wnd_hold_ms`, `wake_slack_us`, `ecn_fail_count`, `l4s_ramp`,
`mq_bulk_ahead`, `rtt_track`, `rtt_wan`, `rtt_interval`, `rwnd_clamp`) ; la section « Live » les affiche en « configuration contre sysfs »
(lus dans `stats`, `config.sch_params` / `live.sch_params`), plus les compteurs `wnd_*`
en lecture seule (`live.wnd_counters`).

## Priorites DSCP (`qosmark`)

Le service `qosmark` (paquet `qos-mt6000`, `/etc/config/qosmark`) pose la table nft
**`inet qosmark`**, chaine `forward` priorite -150 : un marquage **additif** des flux
forwardes (jamais un allowlist ; aucun verdict `accept`/`return`), sans jamais toucher au
qdisc ni au gate. Chaque section `rule` :

| Option | Valeurs | Effet |
|---|---|---|
| `enabled` | `1` (defaut), `0` | regle ignoree si `0` |
| `name` | texte libre | libelle, jamais recopie dans nft |
| `device` | IPv4, IPv4/CIDR, IPv6, IPv6/CIDR, MAC, `any` | selecteur (`saddr`/`daddr` ou `ether saddr`) |
| `protocol` | `any` (defaut), `tcp`, `udp` | restriction L4 (`meta l4proto`) |
| `ports` | `3074`, `3478-3481` | port(s) **destination** du service, optionnel (`th dport`) |
| `priority` | `normal` CS0, `bulk` CS1, `gaming` CS4, `video` AF41, `voice` EF | DSCP pose (`ip dscp set` / `ip6 dscp set`) |
| `protect` | `1` (defaut), `0` | ajoute `ct mark set ct mark \| ((DSCP << 26) \| 0x01)` (CS0=`0x00000001`, CS1=`0x20000001`, CS4=`0x80000001`, AF41=`0x88000001`, EF=`0xb8000001`) : le masque `flow_offloading_ctmark=1` garde le flux hors `ft` dans les deux sens (chemin netfilter lent, en SFO comme sous HFO ; les regles `base_*` protegent tout le poste, bulk CS0 compris ; `qosmark` seul est exclusif au chemin lent) ; `(ct mark & 0xfc000000) >> 26` = DSCP pour `tc ctinfo dscp 0xfc000000 0x01` (eth1 ingress, rc.local l.143) |

* Sans `protocol`/`ports`, une regle IP marque **les deux sens** (`saddr` et `daddr`,
  comportement de l'ancien `/etc/qosmark-start.sh`). Avec `protocol` ou `ports`, ou avec un
  `device` MAC (`ether saddr`), seul le **sens sortant** est marque : les ports sont ceux du
  service. Le sens retour n'est restaure par `999-736` que si `qos-mt6000.global.dscp_learn=1`
  **et** `dscp_restore_nf=1` (onglet DSCP ; fichier livre et live a `1`) ; sinon les reponses
  gardent le DSCP recu du WAN.
* Les regles sont evaluees dans l'ordre du fichier : la **derniere** qui matche l'emporte pour
  le DSCP ; le bit de protection s'ajoute (OR). `global.enabled=0` ou aucune regle active
  retire la table.
* Application **atomique** : `start` valide toutes les regles puis envoie a `nft -f -` un lot
  `table inet qosmark` / `delete table inet qosmark` / table complete ; une regle invalide
  arrete tout sans modifier la table en place. `check` affiche le lot sans appeler nft ;
  `status` affiche les regles UCI et la table live (le LuCI appelle `status` en lecture).
* La page LuCI (`luci-app-qos-mt6000`) ajoute une section « DSCP priorities (qosmark) » :
  case d'activation, tableau des regles en lecture/ecriture (ajout, modification, suppression),
  vue `status` en lecture seule. Save & Apply commit `/etc/config/qosmark` ; le trigger procd
  `qosmark` relance `qosmark.sh start`.
* **Defauts livres** : `.230`/`.231` ont chacun une regle de base `normal` (CS0) +
  `protect=1` (le bulk reste CS0 et l'hote garde son bit hors `ft`) puis des regles ciblees
  passees apres (la derniere qui matche l'emporte) : voix UDP 3478-3481 (EF), jeu UDP/TCP
  3074 et 27015-27030 (CS4), video UDP 5004-5005 (AF41). `.233` retire le 15/12.
* **Migration** : l'ancien `/etc/qosmark-start.sh` (appele par `rc.local` l.152 et preserve par
  `sysupgrade.conf`) fait double emploi. Fait le 15/12 sur le live : ligne `rc.local` l.152
  commentee, `/etc/qosmark-start.sh` retire de `sysupgrade.conf`, `/etc/config/qosmark`,
  `/etc/rc.d/S27qosmark` et `/usr/lib/qosmark/qosmark.sh` ajoutes a `sysupgrade.conf` (le
  script porte le marqueur `0x01` non commite au moment de la migration).

## Migration depuis rc.local

Les lignes de `/etc/rc.local` qui posent le qdisc d'eth1 et les reglages
`/sys/kernel/debug/cake_mq/*` font double emploi avec ce paquet et doivent etre
retirees, sinon la derniere a s'executer l'emporte. De meme, le bloc `rc.local` qui
ecrit `dscp_learn`/`dscp_restore` (`1` en dur) ecrase les options UCI appliquees par
`S26qos-mt6000` : le retirer (ces options les remplacent) **seulement apres** avoir pose
les options UCI, sinon le reboot retombe sur les defauts du noyau (`dscp_learn=N`,
`dscp_restore=N`) :

    grep -n -E 'tc qdisc replace dev eth1|/sys/kernel/debug/cake_mq/|parameters/dscp_' /etc/rc.local
    uci set qos-mt6000.global.dscp_learn='1'
    uci set qos-mt6000.global.dscp_restore='1'
    uci set qos-mt6000.global.dscp_restore_nf='1'
    uci commit qos-mt6000

(ou un Save & Apply de la page LuCI). Sauvegarder `rc.local`, montrer le diff, puis
commenter ces lignes (voir la procedure de deploiement fournie avec le paquet). Tant que
le bloc `rc.local` est en place, un choix UCI a `0` est ecrase a `1` au reboot.

Les dix options de module `sch_cake` (`wnd_min_bytes`, `wnd_hold_ms`, `wake_slack_us`,
`ecn_fail_count`, `l4s_ramp`, `mq_bulk_ahead`, `rtt_track`, `rtt_wan`, `rtt_interval`,
`rwnd_clamp`) sont livrees dans le fichier par defaut avec les valeurs de la config live du
23/12 (`rtt_track=1`, `rtt_wan=eth1`, `rtt_interval=200`, `rwnd_clamp=1`) ; un
`/etc/config/qos-mt6000` existant ne les porte pas et reste valide (option absente =
valeur runtime laissee), ou on les ajoute par `uci set` / LuCI. Si `rc.local` pose encore
les memes parametres (bloc 999-741), le retirer apres migration pour que l'UCI soit seule
source de verite (comme pour les options Wi-Fi). Les replis `load_config` du script pour
une option absente restent les anciens defauts (`cake_mq`, `wash 1`, `rtt 30ms`, `overhead 38`,
`mpu 84`, etc.) par compatibilite ; le fichier livre pose les options live.

Wi-Fi : `rc.local` (S95) passe **apres** `S26qos-mt6000` et ecrase au boot les options
AQL / `aql_threshold` / `data_tx_count` / `airtime_flags` / `aqm` posees en UCI ; le hotplug
ieee80211 les reapplique quand le phy apparait, mais la derniere ecriture gagne. Poser
d'abord les options (valeurs de production dans le fichier livre : `wifi_aql custom`
2000/4000, `wifi_aql_threshold own`, `wifi_data_tx_count 15`, `wifi_vo_aggr 1`,
`wifi_airtime_flags 3`, `wifi_fq_quantum 1500`,
`wifi_fq_*`), **puis** commenter/retirer dans `rc.local` les lignes `aql_txq_limit`,
`aql_threshold`, `data_tx_count`, `airtime_flags` et `aqm` :

    grep -n -E 'aql_txq_limit|aql_threshold|data_tx_count|airtime_flags|/aqm' /etc/rc.local
    uci set qos-mt6000.global.wifi_aql='custom'
    uci set qos-mt6000.global.wifi_aql_low='2000'
    uci set qos-mt6000.global.wifi_aql_high='4000'
    uci set qos-mt6000.global.wifi_aql_threshold='own'
    uci set qos-mt6000.global.wifi_data_tx_count='15'
    uci set qos-mt6000.global.wifi_vo_aggr='1'
    uci set qos-mt6000.global.wifi_airtime_flags='3'
    uci set qos-mt6000.global.wifi_fq_quantum='1500'
    uci commit qos-mt6000

Le vecteur `qdma-autorate.main.wifi_ac_limits` (phy1) n'est pas concerne : qdma-autorate le
tient a chaque tick et qos-mt6000 laisse ce phy a qdma-autorate. `vo_aggr` n'existe qu'avec
le patch mt76 `9999-fs` (image suivante) ; sans lui, l'option est ignoree et journalisee.

Reglages systeme (`sys_*`) : le service `qos-mt6000-system` (S96, apres rc.local S95) prend
le pas sur les blocs `rc.local` equivalents au boot, et un rappel differe (`sleep 7`) bat le
rappel `taskset` differe de `rc.local`. Pour une migration propre (recommande) :
1. poser les options `sys_*` (valeurs de production dans le fichier livre) et
   `uci commit qos-mt6000` ;
2. activer le service et le rendre persistant au flash :
   `/etc/init.d/qos-mt6000-system enable` puis ajouter `/etc/rc.d/S96qos-mt6000-system` a
   `/etc/sysupgrade.conf` (meme principe que `S27qosmark`) ;
3. commenter dans `rc.local` les blocs equivalents (`xps_cpus` ifb4eth1, `rps_cpus`,
   `smp_affinity`, boucles `taskset`, filtre `skbedit queue_mapping`, creation de
   `/etc/hotplug.d/iface/99-mtk-rss-hash` remplacee par celle du paquet) ;
4. verifier : `qos-mt6000.sh system-check`, `qos-mt6000.sh system-status`.

## Retour arriere

    /etc/init.d/qos-mt6000 stop
    /etc/init.d/qos-mt6000 disable
    /etc/init.d/qos-mt6000-system disable
    cp -p /root/rc.local.avant-qos-mt6000 /etc/rc.local

## Tests

    sh package/qos-mt6000/tests/test-qos-mt6000.sh
    sh package/qos-mt6000/tests/test-mt6000-qos-script.sh
    busybox ash package/qos-mt6000/tests/test-qos-mt6000.sh "busybox ash"
    sh package/qos-mt6000/tests/test-qosmark.sh
    sh package/qos-mt6000/tests/test-qosmark.sh dash
    sh package/qos-mt6000/tests/test-qosmark.sh "busybox ash"

## mt6000_QOS-script : chef d'orchestre et queue setup scripts

Le paquet installe `/usr/lib/qos-mt6000/mt6000_QOS-script.sh`, chef d'orchestre
original (principe de `sqm-scripts` : orchestrateur + scripts de queue
interchangeables, sans copie de ses scripts). `qos-mt6000.sh` reste un shim
compatible pour les hotplugs, l'ACL LuCI et les commandes historiques.

- **Bibliotheque** : `lib/qos-mt6000-core.sh` (fonctions historiques),
  `lib/journal.sh` (journal tmpfs des actions).
- **Etapes** (`steps/`) : `10-preflight`, `20-root-qdisc`, `30-module-params`,
  `40-cake-tuning`, `50-ecn`, `60-dscp`, `65-cake-params`, `70-wifi`,
  `80-system`, `90-verify`. L'ordre de `start` est celui de l'ancien
  `do_start` ; `stop` garde la logique de propriete/ECN existante.
- **Queue setup scripts** : `queue-setup/cake_mq.qos` par defaut ; contrat
  `qs_validate`, `qs_plan`, `qs_apply`, `qs_teardown`, `qs_status`.
  Deux scripts fournis :
  - `cake_mq.qos` (defaut) : root cake_mq/cake/cake-wnd seul ;
  - `cake_ingress.qos` : root cake egress identique + shaping ingress via un
    IFB dedie `ifb4wan` (bande `option ingress_bandwidth`, defaut `unlimited`, converti en `100000Mbit` pour tc cake qui refuse `unlimited`),
    filtre `eth1 ingress prio 40 matchall mirred redirect ifb4wan` apres les
    filtres existants (ECN pref 1/2, bypass eBPF, mirred selectif ifb4eth1
    pref 10-27). Refuse un `ifb4wan` ou un pref 40 etranger avant tout tc ;
    `stop`/changement de script appelle `qs_teardown` de l'ancien script.
  Selection : `option queue_setup_script 'cake_mq'` dans
  `/etc/config/qos-mt6000` (onglet Root qdisc de LuCI, champ « Queue setup
  script »). Scripts utilisateur possibles dans
  `/etc/qos-mt6000/queue-setup.d/` (nom `[A-Za-z0-9_-]+`, verification
  `sh -n` avant chargement).
- **Nouvelles commandes** : `reload`, `plan` (dry-run sans ecriture),
  `verify`, `queue-setups list|show|validate`, `select <script>`,
  `journal show`. `stats` expose en plus `queue_setup` ;
  `queue_setups` valide le script avant tout `tc`.
- **Services** : S26 `qos-mt6000` et S96 `qos-mt6000-system` appellent
  `mt6000_QOS-script.sh` ; hotplugs Wi-Fi/RSS aussi ; `qosmark` reste un
  service separe proprietaire de sa table nft.
