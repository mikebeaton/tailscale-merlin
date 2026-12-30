#!/bin/sh
# Run the real install, manifest, health and update functions without networking.
set -eu
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
sed -n '/^manifest() {/,/^}/p; /^log_limit=/,/^# Merlin may mount/p' tailscale-merlin > "$t/functions"
. "$t/functions"
usb=$t/usb-drive; base=$usb/.tailscale; state=$t/state; run=$t/update-run
slot=a; active=$base/a; uuid=abcd
export run
mkdir "$usb" "$state" "$run"
log() { :; }
fail() { echo "$*" >&2; exit 1; }
space() { :; }
sync() { :; }
sleep() { :; }
curl() { echo corrupt > "$file"; }
for ts_arch in arm arm64; do
    if (install) > "$run/output" 2>&1; then exit 1; fi
    grep -Fq "Downloading tailscale_1.106.6_$ts_arch.tgz" "$run/output"
    grep -q 'Archive checksum mismatch' "$run/output"
    [ ! -e "$base" ] && [ ! -e "$state/current" ] || exit 1
done

# Keep only the latest bytes and let the open writer continue after rotation.
(
    log_limit=8
    exec 3>>"$run/daemon.log"
    printf 0123456789 >&3
    rotate_log
    [ "$(cat "$run/daemon.log.1")" = 23456789 ]
    [ ! -s "$run/daemon.log" ]
    printf next >&3
    rotate_log
    [ "$(cat "$run/daemon.log")" = next ]
    printf line >&3
    if (tail() { return 1; }; rotate_log); then exit 1; fi
    [ "$(cat "$run/daemon.log.1")" = 23456789 ]
    [ "$(cat "$run/daemon.log")" = nextline ]
    rotate_log
    [ "$(cat "$run/daemon.log.1")" = nextline ]
    [ ! -s "$run/daemon.log" ]
)

# Model the updater's replacement by rename, not a write through a hard link.
mkdir -p "$active"
cat > "$active/tailscale" <<'CLIENT'
#!/bin/sh
set -eu
dir=${0%/*}
case $1 in
    status) cat "$dir.report";;
    version) echo 2.0;;
    update)
        [ "$*" = 'update --yes --track=stable' ]
        case $mode in unchanged) exit 0;; fail) exit 1;; esac
        echo upgraded > "$dir/tailscaled.new"
        mv "$dir/tailscaled.new" "$dir/tailscaled";;
    *) exit 1;;
esac
CLIENT
chmod +x "$active/tailscale"
echo original > "$active/tailscaled"
manifest a "$ts_arch" > "$state/current"
cp "$state/current" "$run/original"
stop() { echo stop >> "$run/events"; rm "$run/exe"; }
start() { echo "${1##*/}" >> "$run/events"; echo "$1/tailscaled" > "$run/exe"; }
running() { pid=1; [ -f "$run/exe" ]; }
readlink() { cat "$run/exe"; }
report() { printf '{"BackendState":"Running","Self":{"Online":true},"Health":%s}\n' "$1" > "$active.report"; }
start "$active"
: > "$run/events"
: > "$run/daemon.log"
report '["old", "other"]'
before=$(health_snapshot "$active")
wait_healthy "$active" "$before"
report '["old"]'
wait_healthy "$active" "$before"
report null
wait_healthy "$active" "$before"
echo '{"BackendState":"Running","Self":{"Online":false}}' > "$active.report"
if health_snapshot "$active"; then exit 1; fi
if wait_healthy "$active" "$before"; then exit 1; fi
echo '{"BackendState":"NeedsLogin","Self":{"Online":true}}' > "$active.report"
if health_snapshot "$active"; then exit 1; fi
: > "$active.report"
if health_snapshot "$active"; then exit 1; fi
report '["old"]'
if health_snapshot "$t/wrong-slot"; then exit 1; fi

# Migration alone accepts paused and signed-out daemons, and must preserve
# that state even if the new daemon appears online.
(
    before=$(health_snapshot "$active" "$active" migrate)
    report '["new"]'
    if wait_healthy "$active" "$before" "$active" migrate; then exit 1; fi
    for status in Stopped NeedsLogin; do
        printf '{"BackendState":"%s"}\n' "$status" > "$active.report"
        if health_snapshot "$active"; then exit 1; fi
        before=$(health_snapshot "$active" "$active" migrate)
        wait_healthy "$active" "$before" "$active" migrate
        report '[]'
        if wait_healthy "$active" "$before" "$active" migrate; then exit 1; fi
    done
    for status in Running Starting NoState NeedsMachineAuth; do
        printf '{"BackendState":"%s","Self":{"Online":false}}\n' "$status" > "$active.report"
        if health_snapshot "$active" "$active" migrate; then exit 1; fi
    done
)
report '["old"]'

# Neither a no-op nor a rejected update should interrupt the running service.
touch -t 202001010000 "$state/current"
installed=$(date -r "$state/current" +%s)
export mode=unchanged
update
[ -f "$state/last-check" ]
[ "$(date -r "$state/current" +%s)" = "$installed" ]
touch -t 202001020000 "$state/last-check"
checked=$(date -r "$state/last-check" +%s)
[ ! -s "$run/events" ]
mode=fail
if (update) 2> "$run/error"; then exit 1; fi
grep -q 'Update failed:' "$run/error"
[ "$(date -r "$state/last-check" +%s)" = "$checked" ]
[ ! -s "$run/events" ]
cmp "$run/original" "$state/current"

# A new warning must restore the original executable and keep its manifest.
mode=upgrade
log_limit=8
printf 'failed update' > "$run/daemon.log"
echo '{"BackendState":"Running","Self":{"Online":true},"Health":["old","new"]}' > "$base/b.report"
if (update) 2> "$run/error"; then exit 1; fi
grep -q 'previous version restored' "$run/error"
[ "$(cat "$run/failed.log")" = 'd update' ]
[ "$(date -r "$state/current" +%s)" = "$installed" ]
printf 'stop\nb\nstop\na\n' | cmp - "$run/events"
[ "$(cat "$run/exe")" = "$active/tailscaled" ]
cmp "$run/original" "$state/current"
manifest a "$ts_arch" | cmp - "$state/current"

# A pre-existing warning is fine. Commit the new slot and both checksums.
cp "$active.report" "$base/b.report"
update
[ "$(cat "$run/exe")" = "$base/b/tailscaled" ]
grep -Fxq upgraded "$base/b/tailscaled"
manifest b "$ts_arch" | cmp - "$state/current"
[ "$(date -r "$state/current" +%s)" -gt "$installed" ]
