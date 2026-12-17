#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# qos-mt6000.sh : gere le qdisc racine cake_mq du port WAN a partir de
# /etc/config/qos-mt6000.
#
# usage : qos-mt6000.sh start | stop | check | status | stats | chain | dscp
#   start  : valide la configuration, remplace le qdisc racine (tc qdisc
#            replace, jamais change), applique les reglages debugfs de
#            cake_mq, pose les filtres d'effacement ECN demandes, puis
#            verifie le resultat
#   stop   : supprime le qdisc racine du port (retour au qdisc par defaut)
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
SC_PARAMS="wnd_min_bytes wnd_hold_ms wake_slack_us ecn_fail_count l4s_ramp mq_bulk_ahead"
SC_BOOLS="mq_bulk_ahead"
SC_COUNTERS="wnd_flagged wnd_cuts wnd_raises wnd_clamped wnd_skip_noct wnd_skip_other wnd_skip_collide"
# Chaine du descendant, posee par rc.local et qdma-autorate : qos-mt6000 en donne la
# vue mais n'en est PAS le proprietaire (regle 10 : un seul ecrivain par objet).
IFB=${QOS_IFB:-ifb4eth1}
QDMA_PARAM=${QOS_QDMA_PARAM:-/sys/module/qdma_rl/parameters}
PROC_MODULES=${QOS_PROC_MODULES:-/proc/modules}
SYSNET=${QOS_SYSNET:-/sys/class/net}
LOCKDIR=${QOS_LOCKDIR:-/tmp/qos-mt6000.lock}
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
tx_queue_count() {
	local n=0 q d
	for d in "$SYSNET/$DEV"/queues/tx-*; do
		[ -d "$d" ] && n=$((n + 1))
	done
	q=$("$IP" -d link show dev "$DEV" 2> /dev/null |
		sed -n 's/.*numtxqueues \([0-9][0-9]*\).*/\1/p' | head -n 1)
	if is_uint "$q" && [ "$q" -gt 0 ]; then
		if [ "$n" -eq 0 ] || [ "$q" -lt "$n" ]; then
			n=$q
		fi
	fi
	printf '%s\n' "$n"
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

# Options UCI global.{wnd_min_bytes,wnd_hold_ms,wake_slack_us,ecn_fail_count,
# l4s_ramp,mq_bulk_ahead} : vide = ne rien changer, sinon u32 (mq_bulk_ahead :
# 0 ou 1), comme les options dscp_*.
validate_sc() {
	local k v err=0
	for k in $SC_PARAMS; do
		v=$(cfg "$k")
		[ -n "$v" ] || continue
		if is_sc_bool "$k"; then
			is_bool "$v" || { log "$k invalide : '$v' (0 ou 1)"; err=1; }
		else
			is_u32 "$v" ||
				{ log "$k invalide : '$v' (entier de 0 a 4294967295)"; err=1; }
		fi
	done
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
		if ! is_sc_bool "$k"; then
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
		is_sc_bool "$k" || v=$(norm_uint "$v")
		if [ ! -e "$p" ]; then
			echo "# $k=$v demande mais $p absent : ignore"
		elif [ ! -w "$p" ]; then
			echo "# $k=$v demande mais $p non inscriptible : echec attendu"
		else
			echo "printf '$v' > $p"
		fi
	done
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
	local out cur ifidx stamp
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
	ifidx=$(cat "$SYSNET/$DEV/ifindex" 2> /dev/null)
	stamp="$DEV $(tc_kind "$QDISC") $ARGS if=$ifidx"
	# Meme qdisc demande et toujours en place (meme entree, meme ligne
	# tc show) : ne pas appeler replace, qui remettrait a zero compteurs
	# et flots. Les reglages (wnd, DIM, knobs, ECN, DSCP) restent
	# reappliques plus bas dans tous les cas.
	if [ -f "$STATE" ] && [ -n "$cur" ] &&
		[ "$(sed -n 1p "$STATE" 2> /dev/null)" = "$stamp" ] &&
		[ "$cur" = "$(sed -n 2p "$STATE" 2> /dev/null)" ]; then
		log "qdisc inchange sur $DEV ($(tc_kind "$QDISC")), replace non refait"
	else
		# shellcheck disable=SC2086
		if ! out=$("$TC" qdisc replace dev "$DEV" root "$(tc_kind "$QDISC")" $ARGS 2>&1); then
			log "echec de tc qdisc replace : $out"
			rm -f "$STATE" 2> /dev/null
			return 1
		fi
		cur=$(current_qdisc)
		case "$cur" in
		"qdisc $(tc_kind "$QDISC") "*) ;;
		*)
			log "verification echouee, qdisc racine de $DEV : '$cur'"
			"$TC" qdisc del dev "$DEV" root 2> /dev/null &&
				log "qdisc retire : un start rate ne laisse rien en place"
			rm -f "$STATE" 2> /dev/null
			return 1
			;;
		esac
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
	log "actif sur $DEV : $(tc_kind "$QDISC") $ARGS"
	return 0
}

