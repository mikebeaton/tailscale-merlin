#!/bin/sh
# Run through the service so removal uses the same USB, checksum and PID checks.
if [ "${0##*/}" = uninstall.sh ]; then exec /jffs/scripts/tailscale-merlin uninstall; fi

confirm_uninstall() {
    echo 'Uninstall tailscale-merlin? Use a local connection, not Tailscale.'
    echo 'This stops Tailscale and deletes its local device keys, settings and USB binaries.'
    echo 'It does not remove the device from Tailscale Admin.'
    printf 'Type uninstall to continue: '
    if ! IFS= read -r answer </dev/tty || [ "$answer" != uninstall ]; then
        echo 'Cancelled.'
        exit 1
    fi
    exec 6>/tmp/tailscale-merlin-install.lock
    flock -n 6 || fail 'Another install or uninstall is running'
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
    prepare_hooks
    # Do not race registration, route changes or another add-on's menu edits.
    exec 5>"$run/setup.lock" 7>"$run/route.lock" 8>/tmp/addonwebui.lock
    flock -n 5 && flock -n 7 && flock -n 8 || fail 'Add-on busy; try again later'
    if pidof tailscaled >/dev/null && ! running; then fail 'Unrecognised tailscaled process'; fi
    for dir in "$state" "$addon" "$base/a" "$base/b"; do
        [ ! -L "$dir" ] || fail "Unexpected link: $dir"
    done
    echo 'Stopping Tailscale and removing its hooks and schedules...'
    stop
    if pidof tailscaled >/dev/null; then fail 'A tailscaled process is still running'; fi
    apply_hooks remove
    cru d "$job"
    cru d TailscaleStatus
    if grep -q 'id="ts-status"' "$web/Tailscale_Merlin.asp" 2>/dev/null; then
        rm -f "$web/Tailscale_Merlin.asp"
    fi
    # Never recursively delete the USB or state directories (e.g. Taildrop files).
    for slot in "$base/a" "$base/b"; do
        if [ -d "$slot" ]; then
            rm -f "$slot/tailscale" "$slot/tailscaled"
            rmdir "$slot" 2>/dev/null || :
        fi
    done
    rm -f "$state/current" "$state/current.new" "$state/forward-lan" "$state/tailscaled.state" \
        "$state/derpmap.cached.json" "$state/tailscaled.log.conf" "$state/tailscaled.log1.txt" "$state/tailscaled.log2.txt"
    rm -f "$addon/Tailscale_Merlin.asp" "$addon/ui.sh" "$addon/hooks.sh" "$addon/uninstall.sh" "$service"
    for dir in "$base" "$state" "$addon"; do
        rmdir "$dir" 2>/dev/null || echo "Left remaining files in $dir for you to review."
    done
    echo 'Uninstalled. Remove the device in Tailscale Admin if still listed.'
    echo 'Reboot to clear the menu and restore normal IP forwarding.'
}
