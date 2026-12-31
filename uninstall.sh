#!/bin/sh
# Run through the service so removal uses the same storage and PID checks.
if [ "${0##*/}" = uninstall.sh ]; then exec /jffs/scripts/tailscale-merlin uninstall; fi

. "$addon/nvram.sh"
. "$addon/forwarding.sh"

can_remove_forwarding() {
    owns_forwarding || return 1
    if $external; then "$addon/ui.sh" can-remove; fi
}

ask_yes_no() {
    while :; do
        printf '%s ' "$1"
        IFS= read -r answer <&4 || fail 'No answer; uninstall cancelled'
        case ${answer:-${2:-}} in
            [Yy]|[Yy][Ee][Ss]) return 0;;
            [Nn]|[Nn][Oo]) return 1;;
        esac
    done
}

confirm_uninstall() {
    echo 'Uninstall tailscale-merlin? Use a local connection, not Tailscale.'
    if $external; then
        echo 'Only the Merlin WebUI will be removed. Tailscale will keep its current settings and registration.'
    else
        echo 'This stops Tailscale and deletes its local device keys, settings and installed programs.'
        echo 'It does not remove the device from Tailscale Admin.'
    fi
    exec 4</dev/tty
    if ! ask_yes_no 'Continue with uninstall? [y/n]'; then
        echo 'Cancelled.'
        exit 1
    fi
    drop_forwarding=
    if can_remove_forwarding && read_mode; then
        if [ "$sw_mode" = 1 ]; then
            drop_forwarding=automatic
        elif can_disable_live; then
            echo 'tailscale-merlin enabled IPv4 forwarding on this router. Other services may now depend on it.'
            if ask_yes_no 'Disable IPv4 forwarding? [Y/n]' y; then drop_forwarding=confirmed; fi
        fi
    fi
    exec 4<&-
    exec 6>/tmp/tailscale-merlin-install.lock
    flock -n 6 || fail 'Another install or uninstall is running'
}

# Only remove known Tailscale files. Never follow a link into another tree.
clean_state() {
    if [ ! -L "$state/dns-cache" ]; then
        rm -f "$state/dns-cache/dns-controlplane.tailscale.com.json"
        rmdir "$state/dns-cache" 2>/dev/null || :
    fi
    if [ ! -L "$state/profile-data" ]; then
        for profile in "$state"/profile-data/????; do
            [ -d "$profile" ] && [ ! -L "$profile" ] || continue
            case ${profile##*/} in *[!0-9a-f]*) continue;; esac
            # Tailscale hex-encodes each preference key as its filename.
            for key in favorites/6661766f7269746573 service-client-prefs/736572766963652d636c69656e742d7072656673; do
                folder=$profile/${key%/*}
                [ ! -L "$folder" ] || continue
                rm -f "$profile/$key"
                rmdir "$folder" 2>/dev/null || :
            done
            rmdir "$profile/netmap-cache" 2>/dev/null || :
            rmdir "$profile" 2>/dev/null || :
        done
        rmdir "$state/profile-data" 2>/dev/null || :
    fi
    # Taildrop: rmdir only, so received files always survive.
    if [ ! -L "$state/files" ]; then
        rmdir "$state"/files/* "$state/files" 2>/dev/null || :
    fi
}

uninstall() {
    scripts=/jffs/scripts
    service=$self
    addon=/jffs/addons/tailscale-merlin
    web=/www/user
    . "$addon/hooks.sh"
    tmp=/tmp/tailscale-uninstall.$$
    mkdir "$tmp"
    trap 'rm -rf "$tmp"' EXIT
    if $external; then hooks='services-start service-event-end'; fi
    prepare_hooks
    # Do not race registration, route changes or another add-on's menu edits.
    exec 5>"$run/setup.lock" 7>"$run/route.lock" 8>/tmp/addonwebui.lock
    flock -n 5 && flock -n 7 && flock -n 8 || fail 'Add-on busy; try again later'
    if ! $external; then
        if pidof tailscaled >/dev/null && ! running; then fail 'Unrecognised tailscaled process'; fi
        for dir in "$state" "$addon" "$base/a" "$base/b"; do
            [ ! -L "$dir" ] || fail "Unexpected link: $dir"
        done
        echo 'Stopping Tailscale and removing its hooks and schedules...'
        stop
        if pidof tailscaled >/dev/null; then fail 'A tailscaled process is still running'; fi
        if [ -f "$state/moving" ]; then finish_move; fi
        if [ "$uuid" = flash ]; then flash_remove; fi
        rm -f "$run/forwarding" "$run/bits" "$run/volume" "$run/storage-error" "$run/flash-min"
        cru d "$job"
        cru d TailscaleLog
    fi
    if [ -n "$drop_forwarding" ]; then
        can_remove_forwarding && remove_forwarding "$drop_forwarding" || echo 'Could not safely remove IPv4 forwarding. Check init-start.'
    fi
    apply_hooks remove
    if ! "$addon/ui.sh" remove-menu "$tmp"; then
        echo 'Could not safely remove the Tailscale menu entry. Reboot to clear it.'
    fi
    if grep -q 'id="ts-status"' "$web/Tailscale_Merlin.asp" 2>/dev/null; then
        rm -f "$web/Tailscale_Merlin.asp"
    fi
    if $external; then
        rm -f "$web/tailscale-register.asp" "$web/tailscale-merlin.asp"
        rm -f "$addon/Tailscale_Merlin.asp" "$addon/ui.sh" "$addon/forwarding.sh" "$addon/nvram.sh" "$addon/hooks.sh" \
            "$addon/external.sh" "$addon/uninstall.sh" "$service" "$addon/external"
        rmdir "$addon" 2>/dev/null || echo "Left unrecognised files in $addon for you to review."
        echo 'WebUI removed. Tailscale is still managed by the existing installation.'
        return
    fi
    remove_slots "$base"
    clean_state
    rm -f "$state/current" "$state/current.new" "$state/moving.new" "$state/last-check" "$state/forward-lan" "$state/tailscaled.state" \
        "$state/derpmap.cached.json" "$state/tailscaled.log.conf" "$state/tailscaled.log1.txt" "$state/tailscaled.log2.txt"
    rm -f "$addon/Tailscale_Merlin.asp" "$addon/ui.sh" "$addon/forwarding.sh" "$addon/nvram.sh" "$addon/hooks.sh" "$addon/flash.sh" "$addon/migrate.sh" "$addon/uninstall.sh" "$service"
    for dir in "$base" "$state" "$addon"; do
        rmdir "$dir" 2>/dev/null || echo "Left unrecognised files in $dir for you to review."
    done
    echo 'Uninstalled. Remove the device in Tailscale Admin if still listed.'
    echo 'Refresh Merlin to update the menu.'
}
