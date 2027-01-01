# WebUI-only installations use LocalAPI. Never execute, start or stop a
# program found on the USB disk. Only trust a socket held by one root daemon.
external_socket() {
    case $1 in /var/run/tailscale/tailscaled.sock|/opt/var/run/tailscale/tailscaled.sock) ;; *) return 1;; esac
    [ -S "$1" ] && [ ! -L "$1" ] || return 1
    external_daemon && owns_socket "$1"
}
external_daemon() {
    daemon=$(pidof tailscaled) || return 1
    case $daemon in ''|*[!0-9]*) return 1;; esac
    grep -q '^Uid:[[:space:]]*0[[:space:]]*0[[:space:]]' "/proc/$daemon/status" 2>/dev/null
}
owns_socket() {
    inode=$(awk -v path="$1" '$4=="00010000" && $6=="01" && $8==path {print $7}' /proc/net/unix) || return 1
    case $inode in ''|*[!0-9]*) return 1;; esac
    ls -l "/proc/$daemon/fd" 2>/dev/null | grep -Fq "socket:[$inode]" || return 1
}

# Entware's build uses /opt/var/run. An in-place update to upstream binaries
# can switch to /var/run. Never follow a different daemon there at boot.
entware_binary() {
    [ "/proc/$daemon/exe" -ef /opt/bin/tailscaled ]
}
select_external() {
    if $entware; then
        for socket in /opt/var/run/tailscale/tailscaled.sock /var/run/tailscale/tailscaled.sock; do
            if external_socket "$socket" && entware_binary; then return 0; fi
        done
        return 1
    fi
    external_socket "$socket"
}

check_daemon_unchanged() {
    [ "$(pidof tailscaled || :)" = "$daemon" ] || fail 'The running Tailscale service changed during detection. Please try again.'
}

# The installer saw evidence of Tailscale. Explain which check failed
# without printing the daemon's responses or executing third-party code.
detect_external() {
    if ! external_daemon; then
        case $daemon in
            '')
                if [ -f /jffs/scripts/tailmon.sh ]; then
                    fail 'Detected a TAILMON installation, but Tailscale is not running.
Please start Tailscale or uninstall TAILMON before running this installer.'
                elif [ -x /opt/bin/tailscaled ]; then
                    fail 'Detected an existing Tailscale installation which is not running.
Please start Tailscale before running this installer.'
                elif [ -S /var/run/tailscale/tailscaled.sock ] || [ -S /opt/var/run/tailscale/tailscaled.sock ]; then
                    fail 'Found a Tailscale socket, but Tailscale is not running.
Please check your Tailscale installation before running this installer.'
                fi
                fail 'The Tailscale service disappeared during detection. Please try again.';;
            *' '*) fail 'Multiple Tailscale daemons are running.
Please ensure only one is running before running this installer.';;
            *)
                if grep -q '^Uid:' "/proc/$daemon/status" 2>/dev/null; then
                    fail 'Tailscale is running, but not as root.
Only Tailscale daemons running as root are supported.'
                fi
                fail 'Could not verify which user is running tailscaled. Check its process status and try again.';;
        esac
    fi
    problem='Tailscale is running, but its socket was not found.
