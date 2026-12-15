#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# qosmark.sh : marquage DSCP des flux forwardes depuis /etc/config/qosmark.
#
# usage : qosmark.sh start | stop | check | status
#   start  : valide TOUTES les regles, construit la table inet qosmark (chaine
#            forward, priorite -150) et l'applique en une transaction nft
#            atomique (add + delete + table) ; une regle invalide arrete tout
#            sans toucher a la table en place.
#   stop   : retire la table inet qosmark (aucun marquage).
#   check  : valide et affiche les commandes nft, sans rien appliquer.
#   status : affiche les regles UCI et la table live (lecture seule).
#
# Une regle UCI (section de type 'rule') :
#   enabled  : 1 (defaut) ou 0
#   name     : libelle, jamais recopie dans nft
#   device   : IPv4, IPv4/CIDR, IPv6, IPv6/CIDR, MAC ou any
#   protocol : any (defaut), tcp ou udp
#   ports    : port ou plage destination (ex. 3074, 3478-3481), optionnel
#   priority : normal (CS0), bulk (CS1), gaming (CS4), video (AF41), voice (EF)
#   protect  : 1 (defaut) = ct mark |= (DSCP << 26) | 0x01 (le gate fw4 garde le flux
#              hors ft ; (ct mark & 0xfc000000) >> 26 = DSCP pour tc ctinfo)
#
# Sans protocol/ports, une regle IP marque saddr ET daddr (les deux sens,
# comme le faisait qosmark-start.sh). Avec protocol/ports, seul le sens
# sortant (saddr) est marque : ports = ports destination du service ; le sens
# retour n'est restaure par 999-736 que si qos-mt6000.global.dscp_learn=1 ET
# dscp_restore_nf=1 (sinon il reste a la valeur recue du WAN). Une regle MAC
# (ether saddr) ne marque elle aussi que le sens sortant.
# Les regles sont evaluees dans l'ordre du fichier : la derniere qui matche
# l'emporte pour le DSCP ; le bit de protection, additif, s'ajoute.

# shellcheck disable=SC3043
NAME=qosmark
UCI=${QOSMARK_UCI:-uci}
NFT=${QOSMARK_NFT:-nft}
LOCKDIR=${QOSMARK_LOCKDIR:-/tmp/qosmark.lock}
LOCK_TRIES=${QOSMARK_LOCK_TRIES:-15}

log() {
	logger -t "$NAME" "$*" 2> /dev/null
	echo "$NAME: $*" >&2
}

lock() {
	local i=0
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

get() {
	local v
	v=$("$UCI" -q get "qosmark.$1.$2" 2> /dev/null) || v=
	printf '%s' "$v"
}

rule_sections() {
	local out
	out=$("$UCI" -q show qosmark 2> /dev/null) || return 1
	printf '%s\n' "$out" | sed -n 's/^qosmark\.\([^.=]*\)=rule$/\1/p'
}

dscp_for() {
	case "$1" in
	normal) printf cs0 ;;
	bulk) printf cs1 ;;
	gaming) printf cs4 ;;
	video) printf af41 ;;
	voice) printf ef ;;
	*) return 1 ;;
	esac
}

# Masque ct mark pose par protect=1 : DSCP (6 bits) dans les bits 26-31, bit 0 = protect.
# L'action tc ctinfo (eth1 ingress, rc.local) lit dscpmask 0xfc000000 / statemask 0x01.
mark_for() {
	case "$1" in
	normal) printf 0x00000001 ;;
	bulk) printf 0x20000001 ;;
	gaming) printf 0x80000001 ;;
	video) printf 0x88000001 ;;
	voice) printf 0xb8000001 ;;
	*) return 1 ;;
	esac
}

is_uint() {
	case "$1" in
	'' | *[!0-9]*) return 1 ;;
	esac
	return 0
}

valid_port() {
	is_uint "$1" || return 1
	case "$1" in
	0*) return 1 ;;
	esac
	[ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

valid_ports() {
	local lo hi
	case "$1" in
	*-*)
		lo=${1%-*}
		hi=${1#*-}
		case "$hi" in
		*-*) return 1 ;;
		esac
		valid_port "$lo" && valid_port "$hi" && [ "$lo" -le "$hi" ]
		;;
	*) valid_port "$1" ;;
	esac
}

valid_mac() {
	case "$1" in
	[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]) return 0 ;;
	esac
	return 1
}

valid_ipv4() {
	local a=$1 o n=0 dots
	case "$a" in
	'' | *[!0-9.]* | .* | *. | *..*) return 1 ;;
	esac
	dots=$(printf '%s' "$a" | tr -cd '.' | wc -c)
	[ "$dots" = 3 ] || return 1
	oldIFS=$IFS
	IFS=.
	for o in $a; do
		is_uint "$o" || { IFS=$oldIFS; return 1; }
		case "$o" in
		0?*) IFS=$oldIFS; return 1 ;;
		esac
		[ "${#o}" -le 3 ] || { IFS=$oldIFS; return 1; }
		[ "$o" -le 255 ] || { IFS=$oldIFS; return 1; }
		n=$((n + 1))
	done
	IFS=$oldIFS
	[ "$n" = 4 ]
}

