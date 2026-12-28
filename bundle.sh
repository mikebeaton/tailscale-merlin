#!/bin/sh
# Build the standalone release asset: ./bundle.sh > install.sh
set -eu
cd "$(dirname "$0")"
[ "$#" = 0 ] || { echo 'Usage: ./bundle.sh > install.sh' >&2; exit 1; }
cat <<'HEADER'
#!/bin/sh
# Tailscale on Asuswrt-Merlin. Run on the router: sh install.sh
# With curl | sh, parse the entire block before changing the router.
{
set -eu
[ "$#" = 0 ] || { echo 'Usage: sh install.sh' >&2; exit 1; }
umask 077
tmp=/tmp/tailscale-install.$$
mkdir "$tmp"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir ui
HEADER
for file in tailscale-merlin ui/ui.sh ui/Tailscale_Merlin.asp; do
    echo "cat > $file <<'END_MERLIN_FILE'"
    cat "$file"
    echo END_MERLIN_FILE
done
cat <<'INSTALL'
# Check for conflicts before touching the existing installation.
echo 'Checking Merlin, USB storage and startup scripts...'
scripts=/jffs/scripts
service=$scripts/tailscale-merlin
addon=/jffs/addons/tailscale-merlin
hooks='services-start post-mount unmount services-stop service-event-end'
fail() { echo "$*" >&2; exit 1; }
[ "$(uname -m)" = aarch64 ] || fail 'ARM64 required'
[ "$(nvram get jffs2_scripts)" = 1 ] || fail 'Enable JFFS custom scripts first'
grep -Eq ' /jffs (jffs2|ubifs) rw,' /proc/mounts || fail 'JFFS not writable'
nvram get rc_support | grep -qw am_addons || fail 'Merlin add-on pages not supported'
for hook in $hooks; do
    path=$scripts/$hook
    if [ -e "$path" ] || [ -L "$path" ]; then
        [ "$(readlink "$path")" = tailscale-merlin ] || fail "Existing hook: $path (not replaced)"
    fi
done
if [ -e "$service" ] || [ -L "$service" ]; then
    [ -f "$service" ] && [ ! -L "$service" ] &&
        grep -Fxq '# Asuswrt-Merlin, ARM64. Install as /jffs/scripts/tailscale-merlin.' "$service" || fail "Unrecognised $service"
fi
if [ ! -f /jffs/tailscale/current ]; then
    if pidof tailscaled >/dev/null; then fail 'Another tailscaled is running'; fi
    sh tailscale-merlin install
else
    sh tailscale-merlin check
fi
# The previous installer could start a separate LAN login server. Stop it
# with its own service script before replacing it, if present.
if [ -f /var/run/tailscale-merlin/lan-web.pid ] && [ -x "$service" ]; then
    "$service" stop
fi

# Replace each file by rename, never truncate a running script.
put() {
    if cmp -s "$1" "$2"; then return; fi
    cp "$1" "$2.new"
    chmod "$3" "$2.new"
    mv -f "$2.new" "$2"
}
echo 'Installing the service scripts and Merlin menu...'
mkdir -p "$scripts"
put tailscale-merlin "$service" 700
for hook in $hooks; do
    if [ ! -L "$scripts/$hook" ]; then ln -s tailscale-merlin "$scripts/$hook"; fi
done
mkdir -p "$addon"
put ui/Tailscale_Merlin.asp "$addon/Tailscale_Merlin.asp" 644
put ui/ui.sh "$addon/ui.sh" 700
cd /
echo 'Starting Tailscale and checking its status...'
"$service" boot
"$addon/ui.sh" ready
if [ -f "$addon/Tailscale.asp" ] && grep -q 'id="ts-status"' "$addon/Tailscale.asp"; then
    rm "$addon/Tailscale.asp"
fi
echo 'Installation complete. You can close this SSH session.'
echo 'Refresh Merlin and open Advanced Settings > Tailscale to register this device or check its status.'
} </dev/null
INSTALL
