# QoS / DSCP / flowtable — marquage, Option B, interworking

> ⛔ **MÉCANISME DSCP VIDEO RETIRÉ le 12/09/2026** — décision Christophe : « deux
> choses lourdes dans la config qui n'apportent rien de concret, j'ai toujours mes
> problèmes de latences ». **Supprimés du routeur** : `qosify-dyn` (init +
> `qosify-dyn.sh` + symlinks), `/etc/qosify/20-streaming.conf` (16 domaines + catch-all
> cloudfront), `/etc/qosify-dyn-backup/`, le bloc de restauration `rc.local`,
> `dscp_prio 'video'` + la classe `video` de `/etc/config/qosify`, la ligne
> `tcp:22 +video` de `00-defaults.conf`, et les artefacts d'Option B
> (`/etc/init.d/qosify-flow-exclude` + `/usr/bin/qosify-flow-exclude-run`, déjà
> inactifs). **Rollback = `/root/backup-retrait-20260912/`.** Il reste
> `besteffort`/`bulk`/`voice` + **mqprio inchangé** (le slot video/TC2 n'est plus
> alimenté). ✅ **Le patch fw4 `003-qosify-video-flow-exclusion` a été RETIRÉ du repo et
> COMMITÉ le 12/09 : `062a660b66`** (réversion propre de `6a8cf6a5ed` : patch + ses 2
> fichiers + règles d'install + `postinst` + dépendance `jsonfilter` ; non poussé).
> ⚠️ Le firmware flashé r40997 contient encore le ruleset patché (règles inertes, sets
> vides) — cela disparaîtra au flash d'un build postérieur. **Tout ce qui suit est
> HISTORIQUE** (ce qui a été mesuré et construit jusqu'au 12/09).

> ⛔ **MAJ 15/09/2026 — PLUS AUCUN CLASSIFIEUR DSCP SUR LE ROUTEUR** : `qosify` a été
> désinstallé le 12/09, **QosMate le 15/09** (avec ses entrées retirées de
> `/etc/sysupgrade.conf`). ⚠️ **MAJ 18/09/2026 : le shaper est SQM `layer_cake.qos`**
> (`cake_mq` root, `bandwidth 900Mbit`) — ⛔ **lui-même PÉRIMÉ depuis le 22/09/2026** : le
> **root d'eth1 est posé par `rc.local`** (`cake_mq`, règle 10), **le service SQM n'est pas
> `enable`**. Le script custom **`cake-shaper`** (15/09 → 18/09, `unlimited`) est
> **OBSOLÈTE** et a été **EFFACÉ** le 18/09/2026 (`CLAUDE.md` §ÉTAT QoS). Plus **aucun composant ne MARQUE
> ni ne CLASSE le DSCP** — les classes `diffserv8` de cake ne font que **lire** le DSCP
> déjà présent sur les paquets. Ce fichier est **entièrement historique** ;
> état courant : `CLAUDE.md` §ÉTAT QoS.


## 📦 Sections archivées — 19/09/2026

Retirées le 19/09/2026 (strates mortes, **aucune en vigueur**) ; elles vivent
désormais **uniquement** dans **`~/retrait-docs-20260919/`** (copie intégrale des
5 docs d'avant ce dégrossissage — dossier **ignoré par git** ⇒ l'archive est le
**seul** exemplaire ; **rollback** = recopier le fichier depuis l'archive) :

- `Patch firewall4 — Option B exclusion flowtable` — ⛔ RETIRÉ du repo le 12/09 (`062a660b66`)
- `Chantier DSCP streaming` — ⛔ RETIRÉ le 12/09 ; rollback `/root/backup-retrait-20260912/`
- les notes de MAJ 15/09 et 18/09 (doublons de `CLAUDE.md` §ÉTAT QoS).

✅ **Seule section encore en vigueur** conservée ci-dessous : §interworking
(`interworking=1` + `qos_map_set` émis depuis l'UCI — fonctionnalité LIVE).
## Chantier interworking / QoS Map IE (29/08, commit 714f916fd9)
Objectif : émettre interworking=1 + qos_map_set depuis UCI (802.11u,
QoS Map IE RFC 8325, DSCP→WMM UP pour clients WiFi6). Validé runtime
le 29/08 matin (hostapd_cli set_qos_map_set / send_qos_map_conf) mais
ne survit pas au reboot → besoin d'un bridge UCI→hostapd.
ANALYSE (orchestrateur + code-explorer + patch-reviewer V1-V4) : le
patch hostapd.uc device-level initialement prévu est INOPÉRANT — les
options sont posées sur default_radio0/1 = wifi-iface (BSS), pas
wifi-device ; interworking n'est déclaré dans AUCUN schéma →
parse_attribute_list (netifd/utils.uc:87) ignore la clé → config.
interworking = null. qos_map_set était DÉJÀ bridgé au BSS (ap.uc:69).
Solution niveau BSS : interworking déclaré boolean dans
wireless.wifi-iface.json (→ parse_bool, élimine le piège chaîne '0')
+ iface_interworking() (ap.uc) étendu : if (!config.iw_enabled &&
!config.interworking) return. RÉSULTAT FLASH r40962 : interworking=1
émis hostapd-phy0.conf:97 + phy1.conf:105, qos_map_set = 1,1,18,3,...
(= valeur UCI actuelle, = bloc rc.local Option A), WiFi ENABLED, zéro
régression. hostapd.uc NON modifié (étape 4 = NON). Note : hostapd_cli
get échoue même pour `get state` — limite de l'interface de contrôle,
PAS liée au patch (preuve = hostapd.conf lu au boot).
AUDIT QOS_MAP_SET 30/08 (analyse pure, AUCUNE modif — en attente
validation Christophe) : la valeur moeller0 active CONFIRMÉE OPTIMALE
pour le setup (qosify CS0/LE/AF41/CS6 + cake diffserv8 + Option B).
Preuves croisées (règle 17) : table RFC 8325 §4.3 + mapping noyau
cfg80211_classify8021d (net/wireless/util.c) + valeur active lue sur
le routeur (phy0/phy1/UCI identiques). DÉCOUVERTE CLÉ : le noyau mappe
DÉJÀ AF41→UP4/AC_VI et CS6→UP7/AC_VO en downlink AP→STA sans qos_map
(overrides RFC 8325 §4 intégrés) — la qos_map ne change que 4 choses :
LE(1)→UP1/BK (bulk), CS3(24)→UP4/VI, VA(44)→UP5/VI (démotion AC_VO),
pin non-listé→BE (fallback UP0=0,63 ; 255,255 = UP non mappée). QoS
Map bidirectionnelle : downlink (mac80211 auto = chemin principal pour
AF41) + uplink (client marque + honore l'IE). Alternatives rejetées :
EF→UP5 (dévie RFC+noyau), valeur minimale, phy0/phy1 distincts. Test
runtime : hostapd_cli set_qos_map_set (idempotent) + send_qos_map_conf
(FAIL = client non compatible), revert = reboot, persistance = UCI
wireless.default_radio0/1.qos_map_set (à valider).



---

