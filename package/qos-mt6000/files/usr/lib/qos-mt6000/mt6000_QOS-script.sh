#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# mt6000_QOS-script.sh : chef d'orchestre du GL-MT6000 QoS (qos-mt6000).
# Reprend le principe de sqm-scripts (orchestrateur + scripts de queue
# selectionnables) avec un code propre au fork, sans copie de sqm-scripts.
# Il lit /etc/config/qos-mt6000, valide, choisit le queue setup script
# (option global.queue_setup_script, defaut cake_mq) et execute les etapes
# de lib/steps dans l'ordre historique de qos-mt6000.sh.
#
# Les appels historiques (hotplugs, ACL, LuCI) passent par le shim
# qos-mt6000.sh qui exec ce script.

SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
LIBDIR=${QOS_LIBDIR:-$SELF_DIR/lib}
QUEUE_DIR=${QOS_QUEUE_DIR:-$SELF_DIR/queue-setup}
QUEUE_USER_DIR=${QOS_QUEUE_USER_DIR:-/etc/qos-mt6000/queue-setup.d}

# shellcheck disable=SC1091
. "$LIBDIR/qos-mt6000-core.sh"
# shellcheck disable=SC1091
. "$LIBDIR/journal.sh"
for _sf in "$SELF_DIR"/steps/[0-9]*.sh; do
	[ -r "$_sf" ] || continue
	# shellcheck disable=SC1090
	. "$_sf"
done
unset _sf

QUEUE_SCRIPT_NAME=
QUEUE_SCRIPT_PATH=

# Script de queue actif (persiste entre start/reload/stop pour appeler son
# qs_teardown lors d'un changement de script).
active_script_file() {
	printf '%s' "${QOS_ACTIVE_SCRIPT:-${STATE}.script}"
}
active_script_read() {
	local f
	f=$(active_script_file)
	[ -f "$f" ] && cat "$f" 2> /dev/null
}
active_script_write() {
	printf '%s\n' "$1" > "$(active_script_file)" 2> /dev/null || true
}
active_script_clear() {
	rm -f "$(active_script_file)" 2> /dev/null || true
}

queue_setup_name() {
	local n
	n=$(cfg queue_setup_script)
	printf '%s' "${n:-cake_mq}"
}

queue_script_path() {
	local name=$1 dir p
	case "$name" in
	'' | *[!A-Za-z0-9_-]*) return 1 ;;
	esac
	# Le repertoire utilisateur est prioritaire pour permettre une surcharge.
	for dir in "$QUEUE_USER_DIR" "$QUEUE_DIR"; do
		p="$dir/$name.qos"
		[ -f "$p" ] && { printf '%s' "$p"; return 0; }
	done
	return 1
}

# Valide nom + existence + sh -n + contrat qs_validate/qs_apply dans une
# sous-commande (aucun code du script n'est execute dans le shell courant).
queue_probe() {
	local name=$1 path
	case "$name" in
	'' | *[!A-Za-z0-9_-]*) return 1 ;;
	esac
	path=$(queue_script_path "$name") || return 1
	sh -n "$path" 2> /dev/null || return 1
	( . "$path" 2> /dev/null
	  command -v qs_validate > /dev/null 2>&1 && command -v qs_apply > /dev/null 2>&1 ) || return 1
	printf '%s' "$path"
}

queue_select() {
	local name path
	name=$(queue_setup_name)
	path=$(queue_probe "$name") || {
		log "queue setup script '$name' introuvable ou invalide (qs_validate/qs_apply requis)"
		return 1
	}
	# shellcheck disable=SC1090
	. "$path"
	QUEUE_SCRIPT_NAME=$name
	QUEUE_SCRIPT_PATH=$path
	return 0
}

queue_setups_list() {
	local dir p name desc seen=" "
	{
		for dir in "$QUEUE_USER_DIR" "$QUEUE_DIR"; do
			[ -d "$dir" ] || continue
			for p in "$dir"/*.qos; do
				[ -f "$p" ] || continue
				name=$(basename "$p" .qos)
				case "$name" in *[!A-Za-z0-9_-]*) continue ;; esac
				case "$seen" in *" $name "*) continue ;; esac
				seen="$seen$name "
				# Ne pas executer un script non selectionne : description
				# statique lue dans l'en-tete, ligne "# QS_DESCRIPTION: ...".
				desc=$(sed -n 's/^# QS_DESCRIPTION:[[:space:]]*//p' "$p" 2> /dev/null | head -n 1 | tr '\n|' '  ' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
				printf '%s|%s|%s\n' "$name" "${desc:-}" "$p"
			done
		done
	} | sort -t '|' -k1,1
}

