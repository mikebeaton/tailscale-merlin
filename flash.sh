# Internal storage only. Sourced by tailscale-merlin with the service lock held.
images=$state/flash
base=$run/flash
work=$run/stage
packer=$images/mksquashfs
flash_arch() {
    ts_arch=$1
    case $ts_arch in
        arm64)
            packer_arch=arm64
            packer_version=v4.7.5-1
            packer_sha=3d97489c3833a7d784d283c173c0e8a95baadd4bf49cc2d00091a840466f86b1
            daemon_kib=18608 cli_kib=14152;;
        arm)
            packer_arch=armv7
            packer_version=v4.7.5-2
            packer_sha=a43ddf92648a2b6cd92bb3568f11affb06459a59a9e7ed79f54051465d984f85
            daemon_kib=17332 cli_kib=14172;;
    esac
}
flash_arch "$ts_arch"
reserve=6144 # KiB kept free for Merlin and other add-ons, even during updates
# SquashFS images used ~1.7% extra on JFFS2. Keep 3% for UBIFS and ext4.
if grep -q ' /jffs jffs2 ' /proc/mounts; then overhead=2; else overhead=3; fi

sha256() {
    digest=$(openssl dgst -sha256 -r "$1") || return 1
    echo "${digest%% *}"
}
verified() {
    [ -f "$1" ] && [ ! -L "$1" ] && [ -n "$2" ] && [ "$(sha256 "$1")" = "$2" ]
}
kib() { echo $(( ($(wc -c < "$1") + 1023) / 1024 )); }
cost() { echo $(( ($1 * (100 + overhead) + 99) / 100 )); }
flash_free() { free_kb "$state"; }
flash_error() {
    echo "$1" > "$run/storage-error"
    fail "$1"
}
require_space() {
    [ "$(flash_free)" -ge $((reserve + $1)) ] || flash_error 'Not enough free internal flash. Free space on /jffs or move to USB.'
}
ram_ready() {
    df -Pk "$run" | awk 'NR==2 {ok=($1=="tmpfs" && $4>=204800)} END{exit !ok}' &&
        awk '/^MemAvailable:/ {ok=($2>=262144)} END{exit !ok}' /proc/meminfo
}
flash_estimate() {
    # USB installations already have the integration scripts and state on flash.
    fixed=512 # KiB for mksquashfs
    if [ ! -f "$state/current" ]; then fixed=$((fixed + 128)); fi
    free=${3:-$(free_kb /jffs)}
    installed=$(( $(cost $(($1 + $2))) + fixed ))
    peak=$(( $(cost $(($1 * 2))) + fixed ))
    if [ "$installed" -gt "$peak" ]; then peak=$installed; fi
}
show_flash_estimate() {
    total=$(df -Pk /jffs | awk 'NR==2 {print $2+0}')
    awk -v total="$total" -v free="$free" -v used="$installed" -v peak="$peak" -v used32="${1:-}" -v peak32="${2:-}" 'BEGIN {
        printf "     Internal flash: %.1f MiB free of %.1f MiB\n", free/1024,total/1024
        if (used32) {
            printf "     Estimated free space      64-bit      32-bit\n"
            printf "       After installation  %6.1f MiB  %6.1f MiB\n", (free-used)/1024,(free-used32)/1024
            printf "       During updates      %6.1f MiB  %6.1f MiB\n", (free-peak)/1024,(free-peak32)/1024
        } else {
            printf "     Estimated after installation: %.1f MiB free (%.1f MiB used by Tailscale)\n", (free-used)/1024,used/1024
            printf "     Estimated during a Tailscale update: %.1f MiB free\n", (free-peak)/1024
        }
    }'
    echo '     This space is shared with Merlin and other add-ons.'
    echo '     Future updates may need more.'
}
reserve_reason="At least $((reserve / 1024)) MiB must remain free during updates."
flash_unavailable() {
    if ! grep -qw squashfs /proc/filesystems || [ ! -b /dev/loop0 ]; then
        echo 'SquashFS and loop devices required.'
    elif [ -r /proc/config.gz ] && ! zcat /proc/config.gz | grep -q '^CONFIG_SQUASHFS_XZ=y$'; then
        echo 'XZ compression not supported by the SquashFS driver.'
    elif [ "$free" -lt "$peak" ]; then
        echo 'Insufficient free flash for installation and safe updates.'
    elif [ "$free" -lt $((peak + reserve)) ]; then
        echo "$reserve_reason"
    elif ! ram_ready; then
        echo 'Need 256 MiB available RAM and 200 MiB free in the RAM filesystem.'
    fi
}
show_unavailable() {
    if [ "$2" = "$reserve_reason" ]; then
        printf '\n     %s: %s\n\n' "$1" "$2"
    elif [ -n "$2" ]; then
        echo "     $1: $2"
    fi
}
choose_storage() {
    # Reclaim only our own uncommitted first-install files before estimating.
    if [ ! -L "$images" ] && [ -f "$images/installing" ]; then
        rm "$images/installing"; remove_images; sync
    fi
    usb_list > "$run/choices"
    echo 'Choose where to install Tailscale:'
    if [ -s "$run/choices" ]; then
        echo '  1. USB drive (ext4, 256 MiB free; must stay permanently connected)'
    else
        echo '  1. USB drive (unavailable: need writable ext4, 256 MiB free and no existing .tailscale directory)'
    fi
    reason32='32-bit installation not available'
    if dual_arch; then
        flash_arch arm
        flash_estimate "$daemon_kib" "$cli_kib"
        used32=$installed peak32=$peak
        reason32=$(flash_unavailable)
        flash_arch arm64
        flash_estimate "$daemon_kib" "$cli_kib" "$free"
        reason=$(flash_unavailable)
        label64=recommended label32='uses less space'
        if [ -n "$reason" ]; then label64=unavailable; label32=recommended; fi
        if [ -n "$reason32" ]; then label32=unavailable; fi
        echo "  2. Internal flash (64-bit, $label64)"
        echo "  3. Internal flash (32-bit, $label32)"
        if [ "$reason" = "$reason32" ]; then
            show_unavailable 'Both unavailable' "$reason"
        else
            show_unavailable '64-bit unavailable' "$reason"
            show_unavailable '32-bit unavailable' "$reason32"
        fi
        show_flash_estimate "$used32" "$peak32"
    else
        echo '  2. Internal flash (compressed, no USB required)'
        flash_estimate "$daemon_kib" "$cli_kib"
        show_flash_estimate
        reason=$(flash_unavailable)
        show_unavailable Unavailable "$reason"
    fi
    echo '  0. Cancel'
    printf 'Selection: '
    IFS= read -r choice </dev/tty || fail 'Run in an interactive SSH session'
    case $choice in
        1) [ -s "$run/choices" ] || fail 'No suitable USB volume';;
        2) [ -z "$reason" ] || fail "$reason"; flash_install; exit 0;;
        3) [ -z "$reason32" ] || fail "$reason32"; flash_arch arm; flash_install; exit 0;;
        *) fail 'Installation cancelled.';;
    esac
}

