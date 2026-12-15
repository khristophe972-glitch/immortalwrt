#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# Tests de qosmark.sh avec de faux uci et nft : rien n'est applique au
# systeme. Usage : sh tests/test-qosmark.sh [chemin/du/shell]
# (par defaut sh ; essayer aussi "busybox ash" et "dash").

SH=${1:-sh}
HERE=$(cd "$(dirname "$0")" && pwd)
SCRIPT=$HERE/../files/usr/lib/qosmark/qosmark.sh
BASECONF=$HERE/../files/etc/config/qosmark
PASS=0
FAIL=0

setup() {
	T=$(mktemp -d)
	mkdir -p "$T/bin"
	: > "$T/nft.log"
	: > "$T/nft.batch"
	cp "$BASECONF" "$T/uci.conf"
	cat > "$T/bin/uci" <<'X'
#!/bin/sh
# mini-uci : get et show sur un fichier /etc/config, pour les tests.
[ -n "$UCI_FAIL" ] && exit 1
CONF=$QOSMARK_T/uci.conf
[ "$1" = "-q" ] && shift
cmd=$1
arg=$2
awk -v cmd="$cmd" -v arg="$arg" '
function strip(v) {
	if (v ~ /^'.*'$/ || v ~ /^".*"$/)
		return substr(v, 2, length(v) - 2)
	return v
}
BEGIN { nsec = 0 }
/^[ \t]*config[ \t]/ {
	line = $0
	sub(/^[ \t]*config[ \t]+/, "", line)
	type = line; sub(/[ \t].*$/, "", type)
	name = line; sub(/^[^ \t]+[ \t]*/, "", name)
	name = strip(name)
	if (name == "") { name = "@" type "[" anon[type]++ "]" }
	cur = name
	nsec++
	secorder[nsec] = cur
	sectype[cur] = type
	next
}
/^[ \t]*option[ \t]/ {
	line = $0
	sub(/^[ \t]*option[ \t]+/, "", line)
	key = line; sub(/[ \t].*$/, "", key)
	val = line; sub(/^[^ \t]+[ \t]+/, "", val)
	opt[cur, key] = strip(val)
	if (!((cur SUBSEP key) in seen)) { seen[cur SUBSEP key] = 1; nopt[cur]++; optorder[cur, nopt[cur]] = key }
	next
}
END {
	if (cmd == "get") {
		# arg = pkg.sec.opt
		n = split(arg, p, ".")
		if (n == 3 && ((p[2], p[3]) in opt)) { print opt[p[2], p[3]]; exit 0 }
		exit 1
	}
	if (cmd == "show") {
		for (i = 1; i <= nsec; i++) {
			s = secorder[i]
			print "qosmark." s "=" sectype[s]
			for (j = 1; j <= nopt[s]; j++) {
				k = optorder[s, j]
				print "qosmark." s "." k "='" opt[s, k] "'"
			}
		}
		exit 0
	}
	exit 1
}
' "$CONF"
X
	cat > "$T/bin/nft" <<'X'
#!/bin/sh
echo "$*" >> "$QOSMARK_T/nft.log"
if [ "$1" = "-f" ] && [ "$2" = "-" ]; then
	[ -n "$NFT_FAIL" ] && { echo "Error: mock nft" >&2; exit 1; }
	cat > "$QOSMARK_T/nft.batch"
	exit 0
fi
if [ "$1" = "list" ] && [ "$2" = "table" ]; then
	[ -n "$NFT_RC127" ] && exit 127
	[ -f "$QOSMARK_T/nft.live" ] && { cat "$QOSMARK_T/nft.live"; exit 0; }
	exit 1
fi
exit 1
X
	printf '#!/bin/sh\nexit 0\n' > "$T/bin/logger"
	chmod +x "$T/bin/uci" "$T/bin/nft" "$T/bin/logger"
	export QOSMARK_T="$T" QOSMARK_UCI="$T/bin/uci" QOSMARK_NFT="$T/bin/nft" \
		QOSMARK_LOCKDIR="$T/lock" PATH="$T/bin:$PATH"
	unset NFT_FAIL UCI_FAIL NFT_RC127
}