Supported socket locations:
  /var/run/tailscale/tailscaled.sock
  /opt/var/run/tailscale/tailscaled.sock'
    # A verified listener gives a better diagnosis than an unrelated socket.
    api_error= invalid=
    for socket in /opt/var/run/tailscale/tailscaled.sock /var/run/tailscale/tailscaled.sock; do
        [ -S "$socket" ] || continue
        if [ -L "$socket" ] || ! owns_socket "$socket"; then
            problem="Could not verify that $socket belongs to the running Tailscale daemon."
            continue
        fi
        if ! response=$(curl -qfs --max-time 3 --unix-socket "$socket" \
            'http://local-tailscaled.sock/localapi/v0/status?peers=false'); then
            api_error="Could not read Tailscale status from the LocalAPI at $socket."
            continue
        fi
        if ! summary=$(printf '%s' "$response" | jq -er '
            select((.TUN|type)=="boolean" and (.Version|test("^[0-9]+[.][0-9]+"))) |
            (.Version|split("-")[0]|select(test("^[0-9.]+$"))) +
            (if .TUN then " (kernel mode)" else " (userspace mode)" end)' 2>/dev/null); then
            invalid="Unexpected Tailscale LocalAPI status response at $socket."
            continue
        fi
        if ! response=$(curl -qfs --max-time 3 --unix-socket "$socket" http://local-tailscaled.sock/localapi/v0/prefs); then
            api_error="Could not read Tailscale preferences from the LocalAPI at $socket."
            continue
        fi
        if ! printf '%s' "$response" | jq -e 'has("AdvertiseRoutes") and (.RouteAll | type=="boolean")' >/dev/null 2>&1; then
            invalid="Unexpected Tailscale LocalAPI preferences response at $socket."
            continue
        fi
        unset response
        check_daemon_unchanged
        record=$socket
        if entware_binary; then record=entware; fi
        echo "Found Tailscale $summary."
        echo 'The current installation will still manage startup, storage and updates.'
        printf 'Install just the Merlin WebUI for this installation? [y/n] '
        IFS= read -r answer </dev/tty || fail 'No answer; installation cancelled'
        case $answer in y|Y) ;; *) fail 'Installation cancelled';; esac
        printf '%s\n' "$record" > "$tmp/external"
        return 0
    done
    check_daemon_unchanged
    if [ -n "$invalid" ]; then fail "$invalid
Please check that you are using a supported version of Tailscale."; fi
    if [ -n "$api_error" ]; then fail "$api_error
Please check the Tailscale installation and try again."; fi
    fail "$problem"
}

# TAILMON sources this file as shell code. Never source it here. Accept only
# its generated assignment format; emit no command lines or unrelated values.
tailmon_config=/jffs/addons/tailmon.d/tailmon.cfg
has_tailmon() {
    $entware && [ -f /jffs/scripts/tailmon.sh ]
}
tailmon_file() {
    [ ! -L "${tailmon_config%/*}" ] && [ ! -L "$tailmon_config" ] && [ -f "$tailmon_config" ]
}
tailmon_read() {
    jq -Rsec '
        select(endswith("\n")) | split("\n")[:-1] |
        select(all(.[]; test("^[a-zA-Z_][a-zA-Z_0-9]*=([0-9]+|\"[^\"$`\\\\]*\")$"))) |
        map(index("=") as $i | {key:.[:$i],value:.[$i+1:]}) |
        select(length == (unique_by(.key)|length)) | from_entries |
        select([.keepalive,.advroutes,.accroutes,.exitnode] | all(.=="0" or .=="1")) |
        select(.tsoperatingmode=="\"Custom\"" or .tsoperatingmode=="\"Kernel\"" or .tsoperatingmode=="\"Userspace\"") |
        select(.routes | strings | test("^\"([a-fA-F0-9:.]+/[0-9]+(,[a-fA-F0-9:.]+/[0-9]+)*)?\"$")) |
        {keepalive:(.keepalive=="1"),mode:(.tsoperatingmode|fromjson),exitNode:(.exitnode=="1"),acceptRoutes:(.accroutes=="1"),
         routes:(if .advroutes=="1" then .routes|fromjson|split(",")|sort else [] end)}' "$1" 2>/dev/null
}
keepalive() {
    has_tailmon || return 1
    # A missing or incomplete file is not permission to pause.
    if tailmon_file && tailmon_read "$tailmon_config" | jq -e '.keepalive==false' >/dev/null; then return 1; fi
    return 0
}
tailmon_settings() {
    saved=null
    config_key=
    if has_tailmon; then
        if tailmon_file && saved=$(tailmon_read "$tailmon_config"); then
            config_key=$(route_key "$saved")
        else
            saved='{"mode":"Unknown","keepalive":true}'
        fi
    fi
}

