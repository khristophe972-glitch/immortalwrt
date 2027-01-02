#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# qos-mt6000.sh : gere le qdisc racine cake_mq du port WAN a partir de
# /etc/config/qos-mt6000.
#
# usage : qos-mt6000.sh start | stop | check | status | stats | chain | dscp | wifi | snapshot | undo | snapshot-status | owner-status | owner-adopt | owner-clear | system | system-check | system-status | rss-hash | poc status|on|off
#   start  : valide la configuration, refuse un root pose par un autre outil,
#            remplace le qdisc racine (tc qdisc replace, jamais change),
#            applique les reglages debugfs de cake_mq, pose les filtres
#            d'effacement ECN demandes, puis verifie le resultat
#   stop   : supprime le qdisc racine du port s'il est a nous (OWNER ou
#            empreinte STATE), retour au qdisc par defaut
#   snapshot : sauvegarde ciblee (qos-mt6000, qosmark, flow_offloading* fw)
#   undo   : restaure la derniere sauvegarde (cles sauvegardees seulement)
#   check  : valide la configuration et affiche les commandes, sans rien
#            appliquer (dry-run)
#   status : affiche la configuration, le qdisc reel et les reglages debugfs
#   stats  : etat reel en JSON pour LuCI (lecture seule, aucune ecriture)
#   chain  : vue de la chaine du descendant (lecture seule)
#   dscp   : vue du marquage DSCP, du gate du flowtable et des parametres
#            noyau DSCP (lecture seule ; start applique les options UCI)
#
# Toutes les valeurs lues dans UCI sont validees avant d'etre utilisees dans
# une commande : une valeur invalide arrete l'operation sans rien modifier.

# shellcheck disable=SC3043
NAME=qos-mt6000
TC=${QOS_TC:-tc}
IP=${QOS_IP:-ip}
UCI=${QOS_UCI:-uci}
DEBUGFS=${QOS_DEBUGFS:-/sys/kernel/debug/cake_mq}
# cake-wnd: module parameter of sch_cake (global, one per module, not per qdisc)
WND_PARAM=${QOS_WND_PARAM:-/sys/module/sch_cake/parameters/wnd_clamp}
# mtk_eth: QDMA TX interrupt moderation layout (999-2731). Global, not per qdisc.
MTK_DIM_PARAM=${QOS_MTK_DIM_PARAM:-/sys/module/mtk_eth/parameters/qdma_tx_dim}
# mtk_eth: adaptive RX moderation per RX ring (999-9940). Global, not per qdisc.
RX_DIM_PARAM=${QOS_RX_DIM_PARAM:-/sys/module/mtk_eth/parameters/rx_dim_per_ring}
# PoC handoff PPE -> ADMA -> XDP -> mac80211 (9999-950 / 9999-01 / 9999-fz) :
# parametre module mtk_eth runtime (non persistant), actif seulement avec HFO
# (firewall.flow_offloading_hw=1). `poc on|off|status` le bascule avec fw4.
PPE_XDP_PARAM=${QOS_PPE_XDP_PARAM:-/sys/module/mtk_eth/parameters/ppe_wifi_xdp}
FW4=${QOS_FW4:-fw4}
# Wi-Fi : mac80211 debugfs (phy*/aql_txq_limit, aql_threshold, aqm, airtime_flags),
# mt76_connac_lib (data_tx_count 9999-b8, vo_aggr 9999-fs) et mt7915e (lecture).
IEEE80211=${QOS_IEEE80211:-/sys/kernel/debug/ieee80211}
TX_COUNT_PARAM=${QOS_TX_COUNT_PARAM:-/sys/module/mt76_connac_lib/parameters/data_tx_count}
VO_AGGR_PARAM=${QOS_VO_AGGR_PARAM:-/sys/module/mt76_connac_lib/parameters/vo_aggr}
INDEXED_TOKENS_PARAM=${QOS_INDEXED_TOKENS_PARAM:-/sys/module/mt7915e/parameters/indexed_tokens}
WED_ENABLE_PARAM=${QOS_WED_ENABLE_PARAM:-/sys/module/mt7915e/parameters/wed_enable}
WIFI_FQ_KEYS="wifi_fq_limit wifi_fq_memory_limit wifi_fq_quantum"
# DSCP : table de marquage qosmark et gate du flowtable (fw4) en lecture ;
# parametres noyau qui apprennent/restaurent le DSCP (953 + 999-733 + 999-736)
# lus par `dscp` et appliques par start depuis global.{dscp_learn,dscp_restore,
# dscp_restore_nf}.
NFT=${QOS_NFT:-nft}
DSCP_LEARN_PARAM=${QOS_DSCP_LEARN_PARAM:-/sys/module/nf_conntrack/parameters/dscp_learn}
DSCP_RESTORE_PARAM=${QOS_DSCP_RESTORE_PARAM:-/sys/module/sch_cake/parameters/dscp_restore}
DSCP_RESTORE_NF_PARAM=${QOS_DSCP_RESTORE_NF_PARAM:-/sys/module/nf_conntrack/parameters/dscp_restore_nf}
DSCP_PARAMS="dscp_learn dscp_restore dscp_restore_nf"
# Parametres de module sch_cake des patchs portes (999-723 cake-wnd, 999-725,
# 999-729, 999-735) : globaux au module, ecrits par start quand l'option UCI
# est posee (option absente ou vide = valeur runtime laissee), relus par
# `stats` (config contre sysfs) et affiches par `status`. Les compteurs
# wnd_* (0444) sont en lecture seule.
SC_PARAM_DIR=${QOS_SC_PARAM_DIR:-/sys/module/sch_cake/parameters}
SC_PARAMS="wnd_min_bytes wnd_hold_ms wake_slack_us ecn_fail_count l4s_ramp mq_bulk_ahead rtt_track rtt_wan rtt_interval rwnd_clamp"
SC_BOOLS="mq_bulk_ahead rtt_track"
SC_STRS="rtt_wan"
SC_COUNTERS="wnd_flagged wnd_cuts wnd_raises wnd_clamped wnd_skip_noct wnd_skip_other wnd_skip_collide"
# Chaine du descendant, posee par rc.local et qdma-autorate : qos-mt6000 en donne la
# vue mais n'en est PAS le proprietaire (regle 10 : un seul ecrivain par objet).
IFB=${QOS_IFB:-ifb4eth1}
QDMA_PARAM=${QOS_QDMA_PARAM:-/sys/module/qdma_rl/parameters}
# Reglages systeme (options global.sys_*, editables dans LuCI ; etaient dans
# rc.local et le hotplug RSS). Chemins surchargeables pour les tests.
PROC_IRQ=${QOS_PROC_IRQ:-/proc/irq}
PROC_DIR=${QOS_PROC_DIR:-/proc}
MTK_RSS_HASH=${QOS_MTK_RSS_HASH:-/sys/kernel/debug/mtk_rss/hash_type}
TASKSET=${QOS_TASKSET:-taskset}
SYS_RPS_DEVS="eth0 eth1 phy0-ap0 phy1-ap0"
SYS_IRQ_DEFAULT="119:2 120:4 121:4 122:8 123:8 128:1 137:6"
PROC_MODULES=${QOS_PROC_MODULES:-/proc/modules}
SYSNET=${QOS_SYSNET:-/sys/class/net}
LOCKDIR=${QOS_LOCKDIR:-/var/run/qos-mt6000.lock}
LOCK_TRIES=${QOS_LOCK_TRIES:-15}
# flock (busybox ou util-linux) : le noyau libere le verrou a la mort du
# processus (SIGKILL compris), la ou un repertoire mkdir restait orphelin
# jusqu'au reboot. Repli mkdir si flock est absent.
FLOCK=${QOS_FLOCK:-flock}
# Empreinte du dernier qdisc pose par start : [1] entrees (device, kind,
# ARGS, ifindex), [2] ligne `tc qdisc show root` relevee apres le replace.
# Si les deux correspondent encore, start saute le replace (il remettrait
# compteurs et flots a zero) et reapplique seulement les reglages. Fichier
# dans /tmp : perdu au reboot, donc le premier start apres boot remplace.
STATE=${QOS_STATE:-/tmp/qos-mt6000.qdisc}
# Proprietaire du root : start ecrit DEV/ROOT avant le replace et le finalise
# apres verification ; stop ne retire que le root que ce fichier (ou l'empreinte
# STATE ci-dessus, pour adopter un root pose avant cette version) designe.
# Fichier a nom fixe, ecrit en 0600 (DEV/ROOT/LINE uniquement), sous /var/run
# (tmpfs), comme le verrou. Perdu au reboot, comme le qdisc (le noyau remet
# mq) : le premier start apres boot remplace donc un root par defaut sans
# controle.
OWNER=${QOS_OWNER:-/var/run/qos-mt6000.started}
# Sauvegarde/undo : copie ciblee de la config qos-mt6000, de qosmark et des
# options flow_offloading* de firewall. `snapshot` ecrit, `undo` restaure
# uniquement les cles sauvegardees (les autres restent telles quelles).
BKDIR=${QOS_BACKUP_DIR:-/etc/qos-mt6000/backup}
BK_CONFIGS="qos-mt6000 qosmark"
BK_FW_KEYS="flow_offloading flow_offloading_hw flow_offloading_bulk flow_offloading_bulk_bytes flow_offloading_bulk_avgpkt flow_offloading_dscp0 flow_offloading_ctmark bridge_flow_offloading bridge_flow_offloading_hw"
KNOBS="sync_time_ns active_window_ns active_release active_hold tin_share tin_hold tin_cap rebalance ewma_shift v1_headroom_shift v1_sat_shift v2_spare_pct flow_weight"

log() {
	logger -t "$NAME" "$*" 2> /dev/null
	echo "$NAME: $*" >&2
}

# --- JSON (action stats, lecture seule) --------------------------------
# Une valeur peut venir d'une option UCI de type LISTE : `uci get` imprime
# alors une ligne par element. Un retour a la ligne brut casse le JSON, donc
# tout caractere de controle disparait (les retours a la ligne et les
# tabulations deviennent une espace) avant l'echappement de \ et ".
json_string() {
	printf '"%s"' "$(printf '%s' "$1" | LC_ALL=C tr -d '\001-\010\013-\037' \
		| tr '\012\011' '  ' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g')"
}

# Entier JSON : les zeros de tete (que l'UCI accepte) rendraient "01", invalide.
json_uint_or_null() {
	local v
	case "$1" in
	'' | *[!0-9]*) printf 'null'; return ;;
	esac
	v=$(printf '%s' "$1" | sed 's/^0*//')
	printf '%s' "${v:-0}"
}

# Meme normalisation pour comparer une valeur de config a une lecture kernel.
norm_uint() {
	local v
	case "$1" in
	'' | *[!0-9]*) printf '%s' "$1"; return ;;
	esac
	v=$(printf '%s' "$1" | sed 's/^0*//')
	printf '%s' "${v:-0}"
}

# Un parametre de module booleen (wnd_clamp, qdma_tx_dim, rx_dim_per_ring) s'affiche Y/N dans
# sysfs, pas 0/1 : sans cette normalisation la comparaison a la config UCI
# produisait une fausse alerte ("attendu 1, reel Y").
norm_bool() {
	case "$1" in
	Y | y | yes | on | 1) printf 1 ;;
	N | n | no | off | 0) printf 0 ;;
	*) printf '%s' "$1" ;;
	esac
}

json_bool_or_null() {
	local v
	v=$(norm_bool "$1")
	case "$v" in
	0 | 1) printf '%s' "$v" ;;
	*) printf 'null' ;;
	esac
}

# Ecrit les lignes d'une commande en tableau JSON de chaines.
json_lines() {
	local sep= line
	printf '['
	while IFS= read -r line || [ -n "$line" ]; do
		printf '%s%s' "$sep" "$(json_string "$line")"
		sep=,
	done
	printf ']'
}

cfg() {
	"$UCI" -q get "$NAME.global.$1" 2> /dev/null
}

get() {
	local v
	v=$(cfg "$1")
	printf '%s\n' "${v:-$2}"
}

load_config() {
	ENABLED=$(get enabled 1)
	DEV=$(get device eth1)
	QDISC=$(get qdisc cake_mq)
	BW=$(get bandwidth 850Mbit)
	DIFF=$(get diffserv diffserv4)
	FLOW=$(get flow_isolation triple-isolate)
	NAT=$(get nat 1)
	WASH=$(get wash 1)
	ACK=$(get ack_filter ack-filter)
	SPLIT=$(get split_gso 1)
	RTT=$(get rtt 30ms)
	LINK=$(get link_type noatm)
	OVH=$(get overhead 38)
	MPU=$(get mpu 84)
	MEMLIMIT=$(cfg memlimit)
	ECN_EG=$(get ecn_egress keep)
	ECN_IG=$(get ecn_ingress keep)
	QDMA_DIM=$(get qdma_tx_dim 0)
	RX_DIM=$(get rx_dim_per_ring 0)
	# Controle de propriete du root (issu de QoS-Ex) : 1 = refuse/ne supprime
	# pas un root d'un autre outil ; 0 = ancien comportement (remplace le root).
	OWNERSHIP_GUARD=$(get ownership_guard 1)
	OWNERSHIP_STRICT=$(get ownership_strict 1)
	OWNERSHIP_PROTECTED=$(get ownership_protected_kinds "cake cake_mq hfsc htb")
	OWNERSHIP_DEFAULTS=$(get ownership_default_kinds "none mq mqprio pfifo_fast fq_codel noqueue")
	# Reglages systeme : defauts = etat live du 22/12 (rc.local + hotplug RSS)
	SYS_IFB_QUEUES=$(get sys_ifb_queues 16)
	SYS_IFB_XPS=$(get sys_ifb_xps 1,2,4,8)
	SYS_RPS=$(get sys_rps 0)
	SYS_IRQ_AFF=$(get sys_irq_affinity "$SYS_IRQ_DEFAULT")
	SYS_NAPI_PHY0=$(get sys_napi_phy0 0,2,3)
	SYS_NAPI_MTKETH=$(get sys_napi_mtketh 0-3)
	SYS_MT76_TX_CPU=$(get sys_mt76_tx_cpu 1)
	SYS_RSS_HASH=$(get sys_rss_hash "3 6")
	SYS_EGRESS_QM=$(get sys_egress_qm 12)
}

is_uint() {
	case "$1" in
	'' | *[!0-9]*) return 1 ;;
	esac
	return 0
}

# Etat ECN reel d'une direction. Les filtres d'effacement sont la seule trace
# lisible : `clear` pose DEUX filtres (prio 1 ip u32, prio 2 ipv6 matchall),
# `keep` n'en pose aucun, `partial` n'est pas un etat applique et sera
# rapporte comme un ecart.
ecn_live() {
	local out n1=0 n2=0
	out=$("$TC" filter show dev "$DEV" "$1" 2> /dev/null)
	printf '%s\n' "$out" | grep -q 'pref 1 ' && n1=1
	printf '%s\n' "$out" | grep -q 'pref 2 ' && n2=1
	if [ $n1 -eq 1 ] && [ $n2 -eq 1 ]; then
		echo clear
	elif [ $n1 -eq 0 ] && [ $n2 -eq 0 ]; then
		echo keep
	else
		echo partial
	fi
}

is_int() {
	case "$1" in
	-*) is_uint "${1#-}" ;;
	*) is_uint "$1" ;;
	esac
}

# Files TX que le noyau expose pour $DEV : les repertoires queues/tx-N, puis
# numtxqueues de `ip -d link` s'ils manquent (et on garde le plus petit, pour
# ne pas promettre plus de files que le device n'en a). 0 = inconnu.
dev_tx_queues() {
	local dev=$1 n=0 q d
	for d in "$SYSNET/$dev"/queues/tx-*; do
		[ -d "$d" ] && n=$((n + 1))
	done
	q=$("$IP" -d link show dev "$dev" 2> /dev/null |
		sed -n 's/.*numtxqueues \([0-9][0-9]*\).*/\1/p' | head -n 1)
	if is_uint "$q" && [ "$q" -gt 0 ]; then
		if [ "$n" -eq 0 ] || [ "$q" -lt "$n" ]; then
			n=$q
		fi
	fi
	printf '%s\n' "$n"
}

tx_queue_count() {
	dev_tx_queues "$DEV"
}

# cake_mq decoupe son shaper par file TX (rate_bps / num_active_qs) : sur un
# device a une seule file, sch_cake refuse la qdisc et `tc qdisc replace`
# echoue. Le dire ici, avant tc, plutot que laisser echouer RTNETLINK.
# Un compte inconnu (0) ne bloque pas : tc reste l'autorite.
check_tx_queues() {
	local n
	[ "$(tc_kind "$QDISC")" = cake_mq ] || return 0
	n=$(tx_queue_count)
	if [ "$n" = 1 ]; then
		log "cake_mq exige au moins 2 files TX : $DEV n'en expose qu'une, sch_cake refuserait la qdisc (aucune qdisc posee)"
		return 1
	fi
	return 0
}

is_bool() {
	case "$1" in
	0 | 1) return 0 ;;
	esac
	return 1
}

is_ifname() {
	printf '%s\n' "$1" | grep -Eq '^[A-Za-z0-9_.@-]{1,15}$'
}

is_rate() {
	[ "$1" = unlimited ] && return 0
	printf '%s\n' "$1" | grep -Eq '^[0-9]+(\.[0-9]+)?[kKmMgGtT]?bit$'
}

is_rtt() {
	case "$1" in
	datacentre | lan | metro | regional | internet | oceanic | satellite | interplanetary) return 0 ;;
	esac
	printf '%s\n' "$1" | grep -Eq '^[0-9]+(us|ms|s)$'
}

is_memlimit() {
	printf '%s\n' "$1" | grep -Eq '^[0-9]+([kKmMgG][bB]?)?$'
}

