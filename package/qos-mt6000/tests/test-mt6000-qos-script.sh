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
	cat > "$T/bin/nft" <<'X'
#!/bin/sh
if [ "$1" = "list" ] && [ "$2" = "flowtables" ]; then
	[ -f "$QOS_T/flowtables" ] && cat "$QOS_T/flowtables"
	exit 0
fi
exit 0
X
	cat > "$T/bin/fw4" <<'X'
#!/bin/sh
echo "$*" >> "$QOS_T/fw4.log"
if [ -n "$FW4_FAIL" ]; then
	echo "fw4: simulated failure" >&2
	exit 1
fi
hw=$(awk -F= '$1 == "firewall.@defaults[0].flow_offloading_hw" { sub(/^[^=]*=/, ""); print; exit }' "$QOS_T/uci.conf")
if [ "$hw" = 1 ]; then
	printf 'table inet fw4 {\n\tflowtable ft {\n\t\tflags offload\n\t}\n}\n' > "$QOS_T/flowtables"
else
	printf 'table inet fw4 {\n\tflowtable ft {\n\t\thook ingress priority filter\n\t}\n}\n' > "$QOS_T/flowtables"
fi
exit 0
X
	printf '#!/bin/sh\nexit 0\n' > "$T/bin/taskset"
	chmod +x "$T/bin/"*
	export QOS_T="$T" QOS_TC="$T/bin/tc" QOS_IP="$T/bin/ip" QOS_UCI="$T/bin/uci" QOS_SYSNET="$T/sys" \
		QOS_DEBUGFS="$T/dbg" QOS_WND_PARAM="$T/wnd" QOS_MTK_DIM_PARAM="$T/dim" \
		QOS_RX_DIM_PARAM="$T/rx_dim" QOS_SC_PARAM_DIR="$T/sc" QOS_QDMA_PARAM="$T/qdma" \
		QOS_PROC_MODULES="$T/modules" QOS_NFT="$T/bin/nft" \
		QOS_PPE_XDP_PARAM="$T/ppe_wifi_xdp" QOS_FW4="$T/bin/fw4" \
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

echo "[poc status/on/off]"
setup
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\n' > "$T/uci.conf"
printf 'N\n' > "$T/ppe_wifi_xdp"
printf 'table inet fw4 {\n\tflowtable ft {\n\t\thook ingress priority filter\n\t}\n}\n' > "$T/flowtables"
run poc status
expect_rc 0 "poc status inactif reussit"
expect_out "active=0" "poc status inactif : active=0"
expect_out "state=inactive" "poc status inactif : state=inactive"
expect_out "flowtable=software" "poc status lit le flowtable software"
[ ! -e "$T/lock" ] && ok "poc status ne prend pas le verrou" || ko "poc status a pris le verrou"
run poc on
expect_rc 0 "poc on reussit"
expect_out "active=1" "poc on affiche active=1"
expect_out "state=active" "poc on affiche state=active"
[ "$(cat "$T/ppe_wifi_xdp")" = 1 ] && ok "ppe_wifi_xdp ecrit a 1" || ko "ppe_wifi_xdp non ecrit"
grep -qxF 'firewall.@defaults[0].flow_offloading_hw=1' "$T/uci.conf" && ok "flow_offloading_hw=1 en UCI" || ko "flow_offloading_hw non mis a 1"
grep -q '^reload$' "$T/fw4.log" && ok "fw4 reload appele" || ko "fw4 reload absent"
grep -q 'flags offload' "$T/flowtables" && ok "flowtable porte flags offload" || ko "flowtable sans flags offload"
: > "$T/fw4.log"
run poc on
expect_rc 0 "poc on idempotent"
expect_out "deja actif" "poc on signale deja actif"
[ ! -s "$T/fw4.log" ] && ok "poc on deja actif ne recharge pas fw4" || ko "fw4 recharge inutilement"
run poc off
expect_rc 0 "poc off reussit"
expect_out "active=0" "poc off affiche active=0"
[ "$(cat "$T/ppe_wifi_xdp")" = 0 ] && ok "ppe_wifi_xdp ecrit a 0" || ko "ppe_wifi_xdp non remis a 0"
grep -qxF 'firewall.@defaults[0].flow_offloading_hw=0' "$T/uci.conf" && ok "flow_offloading_hw=0 en UCI" || ko "flow_offloading_hw non remis a 0"
grep -q '^reload$' "$T/fw4.log" && ok "fw4 reload appele au off" || ko "fw4 reload absent au off"
grep -q 'flags offload' "$T/flowtables" && ko "flowtable porte encore flags offload" || ok "flowtable revenu sans flags offload"
run poc status
expect_out "state=inactive" "poc off revient a state=inactive"
teardown