queue_setups_cmd() {
	local sub=$1 name=$2 path
	case "$sub" in
	list)
		queue_setups_list
		;;
	show)
		name=${name:-$(queue_setup_name)}
		path=$(queue_script_path "$name") || { log "queue setup script '$name' introuvable"; return 1; }
		cat "$path"
		;;
	validate)
		name=${name:-$(queue_setup_name)}
		path=$(queue_probe "$name") || { log "queue setup script '$name' introuvable ou invalide"; return 1; }
		printf '%s: ok (%s)\n' "$name" "$path"
		;;
	*)
		log "usage : $0 queue-setups list | show <nom> | validate <nom>"
		return 1
		;;
	esac
}

cmd_select() {
	local name=$1 path
	[ -n "$name" ] || { log "select : nom de script requis"; return 1; }
	path=$(queue_probe "$name") || { log "queue setup script '$name' introuvable ou invalide"; return 1; }
	"$UCI" set "qos-mt6000.global.queue_setup_script=$name" || return 1
	"$UCI" commit qos-mt6000 || return 1
	log "queue_setup_script=$name selectionne (configuration enregistree, non applique)"
	return 0
}

cmd_plan() {
	load_config
	is_bool "$ENABLED" || { log "enabled invalide : '$ENABLED' (0 ou 1)"; return 1; }
	if [ "$ENABLED" = 0 ]; then
		validate_dscp || return 1
		printf 'desactive (enabled=0), qdisc non modifie\n'
		return 0
	fi
	queue_select || return 1
	qs_validate || return 1
	if [ ! -d "$SYSNET/$DEV" ]; then
		log "interface $DEV absente, qdisc non modifie"
		return 1
	fi
	check_tx_queues || return 1
	printf 'queue_setup=%s (%s)\n' "$QUEUE_SCRIPT_NAME" "$QUEUE_SCRIPT_PATH"
	[ "$(command -v qs_plan 2> /dev/null)" ] || { log "queue setup script '$QUEUE_SCRIPT_NAME' ne fournit pas qs_plan"; return 1; }
	qs_plan
}

cmd_verify() {
	load_config
	if [ ! -d "$SYSNET/$DEV" ]; then
		log "interface $DEV absente"
		return 1
	fi
	step_90_verify || return 1
	if queue_select > /dev/null 2>&1 && command -v qs_status > /dev/null 2>&1; then
		qs_status
	fi
	return 0
}

teardown_previous_script() {
	local prev new path rc
	prev=$(active_script_read)
	new=$(queue_setup_name)
	[ -n "$prev" ] || return 0
	[ "$prev" = "$new" ] && return 0
	path=$(queue_probe "$prev" 2> /dev/null) || {
		log "ancien queue setup script '$prev' introuvable : teardown ignore"
		active_script_clear
		return 0
	}
	log "changement de queue setup script : $prev -> $new (teardown de l'ancien)"
	( . "$path" 2>/dev/null
	  if command -v qs_teardown > /dev/null 2>&1; then qs_teardown; else do_stop; fi )
	rc=$?
	if [ "$rc" = 0 ]; then
		active_script_clear
	fi
	return $rc
}

start_orchestrated() {
	local rc s
	journal_begin start
	journal_log "queue_setup=$(queue_setup_name)"
	step_10_preflight
	rc=$?
	if [ "$rc" = 2 ]; then
		journal_end start disabled
		return 0
	fi
	if [ "$rc" != 0 ]; then
		journal_log "step=10-preflight rc=$rc"
		journal_end start fail
		return 1
	fi
	for s in 20_root_qdisc 30_module_params 40_cake_tuning 50_ecn 60_dscp 65_cake_params 70_wifi 90_verify; do
		"step_$s"
		rc=$?
		journal_log "step=$s rc=$rc"
		if [ "$rc" != 0 ]; then
			journal_end start fail
			return 1
		fi
	done
	active_script_write "$QUEUE_SCRIPT_NAME"
	log "actif sur $DEV : $(tc_kind "$QDISC") $ARGS"
	journal_end start ok
	return 0
}