valid_prefix() {
	is_uint "$1" || return 1
	case "$1" in
	0?*) return 1 ;;
	esac
	[ "$1" -le "$2" ]
}

# Groupes de 1 a 4 hexa separes par ':' ; '::' une seule fois, au plus 7
# groupes explicites avec '::' (il en represente au moins un), 8 sans.
valid_ipv6_groups() {
	local list=$1 g n=0 oldIFS
	case "$list" in
	:* | *:) return 1 ;;
	esac
	oldIFS=$IFS
	IFS=:
	for g in $list; do
		case "$g" in
		'' | *[!0-9a-fA-F]*) IFS=$oldIFS; return 1 ;;
		esac
		[ "${#g}" -le 4 ] || { IFS=$oldIFS; return 1; }
		n=$((n + 1))
	done
	IFS=$oldIFS
	printf '%s' "$n"
}

valid_ipv6() {
	local a=$1 left right nl nr
	case "$a" in
	'' | *[!0-9a-fA-F:]*) return 1 ;;
	esac
	[ "${#a}" -le 39 ] || return 1
	case "$a" in
	*:::*) return 1 ;;
	esac
	case "$a" in
	*::*)
		left=${a%%::*}
		right=${a#*::}
		case "$right" in
		*::*) return 1 ;;
		esac
		;;
	*) left=$a; right= ;;
	esac
	if [ -n "$left" ]; then
		nl=$(valid_ipv6_groups "$left") || return 1
	else
		nl=0
	fi
	if [ -n "$right" ]; then
		nr=$(valid_ipv6_groups "$right") || return 1
	else
		nr=0
	fi
	case "$a" in
	*::*) [ $((nl + nr)) -le 7 ] ;;
	*) [ $((nl + nr)) -eq 8 ] ;;
	esac
}

# Une ligne nft par regle correspondante, sur stdout. Retourne 1 si une regle
# active est invalide (l'appelant n'applique alors rien).
render() {
	local secs sec enabled dev prio kw proto ports protect kind addr pfx l4 sel fam out nfproto

	secs=$(rule_sections) || { log "lecture de /etc/config/qosmark impossible"; return 1; }
	while IFS= read -r sec; do
		[ -n "$sec" ] || continue
		enabled=$(get "$sec" enabled); [ -n "$enabled" ] || enabled=1
		case "$enabled" in
		0) continue ;;
		1) ;;
		*) log "regle $sec : enabled invalide"; return 1 ;;
		esac

		dev=$(get "$sec" device)
		[ -n "$dev" ] || { log "regle $sec : device manquant"; return 1; }

		prio=$(get "$sec" priority)
		[ -n "$prio" ] || { log "regle $sec : priority manquante"; return 1; }
		kw=$(dscp_for "$prio") || { log "regle $sec : priorite invalide"; return 1; }
		mk=$(mark_for "$prio") || { log "regle $sec : priorite invalide"; return 1; }

		proto=$(get "$sec" protocol); [ -n "$proto" ] || proto=any
		case "$proto" in
		any | tcp | udp) ;;
		*) log "regle $sec : protocole invalide"; return 1 ;;
		esac

		ports=$(get "$sec" ports)
		if [ -n "$ports" ] && ! valid_ports "$ports"; then
			log "regle $sec : ports invalides"
			return 1
		fi

		protect=$(get "$sec" protect); [ -n "$protect" ] || protect=1
		case "$protect" in
		0 | 1) ;;
		*) log "regle $sec : protect invalide"; return 1 ;;
		esac

		if [ "$dev" = any ]; then
			kind=any
		elif valid_mac "$dev"; then
			kind=mac
		elif [ "${dev#*:}" != "$dev" ]; then
			case "$dev" in
			*/*)
				addr=${dev%/*}
				pfx=${dev#*/}
				valid_prefix "$pfx" 128 || { log "regle $sec : prefixe IPv6 invalide"; return 1; }
				;;
			*) addr=$dev ;;
			esac
			valid_ipv6 "$addr" || { log "regle $sec : adresse IPv6 invalide"; return 1; }
			kind=v6
		else
			case "$dev" in
			*/*)
				addr=${dev%/*}
				pfx=${dev#*/}
				valid_prefix "$pfx" 32 || { log "regle $sec : prefixe IPv4 invalide"; return 1; }
				;;
			*) addr=$dev ;;
			esac
			valid_ipv4 "$addr" || { log "regle $sec : adresse IPv4 invalide"; return 1; }
			kind=v4
		fi

		l4=
		case "$proto" in
		any) [ -n "$ports" ] && l4="meta l4proto { tcp, udp }" ;;
		tcp) l4="meta l4proto tcp" ;;
		udp) l4="meta l4proto udp" ;;
		esac
		[ -n "$ports" ] && l4="${l4:+$l4 }th dport $ports"

		for fam in ip ip6; do
			if [ "$fam" = ip ]; then nfproto="meta nfproto ipv4"; else nfproto="meta nfproto ipv6"; fi
			# Sens sortant (et regle IP sans protocole/ports : les deux sens)
			sel=
			case "$kind" in
			mac) sel="ether saddr $dev" ;;
			any) sel= ;;
			v4) [ "$fam" = ip ] || continue; sel="ip saddr $dev" ;;
			v6) [ "$fam" = ip6 ] || continue; sel="ip6 saddr $dev" ;;
			esac
			out="$nfproto${sel:+ $sel}"
			[ -n "$l4" ] && out="$out $l4"
			out="${out:+$out }$fam dscp set $kw"
			[ "$protect" = 1 ] && out="$out ct mark set ct mark | $mk"
			printf '\t\t%s\n' "$out"

			# Sens retour : regle IP sans restriction L4 uniquement.
			case "$kind" in
			v4) [ "$fam" = ip ] && [ -z "$l4" ] || continue
				out="$nfproto ip daddr $dev ip dscp set $kw" ;;
			v6) [ "$fam" = ip6 ] && [ -z "$l4" ] || continue
				out="$nfproto ip6 daddr $dev ip6 dscp set $kw" ;;
			*) continue ;;
			esac
			[ "$protect" = 1 ] && out="$out ct mark set ct mark | $mk"
			printf '\t\t%s\n' "$out"
		done
	done <<EOF
