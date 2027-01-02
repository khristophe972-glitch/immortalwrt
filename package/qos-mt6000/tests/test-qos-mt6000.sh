#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# Tests de qos-mt6000.sh avec de faux tc, uci et logger : rien n'est applique
# au systeme. Usage : sh tests/test-qos-mt6000.sh [chemin/du/shell]
# (par defaut sh ; essayer aussi "busybox ash")

SH=${1:-sh}
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HERE/../files/usr/lib/qos-mt6000/qos-mt6000.sh
BASE_PATH=${PATH:-/usr/bin:/bin}
PASS=0
FAIL=0

setup() {
	T=$(mktemp -d)
	mkdir -p "$T/bin" "$T/sys/eth1" "$T/dbg"
	echo 2 > "$T/sys/eth1/ifindex"
	: > "$T/uci.conf"
	: > "$T/tc.log"
	: > "$T/uci.log"
	: > "$T/nft.log"
	cat > "$T/bin/uci" <<'X'
#!/bin/sh
# Comme le vrai uci : une option LISTE sort une valeur par ligne. `get`,
# `show`, `set`, `delete`, `commit` sont implementes pour snapshot/undo ;
# toute autre commande est journalisee (vue lecture seule).
[ "$1" = "-q" ] && shift
case "$1" in
get)
	awk -F= -v k="$2" '$1 == k { sub(/^[^=]*=/, ""); print }' "$QOS_T/uci.conf"
	exit 0 ;;
show)
	# Sections (cfg.sec=type) puis options (cfg.sec.opt='valeur').
	awk -F= -v p="$2." 'index($1, p) == 1 {
		n = split($1, part, ".")
		if (n >= 2) { s = part[1] "." part[2]; if (!(seen[s]++)) print s "=" part[2] }
	}' "$QOS_T/uci.conf"
	awk -v p="$2." -v q="'" 'index($0, p) == 1 {
		k = $0; sub(/=.*/, "", k)
		n = split(k, part, ".")
		if (n == 3) { v = $0; sub(/^[^=]*=/, "", v); print k "=" q v q }
	}' "$QOS_T/uci.conf"
	exit 0 ;;
set)
	k=${2%%=*} v=${2#*=}
	awk -v k="$k" '{ if (index($0,k)==1 && (substr($0,length(k)+1,1)=="=" || substr($0,length(k)+1,1)==".")) next; print }' "$QOS_T/uci.conf" > "$QOS_T/uci.tmp"
	printf '%s=%s\n' "$k" "$v" >> "$QOS_T/uci.tmp"
	mv "$QOS_T/uci.tmp" "$QOS_T/uci.conf"
	exit 0 ;;
add_list)
	k=${2%%=*} v=${2#*=}
	printf '%s=%s\n' "$k" "$v" >> "$QOS_T/uci.conf"
	exit 0 ;;
delete)
	k=$2
	awk -v k="$k" '{ if (index($0,k)==1 && (substr($0,length(k)+1,1)=="=" || substr($0,length(k)+1,1)==".")) next; print }' "$QOS_T/uci.conf" > "$QOS_T/uci.tmp"
	mv "$QOS_T/uci.tmp" "$QOS_T/uci.conf"
	exit 0 ;;
commit)
	exit 0 ;;
esac
echo "$*" >> "$QOS_T/uci.log"
exit 1
X
	cat > "$T/bin/tc" <<'X'
#!/bin/sh
[ "$1" = "-s" ] && shift
echo "$*" >> "$QOS_T/tc.log"
if [ "$1 $2" = "qdisc show" ]; then
	dev=$4
	[ -n "$dev" ] && [ -f "$QOS_T/state.$dev" ] && { cat "$QOS_T/state.$dev"; exit 0; }
	[ -f "$QOS_T/state" ] && cat "$QOS_T/state"
	exit 0
fi
if [ "$1 $2" = "filter show" ]; then
	shift 2
	dev=
	dir=
	while [ $# -gt 0 ]; do
		case "$1" in
		dev) dev=$2; shift 2; continue ;;
		egress|ingress) dir=$1 ;;
		esac
		shift
	done
	[ -n "$dev" ] && [ -f "$QOS_T/filter.$dev.$dir" ] && { cat "$QOS_T/filter.$dev.$dir"; exit 0; }
	[ -n "$dev" ] && [ -f "$QOS_T/filter.$dev" ] && cat "$QOS_T/filter.$dev"
	exit 0
fi
if [ "$1 $2" = "qdisc replace" ]; then
	[ -n "$TC_FAIL" ] && { echo "RTNETLINK answers: Invalid argument" >&2; exit 2; }
	dev=$4; type=$6; shift 6
	[ -n "$TC_BAD_VERIFY" ] && type=cake
	if [ -f "$QOS_T/state.$dev" ]; then
		echo "qdisc $type 8001: root $*" > "$QOS_T/state.$dev"
	else
		echo "qdisc $type 8001: root $*" > "$QOS_T/state"
	fi
	exit 0
fi
if [ "$1 $2" = "qdisc del" ]; then
	dev=$4
	rm -f "$QOS_T/state"
	[ -n "$dev" ] && rm -f "$QOS_T/state.$dev"
	exit 0
fi
if [ "$1 $2" = "qdisc add" ]; then
	[ -n "$TC_CLSACT_FAIL" ] && { echo "RTNETLINK answers: File exists" >&2; exit 2; }
	exit 0
fi
if [ "$1" = "filter" ]; then
	[ -n "$TC_FILTER_FAIL" ] && { echo "RTNETLINK answers: Invalid argument" >&2; exit 2; }
	case "$2" in
	add)
		dev=$4
		case "$*" in
		*egress*queue_mapping*)
			m=${*##*queue_mapping }
			# format reel de tc : deux espaces apres skbedit
			printf 'filter protocol all pref 100 matchall chain 0\n  action order 1: skbedit  queue_mapping %s pipe\n' "$m" >> "$QOS_T/filter.$dev.egress"
			;;
		esac ;;
	del)
		dev=$4
		case "$*" in
		*egress*pref\ 100*)
			if [ -f "$QOS_T/filter.$dev.egress" ]; then
				grep -v 'pref 100' "$QOS_T/filter.$dev.egress" | grep -v 'skbedit  queue_mapping' > "$QOS_T/filter.tmp"
				if [ -s "$QOS_T/filter.tmp" ]; then
					mv "$QOS_T/filter.tmp" "$QOS_T/filter.$dev.egress"
				else
					rm -f "$QOS_T/filter.tmp" "$QOS_T/filter.$dev.egress"
				fi
			fi
			;;
		esac ;;
	esac
	exit 0
fi
exit 1
X
	printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
	cat > "$T/bin/ip" <<'X'
#!/bin/sh
# -d link show dev <dev> : le cas fournit "$QOS_T/link.<dev>" s'il veut un
# numtxqueues precis ; sinon rien (device inconnu de l'hote de test).
while [ $# -gt 0 ]; do
	case "$1" in
	dev) dev=$2; shift 2; continue ;;
	esac
	shift
done
[ -n "$dev" ] && [ -f "$QOS_T/link.$dev" ] && cat "$QOS_T/link.$dev"
exit 0
X
	cat > "$T/bin/taskset" <<'X'
#!/bin/sh
echo "$*" >> "$QOS_T/taskset.log"
exit 0
X
	cat > "$T/bin/nft" <<'X'
#!/bin/sh
echo "$*" >> "$QOS_T/nft.log"
case "$*" in
"list table inet qosmark")
	[ -f "$QOS_T/nft.qosmark" ] && { cat "$QOS_T/nft.qosmark"; exit 0; }
	exit 1 ;;
"list chain inet fw4 forward")
	[ -f "$QOS_T/nft.forward" ] && { cat "$QOS_T/nft.forward"; exit 0; }
	exit 1 ;;
"list flowtables")
	[ -f "$QOS_T/flowtables" ] && { cat "$QOS_T/flowtables"; exit 0; }
	exit 1 ;;
esac
exit 1
X
	chmod +x "$T/bin/uci" "$T/bin/tc" "$T/bin/logger" "$T/bin/ip" "$T/bin/nft" "$T/bin/taskset"
	# Reglages systeme : sysfs/proc factices (rps, irq, hash RSS, threads NAPI)
	for d in eth0 eth1 phy0-ap0 phy1-ap0; do
		mkdir -p "$T/sys/$d/queues/rx-0"
		printf 'f\n' > "$T/sys/$d/queues/rx-0/rps_cpus"
	done
	for i in 119 120 121 122 123 128 137; do
		mkdir -p "$T/irq/$i"
		printf 'f\n' > "$T/irq/$i/smp_affinity"
	done
	printf 'ipv4=7 ipv6=7\n' > "$T/hash"
	for p in 101 102 103; do
		mkdir -p "$T/proc/$p"
		printf 'napi/phy0-0\n' > "$T/proc/$p/comm"
		printf 'Name:\tnapi\nCpus_allowed_list:\t0-3\n' > "$T/proc/$p/status"
	done
	mkdir -p "$T/proc/201" "$T/proc/301" "$T/proc/302" "$T/proc/notpid"
	printf 'napi/mtk_eth-0\n' > "$T/proc/201/comm"
	printf 'Cpus_allowed_list:\t0-3\n' > "$T/proc/201/status"
	printf 'mt76-tx phy0\n' > "$T/proc/301/comm"
	printf 'Cpus_allowed_list:\t0-1,3\n' > "$T/proc/301/status"
	printf 'kworker/0:0\n' > "$T/proc/302/comm"
	printf 'Cpus_allowed_list:\t0\n' > "$T/proc/302/status"
	: > "$T/taskset.log"
	for k in sync_time_ns active_window_ns active_release active_hold tin_share tin_hold tin_cap rebalance ewma_shift v1_headroom_shift v1_sat_shift v2_spare_pct flow_weight; do : > "$T/dbg/$k"; done
	mkdir -p "$T/wifi/phy0" "$T/wifi/phy1" "$T/mod"
	printf 'AC\tAQL limit low\tAQL limit high\nVO\t2500\t5000\nVI\t2500\t5000\nBE\t2500\t5000\nBK\t2500\t5000\n' > "$T/wifi/phy0/aql_txq_limit"
	cp "$T/wifi/phy0/aql_txq_limit" "$T/wifi/phy1/aql_txq_limit"
	printf '6000' > "$T/wifi/phy0/aql_threshold"
	printf '6000' > "$T/wifi/phy1/aql_threshold"
	printf '17' > "$T/wifi/phy0/airtime_flags"
	printf '17' > "$T/wifi/phy1/airtime_flags"
	printf 'access name value\nR fq_flows_cnt 4096\nRW fq_memory_limit 33554432\nRW fq_limit 4096\nRW fq_quantum 300\n' > "$T/wifi/phy0/aqm"
	cp "$T/wifi/phy0/aqm" "$T/wifi/phy1/aqm"
	printf '15' > "$T/mod/data_tx_count"
	printf 'Y' > "$T/mod/vo_aggr"
	printf 'N' > "$T/mod/indexed_tokens"
	printf 'Y' > "$T/mod/wed_enable"
	printf '0' > "$T/wnd"
	printf '0' > "$T/dim"
	printf 'N' > "$T/rx_dim"
	mkdir -p "$T/sc"
	printf '5792' > "$T/sc/wnd_min_bytes"
	printf '200' > "$T/sc/wnd_hold_ms"
	printf '300' > "$T/sc/wake_slack_us"
	printf '8' > "$T/sc/ecn_fail_count"
	printf '100' > "$T/sc/l4s_ramp"
	printf 'Y' > "$T/sc/mq_bulk_ahead"
	printf 'N' > "$T/sc/rtt_track"
	printf 'eth1' > "$T/sc/rtt_wan"
	printf '0' > "$T/sc/rtt_interval"
	printf '0' > "$T/sc/rwnd_clamp"
	for k in wnd_flagged wnd_cuts wnd_raises wnd_clamped wnd_skip_noct wnd_skip_other wnd_skip_collide; do
		printf '0' > "$T/sc/$k"
	done
	# chaine : ifb + mirred (rc.local), cap QDMA + files LAN (qdma-autorate)
	mkdir -p "$T/sys/ifb4eth1" "$T/qdma"
	echo 0x1003 > "$T/sys/ifb4eth1/flags"
	for q in 0 1 2 3; do
		mkdir -p "$T/sys/ifb4eth1/queues/tx-$q"
		printf '%d\n' "$((1 << q))" > "$T/sys/ifb4eth1/queues/tx-$q/xps_cpus"
	done
	echo "qdisc cake 800f: root refcnt 2 bandwidth 2350Mbit diffserv4 nat nowash ingress" > "$T/state.ifb4eth1"
	echo "qdisc clsact ffff: parent ffff:fff1" >> "$T/state.ifb4eth1"
	echo "qdisc mq 1: root" > "$T/state.eth0"
	echo "qdisc cake 8001: parent 1:4 bandwidth unlimited besteffort" >> "$T/state.eth0"
	echo "filter protocol all pref 10 u32 chain 0" > "$T/filter.eth1"
	echo "  action order 2: mirred (Egress Redirect to device ifb4eth1) stolen" >> "$T/filter.eth1"
	echo "qdma_rl 24576 0 - Live 0x0000000000000000" > "$T/modules"
	echo "mode=scheduler capped=1 rate_mbps=2300 writes=1 corrections=0" > "$T/qdma/reg"
	export QOS_T="$T" QOS_TC="$T/bin/tc" QOS_IP="$T/bin/ip" QOS_UCI="$T/bin/uci" QOS_SYSNET="$T/sys" \
		QOS_DEBUGFS="$T/dbg" QOS_WND_PARAM="$T/wnd" QOS_MTK_DIM_PARAM="$T/dim" \
		QOS_RX_DIM_PARAM="$T/rx_dim" QOS_SC_PARAM_DIR="$T/sc" \
		QOS_QDMA_PARAM="$T/qdma" QOS_PROC_MODULES="$T/modules" \
		QOS_NFT="$T/bin/nft" QOS_DSCP_LEARN_PARAM="$T/dscp_learn" \
		QOS_DSCP_RESTORE_PARAM="$T/dscp_restore" \
		QOS_DSCP_RESTORE_NF_PARAM="$T/dscp_restore_nf" \
		QOS_IEEE80211="$T/wifi" QOS_TX_COUNT_PARAM="$T/mod/data_tx_count" \
		QOS_VO_AGGR_PARAM="$T/mod/vo_aggr" QOS_INDEXED_TOKENS_PARAM="$T/mod/indexed_tokens" \
		QOS_WED_ENABLE_PARAM="$T/mod/wed_enable" \
		QOS_LOCKDIR="$T/lock" QOS_STATE="$T/qos.state" \
		QOS_OWNER="$T/qos.owner" QOS_BACKUP_DIR="$T/backup" \
		QOS_RPS_NET="$T/sys" QOS_PROC_IRQ="$T/irq" QOS_PROC_DIR="$T/proc" \
		QOS_MTK_RSS_HASH="$T/hash" QOS_TASKSET="$T/bin/taskset" \
		QOS_PPE_XDP_PARAM="$T/ppe_wifi_xdp" \
		QOS_LOCK_TRIES=2 PATH="$T/bin:$BASE_PATH"
	unset TC_FAIL TC_BAD_VERIFY QOS_FLOCK
}

