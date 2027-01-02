# Santé du fork — contrat de périmètre (08/12/2026)

Autorité : ce document dit **ce que le fork fait réellement sur cette machine**, avec le domaine
de validité de chaque mécanisme. Il ne juge pas la santé du code ; il dit où le code s'exécute.
Rédigé après l'audit read-only du 08/12 (`r43296-9b3830cb09`, 6.18.56) et deux contre-expertises.
⚠️ **CORRIGÉ le 15/12/2026 — voir §10** : les mesures du 08/12 ont été faites **sous HFO** et
celles du 14/12 avec les filtres `ecn_ingress='clear'` qui **avalaient tout l'IP** (action
`pass`). La conclusion « résidu PPE / bypass en amont d'ifb4eth1 » est **PÉRIMÉE** : en SFO
avec `ecn_ingress='keep'` (ou `continue`), le `clsact` ingress d'`eth1` voit **~99,7 %** du
descendant. Les mentions « résidu » / « PPE » ci-dessous (l.14, 50-53, 73-74, 96-98, 268-271)
se lisent avec §10.

## 1. Contrat de périmètre

| Mécanisme | Site d'exécution | Domaine de validité | Classe de finalité | Témoin |
|---|---|---|---|---|
| HFO (PPE + WED) | matériel | **tout le forwardé** (LAN/WiFi ↔ WAN) | fonctionnalité (choix 07/10) | `ft flags offload`, `[HW_OFFLOAD]`, `ppe0/bind` |
| Chaîne DSCP PPE (`999-dscp-01/02`, `999-9933`) | matériel | forwardé HFO | fonctionnalité | `ib2[31:24]=0xb8` |
| `cake_mq` root `eth1` | logiciel | **trafic local + forwardé upload en SFO (99,7 %) + descendant hors ifb** | fonctionnalité | `Sent`, `overlimits`, knobs debugfs |
| `ifb4eth1` + `mirred` + `cake 8007:` | logiciel | **flux descendants ciblés** (UDP ciblés, TCP 3074/27015-27031, DSCP restauré 20-27 ; catch-all retiré 19/12) | fonctionnalité | `mirred Sent`, `ifb Sent` |
| `ifb-local-bypass` (BPF pref 5) | logiciel | trafic terminé sur le routeur | correctif | `mirred` ne bouge pas pour le local |
| `qdma_rl` cap (`mode=scheduler`, 16/12 ; ex-`queue`) | matériel | files **3,4,5,6,8** partagent **un seul** cap (`rate_mbps` = agrégat, q8 compris) ; `sch0` (WAN) : `wan_rate=850` sur q1 (PPE seulement ; en SFO le forwardé CPU sort q8..q15 ⇒ le cap q1 850 est inerte sur ce chemin, le cap agrégat sch1 couvre q8) | plafond LAN+PPE | `/sys/module/qdma_rl/parameters/reg` |
| `qdma_tx_dim` | matériel | Ethernet seulement (WiFi sans DIM) | fonctionnalité | `−20 %` IRQ TX |
| AQL | logiciel (RC) | WiFi descendant | fonctionnalité | 19/12 (choix de Christophe) : UCI `wifi_aql=custom` 2000/4000 (`phy0` 2000/4000), `phy1` VO 1250/2500, VI 1875/3750, BE/BK **2500/5000** (`wifi_ac_limits` statique) ; seuil `own` ⇒ 24000 (choix 23/12 ; auto 4800/6000 puis essai 5000/BE-BK 4000 reverté le 19/12) ; `data_tx_count=15` (retour stock 23/12) |
| BBRv3 + `ecn_low` | logiciel | sockets locales du routeur | fonctionnalité | `ss -ti version:3`, route `ecn_low` |
| `ecn_egress=keep` | — | egress `eth1` : aucun filtre de nettoyage | fonctionnalité | `ecn_egress='keep'` (10/12) |
| `ecn_ingress=keep` | logiciel | ingress `eth1` (WAN→LAN) | fonctionnalité | `keep` depuis 15/12 (variante B mirred sélectif, `rc.local` ; `clear` abandonné) |
| `dscp_restore` / `dscp_learn` | logiciel | paquets **washés** vus par cake — seul `ifb4eth1` (`wash`) ; root `cake_mq` = `nowash` | fonctionnalité (flux ciblés) | armés `Y`/`Y` ; depuis le mirred sélectif (15/12) `ifb4eth1` voit les UDP/jeux et les DSCP restaurés 20-27, donc `999-733` y agit sur ces flux (inerte sur root `nowash`, et le bulk CS0 ne l'atteint plus depuis le retrait du catch-all 19/12). `999-736` (`dscp_restore_nf`) est indépendant du `wash` : il restaure le DSCP des replies côté netfilter **et** dans le fast-path flowtable logicielle |
| `wnd_clamp` | logiciel | cake ingress au-dessus du débit | fonctionnalité | **désarmé** (`wnd_clamp=N`, UCI `qdisc='cake_mq'` — choix final 02/01/2027 après protocole A/B) ; le clamp ne se déclenche que sur drop COBALT/ECN dans `ifb4eth1` (flux ciblés mirredés, bulk CS0 hors site depuis 19/12) |
| Full Cone (`fc_map`) / clamp MSS | logiciel | chemin lent (`NF_STOLEN` exclu) | fonctionnalité | flux offloadés non réécrits ; ⛔ TTL 65 **absent** live (retiré volontairement, relevé 09/12) |
| mt76/mac80211 7.2 + lots | logiciel | WiFi | correctifs + fonctionnalités | TWT, EDCA, `apk list -u` 0 |

**Règle de lecture** : un mécanisme logiciel ne peut agir que sur les paquets qui traversent son
site d'exécution. Sous HFO, le forwardé ne traverse ni netfilter ni qdisc — il ne voit que la PPE.

## 2. Campagne de mesure du 08/12 (même boot)

Upload, même endpoint (`speed.cloudflare.com/__up`), plafond 12 Mo/s :

| Test | Payload | `eth1` tx | `cake_mq` root | Part shappée |
|---|---|---|---|---|
| Client WiFi → Internet (forwardé) | 100 Mo | +115 078 657 o | +79 725 o | **0,069 %** |
| Routeur → Internet (contrôle) | 10 Mo | +11 216 180 o | +11 173 217 o | **99,6 %** |

Download vers le client WiFi, 100 Mo :

| Test | `eth1` RX | filtre ingress | `mirred` pref 10 | `ifb4eth1` |
|---|---|---|---|---|
| v4 | +127,1 Mo | +95,6 Ko (prio 1) | +710 o | +920 o |
| v6 (`ecn_ingress=clear`, filtres prio 1/2) | +152,9 Mo | +101 Mo (prio 2) | **+852 o** | +1 104 o |
| v6 (`ecn_ingress=keep`, filtres retirés) | +132,8 Mo | — | **+77 085 o / 206 pkt** | +80 833 o |
| contrôle local (100 Mo terminés sur le routeur) | +112,1 Mo | — | +0 | +0 (bypass eBPF OK) |

**Conclusions mesurées**
- Forwardé upload : **hors de `cake_mq`** ; le contrôle local prouve que l'instrument compte.
- Forwardé download : **résidu de début de flux seulement** ; le bulk est déchargé dans la PPE.
  Le `+106 Mo mirred` du 03/12 est **une exception non reproductible** ; la règle est le résidu.
- Les filtres ECN ingress n'étaient **pas** la cause du non-shaping : les retirer ne rend pas le
  mirred (A/B du 08/12) ⇒ l'hypothèse « collision de prio » est réfutée comme cause dominante.
- `qdma_rl` : `mode=scheduler` (16/12, vérifié `r43327`) ⇒ un seul ordonnanceur `sch1` à **2 300 000 kbps** pour les files 3,4,5,6,8 (agrégat) ; q1 WAN plafonnée à **850 Mbit/s** (`wan_rate=850`).
- `InCEPkts=0` : aucun CE entrant, l'ECN n'a pas de stimulus sur cette ligne.

## 3. Ce qui est prouvé / partiel / inerte

**Prouvé actif** : cake_mq (local), chaîne DSCP PPE, BBRv3, Full Cone, DoT, mt76 7.2, cap QDMA,
DIM, clamp MSS, airtime (les deux lignes debugfs = 3), hairpin/bridger/XDP.

**Partiel** : `ifb4eth1` (résidu seulement) ; ECN (sans stimulus) ; `dscp_restore` (OFF) ;
`wnd_clamp` (inerte tant que cake ne voit pas le flux) ; `ecn_egress=clear` (utile sur le local) ;
`rx_dim_per_ring` (`999-9940`, 16/12, **non flashé**, off par défaut) — site : PDMA RX par
anneau (anneau 0 écrit aussi la moitié RX de QDMA), pas encore mesuré ; le mode par anneau a
été compilé/dry-run, témoin = registres `lro_rx1_dly_int + n` distincts selon la charge.

**Inerte déclaré** : SCS (fonction, mt7996) ; blocs sous WED (d1-d3, b8, ec) ; matériel absent
(MT7916, USB/SDIO, MLO, monitor, aarch64) ; chemins absents (`xt_FLOWOFFLOAD`, 498/501, 499,
730 sans émetteur L4S) ; sans stimulus (729, `cd`, `da`). **Inerte ≠ inutile** : ces patchs sont
classés correctif latent / portabilité et n'exigent pas de témoin runtime.

## 4. Décisions actées le 08/12

- **HFO conservé** (choix 07/10). Le forwardé n'est pas shappé ; c'est assumé.
- **`ecn_ingress='keep'`** (défaut image) : rétabli après l'A/B, sans effet mesurable sur le
  descendant, mais conforme au cadrage et sans raison de rester à `clear`.
- **`dscp_restore`** : son domaine (paquets vus par cake) ne verrait que le résidu.
  **Vérifié le 14/12** : `dscp_learn=1` + `dscp_restore=1` armés, client de test marqué EF qui
  télécharge 80 Mio ⇒ `tcpdump -i ifb4eth1` ne voit **aucun** paquet du flux (seulement STP/ARP
  du réseau Freebox) ; le root `cake_mq` étant `nowash`, `dscp_restore` n'y agit pas.
  **MAJ 14/12 soir** : essai `wash='1'` sur le root puis retour `wash='0'` ; les deux params
  restent armés `Y`/`Y` et persistés dans `rc.local` (essai de Christophe). Relevé ciblé
  21:41 : les flux des hôtes marqués `.230/.233` (`mark=128`, absents de la flowtable,
  `[OFFLOAD]` réservé à `mark=0`) ne passent toujours pas par `ifb4eth1` ⇒ le bypass du
  descendant est en amont de `ifb4eth1` (PPE/WED), indépendant du gate `ct mark`.
  **Essai `wash='1'` sur le root (même jour)** : relancé avec wash + `dscp_restore=1` —
  l'upload du client marqué EF sort d'`eth1` en **tos 0x0** avec `restore=0` **comme** avec
  `restore=1` : le code de `999-733` exige `cake_redirected_from_ingress(skb)`
  (`skb->redirected && skb->from_ingress`), donc seuls les paquets mirredés vers un ifb sont
  restaurés ; le root (egress natif) n'est jamais concerné. `wash='0'` rétabli, params à 0.
- **Pas de SQM, pas de WED non-mainline.**
- Le shaping du forwardé n'est plus un objectif ; le seul levier restant est côté PPE
  (`hw_ppe.qos`, PR #24806, installé mais non utilisé) — chantier à ouvrir sur décision.

## 5. Questions ouvertes héritées

- Doc/live tranchés : AQL **2500/8500 + seuil 10000**, canal 5G **116**, `qdma_rl` **scheduler** (16/12),
  airtime **3** (valeur lue), `ecn_ingress` **keep**.
- Trois mesures descendant divergentes (23/11, 25/11, 03/12) : **résolues** — la règle est le
  résidu PPE ; le 03/12 est l'exception.
- Propriété fragmentée du datapath : root = `qos-mt6000`, ifb/ingress/BPF = `rc.local`,
  cap = `qdma-autorate`. Hygiène à traiter (incidents 02/12, 23/11), sans gain de shaping.

## 6. Méthode de classement (règles 22/23)

Chaque série portée est classée à la commit : **sécurité / correctif latent / portabilité /
fonctionnalité**. Le témoin est celui de la classe — une classe « portabilité » n'exige aucun
témoin runtime. Aucun patch n'est écarté ni élagué sur une mesure ; l'élagage éventuel se décide
sur « sans porteur **et** sans dépendant », après tri sécurité et graphe de dépendances.

## 7. Campagne du 09/12 — gate du flowtable (options fw4 `004`)

Sonde encadrée : 5 Mio (puis 50 Mio) en upload vers `speed.cloudflare.com`, `--limit-rate`,
compteurs `eth1 tx_bytes` vs `cake_mq` root. Les trois bras, même sonde :

| Bras | Réglage | Δ cake / Δ tx | Témoin |
|---|---|---|---|
| **A** | HFO nu (avant la campagne) | **0,77 %** | `ft` `flags offload` ; le flux part au PPE |
| **B1** | `flow_offloading_hw='0'` | **99,7 %** (paquets 3 965 = 3 965) | l'upload forwardé **traverse cake** en SFO |
| **B2** | B1 + `flow_offloading_bulk='1'` | **99,75 %** | gate actif (flux `[OFFLOAD]` en conntrack) mais **sans effet sur cake** : en SFO, `dev_queue_xmit` passe la qdisc qu'on soit déchargé ou non |
| **C** | `hw='1'` + `bulk='1'` | **13,8 %** sur 50 Mio | gate sous HFO : le bulk bascule au PPE (attaches 6→8 en cours de transfert) et cake gèle (54 Kio pour 15,6 Mo après bascule) |

**Enseignements.**
- Le gate ne change rien en SFO : il ne sépare les chemins que lorsque le PPE décharge.
- Sous C, la bascule PPE n'arrive pas au seuil de 256 Kio : **2,8 à 7,7 Mo** s'écoulent avant
  elle (délai variable de liaison). Cake voit cette fraction d'avant-bascule + les petits flux.
- La protection des flux **marqués** (intérêt réel du gate) suppose des marquages vivants :
  `qosmark` ne marque que `.218`/`.228`, **absents du LAN** ⇒ en `bulk` seul, tout est CS0.
- Résidus mesurés : après bascule, d'anciennes attaches PPE survivent quelques minutes
  (`flags offload` retiré n'éteint pas les flux déjà liés).

**État retenu le 09/12 (choix de Christophe)** : **C actif** (`flow_offloading='1'`,
`_hw='1'`, `_bulk='1'`), le temps d'évaluer le ressenti. Rollback :
`uci delete firewall.@defaults[0].flow_offloading_bulk` + `uci commit firewall` +
`/etc/init.d/firewall restart` (retour HFO nu). Snapshot de config :
`~/retrait-qos-gate-20261209/firewall.C-gate-20261209`. Options restantes à essayer :
`flow_offloading_dscp0='1'` (n'offloder que CS0 — exige du marquage réel) et
`flow_offloading_ctmark` (masque sur `ct mark`).

**Test `dscp0 + bulk` du 09/12 — défaut trouvé dans le patch `004`, corrigé.** Marquage
temporaire CS4 de `192.168.8.230` (règle `nft` ajoutée puis retirée ; compteur : 501 paquets
marqués, classés en tin **Voice** par cake — `diffserv4` index 32 → 3). Le flux marqué a
**quand même** été déchargé (`[HW_OFFLOAD]`, `[OFFLOAD]`). Cause : les règles combinées testaient
le DSCP **du paquet courant** contre un compteur d'octets **d'une direction du conntrack** — les
paquets de descente cs0 matchaient la règle « original » dès que l'upload dépassait le seuil.
Correctif (commit `5b6286f4f6`) : `ct direction original` / `ct direction reply` dans les règles.
Validé par dry-run sur `bac1d656…` et `nft -c` (ip, ip6, variante `ct mark`). À re-tester après
flash : attendu = aucun `[HW_OFFLOAD]` sur le flux marqué, cake voit 100 % de l'upload marqué.
⚠️ Tant que l'image n'est pas flashée, `dscp0='1'` est actif mais **ne protège aucun flux**.

### Test du 13/12/2026 — le gate protège-t-il vraiment ? (`r43310`, SFO)
Client de test jetable : netns + veth dans `br-lan`, IP `192.168.8.250`, 40 Mio vers
`speed.cloudflare.com` à chaque bras ; marquage en `prerouting mangle` (table `marktest`
temporaire, supprimée après). Vérifications par `conntrack -L` (`[OFFLOAD]`, `mark=`) et
`tcpdump -i eth1` (`tos 0x80` = CS4).

| Bras | Réglage | Flux | `[OFFLOAD]` |
|---|---|---|---|
| A | aucun marquage (état d'alors : `bulk` + `dscp0`) | 40 Mio, `mark=0` | **oui** |
| B | + `ip dscp set cs4` sur l'**upload** (cs4 vérifié sur eth1) | 40 Mio | **oui** — la descente arrive **CS0** ⇒ la règle « reply » décharge quand même |
| C | + `ct mark set …｜0x80` et `flow_offloading_ctmark='128'` | 40 Mio, **`mark=128`**, `[ASSURED]` | **non** |
| D | même config que C, flux **non** marqué (témoin) | 40 Mio, `mark=0` | **oui** |

**Enseignements.**
- **`dscp0` seul ne protège pas** un flux quand une seule direction est marquée : le DSCP est lu
  sur le paquet courant, et la descente CS0 suffit à satisfaire la règle « reply ». (L'attendu du
  09/12 « aucun `[HW_OFFLOAD]` sur le flux marqué » vaut pour un marquage **bidirectionnel** —
  c'est ce que fait `qosmark`, qui marque `saddr` **et** `daddr` de `.218`/`.228`.)
- **Le masque `ct mark` protège réellement**, sur les deux directions (le mark est porté par le
  conntrack) — c'est le seul mécanisme garanti.
- **État appliqué le 13/12 (choix de Christophe)** : `flow_offloading_ctmark='128'` posé en UCI
  (`uci commit firewall`, fw4 rechargé ; backup `/etc/config/firewall.bak-20261214`). ⚠️
  **Inerte sans producteur** : rien ne pose aujourd'hui de `ct mark` (qosmark = DSCP seul ;
  `.218`/`.228` absents). Rollback : `uci delete firewall.@defaults[0].flow_offloading_ctmark` +
  `uci commit firewall` + `/etc/init.d/firewall restart`.
- Rappel SFO : le gate ne change rien à cake (B2, 09/12) — son effet est CPU/netfilter.


## 8. Campagne du 09/12 (soir) — bascule SFO : latence download Wi-Fi

**Symptôme (Christophe)** : bufferbloat A persistant sur Waveform depuis sa station Wi-Fi
160 MHz — ↓ Active **+22,9 à +30 ms** méd, 95e 61-93, pics **140-306 ms**, jitter 12-16.

**Faits mesurés**
- HFO/WED : pendant un téléchargement à ~700 Mbps, la file mac80211 de la station est à
  **4 µs** — le descendant déchargé est injecté côté firmware, **hors des files du host**.
  Le démon `qdma-autorate-aql` voit `depth=0` en permanence et reste au plafond ; ePPing voit
  `flows=0` (même aveuglement). Ping AP sous charge : **6,2 ms moy / 24,8 max** (0,8 au repos).
- SFO : la même mesure donne **BE 1080 µs** dans mac80211 ⇒ AQL a prise, le démon peut border
  la file vers sa cible de 2 000 µs. `ft` sans `flags offload` (témoin).
- Waveform, même poste, une passe par bras (variance réelle) :

| Bras | Débit ↓ | Médiane ↓ | 95e ↓ | Max ↓ | Jitter ↓ |
|---|---|---|---|---|---|
| HFO (02:0x, AQL width-aware gelé) | 917 | 22,9 | 78,9 | 305,7 | 15,8 |
| HFO option C (3 passes) | 813-1074 | 20,3-30 | 42-93 | 64-140 | 8,4-15,8 |
| **SFO** | **964,8** | **13,2** | **34,3** | **89,2** | **7,4** |

- ⚠️ Le « coût 4-5× du mirred+ifb » (140-240 Mbps, 02/12) **ne se reproduit pas** : 965 Mbps
  en SFO avec ifb+mirred actifs ⇒ mesure du 02/12 **périmée** pour la config courante.
- Non concluant : l'A/B AQL width-aware (gelé vs démon), une passe par bras — la latence
  variait plus entre deux passes HFO identiques qu'entre les bras. Les valeurs width-aware
  sont désormais portables par le code (commit `d20fd52c69`, option `wifi_ac_limits`).

**Décision (Christophe, 09/12)** : régime **SFO** conservé (`flow_offloading_hw='0'`,
déjà persisté UCI), **validé au reboot** (09/12 23:22) : `flow_offloading_hw=0`, `ft` sans
`flags offload`, cap q1 850 réarmé, AQL rendu au fichier de boot puis à la boucle du démon.
Le gate `004` (`bulk`/`dscp0`) reste posé mais **inerte en SFO** ; son re-test CS4 après flash
est **sans objet tant qu'on reste en SFO** (il ne redevient utile qu'en HFO).
Backup config : `/etc/config/firewall.bak-20261209-sfo` (routeur). Rollback vers HFO :
`uci set firewall.@defaults[0].flow_offloading_hw='1'` + commit + restart.
⚠️ Ouvert : `/tmp/qdma.log` du contrôleur wired ne se réécrit plus après un restart du
service (dernière entrée figée) — instrument à réparer, sans effet sur le datapath.

**Suite — flash `r43303-d20fd52c69` + `wifi_ac_limits` statique (10/12 01:35).** L'option
`wifi_ac_limits='1500/3000,2500/5000,3000/6000,1500/3500'` (commit `d20fd52c69`, flashée) tient
le vecteur width-aware à chaque tick (`limits re-posed`), sans SIGSTOP. Waveform, station Wi-Fi,
`aql_threshold` resté à **10000** (le 24000 du fil n'a pas été posé) :

| Bras (SFO) | Débit ↓ | Médiane ↓ | 95e ↓ | Max ↓ | Jitter ↓ |
|---|---|---|---|---|---|
| AQL adaptatif (démon `base × scale`) | 964,8 | 13,2 | 34,3 | 89,2 | 7,4 |
| **AQL statique width-aware** | **1132,8** | **11** | **18,7** | **27,1** | **3,3** |

⇒ État retenu (Christophe, 10/12) : **SFO + `wifi_ac_limits` statique**, seuil AQL à 10000.
Rollback : `uci delete qdma-autorate.main.wifi_ac_limits` + commit + restart. Backups (archivés
hors ligne le 10/12 dans `~/retrait-sfo-20261209/`, puis supprimés du routeur — règle 20) :
`firewall.bak-20261209-sfo`, `qdma-autorate.bak-20261209`, `qdma-autorate.bak-20261210`,
`CLAUDE.md.bak-20261209`.

## 9. Campagne 10/12 — témoin comportemental de `954`/`955` (conntrack fast-path)

**But** : produire le fait observable annoncé pour le lot MilkFlint 707/709 (attach du
`flow->ct` aux skbs du fast-path) — « deux IP LAN en upload, 1 flux vs 4 : cake répartit
50/50 si l'équité par hôte voit les IP d'origine, 20/80 sinon ».

**Protocole** (temporaire, restauré) : deux IP sur la même station Wi-Fi du PC
(`192.168.8.230` + `192.168.8.240`), 2 curls POST (25 s) sur `.230` vs 8 sur `.240`.

| Configuration de cake (eth1 root) | Débit total | Part `.230` (2 flux) | Part `.240` (8 flux) |
|---|---|---|---|
| `cake_mq` 850 `srchost` (live) | < 850 (Wi-Fi borne) | — | — (cake ne mord pas) |
| `cake_mq` 500 `dual-srchost` | ~500 | — | 20/80 |
| **`cake` 300 `dual-srchost`** (mord : 263) | 263 | **41 %** | 59 % |
| **`cake` 300 `srchost`** (mord : 256) | 256 | **44 %** | 56 % |

**Conclusion** : aux conditions où cake mord réellement, le mode de flux (`srchost` vs
`dual-srchost`) est **indiscernable** (41/59 vs 44/56) — ni 50/50 (équité par hôte) ni 20/80
(équité par flux). Les deux IP sont **la même station Wi-Fi** (un seul MAC, un seul partage
d'airtime) : le planificateur Wi-Fi, qui borne à ~480 Mbps, décide de la répartition en amont de
cake. **Le témoin comportemental de `954`/`955` n'est PAS productible avec cette topologie**
(deux IP = un poste = une station) ; le lot reste validé par la fidélité amont, le refcount et la
BTF, **témoin comportemental : non produit** (réserve documentée dans `patches-fork.md`).
⚠️ Corollaire : un test d'équité par hôte exige **deux postes Wi-Fi distincts** (ou du filaire).
⚠️ Le 20/80 du slow path (`dual-srchost`, offload coupé) — éq. par flux attendue — **n'est pas
reproduit** en fast-path+SFO ; il ne discrimine donc pas le patch.

**Restauration** (faite, vérifiée) : `qdisc='cake-wnd'`, `flow_isolation='srchost'` **à la
restauration du 10/12** — ⚠️ le live du 11/12 porte **`dual-srchost`** (root `cake_mq` +
UCI, relevé après flash `r43310`), et `bandwidth='850Mbit'` ; reload ⇒ `cake_mq 850 diffserv4 nat dual-srchost **nowash** … rtt 10ms…` ;
`flow_offloading='1'` + `_hw='0'`, `ft` **sans** `flags offload` (`fb` cosmétique seul) ;
IP secondaire retirée ; `/tmp` nettoyé ; backup `qos-mt6000.bak-20261210` archivé
`~/retrait-qos-mt6000-test-equite-20261210/` puis supprimé du routeur (règle 20).
⚠️ **Dérive doc/live constatée (non corrigée, hors périmètre)** : live `ecn_egress='keep'` /
`ecn_ingress='clear'` alors que `CLAUDE.md` porte l'inverse ; live `v2_spare_pct='100'` /
`tin_cap='100'` vs 50/75 documentés.

## 9. Restauration DSCP en descente — étude et patch `999-736` (14/12/2026 soir, non flashé)

Constat : en SFO, le forwardé descendant passe majoritairement par la PPE et n'atteint ni
`eth1` ingress/`ifb4eth1` ni une cake `wash` ; `dscp_restore` de sch_cake (`999-733`) n'a donc
pas de site. Même les flux des hôtes marqués (`ct mark 0x80`, exclus de `flow add @ft`) ne
traversent pas `ifb4eth1` (relevé 21:41 : 1,18 Mo / 19 217 pkt, ~61 o/pkt de contrôle).

Sites de restauration retenus, là où les paquets descendants passent réellement :
- **chemin lent** (flux non déchargés, débuts de flux) : hook `POST_ROUTING` dédié
  `nf_conntrack_dscp_restore`, priorité `NF_IP_PRI_MANGLE - 20` (avant les règles mangle
  postrouting : un marquage explicite des replies garde le dernier mot) ;
- **fast-path flowtable logicielle** (flux déchargés) : `nf_flow_offload_forward()` /
  `nf_flow_offload_ipv6_forward()`, à côté de `nf_flow_dscp_learn()`.
Dans les deux, direction **reply** seulement : remet le DSCP que la direction originale a
quitté avec (`ct->dscp[IP_CT_DIR_ORIGINAL] & 0x3f`, appris par `953`, qui pose désormais un
**bit de validité** `NF_CT_DSCP_LEARNED = 0x80` en bit 7 ; `nf_ct_get_peer_dscp()` masque
`0x3f`), via `ipv4_change_dsfield()/ipv6_change_dsfield()` avec `INET_ECN_MASK` (ECN
conservé, `CHECKSUM_COMPLETE` IPv6 ajusté, `skb->priority` IPv4 lent recalculé via
`rt_tos2priority` si `IPSKB_FORWARDED` + `ip_fwd_update_priority`). **Sautés** : original
jamais appris (0 n'est pas un marqueur à écrire), connexion ouverte depuis le WAN avec
DNAT (`IPS_DST_NAT_BIT` : port-forward/hairpin, l'original est le côté distant), ICMP
related, chemin bridge de la flowtable. Paramètre noyau `dscp_restore_nf` (nf_conntrack,
défaut off, static key ; hors tension : un hook postrouting de plus ne fait qu'un test de
clé) **et** `dscp_learn` requis. Le paquet restauré est vu par bridge, ports LAN,
`cfg80211_classify8021d()` / `qos_map_set` (EF 46 → UP6/AC_VO) et AQL. **Limites** :
HFO/PPE hors de ces hooks ; paquet bridgé non routé seulement si `br_netfilter` +
`bridge-nf-call-ip[6]tables=1` (0 ici) ; tout hôte LAN peut faire revenir son marqueur
d'upload en EF sur ses downloads (UP6/AC_VO, tins CAKE).
**Patch** : `target/linux/generic/hack-6.18/999-736-netfilter-restore-the-peer-DSCP-on-forwarded-replies.patch`
(contre-expertise 14/12 : P1 validité + DNAT, P2 checksum/priorité/écrasement mangle/bridge ;
`953` modifié pour le bit de validité). Rejeu sur baseline 6.18.66 + pending flowtable
675-15/708/717/719-02 + 953/954/955 : **0 offset / 0 fuzz**. **Corrigé, commité `205b38f21c`
(amend de `a1ae9da15b`, 14/12), NON compilé.** Témoin à faire après flash : `dscp_learn=Y` + `dscp_restore_nf=Y`, requête
marquée EF depuis un poste LAN **non qosmark** → `tcpdump` sur `br-lan`/`wlan` montre la
réponse en DSCP EF, et UP Wi-Fi 6/AC_VO.
Alternative sans code noyau (non retenue pour « tous les flux ») : exclusion flowtable par
hôte (`ct mark`) + `tc action ctinfo dscp` en egress LAN/Wi-Fi (ne couvre que le chemin lent).

## 10. CORRECTION DU 15/12/2026 — le clsact ingress voit le descendant en SFO

**Ce qui était faux.** Deux artefacts se sont cumulés :
- la campagne du 08/12 était sous **HFO** (`ft flags offload`) : le forwardé était dans la PPE,
  ce qui a fait écrire « résidu du descendant » ;
- le 14/12 comme le 15/12 tôt, les filtres `ecn_ingress='clear'` de `qos-mt6000` (eth1 ingress
  pref 1 IPv4 / pref 2 IPv6) finissaient par l'action **`pass`** (`TC_ACT_OK` = fin de la
  classification) et consommaient **tout l'IP** avant pref 5 (`bpf` local-bypass) et pref 10
  (`mirred`) : `ifb4eth1` ne recevait que ARP/STP. Les 1,18 Mo / 19 217 pkt du relevé 21:41
  étaient ce contrôle, pas un « bypass PPE ».
- Le noyau appelle bien `sch_handle_ingress()` (clsact) **avant** `nf_ingress()` (flowtable) ;
  en SFO, la PPE ne décharge pas (mesuré 09/12 : B1 99,7 % de l'upload forwardé dans cake).

**Mesures.** `continue` au lieu de `pass` (ou `ecn_ingress='keep'`) : `eth1_rx` 4 842 vs
`ifb_rx` 4 826 sur 10 s = **99,7 %**. Le mirred `pref 10` + `ctinfo dscp 0xfc000000 0x01` voit
alors l'IP (STUN UDP 3478 : `DSCP set` 1 → 4, `cake 8007` Voice +6 pkt).

**Coût débit descendant (librespeed `--server 50` Frankfurt, script pty)** :

| Config | Down v4 / v6 (Mbit/s) |
|---|---|
| Rollback (`ecn_ingress='clear'`, `pass`, IP hors ifb) | **1 047-1 083** |
| `ecn_ingress='keep'` + mirred + ctinfo (tout l'IP) | 391 / 251 |
| mirred seul sans ctinfo (tout l'IP) | 202 / 182 |
| `continue` + tout l'IP vers ifb | 180-329 |
| mirred sélectif + ctinfo (DSCP marqué seulement, `keep`) | 650-904 / 525-862 |
| même, sans `ctinfo` (référence sans restaurer le DSCP) | 980 / 930 |
| ifb avec `fq` + mirred catch-all | 671 / 810 |
| cake `rtt 100ms` / allégé (`nowash`, sans ack-filter, `nonat`) | 281-444 / 365-517 |

⇒ le facteur dominant est **le coût CPU du chemin `mirred`→`ifb4eth1`→`cake`** (une seule cake,
verrou global, un cœur A53 ; ingress via ifb 20-40 % plus cher), pas `ctinfo` ni le `pedit`.
L'upload reste ~500-590 Mbit/s (plafond serveur).

**Mirred sélectif (prototype live 15/12, non persisté)** : pref 5 `bpf` local-bypass ; pref 10
`u32 match u32 0 0 action ctinfo dscp 0xfc000000 0x01 action continue` ; pref 20-27 `u32`
(TOS IPv4 / tc IPv6 masque DSCP) → `mirred egress redirect dev ifb4eth1` pour EF/CS4/AF41/CS1
seuls ; CS0 (bulk) contourne l'ifb. Fonctionnel (sonde STUN : pref 20 `Sent 1 pkt`, ifb Voice
+1) mais **−25 à −40 %** de débit descendant vs rollback ⇒ coût du seul `ctinfo … continue`
évalué sur **tout l'IP**.

**Variante B (testée 15/12, PERSISTÉE) — retenue** : `ctinfo` limité à **UDP** —
pref 10 `protocol ip u32 match ip protocol 17 0xff` + pref 11 `protocol ipv6 u32 match u8 0x11
0xff at 6`, tous deux `action ctinfo dscp 0xfc000000 0x01 action continue` ; pref 20-27 et
`ecn_ingress='keep'` inchangés. Le bulk TCP (443) ne fait plus de lookup conntrack. Mesures
librespeed `--server 50 --no-upload` : **1 115 / 1 072 Mbit/s v4**, **1 038 / 1 103 v6** (2 tirs
chacun) = niveau du rollback (1 047-1 083). Témoin UDP : sonde STUN `.230` → port 3478
(`stun.bcs2005.net`) : `ctinfo DSCP set` 0→1, pref 20 `Sent` +2, `cake 8009` intact. Limite :
un flux **TCP** ciblé (jeu 3074 / 27015-27030) n'est pas restauré tant qu'un filtre `ctinfo`
TCP ciblé sur ces ports n'est pas ajouté (le TCP 443 doit rester hors lookup).
**Persistance 15/12 soir** : `rc.local` l.143-163 (sauvegarde `rc.local.bak-20261215-b`
archivée `~/retrait-rc-local-20261215/`) installe pref 10/11 (UDP) + pref 12-15 (TCP sport
3074, 27015, 27016/0xfff8, 27024/0xfff8 → 27015-27031) + pref 20-27 (mirred) si `pref 27 u32`
absent ; `qos-mt6000.global.ecn_ingress='keep'` (UCI commité, `/etc/config/qos-mt6000` dans
`sysupgrade.conf`). Vérifié : 4 filtres TCP ciblés `Sent 0` pendant un download 1 085 Mbit/s
(bulk TCP 443 hors lookup) ; `sh -n` OK ; `/etc/rc.local` dans `sysupgrade.conf`.

**18/12/2026 — catch-all bulk pour 999-741** : ajout de pref 30 (`protocol ip u32 match u32 0 0
action mirred ... ifb4eth1`) et pref 31 (`protocol ipv6` idem) dans `rc.local`, après pref 20-27,
pour que le bulk CS0 descendant traverse `ifb4eth1` et alimente `rtt_track`/`rwnd_clamp` ; pref 5
`bpf` et pref 10-27 inchangés. Témoin : `ifb4eth1` 24 258 pkt, `rtt_stats wan=1603 lan=1627
syn=32`, `rtt_conns` clamp non nuls, `rwnd_stats start=37 rewritten=0` (trafic léger).

**19/12/2026 — catch-all RETIRÉ (régression débit single-flow)** : A/B librespeed single-flow
(Frankfurt, `--no-upload`) — catch-all présent : IPv4 211,14 / IPv6 478,30 Mbit/s ; retrait
seul de pref 30/31 : IPv4 **954,11** / IPv6 **1 032,39** Mbit/s. Cause : le bulk CS0 passait
par `ifb4eth1`/`cake_mq` (un flux = une file/cœur A53). Le catch-all est supprimé de `rc.local`
et à chaud (`pref 30/31` absents) ; le bulk CS0 ne traverse plus `ifb4eth1` ⇒ 999-741 ne voit
plus que les flux ciblés (jeux/DSCP). AQL remis en adaptatif puis **état final 19/12** :
`rc.local` `2500/5000` + `aql_threshold=6000` (puis choix de Christophe 19/12 : seuil **5000** et vecteur `wifi_ac_limits='1250/2500,1875/3750,2500/4000,2500/4000'`)
(`phy1` VO 1250/2500, VI 1875/3750, BE/BK 2500/5000 ; `phy0` 2500/5000 ×4) — Waveform grade A,
↓ +6 ms (méd 9,5 ; 95e 16,8), ↑ +6 ms, 1 029,8/529,8 Mbit/s. Archive : `~/retrait-rc-local-catchall-20261219/rc.local.avant` (avec
catch-all, md5 `aa66f058…`) → `rc.local.apres` (sans, md5 `03a806a0…`).

**Recherche web/orchestrator 15/12** : verrou global de `sch_cake`, plafond A53 ~500-700
Mbit/s, pas de gain ifb multiqueue / cake_mq sur MediaTek (essai 11/09 déjà négatif), et la
PR openwrt **#27039** réduit le coût par paquet de cake (dither par tin, slack du watchdog,
saut de dissection, fallback fraglist).

**Portage PR #27039 (15/12, arbre de travail, non compilé, non commité)** :
- `backport-6.18/654-01-v7.4-…cow-head-on-tcp-fraglist-fallback-to-skb_segment.patch` et
  `654-02-v7.4-…fraglist-cannot-satisfy-checksum.patch` (upstream, 0 offset sur 6.18.66) ;
- `pending-6.18/714-…-fraglist-segments-get-the-head-s-TTL-and-TOS.patch` **ré-ancré** (0
  offset / 0 fuzz après 654-01/02, qui s'appliquent avant dans l'ordre backport→pending) ;
- `hack-6.18/999-737-net-sched-sch_cake-dither-the-flow-quantum-from-a-per-tin-generator.patch`
  (= 730-02, `prandom` par tin, contexte ré-ancré sur la série fork) ;
- `hack-6.18/999-738-net-sched-sch_cake-skip-the-dissection-for-a-packet-of-an-active-flow.patch`
  (= 730-03 rebased : `cake_nat_lookup()` avant dissection ; avec 999-731 (hachages hôtes
  différés) le test `cake_flow_active()` de l'amont est sans objet — un paquet sans tuple
  conntrack en mode nat saute la dissection ; `cake_host_hashes()` fait sa lookup elle-même) ;
- **730-01 (slack)** : non porté, le fork a déjà **999-725** (slack configurable `wake_slack_us`
  défaut 300 µs + cap tick cake_mq) — équivalent fonctionnel, mécanisme différent de la borne
  amont (1/8 target, 100 µs).
- **`701-05` porté le 23/12** (`backport-6.18/701-05-…fix-unintended-tin-override-with-.patch`, upstream) : les enfants `cake_mq` (handle 0) laissaient `rt_tos2priority` (majeur 0) voler le tin ; ré-ancrage `999-733` + décalage des en-têtes des patches suivants, DRY-RUN 0 offset / 0 fuzz. `701-04` (annotation RCU) **non porté**, pas requis (`sch->parent` immuable, aucun déréférencement RCU dans 701-05) ; `728-01/02` sans objet ici, `716` couvert par `960/961` ; 708, 709 restent écartés. ⚠️ rollback : retirer 701-05 exige de retirer la ligne `handle = q->is_shared ? …` du contexte de `999-733`, sinon il échoue.
Gain réel sur A53 à mesurer après flash (CI seulement).

**PR #26244 (LTe, 27/10, OUVERTE, non fusionnée) vérifiée** : le fork n'a **aucun** des deux
correctifs — `pending-6.18/732-06-…unshare-fraglist-before-tx.patch` (`skb_unclone` du parent +
clone/COW des enfants avant TX fraglist) et `732-07-…unwind-tx-dma-on-error.patch` (boucle
`err_dma` qui saute `state.txd` / enveloppe le ring, fenêtre non mappée si `mtk_tx_map_info`
échoue). Notre `732-05` porte le même `skb_cow_head(cur_skb, header_len)` dans la boucle sans
`skb_unclone`, et notre `732-01`/`732-05` la même boucle `err_dma`. Exposition réelle dès
qu'un paquet cloné (mirred, bridge) part en TX fraglist ; portage à décider (dépend de la
révision de `732-05`).


**18/12/2026 soir — retour mode adaptatif (choix de Christophe)** : `wifi_ac_limits` retiré de
l'UCI, `wifi_ac_scale='50,75,100,100'` actif sur base 2500/8500 ; `phy1` VO 1250/4250,
VI 1875/6375, BE/BK 2500/8500, `phy0` défauts 2500/8500, seuil 10000. Le vecteur statique
`1500/3000,2500/5000,3000/6000,1500/3500` n'est plus le live (rollback dans
`systeme-routeur.md` §18/12 soir).
