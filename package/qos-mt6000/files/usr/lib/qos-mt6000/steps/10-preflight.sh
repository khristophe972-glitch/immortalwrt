#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Etape 10 : chargement, validation, selection du queue setup script,
# controle device/files TX. Retour 2 = service desactive (traite comme OK).

step_10_preflight() {
	load_config
	# PoC PPE Wi-Fi XDP : re-aligne le parametre module runtime sur l'etat
	# HFO persiste (UCI) au boot/reload (best-effort, ne bloque pas le qdisc).
	apply_poc_param || true
	is_bool "$ENABLED" || { log "enabled invalide : '$ENABLED' (0 ou 1)"; return 1; }
	if [ "$ENABLED" = 0 ]; then
		validate_dscp || return 1
		apply_dscp_params || return 1
		log "desactive (enabled=0), qdisc non modifie"
		return 2
	fi
	queue_select || return 1
	qs_validate || return 1
	if [ ! -d "$SYSNET/$DEV" ]; then
		log "interface $DEV absente, qdisc non modifie"
		return 1
	fi
	check_tx_queues || return 1
	# Ne demonter l'ancien script qu'apres validation complete du nouveau.
	teardown_previous_script || return 1
	return 0
}