do_stop() {
	local cur
	load_config
	is_ifname "$DEV" || { log "device invalide : '$DEV'"; return 1; }
	if [ ! -d "$SYSNET/$DEV" ]; then
		log "interface $DEV absente, rien a supprimer"
		rm -f "$STATE" 2> /dev/null
		return 0
	fi
	cur=$(current_qdisc)
	case "$cur" in
	"qdisc $(tc_kind "$QDISC") "*)
		"$TC" qdisc del dev "$DEV" root && log "qdisc racine supprime sur $DEV"
		;;
	*)
		log "pas de qdisc $(tc_kind "$QDISC") racine sur $DEV, rien a supprimer"
		;;
	esac
	rm -f "$STATE" 2> /dev/null
	# The clamp is a module parameter: only disarm what this service may have
	# armed (cake-wnd, or a cake_mq root still present). Un stop avec un autre
	# qdisc laisse le parametre tel quel.
	case "$cur" in
	"qdisc cake_mq "*|"qdisc cake "*)
		if [ -e "$WND_PARAM" ] &&
			{ [ "$QDISC" = cake-wnd ] || [ "$(tc_kind "$QDISC")" = cake_mq ]; }; then
			printf '0' > "$WND_PARAM" 2> /dev/null && log "wnd_clamp=0"
		fi
		;;
	esac
	# Un sens n'a pose de filtres ECN que s'il etait configure a clear : ne
	# retirer que ceux-la (prio 1/2 de $DEV appartiennent au service).
	[ "$ECN_EG" = clear ] && ecn_del_filters egress
	[ "$ECN_IG" = clear ] && ecn_del_filters ingress
	return 0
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
	validate || return 1
	build_args
	check_tx_queues || return 1
	echo "tc qdisc replace dev $DEV root $(tc_kind "$QDISC") $ARGS"
	[ -e "$WND_PARAM" ] && echo "printf '$([ "$QDISC" = cake-wnd ] && echo 1 || echo 0)' > $WND_PARAM"
	[ -e "$MTK_DIM_PARAM" ] && echo "printf '$QDMA_DIM' > $MTK_DIM_PARAM"
	[ -e "$RX_DIM_PARAM" ] && echo "printf '$RX_DIM' > $RX_DIM_PARAM"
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
	local root kind sep k v f st q actual exp ecn_eg ecn_ig p got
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
			if is_sc_bool "$k"; then v=$(norm_bool "$v"); else v=$(norm_uint "$v"); fi
			json_uint_or_null "$v"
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
			elif ! is_u32 "$v"; then
				problem "$k: valeur invalide '$v' (entier de 0 a 4294967295)"
				continue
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

	printf '"problems":[%s]}\n' "$PROBLEMS"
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

usage() {
	echo "usage : $0 start | stop | check | status | stats | chain | dscp" >&2
}

case "$1" in
start)
	lock && do_start
	exit $?
	;;
stop)
	lock && do_stop
	exit $?
	;;
check)
	do_check
	exit $?
	;;
status)
	do_status
	exit $?
	;;
stats)
	do_stats
	exit $?
	;;
chain)
	load_config
	chain_check
	exit 0
	;;
dscp)
	do_dscp
	exit 0
	;;
*)
	usage
	exit 1
	;;
esac