dscp_param_path() {
	case "$1" in
	dscp_learn) printf '%s' "$DSCP_LEARN_PARAM" ;;
	dscp_restore) printf '%s' "$DSCP_RESTORE_PARAM" ;;
	dscp_restore_nf) printf '%s' "$DSCP_RESTORE_NF_PARAM" ;;
	*) return 1 ;;
	esac
}

# Options UCI global.{dscp_learn,dscp_restore,dscp_restore_nf} : vide = ne rien
# changer (laisse le reglage runtime en place), sinon 0 ou 1 uniquement.
validate_dscp() {
	local k v err=0
	for k in $DSCP_PARAMS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		is_bool "$v" || { log "$k invalide : '$v' (0 ou 1)"; err=1; }
	done
	return "$err"
}

sc_param_path() {
	printf '%s/%s' "$SC_PARAM_DIR" "$1"
}

is_sc_bool() {
	case " $SC_BOOLS " in
	*" $1 "*) return 0 ;;
	esac
	return 1
}

is_sc_str() {
	case " $SC_STRS " in
	*" $1 "*) return 0 ;;
	esac
	return 1
}

# rtt_wan : jusqu'a 4 noms d'interfaces separes par des virgules (max 15
# octets chacun, sous-ensemble strict des caracteres admis par dev_valid_name).
is_devlist() {
	local s=$1 rest name n=0
	[ -n "$s" ] || return 1
	[ "${#s}" -le 63 ] || return 1
	case "$s" in
	*[!A-Za-z0-9_.@,-]*) return 1 ;;
	esac
	while :; do
		rest=${s#*,}
		name=${s%%,*}
		[ "${#name}" -ge 1 ] && [ "${#name}" -le 15 ] || return 1
		case "$name" in .|..) return 1 ;; esac
		n=$((n + 1))
		[ "$n" -le 4 ] || return 1
		[ "$rest" = "$s" ] && break
		s=$rest
	done
	return 0
}

# Bornes des u32 propres aux parametres 999-741 (le setter noyau refuse
# au-dela) ; les autres restent des u32 ordinaires.
sc_uint_max() {
	case "$1" in
	rtt_interval) printf '1000' ;;
	rwnd_clamp) printf '4' ;;
	*) printf '4294967295' ;;
	esac
}

# Un module_param uint du noyau accepte 0 a 4294967295 (UINT_MAX) ; au-dela
# l'ecriture echouerait en -EINVAL apres le qdisc. Les zeros de tete sont
# retires avant la comparaison de longueur (norm_uint).
is_u32() {
	local v
	is_uint "$1" || return 1
	v=$(norm_uint "$1")
	[ "${#v}" -le 9 ] && return 0
	[ "${#v}" -eq 10 ] && [ "$v" -le 4294967295 ]
}

# Entier decimal (is_uint) dans [min, max] : la longueur est bornee avant toute
# comparaison arithmetique (dash/busybox refusent un litteral trop grand, et
# `[ gros -lt 500 ]` rend alors rc 2, donc « faux » dans un if).
uint_range() {
	local v
	is_uint "$1" || return 1
	v=$(norm_uint "$1")
	[ "${#v}" -le 10 ] || return 1
	[ "$v" -ge "$2" ] && [ "$v" -le "$3" ]
}

# Options UCI global.{wnd_min_bytes,wnd_hold_ms,wake_slack_us,ecn_fail_count,
# l4s_ramp,mq_bulk_ahead,rtt_track,rtt_wan,rtt_interval,rwnd_clamp} : vide = ne
# rien changer ; booleens 0/1, rtt_wan liste d'interfaces, le reste u32 borne
# (rtt_interval 0..1000, rwnd_clamp 0..4), comme les options dscp_*.
validate_sc() {
	local k v err=0 max
	for k in $SC_PARAMS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		if is_sc_bool "$k"; then
			is_bool "$v" || { log "$k invalide : '$v' (0 ou 1)"; err=1; }
		elif is_sc_str "$k"; then
			is_devlist "$v" ||
				{ log "$k invalide : '$v' (1 a 4 interfaces separees par des virgules)"; err=1; }
		else
			max=$(sc_uint_max "$k")
			if [ "$max" = 4294967295 ]; then
				is_u32 "$v" ||
					{ log "$k invalide : '$v' (entier de 0 a 4294967295)"; err=1; }
			else
				uint_range "$v" 0 "$max" ||
					{ log "$k invalide : '$v' (entier de 0 a $max)"; err=1; }
			fi
		fi
	done
	return "$err"
}

# Valeur numerique de airtime_flags lue dans debugfs : le fichier rend un
# entier sur certains noyaux, ou le format symbolique "AIRTIME_TX (1)" /
# "AIRTIME_RX (2)" (TX=1, RX=2, TX|RX=3). Aucun drapeau (0) => fichier
# lisible mais vide (mac80211 n'imprime que les drapeaux poses) => 0. Un
# contenu non vide sans jeton reconnu est une valeur illisible (return 1).
airtime_val() {
	local v n=0 seen=0
	[ -r "$1" ] || return 1
	v=$(cat "$1" 2> /dev/null) || return 1
	v=$(printf '%s' "$v" | tr -d '[:space:]')
	case "$v" in
	'') printf '0' ;;
	*[!0-9]*)
		case "$v" in *AIRTIME_TX*) n=$((n + 1)); seen=1 ;; esac
		case "$v" in *AIRTIME_RX*) n=$((n + 2)); seen=1 ;; esac
		[ "$seen" = 1 ] || return 1
		printf '%s' "$n"
		;;
	*) norm_uint "$v" ;;
	esac
}

# Les phy presents sous $IEEE80211 (phy0, phy1, ...). Vide si le debugfs
# n'existe pas encore (le driver Wi-Fi n'est pas charge au moment du start).
wifi_phys() {
	local d
	for d in "$IEEE80211"/phy*; do
		[ -d "$d" ] || continue
		printf '%s\n' "${d##*/}"
	done
}

# Socle AQL (options global.{wifi_aql,wifi_aql_low,wifi_aql_high}) : "low high"
# a ecrire sur chaque phy, ou vide si wifi_aql n'est pas pose. Les valeurs
# reprennent les choix de la page Wi-Fi driver de MilkFlint : default =
# 2500/5000, off = 5000/12000 (celles de mac80211), custom = low/high.
wifi_aql_pair() {
	local aql
	aql=$(cfg wifi_aql)
	case "$aql" in
	default) printf '2500 5000' ;;
	off) printf '5000 12000' ;;
	custom)
		if [ -n "$(cfg wifi_aql_low)" ] && [ -n "$(cfg wifi_aql_high)" ]; then
			printf '%s %s' "$(norm_uint "$(cfg wifi_aql_low)")" "$(norm_uint "$(cfg wifi_aql_high)")"
		fi
		;;
	esac
}

# Total radio (aql_threshold, us) : auto = 1,2 x le high du socle (6000 pour
# 5000), own = 24000 (valeur de mac80211), custom = wifi_aql_threshold_us,
# ou un nombre directement dans wifi_aql_threshold. Vide = ne rien ecrire.
wifi_total_value() {
	local v pair high
	v=$(cfg wifi_aql_threshold)
	case "$v" in
	'') v=$(cfg wifi_aql_threshold_us);;
	esac
	case "$v" in
	'' | custom)
		v=$(cfg wifi_aql_threshold_us)
		case "$v" in '' | *[!0-9]*) ;; *) printf '%s' "$(norm_uint "$v")" ;; esac
		;;
	auto)
		pair=$(wifi_aql_pair)
		high=${pair#* }
		case "$high" in '' | *[!0-9]*) high=5000 ;; esac
		printf '%s' "$((high * 6 / 5))"
		;;
	own) printf '24000' ;;
	*)
		case "$v" in *[!0-9]*) ;; *) printf '%s' "$(norm_uint "$v")" ;; esac
		;;
	esac
}

# Options Wi-Fi de l'onglet du meme nom (reprises de rc.local pour le socle
# AQL, le seuil, l'AQM, airtime_flags et data_tx_count). Toutes vides = rien
# n'est touche.
validate_wifi() {
	local k v aql lo hi hv err=0
	aql=$(cfg wifi_aql)
	case "$aql" in
	'' | default | off | custom) ;;
	*) log "wifi_aql invalide : '$aql' (default, off ou custom)"; err=1 ;;
	esac
	if [ "$aql" = custom ]; then
		lo=$(cfg wifi_aql_low); hi=$(cfg wifi_aql_high)
		if [ -z "$lo" ] || [ -z "$hi" ]; then
			log "wifi_aql=custom demande wifi_aql_low et wifi_aql_high"
			err=1
		else
			uint_range "$lo" 500 50000 ||
				{ log "wifi_aql_low invalide : '$lo' (500 a 50000 us)"; err=1; }
			uint_range "$hi" 500 50000 ||
				{ log "wifi_aql_high invalide : '$hi' (500 a 50000 us)"; err=1; }
			if uint_range "$lo" 500 50000 && uint_range "$hi" 500 50000 &&
				[ "$(norm_uint "$lo")" -gt "$(norm_uint "$hi")" ]; then
				log "wifi_aql_low ($lo) depasse wifi_aql_high ($hi)"
				err=1
			fi
		fi
	fi
	hv=$(wifi_aql_pair); hv=${hv#* }
	case "$hv" in '' | *[!0-9]*) hv=5000 ;; esac
	v=$(cfg wifi_aql_threshold)
	# Un seuil laisse vide mais wifi_aql_threshold_us pose est traite comme
	# custom (wifi_total_value retombe sur threshold_us dans ce cas).
	case "$v" in
	'' | auto | own)
		if [ -z "$v" ]; then
			local tu
			tu=$(cfg wifi_aql_threshold_us)
			if [ -n "$tu" ]; then
				uint_range "$tu" 1 50000 ||
					{ log "wifi_aql_threshold_us invalide : '$tu' (1 a 50000 us)"; err=1; }
				if uint_range "$tu" 1 50000 && [ "$(norm_uint "$tu")" -lt "$hv" ]; then
					log "wifi_aql_threshold_us ($tu) sous le high AQL ($hv)"
					err=1
				fi
			fi
		fi
		;;
	custom)
		v=$(cfg wifi_aql_threshold_us)
		if [ -z "$v" ]; then
			log "wifi_aql_threshold=custom demande wifi_aql_threshold_us"
			err=1
		elif ! uint_range "$v" 1 50000; then
			log "wifi_aql_threshold_us invalide : '$v' (1 a 50000 us)"
			err=1
		elif [ "$(norm_uint "$v")" -lt "$hv" ]; then
			log "wifi_aql_threshold_us ($v) sous le high AQL ($hv)"
			err=1
		fi
		;;
	*)
		if ! uint_range "$v" 1 50000; then
			log "wifi_aql_threshold invalide : '$v' (auto, own, custom ou 1 a 50000 us)"
			err=1
		elif [ "$(norm_uint "$v")" -lt "$hv" ]; then
			log "wifi_aql_threshold ($v) sous le high AQL ($hv)"
			err=1
		fi
		;;
	esac
	v=$(cfg wifi_data_tx_count)
	if [ -n "$v" ] && ! uint_range "$v" 1 31; then
		log "wifi_data_tx_count invalide : '$v' (1 a 31)"
		err=1
	fi
	v=$(cfg wifi_vo_aggr)
	if [ -n "$v" ] && ! is_bool "$v"; then
		log "wifi_vo_aggr invalide : '$v' (0 ou 1)"
		err=1
	fi
	for k in $WIFI_FQ_KEYS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		is_u32 "$v" || { log "$k invalide : '$v' (entier de 0 a 4294967295)"; err=1; }
	done
	v=$(cfg wifi_airtime_flags)
	if [ -n "$v" ] && ! uint_range "$v" 0 3; then
		log "wifi_airtime_flags invalide : '$v' (0 a 3)"
		err=1
	fi
	return "$err"
}

# validate : verifie toutes les valeurs, signale chacune de celles qui sont
# invalides, et renvoie 1 s'il y en a au moins une.
validate() {
	local err=0 k v s

	is_ifname "$DEV" || { log "device invalide : '$DEV'"; err=1; }
	case "$QDISC" in
	cake_mq | cake | cake-wnd) ;;
	*) log "qdisc invalide : '$QDISC' (cake_mq, cake ou cake-wnd)"; err=1 ;;
	esac
	if [ "$QDISC" = cake-wnd ] && [ ! -w "$WND_PARAM" ]; then
		log "cake-wnd demande mais $WND_PARAM absent : ce module sch_cake n'a pas le clamp"
		err=1
	fi
	is_rate "$BW" || { log "bandwidth invalide : '$BW' (ex. 850Mbit ou unlimited)"; err=1; }
	case "$DIFF" in
	besteffort | diffserv3 | diffserv4 | diffserv8 | precedence) ;;
	*) log "diffserv invalide : '$DIFF'"; err=1 ;;
	esac
	case "$FLOW" in
	flowblind | srchost | dsthost | hosts | flows | dual-srchost | dual-dsthost | triple-isolate) ;;
	*) log "flow_isolation invalide : '$FLOW'"; err=1 ;;
	esac
	is_bool "$QDMA_DIM" || { log "qdma_tx_dim invalide : '$QDMA_DIM' (0 ou 1)"; err=1; }
	is_bool "$RX_DIM" || { log "rx_dim_per_ring invalide : '$RX_DIM' (0 ou 1)"; err=1; }
	# Refuses 1 without the kernel parameter here, before any qdisc is touched
	# (apply_qdma_dim/apply_rx_dim stay as the last-line check).
	if [ "$QDMA_DIM" = 1 ] && [ ! -e "$MTK_DIM_PARAM" ]; then
		log "qdma_tx_dim=1 mais $MTK_DIM_PARAM absent : noyau sans 999-2731"
		err=1
	fi
	if [ "$RX_DIM" = 1 ] && [ ! -e "$RX_DIM_PARAM" ]; then
		log "rx_dim_per_ring=1 mais $RX_DIM_PARAM absent : noyau sans 999-9940"
		err=1
	fi
	is_bool "$OWNERSHIP_GUARD" || { log "ownership_guard invalide : '$OWNERSHIP_GUARD' (0 ou 1)"; err=1; }
	is_bool "$OWNERSHIP_STRICT" || { log "ownership_strict invalide : '$OWNERSHIP_STRICT' (0 ou 1)"; err=1; }
	for k in "$OWNERSHIP_PROTECTED" "$OWNERSHIP_DEFAULTS"; do
		[ -n "$k" ] || continue
		for v in $k; do
			printf '%s\n' "$v" | grep -Eq '^[A-Za-z0-9_-]+$' ||
				{ log "liste de kinds invalide (ownership_protected_kinds/ownership_default_kinds) : '$k' (noms separes par des espaces)"; err=1; break; }
		done
	done
	# Un kind dans les deux listes serait remplacable en silence (les defauts
	# gagnent) : refuse explicitement.
	for v in $OWNERSHIP_PROTECTED; do
		sys_list_has "$OWNERSHIP_DEFAULTS" "$v" &&
			{ log "kind '$v' present dans ownership_protected_kinds ET ownership_default_kinds"; err=1; }
	done
	is_bool "$NAT" || { log "nat invalide : '$NAT' (0 ou 1)"; err=1; }
	is_bool "$WASH" || { log "wash invalide : '$WASH' (0 ou 1)"; err=1; }
	case "$ACK" in
	none | ack-filter | ack-filter-aggressive) ;;
	*) log "ack_filter invalide : '$ACK'"; err=1 ;;
	esac
	is_bool "$SPLIT" || { log "split_gso invalide : '$SPLIT' (0 ou 1)"; err=1; }
	is_rtt "$RTT" || { log "rtt invalide : '$RTT' (ex. 30ms ou regional)"; err=1; }
	case "$LINK" in
	noatm | atm | ptm) ;;
	*) log "link_type invalide : '$LINK' (noatm, atm ou ptm)"; err=1 ;;
	esac
	if is_int "$OVH" && [ "$OVH" -ge -64 ] && [ "$OVH" -le 256 ]; then :; else
		log "overhead invalide : '$OVH' (entier de -64 a 256)"
		err=1
	fi
	if is_uint "$MPU" && [ "$MPU" -le 256 ]; then :; else
		log "mpu invalide : '$MPU' (entier de 0 a 256)"
		err=1
	fi
	if [ -n "$MEMLIMIT" ] && ! is_memlimit "$MEMLIMIT"; then
		log "memlimit invalide : '$MEMLIMIT' (ex. 32Mb)"
		err=1
	fi
	case "$ECN_EG" in
	keep | clear) ;;
	*) log "ecn_egress invalide : '$ECN_EG' (keep ou clear)"; err=1 ;;
	esac
	case "$ECN_IG" in
	keep | clear) ;;
	*) log "ecn_ingress invalide : '$ECN_IG' (keep ou clear)"; err=1 ;;
	esac

	for k in $KNOBS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		if ! is_uint "$v"; then
			log "$k invalide : '$v' (entier positif)"
			err=1
			continue
		fi
		case "$k" in
		sync_time_ns)
			# Cadence de resynchronisation du diviseur (999-712) : a 0, la
			# condition >= serait vraie a chaque paquet de chaque file ; au-
			# dela d'une seconde le diviseur ne se recalcule plus a l'echelle
			# d'un shaper. Ce plafond ferme aussi le produit u32 x
			# sync_time_ns de 999-715 et 999-719 sous 2^64.
			if [ "${#v}" -gt 10 ] || [ "$v" -lt 1 ] || [ "$v" -gt 1000000000 ]; then
				log "sync_time_ns invalide : '$v' (1 a 1000000000 ns)"
				err=1
			fi
			;;
		active_hold)
			# hold = active_hold x sync_time_ns (999-719) est ajoute a
			# last_active, un compteur u64 de ns depuis le boot : au-dela
			# d'une seconde la memoire d'activite n'a plus de sens face a
			# la fenetre amont de 1 ms.
			if [ "${#v}" -gt 10 ] || [ "$v" -gt 1000000000 ]; then
				log "active_hold invalide : '$v' (0 a 1000000000)"
				err=1
			else
				s=$(cfg sync_time_ns)
				# $(()) lirait un zero de tete en octal : forme decimale,
				# sinon repli sur le defaut (sync_time_ns invalide est deja
				# signale plus haut).
				while [ "${s#0}" != "$s" ]; do s=${s#0}; done
				[ "$s" -ge 1 ] && [ "$s" -le 1000000000 ] || s=200000
				if [ "$v" -gt 0 ] && [ "$v" -gt "$((1000000000 / s))" ]; then
					log "active_hold x sync_time_ns > 1000000000 ns : '$v' x '$s'"
					err=1
				fi
			fi
			;;
		rebalance)
			[ "$v" -le 2 ] || { log "rebalance invalide : '$v' (0, 1 ou 2)"; err=1; }
			;;
		tin_share)
			[ "$v" -le 1 ] || { log "tin_share invalide : '$v' (0 ou 1)"; err=1; }
			;;
		tin_hold)
			[ "$v" -ge 1 ] || { log "tin_hold invalide : '$v' (au moins 1)"; err=1; }
			;;
		tin_cap)
			[ "$v" -le 100 ] || { log "tin_cap invalide : '$v' (0 a 100)"; err=1; }
			;;
		ewma_shift | v1_headroom_shift | v1_sat_shift)
			if [ "$v" -lt 1 ] || [ "$v" -gt 8 ]; then
				log "$k invalide : '$v' (1 a 8)"
				err=1
			fi
			;;
		v2_spare_pct)
			[ "$v" -le 100 ] || { log "v2_spare_pct invalide : '$v' (0 a 100)"; err=1; }
			;;
		esac
	done

	validate_dscp || err=1
	validate_sc || err=1
	validate_wifi || err=1

	return "$err"
}

