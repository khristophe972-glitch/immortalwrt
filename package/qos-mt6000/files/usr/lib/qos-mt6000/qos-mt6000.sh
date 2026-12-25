#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Shim de compatibilite : les hotplugs, l'ACL LuCI et les appels historiques
# continuent d'appeler qos-mt6000.sh ; le chef d'orchestre est
# mt6000_QOS-script.sh (meme repertoire).
SELF_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
exec "$SELF_DIR/mt6000_QOS-script.sh" "$@"
