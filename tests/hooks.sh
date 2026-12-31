#!/bin/sh
# Exercise the bundled installer and uninstaller with a fake Merlin filesystem.
set -eu
root=$1/router
scripts=$root/jffs/scripts
service=$scripts/tailscale-merlin
addon=$root/jffs/addons/tailscale-merlin
state=$root/jffs/tailscale
base=$root/tmp/mnt/USB/.tailscale
web=$root/www/user
menu=$root/www/require/modules/menuTree.js
mkdir -p "$scripts" "$state" "$web" "${menu%/*}" "$base/a" "$root/bin" "$root/tmp" "$root/dev" "$root/proc"
cat > "$root/bin/mock" <<'MOCK'
#!/bin/sh
case ${0##*/} in
    # Merlin also ships /usr/sbin/sh (memaccess), which can return success.
    sh) echo "$*" >> "$ROOT/wrong-shell";;
    uname) echo "${TEST_MACHINE:-aarch64}";;
    hexdump) echo "${SHELL_CLASS:-2}";;
    nvram)
        if [ "$2" = "${FAIL_KEY:-}" ]; then echo am_addons; exit 1; fi
        case $2 in jffs2_scripts) echo 1;; rc_support) echo am_addons;; sw_mode) echo "${MODE:-3}";; wlc_psta) echo "${PSTA:-1}";; *) echo 0;; esac;;
    blkid) echo "dev: UUID=\"${USB_ID:-abcd}\"";;
    pidof) cat "$ROOT/pids" 2>/dev/null || exit 1;;
    mount) ln -f "$3" "$4" && echo "tmpfs $4 tmpfs rw" >> "$ROOT/proc/mounts";;
    umount) rm "$1" && cp "$ROOT/stock" "$1" && sed '/menuTree/d' "$ROOT/proc/mounts" > "$ROOT/new" && mv "$ROOT/new" "$ROOT/proc/mounts";;
    curl) if [ -e "$ROOT/active-route" ]; then
            echo '{"BackendState":"Running","AdvertiseRoutes":["10.0.0.0/8"],"RouteAll":false,"TUN":true,"Version":"1.2.3"}'
            exit
        fi
        echo '{"BackendState":"Running","AdvertiseRoutes":[],"RouteAll":false,"TUN":true,"Version":"1.2.3"}';;
    cru) echo "$*" >> "$ROOT/jobs";;
    flock|logger|ip) :;;
    *) exit 1;;
esac
MOCK
chmod +x "$root/bin/mock"
export ROOT=$root
for cmd in sh uname hexdump nvram blkid pidof mount umount curl cru flock logger ip; do ln -s mock "$root/bin/$cmd"; done
# Relocate absolute paths, mock volume detection and stub start().
# Never run a daemon, change a real mount, or issue network requests.
# The router shell supports read -t; Ubuntu's /bin/sh does not.
sed -e 's|^#!/bin/sh$|#!/bin/bash|' -e "s@/tmp/@$root/tmp/@g" \
    -e "s@/jffs/@$root/jffs/@g" -e "s@/var/run/@$root/var/run/@g" \
    -e "s@/www/@$root/www/@g" -e "s@/proc/@$root/proc/@g" -e "s@/dev/tty@$root/dev/tty@g" \
    -e 's/\[ -S "\$1" \]/[ -f "$1" ]/' -e "s@/opt/bin/@$root/opt/bin/@g" \
    -e "s@^export PATH=@export PATH=$root/bin:@" \
    -e '/^volumes() /c\
volumes() { echo "/dev/sda1 $ROOT/tmp/mnt/USB ext4 rw"; }' \
    -e '/^start() {/a\
    echo started >> "$ROOT/started"; return' install.sh > "$root/install"
