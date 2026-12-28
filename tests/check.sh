#!/bin/sh
# Run in the repository root. Never touch a real service, router or account.
set -eu
for file in bundle.sh install.sh tailscale-merlin ui/ui.sh; do sh -n "$file"; done
./bundle.sh | cmp - install.sh
sed -n '/^<script>$/,/^<\/script>$/p' ui/Tailscale_Merlin.asp | sed '1d;$d' | node --check

# A truncated download must not start installing, even between complete commands.
# Check the syntax only: never run the real installer on the build host.
if sed '$d' install.sh | sh -n 2>/dev/null; then exit 1; fi

# Extract the embedded files, stopping before any installation commands.
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/payload/ui"
sed -n '/^cat > tailscale-merlin /,/^# Check for conflicts/p' install.sh > "$t/extract"
(cd "$t/payload" && sh "$t/extract")
for file in tailscale-merlin ui/ui.sh ui/Tailscale_Merlin.asp; do cmp "$file" "$t/payload/$file"; done

# Exercise the actual setup and snapshot functions with synthetic LocalAPI replies.
mkdir "$t/web" "$t/run" "$t/bin"
cat > "$t/bin/service" <<'MOCK'
#!/bin/sh
echo "$*" >> "$T/calls"
if [ "$2" = logout ]; then
    [ ! -e "$T/refuse" ] || exit 1
    echo NeedsLogin > "$T/state"
    echo '{"AdvertiseRoutes":null}' > "$T/prefs"
elif [ "$2" = up ]; then
    i=0
    while [ ! -e "$T/web/tailscale-register.asp" ]; do
        i=$((i+1)); [ "$i" -le 60 ] || exit 1
        sleep 0.1
    done
    cp "$T/web/tailscale-register.asp" "$T/link"
    echo Running > "$T/state"
fi
MOCK
chmod +x "$t/bin/service"
export T=$t
sed -e 's@/jffs/scripts/tailscale-merlin@$T/bin/service@g' \
    -e 's@/var/run/tailscale-merlin@$T/run@g' -e 's@/www/user@$T/web@g' \
    -e 's@/jffs/tailscale/forward-lan@$T/forward-lan@g' -e 's@/proc/sys/net/ipv4/ip_forward@$T/ipv4@g' \
    -e '/^case ${1:-} in/,$d' ui/ui.sh > "$t/test"
