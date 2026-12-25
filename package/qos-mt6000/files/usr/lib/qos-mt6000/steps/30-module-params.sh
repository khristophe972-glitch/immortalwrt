#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Etape 30 : parametres de module mtk_eth (QDMA TX DIM, RX DIM par anneau).
step_30_module_params() {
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
	return 0
}