teardown() { rm -rf "$T"; }
set_uci() { printf '%s=%s\n' "$1" "$2" >> "$T/uci.conf"; }
set_cfg() { set_uci "qos-mt6000.global.$1" "$2"; }
# Simule la relecture du debugfs vrai apres une ecriture (4 lignes VO/BK).
fake_aql() {
	printf 'AC\tAQL limit low\tAQL limit high\nVO\t%s\t%s\nVI\t%s\t%s\nBE\t%s\t%s\nBK\t%s\t%s\n' \
		"$2" "$3" "$2" "$3" "$2" "$3" "$2" "$3" > "$T/wifi/$1/aql_txq_limit"
}
run() { OUT=$($SH "$SCRIPT" "$@" 2>&1); RC=$?; printf '%s' "$OUT" > "$T/out"; }

ok() { PASS=$((PASS + 1)); echo "  ok   $1"; }
ko() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; echo "       sortie : $OUT"; }
expect_rc() { [ "$RC" = "$1" ] && ok "$2" || ko "$2 (rc=$RC, attendu $1)"; }
expect_out() { case "$OUT" in *"$1"*) ok "$2" ;; *) ko "$2 (absent : $1)" ;; esac; }
expect_no_tc() { [ ! -s "$T/tc.log" ] && ok "$1" || ko "$1 (tc appele : $(cat "$T/tc.log"))"; }
expect_tc() { grep -qF -- "$1" "$T/tc.log" && ok "$2" || ko "$2 (log tc : $(cat "$T/tc.log"))"; }
# Le JSON de `stats` doit etre valide pour un parseur reel ; sans python3 sur
# l'hote, le cas est annonce non verifie plutot que faussement vert.
expect_json() {
	if command -v python3 > /dev/null 2>&1; then
		if python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$T/out" > /dev/null 2>&1; then
			ok "$1"
		else
			ko "$1 (JSON invalide)"
		fi
	else
		ok "$1 (python3 absent : non verifie)"
	fi
}

echo "[defauts]"
setup
run check
expect_rc 0 "check avec les valeurs par defaut"
expect_out "tc qdisc replace dev eth1 root cake_mq bandwidth 850Mbit diffserv4 nat triple-isolate wash ack-filter split-gso rtt 30ms noatm overhead 38 mpu 84" "commande identique au qdisc de production"
teardown

echo "[start nominal]"
setup
set_cfg sync_time_ns 200000
set_cfg active_window_ns 250000
set_cfg tin_share 0
set_cfg tin_hold 8
set_cfg tin_cap 0
set_cfg rebalance 2
run start
expect_rc 0 "start reussit"
expect_tc "qdisc replace dev eth1 root cake_mq bandwidth 850Mbit diffserv4 nat triple-isolate wash ack-filter split-gso rtt 30ms noatm overhead 38 mpu 84" "tc qdisc replace appele avec les bons arguments"
grep -q 'qdisc change' "$T/tc.log" && ko "jamais tc qdisc change" || ok "jamais tc qdisc change"
[ "$(cat "$T/dbg/sync_time_ns")" = 200000 ] && ok "debugfs sync_time_ns ecrit" || ko "debugfs sync_time_ns"
[ "$(cat "$T/dbg/active_window_ns")" = 250000 ] && ok "debugfs active_window_ns ecrit" || ko "debugfs active_window_ns"
[ "$(cat "$T/dbg/tin_hold")" = 8 ] && ok "debugfs tin_hold ecrit" || ko "debugfs tin_hold"
[ "$(cat "$T/dbg/rebalance")" = 2 ] && ok "debugfs rebalance ecrit" || ko "debugfs rebalance"
[ -s "$T/dbg/active_release" ] && ko "active_release non ecrit s'il est absent" || ok "active_release non ecrit s'il est absent"
[ ! -d "$T/lock" ] && ok "verrou libere" || ko "verrou libere"
run status
expect_out "== qdisc reel sur eth1 ==" "status affiche le qdisc reel"
expect_out "qdisc cake_mq" "status montre cake_mq"
teardown

echo "[reglages de tuning : knobs neufs, valeurs aux bornes acceptees]"
setup
set_cfg active_release 1
set_cfg active_hold 2
set_cfg ewma_shift 8
set_cfg v1_headroom_shift 1
set_cfg v1_sat_shift 8
set_cfg v2_spare_pct 100
run start
expect_rc 0 "start accepte les knobs neufs"
[ "$(cat "$T/dbg/active_release")" = 1 ] && ok "debugfs active_release ecrit" || ko "debugfs active_release"
[ "$(cat "$T/dbg/active_hold")" = 2 ] && ok "debugfs active_hold ecrit" || ko "debugfs active_hold"
[ "$(cat "$T/dbg/ewma_shift")" = 8 ] && ok "debugfs ewma_shift ecrit (borne haute)" || ko "debugfs ewma_shift"
[ "$(cat "$T/dbg/v1_headroom_shift")" = 1 ] && ok "debugfs v1_headroom_shift ecrit (borne basse)" || ko "debugfs v1_headroom_shift"
[ "$(cat "$T/dbg/v1_sat_shift")" = 8 ] && ok "debugfs v1_sat_shift ecrit (borne haute)" || ko "debugfs v1_sat_shift"
[ "$(cat "$T/dbg/v2_spare_pct")" = 100 ] && ok "debugfs v2_spare_pct ecrit (borne haute)" || ko "debugfs v2_spare_pct"
teardown

echo "[rebalance : 0, 1 et 2 acceptes, 3 refuse]"
for m in 0 1 2; do
	setup
	set_cfg rebalance "$m"
	run start
	expect_rc 0 "rebalance $m accepte"
	[ "$(cat "$T/dbg/rebalance")" = "$m" ] && ok "debugfs rebalance ecrit ($m)" || ko "debugfs rebalance ($m)"
	teardown
done

echo "[sync_time_ns et active_hold : cadence et produit bornes]"
setup
set_cfg active_hold 0
run start
expect_rc 0 "active_hold 0 (defaut amont) accepte"
teardown

setup
set_cfg sync_time_ns 1
set_cfg active_hold 1000000000
run start
expect_rc 0 "sync_time_ns 1 et active_hold 1000000000 acceptes"
teardown

setup
set_cfg sync_time_ns 1000000000
set_cfg active_hold 1
run start
expect_rc 0 "sync_time_ns 1000000000 (borne haute) accepte"
teardown

setup
set_cfg sync_time_ns 200000
set_cfg active_hold 5000
run start
expect_rc 0 "active_hold x sync_time_ns = 1000000000 ns, borne exacte acceptee"
teardown

setup
set_cfg sync_time_ns 200000
set_cfg active_hold 5001
run start
expect_rc 1 "active_hold x sync_time_ns > 1000000000 ns refuse"
expect_no_tc "  tc non appele pour le produit hors borne"
teardown

setup
set_cfg sync_time_ns 0200000
set_cfg active_hold 5001
run start
expect_rc 1 "sync_time_ns 0200000 lu en decimal (200000), pas en octal : produit refuse"
expect_no_tc "  tc non appele (sync_time_ns a zero de tete)"
teardown

echo "[variantes d'options]"
setup
set_cfg nat 0; set_cfg wash 0; set_cfg ack_filter none; set_cfg split_gso 0
set_cfg flow_isolation dual-srchost; set_cfg diffserv diffserv8
set_cfg rtt regional; set_cfg link_type ptm; set_cfg overhead -14; set_cfg mpu 64
set_cfg memlimit 32Mb; set_cfg bandwidth 2.5Gbit
run check
expect_out "bandwidth 2.5Gbit diffserv8 nonat dual-srchost nowash no-ack-filter no-split-gso rtt regional ptm overhead -14 mpu 64 memlimit 32Mb" "toutes les branches (nonat, nowash, no-ack-filter, no-split-gso, memlimit)"
teardown

setup
set_cfg bandwidth unlimited; set_cfg qdisc cake; set_cfg tin_cap 50
run check
expect_out "root cake bandwidth unlimited" "qdisc cake et bandwidth unlimited"
case "$OUT" in *"$T/dbg"*) ko "pas de reglage debugfs avec cake simple" ;; *) ok "pas de reglage debugfs avec cake simple" ;; esac
teardown

echo "[validation : valeurs invalides]"
for kv in "bandwidth abc" "bandwidth 850" "rtt 30" "rtt 30ms;touch/tmp/pwn" "diffserv foo" "flow_isolation x" "nat 2" "wash yes" \
	"ack_filter maybe" "split_gso 5" "link_type dsl" "overhead 999" "overhead abc" "mpu -1" "mpu 999" "memlimit 3x" \
	"device eth1;reboot" "device a/b" "qdisc htb" "tin_cap 101" "tin_share 2" "tin_hold 0" "rebalance 3" "sync_time_ns abc" \
	"ewma_shift abc" "ewma_shift 0" "ewma_shift 9" "v1_headroom_shift 0" "v1_sat_shift 9" "v2_spare_pct 101" \
	"sync_time_ns 0" "sync_time_ns 1000000001" "sync_time_ns 99999999999999999999" \
	"active_hold 1000000001" "active_hold 99999999999999999999" "enabled maybe"; do
	setup
	set_cfg "${kv%% *}" "${kv#* }"
	run start
	expect_rc 1 "start refuse : $kv"
	expect_no_tc "  tc non appele pour : $kv"
	teardown
done

setup
set_cfg rtt 'abc; touch /tmp/qos-injection-test'
run start
[ ! -e /tmp/qos-injection-test ] && ok "aucune injection de commande" || { ko "injection de commande"; rm -f /tmp/qos-injection-test; }
teardown

echo "[enabled=0, interface absente, echec de tc]"
setup
set_cfg enabled 0
run start
expect_rc 0 "enabled=0 sans option DSCP : succes, qdisc intact"
expect_no_tc "enabled=0 : tc non appele"
teardown

setup
rm -rf "$T/sys/eth1"
run start
expect_rc 1 "interface absente : echec"
expect_no_tc "interface absente : tc non appele"
teardown

setup
TC_FAIL=1 run start
expect_rc 1 "echec de tc : start echoue"
expect_out "echec de tc qdisc replace" "echec de tc : message clair"
teardown

setup
TC_BAD_VERIFY=1
export TC_BAD_VERIFY
run start
expect_rc 1 "verification echouee : start echoue"
expect_tc "qdisc del dev eth1 root" "qdisc retire apres verification echouee"
expect_out "qdisc retire : un start rate ne laisse rien en place" "le retrait est journalise"
unset TC_BAD_VERIFY
rm -f "$T/state"
run start
expect_rc 0 "start suivant avec le qdisc retire : replace reussi"
grep -q 'qdisc replace' "$T/tc.log" && ok "replace refait apres echec de verification" || ko "replace non refait apres echec"
teardown

echo "[verrou]"
if command -v flock > /dev/null 2>&1; then
	setup
	( exec 9> "$T/lock"; flock -n 9 || exit 1; exec sleep 10 ) &
	HPID=$!
	sleep 1
	run start
	expect_rc 1 "verrou occupe (flock) : abandon"
	expect_no_tc "verrou occupe : tc non appele"
	kill "$HPID" 2> /dev/null
	wait "$HPID" 2> /dev/null
	run start
	expect_rc 0 "verrou libere apres mort du detenteur"
	teardown

	setup
	exec 9> "$T/lock"
	flock -n 9 || exit 1
	run start
	expect_rc 1 "verrou tenu par le descripteur du porteur : abandon"
	exec 9>&-
	run start
	expect_rc 0 "verrou libere avec le descripteur du porteur (flock)"
	teardown
else
	ok "flock absent de l'hote : cas flock non verifies"
fi

setup
mkdir "$T/lock"
QOS_FLOCK="$T/bin/no-such-flock"
export QOS_FLOCK
run start
expect_rc 1 "repli mkdir : verrou occupe refuse"
expect_no_tc "repli mkdir : tc non appele"
rmdir "$T/lock"
run start
expect_rc 0 "repli mkdir : verrou libre"
teardown

echo "[stop]"
setup
run start
: > "$T/tc.log"
run stop
expect_rc 0 "stop reussit"
expect_tc "qdisc del dev eth1 root" "qdisc racine supprime"
: > "$T/tc.log"
run stop
expect_rc 0 "stop sans qdisc : succes"
grep -q 'qdisc del' "$T/tc.log" && ko "stop sans qdisc : pas de suppression" || ok "stop sans qdisc : pas de suppression"
teardown

echo "[reload : replace saute si le qdisc est inchange]"
setup
run start
expect_rc 0 "premier start : replace"
: > "$T/tc.log"
: > "$T/uci.conf"
set_cfg tin_cap 55
printf 'old' > "$T/dbg/tin_cap"
run start
expect_rc 0 "deuxieme start, seul un knob change"
grep -q 'qdisc replace' "$T/tc.log" && ko "replace saute quand le qdisc n a pas change" || ok "replace saute quand le qdisc n a pas change"
expect_out "replace non refait" "le saut est journalise"
[ "$(cat "$T/dbg/tin_cap")" = 55 ] && ok "knob reapplique malgre le saut du replace" || ko "knob non reapplique"
teardown

setup
run start
: > "$T/tc.log"
: > "$T/uci.conf"
set_cfg bandwidth 900Mbit
run start
expect_rc 0 "start apres changement de bandwidth"
expect_tc "qdisc replace dev eth1 root cake_mq bandwidth 900Mbit" "replace refait quand les entrees changent"
teardown

setup
run start
: > "$T/tc.log"
rm -f "$T/state"
run start
expect_rc 0 "start quand le qdisc a disparu (netdev recree)"
expect_tc "qdisc replace dev eth1 root cake_mq" "replace refait quand le qdisc est absent"
teardown

setup
run start
: > "$T/tc.log"
echo 3 > "$T/sys/eth1/ifindex"
run start
expect_rc 0 "start apres changement d ifindex"
expect_tc "qdisc replace dev eth1 root cake_mq" "replace refait quand ifindex change"
teardown

