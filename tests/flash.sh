#!/bin/sh
# Real flash transactions with tiny files instead of loop devices or a daemon.
set -eu
if [ "$#" = 0 ]; then
    t=${TMPDIR:-/tmp}/test-flash-$$
    mkdir -m 700 "$t"
    trap 'rm -rf "$t"' EXIT
    mkdir "$t/state" "$t/run"
    sed -e 's@/dev/tty@"$t/answer"@g' -e 's@/proc/mounts@"$t/mounts"@g' flash.sh > "$t/flash.sh"
    sed -e 's@/dev/tty@"$t/answer"@g' -e 's@/proc/sys/kernel/random/uuid@"$t/token"@' migrate.sh > "$t/migrate.sh"
    sed -n '/^manifest() {/,/^space() /p' tailscale-merlin > "$t/usb.sh"
    # Simulate a router with SquashFS/XZ and loop devices, keeping the real space checks.
    sed -e 's/if ! grep -qw squashfs .*; then/if false; then/' \
        -e 's/elif \[ -r \/proc\/config.gz .*; then/elif false; then/' "$t/flash.sh" > "$t/with-loops"
    mv "$t/with-loops" "$t/flash.sh"
    echo marker > "$t/token"
    # Start a fresh shell for each service call (including its EXIT trap).
    invoke() {
        if [ -n "${ASH:-}" ]; then busybox ash "$0" "$t" "$1"; else /bin/sh "$0" "$t" "$1"; fi
    }
    expect_failure() {
        if invoke "$1" > "$t/output" 2>&1; then echo "Unexpected success: $1"; exit 1; fi
        grep -Fq "$2" "$t/output" || { cat "$t/output"; exit 1; }
    }
    echo 'flash /jffs ubifs rw,relatime' > "$t/mounts"
    invoke estimate-ubifs
    echo '/dev/mmcblk0p3 /jffs ext4 rw,relatime' > "$t/mounts"
    invoke estimate-ext4
    invoke assets-arm64
    invoke assets-arm
    invoke dual-assets-arm64
    invoke dual-assets-arm
    # Migration sources flash.sh again, so reapply the hardware stubs too.
    sed -n '/^ram_ready() /,/^detach() /p' "$0" >> "$t/flash.sh"
    echo 'flash /jffs jffs2 rw,relatime' > "$t/mounts"
    invoke estimate-new
    # Each choice must satisfy the update reserve as well as the install size.
    echo 3 > "$t/answer"
    expect_failure install '32-bit installation not available'
    expect_failure dual-low 'Both unavailable: Insufficient free flash'
    if grep -Eq '^$|6 MiB must remain' "$t/output"; then exit 1; fi
    expect_failure dual-zero '32-bit unavailable: At least 6 MiB must remain'
    grep -Eq 'During updates +-2.5 MiB +0.0 MiB' "$t/output"
    grep -q '64-bit unavailable: Insufficient free flash' "$t/output"
    expect_failure dual-short 'Both unavailable: At least 6 MiB must remain'
    echo 2 > "$t/answer"
    expect_failure dual-tight '64-bit unavailable: At least 6 MiB must remain'
    awk '/^$/ {blank++} /64-bit unavailable/ {if (blank!=1) exit 1} END {if (blank!=2) exit 1}' "$t/output"
    grep -q '3. Internal flash (32-bit, recommended)' "$t/output"
    [ ! -e "$t/state/current" ]
    invoke dual > "$t/output"
    if grep -Eq '^$|6 MiB must remain' "$t/output"; then exit 1; fi
    grep -q '2. Internal flash (64-bit, recommended)' "$t/output"
    grep -q '3. Internal flash (32-bit, uses less space)' "$t/output"
    grep -Eq 'After installation +11.7 MiB +12.9 MiB' "$t/output"
    grep -Eq 'During updates +7.2 MiB +9.8 MiB' "$t/output"
    grep -qx 'a flash arm64' "$t/state/current"
    invoke remove
    rm "$t/state/current"
    echo 3 > "$t/answer"
    invoke dual-tight > "$t/output"
    grep -qx 'a flash arm' "$t/state/current"
    invoke start
    expect_failure unhealthy 'Previous Tailscale version restored'
    grep -qx 'a flash arm' "$t/state/current"
    invoke upgrade
    grep -qx 'b flash arm' "$t/state/current"
    rm "$t/state/flash/cli.sqfs"
    invoke repair-arm
    mkdir "$t/USB drive"
    echo y > "$t/answer"
    invoke move > "$t/output"
    grep -qx 'a abcd arm' "$t/state/current"
    invoke move > "$t/output"
    grep -qx 'a flash arm' "$t/state/current"
    rmdir "$t/USB drive"
    invoke remove
    rm "$t/state/current"
    echo 0 > "$t/answer"
    expect_failure install 'Installation cancelled.'
    echo 2 > "$t/answer"
    expect_failure install-large 'Insufficient space for safe updates'
    [ ! -e "$t/state/flash" ] && [ ! -e "$t/state/current" ] || exit 1
    invoke install > "$t/output"
    [ "$(grep -c 'Estimated after installation:' "$t/output")" -eq 1 ]
    awk '/This space is shared/ {warned=1} /Selection:/ {seen=warned} END {exit !seen}' "$t/output"
    if grep -Fq '[y/n]' "$t/output"; then exit 1; fi
    echo y > "$t/answer"
    cp "$t/state/current" "$t/initial"
    invoke start
    invoke restart
    grep -qx a "$t/running"
    expect_failure low 'Not enough free'
    cp "$t/state/flash/a.sqfs" "$t/copy"
    expect_failure corrupt 'Cannot verify or mount'
    grep -qx a "$t/running"
    cp "$t/copy" "$t/state/flash/a.sqfs"
    expect_failure unhealthy 'Previous Tailscale version restored'
    cmp "$t/initial" "$t/state/current"
    grep -qx a "$t/running"
    grep -qx original "$t/state/flash/cli.sqfs"
    [ ! -e "$t/state/flash/b.sqfs" ]
    invoke upgrade
    grep -qx 'b flash arm64' "$t/state/current"
    grep -qx b "$t/running"
    grep -qx upgraded "$t/state/flash/cli.sqfs"
    [ ! -e "$t/state/flash/a.sqfs" ]
    # Reboot after the CLI was deleted, on either side of the commit.
    for slot in b a; do
        if [ "$slot" = a ]; then
            cp "$t/initial" "$t/state/current"
            echo original > "$t/state/flash/a.sqfs"
            echo candidate > "$t/state/flash/b.sqfs"
        fi
        rm -f "$t/running" "$t/state/flash/cli.sqfs"
        echo partial > "$t/state/flash/cli.sqfs.new"
        invoke start
        grep -qx "$slot" "$t/running"
        [ ! -e "$t/state/flash/cli.sqfs.new" ]
        expect_failure bad-repair 'Recovered CLI checksum mismatch'
        [ ! -e "$t/state/flash/cli.sqfs" ]
        invoke repair
        cmp "$t/state/flash/$slot.sqfs" "$t/state/flash/cli.sqfs"
    done
    # Moving off nearly full flash needs no compression or update headroom.
    mkdir "$t/USB drive"
    echo identity > "$t/state/tailscaled.state"
    touch -t 202301010000 "$t/state/current"
    cp -p "$t/state/current" "$t/old"
    echo n > "$t/answer"
    expect_failure move 'Cancelled.'
    grep -Fq "Move Tailscale from internal flash to $t/USB drive? [y/n]" "$t/output"
    cmp "$t/old" "$t/state/current"
    echo y > "$t/answer"
    expect_failure fail-move 'Previous Tailscale installation restored'
    cmp "$t/old" "$t/state/current"
    disk="$t/USB drive/.tailscale"
    [ ! -e "$disk" ]
    invoke move-low > "$t/output"
    grep -qx 'a abcd arm64' "$t/state/current"
    invoke estimate-move
    [ ! -e "$t/state/flash" ] && [ ! -e "$disk/.moving" ] || exit 1
    # Reboot before committing the move to flash: keep USB, remove the trial.
    mkdir "$t/state/flash"; echo candidate > "$t/state/flash/a.sqfs"
    echo 'abcd marker' > "$t/state/moving"; echo marker > "$disk/.moving"
    invoke cleanup
    [ ! -e "$disk/.moving" ] && [ ! -e "$t/state/flash" ] || exit 1
    grep -qx original "$disk/a/tailscaled"
    echo n > "$t/answer"
    expect_failure move 'Cancelled.'
    grep -Fq 'Move Tailscale to internal flash? [y/n]' "$t/output"
    [ ! -e "$t/state/flash" ] && [ ! -e "$t/state/moving" ] || exit 1
    grep -qx 'a abcd arm64' "$t/state/current"
    echo y > "$t/answer"
    expect_failure fail-move 'Previous Tailscale installation restored'
    [ ! -e "$t/state/flash" ]
    grep -qx 'a abcd arm64' "$t/state/current"
    grep -qx original "$disk/a/tailscale"
    invoke move > "$t/output"
    cmp "$t/old" "$t/state/current"
    [ ! "$t/state/current" -nt "$t/old" ]
    grep -qx identity "$t/state/tailscaled.state"
    [ ! -e "$disk" ]
    # After a power cut, the old drive might not be mounted at boot.
    mkdir -p "$disk/a"; echo stale > "$disk/a/tailscaled"
    echo 'abcd marker' > "$t/state/moving"; echo marker > "$disk/.moving"
    invoke late
    [ -f "$t/state/moving" ] && [ -f "$disk/a/tailscaled" ] || exit 1
    invoke cleanup
    [ ! -e "$disk" ] && [ ! -e "$t/state/moving" ] || exit 1
    # A volume with an unrelated directory must not lose any files.
    mkdir -p "$disk/a"; echo unrelated > "$disk/a/tailscaled"
    echo 'abcd marker' > "$t/state/moving"; echo other > "$disk/.moving"
    invoke cleanup 2> "$t/output"
    grep -q 'marker missing or changed' "$t/output"
    grep -qx unrelated "$disk/a/tailscaled"
    grep -qx other "$disk/.moving"
    invoke remove
    [ ! -e "$t/state/flash" ]
    exit 0
