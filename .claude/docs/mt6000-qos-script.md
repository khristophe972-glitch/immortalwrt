# mt6000_QOS-script (chantier qos-mt6000)

## Principe
Chef d'orchestre original du GL-MT6000 QoS, inspire du principe de `sqm-scripts`
(orchestrateur + scripts de queue selectionnables) sans copie de ses scripts.
`qos-mt6000.sh` reste un shim de compatibilite (hotplugs, ACL LuCI, appels historiques).

## Fichiers (paquet `qos-mt6000`)
- `files/usr/lib/qos-mt6000/mt6000_QOS-script.sh` : CLI et orchestration.
- `files/usr/lib/qos-mt6000/lib/qos-mt6000-core.sh` : bibliotheque issue du script
  historique (meme comportement, dispatch retire).
- `files/usr/lib/qos-mt6000/lib/journal.sh` : journal tmpfs (`QOS_JOURNAL` ou
  `${QOS_OWNER%/*}/qos-mt6000.journal`).
- `files/usr/lib/qos-mt6000/steps/` : 10-preflight, 20-root-qdisc, 30-module-params,
  40-cake-tuning, 50-ecn, 60-dscp, 65-cake-params, 70-wifi, 80-system, 90-verify
  (ordre historique de do_start conserve).
- `files/usr/lib/qos-mt6000/queue-setup/cake_mq.qos` : script de queue par defaut
  (qs_validate, qs_plan, qs_apply, qs_teardown, qs_status).
- Option UCI `qos-mt6000.global.queue_setup_script` (defaut `cake_mq`).
- LuCI onglet Root qdisc : champ « Queue setup script », boutons Preview/Apply,
  ligne Live du script actif ; `stats` expose `queue_setup`.

## Commandes
Historiques inchangees + `reload`, `plan` (dry-run), `verify`,
`queue-setups list|show|validate`, `select <script>`, `journal show`.

## Phases
- P0 reference : `~/ref-mt6000-qos-P0-20261225/` (sorties + md5 ; tests avant =
  709 reussis, 0 echec).
- P1 extraction lib/steps + shim (sorties identiques).
- P2 orchestrateur + journal + fusion triggers (services S26/S96, hotplugs).
- P3 framework queue setup + cake_mq.qos.
- P4 integration services/hotplugs (Makefile, init, hotplugs).
- P5 LuCI champ Queue setup script + preview/apply + statut.

## Resultat P1-P5 (25/12/2026)
- Commits locaux (non pousses) : `b9970c88fa` (orchestrateur + queue setup + tests),
  `b2abc6a9ef` (services/hotplugs), `244ff0d860` (LuCI + ACL).
- Tests : `test-qos-mt6000.sh` 709/709 (identique baseline P0) ;
  `test-mt6000-qos-script.sh` 32/32.
- Contre-expertise `@orchestrator` : 0 P0 ; P1 corriges (contrat qs_* verifie partout,
  list sans execution, stop via qs_teardown, check/plan via queue script, stats valid/active,
  priorite repertoire utilisateur + dedupe, defauts LuCI 550Mbit/20ms). P2 restants :
  do_start legacy non appele, journal tronque par action, select sans verrou, boutons LuCI non
  desactives pendant execution.

## Persistance UCI (25/12/2026)
- Live : `uci set qos-mt6000.global.queue_setup_script='cake_mq'` + `uci commit qos-mt6000`.
  `/etc/config/qos-mt6000:61` porte `option queue_setup_script 'cake_mq'` ; `stats` :
  `configured=cake_mq active=cake_mq valid=true`. Sauvegarde :
  `~/retrait-queue-setup-20261225/qos-mt6000.avant`. Rollback :
  `uci delete qos-mt6000.global.queue_setup_script` + commit (le defaut reste cake_mq).

## Deuxieme script : cake_ingress.qos (25/12/2026)
- `queue-setup/cake_ingress.qos` : egress cake_mq/cake/cake-wnd + IFB dedie `ifb4wan`
  (option `ingress_bandwidth`, defaut `unlimited`) + `tc filter eth1 ingress prio 40
  matchall mirred redirect ifb4wan` apres les filtres existants (ECN 1/2, eBPF, mirred 10-27).
- Refus avant tout tc : `ifb4wan` non marque, filtre pref 40 etranger. Idempotence qdisc/filtre,
  rollback ingress sur echec, teardown sur stop/changement de script (script actif memorise dans
  `${QOS_STATE}.script`). `qs_validate` refuse IFB = WAN ou ifb4eth1. `+kmod-ifb` dependance.