mounted() { grep -Fq " $1 " /proc/mounts; }
detach() {
    if mounted "$1"; then umount "$1" || fail "Cannot unmount $1"; fi
}
# Check the entire image before exposing it to the kernel, and check the
# executable inside it against the original authenticated program.
attach() {
    verified "$1" "$3" || return 1
    mkdir -p "$2" || return 1
    if ! mounted "$2"; then
        mount -t squashfs -o loop,ro,nosuid,nodev "$1" "$2" || return 1
    fi
    if ! grep -F " $2 squashfs " /proc/mounts | grep -q ' ro,.*nosuid.*nodev' ||
        ! verified "$2/$4" "$5" || [ ! -x "$2/$4" ]; then
        detach "$2"
        return 1
    fi
}
prepare_stage() {
    ram_ready || flash_error 'Insufficient RAM to prepare Tailscale. Free memory and retry.'
    detach "$work/test"
    rm -rf "$work"
    mkdir -m 700 "$work"
    trap 'clear_stage' EXIT
    trap 'exit 1' HUP INT TERM
}
clear_stage() {
    detach "$work/test"
    rm -rf "$work"
}
fetch_packer() {
    packer_target=
    if dual_arch; then packer_target=" for $packer_arch"; fi
    echo "Downloading mksquashfs-minimal $packer_version$packer_target..."
    curl -qfsSL --proto '=https' --proto-redir '=https' --max-time 120 \
        "https://github.com/mikebeaton/mksquashfs-minimal/releases/download/$packer_version/mksquashfs-$packer_arch" -o "$work/mksquashfs"
    verified "$work/mksquashfs" "$packer_sha" || fail 'mksquashfs checksum mismatch'
    chmod 700 "$work/mksquashfs"
}
pack() {
    verified "$packer" "$packer_sha" || fail 'mksquashfs checksum mismatch; rerun the installer'
    # Fixed permissions and timestamps let us recreate the exact CLI image.
    chmod 700 "$work/$1"
    nice -n 10 "$packer" "$work/$1" "$work/$1.sqfs" -noappend -comp xz -b 128K \
        -no-fragments -no-xattrs -all-root -root-mode 700 -repro-time 1700000000 \
        -processors 1 -mem 16M -no-progress > "$work/pack.log"
    attach "$work/$1.sqfs" "$work/test" "$(sha256 "$work/$1.sqfs")" "$1" "$2" || fail "Cannot verify compressed $1"
    detach "$work/test"
}
make_images() {
    version=$("$work/tailscale" version --json | jq -er '.majorMinorPatch | select(test("^[0-9]+[.][0-9]+[.][0-9]+$"))')
    new_daemon=$(sha256 "$work/tailscaled")
    new_cli=$(sha256 "$work/tailscale")
    echo "Compressing and verifying Tailscale $version in RAM (about a minute)..."
    pack tailscaled "$new_daemon"
    pack tailscale "$new_cli"
    new_dimg=$(sha256 "$work/tailscaled.sqfs")
    new_cimg=$(sha256 "$work/tailscale.sqfs")
    dsize=$(kib "$work/tailscaled.sqfs")
    csize=$(kib "$work/tailscale.sqfs")
}
write_verified() {
    require_space "$(cost "$(kib "$1")")"
    cp "$1" "$2.new"
    sync
    verified "$2.new" "$3" || fail "Failed to verify $2 on flash"
    mv -f "$2.new" "$2"
    sync
}
flash_manifest() {
    printf '%s flash %s\n%s %s %s %s %s\n' "$1" "$ts_arch" "$version" "$new_daemon" "$new_cli" "$new_dimg" "$new_cimg"
}
commit_flash() {
    flash_manifest "$1" > "$state/current.new"
    sync
    mv -f "$state/current.new" "$state/current"
    sync
}
remove_images() {
    for item in a.sqfs b.sqfs cli.sqfs mksquashfs; do
        rm -f "$images/$item" "$images/$item.new"
    done
    rmdir "$images" 2>/dev/null || :
}
prepare_flash() {
    fetch_packer
    packer=$work/mksquashfs
    make_images
    flash_estimate "$dsize" "$csize"
    [ "$free" -ge $((peak + reserve)) ] || fail 'Insufficient space for safe updates'
}
write_images() {
    echo 'Saving and verifying compressed programs on internal flash...'
    write_verified "$packer" "$images/mksquashfs" "$packer_sha"
    write_verified "$work/tailscaled.sqfs" "$images/a.sqfs" "$new_dimg"
    write_verified "$work/tailscale.sqfs" "$images/cli.sqfs" "$new_cimg"
}
flash_install() {
    prepare_stage
    download_initial "$work"
    prepare_flash
    mkdir -p "$state"
    [ ! -L "$images" ] || fail 'Unexpected flash directory link'
    mkdir "$images"
    trap 'if [ ! -e "$state/current" ]; then rm -f "$images/installing"; remove_images; fi; clear_stage' EXIT
    touch "$images/installing"
    write_images
    commit_flash a
    rm "$images/installing"
}

