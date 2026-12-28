# Chantier — QoS matérielle : cap de la file QDMA WAN (ouvert 08/12/2026)

## But
Obtenir un **pacing matériel du forwardé upload** (ce que cake ne peut pas : 0,07 % shappé), en
plafonnant la/les file(s) QDMA qui portent la sortie WAN. Cible observable : un débit d'upload
plafonné sans passer par le CPU, avec la latence sous charge mesurée avant/après.

## Faits de reconnaissance (08/12)
- **`999-9926` (qdma_tx_rate) et `999-9930` (mqprio shaper) sont dans l'image** : symboles
  `mtk_mqprio_shaper_set_queue/reapply/release` dans `/proc/kallsyms` ; module `qdma_rl` chargé,
  `mode=queue`, cap 2200 Mbit/s sur les files **3,4,5,6,8**. ⚠️ La doc qui les dit « non
  construits » est PÉRIMÉE.
- **Mesure du 22/11** (chantiers-clos §22/11 c) : sous cap file 3 = 1 Mbit/s, un flux **offloadé
  PPE** tombe à 750 kbit/s — les paquets throttlés sont bien ceux du flux PPE
  (`mtk_flow_set_output_device()` écrit `QID = 3 + dsa_port` dans IB2, la même valeur que
  `mtk_select_queue()`). **Le commentaire « offloaded flows never traverse QDMA TX queues » de
  `999-9926` est faux** (correction d'en-tête encore à écrire).
- **File WAN = q1, CONFIRMÉ le 08/12** : upload borné de `.230` vers `3.173.21.63:443`
  (Cloudflare) ⇒ entrée BND `ib2=0x00f08501` ⇒ **QID = ib2 & 0x7f = 1**. C'est la file à
  plafonner pour le montant forwardé.
- **Propriétaire des paramètres** : `qdma-autorate` **tourne** (pid vivant), `queues='3,4,5,6,8'`,
  `rate_mbps=2200`, `mode=queue`, `watchdog_ms=1000`, args `--start 2300 --floor 2200 --ceil 2400`.
  Tout changement externe des paramètres est réécrit par le watchdog ⇒ un test WAN doit passer
  **par le service**, pas par une écriture sauvage.
- Le forwardé upload **contourne cake** (0,07 %, mesuré 08/12) ⇒ c'est exactement le trou que ce
  chantier viserait.

## Questions à trancher (avant tout code)
1. **QID exact de la sortie WAN** (q1 ? q0 ?) — lecture de `ppe0/entries`/`bind` pendant un upload
   borné, ou code `mtk_flow_set_output_device()`.
2. Le cap q1 mord-il sur un flux **forwardé** (comme la mesure 22/11 sur lan) ou seulement sur le
   chemin CPU ?
3. Effet sur la latence : un cap sans AQM abaisse le débit ; le gain de bufferbloat dépend de ce
   que fait la Freebox en amont. À mesurer, pas à supposer.
4. Le cap WAN est-il compatible avec le mode `queue` de `qdma-autorate` (le service ne gère que
   les files LAN) ⇒ ajout d'une option `wan_rate` / `wan_queues`, ou second cap séparé ?

## Étapes proposées (chacune avec son GO)
1. **Lecture seule** : identifier le QID WAN (petit upload borné pendant la lecture de `ppe0`).
2. **Prototype borné** : coordination avec `qdma-autorate` (arrêt contrôlé ou option temporaire),
   cap q1 à **50 Mbit/s**, upload 20 Mo à 96 Mbit/s ⇒ le débit doit tomber à ~50. Puis cap levé
   et files LAN restaurées. **Fenêtre courte, rollback immédiat.**
3. **Mesure de latence** : upload à saturation réelle du cap (q1 à 850-880) avec mesure de
   latence avant/après — 2 passes (règle 17).
4. Si positif : intégration dans `qdma-autorate` (option `wan_*`), tests du paquet, dry-run,
   contre-expertise 2 axes, CI + flash. Aucun changement de code noyau n'est nécessaire.

## Risques et rollback
- **Cap persistant** (registres MAX_RATE) : toujours lever (`printf '<i> 0'`, jamais `echo`), les
  **16** files si nécessaire ; un cap oublié effondre le débit d'un port.
- **Watchdog** : `qdma-autorate` réécrit les paramètres toutes les secondes ⇒ ne pas écrire en
  dehors de son contrôle sans le stopper.
- **Arrêt du service** = interruption des caps LAN (2200) pendant la fenêtre ⇒ à faire sur GO.
- Rollback : `rate_mbps=0` (restaure les valeurs sauvées), redémarrage de `qdma-autorate`,
  vérification `reg` (`capped`, `rate_mbps`) et `queues`.

## Décision de cadre
Aucun patch noyau nouveau n'est requis : tout passe par `qdma_rl` + `qdma-autorate` déjà dans
l'image. C'est un chantier **config/service**, pas un portage. S'il aboutit, il ne remplace pas
cake (qui garde le local et les débuts de flux) : il ajoute le seul pacing possible du forwardé.

## 08/12 — changement de code PRÉPARÉ (non commité)
- **`qdma_rl` v4** : `wan=0|1` (défaut 0 ⇒ comportement actuel strictement inchangé) +
  `wan_rate_mbps` (q1 seule, indépendant de `rate_mbps`/`queues` qui continuent de refuser q1) ;
  q1 sauvegardée à l'insom, restaurée par `wan_rate_mbps=0`, `rate_mbps=0`, watchdog ou rmmod ;
  **watchdog PAR CÔTÉ** (`wd_lan_work`/`wd_wan_work`) ; `weight` ne touche plus q1 ; `reg` expose
  `wan`, `wan_capped`, `wan_rate_mbps` et une ligne `q1 WAN` (avec `sel`) ; avertit si q1 était
  déjà capée au chargement ; `queues_set` refuse tant qu'un cap WAN est actif.
- **`qdma-autorate`** : option UCI `wan_rate` (défaut 0) validée hors du bloc insmod (une valeur
  fautive ne coupe plus le shaping LAN) ; `wan=1` seulement si >0 ; watchdog porté à ≥2 s quand
  le cap WAN est actif ; keeper `/usr/sbin/qdma-autorate-wan` (PARAM surchargeable pour les
  tests, écriture toutes les 0,5 s avec repli 1 s, SIGTERM lève q1) ; attente/kill du keeper
  avant `rmmod` ; keeper ouvert seulement si `wan_rate_mbps` existe (vieux kmod).
- **Tests** : `tests/test-qdma-autorate-wan.sh` — 9 PASS / 0 FAIL (args, PARAM absent, écriture,
  levée sur TERM). `sh -n` rc 0 sur les deux scripts.
- **Contre-expertise 2 axes** : P1 « restore_all réécrivait le LAN sous cap WAN seul » et P1
  « watchdog partagé (keeper ré-armait le LAN) + période 1 s vs watchdog 1 s » corrigés ; P2
  appliqués (sel q1, weight q1, validation, keeper gardé, attente rmmod).
- ⚠️ **Non vérifié** : le silicium honore-t-il `MAX_RATE_EN` sur q1 avec `TX_SEL_V2=0` ? À
  prouver post-flash par A/B upload + `reg` (`q1 max_kbps`). Ne pas passer `wan_rate>0` avant.

## 08/12 — PREUVE MATÉRIELLE, puis ARMEMENT `wan_rate=850`

Flashé `r43297-5dd6fd83af` (qdma_rl v4 + keeper). Relevé post-flash : capacité présente et
**inerte** (`wan=0`, `wan_rate_mbps=0`, q1 `max_en=0`), keeper absent, config sans `wan_rate`.

**Preuves mesurées du 08/12** (borne d'upload 12 Mo/s, pas de saturation du lien) :
1. **Chemin CPU** : une connexion du routeur réellement placée sur txq 1 (identifiée par les
   compteurs `cake_mq` classe `8001:2`) passe de **105 → 34 Mbit/s** quand q1 est capé à 50 ;
   registres rendus à `orig=0x38140000` après levée. ⚠️ 34 ≠ 50 : fenêtre courte, non expliqué.
2. **Chemin forwardé PPE — la preuve qui manquait** : upload `librespeed-cli` depuis un PC LAN
   (Clouvider London). IPv4 **568,00 → 46,86 Mbit/s**, IPv6 **587,14 → 46,34**, download
   **inchangé** (1063/933). Cap 50, tenu ~46,5 (−7 %, overhead). Fenêtre 150 s, levée
   automatique vérifiée (`dmesg` : cap 992,99 s → lift 1142,83 s).
3. Le hashing de `mtk_select_queue` (patch `999-9915`) répartit le trafic **local** sur les
   16 txq au hasard (hash par socket) ⇒ un test local ne vise q1 que par chance ; q1 est la
   file **fixe** du forwardé PPE (`QID=1` dans IB2, mesuré 08/12).

**Décision de Christophe (08/12)** : armer en production.
- `uci set qdma-autorate.main.wan_rate='850'` + `uci commit` + `/etc/init.d/qdma-autorate restart`.
- Live après restart : `wan=1`, `wan_rate_mbps=850`, `wan_capped=1`, `q1 WAN val=0x38140d54
  max_en=1 man=85 exp=4 max_kbps=850000`, `watchdog_ms=2000`, keeper `qdma-autorate-wan 850`
  vivant, service `running`. Reste intact : `cake_mq` 850 wash sur eth1, `ifb4eth1` 2350
  ingress wash, cake LAN eth0, HFO 1/1, route `ecn_low`.
- Le plafond est **dur et global sur l'upload FORWARDÉ** (q1 fixe, `QID=1`). Le trafic **local**
  est haché sur les 16 txq (1/16 seulement passe par q1) et déjà borné à 850 par `cake_mq` : le
  cap ne le gouverne pas, cake s'en charge.
- **Rollback** : `uci set qdma-autorate.main.wan_rate='0'` ; `uci commit qdma-autorate` ;
  `/etc/init.d/qdma-autorate restart` (le stop lève q1 et `rmmod`). Backup d'origine :
  `~/retrait-qdma-autorate-20261208/qdma-autorate.bak-20261208` (hors routeur).
- **Persistance vérifiée au reboot** (08/12 19:29, uptime 0 min) : dmesg `saved q1 (WAN)` 27,9 s
  → `WAN q1 cap, 850 Mbit/s` 28,5 s → cap LAN 2300 à 31,6 s ; keeper neuf (PID différent),
  service `running`, `cake_mq` wash + `ifb4eth1` ingress wash + HFO 1/1 + route `ecn_low`
  intacts. Le cap se réarme **depuis la seule config**, sans intervention.
- **Speedtest post-armement** (`librespeed-cli --ipv4`, PC LAN, Clouvider) : 946,07 down /
  **571,35 up** ⇒ 850 **non exercé** : l'upload réel reste sous le plafond, qui est donc un
  garde-fou invisible en usage normal (il ne mord qu'en saturation, cas du test à 50).
- ⚠️ **Latence sous charge : NON MESURÉE.** Trois tentatives de saturation depuis le PC ont
  échoué côté lancement (aucun octet émis côté routeur) ; le test est abandonné à la demande
  implicite de Christophe. Ne pas conclure d'un gain de bufferbloat.

## 16/12 — `qdma-autorate` passé en `mode='scheduler'` (choix de Christophe)
Option UCI `qdma-autorate.main.mode='scheduler'` (avant : `queue` d'après les relevés) : les files
**3,4,5,6,8** partagent **un seul ordonnanceur** ⇒ `rate_mbps` est le cap **agrégat** (en `queue`,
chaque file avait le sien, agrégat = N × rate). `wan_rate='850'` (q1) reste indépendant.
Commentaire de config : « scheduler : les files partagent un seul ordonnanceur (agregat = rate_mbps) ».

**Relevé live `r43327` (16/12, lecture seule)** :
- UCI : `mode='scheduler'`, `queues='3,4,5,6,8'`, `wan_rate='850'`, `weight='5'`,
  `target='wired wifi'`, `wifi_ac_scale='50,75,100,100'`, `wifi_ac_limits='1500/3000,2500/5000,3000/6000,1500/3500'`,
  `watchdog_ms='1000'`, `args='--start 2300 --floor 2200 --ceil 2400 --cut-thresh 10 …'` ;
- `reg` : `mode=scheduler capped=1 rate_mbps=2300 wan=1 wan_capped=1 wan_rate_mbps=850 writes=30183 corrections=0 watchdog_ms=2000 trips=0` ;
- `tx_sch_rate[0]` : **`sch1 en=1 wfq=1 kbps=2300000`**, seul ordonnanceur actif (sch0/2/3 en=0) ⇒ cap agrégat appliqué ;
- q1 WAN : `max_en=1 max_kbps=850000` ; q3 `max_kbps=100000`, q5 `max_kbps=1000000`
  (vitesses de port), q4/q6/q8 `max_en=0` ;
- **`watchdog_ms` UCI 1000 vs module 2000** : ce n'est PAS un module non rechargé — l'init passe
  l'UCI à l'insmod puis force `2000` quand `wan_rate>0` (keeper q1 écrit chaque seconde, `qdma-autorate.init`
  l.188-196 : « keep the watchdog at >= 2 s so a busybox sleep jitter cannot trip it »).

**16/12 — `watchdog_ms` retiré de l'UCI** (`uci delete qdma-autorate.main.watchdog_ms` + commit) :
la valeur par défaut du script est déjà `2000` (`config_get WD main watchdog_ms 2000`), et l'init
force 2000 quand `wan_rate>0` ; l'option UCI à 1000 n'était jamais appliquée et prêtait à confusion.
Live après : `watchdog_ms` absent de `uci show`, module `2000`. Pas de restart (sans effet tant que
le module n'est pas rechargé, valeur identique). Backup `~/retrait-qdma-watchdog-20261216/qdma-autorate.avant` ;
`/etc/config/qdma-autorate` est dans `sysupgrade.conf`. Le défaut du paquet (`files/qdma-autorate.config`)
porte toujours `option watchdog_ms '2000'` (sans effet de bord).

**17/12 — `weight='10'` (choix de Christophe ; avant 5)** : `reg` montre `weight=10` sur
q3..q8. Flash `r43328-f88ca23378` vérifié : UCI sans `watchdog_ms`, `mode=scheduler`
`sch1 en=1 kbps=2300000`, q1 `850000`, `corrections=0 trips=0`, `overhead 18` sur `eth1` et
`ifb4eth1`, `999-9941` `rx_delay` lisible, `nload` présent, `upnpd` enabled=0/use_stun=1.