setup
run start
run stop
: > "$T/tc.log"
run start
expect_rc 0 "start apres stop"
expect_tc "qdisc replace dev eth1 root cake_mq" "replace refait apres stop"
teardown

setup
run start
: > "$T/tc.log"
: > "$T/uci.conf"
set_cfg enabled 0
run start
expect_rc 0 "enabled=0 ne remplace pas"
grep -q 'qdisc replace' "$T/tc.log" && ko "enabled=0 : pas de replace" || ok "enabled=0 : pas de replace"
teardown

echo "[stop : ne defait que ce que start a pose]"
setup
run start
printf '1' > "$T/wnd"
: > "$T/tc.log"
run stop
expect_rc 0 "stop remet wnd_clamp a 0"
[ "$(cat "$T/wnd")" = 0 ] && ok "wnd_clamp=0 apres stop cake_mq" || ko "wnd_clamp non remis"
grep -q 'clsact' "$T/tc.log" && ko "stop ne touche pas clsact" || ok "stop ne supprime pas clsact"
teardown

setup
echo "qdisc fq_codel 8001: root" > "$T/state.eth1"
printf '1' > "$T/wnd"
run stop
expect_rc 0 "stop avec un root d un autre kind"
grep -q 'qdisc del' "$T/tc.log" && ko "stop kind etranger : pas de del" || ok "stop kind etranger : pas de del"
[ "$(cat "$T/wnd")" = 1 ] && ok "stop ne touche pas wnd_clamp hors cake_mq" || ko "wnd_clamp modifie par stop"
teardown

setup
run start
: > "$T/tc.log"
rm -rf "$T/sys/eth1"
run stop
expect_rc 0 "stop avec interface absente : rc 0"
expect_out "interface eth1 absente" "message interface absente"
grep -q 'qdisc del' "$T/tc.log" && ko "interface absente : pas de del" || ok "interface absente : pas de del"
teardown

echo "[ecn : keep par defaut]"
setup
run start
expect_rc 0 "start sans options ECN"
grep -q 'clsact' "$T/tc.log" && ko "aucun clsact par defaut" || ok "aucun clsact par defaut"
grep -q 'filter add' "$T/tc.log" && ko "aucun filtre add par defaut" || ok "aucun filtre add par defaut"
teardown

echo "[ecn : clear en egress]"
setup
set_cfg ecn_egress clear
run start
expect_rc 0 "start avec ecn_egress=clear"
expect_tc "qdisc add dev eth1 clsact" "clsact pose"
expect_tc "filter add dev eth1 egress prio 1 protocol ip u32 match u32 0 0 action pedit ex munge offset 0 u32 clear retain 0x00030000 pipe action csum iph" "filtre IPv4 egress"
expect_tc "filter add dev eth1 egress prio 2 protocol ipv6 matchall action pedit ex munge offset 0 u32 clear retain 0x00300000" "filtre IPv6 egress"
grep -q 'filter add dev eth1 ingress' "$T/tc.log" && ko "aucun filtre ingress" || ok "aucun filtre ingress"
teardown

echo "[ecn : clear dans les deux sens]"
setup
set_cfg ecn_egress clear
set_cfg ecn_ingress clear
run start
expect_rc 0 "start avec les deux sens a clear"
expect_tc "filter add dev eth1 ingress prio 1 protocol ip u32" "filtre IPv4 ingress"
expect_tc "filter add dev eth1 ingress prio 2 protocol ipv6 matchall" "filtre IPv6 ingress"
teardown

echo "[ecn : valeur invalide refusee]"
setup
set_cfg ecn_egress effacer
run start
expect_rc 1 "ecn_egress invalide : rc 1"
expect_out "ecn_egress invalide" "message d'erreur"
teardown

echo "[ecn : echec du filtre = fail-open]"
setup
set_cfg ecn_egress clear
TC_FILTER_FAIL=1
export TC_FILTER_FAIL
run start
expect_rc 0 "filtre en echec : start reussit quand meme"
expect_out "non pose" "echec journalise"
expect_tc "qdisc replace dev eth1 root cake_mq" "le qdisc racine est bien pose"
unset TC_FILTER_FAIL
teardown

echo "[ecn : stop retire les filtres poses]"
setup
set_cfg ecn_egress clear
run start
: > "$T/tc.log"
run stop
expect_rc 0 "stop reussit"
expect_tc "filter del dev eth1 egress prio 1" "filtres egress retires"
grep -q 'filter del dev eth1 ingress' "$T/tc.log" && ko "stop ne touche pas ingress quand keep" || ok "filtres ingress (keep) non touches par stop"
teardown

setup
set_cfg ecn_egress clear
set_cfg ecn_ingress clear
run start
: > "$T/tc.log"
run stop
expect_rc 0 "stop avec les deux sens clear reussit"
expect_tc "filter del dev eth1 egress prio 1" "egress retire"
expect_tc "filter del dev eth1 ingress prio 1" "ingress retire quand configure clear"
teardown

echo "[ecn : retour a keep efface les filtres]"
setup
set_cfg ecn_egress clear
run start
: > "$T/tc.log"
: > "$T/uci.conf"
set_cfg ecn_egress keep
run start
expect_rc 0 "start apres retour a keep"
expect_tc "filter del dev eth1 egress prio 1" "filtres retires au passage a keep"
grep -q 'filter add' "$T/tc.log" && ko "aucun filtre repose" || ok "aucun filtre repose"
teardown

echo "[cake-wnd]"
setup
set_cfg qdisc cake-wnd
run start
expect_rc 0 "cake-wnd demarre"
expect_tc "qdisc replace dev eth1 root cake_mq " "cake-wnd pose le kind cake_mq, pas un kind a lui"
[ "$(cat "$T/wnd")" = 1 ] && ok "wnd_clamp passe a 1" || ko "wnd_clamp=$(cat "$T/wnd"), attendu 1"
expect_out "wnd_clamp=1" "le journal dit que le clamp est arme"
teardown

setup
set_cfg qdisc cake-wnd
set_cfg tin_cap 50
run check
case "$OUT" in *"$T/dbg"*) ok "les reglages cake_mq restent appliques avec cake-wnd" ;; *) ko "reglages cake_mq perdus avec cake-wnd" ;; esac
teardown

setup
set_cfg qdisc cake
run start
expect_rc 0 "cake simple demarre"
[ "$(cat "$T/wnd")" = 0 ] && ok "wnd_clamp reste a 0" || ko "wnd_clamp=$(cat "$T/wnd"), attendu 0"
teardown

setup
printf '1' > "$T/wnd"
set_cfg qdisc cake
run start
[ "$(cat "$T/wnd")" = 0 ] && ok "un clamp laisse arme est remis a 0 par un autre choix" || ko "wnd_clamp=$(cat "$T/wnd"), attendu 0"
teardown

setup
rm -f "$T/wnd"
set_cfg qdisc cake-wnd
run start
expect_rc 1 "cake-wnd refuse sans le parametre du module"
expect_out "n'a pas le clamp" "le refus est explicite"
expect_no_tc "aucun qdisc pose quand cake-wnd est indisponible"
teardown

echo "[qdma_tx_dim]"
setup
set_cfg qdma_tx_dim 1
run start
expect_rc 0 "qdma_tx_dim=1 demarre"
[ "$(cat "$T/dim")" = 1 ] && ok "parametre ecrit a 1" || ko "parametre=$(cat "$T/dim"), attendu 1"
expect_out "qdma_tx_dim=1" "le journal dit que la moderation QDMA est en amont"
teardown

setup
set_cfg qdma_tx_dim 1
rm -f "$T/dim"
run start
expect_rc 1 "qdma_tx_dim=1 refuse sans le parametre du noyau"
expect_out "noyau sans 999-2731" "le refus est explicite"
expect_no_tc "qdma_tx_dim=1 refuse avant de toucher au qdisc"
teardown

setup
set_cfg qdma_tx_dim 1
rm -f "$T/dim"
run check
expect_rc 1 "check refuse qdma_tx_dim=1 sans le parametre du noyau"
expect_out "noyau sans 999-2731" "le dry-run donne le meme refus que start"
teardown

setup
set_cfg qdma_tx_dim 2
run check
expect_rc 1 "valeur hors 0/1 refusee"
expect_out "qdma_tx_dim invalide" "le message nomme l option"
teardown

echo "[rx_dim_per_ring]"
setup
set_cfg rx_dim_per_ring 1
run start
expect_rc 0 "rx_dim_per_ring=1 demarre"
[ "$(cat "$T/rx_dim")" = 1 ] && ok "parametre ecrit a 1" || ko "parametre=$(cat "$T/rx_dim"), attendu 1"
expect_out "rx_dim_per_ring=1" "le journal dit que la moderation RX est par anneau"
teardown

setup
set_cfg rx_dim_per_ring 1
rm -f "$T/rx_dim"
run start
expect_rc 1 "rx_dim_per_ring=1 refuse sans le parametre du noyau"
expect_out "noyau sans 999-9940" "le refus est explicite"
expect_no_tc "rx_dim_per_ring=1 refuse avant de toucher au qdisc"
teardown

setup
set_cfg rx_dim_per_ring 1
rm -f "$T/rx_dim"
run check
expect_rc 1 "check refuse rx_dim_per_ring=1 sans le parametre du noyau"
expect_out "noyau sans 999-9940" "le dry-run donne le meme refus que start"
teardown

setup
set_cfg rx_dim_per_ring 2
run check
expect_rc 1 "valeur hors 0/1 refusee"
expect_out "rx_dim_per_ring invalide" "le message nomme l option"
teardown

setup
printf 'Y' > "$T/rx_dim"
run start
expect_rc 0 "rx_dim_per_ring=0 demarre avec le parametre present"
[ "$(cat "$T/rx_dim")" = 0 ] && ok "parametre residuel ramene a 0" || ko "parametre=$(cat "$T/rx_dim"), attendu 0"
teardown

setup
rm -f "$T/rx_dim"
run start
expect_rc 0 "rx_dim_per_ring=0 sans le parametre du noyau : no-op"
case "$OUT" in *rx_dim_per_ring*) ko "aucun journal ne doit parler de rx_dim_per_ring" ;; *) ok "aucun journal sur le parametre absent" ;; esac
teardown

setup
printf 'Y' > "$T/rx_dim"
run check
expect_rc 0 "check avec le parametre present"
expect_out "printf '0' >" "le dry-run montre l'ecriture a 0"
teardown

setup
set_cfg rx_dim_per_ring 1
printf 'N' > "$T/rx_dim"
run check
expect_rc 0 "check avec rx_dim_per_ring=1 et parametre present"
expect_out "printf '1' >" "le dry-run montre l'ecriture a 1"
teardown

echo "[chaine]"
setup
run chain
expect_rc 0 "chain reussit"
expect_out "chaine complete" "chaine nominale complete"
expect_out "ifb4eth1 xps" "le controle xps est affiche"
case "$OUT" in *"KO"*) ko "un etage signale KO sur la chaine nominale" ;; *) ok "aucun KO sur la chaine nominale" ;; esac
case "$OUT" in *"note PoC actif"*) ko "note PoC affichee alors que le PoC est inactif" ;; *) ok "pas de note PoC quand le PoC est inactif" ;; esac
teardown

setup
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=1\n' >> "$T/uci.conf"
printf 'Y\n' > "$T/ppe_wifi_xdp"
printf 'table inet fw4 {\n\tflowtable ft {\n\t\tflags offload\n\t}\n}\n' > "$T/flowtables"
run chain
expect_rc 0 "chain avec PoC actif reussit"
expect_out "note PoC actif" "chain affiche la note PoC actif"
expect_out "contourne ifb4eth1/cake_mq ingress" "la note explique le contournement"
teardown

setup
printf '1\n' > "$T/sys/ifb4eth1/queues/tx-1/xps_cpus"
run chain
expect_out "KO" "xps divergent signale"
expect_out "attendu 1/2/4/8 : tx-1=1" "le detail xps donne tx-1"
teardown

setup
rm -rf "$T/sys/ifb4eth1/queues/tx-3"
run chain
expect_out "tx-3 absent" "file xps absente signalee"
teardown

setup
rm -rf "$T/sys/ifb4eth1"
run chain
expect_out "KO" "ifb absent est signale"
expect_out "absent (rc.local" "le remede est nomme (rc.local)"
teardown

setup
echo 0x1002 > "$T/sys/ifb4eth1/flags"
run chain
expect_out "present mais DOWN" "ifb sans IFF_UP est signale"
teardown

setup
printf 'qdisc cake 800f: root bandwidth 2350Mbit diffserv4\n' > "$T/state.ifb4eth1"
run chain
expect_out "SANS ingress" "cake sans ingress est signale"
teardown

setup
: > "$T/filter.eth1"
run chain
expect_out "mirred eth1" "mirred absent est signale"
teardown

setup
: > "$T/modules"
run chain
expect_out "kmod qdma_rl" "module qdma_rl absent est signale"
teardown

setup
echo "mode=scheduler capped=0 rate_mbps=0 writes=0 corrections=0" > "$T/qdma/reg"
run chain
expect_out "non arme" "cap non arme est signale"
teardown

setup
echo "qdisc cake 8001: parent 1:4 bandwidth unlimited" > "$T/state.eth0"
run chain
expect_out "pas de mq" "eth0 sans mq est signale"
teardown

setup
run chain
case "$(cat "$T/tc.log")" in
*replace*|*"qdisc add"*|*"filter add"*) ko "chain ecrit dans tc" ;;
*) ok "chain ne fait aucune ecriture tc" ;;
esac
teardown

setup
run status
expect_out "chaine (lecture seule)" "status inclut la chaine"
teardown

setup
echo "mode=queue capped=1 rate_mbps=2200 writes=1 corrections=0" > "$T/qdma/reg"
run chain
expect_out "queue (plafond par file)" "le mode queue est accepte et nomme"
teardown

setup
echo "mode=bogus capped=1 rate_mbps=2200 writes=1 corrections=0" > "$T/qdma/reg"
run chain
expect_out "inconnu" "un mode inconnu est signale"
teardown

echo "[stats]"
setup
run start
run stats
expect_rc 0 "stats reussit"
expect_json "le JSON de stats est valide"
expect_out '"device":"eth1"' "stats nomme le device"
expect_out '"qdma_tx_dim":0,' "le config expose qdma_tx_dim (lu par la page)"
expect_out '"rx_dim_per_ring":0,' "le config expose rx_dim_per_ring (lu par la page)"
expect_out '"root_kind":"cake_mq"' "stats lit le qdisc racine reel"
expect_out '"mirred":true' "stats voit le mirred"
expect_out '"problems":[]' "aucun ecart quand le live suit la config"
expect_out '"stats_lines":[' "stats expose le compteur cake_mq"
teardown

