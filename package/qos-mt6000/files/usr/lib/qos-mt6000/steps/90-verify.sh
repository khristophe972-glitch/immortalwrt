#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Etape 90 : verification lecture seule du root apres application.
step_90_verify() {
	local cur
	cur=$(current_qdisc)
	case "$cur" in
	"qdisc $(tc_kind "$QDISC") "*) return 0 ;;
	esac
	return 1
}