echo 'tmpfs /jffs ubifs rw,relatime' > "$root/proc/mounts"
printf 'url: "Main_Analysis_Content.asp"\nreturn menuTree;\n' > "$menu"
cp "$menu" "$root/stock"
seed() {
    mkdir -p "$base/a" "$state"
    echo client > "$base/a/tailscale"
    echo server > "$base/a/tailscaled"
    (echo 'a abcd'; cd "$base"; openssl dgst -sha256 -r a/tailscale a/tailscaled) > "$state/current"
    echo private > "$state/tailscaled.state"
}
seed
install_test() { PATH="$root/bin:$PATH" /bin/bash "$root/install" > "$root/output"; }
if (export TEST_MACHINE=armv6l; install_test) 2> "$root/err"; then exit 1; fi
grep -q 'ARMv7 or ARM64 required' "$root/err"
# Even plausible output from a failed read must not pass preflight.
if (export FAIL_KEY=rc_support; install_test) 2> "$root/err"; then exit 1; fi
grep -q 'NVRAM read failed: rc_support' "$root/err"
[ ! -e "$service" ] && [ ! -e "$addon" ] || exit 1
# Existing add-on, including an early exit, plus old installer symlinks.
printf '#!/bin/sh\nexit 0\n' > "$scripts/post-mount"
chmod 750 "$scripts/post-mount"
cp "$scripts/post-mount" "$root/before"
ln -s tailscale-merlin "$scripts/services-start"
ln -s /unrelated "$scripts/unmount"
if install_test 2> "$root/err"; then exit 1; fi
grep -q 'Unrecognised hook link' "$root/err"
[ -L "$scripts/services-start" ] && cmp "$scripts/post-mount" "$root/before" || exit 1
rm "$scripts/unmount"
# The same /jffs check applies before storage selection and at service startup.
for mount in 'ext4 ro' 'tmpfs rw'; do
    echo "/dev/mmcblk0p3 /jffs $mount,relatime" > "$root/proc/mounts"
    if install_test 2> "$root/err"; then exit 1; fi
    grep -q 'JFFS not writable' "$root/err"
done
echo '/dev/mmcblk0p3 /jffs ext4 rw,relatime' > "$root/proc/mounts"
install_test
grep -Fq '<div class="credit">Tailscale integration provided by ' "$web/Tailscale_Merlin.asp"
sed 's/ext4 rw/ext4 ro/' "$root/proc/mounts" > "$root/readonly"
mv "$root/readonly" "$root/proc/mounts"
if "$service" check 2> "$root/err"; then exit 1; fi
grep -q 'JFFS not mounted' "$root/err"
sed 's/ext4 ro/ubifs rw/' "$root/proc/mounts" > "$root/writable"
mv "$root/writable" "$root/proc/mounts"
# An older release's links can cause third-party lines to land in the service.
mv "$scripts/services-start" "$root/start"
ln -s tailscale-merlin "$scripts/services-start"
cp -p "$service" "$root/unmodified"
echo 'echo unrelated' >> "$scripts/services-start"
if install_test 2> "$root/err"; then exit 1; fi
grep -q 'old hook links' "$root/err"
grep -Fxq 'echo unrelated' "$service"
mv "$root/unmodified" "$service"
install_test
cmp "$root/start" "$scripts/services-start"
# Normal install replaces the released sidebar in place. If someone has
# changed it, warn on the installer's stderr and leave their changes alone.
cp "$menu" "$root/current-menu"
sed '1r tests/menu-v1.js' "$root/stock" > "$menu"
install_test 2> "$root/err"
if grep -Fq 'Could not safely update' "$root/err"; then exit 1; fi
cmp "$root/current-menu" "$menu"
sed 's/var dots/var edited/' "$root/current-menu" > "$menu"
cp "$menu" "$root/edited-menu"
install_test 2> "$root/err"
grep -Fq 'Could not safely update' "$root/err"
cmp "$root/edited-menu" "$menu"
cat "$root/current-menu" > "$menu"
# Recognise the original ARM64 service header on upgrade.
sed 's/^# Asuswrt-Merlin\. Install/# Asuswrt-Merlin, ARM64. Install/' "$service" > "$root/old-service"
cat "$root/old-service" > "$service"
install_test
grep -q '^# Asuswrt-Merlin\. Install' "$service"
# A legacy installation is native. Only a 32-bit shell on ARM64 proves both builds work.
jq -e '.bits == ""' "$web/tailscale-merlin.asp" >/dev/null
(export SHELL_CLASS=1; install_test)
jq -e '.bits == "64"' "$web/tailscale-merlin.asp" >/dev/null
(export TEST_MACHINE=armv7l SHELL_CLASS=1; install_test)
jq -e '.bits == ""' "$web/tailscale-merlin.asp" >/dev/null
# Retain the selected architecture and still verify the entire USB manifest.
cp "$state/current" "$root/legacy"
sed '1s/$/ arm/' "$root/legacy" > "$state/current"
(export SHELL_CLASS=1; install_test)
jq -e '.bits == "32"' "$web/tailscale-merlin.asp" >/dev/null
sed '1s/$/ arm64/' "$root/legacy" > "$state/current"
if TEST_MACHINE=armv7l "$service" check 2> "$root/err"; then exit 1; fi
grep -q 'Invalid or incompatible Tailscale architecture' "$root/err"
sed '1s/$/ invalid/' "$root/legacy" > "$state/current"
if "$service" check 2> "$root/err"; then exit 1; fi
grep -q 'Invalid or incompatible Tailscale architecture' "$root/err"
sed '1s/$/ arm/' "$root/legacy" > "$state/current"
for name in services-start services-stop unmount post-mount service-event-end; do
    path=$scripts/$name
    [ -x "$path" ] && [ ! -L "$path" ] && [ "$(grep -Fc " hook $name " "$path")" -eq 1 ] || exit 1
