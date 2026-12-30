#!/bin/sh
# Run with BusyBox ash or bash (read -t).
set -eu
t=${TMPDIR:-/tmp}/test-nvram-$$
mkdir -m 700 "$t"
trap 'rm -rf "$t"' EXIT
sed 's/read -r -t 10 /read -r -t 1 /' nvram.sh > "$t/reader"
. "$t/reader"
logger() { echo "$*" >> "$t/log"; }
nvram() {
    case $2 in
        missing) :;;
        empty) echo;;
        value) printf '%s\n' '  one\two' 'three  ';;
        failed) echo 'not for logging'; return 1;;
        stalled) exec /bin/sh -c 'echo $$ > "$1"; echo partial; exec sleep 15' sh "$t/pid";;
    esac
}
[ -z "$(nvram_get missing)" ]
[ -z "$(nvram_get empty)" ]
[ "$(nvram_get value)" = "$(nvram get value)" ]
[ ! -e "$t/log" ]
if value=$(nvram_get failed 2> "$t/err"); then exit 1; fi
grep -q 'NVRAM read failed: failed' "$t/err"
if value=$(nvram_get stalled 2>> "$t/err"); then exit 1; fi
grep -q 'NVRAM read timed out: stalled' "$t/log"
if grep -Eq 'partial|not for logging' "$t/err" "$t/log"; then exit 1; fi
if kill -0 "$(cat "$t/pid")" 2>/dev/null; then exit 1; fi
[ "$(nvram_get value)" = "$(nvram get value)" ]