build_args() {
	ARGS="bandwidth $BW $DIFF"
	if [ "$NAT" = 1 ]; then ARGS="$ARGS nat"; else ARGS="$ARGS nonat"; fi
	ARGS="$ARGS $FLOW"
	if [ "$WASH" = 1 ]; then ARGS="$ARGS wash"; else ARGS="$ARGS nowash"; fi
	case "$ACK" in
	none) ARGS="$ARGS no-ack-filter" ;;
	*) ARGS="$ARGS $ACK" ;;
	esac
	if [ "$SPLIT" = 1 ]; then ARGS="$ARGS split-gso"; else ARGS="$ARGS no-split-gso"; fi
	ARGS="$ARGS rtt $RTT $LINK overhead $OVH mpu $MPU"
	[ -z "$MEMLIMIT" ] || ARGS="$ARGS memlimit $MEMLIMIT"
}

lock() {
	local i=0
	if command -v "$FLOCK" > /dev/null 2>&1; then
		if [ -d "$LOCKDIR" ]; then
			log "verrou $LOCKDIR occupe (repertoire mkdir residuel ?), abandon"
			return 1
		fi
		if ! exec 9> "$LOCKDIR"; then
			log "verrou $LOCKDIR impossible a ouvrir, abandon"
			return 1
		fi
		while ! "$FLOCK" -n 9; do
			i=$((i + 1))
			if [ "$i" -ge "$LOCK_TRIES" ]; then
				log "verrou $LOCKDIR occupe, abandon"
				return 1
			fi
			sleep 1
		done
		return 0
	fi
	while ! mkdir "$LOCKDIR" 2> /dev/null; do
		i=$((i + 1))
		if [ "$i" -ge "$LOCK_TRIES" ]; then
			log "verrou $LOCKDIR occupe, abandon"
			return 1
		fi
		sleep 1
	done
	trap 'rmdir "$LOCKDIR" 2> /dev/null' EXIT INT TERM
}

current_qdisc() {
	"$TC" qdisc show dev "$DEV" root 2> /dev/null | head -n 1
}

# Kind du root d'une ligne `tc qdisc show root` (vide si aucune).
root_kind_of() {
	local rk
	case "$1" in
	"qdisc "*) rk=${1#qdisc }; printf '%s' "${rk%% *}" ;;
	esac
}

owner_dev() { sed -n 's/^DEV=//p' "$OWNER" 2> /dev/null | head -n 1; }
owner_root() { sed -n 's/^ROOT=//p' "$OWNER" 2> /dev/null | head -n 1; }
owner_line() { sed -n 's/^LINE=//p' "$OWNER" 2> /dev/null | head -n 1; }

# OWNER : DEV=, ROOT= et, une fois le root pose, LINE= (ligne tc show).
# Un marqueur partiel (avant replace) n'a pas encore de LINE.
write_owner() {
	case "$OWNER" in
	*/*) mkdir -p "${OWNER%/*}" 2> /dev/null ;;
	esac
	rm -f "$OWNER" 2> /dev/null
	{
		umask 077
		printf 'DEV=%s\nROOT=%s\n' "$DEV" "$1"
		[ -n "${2:-}" ] && printf 'LINE=%s\n' "$2"
	} > "$OWNER" 2> /dev/null
	chmod 600 "$OWNER" 2> /dev/null
}

# Le root live (kind $1, ligne tc $2) est-il a nous ? OWNER d'abord (avec
# comparaison de LINE si connue : un root de meme kind pose ensuite par un
# autre outil ne nous appartient pas) ; sinon l'empreinte STATE (device +
# kind en tete de la 1re ligne), ecrite par un start de ce service avant
# l'introduction de OWNER (adoption sans interruption ; la ligne tc peut
# differer si les arguments ont change depuis).
ours_root() {
	local ol
	# OWNER present pour ce device : il fait foi seul (LINE comparee si connue :
	# un root du meme kind pose ensuite par un autre outil n'est pas le notre,
	# meme si l'ancienne empreinte STATE correspond encore).
	if [ "$(owner_dev)" = "$DEV" ]; then
		[ "$(owner_root)" = "$1" ] || return 1
		ol=$(owner_line)
		[ -z "$ol" ] || [ "$ol" = "$2" ]
		return $?
	fi
	# Pas d'OWNER pour ce device : empreinte STATE (start avant OWNER).
	[ -f "$STATE" ] || return 1
	case "$(sed -n 1p "$STATE" 2> /dev/null)" in
	"$DEV $1 "*) return 0 ;;
	esac
	return 1
}

# Liste de kinds espace-separes (ownership_default_kinds / protected_kinds).
# Les blancs (newline/tab d'une option UCI liste) sont normalises.
sys_list_has() {
	local d
	d=$(printf '%s' "$1" | tr '\n\t' '  ')
	case " $d " in *" $2 "*) return 0 ;; esac
	return 1
}

foreign_root() {
	# Pas de root : libre. Kinds par defaut du noyau (liste UCI) : libres.
	[ -n "$1" ] || return 1
	sys_list_has "$OWNERSHIP_DEFAULTS" "$1" && return 1
	# Kinds proteges (liste UCI, defaut cake cake_mq hfsc htb) : a nous ou
	# etrangers. Hors listes : etrangers seulement si ownership_strict=1.
	if sys_list_has "$OWNERSHIP_PROTECTED" "$1"; then
		ours_root "$1" "$2" && return 1
		return 0
	fi
	[ "$OWNERSHIP_STRICT" = 1 ] && return 0
	return 1
}

# cake-wnd is not a qdisc of its own: cake-wnd ships a replacement sch_cake.ko
# and arms its wnd_clamp module parameter. The kind stays cake_mq, so the
# multi-queue root, the shared shaper and the 999-71x knobs are kept.
tc_kind() {
	case "$1" in
	cake-wnd) echo cake_mq ;;
	*) echo "$1" ;;
	esac
}

# The clamp is a module parameter: global to every cake instance on the box and
# kept until reboot, so every apply writes it -- including back to 0 for the two
# other choices, which must not inherit a clamp left by an earlier run.
apply_wnd() {
	local want=0
	[ "$QDISC" = cake-wnd ] && want=1
	if [ ! -e "$WND_PARAM" ]; then
		[ "$want" = 1 ] && return 1
		return 0
	fi
	if ! printf '%s' "$want" > "$WND_PARAM" 2> /dev/null; then
		log "echec d'ecriture de $WND_PARAM"
		return 1
	fi
	log "wnd_clamp=$want ($WND_PARAM)"
	return 0
}

# QDMA's TX moderation layout: 0 keeps the RSS patches' (as before), 1 writes
# it as upstream. The knob only exists where 999-2731 is built in; without it
# the in-tree layout is the only one, so asking for 0 is a no-op and asking
# for 1 is an error rather than a silent lie.
apply_qdma_dim() {
	if [ ! -e "$MTK_DIM_PARAM" ]; then
		[ "$QDMA_DIM" = 1 ] && return 1
		return 0
	fi
	if ! printf '%s' "$QDMA_DIM" > "$MTK_DIM_PARAM" 2> /dev/null; then
		log "echec d'ecriture de $MTK_DIM_PARAM"
		return 1
	fi
	log "qdma_tx_dim=$QDMA_DIM ($MTK_DIM_PARAM)"
	return 0
}

# Adaptive RX moderation per RX ring: 0 keeps one DIM for all RX rings, 1 gives
# each ring its own. The knob only exists where 999-9940 is built in; without
# it each ring's own DIM is not there, so asking for 0 is a no-op and asking
# for 1 is an error rather than a silent lie.
apply_rx_dim() {
	if [ ! -e "$RX_DIM_PARAM" ]; then
		[ "$RX_DIM" = 1 ] && return 1
		return 0
	fi
	if ! printf '%s' "$RX_DIM" > "$RX_DIM_PARAM" 2> /dev/null; then
		log "echec d'ecriture de $RX_DIM_PARAM"
		return 1
	fi
	log "rx_dim_per_ring=$RX_DIM ($RX_DIM_PARAM)"
	return 0
}

# Applique les parametres noyau DSCP demandes par l'UCI. Un parametre absent
# (dscp_restore_nf avant flash d'un noyau avec 999-736, module non charge) est
# signale et ignore : la valeur UCI reste en place pour le prochain start.
# Un echec d'ecriture reel (present mais non inscriptible) fait echouer start,
# comme apply_wnd/apply_qdma_dim.
apply_dscp_params() {
	local k v p
	for k in $DSCP_PARAMS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		p=$(dscp_param_path "$k")
		if [ ! -e "$p" ]; then
			log "$k=$v demande mais $p absent : ignore"
			continue
		fi
		if ! { printf '%s' "$v" > "$p"; } 2> /dev/null; then
			log "echec d'ecriture de $k=$v dans $p"
			return 1
		fi
		log "$k=$v ($p)"
	done
	return 0
}

# Lignes du dry-run pour les parametres DSCP : ce que apply_dscp_params fera.
dscp_check_cmds() {
	local k v p
	for k in $DSCP_PARAMS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		p=$(dscp_param_path "$k")
		if [ ! -e "$p" ]; then
			echo "# $k=$v demande mais $p absent : ignore"
		elif [ ! -w "$p" ]; then
			echo "# $k=$v demande mais $p non inscriptible : echec attendu"
		else
			echo "printf '$v' > $p"
		fi
	done
}

# Applique les parametres de module sch_cake demandes par l'UCI (meme
# contrat que les parametres DSCP : parametre absent = signale et ignore,
# present mais non inscriptible = start echoue ; la valeur est normalisee
# avant ecriture, 0/1 pour mq_bulk_ahead et decimal sans zero de tete pour
# les u32).
apply_sc_params() {
	local k v p
	for k in $SC_PARAMS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		p=$(sc_param_path "$k")
		if [ ! -e "$p" ]; then
			log "$k=$v demande mais $p absent : ignore"
			continue
		fi
		if ! is_sc_bool "$k" && ! is_sc_str "$k"; then
			v=$(norm_uint "$v")
		fi
		if ! { printf '%s' "$v" > "$p"; } 2> /dev/null; then
			log "echec d'ecriture de $k=$v dans $p"
			return 1
		fi
		log "$k=$v ($p)"
	done
	return 0
}

# Lignes du dry-run pour les parametres sch_cake : ce que apply_sc_params fera.
sc_check_cmds() {
	local k v p
	for k in $SC_PARAMS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		p=$(sc_param_path "$k")
		is_sc_bool "$k" || is_sc_str "$k" || v=$(norm_uint "$v")
		if [ ! -e "$p" ]; then
			echo "# $k=$v demande mais $p absent : ignore"
		elif [ ! -w "$p" ]; then
			echo "# $k=$v demande mais $p non inscriptible : echec attendu"
		else
			echo "printf '$v' > $p"
		fi
	done
}

# Ecriture Wi-Fi : mac80211 debugfs et parametres mt76. Les ecritures
# debugfs (aql_txq_limit, aql_threshold, aqm) rendent un EINVAL cosmetique
# apres avoir stocke la valeur (constate sur le routeur) : on ignore le code
# retour et on ne juge que sur la relecture (stats).
wifi_wr() {
	{ printf '%s' "$2" > "$1"; } 2> /dev/null || true
}

# Applique les options Wi-Fi de global : socle AQL par AC sur tous les phy,
# total radio, AQM, airtime_flags, data_tx_count, vo_aggr. Un parametre
# absent est signale et ignore (comme les parametres DSCP) : sans Wi-Fi
# charge au demarrage (S26 avant le driver) le service ne doit pas echouer ;
# le hotplug ieee80211 rappelle `qos-mt6000.sh wifi` quand un phy apparait.
apply_wifi() {
	local phys p ac pair low high thr v k key f norm err=0 qwphy qwlim
	phys=$(wifi_phys)
	qwlim=$("$UCI" -q get qdma-autorate.main.wifi_ac_limits 2> /dev/null)
	qwphy=$("$UCI" -q get qdma-autorate.main.wifi_phy 2> /dev/null)
	qwphy=${qwphy:-phy1}
	pair=$(wifi_aql_pair)
	if [ -n "$pair" ]; then
		low=${pair%% *}; high=${pair#* }
		if [ -n "$phys" ]; then
			for p in $phys; do
				# qdma-autorate tient son propre vecteur par AC sur ce phy
				# (wifi_ac_limits) : ne pas l'ecraser, il le repose au tick.
				if [ -n "$qwlim" ] && [ "$p" = "$qwphy" ]; then
					log "wifi aql_txq_limit phy=$p laisse a qdma-autorate (wifi_ac_limits)"
					continue
				fi
				f="$IEEE80211/$p/aql_txq_limit"
				[ -w "$f" ] || continue
				for ac in 0 1 2 3; do
					wifi_wr "$f" "$ac $low $high
"
				done
				log "wifi aql_txq_limit phy=$p low=$low high=$high (AC 0-3)"
			done
		else
			log "wifi aql_txq_limit=$low/$high demande mais aucun phy sous $IEEE80211 : ignore"
		fi
	fi
	thr=$(wifi_total_value)
	if [ -n "$thr" ]; then
		if [ -n "$phys" ]; then
			for p in $phys; do
				f="$IEEE80211/$p/aql_threshold"
				[ -w "$f" ] || continue
				wifi_wr "$f" "$thr
"
				log "wifi aql_threshold phy=$p $thr"
			done
		else
			log "wifi aql_threshold=$thr demande mais aucun phy sous $IEEE80211 : ignore"
		fi
	fi
	for k in $WIFI_FQ_KEYS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		key=${k#wifi_}
		if [ -n "$phys" ]; then
			for p in $phys; do
				f="$IEEE80211/$p/aqm"
				[ -w "$f" ] || continue
				wifi_wr "$f" "$key $(norm_uint "$v")
"
				log "wifi $key=$(norm_uint "$v") phy=$p"
			done
		else
			log "wifi $key=$v demande mais aucun phy sous $IEEE80211 : ignore"
		fi
	done
	v=$(cfg wifi_airtime_flags)
	if [ -n "$v" ]; then
		if [ -n "$phys" ]; then
			for p in $phys; do
				f="$IEEE80211/$p/airtime_flags"
				[ -w "$f" ] || continue
				wifi_wr "$f" "$(norm_uint "$v")"
				log "wifi airtime_flags=$(norm_uint "$v") phy=$p"
			done
		else
			log "wifi airtime_flags=$v demande mais aucun phy sous $IEEE80211 : ignore"
		fi
	fi
	v=$(cfg wifi_data_tx_count)
	if [ -n "$v" ]; then
		if [ ! -e "$TX_COUNT_PARAM" ]; then
			log "wifi_data_tx_count=$v demande mais $TX_COUNT_PARAM absent : ignore"
		elif ! { printf '%s' "$(norm_uint "$v")" > "$TX_COUNT_PARAM"; } 2> /dev/null; then
			log "echec d'ecriture de data_tx_count=$v dans $TX_COUNT_PARAM"
			err=1
		else
			log "wifi data_tx_count=$(norm_uint "$v") ($TX_COUNT_PARAM)"
		fi
	fi
	v=$(cfg wifi_vo_aggr)
	if [ -n "$v" ]; then
		norm=$(norm_bool "$v")
		if [ ! -e "$VO_AGGR_PARAM" ]; then
			log "wifi_vo_aggr=$norm demande mais $VO_AGGR_PARAM absent : ignore (noyau sans 9999-fs)"
		elif ! { printf '%s' "$norm" > "$VO_AGGR_PARAM"; } 2> /dev/null; then
			log "echec d'ecriture de vo_aggr=$norm dans $VO_AGGR_PARAM"
			err=1
		else
			log "wifi vo_aggr=$norm ($VO_AGGR_PARAM)"
			if [ "$norm" = 0 ]; then
				for f in "$IEEE80211"/*/netdev:*/stations/*/agg_status; do
					[ -w "$f" ] || continue
					# agg_status ne lit qu'une commande par write : une
					# par TID, sinon seul TID 6 est arrete.
					for t in 6 7; do
						wifi_wr "$f" "tx stop $t
"
					done
				done
			fi
		fi
	fi
	return "$err"
}

# Lignes du dry-run : ce que apply_wifi fera.
wifi_check_cmds() {
	local phys p ac pair low high thr v k key qwphy qwlim
	phys=$(wifi_phys)
	qwlim=$("$UCI" -q get qdma-autorate.main.wifi_ac_limits 2> /dev/null)
	qwphy=$("$UCI" -q get qdma-autorate.main.wifi_phy 2> /dev/null)
	qwphy=${qwphy:-phy1}
	pair=$(wifi_aql_pair)
	if [ -n "$pair" ]; then
		low=${pair%% *}; high=${pair#* }
		for p in $phys; do
			if [ -n "$qwlim" ] && [ "$p" = "$qwphy" ]; then
				echo "# wifi aql_txq_limit phy=$p laisse a qdma-autorate (wifi_ac_limits)"
				continue
			fi
			for ac in 0 1 2 3; do
				echo "printf '$ac $low $high' > $IEEE80211/$p/aql_txq_limit"
			done
		done
		[ -n "$phys" ] || echo "# wifi aql $low/$high demande mais aucun phy sous $IEEE80211 : ignore"
	fi
	thr=$(wifi_total_value)
	if [ -n "$thr" ]; then
		for p in $phys; do
			echo "printf '$thr' > $IEEE80211/$p/aql_threshold"
		done
		[ -n "$phys" ] || echo "# wifi aql_threshold=$thr demande mais aucun phy sous $IEEE80211 : ignore"
	fi
	for k in $WIFI_FQ_KEYS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		key=${k#wifi_}
		for p in $phys; do
			echo "printf '$key $(norm_uint "$v")' > $IEEE80211/$p/aqm"
		done
		[ -n "$phys" ] || echo "# wifi $key=$v demande mais aucun phy sous $IEEE80211 : ignore"
	done
	v=$(cfg wifi_airtime_flags)
	if [ -n "$v" ]; then
		for p in $phys; do
			echo "printf '$(norm_uint "$v")' > $IEEE80211/$p/airtime_flags"
		done
		[ -n "$phys" ] || echo "# wifi airtime_flags=$v demande mais aucun phy sous $IEEE80211 : ignore"
	fi
	v=$(cfg wifi_data_tx_count)
	if [ -n "$v" ]; then
		if [ -e "$TX_COUNT_PARAM" ]; then
			echo "printf '$(norm_uint "$v")' > $TX_COUNT_PARAM"
		else
			echo "# wifi_data_tx_count=$v demande mais $TX_COUNT_PARAM absent : ignore"
		fi
	fi
	v=$(cfg wifi_vo_aggr)
	if [ -n "$v" ]; then
		if [ -e "$VO_AGGR_PARAM" ]; then
			echo "printf '$(norm_bool "$v")' > $VO_AGGR_PARAM"
			[ "$(norm_bool "$v")" = 0 ] &&
				echo "# puis 'tx stop 6' et 'tx stop 7' dans chaque .../stations/*/agg_status"
		else
			echo "# wifi_vo_aggr=$(norm_bool "$v") demande mais $VO_AGGR_PARAM absent : ignore"
		fi
	fi
}