setup
run stats
expect_out '"root_kind":""' "aucun qdisc racine : root_kind vide"
expect_out '"problems":["qdisc racine: attendu cake_mq, reel aucun"]' "un qdisc racine absent est un ecart"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
set_cfg tin_share 0
printf '1' > "$T/dbg/tin_share"
run stats
expect_out '"problems":["tin_share: config 0, reel 1"]' "un knob debugfs divergent est signale"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
set_cfg tin_share 0
printf '0' > "$T/dbg/tin_share"
run stats
expect_out '"problems":[]' "un knob debugfs egal n'est pas un ecart"
teardown

setup
run start
: > "$T/uci.conf"
set_cfg enabled 0
run stats
expect_out '"problems":["qdisc cake_mq present alors que enabled=0"]' "enabled=0 avec un qdisc pose est un ecart"
teardown

setup
echo "qdisc cake 8001: root bandwidth unlimited" > "$T/state.eth1"
run stats
expect_out '"problems":["qdisc racine: attendu cake_mq, reel cake"]' "un autre kind pose est un ecart"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf '1' > "$T/wnd"
run stats
expect_out '"problems":["wnd_clamp: attendu 0, reel 1"]' "un clamp arme sans cake-wnd est un ecart"
expect_out '"wnd_clamp":1' "stats remonte la valeur du clamp"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
set_cfg ecn_ingress clear
printf 'filter protocol ip pref 1 u32 chain 0\nfilter protocol ipv6 pref 2 matchall chain 0\n' > "$T/filter.eth1.ingress"
run stats
expect_out '"ecn":{"egress":"keep","ingress":"clear"}' "stats lit l ECN des filtres tc"
expect_out '"problems":[]' "filtres presents = config clear : aucun ecart"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
set_cfg ecn_egress clear
run stats
expect_out 'ecn egress: config clear, filtres keep' "un ECN clear sans filtres est un ecart"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf 'filter protocol ip pref 1 u32 chain 0\n' > "$T/filter.eth1.egress"
run stats
expect_out 'ecn egress: config keep, filtres partial' "un seul filtre ne fait pas un clear : ecart nomme partial"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
run stats
expect_out '"active_release":"' "stats expose les knobs hors configuration (knobs_all)"
expect_out '"knobs_all":{' "stats expose le bloc knobs_all"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf 'not-a-number\n' > "$T/dbg/radar_trigger"
run stats
case "$OUT" in
*'"radar_trigger"'*) ko "un fichier debugfs non numerique n'est pas un knob" ;;
*) ok "un fichier debugfs non numerique n'est pas un knob" ;;
esac
teardown

setup
run start
: > "$T/tc.log"
dbg_before=$(find "$T/dbg" -type f -exec md5sum {} + | sort | md5sum)
run stats
dbg_after=$(find "$T/dbg" -type f -exec md5sum {} + | sort | md5sum)
case "$(cat "$T/tc.log")" in
*replace*|*"qdisc add"*|*"qdisc del"*|*"filter add"*|*"filter del"*) ko "stats ecrit dans tc" ;;
*) ok "stats ne fait aucune ecriture tc" ;;
esac
[ "$dbg_before" = "$dbg_after" ] && ok "stats ne fait aucune ecriture debugfs" || ko "stats a ecrit dans debugfs"
[ ! -d "$T/lock" ] && ok "stats ne prend pas le verrou" || ko "stats a pris le verrou"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf 'qos-mt6000.global.bandwidth=850Mbit\nqos-mt6000.global.bandwidth=900Mbit\n' > "$T/uci.conf"
run stats
expect_rc 0 "stats avec une option UCI multi-lignes"
expect_json "une valeur multi-lignes reste du JSON valide"
expect_out '"bandwidth":"850Mbit 900Mbit"' "les lignes sont jointes par une espace"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
echo 'qos-mt6000.global.enabled=01' > "$T/uci.conf"
run stats
expect_json "enabled=01 : JSON valide"
expect_out '"enabled":1' "un entier a zero de tete est normalise, pas emis tel quel"
expect_out "enabled: valeur invalide" "enabled invalide est signale"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
echo 'qos-mt6000.global.sync_time_ns=0200000' > "$T/uci.conf"
printf '200000' > "$T/dbg/sync_time_ns"
run stats
expect_out '"problems":[]' "un zero de tete n'est pas un ecart (comparaison numerique)"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
rm -f "$T/dbg/sync_time_ns"
echo 'qos-mt6000.global.sync_time_ns=200000' > "$T/uci.conf"
run stats
expect_out 'sync_time_ns: config 200000, absent du debugfs' "un knob configure sans debugfs est un ecart"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
rm -f "$T/dim"
echo 'qos-mt6000.global.qdma_tx_dim=1' > "$T/uci.conf"
run stats
expect_out 'qdma_tx_dim: config 1, parametre absent' "qdma_tx_dim demande sans parametre noyau est un ecart"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
rm -f "$T/rx_dim"
echo 'qos-mt6000.global.rx_dim_per_ring=1' > "$T/uci.conf"
run stats
expect_out 'rx_dim_per_ring: config 1, parametre absent' "rx_dim_per_ring demande sans parametre noyau est un ecart"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf 'Y' > "$T/rx_dim"
run stats
expect_out 'rx_dim_per_ring: config 0, reel Y' "config 0 contre live Y est un ecart"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
rm -f "$T/rx_dim"
run stats
expect_out '"rx_dim_per_ring":null' "parametre absent : live null"
expect_out '"problems":[]' "config 0 et parametre absent : aucun ecart"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
rm -f "$T/wnd"
echo 'qos-mt6000.global.qdisc=cake-wnd' > "$T/uci.conf"
run stats
expect_out 'wnd_clamp: parametre absent' "cake-wnd sans parametre noyau est un ecart"
teardown

setup
printf 'qos-mt6000.global.enabled=0\nqos-mt6000.global.qdisc=cake-wnd\n' > "$T/uci.conf"
run stats
expect_out '"problems":[]' "service arrete : un clamp a 0 n'est pas un ecart"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf 'Y' > "$T/wnd"
echo 'qos-mt6000.global.qdisc=cake-wnd' > "$T/uci.conf"
run stats
expect_out '"problems":[]' "un parametre sysfs Y vaut 1 (pas un ecart)"
expect_out '"wnd_clamp":1' "le JSON live normalise Y en 1"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf 'N' > "$T/wnd"
run stats
expect_out '"wnd_clamp":0' "le JSON live normalise N en 0"
expect_out '"problems":[]' "un parametre sysfs N vaut 0 (pas un ecart)"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf 'Y' > "$T/dim"
echo 'qos-mt6000.global.qdma_tx_dim=1' > "$T/uci.conf"
run stats
expect_out '"problems":[]' "qdma_tx_dim Y = 1 : aucun ecart"
expect_out '"qdma_tx_dim":1' "le JSON live normalise le parametre bool"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf 'Y' > "$T/rx_dim"
echo 'qos-mt6000.global.rx_dim_per_ring=1' > "$T/uci.conf"
run stats
expect_out '"problems":[]' "rx_dim_per_ring Y = 1 : aucun ecart"
expect_out '"rx_dim_per_ring":1' "le JSON live normalise le parametre bool"
teardown

echo "[files TX : cake_mq en exige au moins deux]"
setup
mkdir -p "$T/sys/eth1/queues/tx-0"
run check
expect_rc 1 "une seule file TX : refus avant tc"
expect_out "cake_mq exige au moins 2 files TX" "le message nomme la cause"
expect_no_tc "aucune commande tc n'est appelee"
teardown

setup
echo "16: eth1: <BROADCAST> mtu 1500 numtxqueues 1 numrxqueues 16" > "$T/link.eth1"
run check
expect_rc 1 "numtxqueues 1 de ip -d link suffit a refuser"
teardown

setup
mkdir -p "$T/sys/eth1/queues/tx-0" "$T/sys/eth1/queues/tx-1"
run check
expect_rc 0 "deux files TX : la pose est autorisee"
expect_out "tc qdisc replace dev eth1 root cake_mq" "la commande de pose est affichee"
teardown

setup
rm -rf "$T/sys/ifb4eth1/queues"
mkdir -p "$T/sys/ifb4eth1/queues/tx-0"
echo 'qos-mt6000.global.device=ifb4eth1' > "$T/uci.conf"
run check
expect_rc 1 "device=ifb4eth1 a une file : refus (cas de l'ifb mono-file)"
teardown

setup
mkdir -p "$T/sys/eth1/queues/tx-0"
echo 'qos-mt6000.global.qdisc=cake' > "$T/uci.conf"
run check
expect_rc 0 "qdisc=cake simple : une file suffit, pas de refus"
teardown

echo "[dscp : vue lecture seule]"
setup
cat > "$T/nft.qosmark" <<'X'
table inet qosmark {
	chain forward {
		ip saddr 192.168.8.230 ip dscp set ef ct mark set ct mark | 0x00000080
	}
}
X
echo '		ip dscp cs0 ct mark & 0x00000080 == 0x00000000 flow add @ft' > "$T/nft.forward"
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\n' >> "$T/uci.conf"
printf 'firewall.@defaults[0].flow_offloading_bulk=1\nfirewall.@defaults[0].flow_offloading_bulk_bytes=262144\n' >> "$T/uci.conf"
printf 'firewall.@defaults[0].flow_offloading_bulk_avgpkt=700\nfirewall.@defaults[0].flow_offloading_dscp0=1\n' >> "$T/uci.conf"
printf 'firewall.@defaults[0].flow_offloading_ctmark=128\n' >> "$T/uci.conf"
printf 'firewall.@defaults[0].bridge_flow_offloading=1\nfirewall.@defaults[0].bridge_flow_offloading_hw=0\n' >> "$T/uci.conf"
printf 'qos-mt6000.global.dscp_learn=1\nqos-mt6000.global.dscp_restore_nf=0\n' >> "$T/uci.conf"
printf 'N' > "$T/dscp_learn"
printf 'Y' > "$T/dscp_restore"
printf 'N' > "$T/dscp_restore_nf"
set -- "$(md5sum < "$T/uci.conf")" "$(md5sum < "$T/nft.qosmark")" "$(md5sum < "$T/nft.forward")" "$(cat "$T/dscp_learn")" "$(cat "$T/dscp_restore")" "$(cat "$T/dscp_restore_nf")"
run dscp
expect_rc 0 "dscp reussit"
expect_out "table inet qosmark" "la table qosmark est affichee"
expect_out "ct mark set ct mark | 0x00000080" "les regles de marquage sont affichees"
expect_out "flow_offloading=1 hardware=0 bulk=1 bulk_bytes=262144 bulk_avgpkt=700 dscp0=1 ctmark=128" "le gate fw4 est affiche"
expect_out "bridge_offloading=1 bridge_hardware=0 (SFO attendu : 1/0 comme le WAN)" "le reglage bridge (SFO) est affiche"
expect_out "flow add @ft" "la regle flow add @ft live est affichee"
expect_out "dscp_learn=N (nf_conntrack, UCI=1)" "le parametre dscp_learn et sa valeur UCI sont lus"
expect_out "dscp_restore=Y (sch_cake, UCI=-)" "le parametre dscp_restore et UCI absent sont lus"
expect_out "dscp_restore_nf=N (nf_conntrack, UCI=0)" "le parametre dscp_restore_nf et sa valeur UCI sont lus"
expect_no_tc "dscp n'appelle jamais tc"
[ ! -s "$T/uci.log" ] && ok "dscp n'ecrit jamais dans UCI" || ko "uci modifie : $(cat "$T/uci.log")"
[ "$(sort -u "$T/nft.log" | wc -l)" -eq 2 ] && ! grep -qv '^list \(table inet qosmark\|chain inet fw4 forward\)$' "$T/nft.log" && \
	ok "nft uniquement en list (2 lectures)" || ko "nft appele autrement : $(cat "$T/nft.log")"
[ "$(md5sum < "$T/uci.conf")" = "$1" ] && [ "$(md5sum < "$T/nft.qosmark")" = "$2" ] && \
	[ "$(md5sum < "$T/nft.forward")" = "$3" ] && [ "$(cat "$T/dscp_learn")" = "$4" ] && \
	[ "$(cat "$T/dscp_restore")" = "$5" ] && [ "$(cat "$T/dscp_restore_nf")" = "$6" ] && \
	ok "aucun fichier lu n'a ete modifie" || ko "un fichier lu a change"
teardown

setup
run dscp
expect_rc 0 "dscp avec nft en echec et sysfs absents reussit (rc 0)"
expect_out "(table absente)" "table qosmark absente : signalee"
expect_out "flow_offloading=- hardware=- bulk=- bulk_bytes=- bulk_avgpkt=- dscp0=- ctmark=-" "options fw4 absentes : tirets"
expect_out "bridge_offloading=- bridge_hardware=- (SFO attendu : 1/0 comme le WAN)" "options bridge absentes : tirets"
expect_out "(aucune)" "aucune regle flow add : signale"
expect_out "dscp_learn=absent (nf_conntrack, UCI=-)" "parametre dscp_learn absent : signale"
expect_out "dscp_restore=absent (sch_cake, UCI=-)" "parametre dscp_restore absent : signale"
expect_out "dscp_restore_nf=absent (nf_conntrack, UCI=-)" "parametre dscp_restore_nf absent : signale"
teardown

setup
QOS_NFT=/nonexistent/nft
export QOS_NFT
run dscp
QOS_NFT=$T/bin/nft
export QOS_NFT
expect_rc 0 "dscp sans nft du tout reussit (rc 0)"
expect_out "(nft indisponible)" "nft introuvable : signale"
case "$OUT" in *"(table absente)"*|*"(aucune)"*) ko "nft introuvable confondu avec table absente" ;; *) ok "nft introuvable n'est pas confondu avec une table absente" ;; esac
teardown

echo "[dscp : application des parametres noyau depuis UCI]"
setup
set_cfg dscp_learn 1
set_cfg dscp_restore 0
printf 'N' > "$T/dscp_learn"
printf 'Y' > "$T/dscp_restore"
run start
expect_rc 0 "start avec parametres DSCP reussit"
[ "$(cat "$T/dscp_learn")" = 1 ] && ok "dscp_learn=1 ecrit dans sysfs" || ko "dscp_learn non ecrit : $(cat "$T/dscp_learn")"
[ "$(cat "$T/dscp_restore")" = 0 ] && ok "dscp_restore=0 ecrit dans sysfs" || ko "dscp_restore non ecrit : $(cat "$T/dscp_restore")"
[ ! -e "$T/dscp_restore_nf" ] && ok "option dscp_restore_nf non demandee : fichier non cree" || ko "dscp_restore_nf cree sans demande"
teardown

