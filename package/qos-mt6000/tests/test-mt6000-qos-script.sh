#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
# Tests du chef d'orchestre mt6000_QOS-script (selection du queue setup
# script, plan, journal). Faux tc/uci/nft/logger, aucun effet systeme.
# Usage : sh tests/test-mt6000-qos-script.sh [chemin/du/shell]

SH=${1:-sh}
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HERE/../files/usr/lib/qos-mt6000/mt6000_QOS-script.sh
BASE_PATH=${PATH:-/usr/bin:/bin}
PASS=0
FAIL=0

setup() {
	T=$(mktemp -d)
	mkdir -p "$T/bin" "$T/sys/eth1" "$T/dbg" "$T/sc" "$T/wifi" "$T/queues"
	echo 2 > "$T/sys/eth1/ifindex"
	: > "$T/uci.conf"; : > "$T/tc.log"
	cat > "$T/bin/uci" <<'X'
#!/bin/sh
[ "$1" = "-q" ] && shift
case "$1" in
get) awk -F= -v k="$2" '$1 == k { sub(/^[^=]*=/, ""); print }' "$QOS_T/uci.conf"; exit 0 ;;
show) exit 0 ;;
set)
	k=${2%%=*} v=${2#*=}
	awk -v k="$k" '{ if (index($0,k)==1 && (substr($0,length(k)+1,1)=="=" || substr($0,length(k)+1,1)==".")) next; print }' "$QOS_T/uci.conf" > "$QOS_T/uci.tmp"
	printf '%s=%s\n' "$k" "$v" >> "$QOS_T/uci.tmp"
	mv "$QOS_T/uci.tmp" "$QOS_T/uci.conf"
	exit 0 ;;
commit|delete|add_list) exit 0 ;;
esac
exit 1
X
	cat > "$T/bin/tc" <<'X'
#!/bin/sh
echo "$*" >> "$QOS_T/tc.log"
exit 0
X
	printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
	printf '#!/bin/sh\nexit 0\n' > "$T/bin/ip"
	printf '#!/bin/sh\nexit 0\n' > "$T/bin/nft"
	printf '#!/bin/sh\nexit 0\n' > "$T/bin/taskset"
	chmod +x "$T/bin/"*
	export QOS_T="$T" QOS_TC="$T/bin/tc" QOS_IP="$T/bin/ip" QOS_UCI="$T/bin/uci" QOS_SYSNET="$T/sys" \
		QOS_DEBUGFS="$T/dbg" QOS_WND_PARAM="$T/wnd" QOS_MTK_DIM_PARAM="$T/dim" \
		QOS_RX_DIM_PARAM="$T/rx_dim" QOS_SC_PARAM_DIR="$T/sc" QOS_QDMA_PARAM="$T/qdma" \
		QOS_PROC_MODULES="$T/modules" QOS_NFT="$T/bin/nft" \
		QOS_DSCP_LEARN_PARAM="$T/dscp_learn" QOS_DSCP_RESTORE_PARAM="$T/dscp_restore" \
		QOS_DSCP_RESTORE_NF_PARAM="$T/dscp_restore_nf" QOS_IEEE80211="$T/wifi" \
		QOS_TX_COUNT_PARAM="$T/mod/data_tx_count" QOS_VO_AGGR_PARAM="$T/mod/vo_aggr" \
		QOS_INDEXED_TOKENS_PARAM="$T/mod/indexed_tokens" QOS_WED_ENABLE_PARAM="$T/mod/wed_enable" \
		QOS_LOCKDIR="$T/lock" QOS_STATE="$T/qos.state" QOS_OWNER="$T/qos.owner" \
		QOS_BACKUP_DIR="$T/backup" QOS_JOURNAL="$T/journal" \
		QOS_QUEUE_USER_DIR="$T/queues" QOS_LOCK_TRIES=2 PATH="$T/bin:$BASE_PATH"
}
teardown() { rm -rf "$T"; }
run() { OUT=$($SH "$SCRIPT" "$@" 2>&1); RC=$?; }
ok() { PASS=$((PASS + 1)); echo "  ok   $1"; }
ko() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; echo "       sortie : $OUT"; }
expect_rc() { [ "$RC" = "$1" ] && ok "$2" || ko "$2 (rc=$RC, attendu $1)"; }
expect_out() { case "$OUT" in *"$1"*) ok "$2" ;; *) ko "$2 (absent : $1)" ;; esac; }

