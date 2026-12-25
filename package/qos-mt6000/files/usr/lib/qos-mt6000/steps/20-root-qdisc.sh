#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Etape 20 : root qdisc par le script de queue selectionne (qs_apply inclut
# l'idempotence, la garde de propriete, la verification et le clamp wnd).
step_20_root_qdisc() {
	qs_apply
}
