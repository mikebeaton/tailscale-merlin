# TAILMON recognises the literal command, including when we append our marker.
startup=/jffs/scripts/init-start
ip_forward=/proc/sys/net/ipv4/ip_forward
forward_cmd="echo 1 > $ip_forward"
forward_line="$forward_cmd # tailscale-merlin"

# Never claim an unmarked command or a script with competing instructions.
owns_forwarding() {
    [ -f "$startup" ] && [ ! -L "$startup" ] &&
        [ "$(grep -F ip_forward "$startup")" = "$forward_line" ]
}

# The caller holds route.lock. Stage on JFFS for an atomic rename, and check
# again before replacing a hook that another add-on may also be editing.
edit_forwarding() (
    umask 077
    work=${startup%/*}/.tailscale-forward.$$
    mkdir "$work" || exit 1
    trap 'rm -f "$work/old" "$work/new"; rmdir "$work"' EXIT
    [ ! -L "$startup" ] || exit 1
    if [ -e "$startup" ]; then
        [ -f "$startup" ] && [ -x "$startup" ] && cp -p "$startup" "$work/old" || exit 1
        head -n 1 "$work/old" | grep -Eq '^#!/bin/(a)?sh([[:blank:]]|$)' || exit 1
        [ "$(tail -c 1 "$work/old" | wc -l)" -eq 1 ] && /bin/sh -n "$work/old" || exit 1
        cp -p "$work/old" "$work/new" || exit 1
        if [ "$1" = add ]; then
            # Reuse the plain command written by TAILMON, without adopting it.
            case $(grep -F ip_forward "$work/old") in
                "$forward_cmd"|"$forward_line") exit 0;;
                '') ;;
                *) exit 1;;
            esac
            { head -n 1 "$work/old"; echo "$forward_line"; tail -n +2 "$work/old"; } > "$work/new" || exit 1
        else
            [ "$(grep -F ip_forward "$work/old")" = "$forward_line" ] || exit 1
            if printf '#!/bin/sh\n# Created by tailscale-merlin\n%s\n' "$forward_line" | cmp -s - "$work/old"; then
                [ ! -L "$startup" ] && cmp -s "$startup" "$work/old" && rm "$startup"
                exit $?
            fi
            grep -Fvx "$forward_line" "$work/old" > "$work/new" || exit 1
        fi
        /bin/sh -n "$work/new" && [ ! -L "$startup" ] && cmp -s "$startup" "$work/old" || exit 1
    else
        [ "$1" = add ] || exit 1
        printf '#!/bin/sh\n# Created by tailscale-merlin\n%s\n' "$forward_line" > "$work/new" || exit 1
        chmod 755 "$work/new" && [ ! -e "$startup" ] && [ ! -L "$startup" ] || exit 1
    fi
    mv -f "$work/new" "$startup"
)

enable_forwarding() {
    value=$(cat "$ip_forward") || return 1
    # An existing live setting may belong to Merlin or another add-on.
    if [ "$value" = 1 ] && { $external || [ ! -f "$run/forwarding" ]; }; then return 0; fi
    edit_forwarding add || return 1
    if [ "$value" = 0 ]; then echo 1 > "$ip_forward" || return 1; fi
}

can_disable_live() {
    case $sw_mode:$wlc_psta in 3:0|3:1) return 0;; *) return 1;; esac
}

# Recheck the mode at the point of removal. A silent cleanup must never
# become permission to disable routing if the mode has changed.
remove_forwarding() {
    owns_forwarding && read_mode || return 1
    if [ "$sw_mode" = 1 ]; then
        edit_forwarding remove
    else
        can_disable_live && [ "$1" = confirmed ] || return 1
        edit_forwarding remove && echo 0 > "$ip_forward"
    fi
}
