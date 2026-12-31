#!/bin/sh
# Build the standalone release asset: ./bundle.sh > install.sh
set -eu
cd "$(dirname "$0")"
[ "$#" = 0 ] || { echo 'Usage: ./bundle.sh > install.sh' >&2; exit 1; }
# Only release builds set RELEASE_TAG. Keep tag text safe for HTML and sed.
version=${RELEASE_TAG:-}
case $version in
    '')
        if [ -e .git ]; then
            version=$(git rev-parse --short=8 HEAD)
            changes=$(git status --porcelain --untracked-files=normal)
            if [ -n "$changes" ]; then version=$version-dirty; fi
        else
            version=unversioned
        fi;;
    *[!a-zA-Z0-9._+-]*|[!v]*) echo 'Invalid release tag' >&2; exit 1;;
esac
cat <<'HEADER'
#!/bin/sh
# Tailscale on Asuswrt-Merlin. Run on the router: /bin/sh install.sh
# With curl | /bin/sh, parse the entire block before changing the router.
{
set -eu
[ "$#" = 0 ] || { echo 'Usage: /bin/sh install.sh' >&2; exit 1; }
umask 077
tmp=/tmp/tailscale-install.$$
mkdir "$tmp"
trap '
    if [ -s "$tmp/ssh-warning" ]; then cat "$tmp/ssh-warning" >&2 || :; fi
    rm -rf "$tmp"
' EXIT
cd "$tmp"
mkdir ui
HEADER
for file in tailscale-merlin external.sh forwarding.sh flash.sh migrate.sh hooks.sh nvram.sh uninstall.sh ui/ui.sh ui/Tailscale_Merlin.asp; do
    echo "cat > $file <<'END_MERLIN_FILE'"
    if [ "$file" = ui/Tailscale_Merlin.asp ]; then
        sed "s|<!--build-version-->| $version|" "$file"
    else
        cat "$file"
    fi
    echo END_MERLIN_FILE
done
cat <<'INSTALL'
# Check for conflicts before touching the existing installation.
echo 'Checking Merlin, storage and startup scripts...'
scripts=/jffs/scripts
service=$scripts/tailscale-merlin
addon=/jffs/addons/tailscale-merlin
. ./hooks.sh
. ./nvram.sh
fail() { echo "$*" >&2; exit 1; }
case $(uname -m) in aarch64|armv7l) ;; *) fail 'ARMv7 or ARM64 required';; esac
scripts_enabled=$(nvram_get jffs2_scripts) || exit 1
[ "$scripts_enabled" = 1 ] || fail 'Enable JFFS custom scripts first'
grep -Eq ' /jffs (jffs2|ubifs|ext4) rw,' /proc/mounts || fail 'JFFS not writable'
support=$(nvram_get rc_support) || exit 1
printf '%s\n' "$support" | grep -qw am_addons || fail 'Merlin add-on pages not supported'
exec 6>/tmp/tailscale-merlin-install.lock
flock -n 6 || fail 'Another install or uninstall is running'
external=false
[ ! -L "$addon" ] && [ ! -L "$addon/external" ] || fail 'Unexpected add-on link'
if [ -e "$addon/external" ]; then
    [ -s "$addon/external" ] && [ ! -e /jffs/tailscale/current ] || fail 'Conflicting Tailscale installations'
    external=true
elif [ ! -f /jffs/tailscale/current ] && { pidof tailscaled >/dev/null || [ -x /opt/bin/tailscaled ] || [ -f /jffs/scripts/tailmon.sh ] ||
    [ -S /var/run/tailscale/tailscaled.sock ] || [ -S /opt/var/run/tailscale/tailscaled.sock ]; }; then
    [ ! -e "$service" ] || fail 'Existing service has no installation record'
    . ./external.sh
    detect_external
    external=true
fi
if $external; then hooks='services-start service-event-end'; fi
prepare_hooks
if [ -e "$service" ] || [ -L "$service" ]; then
    [ -f "$service" ] && [ ! -L "$service" ] &&
        grep -Fxq -e '# Asuswrt-Merlin. Install as /jffs/scripts/tailscale-merlin.' \
            -e '# Asuswrt-Merlin, ARM64. Install as /jffs/scripts/tailscale-merlin.' "$service" || fail "Unrecognised $service"
    # Another add-on may have appended commands through an old hook symlink.
    # Only migrate unmodified v1.0.0, v1.0.1 and v1.1.0 services automatically.
    for name in $hooks; do
        [ -f "$tmp/$name.link" ] || continue
        if cmp -s tailscale-merlin "$service"; then break; fi
        digest=$(openssl dgst -sha256 -r "$service")
        case ${digest%% *} in
            39acc14b68d33cd28b1319dcea858ba6805d5a2a92ef0c8d9705f73eb85c09b9|\
            c4d84350ab6444d4b1229e642135718322c1b56dee814537185d9d899c2a537d|\
            2ce8467ae44929bc19555ebf54b2d2ff73a84c1d3d3d1c06b7f4d13aab7a4632) break;;
            *) fail "Check $service for changes made through the old hook links before upgrading";;
        esac
    done
fi
if $external; then
    echo 'Installing WebUI only. No Tailscale binaries or settings will be changed.'
    sed 's/Tailscale integration provided by/Tailscale WebUI provided by/' ui/Tailscale_Merlin.asp > ui/webui.asp
    mv ui/webui.asp ui/Tailscale_Merlin.asp
elif [ ! -f /jffs/tailscale/current ]; then
    if pidof tailscaled >/dev/null; then fail 'Another tailscaled is running'; fi
    /bin/sh ./tailscale-merlin install
else
    /bin/sh ./tailscale-merlin check
fi
# The previous installer could start a separate LAN login server. Stop it
# with its own service script before replacing it, if present.
if ! $external && [ -f /var/run/tailscale-merlin/lan-web.pid ] && [ -x "$service" ]; then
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
mkdir -p "$addon"
put nvram.sh "$addon/nvram.sh" 600
put forwarding.sh "$addon/forwarding.sh" 600
if $external; then
    put external.sh "$addon/external.sh" 600
    if [ -f external ]; then put external "$addon/external" 600; fi
else
    put flash.sh "$addon/flash.sh" 600
    put migrate.sh "$addon/migrate.sh" 600
fi
put tailscale-merlin "$service" 700
apply_hooks install
put hooks.sh "$addon/hooks.sh" 600
put uninstall.sh "$addon/uninstall.sh" 700
put ui/Tailscale_Merlin.asp "$addon/Tailscale_Merlin.asp" 644
put ui/ui.sh "$addon/ui.sh" 700
cd /
if ! $external; then echo 'Starting Tailscale and checking its status...'; fi
# Keep the SSH warning after the installer's own messages.
"$service" boot installer 3>"$tmp/ssh-warning" 6>&-
if ! $external; then "$addon/ui.sh" ready; fi
if [ -f "$addon/Tailscale.asp" ] && grep -q 'id="ts-status"' "$addon/Tailscale.asp"; then
    rm "$addon/Tailscale.asp"
fi
echo 'Installation complete. You can close this SSH session.'
echo 'Refresh Merlin and open Advanced Settings > Tailscale to register this device or check its status.'
} </dev/null
INSTALL