- LuCI : champ `ingress_bandwidth` (defaut unlimited). README mis a jour.
- Contre-expertise patch-reviewer : P0 bande dupliquee et P1 (filtre/marqueur/switch) corriges ;
  tests `test-mt6000-qos-script.sh` 69/69. P2 restants : verify/stats n'exposent pas l'ingress,
  cout IFB en mode unlimited, filtre pref 40 avec ecn_ingress=clear.

## Copie live pour test (25/12/2026)
- Fichiers copies en SSH (hors image r43359-244ff0d860) :
  `mt6000_QOS-script.sh`, `steps/10-preflight.sh`, `queue-setup/cake_ingress.qos`,
  `/www/luci-static/resources/view/network/qos-mt6000.js` ; md5 verifies identiques au depot.
- Backup local : `~/retrait-cake-ingress-live-20261225/avant/` (4 fichiers avant).
- Etat actif inchange : `queue_setup_script=cake_mq`, `stats` valid true ; `cake_ingress`
  visible dans `queue-setups list` et `validate` OK. Pour tester : `select cake_ingress` +
  `reload` (ou LuCI apres rafraichissement) ; retour : `select cake_mq` + `reload`.
  Rollback copie : restaurer les 4 fichiers depuis `avant/` ; un flash ecrase la copie.

## Activation live cake_ingress (25/12/2026)
- Copie live du script corrige (604... md5 `6ac001f8…`) apres echec initial `Illegal "bandwidth"` :
  tc cake refuse `bandwidth unlimited` -> `ingress_args` convertit `unlimited` en `100000Mbit`
  (100 Gbit/s, effectivement sans plafond).
- Active : `queue_setup_script=cake_ingress` (UCI), `stats` configured/active/valid=true ;
  `ifb4wan` UP, `cake` root 100Gbit, filtre eth1 ingress pref 40 actif (compteurs ifb4wan
  ~9,99 Mo/7918 pkt), filtres existants pref 1/2/5/10-27 intacts, root eth1 cake_mq 550Mbit
  inchange ; journal start ok (toutes etapes rc 0).
- Backup config avant activation : `~/retrait-cake-ingress-live-20261225/qos-mt6000.avant-activation`.
  Rollback : `select cake_mq` + `reload` (ou LuCI). Copie live survit au reboot (overlay) mais
  sera ecrasee au prochain flash ; le commit local doit etre pousse pour l'image.

## Tirs cake_ingress 25/12/2026 (filaire IPv6, ingress_bandwidth=unlimited)
- `~/lq-ingress-1-20261225.txt` : B ; DL A +22,1 ms 772,0 Mbps ; UL B +35,6 ms 380,3 Mbps ;
  BI C +81,0 ms.
- `~/lq-ingress-2-20261225.txt` : A ; DL A+ +4,0 ms 727,5 Mbps ; UL A +24,2 ms 413,9 Mbps ;
  BI A +26,9 ms.

## Incident 25/12/2026 — coupure ingress lors du retour cake_ingress -> cake_mq
- Cause : `tc filter show` n'affiche pas l'action d'un matchall ; `filter_pref40_state` classait
  notre filtre pref 40 comme etranger, donc `qs_teardown` ne le supprimait pas puis supprimait
  `ifb4wan` -> tout l'ingress eth1 redirige vers un device absent (coupure internet). Reboot
  routeur pour recuperer (etat reset, S26 reapplique cake_mq).
- Correctif (test 72/72) : appartenance par marqueur `IFB_OWNER` (plus par parsing action),
  precheck refuse pref 40 sans marqueur, `qs_teardown` ne supprime l'IFB que si le filtre pref 40
  a effectivement disparu (sinon le conserve), `ingress_cleanup_on_fail` idem ; `step10` valide
  le nouveau script avant de demonter l'ancien (B1 audit). Copie live mise a jour
  (`cake_ingress.qos`, `10-preflight.sh`), UCI/actif = `cake_mq`, aucun pref 40/ifb4wan residuel,
  ping PC OK. Backup `~/retrait-cake-ingress-live-20261225/avant-2/`.

## Audit scripts + tests 2 tirs (25/12/2026, apres correctif coupure)
- Correctifs issus de l'audit : mot-cle `ingress` sur le cake de ifb4wan, refus si
  `ecn_ingress=clear`, IFB single queue (`numtxqueues 1`), validation avant teardown (B1),
  appartenance filtre par marqueur IFB_OWNER (plus parsing action matchall). Tests 73/73.