done
# A manual refresh writes a status snapshot without starting the service.
rm "$web/tailscale-merlin.asp"
: > "$root/started"
"$scripts/service-event-end" start tailscalestatus
for i in 1 2 3 4 5; do
    [ ! -f "$web/tailscale-merlin.asp" ] || break
    sleep 1
done
jq -e '.time > 0 and .state == "Running" and .migrationTarget == "flash"' "$web/tailscale-merlin.asp" >/dev/null
[ ! -s "$root/started" ]
# The actual service should react only to our selected USB volume.
: > "$root/started"
"$scripts/post-mount" "$root/tmp/mnt/Other"
[ ! -s "$root/started" ]
"$scripts/post-mount" "$root/tmp/mnt/USB"
grep -Fxq started "$root/started"
# A restart stops the old daemon only once the USB binaries are verified.
: > "$root/started"
"$service" restart
grep -Fxq started "$root/started"
[ ! -e "$web/tailscale-merlin.asp" ]
# A different volume at the same mount point or either modified executable
# must block startup before the daemon is invoked.
: > "$root/started"
if USB_ID=dead "$service" start 2> "$root/err"; then exit 1; fi
grep -q 'Selected ext4 USB volume' "$root/err"
for binary in "$base/a/tailscale" "$base/a/tailscaled"; do
    cp "$binary" "$root/original"
    echo corrupt > "$binary"
    touch "$web/tailscale-merlin.asp"
    if "$service" restart 2> "$root/err"; then exit 1; fi
    [ -e "$web/tailscale-merlin.asp" ]
    grep -q 'USB binary checksum mismatch' "$root/err"
    mv "$root/original" "$binary"