stop_orchestrated() {
	local rc prev path
	journal_begin stop
	load_config
	prev=$(active_script_read)
	journal_log "queue_setup=${prev:-${QUEUE_SCRIPT_NAME:-none}}"
	if [ -n "$prev" ] && path=$(queue_probe "$prev" 2> /dev/null); then
		( . "$path" 2>/dev/null
		  if command -v qs_teardown > /dev/null 2>&1; then qs_teardown; else do_stop; fi )
		rc=$?
	elif [ -n "$prev" ]; then
		log "queue setup script actif '$prev' introuvable : stop historique"
		do_stop
		rc=$?
	elif queue_select > /dev/null 2>&1 && command -v qs_teardown > /dev/null 2>&1; then
		qs_teardown
		rc=$?
	else
		do_stop
		rc=$?
	fi
	if [ "$rc" = 0 ]; then
		active_script_clear
		journal_end stop ok
	else
		journal_end stop fail
	fi
	return $rc
}

system_orchestrated() {
	local rc
	journal_begin system
	step_80_system
	rc=$?
	journal_log "step=80_system rc=$rc"
	if [ "$rc" = 0 ]; then journal_end system ok; else journal_end system fail; fi
	return $rc
}

usage() {
	echo "usage : $0 start | stop | reload | check | plan | verify | status | stats | chain | dscp | wifi | snapshot | undo | snapshot-status | owner-status | owner-adopt | owner-clear | system | system-check | system-status | rss-hash | poc status|on|off | poc-boot | queue-setups list|show|validate | select <script> | journal show" >&2
}

case "$1" in
start)
	lock && start_orchestrated
	exit $?
	;;
reload)
	lock && start_orchestrated
	exit $?
	;;
stop)
	lock && stop_orchestrated
	exit $?
	;;
check)
	do_check
	exit $?
	;;
plan)
	cmd_plan
	exit $?
	;;
verify)
	cmd_verify
	exit $?
	;;
status)
	do_status
	exit $?
	;;
stats)
	load_config
	qs_cfg=$(queue_setup_name)
	if qs_path=$(queue_probe "$qs_cfg" 2> /dev/null); then
		QUEUE_SCRIPT_PATH=$qs_path
		QUEUE_SCRIPT_NAME=$qs_cfg
	else
		QUEUE_SCRIPT_PATH=
		QUEUE_SCRIPT_NAME=
	fi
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
wifi)
	load_config
	is_bool "$ENABLED" || { log "enabled invalide : '$ENABLED' (0 ou 1)"; exit 1; }
	[ "$ENABLED" = 1 ] || exit 0
	validate_wifi || exit 1
	apply_wifi
	exit $?
	;;
snapshot)
	lock && do_snapshot
	exit $?
	;;
undo)
	lock && do_undo
	exit $?
	;;
owner-status)
	do_owner_status
	exit 0
	;;
owner-adopt)
	lock && do_owner_adopt
	exit $?
	;;
owner-clear)
	lock && do_owner_clear
	exit $?
	;;
snapshot-status)
	load_config
	do_snapshot_status
	exit 0
	;;
system)
	lock && system_orchestrated
	exit $?
	;;
system-check)
	do_system_check
	exit $?
	;;
system-status)
	load_config
	do_system_status
	exit 0
	;;
rss-hash)
	load_config
	validate_sys_rss || exit 1
	apply_sys_rss_hash
	exit $?
	;;
poc-boot)
	# Alignement precoce du parametre module sur l'UCI HFO (service S18).
	lock && apply_poc_param
	exit $?
	;;
poc)
	shift
	case "$1" in
	status)
		do_poc status
		exit $?
		;;
	esac
	lock || exit 1
	case "$1" in
	on | off)
		journal_begin "poc-$1"
		;;
	esac
	do_poc "$@"
	rc=$?
	case "$1" in
	on | off)
		if [ "$rc" = 0 ]; then
			journal_end "poc-$1" ok
		else
			journal_end "poc-$1" fail
		fi
		;;
	esac
	exit "$rc"
	;;
queue-setups)
	shift
	queue_setups_cmd "$@"
	exit $?
	;;
select)
	cmd_select "$2"
	exit $?
	;;
journal)
	if [ "$2" = show ]; then
		journal_show
		exit $?
	fi
	log "usage : $0 journal show"
	exit 1
	;;
*)
	usage
	exit 1
	;;
esac