apply_knobs() {
	local k v f
	[ "$(tc_kind "$QDISC")" = cake_mq ] || return 0
	if [ -z "$QOS_DEBUGFS" ] && [ ! -d "$DEBUGFS" ]; then
		mount -t debugfs none /sys/kernel/debug 2> /dev/null
	fi
	for k in $KNOBS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		f="$DEBUGFS/$k"
		if [ ! -w "$f" ]; then
			log "reglage $k ignore : $f absent ou en lecture seule"
			continue
		fi
		printf '%s' "$v" > "$f" || log "ecriture de $k=$v echouee"
	done
}

# Effacement des bits ECN, par sens, au moyen d'un qdisc clsact : celui-ci ne
# prend pas la place du qdisc racine (cake_mq reste en place) et son crochet
# s'execute avant l'enfilement, donc cake voit deja les paquets sans ECN.
#   IPv4 : ToS = 2e octet de l'en-tete, ECN = bits 1..0  => retain 0x00030000
#   IPv6 : Traffic Class = octets 0 et 1, ECN = bits 5..4 de l'octet 1
#          => retain 0x00300000
# pedit ne recalcule aucun checksum : IPv4 exige l'action csum iph, et sans le
# mot-cle pipe l'action suivante ne recoit aucun paquet. IPv6 n'a pas de
# checksum d'en-tete.
# Le mot-cle final pass (TC_ACT_OK) termine la classification du crochet
# ingress : les filtres suivants (bpf pref 5, mirred -> ifb4eth1 pref 10) ne
# voient pas l'IP. Mesure 15/12 : avec continue (TC_ACT_UNSPEC) l'IP passe par
# ifb4eth1 mais le debit descendant s'effondre (77-329 Mbps vs 1102 sans
# mirred) -> pass conserve (trafic IP hors ifb, choix Christophe 15/12).
ECN_IP4="action pedit ex munge offset 0 u32 clear retain 0x00030000 pipe action csum iph"
ECN_IP6="action pedit ex munge offset 0 u32 clear retain 0x00300000"

# IPv4 en priorite 1, IPv6 en 2 : a une meme priorite le noyau refuse de
# melanger les classifieurs (u32 d'un cote, matchall de l'autre) et rend
# EINVAL -- mesure sur le routeur.
ecn_del_filters() {
	"$TC" filter del dev "$DEV" "$1" prio 1 2> /dev/null
	"$TC" filter del dev "$DEV" "$1" prio 2 2> /dev/null
	return 0
}

ecn_add_filters() {
	local dir=$1 out
	if ! out=$("$TC" filter add dev "$DEV" "$dir" prio 1 protocol ip u32 \
			match u32 0 0 $ECN_IP4 2>&1); then
		log "filtre ECN $dir IPv4 non pose, trafic IPv4 non modifie : $out"
	fi
	# IPv6 : matchall, pas u32. Sur 6.18.56 la combinaison u32 + pedit est
	# refusee par le noyau (EINVAL) alors que les deux pris separement
	# fonctionnent ; matchall + pedit passe (verifie sur l'appareil).
	if ! out=$("$TC" filter add dev "$DEV" "$dir" prio 2 protocol ipv6 matchall \
			$ECN_IP6 2>&1); then
		log "filtre ECN $dir IPv6 non pose, trafic IPv6 non modifie : $out"
	fi
}

# Un filtre qui n'a pas pu etre pose laisse le shaping intact : on journalise
# et on continue (fail-open), le qdisc racine n'est jamais defait pour cela.
apply_ecn_filters() {
	local dir opt
	if [ "$ECN_EG" = clear ] || [ "$ECN_IG" = clear ]; then
		"$TC" qdisc add dev "$DEV" clsact 2> /dev/null
	fi
	for dir in egress ingress; do
		if [ "$dir" = egress ]; then opt=$ECN_EG; else opt=$ECN_IG; fi
		ecn_del_filters "$dir"
		[ "$opt" = clear ] && ecn_add_filters "$dir"
	done
	return 0
}

do_start() {
	local out cur ifidx stamp old_owner old_state had_owner had_state
	load_config
	is_bool "$ENABLED" || { log "enabled invalide : '$ENABLED' (0 ou 1)"; return 1; }
	if [ "$ENABLED" = 0 ]; then
		validate_dscp || return 1
		apply_dscp_params || return 1
		log "desactive (enabled=0), qdisc non modifie"
		return 0
	fi
	validate || return 1
	build_args
	if [ ! -d "$SYSNET/$DEV" ]; then
		log "interface $DEV absente, qdisc non modifie"
		return 1
	fi
	check_tx_queues || return 1
	cur=$(current_qdisc)
	# Controle de propriete AVANT tout tc : un root pose par un autre outil
	# (cake, cake_mq, hfsc, htb, ou tout kind non par defaut) n'est jamais
	# remplace ; seuls les defauts noyau (mq, fq_codel, ...) et notre propre
	# root (OWNER ou empreinte STATE) sont remplacables.
	if [ "$OWNERSHIP_GUARD" = 1 ] && foreign_root "$(root_kind_of "$cur")" "$cur"; then
		log "$DEV porte deja un qdisc racine '$(root_kind_of "$cur")' non pose par $NAME (autre outil ?) : remplacement refuse (ownership_guard=1)"
		return 1
	fi
	ifidx=$(cat "$SYSNET/$DEV/ifindex" 2> /dev/null)
	stamp="$DEV $(tc_kind "$QDISC") $ARGS if=$ifidx"
	# Meme qdisc demande et toujours en place (meme entree, meme ligne
	# tc show) : ne pas appeler replace, qui remettrait a zero compteurs
	# et flots. Les reglages (wnd, DIM, knobs, ECN, DSCP) restent
	# reappliques plus bas dans tous les cas.
	if [ -f "$STATE" ] && [ -n "$cur" ] &&
		[ "$(sed -n 1p "$STATE" 2> /dev/null)" = "$stamp" ] &&
		[ "$cur" = "$(sed -n 2p "$STATE" 2> /dev/null)" ]; then
		write_owner "$(tc_kind "$QDISC")" "$cur"
		log "qdisc inchange sur $DEV ($(tc_kind "$QDISC")), replace non refait"
	else
		# Marqueurs d'avant ce start : restaures si le replace echoue (un
		# root precedent, a nous, est alors toujours en place).
		had_owner=0
		had_state=0
		[ -f "$OWNER" ] && { had_owner=1; old_owner=$(cat "$OWNER" 2> /dev/null); }
		[ -f "$STATE" ] && { had_state=1; old_state=$(cat "$STATE" 2> /dev/null); }
		# Marqueur partiel avant le replace : un start tue a mi-chemin
		# laisse la trace que ce root a ete pose par nous.
		write_owner "$(tc_kind "$QDISC")"
		# shellcheck disable=SC2086
		if ! out=$("$TC" qdisc replace dev "$DEV" root "$(tc_kind "$QDISC")" $ARGS 2>&1); then
			log "echec de tc qdisc replace : $out"
			if [ "$had_owner" = 1 ]; then
				printf '%s\n' "$old_owner" > "$OWNER" 2> /dev/null
				chmod 600 "$OWNER" 2> /dev/null
			else
				rm -f "$OWNER" 2> /dev/null
			fi
			if [ "$had_state" = 1 ]; then
				printf '%s\n' "$old_state" > "$STATE" 2> /dev/null
			else
				rm -f "$STATE" 2> /dev/null
			fi
			return 1
		fi
		cur=$(current_qdisc)
		case "$cur" in
		"qdisc $(tc_kind "$QDISC") "*) ;;
		*)
			log "verification echouee, qdisc racine de $DEV : '$cur'"
			if "$TC" qdisc del dev "$DEV" root 2> /dev/null; then
				log "qdisc retire : un start rate ne laisse rien en place"
				rm -f "$STATE" "$OWNER" 2> /dev/null
			else
				log "echec de suppression du qdisc apres verification ratee"
			fi
			return 1
			;;
		esac
		write_owner "$(tc_kind "$QDISC")" "$cur"
		printf '%s\n%s\n' "$stamp" "$cur" > "$STATE" 2> /dev/null
	fi
	apply_wnd || {
		log "qdisc pose mais reglages incomplets (wnd_clamp) : stop pour defaire"
		return 1
	}
	apply_qdma_dim || {
		log "qdma_tx_dim demande mais $MTK_DIM_PARAM absent : noyau sans 999-2731"
		log "qdisc pose mais reglages incomplets (qdma_tx_dim) : stop pour defaire"
		return 1
	}
	apply_rx_dim || {
		log "rx_dim_per_ring demande mais $RX_DIM_PARAM absent : noyau sans 999-9940"
		log "qdisc pose mais reglages incomplets (rx_dim_per_ring) : stop pour defaire"
		return 1
	}
	apply_knobs
	apply_ecn_filters
	apply_dscp_params || {
		log "qdisc pose mais reglages incomplets (dscp) : stop pour defaire"
		return 1
	}
	apply_sc_params || {
		log "qdisc pose mais reglages incomplets (sch_cake) : stop pour defaire"
		return 1
	}
	apply_wifi || {
		log "qdisc pose mais reglages incomplets (wifi) : stop pour defaire"
		return 1
	}
	log "actif sur $DEV : $(tc_kind "$QDISC") $ARGS"
	return 0
}

do_stop() {
	local cur kind curkind removed=0 cleanup_ecn=0
	load_config
	is_ifname "$DEV" || { log "device invalide : '$DEV'"; return 1; }
	if [ ! -d "$SYSNET/$DEV" ]; then
		log "interface $DEV absente, rien a supprimer"
		return 0
	fi
	cur=$(current_qdisc)
	kind=$(tc_kind "$QDISC")
	curkind=$(root_kind_of "$cur")
	# L'appartenance se juge sur le root LIVE (OWNER/STATE), pas sur le kind
	# de la config courante : changer qdisc dans l'UCI avant stop supprime
	# bien notre ancien root. Un root etranger n'est ni supprime ni nettoye.
	if [ -z "$curkind" ]; then
		log "pas de qdisc racine sur $DEV, rien a supprimer"
		cleanup_ecn=1
	elif ours_root "$curkind" "$cur" || { [ "$OWNERSHIP_GUARD" = 0 ] && [ "$curkind" = "$kind" ]; }; then
		if "$TC" qdisc del dev "$DEV" root 2> /dev/null; then
			log "qdisc racine supprime sur $DEV ($curkind)"
			removed=1
			cleanup_ecn=1
		else
			log "echec de suppression du qdisc racine $curkind sur $DEV"
			return 1
		fi
	elif [ "$OWNERSHIP_GUARD" = 1 ] && foreign_root "$curkind" "$cur"; then
		log "qdisc racine $curkind sur $DEV non pose par $NAME : non supprime"
	else
		log "pas de qdisc $kind racine sur $DEV, rien a supprimer"
	fi
	# Marqueurs : retires seulement si le root a ete supprime ou est absent ;
	# laisses tels quels sinon (un root etranger reste etranger).
	if [ "$removed" = 1 ] || [ -z "$curkind" ]; then
		rm -f "$STATE" "$OWNER" 2> /dev/null
	fi
	# The clamp is a module parameter: only disarm what this service may have
	# armed (cake-wnd, or a cake_mq root it just removed). Un stop sur un
	# root etranger laisse le parametre tel quel.
	if [ "$removed" = 1 ]; then
		case "$cur" in
		"qdisc cake_mq "*|"qdisc cake "*)
			if [ -e "$WND_PARAM" ] &&
				{ [ "$QDISC" = cake-wnd ] || [ "$curkind" = cake_mq ]; }; then
				printf '0' > "$WND_PARAM" 2> /dev/null && log "wnd_clamp=0"
			fi
			;;
		esac
	fi
	# Un sens n'a pose de filtres ECN que s'il etait configure a clear : ne
	# retirer que ceux-la (prio 1/2 de $DEV appartiennent au service), et
	# seulement si aucun root etranger n'a ete laisse en place.
	if [ "$cleanup_ecn" = 1 ]; then
		[ "$ECN_EG" = clear ] && ecn_del_filters egress
		[ "$ECN_IG" = clear ] && ecn_del_filters ingress
	fi
	return 0
}

# --- snapshot / undo : sauvegarde ciblee avant modification ---------------
# snapshot ecrit dans $BKDIR la config effective de qos-mt6000, de qosmark
# (uci show) et les options flow_offloading* de firewall (liste blanche).
# undo restaure les cles sauvegardees et SUPPRIME les options ajoutees depuis
# dans ces deux configs ; les autres cles (qdma-autorate, etc.) ne sont pas
# touchees. uci show ne rend pas les commentaires : seules les valeurs sont
# restaurees.
bk_option_keys() {
	# cles d'options (cfg.section.option=...) d'une sortie uci show
	sed -n 's/^\([^=.]*\.[^=.]*\.[^=.]*\)=.*/\1/p' "$1" | sort -u
}

bk_section_keys() {
	# cles de sections (cfg.section=type) d'une sortie uci show
	sed -n 's/^\([^=.]*\.[^=.]*\)=.*/\1/p' "$1" | sort -u
}

bk_has_key() {
	# $1 = cle exacte, $2 = fichier de cles (une par ligne)
	awk -v k="$1" '$0 == k { f = 1 } END { exit !f }' "$2"
}

bk_clean() {
	rm -f "$BKDIR/keys.tmp" "$BKDIR/cur.tmp" "$BKDIR/curkeys.tmp" \
		"$BKDIR/vals.tmp" "$BKDIR/secs.tmp" "$BKDIR/cursecs.tmp" 2> /dev/null
}