done
[ ! -s "$root/started" ]
# Simulate a second add-on installing later. Preserve its exact arguments,
# even if our command fails, and its content after uninstall.
printf '%s\n' 'printf "%s\n" "$@" > "$ROOT/other" # unrelated' >> "$scripts/unmount"
cp "$scripts/unmount" "$root/after"
mv "$service" "$root/real"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "$ROOT/args"\nexit 1\n' > "$service"
chmod 700 "$service"
"$scripts/unmount" '/tmp/mnt/Drive Name'
printf 'hook\nunmount\n/tmp/mnt/Drive Name\n' | cmp - "$root/args"
grep -Fxq '/tmp/mnt/Drive Name' "$root/other"
"$scripts/post-mount" 'A B'
printf 'hook\npost-mount\nA B\n' | cmp - "$root/args"
mv "$root/real" "$service"
# Cancel and checksum failure must not remove hooks, credentials or binaries.
# Neither an empty line nor an invalid answer should confirm or cancel.
printf '\ninvalid\nn\n' > "$root/dev/tty"
if "$service" uninstall > "$root/out"; then exit 1; fi
[ "$(grep -Fo '[y/n]' "$root/out" | wc -l)" -eq 3 ]
grep -q Cancelled "$root/out"
echo y > "$root/dev/tty"
echo corrupt > "$base/a/tailscale"
if "$service" uninstall > "$root/out" 2> "$root/err"; then exit 1; fi
grep -q 'USB binary checksum mismatch' "$root/err"
cmp "$root/after" "$scripts/unmount"
[ -f "$state/tailscaled.state" ]
echo client > "$base/a/tailscale"
mkdir "$base/b"
echo alternate > "$base/b/tailscaled"
touch "$base/unrelated" "$state/last-check" "$state/received" "$web/user1.asp"
# A second add-on modified the shared menu after us.
echo '// other add-on' >> "$menu"
{ cat "$root/stock"; echo '// other add-on'; } > "$root/expected"
profile=$state/profile-data/a19e
mkdir -p "$profile/netmap-cache" "$state/profile-data/b123/netmap-cache"
touch "$state/profile-data/b123/netmap-cache/unrelated"
mkdir -p "$profile/favorites" "$profile/service-client-prefs" "$state/dns-cache" "$state/files/empty" "$state/files/inbox"
touch "$profile/favorites/6661766f7269746573" "$profile/service-client-prefs/736572766963652d636c69656e742d7072656673"
touch "$state/dns-cache/dns-controlplane.tailscale.com.json" "$state/files/inbox/photo"
ln -s "$root" "$state/profile-data/dead"
mkdir "$root/favorites"
touch "$root/favorites/6661766f7269746573"
run=$root/var/run/tailscale-merlin
forward=$root/proc/sys/net/ipv4/ip_forward
mkdir -p "${forward%/*}"
echo 1 > "$forward"
owned_startup() {
    printf '#!/bin/sh\n# Created by tailscale-merlin\necho 1 > %s # tailscale-merlin\n' "$forward" > "$scripts/init-start"
    chmod 755 "$scripts/init-start"
}
owned_startup
printf 'Y\n\n' > "$root/dev/tty"
"$addon/uninstall.sh" > "$root/out"
grep -Fxq "Left unrecognised files in $state for you to review." "$root/out"
if grep -q Reboot "$root/out"; then exit 1; fi
cmp "$root/expected" "$menu"
cmp "$root/expected" "$root/tmp/menuTree.js"
[ "$(cat "$forward")" = 0 ]
[ -L "$state/profile-data/dead" ]
for f in "$profile" "$state/dns-cache" "$state/files/empty" "$run/forwarding" "$scripts/init-start" "$service" "$addon" "$base/a" "$base/b" "$state/current" "$state/last-check" "$state/tailscaled.state" \
         "$web/Tailscale_Merlin.asp" "$web/tailscale-merlin.asp" "$scripts/services-start" \
         "$scripts/services-stop" "$scripts/service-event-end"; do
    [ ! -e "$f" ] && [ ! -L "$f" ] || exit 1
done
for f in "$state/profile-data/b123/netmap-cache/unrelated" "$state/files/inbox/photo" "$root/favorites/6661766f7269746573" "$base/unrelated" "$state/received" "$web/user1.asp"; do [ -f "$f" ]; done
cmp "$root/before" "$scripts/post-mount"
[ "$(ls -ld "$scripts/post-mount" | cut -c1-10)" = '-rwxr-x---' ]
sed '/tailscale-merlin/d' "$root/after" | cmp - "$scripts/unmount"
grep -Fxq 'd TailscaleStatus' "$root/jobs"
if grep -q '^a TailscaleStatus ' "$root/jobs"; then exit 1; fi
grep -Fxq "a TailscaleLog * * * * * $service rotate-log" "$root/jobs"
grep -Fxq 'd TailscaleLog' "$root/jobs"
grep -Fxq 'd TailscaleUpdate' "$root/jobs"
# Keeping our command, removing it in Router mode, and respecting TAILMON.
for scenario in keep unknown router unmarked; do
    seed
    install_test
    echo 1 > "$forward"
    echo y > "$root/dev/tty"
    export MODE=3
    case $scenario in
        keep) export PSTA=0; owned_startup; echo n >> "$root/dev/tty";;
        unknown) MODE=2; owned_startup;;
        router) MODE=1; owned_startup;;
        unmarked) printf '#!/bin/sh\necho 1 > %s\n' "$forward" > "$scripts/init-start";;
    esac
    "$service" uninstall > "$root/out"
    case $scenario in
        keep) grep -Fq '[Y/n]' "$root/out"; grep -Fq '# tailscale-merlin' "$scripts/init-start";;
        unknown) grep -Fq '# tailscale-merlin' "$scripts/init-start";;
        router) [ ! -e "$scripts/init-start" ];;
        unmarked) grep -Fxq "echo 1 > $forward" "$scripts/init-start";;
    esac
    [ ! -e "$service" ] && [ "$(cat "$forward")" = 1 ] || exit 1