setup
set_cfg dscp_learn 1
set_cfg dscp_restore_nf 1
printf 'N' > "$T/dscp_learn"
run start
expect_rc 0 "start avec dscp_restore_nf demande mais parametre absent reussit"
[ "$(cat "$T/dscp_learn")" = 1 ] && ok "dscp_learn applique malgre dscp_restore_nf absent" || ko "dscp_learn non applique"
[ ! -e "$T/dscp_restore_nf" ] && ok "parametre absent ignore, aucun fichier cree" || ko "fichier dscp_restore_nf cree"
run dscp
expect_out "dscp_learn=1 (nf_conntrack, UCI=1)" "lecture apres application : live=1 UCI=1"
expect_out "dscp_restore_nf=absent (nf_conntrack, UCI=1)" "lecture apres application : restore_nf absent, UCI=1"
teardown

setup
set_cfg dscp_learn 2
printf 'N' > "$T/dscp_learn"
run start
expect_rc 1 "dscp_learn=2 refuse"
[ "$(cat "$T/dscp_learn")" = N ] && ok "valeur invalide : sysfs non modifie" || ko "sysfs modifie malgre valeur invalide"
expect_no_tc "valeur invalide : tc non appele"
teardown

setup
set_cfg dscp_restore_nf 1
printf 'N' > "$T/dscp_restore_nf"
run start
expect_rc 0 "start avec dscp_restore_nf=1 et parametre present reussit"
[ "$(cat "$T/dscp_restore_nf")" = 1 ] && ok "dscp_restore_nf=1 ecrit dans sysfs" || ko "dscp_restore_nf non ecrit : $(cat "$T/dscp_restore_nf")"
teardown

setup
printf 'N' > "$T/dscp_learn"
run start
expect_rc 0 "start sans option DSCP UCI reussit"
[ "$(cat "$T/dscp_learn")" = N ] && ok "option absente : reglage runtime laisse intact" || ko "reglage runtime modifie sans option"
teardown

setup
set_cfg dscp_learn 1
set_cfg dscp_restore 0
printf 'N' > "$T/dscp_learn"
printf 'Y' > "$T/dscp_restore"
run check
expect_rc 0 "check avec parametres DSCP reussit"
expect_out "printf '1' > $T/dscp_learn" "check montre l'ecriture dscp_learn"
expect_out "printf '0' > $T/dscp_restore" "check montre l'ecriture dscp_restore"
expect_no_tc "check n'appelle pas tc"
[ "$(cat "$T/dscp_learn")" = N ] && ok "check n'ecrit rien dans sysfs" || ko "check a ecrit dans sysfs"
teardown

setup
set_cfg enabled 0
set_cfg dscp_learn 1
printf 'N' > "$T/dscp_learn"
run start
expect_rc 0 "start enabled=0 avec dscp_learn=1 reussit"
[ "$(cat "$T/dscp_learn")" = 1 ] && ok "parametre DSCP applique meme qdisc desactive" || ko "dscp_learn non applique quand enabled=0"
expect_no_tc "enabled=0 : aucun tc"
teardown

setup
set_cfg enabled 0
set_cfg dscp_learn 2
printf 'N' > "$T/dscp_learn"
run check
expect_rc 1 "check enabled=0 avec dscp_learn=2 : refus (dry-run = start)"
[ "$(cat "$T/dscp_learn")" = N ] && ok "check enabled=0 invalide : sysfs non modifie" || ko "sysfs modifie"
teardown

setup
set_cfg enabled 0
set_cfg dscp_learn 1
printf 'N' > "$T/dscp_learn"
run check
expect_rc 0 "check enabled=0 avec dscp_learn=1 reussit"
expect_out "aucune commande qdisc" "check enabled=0 : pas de commande qdisc"
expect_out "printf '1' > $T/dscp_learn" "check enabled=0 montre l'ecriture DSCP"
expect_no_tc "check enabled=0 : tc non appele"
teardown

setup
set_cfg dscp_learn 1
set_cfg dscp_restore 0
set_cfg dscp_restore_nf 1
printf 'Y' > "$T/dscp_restore"
run check
expect_rc 0 "check avec parametre DSCP absent reussit"
expect_out "# dscp_restore_nf=1 demande mais $T/dscp_restore_nf absent : ignore" "check annonce le parametre absent"
expect_out "printf '0' > $T/dscp_restore" "check montre une ecriture valide"
teardown

setup
for k in dscp_learn dscp_restore dscp_restore_nf; do
	set_cfg "$k" 2
done
run start
expect_rc 1 "dscp_restore=2 et dscp_restore_nf=2 refuses"
teardown

setup
set_cfg dscp_learn 1
set_cfg dscp_learn 1
printf 'N' > "$T/dscp_learn"
run start
expect_rc 1 "option DSCP de type liste (deux lignes) refusee"
[ "$(cat "$T/dscp_learn")" = N ] && ok "liste invalide : sysfs non modifie" || ko "sysfs modifie par une liste"
run dscp
expect_out "dscp_learn=N (nf_conntrack, UCI=1 1)" "dscp joint une valeur UCI multi-lignes par une espace"
teardown

setup
set_cfg dscp_learn '1; touch /tmp/qos-dscp-inject'
printf 'N' > "$T/dscp_learn"
run start
expect_rc 1 "valeur DSCP avec ; refusee"
[ ! -e /tmp/qos-dscp-inject ] && ok "aucune injection via dscp_learn" || { ko "injection via dscp_learn"; rm -f /tmp/qos-dscp-inject; }
teardown

setup
set_cfg dscp_learn 1
set_cfg dscp_restore 1
set_cfg dscp_restore_nf 1
printf 'N' > "$T/dscp_learn"
printf 'N' > "$T/dscp_restore_nf"
run start
expect_rc 0 "dscp_restore absent avec learn/restore_nf demandes : start reussit"
[ "$(cat "$T/dscp_learn")" = 1 ] && ok "dscp_learn ecrit malgre dscp_restore absent" || ko "dscp_learn non ecrit"
[ "$(cat "$T/dscp_restore_nf")" = 1 ] && ok "dscp_restore_nf ecrit malgre dscp_restore absent" || ko "dscp_restore_nf non ecrit"
teardown

setup
set_cfg dscp_learn 1
printf 'N' > "$T/dscp_learn"
chmod 000 "$T/dscp_learn"
if [ "$(id -u)" -ne 0 ]; then
	run start
	expect_rc 1 "echec d'ecriture sysfs : start echoue"
	expect_out "echec d'ecriture de dscp_learn=1" "l'echec d'ecriture est journalise"
	run check
	expect_out "# dscp_learn=1 demande mais $T/dscp_learn non inscriptible : echec attendu" "check annonce un fichier non inscriptible"
else
	ok "chmod 000 ignore (tests lances en root)"
fi
chmod 644 "$T/dscp_learn"
teardown

setup
set_cfg enabled 0
set_cfg dscp_learn 1
set_cfg dscp_restore 0
set_cfg dscp_restore_nf 1
printf 'Y' > "$T/dscp_learn"
printf 'Y' > "$T/dscp_restore"
run stats
expect_json "stats avec parametres DSCP : JSON valide"
expect_out '"dscp":{"learn":"1","restore":"0","restore_nf":"1"}' "config expose les options DSCP"
expect_out '"dscp":{"learn":1,"restore":1,"restore_nf":null}' "live expose les parametres DSCP normalises"
expect_out '"problems":["dscp_restore: config 0, reel Y","dscp_restore_nf: config 1, parametre absent"]' "ecarts DSCP config vs live signales"
teardown

setup
set_cfg enabled 0
printf 'Y' > "$T/dscp_learn"
run stats
expect_json "stats sans option DSCP : JSON valide"
expect_out '"problems":[]' "option DSCP absente : pas de faux ecart"
teardown

echo "[sch_cake : application des parametres de module]"
setup
set_cfg wnd_min_bytes 4096
set_cfg wnd_hold_ms 500
set_cfg wake_slack_us 0
set_cfg ecn_fail_count 0
set_cfg l4s_ramp 50
set_cfg mq_bulk_ahead 0
run start
expect_rc 0 "start avec les six parametres sch_cake reussit"
[ "$(cat "$T/sc/wnd_min_bytes")" = 4096 ] && ok "wnd_min_bytes ecrit" || ko "wnd_min_bytes : $(cat "$T/sc/wnd_min_bytes")"
[ "$(cat "$T/sc/wnd_hold_ms")" = 500 ] && ok "wnd_hold_ms ecrit" || ko "wnd_hold_ms : $(cat "$T/sc/wnd_hold_ms")"
[ "$(cat "$T/sc/wake_slack_us")" = 0 ] && ok "wake_slack_us=0 ecrit" || ko "wake_slack_us : $(cat "$T/sc/wake_slack_us")"
[ "$(cat "$T/sc/ecn_fail_count")" = 0 ] && ok "ecn_fail_count=0 ecrit" || ko "ecn_fail_count : $(cat "$T/sc/ecn_fail_count")"
[ "$(cat "$T/sc/l4s_ramp")" = 50 ] && ok "l4s_ramp ecrit" || ko "l4s_ramp : $(cat "$T/sc/l4s_ramp")"
[ "$(cat "$T/sc/mq_bulk_ahead")" = 0 ] && ok "mq_bulk_ahead=0 ecrit (0/1)" || ko "mq_bulk_ahead : $(cat "$T/sc/mq_bulk_ahead")"
teardown

setup
set_cfg rtt_track 1
set_cfg rtt_wan eth1
set_cfg rtt_interval 0200
set_cfg rwnd_clamp 4
run start
expect_rc 0 "start avec les parametres rtt 999-741 reussit"
[ "$(cat "$T/sc/rtt_track")" = 1 ] && ok "rtt_track=1 ecrit (0/1)" || ko "rtt_track : $(cat "$T/sc/rtt_track")"
[ "$(cat "$T/sc/rtt_wan")" = eth1 ] && ok "rtt_wan=eth1 ecrit (chaine)" || ko "rtt_wan : $(cat "$T/sc/rtt_wan")"
[ "$(cat "$T/sc/rtt_interval")" = 200 ] && ok "rtt_interval=0200 normalise en 200" || ko "rtt_interval : $(cat "$T/sc/rtt_interval")"
[ "$(cat "$T/sc/rwnd_clamp")" = 4 ] && ok "rwnd_clamp=4 ecrit" || ko "rwnd_clamp : $(cat "$T/sc/rwnd_clamp")"
run check
expect_out "printf 'eth1' > $T/sc/rtt_wan" "check affiche l'ecriture de rtt_wan sans normalisation numerique"
teardown

setup
set_cfg rtt_wan eth0,eth1
run start
expect_rc 0 "rtt_wan accepte une liste de deux interfaces"
[ "$(cat "$T/sc/rtt_wan")" = eth0,eth1 ] && ok "rtt_wan liste ecrite" || ko "rtt_wan : $(cat "$T/sc/rtt_wan")"
teardown

setup
set_cfg wnd_min_bytes 05792
run start
expect_rc 0 "wnd_min_bytes avec zero de tete accepte"
[ "$(cat "$T/sc/wnd_min_bytes")" = 5792 ] && ok "zero de tete retire avant ecriture" || ko "wnd_min_bytes : $(cat "$T/sc/wnd_min_bytes")"
run check
expect_out "printf '5792' > $T/sc/wnd_min_bytes" "check normalise aussi le zero de tete"
teardown

setup
printf '111' > "$T/sc/wnd_min_bytes"
printf 'N' > "$T/sc/mq_bulk_ahead"
run start
expect_rc 0 "start sans option sch_cake reussit"
[ "$(cat "$T/sc/wnd_min_bytes")" = 111 ] && ok "option absente : wnd_min_bytes laisse intact" || ko "wnd_min_bytes modifie : $(cat "$T/sc/wnd_min_bytes")"
[ "$(cat "$T/sc/mq_bulk_ahead")" = N ] && ok "option absente : mq_bulk_ahead laisse intact" || ko "mq_bulk_ahead modifie : $(cat "$T/sc/mq_bulk_ahead")"
teardown

for bad in "wnd_min_bytes abc" "wnd_min_bytes 4294967296" "wnd_hold_ms -1" "wake_slack_us 99999999999" "ecn_fail_count 1.5" "l4s_ramp x" "mq_bulk_ahead 2" "rtt_track 2" "rtt_wan eth1," "rtt_wan a/b" "rtt_wan eth0,eth1,eth2,eth3,eth4" "rtt_interval 1001" "rwnd_clamp 5"; do
	set -- $bad
	setup
	set_cfg "$1" "$2"
	run start
	expect_rc 1 "start refuse $1=$2"
	expect_no_tc "valeur invalide $1=$2 : tc jamais appele"
	teardown
done

setup
rm -f "$T/sc/l4s_ramp"
set_cfg l4s_ramp 50
set_cfg wnd_hold_ms 250
run start
expect_rc 0 "parametre sch_cake absent : start reussit quand meme"
expect_out "l4s_ramp=50 demande mais $T/sc/l4s_ramp absent : ignore" "parametre absent : ignore et journalise"
[ "$(cat "$T/sc/wnd_hold_ms")" = 250 ] && ok "les autres parametres sont appliques malgre un absent" || ko "wnd_hold_ms non applique"
run check
expect_out "# l4s_ramp=50 demande mais $T/sc/l4s_ramp absent : ignore" "check annonce le parametre absent"
teardown

setup
set_cfg wnd_min_bytes 4096
printf '999' > "$T/sc/wnd_hold_ms"
run start
expect_rc 0 "start avec un seul parametre sch_cake demande"
[ "$(cat "$T/sc/wnd_min_bytes")" = 4096 ] && ok "seul le parametre demande est ecrit"
[ "$(cat "$T/sc/wnd_hold_ms")" = 999 ] && ok "les autres parametres restent intacts" || ko "wnd_hold_ms modifie"
run check
expect_out "printf '4096' > $T/sc/wnd_min_bytes" "check affiche la commande d'ecriture"
case "$OUT" in *"wnd_hold_ms"*) ko "check affiche un parametre non demande" ;; *) ok "check n'affiche pas les parametres non demandes" ;; esac
teardown

