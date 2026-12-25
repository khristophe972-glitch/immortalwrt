#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Journal d'actions de mt6000_QOS-script (tmpfs, non persistant).
# Chaque ligne : horodatage, action, etape/statut. Ecritures best-effort :
# un journal indisponible ne doit jamais empecher l'application.

journal_path() {
	printf '%s' "${QOS_JOURNAL:-${OWNER%/*}/qos-mt6000.journal}"
}

journal_log() {
	local jf
	jf=$(journal_path)
	[ -n "$jf" ] || return 0
	{
		printf '%s %s\n' "$(date '+%Y-%m-%dT%H:%M:%S' 2> /dev/null)" "$*"
	} >> "$jf" 2> /dev/null || true
}

journal_begin() {
	local jf
	jf=$(journal_path)
	[ -n "$jf" ] || return 0
	: > "$jf" 2> /dev/null || true
	journal_log "begin action=$1"
}

journal_end() {
	journal_log "end action=$1 status=$2"
}

journal_show() {
	local jf
	jf=$(journal_path)
	if [ -r "$jf" ]; then
		cat "$jf"
	else
		log "journal absent : $jf"
		return 1
	fi
}