teardown() { rm -rf "$T"; }
run() { OUT=$($SH "$SCRIPT" "$@" 2>&1); RC=$?; printf '%s' "$OUT" > "$T/out"; }
expect_rc() { [ "$RC" = "$1" ] && ok "$2" || ko "$2 (rc=$RC, attendu $1)"; }
ok() { PASS=$((PASS + 1)); echo "  ok   $1"; }
ko() { FAIL=$((FAIL + 1)); echo "  FAIL $1"; echo "       sortie : $OUT"; }
expect_out() { case "$OUT" in *"$1"*) ok "$2" ;; *) ko "$2 (absent : $1)" ;; esac; }
expect_not_out() { case "$OUT" in *"$1"*) ko "$2 (present : $1)" ;; *) ok "$2" ;; esac; }
# Ecrit / remplace /etc/config/qosmark par un contenu minimal.
config() { printf "%s\n" "$1" > "$T/uci.conf"; }
rule() { # rule <nom> <cle=valeur>...
	local n=$1; shift
	printf "config rule '%s'\n" "$n" >> "$T/uci.conf"
	for kv in "$@"; do
		printf "\toption %s '%s'\n" "${kv%%=*}" "${kv#*=}" >> "$T/uci.conf"
	done
}

echo "[defauts : 2 hotes base CS0 + services cibles, ct mark 0x01]"
setup
run check
expect_rc 0 "check avec la config livree"
expect_out "table inet qosmark" "lot nft : ajout table"
expect_out "delete table inet qosmark" "lot nft : suppression atomique"
expect_out "type filter hook forward priority -150; policy accept;" "chaine forward -150"
for ip in 192.168.8.230 192.168.8.231; do
	expect_out "meta nfproto ipv4 ip saddr $ip ip dscp set cs0 ct mark set ct mark | 0x00000001" "saddr $ip CS0 + ct mark"
	expect_out "meta nfproto ipv4 ip daddr $ip ip dscp set cs0 ct mark set ct mark | 0x00000001" "daddr $ip CS0 + ct mark"
	expect_out "meta nfproto ipv4 ip saddr $ip meta l4proto udp th dport 3478-3481 ip dscp set ef ct mark set ct mark | 0xb8000001" "voix $ip UDP 3478-3481 EF"
	expect_out "meta nfproto ipv4 ip saddr $ip meta l4proto udp th dport 3074 ip dscp set cs4 ct mark set ct mark | 0x80000001" "jeu $ip UDP 3074 CS4"
	expect_out "meta nfproto ipv4 ip saddr $ip meta l4proto tcp th dport 3074 ip dscp set cs4 ct mark set ct mark | 0x80000001" "jeu $ip TCP 3074 CS4"
	expect_out "meta nfproto ipv4 ip saddr $ip meta l4proto udp th dport 27015-27030 ip dscp set cs4 ct mark set ct mark | 0x80000001" "jeu $ip UDP 27015-27030 CS4"
	expect_out "meta nfproto ipv4 ip saddr $ip meta l4proto tcp th dport 27015-27030 ip dscp set cs4 ct mark set ct mark | 0x80000001" "jeu $ip TCP 27015-27030 CS4"
	expect_out "meta nfproto ipv4 ip saddr $ip meta l4proto udp th dport 5004-5005 ip dscp set af41 ct mark set ct mark | 0x88000001" "video $ip UDP 5004-5005 AF41"
done
[ "$(printf '%s\n' "$OUT" | grep -c 'dscp set')" = 16 ] && ok "16 regles generees" || ko "16 regles generees"
[ ! -s "$T/nft.log" ] && ok "check n'appelle pas nft" || ko "check n'appelle pas nft"
teardown

echo "[start nominal]"
setup
run start
expect_rc 0 "start reussit"
grep -q -- '-f -' "$T/nft.log" && ok "nft -f - appele" || ko "nft -f - appele"
grep -q 'ip saddr 192.168.8.230 ip dscp set cs0' "$T/nft.batch" && ok "lot applique contient la regle .230" || ko "lot applique"
expect_out "16 regles" "journal : nombre de regles"
teardown

echo "[priorites -> DSCP]"
setup
config "config global 'global'
	option enabled '1'"
rule r1 device=192.168.8.10 priority=normal
rule r2 device=192.168.8.11 priority=bulk
rule r3 device=192.168.8.12 priority=gaming
rule r4 device=192.168.8.13 priority=video
rule r5 device=192.168.8.14 priority=voice
run check
expect_rc 0 "check cinq priorites"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.10 ip dscp set cs0" "normal -> cs0"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.11 ip dscp set cs1" "bulk -> cs1"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.12 ip dscp set cs4" "gaming -> cs4"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.13 ip dscp set af41" "video -> af41"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.14 ip dscp set ef" "voice -> ef"
teardown

echo "[MAC : sens sortant seulement, IPv4 et IPv6]"
setup
config "config global 'global'
	option enabled '1'"
