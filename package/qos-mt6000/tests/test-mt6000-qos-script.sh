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
if [ "$1" = "filter" ]; then
	case "$2" in
	show)
		dev=$4
		[ -n "$dev" ] && [ -f "$QOS_T/filter.$dev" ] && cat "$QOS_T/filter.$dev"
		exit 0 ;;
	add)
		dev=$4
		case "$*" in
		*"pref 40"*|*"prio 40"*)
			# Comme le vrai tc : le matchall n'affiche pas son action.
			echo "filter protocol all pref 40 matchall chain 0" > "$QOS_T/filter.$dev"
			;;
		esac
		exit 0 ;;
	del)
		dev=$4
		case "$*" in
		*"prio 40"*) rm -f "$QOS_T/filter.$dev" ;;
		esac
		exit 0 ;;
	esac
	exit 0
fi
[ "$1" = "qdisc" ] || exit 0
case "$2" in
show)
	dev=$4; root=$5
	[ -n "$dev" ] && [ -f "$QOS_T/state.$dev" ] && { [ "$root" = root ] && head -n 1 "$QOS_T/state.$dev" || cat "$QOS_T/state.$dev"; }
	exit 0 ;;
replace)
	dev=$4; type=$6; shift 6
	echo "qdisc $type 8001: root $*" > "$QOS_T/state.$dev"
	exit 0 ;;
del)
	dev=$4; rm -f "$QOS_T/state.$dev"; exit 0 ;;
add) exit 0 ;;
esac
exit 0
X
	printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
	cat > "$T/bin/ip" <<'X'
#!/bin/sh
echo "$*" >> "$QOS_T/ip.log"
case "$*" in
"link show dev ifb4wan") [ -f "$QOS_T/ifb4wan" ] && exit 0 || exit 1 ;;
"link add name ifb4wan"*) touch "$QOS_T/ifb4wan"; exit 0 ;;
"link add ifb4wan"*) touch "$QOS_T/ifb4wan"; exit 0 ;;
"link set dev ifb4wan up"*) exit 0 ;;
"link del dev ifb4wan"*) rm -f "$QOS_T/ifb4wan"; exit 0 ;;
esac
exit 0
X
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

echo "[cake_ingress : egress + ingress ifb4wan]"
setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_ingress\nqos-mt6000.global.ingress_bandwidth=950Mbit\n' > "$T/uci.conf"
run queue-setups list
expect_out "cake_ingress|" "liste contient cake_ingress"
run queue-setups validate cake_ingress
expect_rc 0 "validate cake_ingress"
run plan
expect_rc 0 "plan cake_ingress"
expect_out "queue_setup=cake_ingress" "plan nomme cake_ingress"
expect_out "tc qdisc replace dev ifb4wan root cake bandwidth 950Mbit diffserv" "plan montre le cake ingress"
expect_out " ingress" "plan marque le cake ingress"
expect_out "mirred egress redirect dev ifb4wan" "plan montre le filtre ingress"
[ ! -s "$T/tc.log" ] && ok "plan cake_ingress n ecrit pas dans tc" || ko "plan cake_ingress a ecrit dans tc"
# defaut ingress_bandwidth absent => unlimited => tc cake recoit 100000Mbit
sed -i '/ingress_bandwidth/d' "$T/uci.conf"
run plan
expect_rc 0 "plan cake_ingress sans ingress_bandwidth (defaut unlimited)"
expect_out "tc qdisc replace dev ifb4wan root cake bandwidth 100000Mbit diffserv" "unlimited converti en 100000Mbit pour tc"
printf 'qos-mt6000.global.ingress_bandwidth=950Mbit\n' >> "$T/uci.conf"
run start
expect_rc 0 "start cake_ingress"
expect_out "ingress actif : eth1 -> ifb4wan" "start journalise l ingress"
grep -q "qdisc replace dev eth1 root cake_mq" "$T/tc.log" && ok "egress cake_mq pose" || ko "egress non pose"
grep -q "qdisc replace dev ifb4wan root cake bandwidth 950Mbit diffserv.* ingress" "$T/tc.log" && ok "ingress cake pose sur ifb4wan" || ko "ingress cake non pose"
! grep -q "bandwidth 950Mbit 950Mbit" "$T/tc.log" && ok "ingress args sans bande dupliquee" || ko "bande dupliquee dans ingress args"
grep -q "filter add dev eth1 ingress prio 40 protocol all matchall action mirred egress redirect dev ifb4wan" "$T/tc.log" && ok "filtre redirection pref 40 pose" || ko "filtre pref 40 absent"
[ -f "$T/ifb4wan" ] && ok "ifb4wan cree" || ko "ifb4wan absent"
run start
expect_rc 0 "deuxieme start cake_ingress idempotent"
expect_out "qdisc ingress inchange sur ifb4wan" "ingress inchange au 2e start"
expect_out "filtre ingress pref 40 deja en place" "filtre conserve au 2e start"
run verify
expect_rc 0 "verify cake_ingress"
expect_out "ingress_ifb=ifb4wan" "verify affiche l IFB"
run stop
expect_rc 0 "stop cake_ingress"
[ ! -f "$T/ifb4wan" ] && ok "ifb4wan supprime au stop" || ko "ifb4wan reste"
[ ! -f "$T/qos-mt6000-ingress.started" ] && ok "marqueur IFB retire" || ko "marqueur IFB reste"
[ ! -f "$T/filter.eth1" ] && ok "filtre pref 40 retire avant l IFB" || ko "filtre pref 40 non retire"
grep -q "filter del dev eth1 ingress prio 40" "$T/tc.log" && ok "tc filter del pref 40 appele" || ko "tc filter del non appele"
teardown

echo "[cake_ingress refuse un ifb4wan etranger]"
setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_ingress\n' > "$T/uci.conf"
touch "$T/ifb4wan"
run start
expect_rc 1 "start refuse un ifb4wan non marque"
expect_out "appartient pas" "message ifb etranger"
[ ! -s "$T/tc.log" ] && ok "aucun tc appele avant le refus IFB etranger" || ko "tc appele avant le refus"
teardown

echo "[cake_ingress refuse un filtre pref 40 etranger]"
setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_ingress\n' > "$T/uci.conf"
printf 'filter protocol all pref 40 matchall chain 0\n' > "$T/filter.eth1"
run start
expect_rc 1 "start refuse un pref 40 etranger"
expect_out "pref 40" "message filtre pref 40 etranger"
! grep -q "qdisc replace" "$T/tc.log" && ok "aucun tc qdisc avant refus pref 40 etranger" || ko "tc qdisc appele avant refus pref 40"
teardown

echo "[changement de script : teardown ancien puis nouveau]"
setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_mq\n' > "$T/uci.conf"
run start
expect_rc 0 "start cake_mq initial"
[ ! -f "$T/ifb4wan" ] && ok "pas d ifb4wan avec cake_mq" || ko "ifb4wan inattendu"
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_ingress\n' > "$T/uci.conf"
run start
expect_rc 0 "start cake_ingress apres cake_mq"
[ -f "$T/ifb4wan" ] && ok "ifb4wan cree apres changement" || ko "ifb4wan absent apres changement"
[ -f "$T/filter.eth1" ] && ok "filtre ingress pose apres changement" || ko "filtre ingress absent"
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_mq\n' > "$T/uci.conf"
run start
expect_rc 0 "start cake_mq apres cake_ingress"
[ ! -f "$T/ifb4wan" ] && ok "ifb4wan supprime au changement" || ko "ifb4wan orphelin"
[ ! -f "$T/filter.eth1" ] && ok "filtre ingress supprime au changement" || ko "filtre orphelin"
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
