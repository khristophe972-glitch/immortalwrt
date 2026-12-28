# Instruments de mesure — observatoire RTT, XDP (⛔ cake-ctrl RETIRÉ le 12/09/2026)

> Extrait thématique de CLAUDE.md — restructuration du 2026-09-10 (fichier allégé de 71 312 c à 9 258 c).

> Référence historique COMPLÈTE : `resume_session_gl-mt6000.txt` (racine du repo).

---

## Infrastructure XDP
Dispatcher libxdp sur br-lan : slot 40 xdp_hairpin_nat, slot 50
xdp_fwd_flow_full (mode flowtable). Daemon hairpin-route (Rust) en
procd.

### Hairpin : ports et TLS — relevé du 13/12/2026
- **Source de vérité des ports = `/root/hairpin/hairpin.conf`, `INTERNAL_PORTS`** (lu par
  `load.sh` l.116). `sync_ports.sh` **n'ajoute que** les redirect UCI `wan→lan` (et n'en retire
  jamais) ; il n'existe **aucune** règle UCI redirect ⇒ la map `port_rules` = strictement le
  conf. **État : `INTERNAL_PORTS="80"` ⇒ `port 80 → 192.168.8.1` (TCP/UDP)**, seul port.
- **À chaud** : `port.sh add PORT [IP]` / `del PORT` / `list` (map BPF `port_rules`) ; `load.sh`
  refuse le reload si le XDP est déjà chargé (anti-fuite freplace) ⇒ éditer le conf **puis**
  `port.sh add`.
- 🔴 **`https://82.65.116.152/` est IMPOSSIBLE, hairpin ou pas** : `uhttpd` n'écoute qu'en
  `0.0.0.0:80` / `[::]:80` — **aucun** `listen_https`, `redirect_https='0'`, `ss` sans
  listener 443 ; `/etc/uhttpd.crt` existe mais n'est **pas** utilisé. **La voie valide est
  `http://82.65.116.152/`** (hairpin 80 → LuCI). Pour du https il faudrait activer
  `uhttpd.main.listen_https` + restart `uhttpd` (cert auto-signé « ImmortalWrt » ⇒ avertissement
  navigateur) — **jamais fait**.
- Épisode 13/12 : 443 ajouté (conf `"80 443"` + `port.sh add`), `stats_map` prouva la réécriture
  (SYN comptés, `packets_processed = conn_created`) mais rien n'écoutait ⇒ port **retiré** des
  deux côtés (conf restauré à `"80"`, backup `.bak-20261213` supprimé).
- ⚠️ `sync_ports.sh` ne **supprime** rien : une entrée ajoutée à la main survit aux reloads fw4
  (seul un `load.sh` complet reconstruit la map, depuis le conf).


## 📦 Sections archivées — 19/09/2026

Retirées le 19/09/2026 : elles documentaient des instruments **morts** et clôturés.
Elles vivent désormais **uniquement** dans **`~/retrait-docs-20260919/`** (copie
intégrale des 5 docs d'avant ce dégrossissage — dossier **ignoré par git** ⇒
l'archive est le **seul** exemplaire ; **rollback** = recopier depuis l'archive) :

- `Observatoire RTT handshake` — ⛔ **SUPPRIMÉ DU ROUTEUR le 31/10/2026** (procédure et preuves
  ci-dessous). ⚠️ **« SUPPRIMÉ le 20/09 » était FAUX** : le relevé du 23/09 puis celui du
  31/10 00:37 UTC l'ont trouvé **vivant et armé** (filtres `rtt_egress` id 24 / `rtt_ingress`
  id 30 *jited*, démon pid 6282, `/tmp/rtt-obs.log` frais à 4 s). L'archive
  `~/retrait-rtt-obs-20260920/` n'avait donc jamais eu d'effet. Log en **UTC** (+2 h vs CEST —
  piège de diagnostic).
- `cake-ctrl` — contrôleur adaptatif, ⛔ RETIRÉ le 12/09.
- `PANNE DES DEUX INSTRUMENTS depuis le boot du 12/09` — analyse de cause (10,7 kc).

✅ **Seule partie en vigueur** : §Infrastructure XDP ci-dessus (dispatcher libxdp sur
`br-lan` : slot 40 `xdp_hairpin_nat`, slot 50 `xdp_fwd_flow_full` ; daemon
`hairpin-route` en procd). Détail des instruments morts : auto-mémoire
[[project-rtt-observatory]] et [[project-cake-ctrl]].

## ⛔ Suppression réelle — 31/10/2026