rule m1 device=aa:bb:cc:dd:ee:ff priority=gaming
run check
expect_rc 0 "check regle MAC"
expect_out "meta nfproto ipv4 ether saddr aa:bb:cc:dd:ee:ff ip dscp set cs4 ct mark set ct mark | 0x80000001" "MAC ip sortant"
expect_out "meta nfproto ipv6 ether saddr aa:bb:cc:dd:ee:ff ip6 dscp set cs4 ct mark set ct mark | 0x80000001" "MAC ip6 sortant"
expect_not_out "ether daddr" "MAC : pas de regle retour"
expect_not_out "ip daddr" "MAC : pas de daddr IP"
teardown

echo "[IPv6, ports, protocole : sens sortant seulement]"
setup
config "config global 'global'
	option enabled '1'"
rule v6 device=2001:db8::1 protocol=udp ports=3478-3481 priority=video protect=0
run check
expect_rc 0 "check IPv6 UDP ports"
expect_out "meta nfproto ipv6 ip6 saddr 2001:db8::1 meta l4proto udp th dport 3478-3481 ip6 dscp set af41" "IPv6 saddr + l4 + dport"
expect_not_out "ip6 daddr" "ports : pas de sens retour"
expect_not_out "ct mark" "protect=0 : pas de ct mark"
teardown

setup
config "config global 'global'
	option enabled '1'"
rule p1 device=192.168.8.50 protocol=tcp ports=3074 priority=gaming
run check
expect_rc 0 "check IPv4 TCP port"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.50 meta l4proto tcp th dport 3074 ip dscp set cs4 ct mark set ct mark | 0x80000001" "IPv4 saddr + tcp + port"
expect_not_out "ip daddr" "proto/ports : pas de sens retour"
teardown

setup
config "config global 'global'
	option enabled '1'"
rule p2 device=192.168.8.51 ports=8801-8810 priority=voice
run check
expect_rc 0 "check protocol any + ports"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.51 meta l4proto { tcp, udp } th dport 8801-8810 ip dscp set ef" "any + ports : tcp/udp"
teardown

setup
config "config global 'global'
	option enabled '1'"
rule p3 device=any ports=3074 protocol=udp priority=gaming protect=0
run check
expect_rc 0 "check any + ports"
expect_out "meta nfproto ipv4 meta l4proto udp th dport 3074 ip dscp set cs4" "any ip"
expect_out "meta nfproto ipv6 meta l4proto udp th dport 3074 ip6 dscp set cs4" "any ip6"
teardown

echo "[CIDR]"
setup
config "config global 'global'
	option enabled '1'"
rule c1 device=192.168.8.0/24 priority=bulk
rule c2 device=2001:db8:1::/64 priority=bulk
run check
expect_rc 0 "check CIDR v4 et v6"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.0/24 ip dscp set cs1 ct mark set ct mark | 0x20000001" "CIDR v4 saddr"
expect_out "meta nfproto ipv4 ip daddr 192.168.8.0/24 ip dscp set cs1 ct mark set ct mark | 0x20000001" "CIDR v4 daddr"
expect_out "meta nfproto ipv6 ip6 saddr 2001:db8:1::/64 ip6 dscp set cs1 ct mark set ct mark | 0x20000001" "CIDR v6 saddr"
expect_out "meta nfproto ipv6 ip6 daddr 2001:db8:1::/64 ip6 dscp set cs1 ct mark set ct mark | 0x20000001" "CIDR v6 daddr"
teardown

echo "[MAC + protocole]"
setup
config "config global 'global'
	option enabled '1'"
rule mp device=02:00:00:00:00:01 protocol=udp ports=3478 priority=voice protect=0
run check
expect_rc 0 "check MAC + udp + port"
expect_out "meta nfproto ipv4 ether saddr 02:00:00:00:00:01 meta l4proto udp th dport 3478 ip dscp set ef" "MAC ip + l4"
expect_out "meta nfproto ipv6 ether saddr 02:00:00:00:00:01 meta l4proto udp th dport 3478 ip6 dscp set ef" "MAC ip6 + l4"
expect_not_out "ct mark" "MAC protect=0"
teardown

echo "[any sans protocole]"
setup
config "config global 'global'
	option enabled '1'"
rule a1 device=any priority=bulk protect=0
run check
expect_rc 0 "check any nu"
expect_out "meta nfproto ipv4 ip dscp set cs1" "any ip"
expect_out "meta nfproto ipv6 ip6 dscp set cs1" "any ip6"
teardown