$secs
EOF
	return 0
}

make_batch() {
	local rules=$1
	printf 'table inet qosmark\n'
	printf 'delete table inet qosmark\n'
	printf 'table inet qosmark {\n'
	printf '\tchain forward {\n'
	printf '\t\ttype filter hook forward priority -150; policy accept;\n'
	[ -n "$rules" ] && printf '%s\n' "$rules"
	printf '\t}\n'
	printf '}\n'
}

clear_table() {
	local err
	err=$(printf 'table inet qosmark\ndelete table inet qosmark\n' | "$NFT" -f - 2>&1) && return 0
	log "retrait de la table inet qosmark refuse: $err"
	return 1
}

do_start() {
	local enabled rules batch err
	enabled=$(get global enabled); [ -n "$enabled" ] || enabled=1
	case "$enabled" in
	1) ;;
	0)
		clear_table || return 1
		log "marquage desactive (global.enabled=0)"
		return 0
		;;
	*)
		log "global.enabled invalide"
		return 1
		;;
	esac
	rules=$(render) || return 1
	if [ -z "$rules" ]; then
		clear_table || return 1
		log "aucune regle active"
		return 0
	fi
	batch=$(make_batch "$rules")
	if ! err=$(printf '%s\n' "$batch" | "$NFT" -f - 2>&1); then
		log "nft a refuse la table inet qosmark: $err"
		return 1
	fi
	log "table inet qosmark appliquee ($(printf '%s\n' "$rules" | wc -l | tr -d ' ') regles)"
}

do_stop() {
	clear_table || return 1
	log "table inet qosmark retiree"
}

do_check() {
	local enabled rules
	enabled=$(get global enabled); [ -n "$enabled" ] || enabled=1
	case "$enabled" in
	0) echo "# global.enabled=0 : aucune regle, table retiree"; return 0 ;;
	1) ;;
	*) log "global.enabled invalide"; return 1 ;;
	esac
	rules=$(render) || return 1
	if [ -z "$rules" ]; then
		echo "# aucune regle active : table retiree"
		return 0
	fi
	make_batch "$rules"
}

do_status() {
	local enabled sec dev prio proto ports protect name out opts rc
	echo "== Regles qosmark (UCI) =="
	enabled=$(get global enabled); [ -n "$enabled" ] || enabled=1
	printf 'global enabled=%s\n' "$enabled"
	for sec in $(rule_sections); do
		enabled=$(get "$sec" enabled); [ -n "$enabled" ] || enabled=1
		name=$(get "$sec" name)
		dev=$(get "$sec" device)
		prio=$(get "$sec" priority)
		proto=$(get "$sec" protocol); [ -n "$proto" ] || proto=any
		ports=$(get "$sec" ports)
		protect=$(get "$sec" protect); [ -n "$protect" ] || protect=1
		opts="enabled=$enabled name=${name:--} device=${dev:--} protocol=$proto ports=${ports:--} priority=${prio:--} protect=$protect"
		printf '%s: %s\n' "$sec" "$opts"
	done
	echo
	echo "== Table live (inet qosmark) =="
	out=$("$NFT" list table inet qosmark 2> /dev/null); rc=$?
	if [ -n "$out" ]; then
		printf '%s\n' "$out"
	elif [ "$rc" = 127 ]; then
		echo "(nft indisponible)"
	else
		echo "(table absente)"
	fi
}

usage() {
	echo "usage : $0 start | stop | check | status" >&2
}

case "$1" in
start) lock || exit 1; do_start; exit $? ;;
stop) lock || exit 1; do_stop; exit $? ;;
check) do_check; exit $? ;;
status) do_status; exit 0 ;;
*) usage; exit 1 ;;
esac