do_snapshot() {
	local cfg k v tmp
	umask 077
	mkdir -p "$BKDIR" 2> /dev/null || { log "snapshot : $BKDIR impossible a creer"; return 1; }
	chmod 700 "$BKDIR" 2> /dev/null
	# Ecrire tous les .new d'abord, puis renommer : un echec au milieu ne
	# laisse pas une sauvegarde mixte (ancien + nouveau).
	for cfg in $BK_CONFIGS; do
		tmp="$BKDIR/$cfg.uci.new"
		if ! "$UCI" -q show "$cfg" > "$tmp" 2> /dev/null; then
			rm -f "$tmp" "$BKDIR"/*.new 2> /dev/null
			log "snapshot : $cfg illisible, sauvegarde abandonnee"
			return 1
		fi
	done
	tmp="$BKDIR/firewall.keys.new"
	: > "$tmp" 2> /dev/null || { rm -f "$BKDIR"/*.new 2> /dev/null; return 1; }
	for k in $BK_FW_KEYS; do
		v=$("$UCI" -q get "firewall.@defaults[0].$k" 2> /dev/null) || v=
		printf '%s=%s\n' "$k" "$(printf '%s' "$v" | tr '\n' ' ')" >> "$tmp"
	done
	for cfg in $BK_CONFIGS; do
		mv -f "$BKDIR/$cfg.uci.new" "$BKDIR/$cfg.uci" ||
			{ rm -f "$BKDIR"/*.new 2> /dev/null; log "snapshot : ecriture $cfg impossible"; return 1; }
		chmod 600 "$BKDIR/$cfg.uci" 2> /dev/null
	done
	mv -f "$tmp" "$BKDIR/firewall.keys" || { rm -f "$tmp"; log "snapshot : ecriture firewall impossible"; return 1; }
	chmod 600 "$BKDIR/firewall.keys" 2> /dev/null
	date '+%Y-%m-%d %H:%M:%S' > "$BKDIR/date" 2> /dev/null
	chmod 600 "$BKDIR/date" 2> /dev/null
	log "snapshot ecrit dans $BKDIR"
	return 0
}

do_undo() {
	local cfg snap k val st nvals mode
	umask 077
	[ -s "$BKDIR/qos-mt6000.uci" ] || { log "undo : aucune sauvegarde dans $BKDIR"; return 1; }
	trap 'bk_clean; rmdir "$LOCKDIR" 2> /dev/null' EXIT INT TERM
	for cfg in $BK_CONFIGS; do
		snap="$BKDIR/$cfg.uci"
		[ -f "$snap" ] || continue
		bk_option_keys "$snap" > "$BKDIR/keys.tmp"
		if [ "$cfg" = qos-mt6000 ] && [ ! -s "$BKDIR/keys.tmp" ]; then
			log "undo : sauvegarde qos-mt6000 vide ou illisible, abandon"
			return 1
		fi
		if ! "$UCI" -q show "$cfg" > "$BKDIR/cur.tmp" 2> /dev/null; then
			log "undo : $cfg illisible, restauration abandonnee"
			return 1
		fi
		bk_section_keys "$snap" > "$BKDIR/secs.tmp"
		bk_section_keys "$BKDIR/cur.tmp" > "$BKDIR/cursecs.tmp"
		# Sections ajoutees apres le snapshot : les supprimer (une section
		# qosmark 'rule' vide ferait echouer le service). Anonymes (@rule[N]) :
		# index instables, ignorees et signalees.
		while IFS= read -r k; do
			[ -n "$k" ] || continue
			case "$k" in *@*) continue ;; esac
			bk_has_key "$k" "$BKDIR/secs.tmp" || "$UCI" -q delete "$k" 2> /dev/null
		done < "$BKDIR/cursecs.tmp"
		# Sections supprimees depuis le snapshot : les recreer (key=type).
		while IFS= read -r k; do
			[ -n "$k" ] || continue
			case "$k" in
			*@*) log "undo : section anonyme $k ignoree"; continue ;;
			esac
			if ! bk_has_key "$k" "$BKDIR/cursecs.tmp"; then
				st=$(awk -F= -v k="$k" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' "$snap")
				"$UCI" -q set "$k=$st" || { log "undo : section $k impossible a recreer"; return 1; }
			fi
		done < "$BKDIR/secs.tmp"
		bk_option_keys "$BKDIR/cur.tmp" > "$BKDIR/curkeys.tmp"
		# Options presentes aujourd'hui mais absentes de la sauvegarde :
		# retirer (une option ajoutee apres le snapshot ne doit pas survivre).
		while IFS= read -r k; do
			[ -n "$k" ] || continue
			case "$k" in *@*) continue ;; esac
			bk_has_key "$k" "$BKDIR/keys.tmp" || "$UCI" -q delete "$k" 2> /dev/null
		done < "$BKDIR/curkeys.tmp"
		# Restaurer chaque option sauvegardee. Plusieurs lignes = liste UCI :
		# uci set remplace l'option, add_list ajoute une valeur.
		while IFS= read -r k; do
			[ -n "$k" ] || continue
			case "$k" in
			*@*) log "undo : option anonyme $k ignoree"; continue ;;
			esac
			"$UCI" -q delete "$k" 2> /dev/null
			awk -F= -v k="$k" '$1 == k { sub(/^[^=]*=/, ""); print }' "$snap" > "$BKDIR/vals.tmp"
			nvals=$(wc -l < "$BKDIR/vals.tmp" 2> /dev/null | tr -d ' ')
			if [ "${nvals:-0}" -gt 1 ]; then mode=add_list; else mode=set; fi
			while IFS= read -r val; do
				case "$val" in
				\'*\') val=${val#\'}; val=${val%\'} ;;
				esac
				"$UCI" -q "$mode" "$k=$val" || { log "undo : $mode $k en echec"; return 1; }
			done < "$BKDIR/vals.tmp"
		done < "$BKDIR/keys.tmp"
		"$UCI" commit "$cfg" 2> /dev/null || { log "undo : commit $cfg en echec"; return 1; }
	done
	if [ -f "$BKDIR/firewall.keys" ]; then
		while IFS='=' read -r k val; do
			[ -n "$k" ] || continue
			if [ -n "$val" ]; then
				"$UCI" -q set "firewall.@defaults[0].$k=$val" || { log "undo : set firewall $k en echec"; return 1; }
			else
				"$UCI" -q delete "firewall.@defaults[0].$k" 2> /dev/null
			fi
		done < "$BKDIR/firewall.keys"
		"$UCI" commit firewall 2> /dev/null || { log "undo : commit firewall en echec"; return 1; }
	fi
	log "undo : configuration restauree depuis $BKDIR"
	return 0
}

# --- etat du portage QoS-Ex (lecture seule pour LuCI) ----------------------
# owner-status : garde de propriete du root (OWNER/STATE, kind live, verdict).
do_owner_status() {
	local live kind state
	load_config
	echo "== Proprietaire du root (QoS-Ex ownership guard) =="
	case "$OWNERSHIP_GUARD" in
	1) printf 'ownership_guard=1 (refuse/ne supprime pas un root etranger)\n' ;;
	0) printf 'ownership_guard=0 (ancien comportement : remplace/supprime selon le kind)\n' ;;
	*) printf 'ownership_guard=%s (INVALIDE : 0 ou 1 attendu)\n' "$OWNERSHIP_GUARD" ;;
	esac
	printf 'ownership_strict=%s (kind hors listes = etranger si 1)\n' "$OWNERSHIP_STRICT"
	printf 'ownership_protected_kinds=%s\n' "$OWNERSHIP_PROTECTED"
	printf 'ownership_default_kinds=%s\n' "$OWNERSHIP_DEFAULTS"
	live=$(current_qdisc)
	kind=$(root_kind_of "$live")
	printf 'owner_file=%s (%s)\n' "$([ -f "$OWNER" ] && echo present || echo absent)" "$OWNER"
	if [ -f "$OWNER" ]; then
		sed 's/^/  /' "$OWNER" 2> /dev/null
	fi
	printf 'live_root=%s\n' "${live:-aucun}"
	printf 'live_kind=%s\n' "${kind:-aucun}"
	if [ -z "$kind" ]; then
		state=none
	elif ours_root "$kind" "$live"; then
		state=nous
	elif foreign_root "$kind" "$live"; then
		state=etranger
	elif sys_list_has "$OWNERSHIP_DEFAULTS" "$kind"; then
		state=defaut
	else
		state=libre
	fi
	printf 'state=%s\n' "$state"
}

# owner-adopt : ecrit OWNER depuis le root live (adoption explicite).
do_owner_adopt() {
	local live kind
	load_config
	live=$(current_qdisc)
	kind=$(root_kind_of "$live")
	[ -n "$kind" ] || { log "owner-adopt : aucun qdisc racine sur $DEV"; return 1; }
	if sys_list_has "$OWNERSHIP_DEFAULTS" "$kind"; then
		log "owner-adopt : kind par defaut noyau '$kind' non adoptable (il n'a pas besoin de marqueur)"
		return 1
	fi
	write_owner "$kind" "$live"
	log "owner-adopt : OWNER ecrit (kind $kind, $DEV)"
	return 0
}

# owner-clear : retire OWNER et STATE sans toucher au qdisc.
do_owner_clear() {
	rm -f "$OWNER" "$STATE" 2> /dev/null
	log "owner-clear : marqueurs OWNER/STATE retires (qdisc non modifie)"
	return 0
}

# snapshot-status : contenu et date de la derniere sauvegarde.
do_snapshot_status() {
	local cfg f n s fw=0
	echo "== Sauvegarde QoS (snapshot / undo) =="
	printf 'backup_dir=%s\n' "$BKDIR"
	if [ -f "$BKDIR/date" ]; then
		printf 'date=%s\n' "$(cat "$BKDIR/date" 2> /dev/null)"
	else
		echo "date=absent"
	fi
	for cfg in $BK_CONFIGS; do
		f="$BKDIR/$cfg.uci"
		if [ -f "$f" ]; then
			s=$(bk_section_keys "$f" | wc -l | tr -d ' ')
			n=$(bk_option_keys "$f" | wc -l | tr -d ' ')
			printf '%s: %s sections, %s options, %s octets\n' "$cfg" "$s" "$n" "$(wc -c < "$f" 2> /dev/null | tr -d ' ')"
		else
			printf '%s: absent\n' "$cfg"
		fi
	done
	if [ -f "$BKDIR/firewall.keys" ]; then
		fw=$(awk -F= 'NF == 2 && $2 != "" { n++ } END { print n + 0 }' "$BKDIR/firewall.keys")
	fi
	printf 'firewall.flow_offloading*: %s cles renseignees\n' "$fw"
}

# --- reglages systeme (options global.sys_*, actions `system`) -------------
# Reprennent les reglages poses a la main dans rc.local / le hotplug RSS :
# XPS d'ifb4eth1, RPS, affinites IRQ, taskset des NAPI/mt76-tx, hash RSS MTK et
# filtre egress queue_mapping (Test A). `system` ne touche jamais au root
# qdisc, ni a ifb4eth1 (pas de recreation : sys_ifb_queues est controle, pas
# applique). LuCI edite ces options et affiche `system-status`.

validate_sys_rss() {
	printf '%s\n' "$SYS_RSS_HASH" | grep -Eq '^[0-7] [0-7]$' && return 0
	log "sys_rss_hash invalide : '$SYS_RSS_HASH' (deux valeurs 0..7, ex. 3 6)"
	return 1
}

# Masque hex court (1 a 2 chiffres) entre $2 et $3 ; borne la longueur AVANT
# l'arithmetique $((0x...)) (dash/ash echouent sur un hex arbitraire).
sys_hex_ok() {
	local v=$1 lo=$2 hi=$3 z
	case "$v" in '' | *[!0-9a-fA-F]*) return 1 ;; esac
	[ "${#v}" -le 2 ] || return 1
	z=$((0x$v))
	[ "$z" -ge "$lo" ] && [ "$z" -le "$hi" ]
}

validate_system() {
	local err=0 k irq m z
	is_ifname "$DEV" || { log "device invalide : '$DEV'"; err=1; }
	uint_range "$SYS_IFB_QUEUES" 1 16 || { log "sys_ifb_queues invalide : '$SYS_IFB_QUEUES' (1 a 16)"; err=1; }
	for k in $(printf '%s' "$SYS_IFB_XPS" | tr ',' ' '); do
		sys_hex_ok "$k" 1 15 || { log "sys_ifb_xps invalide : '$k' dans '$SYS_IFB_XPS' (masques hex 1..f)"; err=1; break; }
	done
	sys_hex_ok "$SYS_RPS" 0 15 || { log "sys_rps invalide : '$SYS_RPS' (masque hex 0..f)"; err=1; }
	for k in $SYS_IRQ_AFF; do
		case "$k" in
		*:*) ;;
		*) log "sys_irq_affinity invalide : '$k' (attendu irq:masque)"; err=1; continue ;;
		esac
		irq=${k%%:*}; m=${k#*:}
		if ! is_uint "$irq" || [ "${#irq}" -gt 4 ] || [ "$irq" -lt 1 ] || [ "$irq" -gt 4095 ]; then
			log "sys_irq_affinity invalide : irq '$irq' (1..4095)"; err=1
		fi
		sys_hex_ok "$m" 1 15 || { log "sys_irq_affinity invalide : masque '$m' pour irq $irq (hex 1..f)"; err=1; }
	done
	if ! printf '%s\n' "$SYS_NAPI_PHY0" | grep -Eq '^[0-3](,[0-3])*$'; then
		log "sys_napi_phy0 invalide : '$SYS_NAPI_PHY0' (liste de CPU 0..3 separees par des virgules)"; err=1
	fi
	if ! printf '%s\n' "$SYS_NAPI_MTKETH" | grep -Eq '^[0-3](-[0-3])?(,[0-3](-[0-3])?)*$'; then
		log "sys_napi_mtketh invalide : '$SYS_NAPI_MTKETH' (cpuset 0..3, ex. 0-3 ou 0,1)"; err=1
	fi
	if ! printf '%s\n' "$SYS_MT76_TX_CPU" | grep -Eq '^[0-3]$'; then
		log "sys_mt76_tx_cpu invalide : '$SYS_MT76_TX_CPU' (0..3)"; err=1
	fi
	validate_sys_rss || err=1
	case "$SYS_EGRESS_QM" in
	0 | 8 | 9 | 1[0-5]) ;;
	*) log "sys_egress_qm invalide : '$SYS_EGRESS_QM' (0=off ou 8..15)"; err=1 ;;
	esac
	return "$err"
}

sys_nth_cpu() { # $1 = index (0..), $2 = liste "a,b,c"
	local i=0 c
	for c in $(printf '%s' "$2" | tr ',' ' '); do
		[ "$i" = "$1" ] && { printf '%s' "$c"; return; }
		i=$((i + 1))
	done
}

sys_write_if_diff() { # $1 = fichier, $2 = valeur
	local cur
	[ -f "$1" ] || return 1
	cur=$(cat "$1" 2> /dev/null)
	[ "$cur" = "$2" ] && return 0
	printf '%s\n' "$2" > "$1" 2> /dev/null
}

apply_sys_ifb() {
	local n d mask cnt q idx err=0 found=0
	if [ ! -d "$SYSNET/$IFB" ]; then
		log "$IFB absent : XPS non applique"
		return 1
	fi
	n=$(dev_tx_queues "$IFB")
	if [ "$n" -gt 0 ] && [ "$(norm_uint "$n")" != "$(norm_uint "$SYS_IFB_QUEUES")" ]; then
		log "$IFB a $n files TX mais sys_ifb_queues=$SYS_IFB_QUEUES : recreation manuelle requise (non automatique)"
	fi
	cnt=$(printf '%s' "$SYS_IFB_XPS" | tr ',' ' ' | wc -w | tr -d ' ')
	for d in "$SYSNET/$IFB"/queues/tx-*; do
		[ -d "$d" ] || continue
		found=1
		q=${d##*tx-}
		idx=$((q % cnt))
		mask=$(sys_nth_cpu "$idx" "$SYS_IFB_XPS")
		sys_write_if_diff "$d/xps_cpus" "$mask" ||
			{ log "ecriture $d/xps_cpus impossible"; err=1; }
	done
	[ "$found" = 1 ] || { log "$IFB : aucune file tx-* (XPS non applique)"; err=1; }
	return "$err"
}

apply_sys_rps() {
	local dev d err=0 found
	for dev in $SYS_RPS_DEVS; do
		found=0
		for d in "$SYSNET/$dev"/queues/rx-*/rps_cpus; do
			[ -f "$d" ] || continue
			found=1
			sys_write_if_diff "$d" "$SYS_RPS" ||
				{ log "ecriture $d impossible"; err=1; }
		done
		[ "$found" = 1 ] || { log "aucun rps_cpus RX pour $dev (RPS non applique)"; err=1; }
	done
	return "$err"
}

apply_sys_irq() {
	local k irq m f err=0
	for k in $SYS_IRQ_AFF; do
		irq=${k%%:*}; m=${k#*:}
		f="$PROC_IRQ/$irq/smp_affinity"
		if [ ! -w "$f" ]; then
			log "irq $irq : $f absent ou non inscriptible"
			err=1
			continue
		fi
		printf '%s\n' "$m" > "$f" 2> /dev/null ||
			{ log "ecriture $f impossible"; err=1; }
	done
	return "$err"
}

apply_sys_napi() {
	local d c pid i=0 n cpu err=0 seen_phy=0 seen_mtk=0 seen_mt76=0
	if ! command -v "$TASKSET" > /dev/null 2>&1; then
		log "taskset absent : affinites NAPI/mt76-tx non appliquees"
		return 1
	fi
	n=$(printf '%s' "$SYS_NAPI_PHY0" | tr ',' ' ' | wc -w | tr -d ' ')
	for d in "$PROC_DIR"/[0-9]*; do
		[ -d "$d" ] || continue
		pid=${d##*/}
		c=$(cat "$d/comm" 2> /dev/null) || continue
		case "$c" in
		"napi/phy0-0")
			cpu=$(sys_nth_cpu $((i % n)) "$SYS_NAPI_PHY0")
			seen_phy=$((seen_phy + 1))
			"$TASKSET" -p -c "$cpu" "$pid" > /dev/null 2>&1 ||
				{ log "taskset $pid (napi/phy0-0) -> $cpu en echec"; err=1; }
			i=$((i + 1))
			;;
		"napi/mtk_eth-0")
			seen_mtk=$((seen_mtk + 1))
			"$TASKSET" -p -c "$SYS_NAPI_MTKETH" "$pid" > /dev/null 2>&1 ||
				{ log "taskset $pid (napi/mtk_eth-0) -> $SYS_NAPI_MTKETH en echec"; err=1; }
			;;
		mt76-tx*)
			seen_mt76=$((seen_mt76 + 1))
			"$TASKSET" -p -c "$SYS_MT76_TX_CPU" "$pid" > /dev/null 2>&1 ||
				{ log "taskset $pid ($c) -> $SYS_MT76_TX_CPU en echec"; err=1; }
			;;
		esac
	done
	[ "$seen_phy" -gt 0 ] || { log "aucun thread napi/phy0-0 (affinite non appliquee)"; err=1; }
	[ "$seen_mtk" -gt 0 ] || { log "aucun thread napi/mtk_eth-0 (affinite non appliquee)"; err=1; }
	[ "$seen_mt76" -gt 0 ] || { log "aucun thread mt76-tx* (affinite non appliquee)"; err=1; }
	return "$err"
}