echo "[queue-setups]"
setup
run queue-setups list
expect_rc 0 "queue-setups list reussit"
expect_out "cake_mq|" "liste contient cake_mq"
run queue-setups validate cake_mq
expect_rc 0 "queue-setups validate cake_mq"
run queue-setups validate bogus
expect_rc 1 "script inconnu refuse"
teardown

echo "[select / plan / journal]"
setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.bandwidth=850Mbit\nqos-mt6000.global.qdisc=cake_mq\n' > "$T/uci.conf"
run select bogus
expect_rc 1 "select bogus refuse"
run select cake_mq
expect_rc 0 "select cake_mq accepte"
grep -qx 'qos-mt6000.global.queue_setup_script=cake_mq' "$T/uci.conf" && ok "option queue_setup_script ecrite" || ko "option non ecrite"
run plan
expect_rc 0 "plan reussit"
expect_out "queue_setup=cake_mq" "plan nomme le script"
expect_out "tc qdisc replace dev eth1 root cake_mq" "plan montre la commande tc"
[ ! -s "$T/tc.log" ] && ok "plan n ecrit pas dans tc" || ko "plan a ecrit dans tc"
[ ! -e "$T/lock" ] && ok "plan ne prend pas le verrou" || ko "plan a pris le verrou"
teardown

echo "[script inconnu configure]"
setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=bogus\n' > "$T/uci.conf"
run start
expect_rc 1 "start refuse un script de queue inconnu"
expect_out "introuvable" "message script introuvable"
[ ! -s "$T/tc.log" ] && ok "aucun tc appele pour un script inconnu" || ko "tc appele malgre script inconnu"
grep -q "action=start" "$T/journal" && ok "journal demarre" || ko "journal absent"
grep -q "status=fail" "$T/journal" && ok "journal note l echec" || ko "journal sans echec"
run journal show
expect_rc 0 "journal show reussit"
expect_out "action=start" "journal show affiche le journal"
teardown

echo "[contrat qs_* et scripts utilisateur]"
setup
cat > "$T/queues/broken.qos" <<'X'
# QS_DESCRIPTION: script incomplet
touch "$QOS_T/sideeffect"
qs_name() { printf 'broken'; }
X
cat > "$T/queues/badsyntax.qos" <<'X'
# QS_DESCRIPTION: syntaxe cassee
if then fi
X
run queue-setups list
expect_rc 0 "liste avec scripts utilisateur"
expect_out "broken|script incomplet|" "description statique lue sans executer"
[ ! -e "$T/sideeffect" ] && ok "list n execute pas un script non selectionne" || ko "list a execute le script"
run queue-setups validate broken
expect_rc 1 "validate refuse un script sans qs_validate/qs_apply"
run queue-setups validate badsyntax
expect_rc 1 "validate refuse une syntaxe cassee"
run select broken
expect_rc 1 "select refuse un script incomplet"
run select badsyntax
expect_rc 1 "select refuse une syntaxe cassee"
teardown

echo "[stats queue_setup invalide]"
setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.queue_setup_script=absent\n' > "$T/uci.conf"
run stats
expect_rc 0 "stats avec script absent reussit"
expect_out '"valid":false' "stats signale le script invalide"
expect_out '"active":""' "stats n annonce pas un script actif invalide"
teardown

echo "[stats queue_setup]"
setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.queue_setup_script=cake_mq\n' > "$T/uci.conf"
run stats
expect_rc 0 "stats reussit"
expect_out '"queue_setup":' "stats expose queue_setup"
expect_out '"valid":true' "stats valide le script"
teardown

echo
echo "$PASS reussis, $FAIL en echec ($SH)"
[ "$FAIL" = 0 ]