- 2 tirs/bras (filaire IPv6, banc durci, lien 1000 Mb/s) :
  - cake_mq (controle, actif inchange) : #1 A DL A +8,8 721,6 / UL A +20,1 416,3 / BI C +127,1 ;
    #2 A DL A +20,9 729,6 / UL A +17,5 431,9 / BI D +274,2.
  - cake_ingress + `ingress`, unlimited (100Gbit) : #1 C DL A +8,5 726,7 / UL C +98,6 392,6 /
    BI D +274,6 ; #2 B DL A +16,6 746,6 / UL B +30,9 364,6 / BI B +39,5.
  - cake_ingress + `ingress`, ingress_bandwidth=1000Mbit : #1 A DL A +6,9 727,7 / UL A +12,3
    431,4 / BI D +200,8 ; #2 B DL A+ +3,4 686,2 / UL B +31,7 363,1 / BI D +351,6 ;
    ifb4wan drops 2041 / overlimits 268088.
- Conclusion : aucun gain mesurable de l'ingress (unlimited ou 1000Mbit) sur 2 tirs ;
  upload/BI souvent degrades ; retour live **cake_mq**, ingress_bandwidth=unlimited,
  teardown propre verifie (plus de pref 40/ifb4wan, ping PC 0% perte).

## Piste audit P6 : eth0 q6 (lan5/PC) 950 -> 980 Mbit (25/12/2026)
- q6 parent 1:7 avant : 950Mbit, 314 919 drops / 12 319 867 pkt ; pendant 2 tirs a 980Mbit:
  drops +39 297 / overlimits +610 550.
- 2 tirs q6 980Mbit : #1 B DL A +9,7 752,4 / UL B +51,1 364,4 / BI C +127,7 ;
  #2 B DL B +48,2 678,7 / UL B +30,1 362,7 / BI C +94,9.
- Controle cake_mq/q6 950 (2 tirs 19:45-19:47) : DL A +8,8/+20,9 721,6/729,6 ;
  UL A +20,1/+17,5 416,3/431,9 ; BI C/D +127,1/+274,2.
- Aucun gain de 980Mbit (UL B/B vs A/A, DL #2 B) -> **retour q6 950Mbit** (UCI + reload).
  Backup `~/retrait-q6-bw-20261225/qdma-autorate.avant` ; resultats `~/lq-audit-q6-980-{1,2}-20261225.txt`.

## cake_ingress rendu permanent dans les choix (26/12/2026)
- Repo : commit `5b9fa0cf4a` — restaure `queue-setup/cake_ingress.qos` (identique a la version
  contre-expertisee `5073bce853`), option UCI `ingress_bandwidth` (defaut `unlimited`), champ
  LuCI, `+kmod-ifb`, README, tests (73/73).
- Live (r43359, sans restart ni changement de qdisc) : script copie dans
  `/usr/lib/qos-mt6000/queue-setup/cake_ingress.qos` (755), page LuCI
  `/www/luci-static/resources/view/network/qos-mt6000.js`, `uci set
  qos-mt6000.global.ingress_bandwidth=unlimited` + commit. `queue-setups list` montre les
  deux scripts ; `validate cake_ingress` = ok ; script actif reste `cake_mq` (root 790Mbit,
  pas d'`ifb4wan`). Backups : `~/retrait-cake-ingress-restore-20261226/`.
- Rollback : `uci delete qos-mt6000.global.ingress_bandwidth` + commit ; supprimer le
  fichier `cake_ingress.qos` (option retablie au prochain flash du paquet).

## 28/12/2026 — état live final `cake_ingress` + ifb4wan
- `qos-mt6000.global.queue_setup_script='cake_ingress'`, `ingress_bandwidth='unlimited'`, `bandwidth='790Mbit'`, `memlimit='8mb'`, `v2_spare_pct='75'`.
- Actif : root `cake_mq 8001` 790Mbit diffserv4 dual-srchost nat nowash ack-filter split-gso rtt20 overhead18 mpu64 memlimit 8Mb **+** filtre `eth1 ingress pref 40 matchall` → `ifb4wan` `cake 100Gbit diffserv4 dual-srchost ingress ack-filter split-gso rtt20 memlimit 8Mb` (4,3 Go / 3,2 M pkt depuis le boot du 28/12). `/var/run/qos-mt6000-ingress.started` présent.
- Vérif : `mt6000_QOS-script.sh queue-setups list` montre `cake_ingress` et `cake_mq` ; `tc qdisc show dev ifb4wan` ; `tc filter show dev eth1 ingress | grep pref40`.