apply_sys_rss_hash() {
	local cur want
	if [ ! -w "$MTK_RSS_HASH" ]; then
		log "$MTK_RSS_HASH absent ou non inscriptible : hash RSS non applique"
		return 1
	fi
	set -- $SYS_RSS_HASH
	want="ipv4=$1 ipv6=$2"
	cur=$(cat "$MTK_RSS_HASH" 2> /dev/null)
	case "$cur" in
	"$want" | "$1 $2") ;;
	*) printf '%s %s' "$1" "$2" > "$MTK_RSS_HASH" 2> /dev/null || { log "ecriture $MTK_RSS_HASH impossible"; return 1; } ;;
	esac
	cur=$(cat "$MTK_RSS_HASH" 2> /dev/null)
	case "$cur" in
	"$want" | "$1 $2") return 0 ;;
	esac
	log "relecture $MTK_RSS_HASH inattendue : '$cur' (attendu $want)"
	return 1
}

apply_sys_egress_qm() {
	local out
	if [ "$SYS_EGRESS_QM" = 0 ]; then
		"$TC" filter del dev "$DEV" egress pref 100 2> /dev/null
		return 0
	fi
	"$TC" qdisc add dev "$DEV" clsact 2> /dev/null
	"$TC" filter show dev "$DEV" egress 2> /dev/null |
		grep -Eq "skbedit[[:space:]]+queue_mapping[[:space:]]+$SYS_EGRESS_QM([^0-9]|$)" && return 0
	"$TC" filter del dev "$DEV" egress pref 100 2> /dev/null
	if ! out=$("$TC" filter add dev "$DEV" egress protocol all pref 100 matchall \
		action skbedit queue_mapping "$SYS_EGRESS_QM" 2>&1); then
		log "filtre egress queue_mapping $SYS_EGRESS_QM en echec : $out"
		return 1
	fi
	"$TC" filter show dev "$DEV" egress 2> /dev/null |
		grep -Eq "skbedit[[:space:]]+queue_mapping[[:space:]]+$SYS_EGRESS_QM([^0-9]|$)" &&
		return 0
	log "filtre egress queue_mapping $SYS_EGRESS_QM non verifie apres pose"
	return 1
}

do_system() {
	local err=0
	load_config
	validate_system || return 1
	apply_sys_ifb || err=1
	apply_sys_rps || err=1
	apply_sys_irq || err=1
	apply_sys_napi || err=1
	apply_sys_rss_hash || err=1
	apply_sys_egress_qm || err=1
	if [ "$err" = 0 ]; then
		log "reglages systeme appliques"
	else
		log "reglages systeme : echecs partiels (voir journal)"
	fi
	return "$err"
}

do_system_check() {
	load_config
	validate_system || return 1
	echo "# dry-run reglages systeme (aucune ecriture)"
	echo "XPS $IFB tx-* <- cycle $SYS_IFB_XPS (attendu $SYS_IFB_QUEUES files TX)"
	echo "RPS eth0 eth1 phy0-ap0 phy1-ap0 <- $SYS_RPS"
	echo "IRQ smp_affinity <- $SYS_IRQ_AFF"
	echo "taskset napi/phy0-0 <- $SYS_NAPI_PHY0 ; napi/mtk_eth-0 <- $SYS_NAPI_MTKETH ; mt76-tx* <- $SYS_MT76_TX_CPU"
	echo "printf '$SYS_RSS_HASH' > $MTK_RSS_HASH"
	if [ "$SYS_EGRESS_QM" = 0 ]; then
		echo "tc filter del dev $DEV egress pref 100"
	else
		echo "tc filter add dev $DEV egress protocol all pref 100 matchall action skbedit queue_mapping $SYS_EGRESS_QM"
	fi
	return 0
}

do_system_status() {
	local k irq d c pid qm
	echo "== Reglages systeme (live, lecture seule) =="
	printf 'rss_hash=%s\n' "$(cat "$MTK_RSS_HASH" 2> /dev/null || echo absent)"
	for d in $SYS_RPS_DEVS; do
		printf 'rps.%s=%s\n' "$d" "$(cat "$SYSNET/$d/queues/rx-0/rps_cpus" 2> /dev/null || echo absent)"
	done
	for k in $SYS_IRQ_AFF; do
		irq=${k%%:*}
		printf 'irq.%s=%s\n' "$irq" "$(cat "$PROC_IRQ/$irq/smp_affinity" 2> /dev/null || echo absent)"
	done
	echo "napi.phy0-0 :"
	for d in "$PROC_DIR"/[0-9]*; do
		[ -d "$d" ] || continue
		[ "$(cat "$d/comm" 2> /dev/null)" = "napi/phy0-0" ] || continue
		c=$(sed -n 's/^Cpus_allowed_list:[[:space:]]*//p' "$d/status" 2> /dev/null)
		printf '  pid %s cpus=%s\n' "${d##*/}" "${c:-?}"
	done
	for d in "$PROC_DIR"/[0-9]*; do
		[ -d "$d" ] || continue
		c=$(cat "$d/comm" 2> /dev/null) || continue
		case "$c" in
		"napi/mtk_eth-0" | mt76-tx*)
			printf '%s pid %s cpus=%s\n' "$c" "${d##*/}" \
				"$(sed -n 's/^Cpus_allowed_list:[[:space:]]*//p' "$d/status" 2> /dev/null)"
			;;
		esac
	done
	printf 'ifb_queues=%s\n' "$(dev_tx_queues "$IFB")"
	printf 'ifb_xps=%s\n' "$(for d in "$SYSNET/$IFB"/queues/tx-*; do [ -f "$d/xps_cpus" ] && cat "$d/xps_cpus" 2> /dev/null; done | tr '\n' ',' | sed 's/,$//')"
	qm=$("$TC" filter show dev "$DEV" egress 2> /dev/null |
		sed -n 's/.*skbedit[[:space:]][[:space:]]*queue_mapping[[:space:]][[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n 1)
	printf 'egress_qm=%s\n' "${qm:-off}"
}

do_check() {
	local k v opt
	load_config
	is_bool "$ENABLED" || { log "enabled invalide : '$ENABLED' (0 ou 1)"; return 1; }
	if [ "$ENABLED" = 0 ]; then
		validate_dscp || return 1
		echo "desactive (enabled=0) : aucune commande qdisc"
		dscp_check_cmds
		return 0
	fi
	if command -v queue_select > /dev/null 2>&1 && command -v qs_validate > /dev/null 2>&1; then
		queue_select || return 1
		qs_validate || return 1
	else
		validate || return 1
		build_args
	fi
	check_tx_queues || return 1
	if command -v qs_plan > /dev/null 2>&1; then
		qs_plan
	else
		echo "tc qdisc replace dev $DEV root $(tc_kind "$QDISC") $ARGS"
	fi
	[ -e "$WND_PARAM" ] && echo "printf '$([ "$QDISC" = cake-wnd ] && echo 1 || echo 0)' > $WND_PARAM"
	[ -e "$MTK_DIM_PARAM" ] && echo "printf '$QDMA_DIM' > $MTK_DIM_PARAM"
	[ -e "$RX_DIM_PARAM" ] && echo "printf '$RX_DIM' > $RX_DIM_PARAM"
	if [ -e "$PPE_XDP_PARAM" ]; then
		if [ "$(norm_bool "$(fw_get firewall.@defaults[0].flow_offloading)")" = 1 ] &&
			[ "$(norm_bool "$(fw_get firewall.@defaults[0].flow_offloading_hw)")" = 1 ]; then
			echo "printf '1' > $PPE_XDP_PARAM"
		else
			echo "printf '0' > $PPE_XDP_PARAM"
		fi
	fi
	if [ "$(tc_kind "$QDISC")" = cake_mq ]; then
		for k in $KNOBS; do
			v=$(cfg "$k")
			[ -z "$v" ] || echo "printf '$v' > $DEBUGFS/$k"
		done
	fi
	for opt in "$ECN_EG" "$ECN_IG"; do
		[ "$opt" = clear ] || continue
		echo "tc qdisc add dev $DEV clsact"
		break
	done
	if [ "$ECN_EG" = clear ]; then
		echo "tc filter add dev $DEV egress prio 1 protocol ip u32 match u32 0 0 $ECN_IP4"
		echo "tc filter add dev $DEV egress prio 2 protocol ipv6 matchall $ECN_IP6"
	fi
	if [ "$ECN_IG" = clear ]; then
		echo "tc filter add dev $DEV ingress prio 1 protocol ip u32 match u32 0 0 $ECN_IP4"
		echo "tc filter add dev $DEV ingress prio 2 protocol ipv6 matchall $ECN_IP6"
	fi
	dscp_check_cmds
	sc_check_cmds
	wifi_check_cmds
	return 0
}

# Vue LECTURE SEULE de la chaine que ce service ne possede pas : l'ifb et son mirred
# (rc.local), le cap QDMA et les files LAN (qdma-autorate). Aucune ecriture, aucun
# demarrage : au moment ou S26 demarre, la moitie de cette chaine n'existe pas encore.
chain_line() {
	if [ "$1" = ok ]; then
		printf '  ok  %-24s %s\n' "$2" "$3"
	else
		printf '  KO  %-24s %s\n' "$2" "$3"
		CHAIN_KO=$((CHAIN_KO + 1))
	fi
}

chain_check() {
	local st q f x
	CHAIN_KO=0
	printf '== chaine (lecture seule) ==\n'
	if [ -e "$SYSNET/$IFB" ]; then
		# un ifb n'a pas de porteuse : son operstate reste "unknown". Le seul
		# critere juste est le drapeau IFF_UP (bit 0 de flags).
		st=$(cat "$SYSNET/$IFB/flags" 2> /dev/null)
		case "$st" in
		0x*|0X*) st=$((st)) ;; *) st=0 ;;
		esac
		if [ $((st & 1)) -eq 1 ]; then
			chain_line ok "$IFB" "present, IFF_UP"
		else
			chain_line ko "$IFB" "present mais DOWN (flags $st)"
		fi
		q=$("$TC" qdisc show dev "$IFB" 2> /dev/null)
		case "$q" in
		*cake*) f=$(printf '%s\n' "$q" | grep -c ingress)
			[ "$f" -ge 1 ] && chain_line ok "$IFB qdisc" "cake, mode ingress" ||
				chain_line ko "$IFB qdisc" "cake SANS ingress (le clamp ne marche pas)"
			;;
		*) chain_line ko "$IFB qdisc" "pas de cake" ;;
		esac
		case "$q" in
		*clsact*) chain_line ok "$IFB clsact" "present" ;;
		*) chain_line ko "$IFB clsact" "absent" ;;
		esac
		# XPS de l'ifb (rc.local l.56-74, mecanisme SQM 109/110 adapte a la
		# vue chain) : une file TX par CPU, 1/2/4/8 sur tx-0..3, pour que
		# chaque CPU de RPS ait sa sous-file cake_mq. Lecture seule.
		f=""
		for q in 0 1 2 3; do
			if [ -d "$SYSNET/$IFB/queues/tx-$q" ]; then
				x=$(sed 's/^0*//' "$SYSNET/$IFB/queues/tx-$q/xps_cpus" 2> /dev/null |
					head -n 1)
				[ "$x" = "$((1 << q))" ] ||
					f="${f:+$f, }tx-$q=${x:-?}"
			else
				f="${f:+$f, }tx-$q absent"
			fi
		done
		if [ -z "$f" ]; then
			chain_line ok "$IFB xps" "tx-0..3 -> 1/2/4/8 (une file par CPU)"
		else
			chain_line ko "$IFB xps" "attendu 1/2/4/8 : $f"
		fi
	else
		chain_line ko "$IFB" "absent (rc.local l.57-60)"
	fi
	if "$TC" filter show dev "$DEV" ingress 2> /dev/null | grep -q "mirred.*$IFB"; then
		chain_line ok "mirred $DEV" "redirect vers $IFB"
	else
		chain_line ko "mirred $DEV" "absent (rc.local l.144)"
	fi
	if [ -r "$PROC_MODULES" ]; then
		if grep -q "^qdma_rl " "$PROC_MODULES"; then
			chain_line ok "kmod qdma_rl" "charge"
		else
			chain_line ko "kmod qdma_rl" "absent (apk add kmod-qdma-rl)"
		fi
	else
		chain_line ko "kmod qdma_rl" "$PROC_MODULES illisible"
	fi
	if [ -r "$QDMA_PARAM/reg" ]; then
		q=$(head -n 1 "$QDMA_PARAM/reg" 2> /dev/null)
		case "$q" in
		*mode=scheduler*) chain_line ok "qdma mode" "scheduler (plafond agrege)" ;;
		*mode=queue*) chain_line ok "qdma mode" "queue (plafond par file)" ;;
		*) chain_line ko "qdma mode" "inconnu : '$q'" ;;
		esac
		case "$q" in
		*capped=1*) chain_line ok "qdma cap" "arme" ;;
		*) chain_line ko "qdma cap" "non arme" ;;
		esac
	else
		chain_line ko "qdma parametres" "$QDMA_PARAM absent"
	fi
	q=$("$TC" qdisc show dev eth0 2> /dev/null)
	case "$q" in
	*mq*) chain_line ok "eth0" "mq present" ;;
	*) chain_line ko "eth0" "pas de mq (qdma-autorate)" ;;
	esac
	f=$(printf '%s\n' "$q" | grep -c cake)
	[ "$f" -ge 1 ] && chain_line ok "eth0 cake" "$f file(s)" ||
		chain_line ko "eth0 cake" "aucune (qdma-autorate)"
	if [ "$(poc_state_name)" = active ]; then
		echo "  note PoC actif : le handoff Wi-Fi descendant (PPE -> ADMA -> XDP -> mac80211) contourne ifb4eth1/cake_mq ingress ; cette chaine ne voit que les flux restant sur le host."
	fi
	[ "$CHAIN_KO" -eq 0 ] && echo "  -> chaine complete" ||
		echo "  -> $CHAIN_KO etage(s) en defaut"
	return 0
}

do_status() {
	local k
	load_config
	echo "== configuration =="
	do_check
	echo "== qdisc reel sur $DEV =="
	current_qdisc
	echo "== clamp (sch_cake) =="
	if [ -r "$MTK_DIM_PARAM" ]; then
		echo "qdma_tx_dim=$(cat "$MTK_DIM_PARAM")"
	else
		echo "qdma_tx_dim absent (noyau sans 999-2731)"
	fi
	if [ -r "$RX_DIM_PARAM" ]; then
		echo "rx_dim_per_ring=$(cat "$RX_DIM_PARAM")"
	else
		echo "rx_dim_per_ring absent (noyau sans 999-9940)"
	fi
	if [ -r "$WND_PARAM" ]; then
		echo "wnd_clamp=$(cat "$WND_PARAM")"
	else
		echo "wnd_clamp absent (module sans clamp)"
	fi
	if [ -r "$PPE_XDP_PARAM" ]; then
		echo "ppe_wifi_xdp=$(cat "$PPE_XDP_PARAM" 2> /dev/null)"
	else
		echo "ppe_wifi_xdp absent (noyau sans 9999-950)"
	fi
	echo "== parametres sch_cake =="
	for k in $SC_PARAMS; do
		p=$(sc_param_path "$k")
		if [ -r "$p" ]; then
			echo "$k=$(cat "$p")"
		else
			echo "$k absent"
		fi
	done
	echo "== compteurs wnd (lecture seule) =="
	for k in $SC_COUNTERS; do
		p=$(sc_param_path "$k")
		if [ -r "$p" ]; then
			echo "$k=$(cat "$p")"
		fi
	done
	echo "== reglages debugfs =="
	for k in $KNOBS; do
		if [ -r "$DEBUGFS/$k" ]; then
			echo "$k=$(cat "$DEBUGFS/$k")"
		fi
	done
	echo "== wifi (live) =="
	for k in $TX_COUNT_PARAM $VO_AGGR_PARAM; do
		[ -r "$k" ] && echo "${k##*/}=$(cat "$k")"
	done
	for k in $INDEXED_TOKENS_PARAM $WED_ENABLE_PARAM; do
		[ -r "$k" ] && echo "${k##*/}=$(cat "$k")"
	done
	for p in $(wifi_phys); do
		echo "-- $p"
		for k in aql_txq_limit aql_threshold airtime_flags aqm; do
			[ -r "$IEEE80211/$p/$k" ] && echo "$k=$(tr '\n' ' ' < "$IEEE80211/$p/$k")"
		done
	done
	chain_check
	return 0
}

# Accumule les problemes de l'action stats en tableau JSON.
PROBLEMS=
PSEP=
problem() {
	PROBLEMS=$PROBLEMS$PSEP$(json_string "$1")
	PSEP=,
}