mount_cli() {
    attach "$images/cli.sqfs" "$base/cli" "$cimg" tailscale "$cli_sha"
}
# A power cut can leave the committed daemon without its CLI. Recover only
# the matching program; never trust a checksum supplied with this download.
repair_cli() {
    echo 'Restoring the matching Tailscale CLI...' > "$run/storage-error"
    prepare_stage
    pkg=tailscale_${installed_version}_$ts_arch
    curl -qfsSL --proto '=https' --proto-redir '=https' --max-time 180 \
        "https://pkgs.tailscale.com/stable/$pkg.tgz" -o "$work/recover.tgz" || flash_error 'CLI recovery download failed. Run the update command to retry.'
    tar -xzOf "$work/recover.tgz" "$pkg/tailscale" > "$work/tailscale"
    verified "$work/tailscale" "$cli_sha" || flash_error 'Recovered CLI checksum mismatch.'
    pack tailscale "$cli_sha"
    verified "$work/tailscale.sqfs" "$cimg" || flash_error 'Recovered CLI image checksum mismatch.'
    detach "$base/cli"
    rm -f "$images/cli.sqfs"
    write_verified "$work/tailscale.sqfs" "$images/cli.sqfs" "$cimg"
    mount_cli || flash_error 'Cannot mount recovered CLI.'
    rm -f "$run/storage-error"
    log 'Restored Tailscale CLI'
}
retire() {
    detach "$base/$1"
    rm -f "$images/$1.sqfs" "$images/$1.sqfs.new"
}
# Only remove the other slot after validating the committed one. Never
# interpret an incomplete manifest or an untested image as a new version.
reconcile() {
    retire "$next"
    rm -f "$state/current.new" "$images/cli.sqfs.new" "$images/installing" "$images/mksquashfs.new"
}
rollback_flash() {
    trap - EXIT
    trap '' HUP INT TERM
    # A signal can arrive between the manifest rename and clearing this trap.
    read -r committed medium arch < "$state/current"
    if [ "$committed $medium" = "$slot flash" ]; then
        if running && [ "$(readlink "/proc/$pid/exe")" = "$base/$next/tailscaled" ]; then stop; fi
        if ! running; then start "$active"; fi
        retire "$next"
        if ! verified "$images/cli.sqfs" "$cimg"; then
            write_verified "$work/previous.sqfs" "$images/cli.sqfs" "$cimg"
        fi
        mount_cli || flash_error 'Cannot restore previous CLI.'
        wait_healthy "$active" "$before" "$base/cli" || flash_error 'Rollback failed. Check daemon.log.'
        log 'Previous Tailscale version restored'
    fi
    clear_stage
}
flash_update() {
    before=$(health_snapshot "$active" "$base/cli") || fail 'Update skipped: cannot confirm current daemon is online'
    prepare_stage
    cp "$active/tailscaled" "$base/cli/tailscale" "$work/"
    signed_update "$work"
    if cmp -s "$active/tailscaled" "$work/tailscaled" && cmp -s "$base/cli/tailscale" "$work/tailscale"; then
        log 'Already up to date'; return
    fi
    make_images
    # We must fit both daemons during the trial and either complete pair
    # afterwards. Credit only file bytes, not estimated reclaimed overhead.
    old_c=$(kib "$images/cli.sqfs")
    old_d=$(kib "$images/$slot.sqfs")
    require_space $(( $(cost "$dsize") - old_c ))
    require_space $(( $(cost $((dsize+csize))) - old_c - old_d ))
    cp "$images/cli.sqfs" "$work/previous.sqfs"
    verified "$work/previous.sqfs" "$cimg" || fail 'Cannot save previous CLI'
    trap 'rollback_flash' EXIT
    detach "$base/cli"
    rm "$images/cli.sqfs"
    sync
    write_verified "$work/tailscaled.sqfs" "$images/$next.sqfs" "$new_dimg"
    attach "$images/$next.sqfs" "$base/$next" "$new_dimg" tailscaled "$new_daemon" || fail 'Cannot mount new daemon'
    stop
    start "$base/$next"
    if ! wait_healthy "$base/$next" "$before" "$work"; then
        save_log "$run/failed.log" || :
        flash_error 'Update failed its health check. Check failed.log.'
    fi
    commit_flash "$next"
    trap 'clear_stage' EXIT
    retire "$slot"
    sync
    write_verified "$work/tailscale.sqfs" "$images/cli.sqfs" "$new_cimg"
    attach "$images/cli.sqfs" "$base/cli" "$new_cimg" tailscale "$new_cli" || flash_error 'Cannot mount new CLI.'
    record_flash_space "$next"
    rm -f "$run/storage-error"
    log "Updated to $version"
}
flash_stop() {
    stop
    for part in a b cli; do detach "$base/$part"; done
    detach "$work/test"
}
flash_remove() {
    for part in a b cli; do detach "$base/$part"; done
    clear_stage
    rmdir "$base/cli" 2>/dev/null || :
    remove_images
}
record_flash_space() {
    echo /jffs > "$run/volume"
    if [ -f "$images/$1.sqfs" ] && [ -f "$images/cli.sqfs" ]; then
        echo $((reserve + $(cost "$(kib "$images/$1.sqfs")") - $(kib "$images/cli.sqfs"))) > "$run/flash-min"
    fi
}
flash_service() {
    case $slot in a) next=b;; b) next=a;; *) fail 'Invalid flash slot';; esac
    [ ! -L "$images" ] && [ ! -L "$base" ] || fail 'Unexpected flash directory link'
    case $1 in
        stop) flash_stop; return;;
        uninstall) uninstall; return;;
    esac
    active=$base/$slot
    read -r installed_version daemon_sha cli_sha dimg cimg <<VALUES
