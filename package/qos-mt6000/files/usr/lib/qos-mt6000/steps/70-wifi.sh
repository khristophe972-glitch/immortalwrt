#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Etape 70 : reglages Wi-Fi (AQL, AQM, airtime, data_tx_count, vo_aggr).
step_70_wifi() {
	apply_wifi || {
		log "qdisc pose mais reglages incomplets (wifi) : stop pour defaire"
		return 1
	}
	return 0
}