setup
set_cfg wnd_min_bytes 4096
printf '5792' > "$T/sc/wnd_min_bytes"
chmod 400 "$T/sc/wnd_min_bytes"
if [ "$(id -u)" -ne 0 ]; then
	run start
	expect_rc 1 "echec d'ecriture sch_cake : start echoue"
	expect_out "echec d'ecriture de wnd_min_bytes=4096 dans $T/sc/wnd_min_bytes" "l'echec d'ecriture sch_cake est journalise"
	expect_out "qdisc pose mais reglages incomplets (sch_cake) : stop pour defaire" "etat incomplet signale"
	run check
	expect_out "# wnd_min_bytes=4096 demande mais $T/sc/wnd_min_bytes non inscriptible : echec attendu" "check annonce un fichier non inscriptible"
else
	ok "chmod 400 ignore (tests lances en root)"
fi
chmod 644 "$T/sc/wnd_min_bytes"
teardown

setup
set_cfg wnd_min_bytes 4096
set_cfg mq_bulk_ahead 0
run start
expect_rc 0 "start avant stop"
run stop
expect_rc 0 "stop reussit"
[ "$(cat "$T/sc/wnd_min_bytes")" = 4096 ] && ok "stop ne remet pas wnd_min_bytes a zero" || ko "wnd_min_bytes modifie par stop"
[ "$(cat "$T/sc/mq_bulk_ahead")" = 0 ] && ok "stop ne remet pas mq_bulk_ahead a zero" || ko "mq_bulk_ahead modifie par stop"
teardown

setup
set_cfg enabled 0
set_cfg wnd_min_bytes 4096
printf '5792' > "$T/sc/wnd_min_bytes"
run start
expect_rc 0 "enabled=0 avec parametres sch_cake : start reussit"
[ "$(cat "$T/sc/wnd_min_bytes")" = 5792 ] && ok "enabled=0 : aucun parametre sch_cake ecrit" || ko "wnd_min_bytes ecrit avec enabled=0"
teardown

setup
set_cfg enabled 0
set_cfg wnd_min_bytes abc
run start
expect_rc 0 "enabled=0 : une valeur sch_cake invalide n'est pas ecrite ni refusee"
expect_no_tc "enabled=0 : aucun tc"
teardown

echo "[sch_cake : lecture status et stats]"
setup
set_cfg wnd_min_bytes 5792
set_cfg mq_bulk_ahead 1
printf '42' > "$T/sc/wnd_flagged"
printf '7' > "$T/sc/wnd_clamped"
run status
expect_rc 0 "status reussit"
expect_out "== parametres sch_cake ==" "status expose la section des parametres sch_cake"
expect_out "wnd_min_bytes=5792" "status lit wnd_min_bytes"
expect_out "mq_bulk_ahead=Y" "status lit mq_bulk_ahead (Y)"
expect_out "== compteurs wnd (lecture seule) ==" "status expose les compteurs wnd"
expect_out "wnd_flagged=42" "status lit wnd_flagged"
expect_out "wnd_clamped=7" "status lit wnd_clamped"
teardown

setup
rm -f "$T/sc/l4s_ramp"
run status
expect_rc 0 "status avec un parametre sch_cake absent reussit"
expect_out "l4s_ramp absent" "status signale un parametre sch_cake absent"
teardown

setup
set_cfg wnd_min_bytes 4096
set_cfg mq_bulk_ahead 0
printf 'Y' > "$T/sc/mq_bulk_ahead"
printf '11' > "$T/sc/wnd_flagged"
printf '3' > "$T/sc/wnd_cuts"
run stats
expect_json "stats avec parametres sch_cake : JSON valide"
expect_out '"sch_params":{"wnd_min_bytes":"4096","mq_bulk_ahead":"0"}' "config expose les options sch_cake posees"
expect_out '"sch_params":{"wnd_min_bytes":5792,"wnd_hold_ms":200,"wake_slack_us":300,"ecn_fail_count":8,"l4s_ramp":100,"mq_bulk_ahead":1,"rtt_track":0,"rtt_wan":"eth1","rtt_interval":0,"rwnd_clamp":0}' "live expose les dix parametres normalises"
expect_out '"wnd_counters":{"wnd_flagged":11,"wnd_cuts":3,' "live expose les compteurs wnd"
expect_out '"wnd_min_bytes: config 4096, reel 5792"' "ecart wnd_min_bytes signale"
expect_out '"mq_bulk_ahead: config 0, reel Y"' "ecart mq_bulk_ahead signale"
teardown

setup
rm -f "$T/sc/l4s_ramp"
set_cfg l4s_ramp 50
run stats
expect_json "stats avec parametre sch_cake absent : JSON valide"
expect_out '"l4s_ramp":null' "live signale le parametre absent"
expect_out '"l4s_ramp: config 50, parametre absent"' "ecart parametre absent signale"
teardown

setup
set_cfg enabled 0
set_cfg wnd_min_bytes 4096
printf '5792' > "$T/sc/wnd_min_bytes"
run stats
expect_json "stats enabled=0 avec parametre sch_cake : JSON valide"
expect_out '"problems":[]' "enabled=0 : pas de faux ecart pour un parametre non applique"
expect_out '"sch_params":{"wnd_min_bytes":5792,"wnd_hold_ms":200' "live expose quand meme la valeur"
teardown

setup
set_cfg rtt_track 1
set_cfg rtt_wan eth0
printf 'N' > "$T/sc/rtt_track"
printf 'eth1' > "$T/sc/rtt_wan"
run stats
expect_json "stats avec parametres rtt divergents : JSON valide"
expect_out '"rtt_track":0,"rtt_wan":"eth1"' "live expose rtt_track normalise et rtt_wan en chaine"
expect_out '"rtt_track: config 1, reel N"' "ecart rtt_track signale"
expect_out '"rtt_wan: config eth0, reel eth1"' "ecart rtt_wan compare en chaine"
teardown

setup
set_cfg rtt_interval 1001
set_cfg rwnd_clamp 5
set_cfg rtt_wan a/b
run stats
expect_json "stats avec valeurs rtt invalides : JSON valide"
expect_out '"rtt_interval: valeur invalide '\''1001'\'' (entier de 0 a 1000)"' "borne rtt_interval signalee"
expect_out '"rwnd_clamp: valeur invalide '\''5'\'' (entier de 0 a 4)"' "borne rwnd_clamp signalee"
expect_out '"rtt_wan: valeur invalide '\''a/b'\'' (1 a 4 interfaces separees par des virgules)"' "rtt_wan invalide signale"
teardown

setup
set_cfg mq_bulk_ahead Y
run stats
expect_json "stats avec valeur sch_cake invalide : JSON valide"
expect_out '"mq_bulk_ahead: valeur invalide '\''Y'\'' (0 ou 1)"' "une valeur sch_cake invalide est signalee meme si le live normalise pareil"
teardown

setup
rm -f "$T/sc/wnd_cuts"
run stats
expect_json "stats avec un compteur wnd absent : JSON valide"
expect_out '"wnd_flagged":0,"wnd_cuts":null' "un compteur wnd absent sort en null"
teardown

setup
set_cfg enabled 0
printf 'Y' > "$T/sc/mq_bulk_ahead"
run stats
expect_json "stats sans option sch_cake : JSON valide"
expect_out '"sch_params":{}' "config sans option sch_cake : objet vide"
expect_out '"problems":[]' "option sch_cake absente : pas de faux ecart"
teardown

echo "[wifi]"
setup
set_cfg wifi_aql default
set_cfg wifi_aql_threshold auto
set_cfg wifi_data_tx_count 7
set_cfg wifi_vo_aggr 1
set_cfg wifi_fq_limit 4096
set_cfg wifi_airtime_flags 3
run start
expect_rc 0 "start avec les options wifi"
# Le faux debugfs est un fichier ordinaire : chaque `>` tronque, seule la
# derniere ecriture (AC 3) reste ; on relit ensuite comme le debugfs vrai.
grep -q '^3 2500 5000$' "$T/wifi/phy0/aql_txq_limit" && ok "socle AQL ecrit sur phy0" || ko "socle AQL phy0"
grep -q '^3 2500 5000$' "$T/wifi/phy1/aql_txq_limit" && ok "socle AQL ecrit sur phy1" || ko "socle AQL phy1"
fake_aql phy0 2500 5000
fake_aql phy1 2500 5000
[ "$(cat "$T/wifi/phy0/aql_threshold")" = 6000 ] && ok "aql_threshold auto = 6000" || ko "aql_threshold auto"
[ "$(cat "$T/mod/data_tx_count")" = 7 ] && ok "data_tx_count ecrit" || ko "data_tx_count"
[ "$(cat "$T/wifi/phy1/airtime_flags")" = 3 ] && ok "airtime_flags ecrit" || ko "airtime_flags"
run stats
expect_json "stats wifi : JSON valide"
expect_out '"problems":[]' "stats wifi : aucun ecart apres start"
teardown

setup
set_cfg wifi_aql custom
set_cfg wifi_aql_low 1250
set_cfg wifi_aql_high 4000
set_cfg wifi_aql_threshold custom
set_cfg wifi_aql_threshold_us 5000
run start
expect_rc 0 "start avec AQL custom"
grep -q '^3 1250 4000$' "$T/wifi/phy0/aql_txq_limit" && ok "AQL custom ecrit" || ko "AQL custom"
[ "$(cat "$T/wifi/phy0/aql_threshold")" = 5000 ] && ok "total custom ecrit" || ko "total custom"
teardown

setup
set_cfg wifi_aql off
set_cfg wifi_aql_threshold own
run wifi
expect_rc 0 "action wifi seule (AQL off, total own)"
grep -q '^3 5000 12000$' "$T/wifi/phy0/aql_txq_limit" && ok "AQL off = 5000/12000" || ko "AQL off"
[ "$(cat "$T/wifi/phy0/aql_threshold")" = 24000 ] && ok "total own = 24000" || ko "total own"
expect_no_tc "action wifi ne pose pas de qdisc"
teardown

setup
set_cfg wifi_aql default
set_cfg wifi_data_tx_count 7
set_uci qdma-autorate.main.wifi_ac_limits '1250/2500,1875/3750,2500/5000,2500/5000'
# wifi_phy absent : qdma-autorate vise phy1 par defaut.
printf 'AC\tAQL limit low\tAQL limit high\nVO\t1250\t2500\nVI\t1875\t3750\nBE\t2500\t5000\nBK\t2500\t5000\n' > "$T/wifi/phy1/aql_txq_limit"
run start
expect_rc 0 "start avec phy1 tenu par qdma-autorate"
expect_out 'phy=phy1 laisse a qdma-autorate' "phy1 laisse a qdma-autorate"
grep -q '^VO	1250	2500$' "$T/wifi/phy1/aql_txq_limit" && ok "phy1 AQL non ecrase" || ko "phy1 AQL ecrase"
grep -q '^3 2500 5000$' "$T/wifi/phy0/aql_txq_limit" && ok "phy0 AQL ecrit" || ko "phy0 AQL"
fake_aql phy0 2500 5000
run stats
expect_json "stats wifi qdma : JSON valide"
expect_out '"problems":[]' "stats wifi qdma : aucun faux ecart sur phy1"
teardown

setup
set_cfg wifi_aql custom
set_cfg wifi_aql_low 6000
set_cfg wifi_aql_high 4000
run check
expect_rc 1 "AQL custom low > high refuse"
teardown

setup
set_cfg wifi_aql custom
set_cfg wifi_aql_low 99999999999999999999
set_cfg wifi_aql_high 4000
run check
expect_rc 1 "AQL custom tres grand entier refuse"
teardown

setup
set_cfg wifi_aql_threshold custom
run check
expect_rc 1 "threshold custom sans valeur refuse"
teardown

setup
set_cfg wifi_aql custom
set_cfg wifi_aql_low 1250
set_cfg wifi_aql_high 5000
set_cfg wifi_aql_threshold_us 4000
run check
expect_rc 1 "threshold_us sous le high refuse"
teardown

setup
set_cfg wifi_data_tx_count 32
run check
expect_rc 1 "data_tx_count 32 refuse"
teardown

setup
set_cfg wifi_vo_aggr 2
run check
expect_rc 1 "vo_aggr 2 refuse"
teardown

setup
set_cfg wifi_vo_aggr 0
mkdir -p "$T/wifi/phy0/netdev:phy0-ap0/stations/aa:bb:cc:dd:ee:ff"
mkfifo "$T/agg.fifo"
# Ouvre le fifo en lecture-ecriture (non bloquant) pour que le `>` du script
# ne bloque pas, puis un lecteur qui accumule chaque write.
exec 9<> "$T/agg.fifo"
( while :; do cat "$T/agg.fifo"; done > "$T/agg.log" ) &
AGG_PID=$!
ln -s "$T/agg.fifo" "$T/wifi/phy0/netdev:phy0-ap0/stations/aa:bb:cc:dd:ee:ff/agg_status"
run start
exec 9>&-
kill "$AGG_PID" 2>/dev/null
wait "$AGG_PID" 2>/dev/null
expect_rc 0 "start vo_aggr 0"
[ "$(cat "$T/mod/vo_aggr")" = 0 ] && ok "vo_aggr=0 ecrit" || ko "vo_aggr 0"
grep -q 'tx stop 6' "$T/agg.log" && grep -q 'tx stop 7' "$T/agg.log" && ok "tx stop 6 et 7 ecrits separement" || ko "tx stop 6/7 ($(tr '\n' '|' < "$T/agg.log"))"
teardown

setup
set_cfg wifi_data_tx_count 9
rm -f "$T/mod/data_tx_count" "$T/mod/vo_aggr"
set_cfg wifi_vo_aggr 0
run start
expect_rc 0 "parametres module absents : start continue"
expect_out 'data_tx_count=9 demande mais' "data_tx_count absent journalise"
expect_out 'vo_aggr=0 demande mais' "vo_aggr absent journalise"
teardown

setup
set_cfg enabled 0
set_cfg wifi_data_tx_count 9
run wifi
expect_rc 0 "action wifi avec enabled=0"
[ "$(cat "$T/mod/data_tx_count")" = 15 ] && ok "enabled=0 : wifi non applique" || ko "enabled=0 : wifi applique"
teardown

setup
set_cfg wifi_aql default
set_cfg wifi_data_tx_count 7
fake_aql phy0 2500 5000
fake_aql phy1 2500 5000
printf '15' > "$T/mod/data_tx_count"
run stats
expect_json "stats wifi divergence : JSON valide"
expect_out '"wifi_data_tx_count: config 7, reel 15"' "divergence data_tx_count signalee"
teardown

setup
set_cfg wifi_aql default
set_cfg wifi_data_tx_count 7
rm -f "$T/mod/vo_aggr"
run stats
expect_json "stats wifi vo_aggr absent : JSON valide"
expect_out '"vo_aggr":null' "vo_aggr absent sort en null"
teardown