cat >> "$t/test" <<'MOCK'
nvram() { case $2 in sw_mode) echo 3;; wlc_psta) echo 1;; *) echo br0;; esac; }
logger() { :; }
echo 0 > "$T/ipv4"
ip() { cat "$T/net"; }
flock() { :; }
api() {
    case $1 in
        prefs) cat "$T/prefs";;
        *) if [ -s "$T/health" ]; then cat "$T/health"; return; fi
           printf '{"BackendState":"%s","AuthURL":"https://login.tailscale.com/a/test-only","Self":{"Online":true},"Health":["Tailscale is stopped."]}\n' "$(cat "$T/state")";;
    esac
}
echo '{"AdvertiseRoutes":null,"secret":"private"}' > "$T/prefs"
: > "$T/net"
echo NeedsLogin > "$T/state"
ready
[ ! -e "$T/calls" ] && [ ! -e "$web/tailscale-register.asp" ] || exit 1
jq -e '.state == "NeedsLogin" and .warnings == []' "$web/tailscale-merlin.asp" >/dev/null
setup
jq -e '.url == "https://login.tailscale.com/a/test-only" and .until > now' "$T/link" >/dev/null
[ ! -e "$web/tailscale-register.asp" ]
jq -e '.state == "Running" and .routes == [] and .subnet == ""' "$web/tailscale-merlin.asp" >/dev/null
if grep -Eq 'test-only|private' "$web/tailscale-merlin.asp"; then exit 1; fi
grep -Fxq 'cli up --accept-dns=false --timeout=10m' "$T/calls"
grep -Fxq 'cli set --auto-update=false' "$T/calls"
setup
[ "$(wc -l < "$T/calls")" -eq 2 ]
echo '192.168.4.0/23 src 192.168.4.22' > "$T/net"
route start tailscalelan_192_168_4_0_23
grep -Fxq 'cli set --advertise-routes=192.168.4.0/23' "$T/calls"
echo '{"AdvertiseRoutes":["192.168.4.0/23","10.1.0.0/16","::/0","0.0.0.0/0"]}' > "$T/prefs"
route stop tailscalelan_192_168_4_0_23
grep -Fxq 'cli set --advertise-routes=10.1.0.0/16' "$T/calls"
echo '{"AdvertiseRoutes":["192.168.4.0/23"]}' > "$T/prefs"
route stop tailscalelan_192_168_4_0_23
grep -Fxq 'cli set --advertise-routes=' "$T/calls"
if (route start tailscalelan_10_0_0_0_8); then exit 1; fi
# Unknown, not allowed, allowed and not advertised, respectively.
status
jq -e 'has("lanAllowed") and .lanAllowed == null' "$web/tailscale-merlin.asp" >/dev/null
echo '{"BackendState":"Running","Self":{"Online":true,"AllowedIPs":["100.64.0.1/32"]}}' > "$T/health"
status
jq -e '.lanAllowed == false' "$web/tailscale-merlin.asp" >/dev/null
echo '{"BackendState":"Running","Self":{"Online":true,"AllowedIPs":["100.64.0.1/32","192.168.4.0/23"]}}' > "$T/health"
status
jq -e '.lanAllowed == true' "$web/tailscale-merlin.asp" >/dev/null
echo '{"AdvertiseRoutes":null}' > "$T/prefs"
status
jq -e '.lanAllowed == null' "$web/tailscale-merlin.asp" >/dev/null
# Text is preserved as JSON but cannot be interpreted as Merlin markup.
echo '{"BackendState":"Running","Health":["First warning","<%test%> https://login.tailscale.com/a/test-only"]}' > "$T/health"
status
jq -e '.warnings == ["First warning","<%test%> [sign-in link]"]' "$web/tailscale-merlin.asp" >/dev/null
if grep -Eq 'test-only|<%' "$web/tailscale-merlin.asp"; then exit 1; fi
rm "$T/health"
# Failure leaves forwarding alone. Successful logout releases only our own change.
touch "$T/refuse" "$T/forward-lan" "$T/run/forwarding"
echo 1 > "$T/ipv4"
if (logout); then exit 1; fi
[ "$(cat "$T/ipv4")" = 1 ]
[ -e "$T/forward-lan" ]
rm "$T/refuse"
(logout)
grep -Fxq 'cli logout' "$T/calls"
[ "$(cat "$T/ipv4")" = 0 ]
[ ! -e "$T/forward-lan" ]
jq -e '.state == "NeedsLogin"' "$web/tailscale-merlin.asp" >/dev/null
if (logout); then exit 1; fi
setup
jq -e '.state == "Running"' "$web/tailscale-merlin.asp" >/dev/null
echo 1 > "$T/ipv4"
(logout)
[ "$(cat "$T/ipv4")" = 1 ]
MOCK
sh "$t/test"

# Drive selection: mimic Merlin's mount table and terminal input. Only eligible
# volumes get numbers; a new label or device number must not break startup.
sed -n '/^volumes()/,/^manifest()/p' tailscale-merlin | sed '$d' | sed \
    -e 's@/proc/mounts@"$T/mounts"@g' -e 's@/dev/tty@"$T/choice"@g' > "$t/usb"
cat >> "$t/usb" <<'MOCK'
run=$T/run
fail() { echo "$*" >&2; exit 1; }
blkid() {
    case $1 in
        /dev/sda6) echo 'device: UUID="cccc"';;
        /dev/sdb1) echo 'device: UUID="bbbb"';;
        *) echo 'device: UUID="aaaa"';;
    esac
}
mount_path() { printf '%s/%s\n' "$T" "${1##*/}" | sed 's/\\040/ /g'; }
free_kb() { case $1 in */Small) echo 100;; *) echo 300000;; esac; }
mkdir "$T/My Drive" "$T/Other" "$T/Renamed"
cat > "$T/mounts" <<'MOUNTS'
/dev/sda1 /tmp/mnt/Flash vfat rw,relatime
/dev/sda2 /tmp/mnt/Windows tntfs rw,relatime
/dev/sda3 /tmp/mnt/Old ext3 rw,relatime
/dev/sda4 /tmp/mnt/RO ext4 ro,relatime
/dev/sda5 /tmp/mnt/Noexec ext4 rw,noexec
/dev/sda6 /tmp/mnt/Small ext4 rw,relatime
/dev/sda7 /tmp/mnt/My\040Drive ext4 rw,relatime
/dev/sdb1 /tmp/mnt/Other ext4 rw,relatime
MOUNTS
echo 2 > "$T/choice"
choose_usb > "$T/list"
find_usb
[ "$usb" = "$T/Other" ]
echo 1 > "$T/choice"
choose_usb > "$T/list"
find_usb
[ "$usb" = "$T/My Drive" ]
echo '/dev/sdc1 /tmp/mnt/Renamed ext4 rw,relatime' > "$T/mounts"
find_usb
[ "$usb" = "$T/Renamed" ]
echo '/dev/sdb1 /tmp/mnt/Renamed ext4 rw,relatime' > "$T/mounts"
if find_usb; then exit 1; fi
MOCK
sh "$t/usb"