echo "[valeurs par defaut des options]"
setup
config "config global 'global'
	option enabled '1'"
rule d1 device=192.168.8.60 priority=voice
run check
expect_rc 0 "enabled et protect omis : defauts"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.60 ip dscp set ef ct mark set ct mark | 0xb8000001" "protect defaut 1"
expect_out "meta nfproto ipv4 ip daddr 192.168.8.60 ip dscp set ef" "sans l4 : daddr present"
teardown

echo "[regle desactivee]"
setup
config "config global 'global'
	option enabled '1'"
rule off enabled=0 device=192.168.8.70 priority=voice
rule on enabled=1 device=192.168.8.71 priority=voice
run check
expect_rc 0 "check avec une regle desactivee"
expect_out "192.168.8.71" "regle active presente"
expect_not_out "192.168.8.70" "regle desactivee absente"
teardown

echo "[global.enabled=0]"
setup
config "config global 'global'
	option enabled '0'"
rule x device=192.168.8.80 priority=voice
run check
expect_rc 0 "check desactive : commentaire"
expect_not_out "dscp set" "desactive : aucune regle affichee"
run start
expect_rc 0 "start desactive reussit"
grep -q 'delete table inet qosmark' "$T/nft.batch" && ok "start desactive retire la table" || ko "retrait table"
grep -q 'chain forward' "$T/nft.batch" && ko "desactive : pas de chaine" || ok "desactive : pas de chaine"
expect_out "marquage desactive" "journal desactivation"
teardown

echo "[aucune regle active]"
setup
config "config global 'global'
	option enabled '1'"
run start
expect_rc 0 "start sans regle reussit"
grep -q 'chain forward' "$T/nft.batch" && ko "sans regle : pas de chaine" || ok "sans regle : table retiree"
expect_out "aucune regle active" "journal aucune regle"
run check
expect_rc 0 "check sans regle"
expect_out "aucune regle active" "check signale aucune regle"
teardown

echo "[stop]"
setup
run stop
expect_rc 0 "stop reussit"
grep -q 'delete table inet qosmark' "$T/nft.batch" && ok "stop retire la table" || ko "stop retire la table"
grep -q 'chain forward' "$T/nft.batch" && ko "stop : pas de chaine" || ok "stop : pas de chaine"
expect_out "table inet qosmark retiree" "journal retrait"
teardown

echo "[status]"
setup
run status
expect_rc 0 "status reussit"
expect_out "global enabled=1" "status : global"
expect_out "base_230: enabled=1" "status : regle base_230"
expect_out "(table absente)" "status : table absente"
printf 'table inet qosmark {\n\tchain forward {\n\t}\n}\n' > "$T/nft.live"
run status
expect_out "chain forward" "status : table live"
teardown

echo "[ordinateur d'application : ordre du fichier]"
setup
config "config global 'global'
	option enabled '1'"
rule z1 device=192.168.8.91 priority=bulk protect=0
rule z2 device=192.168.8.92 priority=voice protect=0
run check
expect_rc 0 "check ordre"
OUT_ORDER=$(printf '%s\n' "$OUT" | grep -o 'saddr 192\.168\.8\.9[12]' | head -2 | tr '\n' ' ')
[ "$OUT_ORDER" = "saddr 192.168.8.91 saddr 192.168.8.92 " ] && ok "ordre UCI conserve" || ko "ordre UCI conserve ($OUT_ORDER)"
teardown

echo "[securite : jamais de verdict, name non recopie]"
setup
config "config global 'global'
	option enabled '1'"
rule inj name="x'; flush ruleset; #" device=192.168.8.93 priority=voice protect=0
run check
expect_rc 0 "check avec name hostile"
expect_not_out "flush ruleset" "name non recopie dans nft"
printf '%s\n' "$OUT" | grep 'dscp set' | grep -qE ' accept| return| drop' && ko "aucun verdict dans les regles" || ok "aucun verdict dans les regles"
teardown

echo "[refus : valeurs invalides]"
for bad in "priority=bogus" "ports=0" "ports=65536" "ports=500-400" "ports=abc" \
	"device=999.1.1.1" "device=1.2.3" "device=192.168.8.1/33" "device=2001:db8::g" \
	"device=2001:db8::1/129" "device=aa:bb:cc:dd:ee" "protect=2" "enabled=2" "protocol=icmp"; do
	setup
	config "config global 'global'
	option enabled '1'"
	rule bad "$bad"
	run check
	expect_rc 1 "check refuse $bad"
	setup
	config "config global 'global'
	option enabled '1'"
	rule bad "$bad"
	run start
	expect_rc 1 "start refuse $bad"
	[ ! -s "$T/nft.log" ] && ok "start n'appelle pas nft ($bad)" || ko "start n'appelle pas nft ($bad)"
	teardown
