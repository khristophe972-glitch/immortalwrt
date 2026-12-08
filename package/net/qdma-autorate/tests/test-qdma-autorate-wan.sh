#!/bin/sh
# Tests du keeper WAN, avec un faux repertoire de parametres : rien n'est ecrit
# dans le vrai module. Usage : sh tests/test-qdma-autorate-wan.sh [shell]

SH=${1:-sh}
HERE=$(cd "$(dirname "$0")" && pwd)
KEEPER=$HERE/../files/qdma-autorate-wan
PASS=0
FAIL=0

ok() { PASS=$((PASS + 1)); }
ko() {
	FAIL=$((FAIL + 1))
	echo "FAIL: $1"
}

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export QDMA_WAN_PARAM="$T/param"

# 1. parametres absents : refuse
$SH "$KEEPER" 100 > /dev/null 2>&1
[ $? -ne 0 ] && ok || ko "QDMA_WAN_PARAM absent doit echouer"

mkdir -p "$T/param"
: > "$T/param/wan"
: > "$T/param/wan_rate_mbps"

# 2. arguments invalides
for a in "" abc 20000 0; do
	$SH "$KEEPER" $a > /dev/null 2>&1
	[ $? -ne 0 ] && ok || ko "argument '$a' doit echouer"
done

# 3. boucle : ouvre wan, ecrit le debit, TERM leve
$SH "$KEEPER" 50 > /dev/null 2>&1 &
pid=$!
sleep 2
[ "$(cat "$T/param/wan")" = 1 ] && ok || ko "wan=1 non ecrit"
[ "$(cat "$T/param/wan_rate_mbps")" = 50 ] && ok || ko "debit non ecrit"
kill -TERM "$pid" 2> /dev/null
wait "$pid"
rc=$?
[ "$rc" = 0 ] && ok || ko "sortie sur TERM : rc=$rc"
[ "$(cat "$T/param/wan_rate_mbps")" = 0 ] && ok || ko "q1 non leve sur TERM"

echo "PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = 0 ]