# do_stats : etat reel en JSON pour la page LuCI. LECTURE SEULE : aucun tc qui
# ecrit, aucun debugfs ecrit, aucun verrou pris (une lecture pendant un start
# peut voir l'instant d'avant ou d'apres, jamais un etat arme).
do_stats() {
	local root kind sep k v f st q actual exp ecn_eg ecn_ig p got bad qdma_wphy qdma_wlim wphys wpair wlo whi wthr max
	local ifb_present=false ifb_up=false ifb_cake=false ifb_ingress=false ifb_clsact=false mirred=false
	load_config
	PROBLEMS=
	PSEP=

	root=$(current_qdisc)
	kind=
	case "$root" in
	"qdisc "*) kind=$(printf '%s' "${root#qdisc }" | cut -d' ' -f1) ;;
	esac

	printf '{"config":{"enabled":%s,"device":%s,"qdisc":%s,"bandwidth":%s,"ecn_egress":%s,"ecn_ingress":%s,"qdma_tx_dim":%s,"rx_dim_per_ring":%s,"dscp":{"learn":%s,"restore":%s,"restore_nf":%s},"knobs":{' \
		"$(json_uint_or_null "$ENABLED")" "$(json_string "$DEV")" \
		"$(json_string "$QDISC")" "$(json_string "$BW")" \
		"$(json_string "$ECN_EG")" "$(json_string "$ECN_IG")" \
		"$(json_uint_or_null "$QDMA_DIM")" "$(json_uint_or_null "$RX_DIM")" \
		"$(dscp_cfg_json dscp_learn)" "$(dscp_cfg_json dscp_restore)" \
		"$(dscp_cfg_json dscp_restore_nf)"
	sep=
	for k in $KNOBS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		printf '%s%s:%s' "$sep" "$(json_string "$k")" "$(json_string "$v")"
		sep=,
	done
	printf '},"sch_params":{'
	sep=
	for k in $SC_PARAMS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		printf '%s%s:%s' "$sep" "$(json_string "$k")" "$(json_string "$v")"
		sep=,
	done
	printf '},"wifi":{'
	sep=
	for k in wifi_aql wifi_aql_low wifi_aql_high wifi_aql_threshold wifi_aql_threshold_us wifi_data_tx_count wifi_vo_aggr wifi_fq_limit wifi_fq_memory_limit wifi_fq_quantum wifi_airtime_flags; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		printf '%s%s:%s' "$sep" "$(json_string "$k")" "$(json_string "$v")"
		sep=,
	done
	# Vecteur par AC de qdma-autorate (autre paquet), en lecture seule ici.
	v=$("$UCI" -q get qdma-autorate.main.wifi_ac_limits 2> /dev/null)
	if [ -n "$v" ]; then
		printf '%s"qdma_wifi_ac_limits":%s' "$sep" "$(json_string "$v")"
		sep=,
	fi
	v=$("$UCI" -q get qdma-autorate.main.wifi_phy 2> /dev/null)
	v=${v:-phy1}
	printf '%s"qdma_wifi_phy":%s' "$sep" "$(json_string "$v")"
	printf '}},'

	printf '"live":{"root":%s,"root_kind":%s,"qdiscs":' \
		"$(json_string "$root")" "$(json_string "$kind")"
	"$TC" -s qdisc show dev "$DEV" 2> /dev/null | json_lines
	printf ',"knobs":{'
	sep=
	for k in $KNOBS; do
		f="$DEBUGFS/$k"
		[ -r "$f" ] || continue
		v=$(cat "$f" 2> /dev/null)
		printf '%s%s:%s' "$sep" "$(json_string "$k")" "$(json_string "$v")"
		sep=,
	done
	printf '},"stats_lines":'
	if [ -r "$DEBUGFS/stats" ]; then
		cat "$DEBUGFS/stats" 2> /dev/null | json_lines
	else
		printf '[]'
	fi
	printf ',"wnd_clamp":'
	if [ -r "$WND_PARAM" ]; then
		json_bool_or_null "$(cat "$WND_PARAM" 2> /dev/null)"
	else
		printf 'null'
	fi
	printf ',"qdma_tx_dim":'
	if [ -r "$MTK_DIM_PARAM" ]; then
		json_bool_or_null "$(cat "$MTK_DIM_PARAM" 2> /dev/null)"
	else
		printf 'null'
	fi
	printf ',"rx_dim_per_ring":'
	if [ -r "$RX_DIM_PARAM" ]; then
		json_bool_or_null "$(cat "$RX_DIM_PARAM" 2> /dev/null)"
	else
		printf 'null'
	fi
	printf ',"wifi":{'
	printf '"data_tx_count":'
	if [ -r "$TX_COUNT_PARAM" ]; then
		json_uint_or_null "$(norm_uint "$(cat "$TX_COUNT_PARAM" 2> /dev/null)")"
	else
		printf 'null'
	fi
	printf ',"vo_aggr":'
	if [ -r "$VO_AGGR_PARAM" ]; then
		json_bool_or_null "$(cat "$VO_AGGR_PARAM" 2> /dev/null)"
	else
		printf 'null'
	fi
	printf ',"indexed_tokens":'
	if [ -r "$INDEXED_TOKENS_PARAM" ]; then
		json_bool_or_null "$(cat "$INDEXED_TOKENS_PARAM" 2> /dev/null)"
	else
		printf 'null'
	fi
	printf ',"wed_enable":'
	if [ -r "$WED_ENABLE_PARAM" ]; then
		json_bool_or_null "$(cat "$WED_ENABLE_PARAM" 2> /dev/null)"
	else
		printf 'null'
	fi
	printf ',"phys":{'
	sep=
	for p in $(wifi_phys); do
		printf '%s%s:{"aql_txq_limit":' "$sep" "$(json_string "$p")"
		if [ -r "$IEEE80211/$p/aql_txq_limit" ]; then
			json_string "$(tr '\n' ';' < "$IEEE80211/$p/aql_txq_limit" 2> /dev/null)"
		else
			printf 'null'
		fi
		printf ',"aql_threshold":'
		if [ -r "$IEEE80211/$p/aql_threshold" ]; then
			json_uint_or_null "$(norm_uint "$(cat "$IEEE80211/$p/aql_threshold" 2> /dev/null)")"
		else
			printf 'null'
		fi
		printf ',"airtime_flags":'
		if [ -r "$IEEE80211/$p/airtime_flags" ]; then
			json_uint_or_null "$(airtime_val "$IEEE80211/$p/airtime_flags")"
		else
			printf 'null'
		fi
		printf ',"aqm":'
		if [ -r "$IEEE80211/$p/aqm" ]; then
			json_string "$(tr '\n' ';' < "$IEEE80211/$p/aqm" 2> /dev/null | cut -c1-400)"
		else
			printf 'null'
		fi
		printf '}'
		sep=,
	done
	printf '}}'
	printf ',"dscp":{"learn":%s,"restore":%s,"restore_nf":%s}' \
		"$(dscp_live_json dscp_learn)" "$(dscp_live_json dscp_restore)" \
		"$(dscp_live_json dscp_restore_nf)"
	printf ',"sch_params":{'
	sep=
	for k in $SC_PARAMS; do
		f=$(sc_param_path "$k")
		printf '%s%s:' "$sep" "$(json_string "$k")"
		if [ -r "$f" ]; then
			v=$(cat "$f" 2> /dev/null)
			if is_sc_str "$k"; then
				json_string "$v"
			else
				if is_sc_bool "$k"; then v=$(norm_bool "$v"); else v=$(norm_uint "$v"); fi
				json_uint_or_null "$v"
			fi
		else
			printf 'null'
		fi
		sep=,
	done
	printf '},"wnd_counters":{'
	sep=
	for k in $SC_COUNTERS; do
		f=$(sc_param_path "$k")
		printf '%s%s:' "$sep" "$(json_string "$k")"
		if [ -r "$f" ]; then
			json_uint_or_null "$(norm_uint "$(cat "$f" 2> /dev/null)")"
		else
			printf 'null'
		fi
		sep=,
	done
	printf '}'

	if [ -e "$SYSNET/$IFB" ]; then
		ifb_present=true
		st=$(cat "$SYSNET/$IFB/flags" 2> /dev/null)
		case "$st" in
		0x* | 0X*) st=$((st)) ;;
		*) st=0 ;;
		esac
		[ $((st & 1)) -eq 1 ] && ifb_up=true
		q=$("$TC" qdisc show dev "$IFB" 2> /dev/null)
		case "$q" in
		*cake*)
			ifb_cake=true
			printf '%s\n' "$q" | grep -q ingress && ifb_ingress=true
			;;
		esac
		case "$q" in
		*clsact*) ifb_clsact=true ;;
		esac
	fi
	"$TC" filter show dev "$DEV" ingress 2> /dev/null | grep -q "mirred.*$IFB" && mirred=true
	ecn_eg=$(ecn_live egress)
	ecn_ig=$(ecn_live ingress)

	printf ',"ecn":{"egress":%s,"ingress":%s},"knobs_all":{' \
		"$(json_string "$ecn_eg")" "$(json_string "$ecn_ig")"
	sep=
	for f in "$DEBUGFS"/*; do
		[ -f "$f" ] && [ -r "$f" ] || continue
		k=${f##*/}
		[ "$k" = stats ] && continue
		v=$(head -c 32 "$f" 2> /dev/null | tr -d '\n')
		# Ne garder que les scalaires numeriques : le dossier cache aussi des
		# vues (regidx, radar_trigger, ...) qui ne sont pas des knobs.
		case "$v" in
		'' | *[!0-9-]*) continue ;;
		esac
		[ ${#v} -le 20 ] || continue
		printf '%s%s:%s' "$sep" "$(json_string "$k")" "$(json_string "$v")"
		sep=,
	done
	printf '},"ifb":{"present":%s,"up":%s,"cake":%s,"cake_ingress":%s,"clsact":%s},"mirred":%s},' \
		"$ifb_present" "$ifb_up" "$ifb_cake" "$ifb_ingress" "$ifb_clsact" "$mirred"

	# --- ecarts configuration <-> etat reel ---------------------------
	# Une valeur qui n'est pas 0/1 n'est pas appliquee par start : la nommer,
	# plutot que la laisser passer pour un "null" muet.
	case "$ENABLED" in
	0 | 1) ;;
	*) problem "enabled: valeur invalide '$ENABLED' (0 ou 1)" ;;
	esac
	if [ "$ENABLED" = 1 ]; then
		[ "$kind" = "$(tc_kind "$QDISC")" ] ||
			problem "qdisc racine: attendu $(tc_kind "$QDISC"), reel ${kind:-aucun}"
	elif [ "$ENABLED" = 0 ]; then
		case "$kind" in
		cake | cake_mq) problem "qdisc $kind present alors que enabled=0" ;;
		esac
	fi
	# L'ECN n'a pas d'etat dans la qdisc : les filtres sont la seule trace.
	if [ "$ENABLED" = 1 ]; then
		[ "$ecn_eg" = "$ECN_EG" ] ||
			problem "ecn egress: config $ECN_EG, filtres $ecn_eg"
		[ "$ecn_ig" = "$ECN_IG" ] ||
			problem "ecn ingress: config $ECN_IG, filtres $ecn_ig"
	fi
	# Les knobs ne sont ecrits que pour cake_mq : comparer ailleurs serait un faux ecart.
	if [ "$ENABLED" = 1 ] && [ "$(tc_kind "$QDISC")" = cake_mq ]; then
		for k in $KNOBS; do
			v=$(cfg "$k")
			[ -n "$v" ] || continue
			f="$DEBUGFS/$k"
			if [ ! -r "$f" ]; then
				problem "$k: config $v, absent du debugfs"
				continue
			fi
			actual=$(cat "$f" 2> /dev/null)
			[ "$(norm_uint "$actual")" = "$(norm_uint "$v")" ] ||
				problem "$k: config $v, reel $actual"
		done
	fi
	if [ "$ENABLED" = 1 ]; then
		# A l'arret, do_start/do_stop laissent le clamp a 0 : c'est l'attendu.
		exp=0
		[ "$QDISC" = cake-wnd ] && exp=1
		if [ -r "$WND_PARAM" ]; then
			actual=$(cat "$WND_PARAM" 2> /dev/null)
			[ "$(norm_bool "$actual")" = "$exp" ] ||
				problem "wnd_clamp: attendu $exp, reel $actual"
		elif [ "$QDISC" = cake-wnd ]; then
			problem "wnd_clamp: parametre absent (module sans le clamp, cake-wnd impossible)"
		fi
		if [ -r "$MTK_DIM_PARAM" ]; then
			actual=$(cat "$MTK_DIM_PARAM" 2> /dev/null)
			[ "$(norm_bool "$actual")" = "$(norm_bool "$QDMA_DIM")" ] ||
				problem "qdma_tx_dim: config $QDMA_DIM, reel $actual"
		elif [ "$QDMA_DIM" = 1 ]; then
			problem "qdma_tx_dim: config 1, parametre absent (noyau sans 999-2731)"
		fi
		if [ -r "$RX_DIM_PARAM" ]; then
			actual=$(cat "$RX_DIM_PARAM" 2> /dev/null)
			[ "$(norm_bool "$actual")" = "$(norm_bool "$RX_DIM")" ] ||
				problem "rx_dim_per_ring: config $RX_DIM, reel $actual"
		elif [ "$RX_DIM" = 1 ]; then
			problem "rx_dim_per_ring: config 1, parametre absent (noyau sans 999-9940)"
		fi
		# Wi-Fi : chaque option posee doit se retrouver dans le live. Le phy
		# tenu par qdma-autorate (wifi_phy, quand wifi_ac_limits est pose)
		# porte SON vecteur par AC : le socle n'y est pas ecrit (apply_wifi
		# le laisse a qdma-autorate) ni compare.
		qdma_wphy=$("$UCI" -q get qdma-autorate.main.wifi_phy 2> /dev/null)
		qdma_wphy=${qdma_wphy:-phy1}
		qdma_wlim=$("$UCI" -q get qdma-autorate.main.wifi_ac_limits 2> /dev/null)
		wphys=$(wifi_phys)
		wpair=$(wifi_aql_pair)
		if [ -n "$wpair" ]; then
			wlo=${wpair%% *}; whi=${wpair#* }
			if [ -z "$wphys" ]; then
				problem "wifi_aql: config $wlo/$whi, aucun phy sous $IEEE80211"
			else
				for p in $wphys; do
					if [ -n "$qdma_wlim" ] && [ "$p" = "$qdma_wphy" ]; then
						continue
					fi
					f="$IEEE80211/$p/aql_txq_limit"
					if [ ! -r "$f" ]; then
						problem "wifi_aql: config $wlo/$whi, $p sans aql_txq_limit"
						continue
					fi
					got=$(awk 'NR >= 2 && NR <= 5 && $1 ~ /^(VO|VI|BE|BK)$/ { printf "%s/%s ", $2, $3 }' "$f" 2> /dev/null)
					if [ -z "$got" ]; then
						problem "wifi_aql: config $wlo/$whi sur $p, aucune ligne AC lue"
					else
						# Chaque ligne AC lue doit porter la paire attendue.
						bad=$(printf '%s\n' "$got" | tr ' ' '\n' |
							grep -v -x "$wlo/$whi" | grep -v '^$' | head -n 1)
						[ -z "$bad" ] ||
							problem "wifi_aql: config $wlo/$whi sur $p, reel $got"
					fi
				done
			fi
		fi
		wthr=$(wifi_total_value)
		if [ -n "$wthr" ]; then
			if [ -z "$wphys" ]; then
				problem "wifi_aql_threshold: config $wthr, aucun phy sous $IEEE80211"
			else
				for p in $wphys; do
					f="$IEEE80211/$p/aql_threshold"
					if [ ! -r "$f" ]; then
						problem "wifi_aql_threshold: config $wthr, $p sans aql_threshold"
						continue
					fi
					actual=$(norm_uint "$(cat "$f" 2> /dev/null)")
					[ "$actual" = "$(norm_uint "$wthr")" ] ||
						problem "wifi_aql_threshold: config $wthr sur $p, reel $actual"
				done
			fi
		fi
		for k in $WIFI_FQ_KEYS; do
			v=$(cfg "$k")
			[ -n "$v" ] || continue
			key=${k#wifi_}
			if [ -z "$wphys" ]; then
				problem "$k: config $v, aucun phy sous $IEEE80211"
				continue
			fi
			for p in $wphys; do
				f="$IEEE80211/$p/aqm"
				if [ ! -r "$f" ]; then
					problem "$k: config $v, $p sans aqm"
					continue
				fi
				# debugfs aqm : "access name value" (RW fq_limit 4096) ou
				# "name value" simple selon la ligne / le noyau.
				actual=$(awk -v k="$key" '$1 == k { print $2; exit } $2 == k { print $3; exit }' "$f" 2> /dev/null)
				[ "$(norm_uint "$actual")" = "$(norm_uint "$v")" ] ||
					problem "$k: config $v sur $p, reel ${actual:-absent}"
			done
		done
		v=$(cfg wifi_airtime_flags)
		if [ -n "$v" ]; then
			if [ -z "$wphys" ]; then
				problem "wifi_airtime_flags: config $v, aucun phy sous $IEEE80211"
			else
				for p in $wphys; do
					f="$IEEE80211/$p/airtime_flags"
					if [ ! -r "$f" ]; then
						problem "wifi_airtime_flags: config $v, $p sans airtime_flags"
						continue
					fi
					actual=$(airtime_val "$f")
					[ "$actual" = "$(norm_uint "$v")" ] ||
						problem "wifi_airtime_flags: config $v sur $p, reel ${actual:-absent}"
				done
			fi
		fi
		v=$(cfg wifi_data_tx_count)
		if [ -n "$v" ]; then
			if [ ! -r "$TX_COUNT_PARAM" ]; then
				problem "wifi_data_tx_count: config $v, parametre absent"
			else
				actual=$(norm_uint "$(cat "$TX_COUNT_PARAM" 2> /dev/null)")
				[ "$actual" = "$(norm_uint "$v")" ] ||
					problem "wifi_data_tx_count: config $v, reel $actual"
			fi
		fi
		v=$(cfg wifi_vo_aggr)
		if [ -n "$v" ]; then
			if [ ! -r "$VO_AGGR_PARAM" ]; then
				problem "wifi_vo_aggr: config $v, parametre absent (noyau sans 9999-fs)"
			else
				actual=$(norm_bool "$(cat "$VO_AGGR_PARAM" 2> /dev/null)")
				[ "$actual" = "$(norm_bool "$v")" ] ||
					problem "wifi_vo_aggr: config $v, reel $actual"
			fi
		fi
		# Parametres de module sch_cake : option UCI posee = elle doit etre
		# appliquee (start ne les ecrit que service actif).
		for k in $SC_PARAMS; do
			v=$(cfg "$k")
			[ -n "$v" ] || continue
			if is_sc_bool "$k"; then
				if ! is_bool "$v"; then
					problem "$k: valeur invalide '$v' (0 ou 1)"
					continue
				fi
			elif is_sc_str "$k"; then
				if ! is_devlist "$v"; then
					problem "$k: valeur invalide '$v' (1 a 4 interfaces separees par des virgules)"
					continue
				fi
			else
				max=$(sc_uint_max "$k")
				if ! uint_range "$v" 0 "$max"; then
					if [ "$max" = 4294967295 ]; then
						problem "$k: valeur invalide '$v' (entier de 0 a 4294967295)"
					else
						problem "$k: valeur invalide '$v' (entier de 0 a $max)"
					fi
					continue
				fi
			fi
			p=$(sc_param_path "$k")
			if [ ! -r "$p" ]; then
				problem "$k: config $v, parametre absent"
				continue
			fi
			actual=$(cat "$p" 2> /dev/null)
			if is_sc_bool "$k"; then
				exp=$(norm_bool "$v")
				got=$(norm_bool "$actual")
			elif is_sc_str "$k"; then
				exp="$v"
				got="$actual"
			else
				exp=$(norm_uint "$v")
				got=$(norm_uint "$actual")
			fi
			[ "$exp" = "$got" ] ||
				problem "$k: config $v, reel $actual"
		done
	fi

	# Parametres noyau DSCP : option UCI posee = elle doit etre appliquee.
	for k in $DSCP_PARAMS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		p=$(dscp_param_path "$k")
		if [ ! -r "$p" ]; then
			problem "$k: config $v, parametre absent"
			continue
		fi
		actual=$(cat "$p" 2> /dev/null)
		[ "$(json_bool_or_null "$actual")" = "$(json_bool_or_null "$v")" ] ||
			problem "$k: config $v, reel $actual"
	done

	# PoC PPE Wi-Fi XDP : etat incoherent (ex. reboot avec flow_offloading_hw=1
	# persistant alors que ppe_wifi_xdp runtime est revenu a N).
	case "$(poc_state_name)" in
	inconsistent)
		problem "PoC PPE Wi-Fi XDP: etat incoherent (HFO/parametre module/handoff desaccordes ; voir poc status)" ;;
	esac

	# Le bridge suit le WAN (SFO sur les deux, 23/12) : demander l'offload
	# materiel du bridge (flags offload sur fb) sort du regime SFO retenu
	# (le drapeau fb est cosmetique cote noyau, cf. sante-du-fork.md).
	case "$(fw_get firewall.@defaults[0].bridge_flow_offloading_hw)" in
	1) problem "bridge_flow_offloading_hw: 1 (offload materiel bridge) alors que SFO attendu (0, comme le WAN)" ;;
	esac

	qs_cfg=$(cfg queue_setup_script)
	[ -n "$qs_cfg" ] || qs_cfg=cake_mq
	case "${QUEUE_SCRIPT_PATH:-}" in
	'') qs_valid=false; qs_active= ;;
	*) qs_valid=true; qs_active=${QUEUE_SCRIPT_NAME:-$qs_cfg} ;;
	esac
	printf '"queue_setup":{"configured":%s,"active":%s,"valid":%s},"problems":[%s]}\n' \
		"$(json_string "$qs_cfg")" "$(json_string "$qs_active")" "$qs_valid" "$PROBLEMS"
	return 0
}

