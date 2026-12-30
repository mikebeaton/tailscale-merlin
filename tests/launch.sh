#!/bin/sh
# Exercise the launcher with a short-lived executable, not a real daemon.
set -eu
t=${TMPDIR:-/tmp}/test-launch-$$
mkdir -m 700 "$t"
trap 'rm -rf "$t"' EXIT
run=$t
state="$t/state dir"
slot="$t/"'USB "drive",$var: & `false`'
mkdir "$slot"
sed -n '/^installing=no$/,/^start() {/p' tailscale-merlin | sed '$d; s/\[ -t 2 \]/[ "$terminal" = yes ]/' > "$t/functions"
. "$t/functions"
cat > "$slot/tailscaled" <<'DAEMON'
#!/bin/sh
[ "$#" = 2 ] && [ "$1" = --tun=tailscale0 ] && [ "$2" = "--statedir=$expected" ] || exit 1
echo "pid=$$"
echo stderr >&2
if read -r line; then exit 1; fi
DAEMON
cat > "$t/setsid" <<'SETSID'
#!/bin/sh
echo setsid
exec "$@"
SETSID
cat > "$t/socat" <<'SOCAT'
#!/bin/sh
[ "$*" = '-u STDIN EXEC:/bin/sh,nofork,setsid' ] || exit 1
echo socat
exec /bin/sh
SOCAT
chmod +x "$slot/tailscaled" "$t/setsid" "$t/socat"
export PATH="$t:$PATH" expected=$state
which() { [ -x "$t/$1" ]; }
check() (
    terminal=$2
    installing=${3:-no}
    : > "$run/daemon.log"
    launch "$slot"
    pid=$(cat "$run/pid")
    wait "$pid"
    if [ "$1" != plain ]; then echo "$1"; fi > "$t/expected"
    printf 'pid=%s\nstderr\n' "$pid" >> "$t/expected"
    cmp "$t/expected" "$run/daemon.log"
    warn_ssh 2> "$t/warning" 3> "$t/deferred"
    case $1:$2:$installing in
        plain:yes:yes) grep -q '^Warning: .*Ctrl+C' "$t/deferred"; [ ! -s "$t/warning" ];;
        plain:yes:no) grep -q '^Warning: .*Ctrl+C' "$t/warning"; [ ! -s "$t/deferred" ];;
        *) [ ! -s "$t/warning" ] && [ ! -s "$t/deferred" ];;
    esac
)
check setsid yes
rm "$t/setsid"
check socat yes
rm "$t/socat"
check plain yes
check plain yes yes
check plain no