# Bind consent to both sources. Don't reuse an RC2 sign-in link for
# lists that were kept separately rather than synchronised.
registration_review() {
    tailmon_routes=null
    key=$(route_key "$routes")
    [ "$saved" != null ] || return 0
    tailmon_routes=$(printf '%s' "$saved" | jq -c '
        if .mode=="Kernel" or .mode=="Userspace" then
            (.routes + (if .exitNode then ["0.0.0.0/0","::/0"] else [] end) | unique)
        else null end') || return 1
    if [ "$routes" != '[]' ] || { [ "$tailmon_routes" != null ] && [ "$tailmon_routes" != '[]' ]; }; then
        key=$(route_key "sync:$routes:$config_key")
    fi
}

external_status() {
    mode=$(printf '%s' "$1" | jq -r 'if .TUN==true then "Kernel" elif .TUN==false then "Userspace" else "" end')
    label='Existing installation'
    if $entware; then label=Entware; fi
    tailmon_settings
    if [ "$saved" != null ]; then label=TAILMON; fi
    review='{}'
    if [ "$saved" != null ] && printf '%s' "$1" | jq -e '.BackendState=="NeedsLogin"' >/dev/null; then
        registration_review || return 1
        review=$(jq -cn --arg key "$key" --argjson routes "$tailmon_routes" '{routeKey:$key,tailmonRoutes:$routes}') || return 1
    fi
    # Apply can copy unchanged live settings too. Bind it to both sources.
    if [ -n "$config_key" ]; then config_key=$(route_key "apply:$saved:$prefs"); fi
    arch=
    if [ -z "${socket_unavailable:-}" ] && [ "$(uname -m)" = aarch64 ]; then
        case $(hexdump -s 4 -n 1 -e '1/1 "%u"' "/proc/$daemon/exe" 2>/dev/null) in
            1) arch=32;; 2) arch=64;;
        esac
    fi
    jq -cn --arg label "$label" --arg mode "$mode" --arg bits "$arch" --argjson saved "$saved" \
        --arg key "$config_key" --argjson prefs "$prefs" --argjson review "$review" '
        (($saved.mode=="Kernel" or $saved.mode=="Userspace") and ($prefs.acceptRoutes|type)=="boolean") as $known |
        {external:true, networking:$mode, bits:$bits, keepalive:$saved.keepalive, storage:$label,
         tailmon:$saved.mode, configKey:$key,
         different:($known and ($saved.acceptRoutes!=$prefs.acceptRoutes or
            $saved.routes!=($prefs.routes-["0.0.0.0/0","::/0"]))),
         tailmonSubnets:(if $known then $saved.routes else null end),
         tailmonAccept:(if $known then $saved.acceptRoutes else null end),
         lastChecked:null,lastUpdated:null,migrationTarget:"",storageWarning:null} + $review'
}