fi

t=$1; scenario=$2; run=$t/run; state=$t/state; self=/bin/true; addon=$t
native_arch=arm64
. "$t/usb.sh"
case $scenario in
    assets-arm|dual-assets-arm) ts_arch=arm;;
    *) if [ -f "$state/current" ]; then read_installation; else ts_arch=$native_arch; fi;;
esac
. "$t/migrate.sh"
. "$t/flash.sh"
log() { echo "$*" >&2; }
fail() { log "$*"; exit 1; }
sync() { :; }
usb_list() { :; }
choose_usb() { uuid=abcd; }
find_usb() { usb="$t/USB drive"; base=$usb/.tailscale; [ "$scenario:$uuid" != late:abcd ] && [ "$uuid" = abcd ]; }
space() { :; }
dual_arch() { case $scenario in dual*) return 0;; *) return 1;; esac; }
asset=${scenario#dual-}
if [ "$asset" = assets-arm ] || [ "$asset" = assets-arm64 ]; then
    case $asset in
        assets-arm) expected=armv7;;
        assets-arm64) expected=arm64;;
    esac
    curl() {
        case $* in *"/mksquashfs-$expected -o "*) ;; *) exit 1;; esac
        echo untrusted > "$work/mksquashfs"
    }
    mkdir -p "$work"
    if (fetch_packer) > "$t/output" 2>&1; then exit 1; fi
    target=
    if dual_arch; then target=" for $expected"; fi
    grep -Fxq "Downloading mksquashfs-minimal $packer_version$target..." "$t/output"
    grep -q 'mksquashfs checksum mismatch' "$t/output"
    rm "$work/mksquashfs"
    exit 0