done
[ ! -e "$root/wrong-shell" ]

# A separately managed daemon using the standard socket. Simulate Linux's
# listening socket and file descriptors with a regular file and symlink.
socket=$root/var/run/tailscale/tailscaled.sock
mkdir -p "${socket%/*}" "$root/proc/42/fd" "$root/proc/net"
touch "$socket"
echo 'Uid: 0 0 0 0' > "$root/proc/42/status"
echo "a b c 00010000 0001 01 123 $socket" > "$root/proc/net/unix"
echo '42 43' > "$root/pids"
if install_test 2> "$root/err"; then exit 1; fi
echo 42 > "$root/pids"
if install_test 2> "$root/err"; then exit 1; fi
ln -s 'socket:[123]' "$root/proc/42/fd/9"
echo n > "$root/dev/tty"
if install_test 2> "$root/err"; then exit 1; fi
grep -q 'Installation cancelled' "$root/err"
[ ! -e "$addon" ] && [ ! -e "$service" ] || exit 1
: > "$root/jobs"
: > "$root/started"
echo y > "$root/dev/tty"
install_test
[ "$(cat "$addon/external")" = "$socket" ]
grep -Fq '<div class="credit">Tailscale WebUI provided by ' "$web/Tailscale_Merlin.asp"
[ ! -e "$addon/flash.sh" ] && [ ! -e "$addon/migrate.sh" ] || exit 1
jq -e '.external and .networking=="Kernel" and .storage=="Existing installation"' "$web/tailscale-merlin.asp" >/dev/null
for op in update start stop restart migrate repair cli; do
    if "$service" "$op" 2> "$root/err"; then exit 1; fi
done
for op in restore restart; do
    if "$addon/ui.sh" "$op" 2> "$root/err"; then exit 1; fi
done
rm "$root/pids"
install_test
jq -e '.external and .state=="Unavailable"' "$web/tailscale-merlin.asp" >/dev/null
echo 42 > "$root/pids"
"$addon/ui.sh" status
jq -e '.external and .state=="Running"' "$web/tailscale-merlin.asp" >/dev/null
"$service" uninstall > "$root/out"
[ ! -e "$addon" ] && [ ! -e "$service" ] && [ ! -s "$root/started" ] || exit 1
grep -Fxq 'd TailscaleStatus' "$root/jobs"
if grep -q '^a ' "$root/jobs"; then exit 1; fi
[ -e "$socket" ] && [ ! -e "$state/current" ] && [ "$(cat "$forward")" = 1 ] || exit 1
cmp "$root/before" "$scripts/post-mount"

# Even on the standard socket, the Entware executable identifies its owner.
mkdir -p "$root/opt/bin"
touch "$root/opt/bin/tailscaled"
ln "$root/opt/bin/tailscaled" "$root/proc/42/exe"
install_test
[ "$(cat "$addon/external")" = entware ]
jq -e '.storage=="Entware"' "$web/tailscale-merlin.asp" >/dev/null
# An external daemon survives uninstall. Preserve its forwarding even when
# we created the command, unless we can confirm it has no IPv4 routes.
owned_startup
touch "$root/active-route"
"$service" uninstall > "$root/out"
[ -e "$scripts/init-start" ] && [ "$(cat "$forward")" = 1 ] || exit 1
rm "$root/active-route"
install_test
MODE=1 "$service" uninstall > "$root/out"
[ ! -e "$scripts/init-start" ] && [ "$(cat "$forward")" = 1 ] || exit 1
install_test
owned_startup
printf 'y\n\n' > "$root/dev/tty"
"$service" uninstall > "$root/out"
grep -Fq '[Y/n]' "$root/out"
[ "$(cat "$forward")" = 0 ] && [ ! -e "$scripts/init-start" ] || exit 1
install_test
owned_startup
echo 1 > "$forward"
echo y > "$root/dev/tty"
rm "$root/proc/42/exe"
"$addon/ui.sh" status
jq -e '.external and .state=="Unavailable"' "$web/tailscale-merlin.asp" >/dev/null
"$service" uninstall > "$root/out"
[ -e "$root/opt/bin/tailscaled" ]
[ -e "$scripts/init-start" ] && [ "$(cat "$forward")" = 1 ] || exit 1