# Prepare a replacement on the same filesystem, in a private directory.
# Recheck the entire original immediately before the rename. TAILMON has no
# shared lock; a later save by an already open menu can still supersede ours.
tailmon_prepare() {
    tailmon_file || return 1
    cp -p "$tailmon_config" "$work/old" || return 1
    saved=$(tailmon_read "$work/old") || return 1
    printf '%s' "$saved" | jq -e '.mode!="Custom"' >/dev/null || return 1
    if [ "$1" = register ]; then
        [ "$config_key" = "$(route_key "$saved")" ] || return 1
    else
        [ "$config_key" = "$(route_key "apply:$saved:$prefs")" ] || return 1
        # A mismatch is itself a pending change in TAILMON, not a reason
        # to reapply unchanged preferences to the running daemon.
        if [ "$accept" = k ]; then
            accept=$(printf '%s' "$prefs" | jq -er '.acceptRoutes | select(type=="boolean") | if . then 1 else 0 end') || return 1
        fi
        # Even a local edit may already match TAILMON. Preserve the saved
        # list verbatim (including its order) when the selection matches.
        bits=$(printf '%s' "$mask" | jq -er --argjson saved "$saved" --argjson routes "$routes" '
            if $saved.routes == (((.AdvertiseRoutes // $routes) - ["0.0.0.0/0","::/0"]) | sort)
            then "" else "sync" end') || return 1
    fi
    cp -p "$work/old" "$work/new" || return 1
    # Only numeric CIDRs from the validated daemon/router choices may be
    # written into this shell file. Preserve matching lists verbatim.
    list=$(printf '%s' "$mask" | jq -er --argjson routes "$routes" '(.AdvertiseRoutes // $routes) - ["0.0.0.0/0","::/0"] |
        select(all(.[];test("^[0-9a-fA-F:.]+/[0-9]+\\z"))) | join(",")') || return 1
    awk -v ads="$bits" -v list="$list" -v accept="$accept" -v node="${node:-}" '
        ads=="register" && /^exitnode=/ {print "exitnode=" node; next}
        ads!="" && /^advroutes=/ {print "advroutes=" (list!="" ? 1 : 0); next}
        ads!="" && /^routes=/ {print "routes=\"" list "\""; next}
        accept!="k" && /^accroutes=/ {print "accroutes=" accept; next}
        {print}' "$work/old" > "$work/new" || return 1
    tailmon_read "$work/new" >/dev/null && cmp -s "$work/old" "$tailmon_config"
}

# An ordinary subnet edit preserves the exit-node setting. Registration
# selects a complete list from one of the two reviewed sources, or neither.
external_routes() (
    if [ "$1" = register ]; then
        bits=register accept=k
        mask=$(jq -cn --argjson target "$2" '{AdvertiseRoutesSet:true,AdvertiseRoutes:$target}') || exit 1
        # TAILMON has one switch for both defaults. Never turn a single
        # default route into two or silently drop it when copying a list.
        node=$(printf '%s' "$2" | jq -er '
            [index("0.0.0.0/0")!=null, index("::/0")!=null] |
            select(.[0]==.[1]) | if .[0] then 1 else 0 end') || exit 1
        if [ "$2" = "$tailmon_routes" ]; then bits=; fi
    else
        mask=$(printf '%s' "$routes" | jq -c --arg accept "$accept" --argjson selected "$1" '
            (if $selected!=null then {AdvertiseRoutesSet:true,AdvertiseRoutes:
                ([$selected[].cidr] + [.[] | select(.=="0.0.0.0/0" or .=="::/0")])} else {} end) +
            (if $accept!="k" then {RouteAllSet:true,RouteAll:($accept=="1")} else {} end)') || exit 1
    fi
    if has_tailmon; then
        work=$dir/.routes.$$
        (umask 077; mkdir "$work") || exit 1
        trap 'rm -f "$work/new" "$work/old"; rmdir "$work"' EXIT
        tailmon_prepare "$1" || exit 1
    elif [ -n "$config_key" ]; then exit 1
    fi
    external_socket "$socket" || exit 1
    if $entware; then entware_binary || exit 1; fi
    if [ "$1" = register ]; then
        api 'status?peers=false' | jq -e '.BackendState=="NeedsLogin"' >/dev/null || exit 1
    fi
    [ "$(route_prefs)" = "$prefs" ] || exit 1
    if [ "$mask" != '{}' ] && { [ "$1" != register ] || [ "$routes" != "$2" ]; }; then
        curl -qfs --max-time 5 --unix-socket "$socket" -X PATCH -H 'Content-Type: application/json' \
            -d "$mask" http://local-tailscaled.sock/localapi/v0/prefs >/dev/null || exit 1
    fi
    route_prefs | jq -e --argjson mask "$mask" '
        (if $mask.RouteAllSet then .acceptRoutes==$mask.RouteAll else true end) and
        (if $mask.AdvertiseRoutesSet then .routes==($mask.AdvertiseRoutes|sort) else true end)' >/dev/null || exit 1
    if [ -n "$config_key" ]; then
        has_tailmon && tailmon_file && cmp -s "$work/old" "$tailmon_config" || exit 1
        if ! cmp -s "$work/old" "$work/new"; then mv -f "$work/new" "$tailmon_config" || exit 1; fi
    fi
)