echo "[poc refus]"
setup
printf 'firewall.@defaults[0].flow_offloading=0\nfirewall.@defaults[0].flow_offloading_hw=0\n' > "$T/uci.conf"
printf 'N\n' > "$T/ppe_wifi_xdp"
run poc on
expect_rc 1 "poc on refuse flow_offloading=0"
expect_out "refuse" "message refus flow_offloading"
[ "$(cat "$T/ppe_wifi_xdp")" = N ] && ok "parametre intact apres refus" || ko "parametre modifie malgre refus"
[ ! -s "$T/fw4.log" ] && ok "aucun fw4 reload apres refus" || ko "fw4 appele malgre refus"
teardown

echo "[poc parametre absent]"
setup
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\n' > "$T/uci.conf"
rm -f "$T/ppe_wifi_xdp"
run poc on
expect_rc 1 "poc on refuse sans parametre module"
expect_out "absent" "message parametre absent"
grep -qxF 'firewall.@defaults[0].flow_offloading_hw=0' "$T/uci.conf" && ok "UCI non modifie" || ko "UCI modifie"
[ ! -s "$T/fw4.log" ] && ok "aucun fw4 reload sans parametre" || ko "fw4 appele sans parametre"
teardown

echo "[poc rollback si fw4 reload echoue]"
setup
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\n' > "$T/uci.conf"
printf 'N\n' > "$T/ppe_wifi_xdp"
export FW4_FAIL=1
run poc on
unset FW4_FAIL
expect_rc 1 "poc on echoue si fw4 reload echoue"
expect_out "fw4 reload en echec" "message echec fw4"
grep -qxF 'firewall.@defaults[0].flow_offloading_hw=0' "$T/uci.conf" && ok "UCI restaure a 0 apres echec" || ko "UCI non restaure"
[ "$(cat "$T/ppe_wifi_xdp")" = N ] && ok "parametre non active apres echec" || ko "parametre active malgre echec"
teardown

echo "[poc off depuis etat incoherent (param Y, SFO)]"
setup
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\n' > "$T/uci.conf"
printf 'Y\n' > "$T/ppe_wifi_xdp"
printf 'table inet fw4 {\n\tflowtable ft {\n\t\thook ingress priority filter\n\t}\n}\n' > "$T/flowtables"
run poc status
expect_out "state=inconsistent" "status signale l etat incoherent"
run poc off
expect_rc 0 "poc off nettoie l etat incoherent"
[ "$(cat "$T/ppe_wifi_xdp")" = 0 ] && ok "parametre remis a 0" || ko "parametre non remis a 0"
run poc status
expect_out "state=inactive" "retour a inactif"
teardown

echo "[poc on depuis incoherent (param N, HFO deja pose)]"
setup
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=1\n' > "$T/uci.conf"
printf 'N\n' > "$T/ppe_wifi_xdp"
printf 'table inet fw4 {\n\tflowtable ft {\n\t\tflags offload\n\t}\n}\n' > "$T/flowtables"
run poc status
expect_out "state=inconsistent" "status signale param N + HFO"
run poc on
expect_rc 0 "poc on complete l etat HFO sans recharger"
expect_out "state=active" "poc on aboutit a active"
[ "$(cat "$T/ppe_wifi_xdp")" = 1 ] && ok "parametre ecrit a 1" || ko "parametre non ecrit"
[ ! -s "$T/fw4.log" ] && ok "aucun fw4 reload inutile" || ko "fw4 recharge sans changement UCI"
teardown