# do_dscp : vue LECTURE SEULE du marquage DSCP et du gate du flowtable. Ne lit
# que `nft` (table inet qosmark, chaine inet fw4 forward), UCI (options
# flow_offloading* de firewall, options dscp_* de qos-mt6000) et trois
# parametres sysfs ; n'ecrit rien.
fw_get() {
	local v
	v=$("$UCI" -q get "$1" 2> /dev/null) || v=
	[ -n "$v" ] && printf '%s' "$v" || printf '-'
}

dscp_cfg() {
	local v
	v=$(cfg "$1" | tr '\n' ' ')
	v=${v% }
	[ -n "$v" ] && printf '%s' "$v" || printf '-'
}

dscp_cfg_json() {
	local v
	v=$(cfg "$1")
	[ -n "$v" ] && json_string "$v" || printf 'null'
}

dscp_live_json() {
	local p
	p=$(dscp_param_path "$1")
	if [ -r "$p" ]; then
		json_bool_or_null "$(cat "$p" 2> /dev/null)"
	else
		printf 'null'
	fi
}

do_dscp() {
	local out rc learn restore restore_nf

	echo "== Marquage qosmark (table inet qosmark) =="
	out=$("$NFT" list table inet qosmark 2> /dev/null)
	rc=$?
	if [ -n "$out" ]; then
		printf '%s\n' "$out"
	elif [ "$rc" = 127 ]; then
		echo "(nft indisponible)"
	else
		echo "(table absente)"
	fi

	echo
	echo "== Gate du flowtable (fw4, UCI) =="
	printf 'flow_offloading=%s hardware=%s bulk=%s bulk_bytes=%s bulk_avgpkt=%s dscp0=%s ctmark=%s\n' \
		"$(fw_get firewall.@defaults[0].flow_offloading)" \
		"$(fw_get firewall.@defaults[0].flow_offloading_hw)" \
		"$(fw_get firewall.@defaults[0].flow_offloading_bulk)" \
		"$(fw_get firewall.@defaults[0].flow_offloading_bulk_bytes)" \
		"$(fw_get firewall.@defaults[0].flow_offloading_bulk_avgpkt)" \
		"$(fw_get firewall.@defaults[0].flow_offloading_dscp0)" \
		"$(fw_get firewall.@defaults[0].flow_offloading_ctmark)"
	# Le bridge suit le WAN : SFO sur les deux (offload logiciel, pas de HFO).
	printf 'bridge_offloading=%s bridge_hardware=%s (SFO attendu : 1/0 comme le WAN)\n' \
		"$(fw_get firewall.@defaults[0].bridge_flow_offloading)" \
		"$(fw_get firewall.@defaults[0].bridge_flow_offloading_hw)"

	echo
	echo "== Regles flow add @ft (live) =="
	out=$("$NFT" list chain inet fw4 forward 2> /dev/null)
	rc=$?
	if [ "$rc" = 127 ]; then
		echo "(nft indisponible)"
	else
		out=$(printf '%s\n' "$out" | grep 'flow add @ft')
		if [ -n "$out" ]; then
			printf '%s\n' "$out"
		else
			echo "(aucune)"
		fi
	fi

	echo
	echo "== Parametres noyau DSCP (live = valeur sysfs Y/N ou 1/0 ; UCI = 0/1 ou -) =="
	learn=$(cat "$DSCP_LEARN_PARAM" 2> /dev/null) || learn=
	restore=$(cat "$DSCP_RESTORE_PARAM" 2> /dev/null) || restore=
	restore_nf=$(cat "$DSCP_RESTORE_NF_PARAM" 2> /dev/null) || restore_nf=
	printf 'dscp_learn=%s (nf_conntrack, UCI=%s)\n' "${learn:-absent}" "$(dscp_cfg dscp_learn)"
	printf 'dscp_restore=%s (sch_cake, UCI=%s)\n' "${restore:-absent}" "$(dscp_cfg dscp_restore)"
	printf 'dscp_restore_nf=%s (nf_conntrack, UCI=%s)\n' "${restore_nf:-absent}" "$(dscp_cfg dscp_restore_nf)"
}

# --- PoC PPE Wi-Fi XDP (handoff FOE -> ADMA -> mac80211) --------------------
# `poc status` est en lecture seule ; `poc on` pose HFO (UCI + fw4 reload)
# puis ppe_wifi_xdp=1 ; `poc off` coupe d'abord ppe_wifi_xdp=0 puis remet
# SFO (flow_offloading_hw=0 + fw4 reload). Le parametre module est runtime,
# mais l'etat persiste en UCI (flow_offloading_hw) et `apply_poc_param` le
# re-aligne au boot/reload du service qos-mt6000.
poc_param_raw() {
	[ -r "$PPE_XDP_PARAM" ] || return 1
	{ tr -d ' \t\r\n' < "$PPE_XDP_PARAM"; } 2> /dev/null
}

# Etat live du flowtable fw4 : offload (HFO), software (SFO) ou absent.
poc_ft_live() {
	local out
	out=$("$NFT" list flowtables 2> /dev/null) || { printf absent; return; }
	[ -n "$out" ] || { printf absent; return; }
	if printf '%s\n' "$out" | grep -Eq 'flags[[:space:]]+offload'; then
		printf offload
	else
		printf software
	fi
}

poc_hw_raw() {
	"$UCI" -q get firewall.@defaults[0].flow_offloading_hw 2> /dev/null
}

# Etat synthetique : active (param=1, UCI hw=1, flowtable offload), inactive
# (aucun des trois), inconsistent (melange, ex. reboot avec HFO persistant).
poc_state_name() {
	local pv pvn hw fl
	if pv=$(poc_param_raw); then
		pvn=$(norm_bool "$pv")
	else
		pvn=absent
	fi
	hw=$(fw_get firewall.@defaults[0].flow_offloading_hw)
	fl=$(poc_ft_live)
	if [ "$pvn" = 1 ] && [ "$hw" = 1 ] && [ "$fl" = offload ]; then
		printf active
	elif [ "$pvn" != 1 ] && [ "$hw" != 1 ] && [ "$fl" != offload ]; then
		printf inactive
	else
		printf inconsistent
	fi
}

poc_do_status() {
	local pv pvn ow hw fl active state
	if pv=$(poc_param_raw); then
		pvn=$(norm_bool "$pv")
	else
		pv=absent
		pvn=absent
	fi
	ow=$(fw_get firewall.@defaults[0].flow_offloading)
	hw=$(fw_get firewall.@defaults[0].flow_offloading_hw)
	[ "$hw" = - ] && hw=absent
	fl=$(poc_ft_live)
	state=$(poc_state_name)
	[ "$state" = active ] && active=1 || active=0
	echo "== PoC PPE Wi-Fi XDP (handoff FOE -> ADMA -> mac80211) =="
	printf 'active=%s\n' "$active"
	printf 'state=%s\n' "$state"
	printf 'ppe_wifi_xdp=%s (mtk_eth, runtime re-aligne par qos-mt6000 au boot)\n' "$pv"
	printf 'flow_offloading=%s (UCI fw4)\n' "$ow"
	printf 'flow_offloading_hw=%s (UCI fw4 ; 1 avec PoC, 0 en SFO)\n' "$hw"
	printf 'flowtable=%s (live nft list flowtables)\n' "$fl"
}

# Restaure la valeur UCI precedente de flow_offloading_hw puis recharge fw4.
poc_hw_restore() { # $1 = valeur UCI precedente (vide = option absente)
	local prev=$1
	if [ -n "$prev" ]; then
		"$UCI" -q set "firewall.@defaults[0].flow_offloading_hw=$prev" || return 1
	else
		"$UCI" -q delete firewall.@defaults[0].flow_offloading_hw 2> /dev/null || true
	fi
	"$UCI" commit firewall > /dev/null 2>&1 || return 1
	"$FW4" reload > /dev/null 2>&1 || return 1
	return 0
}

poc_write_param() { # $1 = 0|1 ; relit pour verifier
	local want=$1 got
	[ -e "$PPE_XDP_PARAM" ] || return 1
	{ printf '%s\n' "$want" > "$PPE_XDP_PARAM"; } 2> /dev/null || return 1
	got=$(poc_param_raw) || return 1
	[ "$(norm_bool "$got")" = "$want" ]
}

# Aligne ppe_wifi_xdp sur l'etat HFO persiste (UCI fw4) au start/reload :
# ON (flow_offloading=1 + flow_offloading_hw=1) => 1, sinon 0. Best-effort :
# parametre absent (noyau sans 9999-950) ignore ; echec journalise sans
# bloquer le qdisc. L'etat persistant reste l'UCI flow_offloading_hw.
apply_poc_param() {
	local ow hw want got
	[ -e "$PPE_XDP_PARAM" ] || return 0
	ow=$(fw_get firewall.@defaults[0].flow_offloading)
	hw=$(fw_get firewall.@defaults[0].flow_offloading_hw)
	if [ "$(norm_bool "$ow")" = 1 ] && [ "$(norm_bool "$hw")" = 1 ]; then
		want=1
	else
		want=0
	fi
	got=$(poc_param_raw) || got=
	[ "$(norm_bool "$got")" = "$want" ] && return 0
	if poc_write_param "$want"; then
		log "PoC PPE Wi-Fi XDP : ppe_wifi_xdp=$want applique (UCI flow_offloading_hw=$hw)"
		return 0
	fi
	log "PoC PPE Wi-Fi XDP : ecriture ppe_wifi_xdp=$want en echec ($PPE_XDP_PARAM)"
	return 1
}

do_poc() {
	local sub=$1 ow hw prev fl pv err=0 out need_reload=0 changed=0
	case "$sub" in
	status)
		poc_do_status
		return 0
		;;
	on)
		if [ ! -e "$PPE_XDP_PARAM" ]; then
			log "poc on refuse : $PPE_XDP_PARAM absent (noyau sans PoC handoff)"
			return 1
		fi
		ow=$(fw_get firewall.@defaults[0].flow_offloading)
		if [ "$ow" != 1 ]; then
			log "poc on refuse : flow_offloading=$ow (activer l'offload fw4 d'abord)"
			return 1
		fi
		hw=$(poc_hw_raw)
		fl=$(poc_ft_live)
		pv=$(poc_param_raw) || pv=
		if [ "$(norm_bool "$pv")" = 1 ] && [ "$hw" = 1 ] && [ "$fl" = offload ]; then
			echo "poc: deja actif"
			poc_do_status
			return 0
		fi
		prev=$hw
		if [ "$hw" != 1 ] || [ "$fl" != offload ]; then
			if ! "$UCI" -q set firewall.@defaults[0].flow_offloading_hw=1 ||
				! "$UCI" commit firewall > /dev/null 2>&1; then
				log "poc on : ecriture UCI flow_offloading_hw=1 en echec"
				poc_hw_restore "$prev" || true
				return 1
			fi
			changed=1
			if ! out=$("$FW4" reload 2>&1); then
				log "poc on : fw4 reload en echec : $out"
				poc_hw_restore "$prev" || log "poc on : retour UCI/fw4 en echec (verifier firewall)"
				return 1
			fi
			if [ "$(poc_ft_live)" != offload ]; then
				log "poc on : flowtable sans flags offload apres fw4 reload"
				poc_hw_restore "$prev" || log "poc on : retour UCI/fw4 en echec (verifier firewall)"
				return 1
			fi
		fi
		if ! poc_write_param 1; then
			log "poc on : ecriture $PPE_XDP_PARAM=1 en echec"
			poc_write_param 0 || true
			if [ "$changed" = 1 ]; then
				poc_hw_restore "$prev" || log "poc on : retour UCI/fw4 en echec (verifier firewall)"
			fi
			return 1
		fi
		log "poc active (HFO + ppe_wifi_xdp=Y)"
		echo "poc: active"
		poc_do_status
		return 0
		;;
	off)
		# 1) couper le handoff (parametre runtime) avant de retirer les flux.
		pv=$(poc_param_raw) || pv=
		if [ -e "$PPE_XDP_PARAM" ] && [ "$(norm_bool "$pv")" != 0 ]; then
			poc_write_param 0 || { log "poc off : ecriture $PPE_XDP_PARAM=0 en echec"; err=1; }
		fi
		# 2) revenir en SFO (flow_offloading_hw=0 + fw4 reload).
		# Option absente = SFO par defaut : ne pas l'ecrire ni recharger si
		# le flowtable est deja logiciel (evite un flush de flux inutile).
		hw=$(poc_hw_raw)
		fl=$(poc_ft_live)
		if [ "$hw" = 1 ] || { [ -n "$hw" ] && [ "$hw" != 0 ]; }; then
			if "$UCI" -q set firewall.@defaults[0].flow_offloading_hw=0 &&
				"$UCI" commit firewall > /dev/null 2>&1; then
				need_reload=1
			else
				log "poc off : ecriture UCI flow_offloading_hw=0 en echec"
				err=1
			fi
		elif [ "$fl" = offload ]; then
			need_reload=1
		fi
		if [ "$need_reload" = 1 ]; then
			if ! out=$("$FW4" reload 2>&1); then
				log "poc off : fw4 reload en echec : $out"
				err=1
			fi
		fi
		# 3) verifier l'etat final.
		if [ "$(poc_ft_live)" = offload ]; then
			log "poc off : flowtable porte encore flags offload"
			err=1
		fi
		if [ -e "$PPE_XDP_PARAM" ]; then
			pv=$(poc_param_raw) || pv=
			[ "$(norm_bool "$pv")" = 0 ] || { log "poc off : $PPE_XDP_PARAM relu '$pv' (attendu 0)"; err=1; }
		fi
		hw=$(poc_hw_raw)
		case "$hw" in
		0 | '') ;;
		*) log "poc off : flow_offloading_hw relu '$hw' (attendu 0 ou absent)"; err=1 ;;
		esac
		if [ "$err" = 0 ]; then
			log "poc desactive (SFO)"
			echo "poc: desactive"
		else
			echo "poc: echec partiel (voir journal)" >&2
		fi
		poc_do_status
		return "$err"
		;;
	*)
		log "usage : $0 poc status | on | off"
		return 1
		;;
	esac
}

usage() {
	echo "usage : $0 start | stop | check | status | stats | chain | dscp | wifi | snapshot | undo | snapshot-status | owner-status | owner-adopt | owner-clear | system | system-check | system-status | rss-hash | poc status|on|off" >&2
}