$(sed -n '2p' "$state/current")
VALUES
    echo "$installed_version" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' || fail 'Invalid flash version'
    for hash in "$daemon_sha" "$cli_sha" "$dimg" "$cimg"; do
        echo "$hash" | grep -Eq '^[0-9a-f]{64}$' || fail 'Invalid flash manifest'
    done
    record_flash_space "$slot"
    attach "$images/$slot.sqfs" "$active" "$dimg" tailscaled "$daemon_sha" || flash_error 'Cannot verify or mount the installed daemon.'
    case $1 in
        check)
            echo 'Using existing Tailscale installation on internal flash.'
            if ! verified "$packer" "$packer_sha"; then
                prepare_stage; fetch_packer
                write_verified "$work/mksquashfs" "$packer" "$packer_sha"
            fi;;
        boot|start|restart)
            if [ "$1" = restart ]; then stop; fi
            rm -f "$run/storage-error"
            start "$active"
            reconcile
            if [ -f "$state/moving" ]; then finish_move defer; fi
            if ! mount_cli; then
                echo 'Tailscale CLI unavailable. Attempting recovery.' > "$run/storage-error"
                nohup "$self" repair 9>&- </dev/null >"$run/repair.log" 2>&1 &
            fi;;
        migrate)
            mount_cli || fail 'Restore the missing CLI with the update command before migrating'
            migrate "$base/cli";;
        cli)
            mount_cli || fail 'Tailscale CLI unavailable; run the update command to repair it'
            shift; exec 9>&-; exec "$base/cli/tailscale" "$@";;
        repair|update)
            reconcile
            if ! mount_cli; then repair_cli; return; fi
            if [ "$1" = update ]; then flash_update; fi;;
    esac
}
