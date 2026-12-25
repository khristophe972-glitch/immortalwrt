#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Etape 50 : filtres ECN clsact/pedit (fail-open, ne defait jamais le root).
step_50_ecn() {
	apply_ecn_filters
	return 0
}