echo "[poc rollback si ecriture du parametre echoue]"
setup
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\n' > "$T/uci.conf"
printf 'N\n' > "$T/ppe_wifi_xdp"
printf 'table inet fw4 {\n\tflowtable ft {\n\t\thook ingress priority filter\n\t}\n}\n' > "$T/flowtables"
mkdir -p "$T/ppe_dir"
export QOS_PPE_XDP_PARAM="$T/ppe_dir"
run poc on
export QOS_PPE_XDP_PARAM="$T/ppe_wifi_xdp"
expect_rc 1 "poc on echoue si le parametre n est pas inscriptible"
expect_out "en echec" "message echec parametre"
grep -qxF 'firewall.@defaults[0].flow_offloading_hw=0' "$T/uci.conf" && ok "UCI restaure a 0 apres echec parametre" || ko "UCI non restaure"
[ "$(grep -c '^reload$' "$T/fw4.log")" = 2 ] && ok "deux fw4 reload (pose puis rollback)" || ko "reloads inattendus"
grep -q 'flags offload' "$T/flowtables" && ko "flowtable reste en offload" || ok "flowtable revenu en logiciel"
teardown

echo "[poc off deja SFO sans option UCI]"
setup
printf 'firewall.@defaults[0].flow_offloading=1\n' > "$T/uci.conf"
printf 'N\n' > "$T/ppe_wifi_xdp"
printf 'table inet fw4 {\n\tflowtable ft {\n\t\thook ingress priority filter\n\t}\n}\n' > "$T/flowtables"
run poc off
expect_rc 0 "poc off deja SFO reussit"
expect_out "state=inactive" "reste inactif"
[ ! -s "$T/fw4.log" ] && ok "aucun fw4 reload ni flush inutile" || ko "fw4 recharge inutilement"
grep -q 'flow_offloading_hw' "$T/uci.conf" && ko "option hw ecrite sans necessite" || ok "option hw non ajoutee"
teardown

echo "[poc status parametre absent / usage]"
setup
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\n' > "$T/uci.conf"
rm -f "$T/ppe_wifi_xdp"
run poc status
expect_rc 0 "poc status sans parametre reussit"
expect_out "ppe_wifi_xdp=absent" "status signale le parametre absent"
expect_out "state=inactive" "status reste inactif"
run poc
expect_rc 1 "poc sans sous-commande refuse"
run poc foo
expect_rc 1 "poc sous-commande inconnue refusee"
run poc status
teardown

echo "[poc permanent : start/reload realigne le parametre sur l UCI HFO]"
setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_mq\nfirewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=1\n' > "$T/uci.conf"
printf 'N\n' > "$T/ppe_wifi_xdp"
printf 'table inet fw4 {\n\tflowtable ft {\n\t\tflags offload\n\t}\n}\n' > "$T/flowtables"
run start
expect_rc 0 "start avec HFO UCI reussit"
[ "$(cat "$T/ppe_wifi_xdp")" = 1 ] && ok "start arme ppe_wifi_xdp=1 apres reboot (HFO persiste)" || ko "ppe_wifi_xdp non rearme au start"
run poc status
expect_out "state=active" "poc status actif apres start HFO"
run start
expect_out "qdisc inchange" "deuxieme start idempotent"
[ "$(cat "$T/ppe_wifi_xdp")" = 1 ] && ok "parametre reste a 1" || ko "parametre modifie"
printf 'N\n' > "$T/ppe_wifi_xdp"
run reload
expect_rc 0 "reload avec HFO UCI reussit"
[ "$(cat "$T/ppe_wifi_xdp")" = 1 ] && ok "reload arme ppe_wifi_xdp=1" || ko "ppe_wifi_xdp non rearme au reload"
teardown

setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_mq\nfirewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=0\n' > "$T/uci.conf"
printf 'Y\n' > "$T/ppe_wifi_xdp"
run start
expect_rc 0 "start en SFO reussit"
[ "$(cat "$T/ppe_wifi_xdp")" = 0 ] && ok "start remet ppe_wifi_xdp=0 quand HFO est desactive" || ko "ppe_wifi_xdp non remis a 0"
teardown

setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_mq\nfirewall.@defaults[0].flow_offloading=1\n' > "$T/uci.conf"
printf 'Y\n' > "$T/ppe_wifi_xdp"
run start
expect_rc 0 "start avec flow_offloading_hw absent reussit"
[ "$(cat "$T/ppe_wifi_xdp")" = 0 ] && ok "hw absent (SFO) remet le parametre a 0" || ko "parametre non remis a 0"
teardown

setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_mq\nfirewall.@defaults[0].flow_offloading=0\nfirewall.@defaults[0].flow_offloading_hw=1\n' > "$T/uci.conf"
printf 'Y\n' > "$T/ppe_wifi_xdp"
run start
expect_rc 0 "start avec flow_offloading=0 reussit"
[ "$(cat "$T/ppe_wifi_xdp")" = 0 ] && ok "flow_offloading=0 remet le parametre a 0" || ko "parametre non remis a 0"
teardown

setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=0\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_mq\nfirewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=1\n' > "$T/uci.conf"
printf 'N\n' > "$T/ppe_wifi_xdp"
run start
expect_rc 0 "start enabled=0 reussit"
[ "$(cat "$T/ppe_wifi_xdp")" = 1 ] && ok "enabled=0 aligne quand meme le parametre" || ko "parametre non aligne avec enabled=0"
teardown

setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_mq\nfirewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=1\n' > "$T/uci.conf"
mkdir -p "$T/ppe_dir"
export QOS_PPE_XDP_PARAM="$T/ppe_dir"
run start
export QOS_PPE_XDP_PARAM="$T/ppe_wifi_xdp"
expect_rc 0 "start reussit meme si le parametre n est pas inscriptible"
expect_out "en echec" "echec d ecriture du parametre journalise"
grep -q "qdisc replace dev eth1" "$T/tc.log" && ok "qdisc pose malgre l echec parametre" || ko "qdisc non pose"
teardown

setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nqos-mt6000.global.queue_setup_script=cake_mq\nfirewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=1\n' > "$T/uci.conf"
run start
expect_rc 0 "start sans parametre module reussit"
[ ! -e "$T/ppe_wifi_xdp" ] && ok "parametre absent ignore (noyau sans PoC)" || ko "parametre cree"
teardown

echo "[poc-boot : service precoce S18]"
setup
printf 'firewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=1\n' > "$T/uci.conf"
printf 'N\n' > "$T/ppe_wifi_xdp"
run poc-boot
expect_rc 0 "poc-boot HFO reussit"
[ "$(cat "$T/ppe_wifi_xdp")" = 1 ] && ok "poc-boot arme le parametre" || ko "poc-boot n a pas arme"
printf 'Y\n' > "$T/ppe_wifi_xdp"
run poc-boot
expect_rc 0 "poc-boot deja aligne reussit"
[ -z "$OUT" ] && ok "poc-boot deja aligne silencieux (aucune ecriture)" || ko "poc-boot a ecrit/logue"
printf 'firewall.@defaults[0].flow_offloading_hw=0\n' > "$T/uci.conf"
run poc-boot
expect_rc 0 "poc-boot SFO reussit"
[ "$(cat "$T/ppe_wifi_xdp")" = 0 ] && ok "poc-boot desarme en SFO" || ko "poc-boot n a pas desarme"
rm -f "$T/ppe_wifi_xdp"
run poc-boot
expect_rc 0 "poc-boot sans parametre module reussit"
[ ! -e "$T/ppe_wifi_xdp" ] && ok "poc-boot ignore un noyau sans PoC" || ko "parametre cree"
teardown

echo "[stats signale l etat PoC incoherent]"
setup
printf 'qos-mt6000.global.device=eth1\nqos-mt6000.global.enabled=1\nqos-mt6000.global.qdisc=cake_mq\nfirewall.@defaults[0].flow_offloading=1\nfirewall.@defaults[0].flow_offloading_hw=1\n' > "$T/uci.conf"
printf 'N\n' > "$T/ppe_wifi_xdp"
printf 'table inet fw4 {\n\tflowtable ft {\n\t\tflags offload\n\t}\n}\n' > "$T/flowtables"
run stats
expect_rc 0 "stats reussit avec PoC incoherent"
expect_out "PoC PPE Wi-Fi XDP: etat incoherent" "stats ajoute un problem PoC"
teardown

echo
echo "$PASS reussis, $FAIL en echec ($SH)"
[ "$FAIL" = 0 ]
