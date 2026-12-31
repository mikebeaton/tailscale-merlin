# Both directions leave current untouched until the new process is healthy.
# The journal identifies the one USB directory involved, not the winner.
begin_move() {
    token=$(cat /proc/sys/kernel/random/uuid)
    [ -n "$token" ] || fail 'Cannot create a migration marker'
    printf '%s %s\n' "$uuid" "$token" > "$state/moving.new"
    sync
    mv "$state/moving.new" "$state/moving"
    sync
    trap 'abort_move' EXIT
    trap 'exit 1' HUP INT TERM
}
mark_usb() {
    [ ! -L "$1" ] && [ ! -e "$1/.moving" ] && [ ! -L "$1/.moving" ] || fail 'Unexpected USB migration marker'
    (set -C; echo "$token" > "$1/.moving")
    sync
}
# Also called at startup after an interrupted move. Never follow the old
# mount path: a different disk could now have the same label.
finish_move() (
    read -r committed medium arch < "$state/current"
    read -r uuid token < "$state/moving"
    [ -n "$token" ] || fail 'Invalid migration marker'
    if [ "$medium" != flash ]; then
        [ "$medium" = "$uuid" ] || fail 'Unexpected USB volume in migration marker'
        . "$addon/flash.sh"
        [ ! -L "$images" ] && [ ! -L "$base" ] || fail 'Unexpected flash directory link'
        flash_remove
    fi
    if ! find_usb; then
        # services-start can precede post-mount. Retry when the disk appears.
        if [ "${1:-}" = defer ]; then exit 0; fi
        log 'Previous USB drive unavailable. Check its .tailscale directory before reusing it.'
    elif [ ! -L "$base" ] && [ -f "$base/.moving" ] && [ ! -L "$base/.moving" ] &&
        [ "$(cat "$base/.moving")" = "$token" ]; then
        if [ "$medium" = flash ]; then remove_slots "$base"; fi
        rm "$base/.moving"
        if [ "$medium" = flash ]; then
            rmdir "$base" 2>/dev/null || log "Left unrecognised files in $base for you to review."
        fi
    elif [ "$medium" = flash ]; then
        log 'USB migration marker missing or changed. Check the old .tailscale directory before reusing it.'
    fi
    sync
    rm -f "$state/moving" "$state/current.new"
)
abort_move() {
    trap - EXIT
    trap '' HUP INT TERM
    if [ "$(head -1 "$state/current")" = "$original" ] && [ "$switching" = yes ]; then
        base=$destination
        if running; then stop; fi
        base=$source
        start "$active"
        wait_healthy "$active" "$before" "$source_cli" migrate || fail 'Could not confirm rollback; check daemon.log'
        log 'Previous Tailscale installation restored'
    fi
    finish_move
    clear_stage
}
confirm_move() {
    printf '%s [y/n] ' "$1"
    IFS= read -r answer </dev/tty || fail 'No answer'
    case $answer in y|Y|yes|Yes|YES) ;; *) fail 'Cancelled.';; esac
}
move_to_flash() {
    . "$addon/flash.sh"
    [ ! -e "$images" ] && [ ! -L "$images" ] || fail "Check existing files in $images"
    flash_estimate "$daemon_kib" "$cli_kib"
    reason=$(flash_unavailable)
    [ -z "$reason" ] || fail "$reason"
    prepare_stage
    cp "$active/tailscale" "$active/tailscaled" "$work/"
    # Check the RAM copies against the trusted manifest before running either.
    verified "$work/tailscale" "$(sed -n '2s/ .*//p' "$state/current")" &&
        verified "$work/tailscaled" "$(sed -n '3s/ .*//p' "$state/current")" || fail 'USB binaries changed during copy'
    prepare_flash
    show_flash_estimate
    confirm_move 'Move Tailscale to internal flash?'
    begin_move
    mark_usb "$source"
    mkdir "$images"
    write_images
    attach "$images/a.sqfs" "$base/a" "$new_dimg" tailscaled "$new_daemon" || fail 'Cannot mount new daemon'
    attach "$images/cli.sqfs" "$base/cli" "$new_cimg" tailscale "$new_cli" || fail 'Cannot mount new CLI'
    flash_manifest a > "$state/current.new"
    destination_cli=$base/cli
    volume=/jffs
}
move_to_usb() {
    choose_usb
    find_usb || fail 'Selected USB drive is unavailable'
    space
    confirm_move "Move Tailscale from internal flash to $usb?"
    begin_move
    mkdir "$base"
    mark_usb "$base"
    mkdir "$base/a"
    echo 'Copying and verifying Tailscale on USB...'
    cp "$active/tailscaled" "$source_cli/tailscale" "$base/a/"
    sync
    manifest a "$ts_arch" > "$state/current.new"
    [ "$(sed -n '2s/ .*//p' "$state/current.new")" = "$cli_sha" ] &&
        [ "$(sed -n '3s/ .*//p' "$state/current.new")" = "$daemon_sha" ] || fail 'USB copy failed verification'
    destination_cli=$base/a
    volume=$usb
}
migrate() {
    if [ -f "$state/moving" ]; then finish_move; fi
    original=$(head -1 "$state/current")
    source=$base
    source_cli=$1
    switching=no
    before=$(health_snapshot "$active" "$source_cli" migrate) ||
        fail 'Tailscale must be online, paused or awaiting registration. If it cannot connect, pause it before migrating.'
    echo 'Use a local connection. Tailscale will restart briefly.'
    if [ "$uuid" = flash ]; then
        move_to_usb
    else
        echo 'Keep the USB drive connected until the move to internal flash succeeds.'
        move_to_flash
    fi
    destination=$base
    touch -r "$state/current" "$state/current.new"
    sync
    echo 'Restarting Tailscale and checking its status...'
    base=$source
    switching=yes
    stop
    base=$destination
    start "$base/a"
    if ! wait_healthy "$base/a" "$before" "$destination_cli" migrate; then
        save_log "$run/failed.log" || :
        fail 'Destination failed its health check'
    fi
    mv -f "$state/current.new" "$state/current"
    sync
    trap - EXIT HUP INT TERM
    echo "$volume" > "$run/volume"
    rm -f "$run/storage-error" "$run/flash-min"
    if [ "$volume" = /jffs ]; then record_flash_space a; fi
    finish_move
    clear_stage
    echo "Migration complete. Storage: $volume. Refresh the Merlin page to check its status."
}