setup
set_cfg wifi_aql default
set_cfg wifi_airtime_flags 3
run start
fake_aql phy0 2500 5000
fake_aql phy1 2500 5000
# Format symbolique du debugfs reel : "AIRTIME_TX (1)" + "AIRTIME_RX (2)".
printf 'AIRTIME_TX\t(1)\nAIRTIME_RX\t(2)\n' > "$T/wifi/phy0/airtime_flags"
printf 'AIRTIME_TX\t(1)\nAIRTIME_RX\t(2)\n' > "$T/wifi/phy1/airtime_flags"
run stats
expect_json "stats airtime_flags symbolique : JSON valide"
expect_out '"problems":[]' "airtime_flags symbolique TX+RX = 3, aucun ecart"
expect_out '"airtime_flags":3' "airtime_flags symbolique expose en 3"
printf 'AIRTIME_RX\t(2)\n' > "$T/wifi/phy1/airtime_flags"
run stats
expect_out '"wifi_airtime_flags: config 3 sur phy1, reel 2"' "airtime_flags RX seul signale"
teardown

setup
set_cfg wifi_aql default
set_cfg wifi_airtime_flags 0
run start
fake_aql phy0 2500 5000
fake_aql phy1 2500 5000
# Drapeaux a 0 : mac80211 laisse le fichier lisible mais vide.
: > "$T/wifi/phy0/airtime_flags"
: > "$T/wifi/phy1/airtime_flags"
run stats
expect_json "stats airtime_flags vide (0) : JSON valide"
expect_out '"problems":[]' "airtime_flags vide = 0, aucun ecart"
expect_out '"airtime_flags":0' "airtime_flags vide expose en 0"
teardown

setup
set_cfg wifi_aql default
set_cfg wifi_airtime_flags 1
run start
fake_aql phy0 2500 5000
fake_aql phy1 2500 5000
printf 'AIRTIME_TX\t(1)\n' > "$T/wifi/phy0/airtime_flags"
printf 'AIRTIME_TX (1) AIRTIME_RX (2)\n' > "$T/wifi/phy1/airtime_flags"
run stats
expect_json "stats airtime_flags TX seul : JSON valide"
expect_out '"airtime_flags":1' "airtime_flags TX seul expose en 1"
expect_out '"wifi_airtime_flags: config 1 sur phy1, reel 3"' "airtime_flags une ligne TX+RX decodable"
teardown

setup
set_cfg wifi_aql default
set_cfg wifi_airtime_flags 0
run start
fake_aql phy0 2500 5000
fake_aql phy1 2500 5000
printf 'AIRTIME_FOO (4)\n' > "$T/wifi/phy0/airtime_flags"
printf '' > "$T/wifi/phy1/airtime_flags"
run stats
expect_json "stats airtime_flags inconnu : JSON valide"
expect_out '"airtime_flags":null' "airtime_flags inconnu expose en null"
expect_out '"wifi_airtime_flags: config 0 sur phy0, reel absent"' "airtime_flags inconnu signale"
teardown

echo "[proprietaire du root : OWNER, refus et adoption]"
setup
run start
expect_rc 0 "start nominal pose le root"
[ -f "$T/qos.owner" ] && ok "OWNER ecrit par start" || ko "OWNER absent apres start"
grep -qx 'DEV=eth1' "$T/qos.owner" && grep -qx 'ROOT=cake_mq' "$T/qos.owner" && ok "OWNER nomme eth1/cake_mq" || ko "OWNER contenu : $(cat "$T/qos.owner" 2>/dev/null)"
[ "$(stat -c %a "$T/qos.owner")" = 600 ] && ok "OWNER en 600" || ko "OWNER permissions $(stat -c %a "$T/qos.owner" 2>/dev/null)"
: > "$T/tc.log"
run stop
expect_rc 0 "stop d un root a nous"
expect_tc "qdisc del dev eth1 root" "stop supprime le root a nous"
[ ! -e "$T/qos.owner" ] && ok "OWNER retire par stop" || ko "OWNER reste apres stop"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
run start
expect_rc 1 "start refuse un cake_mq etranger"
expect_out "remplacement refuse" "message remplacement refuse"
grep -q 'qdisc replace' "$T/tc.log" && ko "aucun replace sur root etranger" || ok "aucun replace sur root etranger"
[ "$(cat "$T/state.eth1")" = "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" ] && ok "root etranger intact" || ko "root etranger modifie"
teardown

setup
echo "qdisc mq 1: root" > "$T/state.eth1"
run start
expect_rc 0 "start remplace un root par defaut mq"
expect_tc "qdisc replace dev eth1 root cake_mq" "replace sur root mq"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
run stop
expect_rc 0 "stop sur cake_mq etranger : rc 0"
grep -q 'qdisc del' "$T/tc.log" && ko "stop ne supprime pas un cake_mq etranger" || ok "stop ne supprime pas un cake_mq etranger"
expect_out "non pose par qos-mt6000" "stop signale le proprietaire inconnu"
[ -s "$T/state.eth1" ] && ok "root etranger intact apres stop" || ko "root etranger supprime"
teardown

setup
run start
rm -f "$T/qos.owner"
: > "$T/tc.log"
run start
expect_rc 0 "start adopte via l empreinte STATE (root pose avant OWNER)"
[ -f "$T/qos.owner" ] && ok "OWNER reecrit par adoption" || ko "OWNER non recree"
grep -q 'qdisc replace' "$T/tc.log" && ko "adoption : replace non refait" || ok "adoption : replace non refait"
: > "$T/tc.log"
run stop
expect_rc 0 "stop apres adoption"
expect_tc "qdisc del dev eth1 root" "del apres adoption"
teardown

setup
run start
echo "qdisc cake 8001: root bandwidth unlimited" > "$T/state"
: > "$T/tc.log"
run stop
expect_rc 0 "stop sur root etranger apres le notre : rc 0"
grep -q 'qdisc del' "$T/tc.log" && ko "aucun del sur root etranger posterieur" || ok "aucun del sur root etranger posterieur"
[ -f "$T/qos.owner" ] && ok "OWNER conserve quand root etranger laisse en place" || ko "OWNER efface malgre root etranger"
teardown

setup
run start
set_cfg qdisc cake
: > "$T/tc.log"
run stop
expect_rc 0 "stop apres changement de qdisc dans l UCI"
expect_tc "qdisc del dev eth1 root" "l ancien root a nous est supprime malgre la config changee"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf '1' > "$T/wnd"
set_cfg qdisc cake-wnd
run stop
expect_rc 0 "stop cake-wnd sur root etranger"
[ "$(cat "$T/wnd")" = 1 ] && ok "wnd_clamp intact sur root etranger refuse" || ko "wnd_clamp modifie sur root etranger"
grep -q 'qdisc del' "$T/tc.log" && ko "aucun del sur root etranger" || ok "aucun del sur root etranger"
teardown

setup
for k in hfsc htb tbf; do
	echo "qdisc $k 8001: root" > "$T/state.eth1"
	: > "$T/tc.log"
	rm -f "$T/qos.owner" "$T/qos.state"
	run start
	expect_rc 1 "start refuse un root $k etranger"
	grep -v 'qdisc show' "$T/tc.log" | grep -q . && ko "refus $k : aucune commande tc sauf show" || ok "refus $k : aucune commande tc sauf show"
done
teardown

setup
run start
old_owner=$(cat "$T/qos.owner")
old_state=$(cat "$T/qos.state")
set_cfg bandwidth 900Mbit
: > "$T/tc.log"
TC_FAIL=1
export TC_FAIL
run start
unset TC_FAIL
expect_rc 1 "replace en echec apres un start reussi"
[ "$(cat "$T/qos.owner")" = "$old_owner" ] && ok "OWNER restaure apres echec de replace" || ko "OWNER perdu apres echec de replace"
[ "$(cat "$T/qos.state")" = "$old_state" ] && ok "STATE restaure apres echec de replace" || ko "STATE perdu apres echec de replace"
run stop
expect_rc 0 "stop apres echec de replace"
expect_tc "qdisc del dev eth1 root" "root toujours a nous supprime apres echec de replace"
teardown

setup
set_cfg qdisc cake-wnd
run start
expect_rc 0 "start cake-wnd"
grep -qx 'ROOT=cake_mq' "$T/qos.owner" && ok "OWNER ROOT=cake_mq pour cake-wnd" || ko "OWNER cake-wnd : $(cat "$T/qos.owner" 2>/dev/null)"
teardown

setup
printf 'qos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\n' > "$T/uci.conf"
run start
rm -f "$T/qos.owner"
set_cfg bandwidth 900Mbit
run start
expect_rc 0 "adoption STATE avec arguments changes"
grep -q '^LINE=qdisc cake_mq ' "$T/qos.owner" && ok "OWNER LINE mis a jour" || ko "OWNER LINE absent"
teardown

echo "[snapshot / undo : restauration ciblee]"
setup
printf 'qos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.tin_hold=8\nqosmark.global.enabled=1\nqosmark.base_230.name=PC .230 (base CS0)\nqosmark.base_230.protect=1\nqosmark.liste.vals=x\nqosmark.liste.vals=y\nfirewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\nfirewall.@defaults[0].flow_offloading_ctmark=1\nqdma-autorate.main.rate_mbps=2300\n' > "$T/uci.conf"
run snapshot
expect_rc 0 "snapshot reussit"
[ -f "$T/backup/qos-mt6000.uci" ] && ok "fichier qos-mt6000 sauvegarde" || ko "fichier qos-mt6000 absent"
[ -f "$T/backup/qosmark.uci" ] && ok "fichier qosmark sauvegarde" || ko "fichier qosmark absent"
[ "$(stat -c %a "$T/backup/qos-mt6000.uci")" = 600 ] && ok "snapshot en 600" || ko "snapshot permissions $(stat -c %a "$T/backup/qos-mt6000.uci" 2>/dev/null)"
grep -q '^flow_offloading_ctmark=1$' "$T/backup/firewall.keys" && ok "cles firewall sauvegardees" || ko "cles firewall absentes"
grep -q 'qdisc ' "$T/tc.log" && ko "snapshot ne touche pas tc" || ok "snapshot ne touche pas tc"
printf 'qos-mt6000.global.enabled=0\nqos-mt6000.global.qdisc=hfsc\nqos-mt6000.global.newopt=x\nqosmark.global.enabled=1\nqosmark.newrule=rule\nqosmark.newrule.enabled=1\nqosmark.liste.vals=z\nfirewall.@defaults[0].flow_offloading=0\nqdma-autorate.main.rate_mbps=2300\n' > "$T/uci.conf"
set_uci 'firewall.@defaults[0].flow_offloading_ctmark' '0'
set_uci 'firewall.@defaults[0].flow_offloading_dscp0' '1'
: > "$T/tc.log"
run undo
expect_rc 0 "undo reussit"
grep -qx 'qos-mt6000.global.enabled=1' "$T/uci.conf" && ok "option modifiee restauree" || ko "enabled non restaure"
grep -qx 'qos-mt6000.global.qdisc=cake_mq' "$T/uci.conf" && ok "qdisc restaure" || ko "qdisc non restaure"
grep -qx 'qos-mt6000.global.tin_hold=8' "$T/uci.conf" && ok "option supprimee restauree" || ko "tin_hold non restaure"
grep -q 'qos-mt6000.global.newopt=' "$T/uci.conf" && ko "option ajoutee non retiree" || ok "option ajoutee retiree par undo"
grep -qx 'qosmark.base_230.protect=1' "$T/uci.conf" && ok "qosmark restaure" || ko "qosmark non restaure"
grep -q '^qosmark.base_230=' "$T/uci.conf" && ok "section qosmark supprimee recreee" || ko "section qosmark non recreee"
grep -qxF 'qosmark.base_230.name=PC .230 (base CS0)' "$T/uci.conf" && ok "nom qosmark avec espaces/points restaure" || ko "nom qosmark non restaure"
grep -q '^qosmark.newrule' "$T/uci.conf" && ko "section ajoutee non retiree" || ok "section ajoutee retiree par undo"
[ "$(grep -c '^qosmark.liste.vals=' "$T/uci.conf")" = 2 ] && ok "option liste restauree (2 valeurs)" || ko "option liste non restauree ($(grep -c '^qosmark.liste.vals=' "$T/uci.conf") valeurs)"
grep -qxF 'firewall.@defaults[0].flow_offloading=1' "$T/uci.conf" && ok "gate restore" || ko "gate non restaure"
grep -qxF 'firewall.@defaults[0].flow_offloading_ctmark=1' "$T/uci.conf" && ok "ctmark restaure" || ko "ctmark non restaure"
grep -qF 'firewall.@defaults[0].flow_offloading_dscp0=' "$T/uci.conf" && ko "cle firewall ajoutee non retiree" || ok "cle firewall ajoutee retiree"
grep -qx 'qdma-autorate.main.rate_mbps=2300' "$T/uci.conf" && ok "config hors liste intacte" || ko "qdma-autorate touche"
grep -q 'qdisc ' "$T/tc.log" && ko "undo ne touche pas tc" || ok "undo ne touche pas tc"
teardown

setup
run undo
expect_rc 1 "undo sans sauvegarde echoue"
expect_out "aucune sauvegarde" "undo signale l absence de sauvegarde"
teardown

setup
mkdir -p "$T/backup"
: > "$T/backup/qos-mt6000.uci"
printf 'qos-mt6000.global.enabled=1\n' > "$T/uci.conf"
run undo
expect_rc 1 "undo refuse une sauvegarde vide"
grep -qx 'qos-mt6000.global.enabled=1' "$T/uci.conf" && ok "configuration intacte apres undo refuse" || ko "configuration modifiee par undo vide"
teardown

echo "[reglages systeme : system / system-status]"
setup
run system
expect_rc 0 "system avec les defauts"
[ "$(cat "$T/hash")" = "3 6" ] && ok "hash RSS MTK applique (3/6)" || ko "hash RSS : $(cat "$T/hash")"
for d in eth0 eth1 phy0-ap0 phy1-ap0; do
	[ "$(cat "$T/sys/$d/queues/rx-0/rps_cpus")" = 0 ] && ok "rps_cpus=0 sur $d" || ko "rps_cpus sur $d : $(cat "$T/sys/$d/queues/rx-0/rps_cpus")"