# Existing warnings must not block upgrades or make a working rollback fail.
sed -n '/^online_warnings()/,/^# Only the initial/p' tailscale-merlin > "$t/check-health"
cat > "$t/bin/tailscale" <<'MOCK'
#!/bin/sh
cat "$T/report"
MOCK
chmod +x "$t/bin/tailscale"
cat >> "$t/check-health" <<'MOCK'
running() { pid=1; }
readlink() { echo "$T/bin/tailscaled"; }
sleep() { :; }
report() { printf '{"BackendState":"Running","Self":{"Online":true},"Health":%s}\n' "$1" > "$T/report"; }
report '["old", "other"]'
before=$(online_warnings "$T/bin")
wait_healthy "$T/bin" "$before"
report '["old"]'
wait_healthy "$T/bin" "$before"
report null
wait_healthy "$T/bin" "$before"
report '["old", "new"]'
if wait_healthy "$T/bin" "$before"; then exit 1; fi
echo '{"BackendState":"Running","Self":{"Online":false}}' > "$T/report"
if online_warnings "$T/bin"; then exit 1; fi
if wait_healthy "$T/bin" "$before"; then exit 1; fi
echo '{"BackendState":"NeedsLogin","Self":{"Online":true}}' > "$T/report"
if online_warnings "$T/bin"; then exit 1; fi
> "$T/report"
if online_warnings "$T/bin"; then exit 1; fi
report '[]'
if online_warnings "$T/wrong-slot"; then exit 1; fi
MOCK
sh "$t/check-health"

# Exercise the sidebar in a temporary web root, without mounting anything.
sed -n '/^page=/,/^# Only publish/p' ui/ui.sh | sed 's|/tmp/|$T/|g; s|/proc/mounts|$T/menu-mounts|g' > "$t/menu-test"
cat >> "$t/menu-test" <<'MOCK'
dir=ui
web=$T/web
menu=$T/menu
nvram() { echo am_addons; }
flock() { :; }
cru() { :; }
mount() { cp "$3" "$menu"; echo "tmpfs $menu tmpfs rw" > "$T/menu-mounts"; }
umount() { [ "$1" = "$menu" ] || exit 1; touch "$T/unmounted"; }
: > "$T/menu-mounts"
echo 'url: "Main_Analysis_Content.asp"
return menuTree;' > "$menu"
register
register
[ ! -e "$T/unmounted" ]
[ "$(grep -Fc 'url: "/user/Tailscale_Merlin.asp"' "$menu")" = 1 ]
cmp "$web/Tailscale_Merlin.asp" "$dir/Tailscale_Merlin.asp"
# A previous version used an allocated slot, not necessarily the first one.
sed 's|/user/Tailscale_Merlin.asp|user12.asp|' "$menu" > "$T/old-menu"
cp "$T/old-menu" "$menu"
echo unrelated > "$web/user12.asp"
if (register); then exit 1; fi
cmp "$T/old-menu" "$menu"
grep -qx unrelated "$web/user12.asp"
cp "$dir/Tailscale_Merlin.asp" "$web/user12.asp"
echo Tailscale > "$web/user12.title"
register
[ -e "$T/unmounted" ]
[ ! -e "$web/user12.asp" ] && [ ! -e "$web/user12.title" ] || exit 1
grep -Fq 'url: "/user/Tailscale_Merlin.asp"' "$menu"
MOCK
sh "$t/menu-test"
