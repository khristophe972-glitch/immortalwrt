#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Etape 60 : parametres noyau DSCP (dscp_learn/dscp_restore/dscp_restore_nf).
step_60_dscp() {
	apply_dscp_params || {
		log "qdisc pose mais reglages incomplets (dscp) : stop pour defaire"
		return 1
	}
	return 0
}