done
for p in 119:2 120:4 121:4 122:8 123:8 128:1 137:6; do
	irq=${p%%:*}; m=${p#*:}
	[ "$(cat "$T/irq/$irq/smp_affinity")" = "$m" ] && ok "irq $irq -> $m" || ko "irq $irq : $(cat "$T/irq/$irq/smp_affinity")"
done
expect_out "reglages systeme appliques" "system journalise le succes"
grep -q -- '-p -c 0 101' "$T/taskset.log" && ok "napi/phy0-0 pid 101 -> CPU0" || ko "taskset 101 absent"
grep -q -- '-p -c 2 102' "$T/taskset.log" && ok "napi/phy0-0 pid 102 -> CPU2" || ko "taskset 102 absent"
grep -q -- '-p -c 3 103' "$T/taskset.log" && ok "napi/phy0-0 pid 103 -> CPU3" || ko "taskset 103 absent"
grep -q -- '-p -c 0-3 201' "$T/taskset.log" && ok "napi/mtk_eth-0 -> 0-3" || ko "taskset 201 absent"
grep -q -- '-p -c 1 301' "$T/taskset.log" && ok "mt76-tx -> CPU1" || ko "taskset 301 absent"
grep -q ' 302' "$T/taskset.log" && ko "taskset touche un kworker" || ok "taskset ne touche pas les autres threads"
[ "$(cat "$T/sys/ifb4eth1/queues/tx-0/xps_cpus")" = 1 ] && [ "$(cat "$T/sys/ifb4eth1/queues/tx-3/xps_cpus")" = 8 ] && ok "XPS ifb4eth1 cyclique 1,2,4,8" || ko "XPS ifb4eth1"
grep -q 'queue_mapping 12' "$T/filter.eth1.egress" && ok "filtre egress queue_mapping 12 pose" || ko "filtre egress qm 12 absent"
grep -qE 'qdisc (replace|del)' "$T/tc.log" && ko "system ne touche pas au root qdisc" || ok "system ne touche pas au root qdisc"
: > "$T/tc.log"
run system
expect_rc 0 "system idempotent (2e passe)"
grep -qE 'filter (add|del)' "$T/tc.log" && ko "2e passe ne redefait pas le filtre egress" || ok "2e passe ne redefait pas le filtre egress"
teardown

setup
printf 'filter protocol ip pref 1 u32 chain 0\nfilter protocol all pref 100 matchall chain 0\n  action order 1: skbedit  queue_mapping 12 pipe\n' > "$T/filter.eth1.egress"
set_cfg sys_egress_qm 9
run system
expect_rc 0 "system change egress_qm 12 -> 9"
grep -q 'pref 1 u32' "$T/filter.eth1.egress" && ok "filtre pref 1 (ECN) conserve" || ko "filtre pref 1 efface"
grep -q 'queue_mapping 9' "$T/filter.eth1.egress" && ok "filtre remplace par queue_mapping 9" || ko "filtre qm 9 absent"
teardown

setup
rm -f "$T/hash"
run system
expect_rc 1 "system echoue si hash RSS absent"
expect_out "hash RSS non applique" "echec hash RSS journalise"
run system-check
expect_rc 0 "system-check valide les reglages"
grep -q 'queue_mapping 12' "$T/out" && ok "system-check affiche le filtre egress" || ko "system-check sans filtre"
teardown

setup
set_cfg sys_rss_hash '8 8'
run system-check
expect_rc 1 "system-check refuse une valeur invalide"
teardown

setup
set_cfg sys_ifb_xps 1
set_cfg sys_rss_hash '0 7'
set_cfg sys_irq_affinity '119:1'
set_cfg sys_napi_phy0 '1,2'
set_cfg sys_napi_mtketh '0,1'
set_cfg sys_mt76_tx_cpu 3
set_cfg sys_egress_qm 9
run system
expect_rc 0 "system avec valeurs personnalisees"
[ "$(cat "$T/hash")" = "0 7" ] && ok "hash RSS 0/7 applique" || ko "hash RSS personnalise"
[ "$(cat "$T/sys/ifb4eth1/queues/tx-0/xps_cpus")" = 1 ] && [ "$(cat "$T/sys/ifb4eth1/queues/tx-1/xps_cpus")" = 1 ] && ok "XPS une seule valeur sur toutes les files" || ko "XPS personnalise"
[ "$(cat "$T/irq/119/smp_affinity")" = 1 ] && ok "irq 119 -> 1" || ko "irq 119"
grep -q -- '-p -c 1 101' "$T/taskset.log" && grep -q -- '-p -c 2 102' "$T/taskset.log" && ok "napi/phy0-0 alterne 1,2" || ko "napi/phy0-0 personnalise"
grep -q -- '-p -c 0,1 201' "$T/taskset.log" && ok "napi/mtk_eth-0 -> 0,1" || ko "napi/mtk_eth-0 personnalise"
grep -q -- '-p -c 3 301' "$T/taskset.log" && ok "mt76-tx -> CPU3" || ko "mt76-tx personnalise"
grep -q 'queue_mapping 9' "$T/filter.eth1.egress" && ok "filtre egress queue_mapping 9" || ko "filtre egress qm 9 absent"
teardown

setup
printf 'filter protocol all pref 100 matchall chain 0\n  action order 1: skbedit  queue_mapping 12 pipe\n' > "$T/filter.eth1.egress"
set_cfg sys_egress_qm 0
run system
expect_rc 0 "system avec egress_qm=0"
[ -f "$T/filter.eth1.egress" ] && ko "filtre egress non retire quand 0" || ok "filtre egress retire quand 0"
teardown

setup
echo "qdisc cake_mq 8001: root" > "$T/state.eth1"
set_cfg sys_rss_hash '8 8'
run system
expect_rc 1 "system refuse sys_rss_hash invalide"
[ "$(cat "$T/hash")" = "ipv4=7 ipv6=7" ] && ok "hash inchange apres refus" || ko "hash modifie malgre refus"
set_cfg sys_rss_hash '3 6'
set_cfg sys_egress_qm 7
run system
expect_rc 1 "system refuse sys_egress_qm hors 0/8-15"
set_cfg sys_egress_qm 9
set_cfg sys_napi_phy0 '0,4'
run system
expect_rc 1 "system refuse sys_napi_phy0 hors 0-3"
set_cfg sys_napi_phy0 '0,2'
set_cfg sys_ifb_xps '1,ff'
run system
expect_rc 1 "system refuse sys_ifb_xps > f"
set_cfg sys_ifb_xps '1,2'
set_cfg sys_irq_affinity '119:zz'
run system
expect_rc 1 "system refuse sys_irq_affinity non hex"
teardown

setup
run system-status
expect_rc 0 "system-status reussit"
expect_out "rss_hash=ipv4=7 ipv6=7" "system-status lit le hash RSS"
expect_out "rps.eth1=f" "system-status lit rps eth1"
expect_out "irq.119=f" "system-status lit irq 119"
expect_out "cpus=0-3" "system-status lit les threads NAPI"
expect_out "ifb_queues=4" "system-status lit le nombre de files ifb"
grep -q 'qdisc replace\|qdisc del' "$T/tc.log" && ko "system-status ne modifie pas tc" || ok "system-status ne modifie pas tc"
[ "$(cat "$T/hash")" = "ipv4=7 ipv6=7" ] && ok "system-status ne modifie pas le hash" || ko "system-status a ecrit le hash"
teardown

echo "[portage QoS-Ex : ownership_guard + owner-status + snapshot-status]"
setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
set_cfg ownership_guard 0
run start
expect_rc 0 "ownership_guard=0 remplace un root etranger"
expect_tc "qdisc replace dev eth1 root cake_mq" "replace autorise avec guard=0"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
set_cfg ownership_guard 0
: > "$T/tc.log"
run stop
expect_rc 0 "ownership_guard=0 : stop supprime un cake_mq du meme kind"
expect_tc "qdisc del dev eth1 root" "del avec guard=0"
teardown

setup
set_cfg ownership_guard 2
run check
expect_rc 1 "ownership_guard hors 0/1 refuse"
expect_out "ownership_guard invalide" "message ownership_guard invalide"
teardown

setup
run owner-status
expect_rc 0 "owner-status sans root"
expect_out "ownership_guard=1" "owner-status affiche la garde"
expect_out "state=none" "owner-status : aucun root -> none"
teardown

setup
echo "qdisc cake_mq 8001: root" > "$T/state.eth1"
run owner-status
expect_out "state=etranger" "owner-status : cake_mq non estampille -> etranger"
teardown

setup
echo "qdisc mq 1: root" > "$T/state.eth1"
run owner-status
expect_out "state=defaut" "owner-status : root par defaut -> defaut"
teardown

setup
run start
run owner-status
expect_rc 0 "owner-status apres start"
expect_out "state=nous" "owner-status : root a nous -> nous"
expect_out "owner_file=present" "owner-status voit OWNER"
expect_out "ROOT=cake_mq" "owner-status montre le kind du marqueur"
teardown

setup
run snapshot-status
expect_out "date=absent" "snapshot-status sans sauvegarde"
teardown

setup
printf 'qos-mt6000.global.enabled=1\nqosmark.global.enabled=1\nfirewall.@defaults[0].flow_offloading=1\n' > "$T/uci.conf"
run snapshot
run snapshot-status
expect_rc 0 "snapshot-status apres snapshot"
expect_out "date=" "snapshot-status affiche la date"
expect_out "qos-mt6000: 1 sections, 1 options" "snapshot-status compte qos-mt6000"
expect_out "qosmark: 1 sections, 1 options" "snapshot-status compte qosmark"
expect_out "firewall.flow_offloading*: 1 cles renseignees" "snapshot-status compte firewall"
teardown

setup
set_cfg ownership_strict 0
set_cfg ownership_protected_kinds hfsc
echo "qdisc hfsc 8001: root" > "$T/state.eth1"
run start
expect_rc 1 "kinds proteges personnalises : hfsc refuse"
echo "qdisc cake_mq 8001: root" > "$T/state.eth1"
: > "$T/tc.log"
run start
expect_rc 0 "strict=0 : kind hors liste protegee remplacable"
expect_tc "qdisc replace dev eth1 root cake_mq" "replace cake_mq hors liste avec strict=0"
teardown

setup
set_cfg ownership_protected_kinds 'cake cake;rm'
run check
expect_rc 1 "liste de kinds invalide refusee"
expect_out "liste de kinds invalide" "message liste invalide"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit" > "$T/state.eth1"
run owner-adopt
expect_rc 0 "owner-adopt sur root cake_mq"
grep -qx 'DEV=eth1' "$T/qos.owner" && grep -qx 'ROOT=cake_mq' "$T/qos.owner" && ok "owner-adopt ecrit DEV/ROOT" || ko "OWNER apres owner-adopt"
grep -q '^LINE=qdisc cake_mq ' "$T/qos.owner" && ok "owner-adopt ecrit LINE" || ko "LINE absent"
run owner-status
expect_out "state=nous" "owner-status : nous apres owner-adopt"
expect_out "ownership_protected_kinds=cake cake_mq hfsc htb" "owner-status affiche la liste protegee"
teardown

setup
run start
: > "$T/tc.log"
run owner-clear
expect_rc 0 "owner-clear reussit"
[ ! -e "$T/qos.owner" ] && [ ! -e "$T/qos.state" ] && ok "owner-clear retire OWNER et STATE" || ko "marqueurs restants"
grep -q 'qdisc del' "$T/tc.log" && ko "owner-clear ne touche pas au qdisc" || ok "owner-clear ne touche pas au qdisc"
run owner-status
expect_out "state=etranger" "owner-status : etranger apres clear"
teardown

setup
run start
echo "qdisc cake_mq 8001: root bandwidth 999Mbit" > "$T/state"
run owner-status
expect_out "state=etranger" "OWNER LINE differente : root du meme kind vu etranger"
: > "$T/tc.log"
run stop
grep -q 'qdisc del' "$T/tc.log" && ko "stop ne supprime pas un root du meme kind avec LINE differente" || ok "stop ne supprime pas un root du meme kind avec LINE differente"
[ -f "$T/qos.owner" ] && ok "OWNER conserve quand root etranger" || ko "OWNER efface"
teardown

setup
set_cfg ownership_default_kinds 'mq tbf'
set_cfg ownership_strict 0
echo "qdisc tbf 8001: root" > "$T/state.eth1"
run start
expect_rc 0 "ownership_default_kinds personnalise : tbf libre"
expect_tc "qdisc replace dev eth1 root cake_mq" "tbf remplace avec default_kinds personnalise"
teardown

setup
printf 'qos-mt6000.global.ownership_protected_kinds=cake\nqos-mt6000.global.ownership_protected_kinds=hfsc\n' > "$T/uci.conf"
echo "qdisc hfsc 8001: root" > "$T/state.eth1"
run start
expect_rc 1 "liste UCI multi-lignes : hfsc protege reconnu"
run owner-status
expect_out "ownership_protected_kinds=cake" "owner-status liste multi-lignes"
teardown

setup
set_cfg ownership_protected_kinds 'cake hfsc'
set_cfg ownership_default_kinds 'mq cake'
run check
expect_rc 1 "kind present dans les deux listes refuse"
expect_out "kind 'cake' present dans ownership_protected_kinds" "message intersection des listes"
teardown

setup
run owner-adopt
expect_rc 1 "owner-adopt sans root echoue"
expect_out "aucun qdisc racine" "owner-adopt signale l absence de root"
teardown

setup
echo "qdisc mq 1: root" > "$T/state.eth1"
run owner-adopt
expect_rc 1 "owner-adopt refuse un kind par defaut noyau"
expect_out "non adoptable" "owner-adopt signale le kind par defaut"
teardown

setup
echo "qdisc cake_mq 8001: root" > "$T/state.eth1"
run start
expect_rc 1 "start refuse un root etranger"
[ ! -e "$T/qos.owner" ] && ok "refus start : aucun OWNER cree" || ko "OWNER cree malgre le refus"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf 'firewall.@defaults[0].bridge_flow_offloading=1\nfirewall.@defaults[0].bridge_flow_offloading_hw=1\n' >> "$T/uci.conf"
run stats
expect_out "bridge_flow_offloading_hw: 1 (offload materiel bridge) alors que SFO attendu" "stats signale l offload materiel bridge"
teardown

setup
echo "qdisc cake_mq 8001: root bandwidth 850Mbit diffserv4" > "$T/state.eth1"
printf 'firewall.@defaults[0].bridge_flow_offloading=1\nfirewall.@defaults[0].bridge_flow_offloading_hw=0\n' >> "$T/uci.conf"
run stats
expect_out '"problems":[]' "stats : bridge SFO (1/0) aucun probleme"
teardown

echo "[usage]"
setup
run bogus
expect_rc 1 "commande inconnue : usage et rc 1"
teardown

echo
echo "$PASS reussis, $FAIL en echec ($SH)"
[ "$FAIL" = 0 ]