- **Relevé avant suppression** (`r43041`, 31/10 00:37 UTC) : `/etc/bpf/rtt-obs/` complet (12
  fichiers), hotplug `12-rtt-obs` présent, `rc.local` **l.133** (et **non** l.121/l.131 comme
  l'écrivaient les docs), `sysupgrade.conf` l.32 `/etc/bpf/` + l.33 le hotplug, démon pid 6282,
  `clsact` sur `eth1` avec **egress pref 200 `rtt_egress` id 24** et **ingress pref 200
  `rtt_ingress` id 30** *jited*, log frais. **Pins `/sys/fs/bpf/rtt-obs` absents** (progs vivants
  par référence TC).
- **Procédure** : archive `cp -a` dans `/root/retrait-rtt-obs-20261031/`, hotplug **déplacé hors**
  de `/etc/hotplug.d/iface/` (jamais de `.bak` dedans), bloc `rc.local` l.130-133 commenté,
  démon tué **par pid** (`pkill` absent de ce busybox ⇒ l'`unload.sh` du routeur était inopérant),
  filtres `pref 200` retirés, `/etc/bpf/rtt-obs` supprimé + `rmdir /etc/bpf` (seul occupant),
  `/tmp/rtt-obs.log` retiré, lignes 31-33 de `sysupgrade.conf` supprimées.
- **Non touché** : `clsact` (laisse en place ; au prochain `wan ifup`, `10-fix-clsact` le retirera
  sans conséquence), `cake_mq`, aucun paquet, aucune config DNS/DHCP, aucun autre hotplug.
- **Rollback** : `/root/retrait-rtt-obs-20261031/` (⚠️ emporté par tout flash) + sources
  **conservées hors dépôt** dans `~/xdp-hairpin/rtt-obs/` (décision de Christophe).

### Vérifications APRÈS exécution (31/10, 01:41–01:43)

- **démon** : pid 6282 tué, `pgrep -x rtt-obs` → **aucun**.
- **filtres** : `tc filter show dev eth1 egress|ingress` → **vides** (plus de `pref 200`).
- **hotplug** : `12-rtt-obs` **déplacé** dans `/root/retrait-rtt-obs-20261031/` ; `grep -rn rtt
  /etc/hotplug.d/` → aucune référence.
- **rc.local** : l.130-133 **commentées**, `sh -n` rc 0, plus aucune ligne active.
- **artefacts** : `/etc/bpf/rtt-obs` supprimé, `rmdir /etc/bpf` OK, `/tmp/rtt-obs.log` absent.
- **sysupgrade.conf** : **65 → 62 lignes** (l.31-33 retirées) ; seule correspondance restante
  `bpf` = l.19, commentaire du daemon `hairpin-route` (sans rapport).
- **archive** : `/root/retrait-rtt-obs-20261031/` = `rtt-obs/` (12 fichiers) + `12-rtt-obs` +
  `rc.local.avant` + `sysupgrade.conf.avant`.
- ⚠️ **RÉSIDU** : `bpftool prog show` liste encore **`rtt_egress` id 24** et **`rtt_ingress`
  id 30**. Ils ne sont plus référencés (ni filtre, ni pin — `/sys/fs/bpf` = `hairpin` + `xdp`, ni
  démon) : objets **orphelins**, non exécutés (aucun filtre ne les appelle), libérés au prochain
  reboot. Aucune API ne permet de les forcer à chaud.
- **`clsact` conservé** sur `eth1` (volontaire) : `10-fix-clsact` le retirera au prochain
  `wan ifup`, sans conséquence.

### Confirmation POST-REBOOT (31/10, boot 01:44, relevé à `up 3 min`, `r43041`)

- `pgrep -x rtt-obs` → **rien** ; `bpftool prog show | grep -i rtt` → **rien** (le résidu
  `rtt_egress` id 24 / `rtt_ingress` id 30 est **libéré**) ; `/etc/bpf` → *No such file*.
- filtres `eth1` egress/ingress → **vides** ; `clsact` **absent** (`10-fix-clsact` l'a retiré au
  `ifup wan`, rien ne le recrée — sans conséquence).
- témoins intacts : `qdisc cake_mq 8001: root 850Mbit diffserv3 … rtt 10ms memlimit 64Mb` ;
  `/sys/fs/bpf` = `hairpin` + `xdp` ; `sysupgrade.conf` = **62 l.** ; hotplug `iface` sans
  `12-rtt-obs`.
- `airtime_flags` = `AIRTIME_TX (1)` + `AIRTIME_RX (2)` sur **phy0 et phy1** ⇒ `rc.local`
  l.100-101 **fonctionne au boot**.
- ⚠️ Un `grep -rln rtt /etc/` remonte `qos-mt6000`, `sqm`, `qosify.bak-*` : ce sont des
  **paramètres cake** (`rtt 10ms`) et des sauvegardes qosify — **aucun rapport** avec rtt-obs.