done

setup
config "config global 'global'
	option enabled '2'"
run start
expect_rc 1 "start refuse global.enabled=2"
teardown

setup
config "config global 'global'
	option enabled '1'"
rule nd priority=voice
run start
expect_rc 1 "start refuse une regle sans device"
teardown

echo "[echec nft]"
setup
NFT_FAIL=1
export NFT_FAIL
run start
expect_rc 1 "start propage l'echec nft"
expect_out "nft a refuse" "journal echec nft"
teardown

echo "[IPv6 invalides refuses]"
for d in 12345::1 :1:2:3:4:5:6:7 1:2:3:4:5:6:7:8:: ::1:2:3:4:5:6:7:8 ::: 1:::2 1::2::3 2001:db8::1/ 2001:db8::1/064; do
	setup
	config "config global 'global'
	option enabled '1'"
	rule bad "device=$d" priority=voice
	run check
	expect_rc 1 "check refuse IPv6 $d"
	run start
	expect_rc 1 "start refuse IPv6 $d"
	[ ! -s "$T/nft.log" ] && ok "start n'appelle pas nft (IPv6 $d)" || ko "start n'appelle pas nft (IPv6 $d)"
	teardown
done

echo "[IPv6 et prefixes valides]"
for d in :: ::1 1:: 2001:0db8:0000:0000:0000:0000:0000:0001 2001:db8::/128 2001:db8:1::/64; do
	setup
	config "config global 'global'
	option enabled '1'"
	rule ok "device=$d" priority=bulk protect=0
	run check
	expect_rc 0 "check accepte IPv6 $d"
	teardown
done

setup
config "config global 'global'
	option enabled '1'"
rule p1 device=192.168.8.0/024 priority=bulk
run check
expect_rc 1 "check refuse prefixe IPv4 a zero de tete"
teardown

setup
config "config global 'global'
	option enabled '1'"
rule p2 device=192.168.8.0/0 priority=bulk protect=0
run check
expect_rc 0 "check accepte /0"
teardown

echo "[sections anonymes @rule[N] : format uci show reel]"
setup
config "config global 'global'
	option enabled '1'
config rule
	option device '192.168.8.101'
	option priority 'bulk'
	option protect '0'
config rule
	option device '192.168.8.102'
	option priority 'gaming'"
"$T/bin/uci" -q show qosmark > "$T/show.txt"
grep -q '^qosmark\.@rule\[0\]=rule$' "$T/show.txt" && ok "faux uci : @rule[0]" || ko "faux uci : @rule[0]"
grep -q '^qosmark\.@rule\[1\]=rule$' "$T/show.txt" && ok "faux uci : @rule[1]" || ko "faux uci : @rule[1]"
run check
expect_rc 0 "check avec sections anonymes"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.101 ip dscp set cs1" "regle anonyme 0"
expect_out "meta nfproto ipv4 ip saddr 192.168.8.102 ip dscp set cs4 ct mark set ct mark | 0x80000001" "regle anonyme 1"
teardown

echo "[echec de lecture UCI : ne retire pas la table]"
setup
UCI_FAIL=1
export UCI_FAIL
run start
expect_rc 1 "start echoue si uci show echoue"
expect_out "lecture de /etc/config/qosmark impossible" "journal lecture impossible"
[ ! -s "$T/nft.log" ] && ok "aucun appel nft sur echec uci" || ko "aucun appel nft sur echec uci"
run check
expect_rc 1 "check echoue si uci show echoue"
teardown

echo "[status nft indisponible]"
setup
NFT_RC127=1
export NFT_RC127
run status
expect_rc 0 "status reussit sans nft"
expect_out "(nft indisponible)" "status distingue nft absent"
teardown

echo "[verrou libere]"
setup
run start
[ ! -d "$T/lock" ] && ok "verrou libere apres start" || ko "verrou libere apres start"
run stop
[ ! -d "$T/lock" ] && ok "verrou libere apres stop" || ko "verrou libere apres stop"
teardown

echo "[usage]"
setup
run bogus
expect_rc 1 "commande inconnue : rc 1"
expect_out "usage :" "usage affiche"
teardown

echo
echo "$PASS reussis, $FAIL en echec ($SH)"
[ "$FAIL" = 0 ]