fi
ram_ready() { :; }
free_kb() {
    case $scenario in
        low|move-low|dual-low) echo 1024;;
        dual-zero) echo 35998;;
        dual-short) echo 40000;;
        dual-tight) echo 43000;;
        *) echo 46000;;
    esac
}
df() { echo header; echo 'flash 48128 2128 46000'; }
download_initial() { echo original > "$1/tailscaled"; echo original > "$1/tailscale"; }
fetch_packer() { echo tool > "$work/mksquashfs"; packer_sha=$(sha256 "$work/mksquashfs"); }
pack() { cp "$work/$1" "$work/$1.sqfs"; }
make_images() {
    version=1.2.3
    pack tailscale; pack tailscaled
    new_dimg=$(sha256 "$work/tailscaled"); new_daemon=$new_dimg
    new_cimg=$(sha256 "$work/tailscale"); new_cli=$new_cimg
    dsize=1; csize=1
    if [ "$scenario" = install-large ]; then dsize=20000; fi
}
attach() {
    verified "$1" "$3" && verified "$1" "$5" || return 1
    mkdir -p "$2"; cp "$1" "$2/$4"
}
detach() { rm -f "$1/tailscaled" "$1/tailscale"; }
signed_update() { echo upgraded > "$1/tailscale"; echo upgraded > "$1/tailscaled"; }
health_snapshot() { echo '{"state":"Running","warnings":[]}'; }
wait_healthy() {
    if [ "$scenario" = fail-move ]; then [ "$1" = "$active" ]; else [ "$scenario:${1##*/}" != unhealthy:b ]; fi
}
save_log() { :; }
start() {
    if [ "$scenario" = restart ]; then [ ! -e "$t/running" ] || exit 1; fi
    echo "${1##*/}" > "$t/running"
}
stop() { rm -f "$t/running"; }
running() { pid=42; [ -f "$t/running" ]; }
readlink() { echo "$base/$(cat "$t/running")/tailscaled"; }
curl() { case $* in *"/tailscale_1.2.3_$ts_arch.tgz -o "*) ;; *) exit 1;; esac; }
tar() {
    [ "$3" = "tailscale_1.2.3_$ts_arch/tailscale" ] || exit 1
    if [ "$scenario" = bad-repair ]; then echo untrusted; else cat "$images/$slot.sqfs"; fi
}
case $scenario in
    estimate-*)
        # 1000 + 500 KiB installed; two 1000 KiB daemons during the update.
        flash_estimate 1000 500 >/dev/null
        case $scenario in
            estimate-ubifs|estimate-ext4) [ "$installed:$peak" = 2185:2700 ];;
            estimate-new)   [ "$installed:$peak" = 2170:2680 ];;
            estimate-move)  [ "$installed:$peak" = 2042:2552 ];;
        esac
        exit 0;;
esac
case $scenario in install|install-large|dual*) choose_storage; exit 1;; esac
if [ "$scenario" = repair-arm ]; then [ "$ts_arch:$packer_arch" = arm:armv7 ]; fi
case $scenario in
    late|cleanup) finish_move defer;;
    move|move-low|fail-move)
        if [ "$uuid" = flash ]; then flash_service migrate
        else find_usb; active=$base/$slot; migrate "$active"; fi;;
    start|restart) flash_service "$scenario";;
    remove) flash_remove;;
    repair|repair-arm|bad-repair) flash_service repair;;
    corrupt) echo corrupt >> "$images/$slot.sqfs"; flash_service restart;;
    *) flash_service update;;
esac
