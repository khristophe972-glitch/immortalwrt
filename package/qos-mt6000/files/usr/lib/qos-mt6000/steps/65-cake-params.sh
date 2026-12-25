#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Etape 65 : parametres de module sch_cake (999-723/725/729/735/741).
# Placee apres DSCP pour conserver l'ordre historique de do_start.
step_65_cake_params() {
	apply_sc_params || {
		log "qdisc pose mais reglages incomplets (sch_cake) : stop pour defaire"
		return 1
	}
	return 0
}
