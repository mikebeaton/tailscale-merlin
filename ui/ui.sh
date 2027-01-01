#!/bin/sh
# Merlin sidebar entry. All generated files are in RAM.
set -eu
umask 022
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
dir=/jffs/addons/tailscale-merlin
. "$dir/nvram.sh"
. "$dir/forwarding.sh"
external=false
socket=/var/run/tailscale/tailscaled.sock
if [ -f "$dir/external" ]; then
    external=true
    . "$dir/external.sh"
    IFS= read -r socket < "$dir/external" || exit 1
    entware=false
    if [ "$socket" = entware ]; then entware=true; fi
    if ! select_external; then
        case ${1:-} in boot|ready|status|remove-menu) ;; *) exit 1;; esac
        socket_unavailable=1
    fi
fi
web=/www/user
menu=/www/require/modules/menuTree.js
page=Tailscale_Merlin.asp
url=/user/$page

menu_entry() {
    cat <<JS
// tailscale-merlin: begin
var tools = menuTree.list.findIndex(function (item) {
    return item.tab.some(function (tab) { return tab.url === "Main_Analysis_Content.asp"; });
});
if (tools !== -1) {
    menuTree.list.splice(tools + 1, 0, {menuName: "Tailscale", index: "menu_Tailscale",
        tab: [{url: "$url", tabName: "Tailscale"}]});
    var dots = document.createElement("style");
    if (window.rog_support) {
        dots.textContent = ".menu_Tailscale{display:grid;place-items:center}" +
            ".menu_Tailscale:before{content:'';width:4px;height:4px;border-radius:50%;background:currentColor;color:#f8dcbb;--dim:#f8dcbb99;" +
            "box-shadow:-6px 0,6px 0,0 6px,-6px -6px var(--dim),0 -6px var(--dim),6px -6px var(--dim),-6px 6px var(--dim),6px 6px var(--dim)}";
    } else {
        // Translate the centre dot so the stem shares the middle row's highlight.
        const tsIcon = '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24">' +
            '<linearGradient id="a" gradientUnits="userSpaceOnUse" x2="0" y2="24">' +
            '<stop stop-color="#71e2ff"/><stop offset=".27" stop-color="#afedff"/><stop offset=".55" stop-color="#f4fdff"/>' +
            '<stop offset=".75" stop-color="#baf0ff"/><stop offset="1" stop-color="#50ddff"/></linearGradient>' +
            '<g fill="url(#a)">' +
            '<circle cx="3" cy="3" r="3" opacity=".6"/><circle cx="12" cy="3" r="3" opacity=".6"/><circle cx="21" cy="3" r="3" opacity=".6"/>' +
            '<circle cx="3" cy="21" r="3" opacity=".6"/><circle cx="21" cy="21" r="3" opacity=".6"/>' +
            '<circle cx="3" cy="12" r="3"/><circle cx="12" cy="12" r="3"/><circle cx="21" cy="12" r="3"/>' +
            '<circle cx="12" cy="12" r="3" transform="translate(0 9)"/></g></svg>';
        dots.textContent = ".menu_Tailscale{background:url(data:image/svg+xml;base64," + btoa(tsIcon) + ") no-repeat center}";
    }
    document.head.appendChild(dots);
}
// tailscale-merlin: end
JS
}

# Both callers hold addonwebui.lock. Never edit an ambiguous block or a
# different add-on's backing file. An upgrade can still refresh our page.
keep_menu() {
    [ "$action" = install ] || exit 1
    echo 'Could not safely update the Tailscale menu entry. Reboot to refresh it.' >&2
    exit 0
}

sync_menu() (
    action=$1
    shared=/tmp/menuTree.js
    [ -f "$menu" ] || exit 1
    work=${2:-/tmp/tailscale-menu.$$}
    if [ "$action" = install ]; then
        mkdir "$work" || exit 1
        trap 'rm -rf "$work"' EXIT
    fi
    mounted=$(grep -Fc " $menu " /proc/mounts || :)
    if [ "$mounted" != 0 ]; then
        [ "$mounted" = 1 ] && [ ! -L "$shared" ] && [ "$shared" -ef "$menu" ] || keep_menu
    fi
    menu_entry > "$work/entry" || exit 1
    old=
    markers='menu_Tailscale|Tailscale_Merlin[.]asp|^// tailscale-merlin:'
    if grep -Eq "$markers" "$menu"; then
        [ "$mounted" = 1 ] || keep_menu
        first=$(grep -nFx '// tailscale-merlin: begin' "$menu" | cut -d: -f1)
        if [ -n "$first" ]; then
            lines=$(wc -l < "$work/entry")
        else
            # v1.0.0 through v1.7.0 used the same unmarked ten lines.
            first=$(grep -nFx 'var tools = menuTree.list.findIndex(function (item) {' "$menu" | cut -d: -f1)
            lines=10
        fi
        case $first in ''|*[!0-9]*) keep_menu;; esac
        last=$((first + lines - 1))
        sed -n "${first},${last}p" "$menu" > "$work/found" || exit 1
        sed "${first},${last}d" "$menu" > "$work/rest" || exit 1
        if grep -Eq "$markers" "$work/rest"; then keep_menu; fi

        # Before the fixed URL, Merlin allocated a numbered user page.
        old=$(sed -n 's/.*url: "\(user[0-9][0-9]*\.asp\)", tabName: "Tailscale".*/\1/p' "$work/found")
        if [ -n "$old" ]; then
            [ ! -L "$web/$old" ] && grep -q 'id="ts-status"' "$web/$old" || exit 1
            sed 's|url: "user[0-9][0-9]*\.asp"|url: "'"$url"'"|' "$work/found" > "$work/normal" || exit 1
            mv "$work/normal" "$work/found" || exit 1
        fi
        if cmp -s "$work/found" "$work/entry"; then
            if [ "$action" = install ] && [ -z "$old" ]; then exit 0; fi
        else
            digest=$(openssl dgst -sha256 -r "$work/found") || keep_menu
            [ "${digest%% *}" = 39fa666dc709f982dda55d34ab32c557e93791a85c9da5c0d5ee6ebecfaad42c ] || keep_menu
        fi
        if [ "$action" = remove ]; then
            mv "$work/rest" "$work/new" || exit 1
        else
            sed -e "${first}r $work/entry" -e "${first},${last}d" "$menu" > "$work/new" || exit 1
        fi
    else
        [ "$action" = install ] || exit 0
        [ "$(grep -c '^return menuTree;' "$menu")" = 1 ] || exit 1
        grep -q 'url: "Main_Analysis_Content.asp"' "$menu" || exit 1
        {
            sed '/^return menuTree;/,$d' "$menu" &&
            cat "$work/entry" &&
            sed -n '/^return menuTree;/,$p' "$menu"
        } > "$work/new" || exit 1
    fi
    if [ "$action" = install ]; then
        grep -Fq "url: \"$url\", tabName: \"Tailscale\"" "$work/new" || exit 1
    fi
    # Keep the original available for rollback until the new menu is live.
    if [ "$mounted" = 1 ]; then umount "$menu" || exit 1; fi
    if ! cmp -s "$work/new" "$menu" && ! mount -o bind "$work/new" "$menu"; then
        if [ "$mounted" = 1 ]; then mount -o bind "$shared" "$menu"; fi
        exit 1
    fi
    mv -f "$work/new" "$shared" || exit 1
    if [ -n "$old" ] && [ "$action" = install ]; then
        rm -f "$web/$old"
        title=$web/${old%.asp}.title
        if [ -f "$title" ] && [ "$(cat "$title")" = Tailscale ]; then rm "$title"; fi
    fi
)

remove_menu() { sync_menu remove "$1"; }

register() {
    support=$(nvram_get rc_support) || exit 1
    printf '%s\n' "$support" | grep -qw am_addons || exit 1
    exec 8>/tmp/addonwebui.lock
    flock -x 8
    if [ -e "$web/$page" ] || [ -L "$web/$page" ]; then
        [ ! -L "$web/$page" ] && grep -q 'id="ts-status"' "$web/$page" || exit 1
    fi
    cp "$dir/$page" "$web/$page.new"
    mv "$web/$page.new" "$web/$page"

    sync_menu install || exit 1
    flock -u 8
    echo "Merlin menu: Advanced Settings > Tailscale ($url)"
}

# Only publish the fields the page displays. Never serve raw LocalAPI output.
api() {
    if [ -n "${socket_unavailable:-}" ]; then echo '{}'; return; fi
    curl -qfs --max-time 2 --unix-socket "$socket" \
        "http://local-tailscaled.sock/localapi/v0/$1" || echo '{}'
}
# Only offer main-table networks on Merlin's LAN and WAN interfaces. Static
# routes must also match an enabled Merlin rule (destination, mask and gateway).
detected_subnets() {
    wan= rules=
    lan=$(nvram_get lan_ifname) || return 1
    if [ "$sw_mode" = 1 ]; then
        wan0=$(nvram_get wan0_ifname) || return 1
        wan1=$(nvram_get wan1_ifname) || return 1
        wan="$wan0 $wan1"
    fi
    static_enabled=$(nvram_get sr_enable_x) || return 1
    if [ "$static_enabled" = 1 ]; then rules=$(nvram_get sr_rulelist) || return 1; fi
    { ip -4 route show table main; ip -6 route show table main 2>/dev/null || :; } |
    awk -v lan="$lan" -v wan="$wan" -v rules="$rules" '
        BEGIN {
            n=split(wan, names, " ")
            for (i=1; i<=n; i++) iface[names[i]]="WAN"
            iface[lan]="LAN"
            n=split(rules, entries, "<")
            for (i=1; i<=n; i++) {
                split(entries[i], r, ">")
                if (r[5] !~ /^(LAN|WAN|MAN)$/) continue
                if (r[5]=="MAN") r[5]="WAN"
                static[r[1],r[2],r[3]]=r[5]
            }
        }
        function mask(bits,   i,m,b) {
            for (i=0; i<4; i++) {
                b=bits>8 ? 8 : (bits<0 ? 0 : bits)
                m=m (i ? "." : "") (256-2^(8-b))
                bits-=8
            }
            return m
        }
        $1 ~ /^[0-9a-f:.]+\/[1-9][0-9]*$/ && !/ linkdown/ {
            dev=via=""
            for (i=2; i<NF; i++) {
                if ($i=="dev") dev=$(i+1)
                if ($i=="via") via=$(i+1)
            }
            if (!dev || !iface[dev] || dev=="tailscale0" || dev=="lo") next
            split($1, net, "/")
            if (index($1, ":")) {
                if ($1 !~ /^([23][0-9a-f]|f[cd])[0-9a-f][0-9a-f]:/ || net[2]>=128) next
            } else if ($1 ~ /^(0\.|127\.|169\.254\.)/ || net[1]+0>=224 || net[2]>=32) next
            if (!via && / proto kernel /) print iface[dev],$1
            else if (via && static[net[1],mask(net[2]),via]==iface[dev]) print "Static",$1
        }'
}
# Include previously advertised networks even if we cannot detect them now.
# The CLI manages both default routes separately through --advertise-exit-node.
subnet_choices() {
    printf '%s' "$2" | jq -Rsc --argjson routes "$1" '
        [split("\n")[] | select(length>0) | split(" ") | {kind:.[0], cidr:.[1]}] +
        [$routes[] | select(. != "0.0.0.0/0" and . != "::/0") | {kind:"", cidr:.}] |
        def order: .kind as $k | ["LAN","WAN","Static",""] | index($k);
        group_by(.cidr) | map(min_by(order)) | sort_by(order,.cidr) |
        map(. as $item | .selected = ($routes | index($item.cidr) != null))'
}
# Bind a registration choice to the exact list shown, without accepting routes
# from the browser. The short digest detects a changed list, not authorisation.
route_prefs() {
    api prefs | jq -ce 'select(has("AdvertiseRoutes") and (.AdvertiseRoutes==null or
        (.AdvertiseRoutes | type=="array" and all(.[]; type=="string")))) |
        {routes: ((.AdvertiseRoutes // []) | sort), acceptRoutes: .RouteAll}'
}
advertised_routes() {
    prefs=$(route_prefs) || return 1
    printf '%s' "$prefs" | jq -ce '.routes'
}
route_key() {
    if [ "$1" != '[]' ]; then printf '%s' "$1" | openssl dgst -sha256 -r | cut -c1-12; fi
}
# The active manifest is replaced on installation and after a successful upgrade.
file_time() {
    date -r "$1" +%s 2>/dev/null || echo null
}
# A saved node key permits stopping even before control confirms registration.
connection_status() {
    api 'status?peers=false' | jq -c '.canPause = (.BackendState == "Running" or
        .BackendState == "Starting" or .BackendState == "NeedsMachineAuth" or
        (.BackendState == "NoState" and .HaveNodeKey == true))'
}
# Read the saved mount point, not a USB label supplied by the browser. A
# disconnected drive's mount directory may now report the RAM filesystem.
migration_target() {
    if $external; then return; fi
    IFS= read -r volume < /var/run/tailscale-merlin/volume || return 1
    case $volume in
        /jffs) /jffs/scripts/tailscale-merlin usb-available && echo usb;;
        /tmp/mnt/*) [ -d "$volume/.tailscale" ] && echo flash;;
        *) return 1;;
    esac
}
storage_status() {
    if $external; then return; fi
    run=/var/run/tailscale-merlin
    [ -s "$run/volume" ] || return 0
    IFS= read -r volume < "$run/volume" || return 0
    case $volume in
        /jffs) label='Internal flash'; limit=$(cat "$run/flash-min" 2>/dev/null || echo 11264);;
        /tmp/mnt/*) label="USB · ${volume##*/}"; limit=262144;;
        *) return 0;;
    esac
    set -- $(df -Pk "$volume" 2>/dev/null | awk 'NR==2 && $1!="tmpfs" {print $2,$4}')
    if [ "$#" != 2 ]; then echo "$label · unavailable"; return; fi
    awk -v total="$1" -v free="$2" -v label="$label" 'BEGIN {
        unit=total>=1048576 ? "GiB" : "MiB"; scale=unit=="GiB" ? 1048576 : 1024
        printf "%s · %.1f %s free of %.1f %s\n",label,free/scale,unit,total/scale,unit
    }'
    if [ -s "$run/storage-error" ]; then cat "$run/storage-error"
    elif [ "$2" -lt "$limit" ]; then
        if [ "$volume" = /jffs ]; then echo 'Low flash space: updates may not fit. Consider moving to USB.'
        else echo 'Low space: Tailscale updates may not fit.'; fi
    fi
}
status() {
    read_mode || return 1
    detected=$(detected_subnets) || return 1
    owned=false
    if owns_forwarding; then owned=true; fi
    prefs=$(route_prefs) || { owned=null; prefs='{"routes":[],"acceptRoutes":null}'; }
    routes=$(printf '%s' "$prefs" | jq -c '.routes')
    choices=$(subnet_choices "$routes" "$detected") || return 1
    # Table 52 precedes the main table. A peer can become primary after Apply,
    # so check installed tunnel routes even when no changes are pending.
    tunnel_routes=$({ ip -4 route show table 52 dev tailscale0 2>/dev/null || :
        ip -6 route show table 52 dev tailscale0 2>/dev/null || :; } |
        awk '$1 ~ /\// {print $1}' | jq -Rsc 'split("\n")')
    v4=$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || :)
    v6=$(cat /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null || :)
    bridge=false
    [ "$sw_mode:$wlc_psta" = 3:1 ] && bridge=true
    # LocalAPI can assign an IPv6 address even when Linux skips installing it.
    if [ "$(cat /proc/sys/net/ipv6/conf/tailscale0/disable_ipv6 2>/dev/null || :)" = 1 ]; then
        # The global switch alone doesn't rule out per-interface overrides.
        if awk '$1 != 1 {exit 1}' /proc/sys/net/ipv6/conf/*/disable_ipv6 2>/dev/null; then
            tunnel6=routerDisabled
        else
            tunnel6=disabled
        fi
    elif addresses=$(ip -6 addr show dev tailscale0 scope global 2>/dev/null); then
        tunnel6=$(printf '%s\n' "$addresses" | awk '$1 == "inet6" && !/tentative|dadfailed/ {sub(/\/.*/, "", $2); print $2}')
    else
        tunnel6=unknown
    fi
    snapshot=$(connection_status) || return 1
    info='{}'
    if $external; then
        info=$(external_status "$snapshot") || return 1
        if printf '%s' "$info" | jq -e '.networking=="Userspace"' >/dev/null; then
            v4= v6= tunnel_routes='[]' tunnel6=netstack
        fi
    fi
    live_off=false
    if can_disable_live; then live_off=true; fi
    # Escape markup in health messages before serving the JSON as an ASP file.
    printf '%s' "$snapshot" | jq -re --argjson owned "$owned" --argjson liveOff "$live_off" --arg forwardError "${forward_error:-}" \
        --argjson info "$info" --argjson warning "${1:-null}" --argjson choices "$choices" --arg choiceKey "$(route_key "$choices")" --arg v4 "$v4" --arg v6 "$v6" \
        --arg bits "$(cat /var/run/tailscale-merlin/bits 2>/dev/null || :)" --arg storage "$(storage_status)" --arg migrationTarget "$(migration_target 2>/dev/null || :)" --argjson tunnelRoutes "$tunnel_routes" \
        --argjson checked "$(file_time /jffs/tailscale/last-check)" --argjson updated "$(file_time /jffs/tailscale/current)" \
        --arg tunnel6 "$tunnel6" --argjson bridge "$bridge" \
        --argjson prefs "$prefs" --arg routeKey "$(route_key "$routes")" '
        . as $s | $prefs.routes as $routes |
        ([$s.TailscaleIPs[]? | select(contains(":"))][0]) as $ip6 |
        ($ip6 != null and ($tunnel6 | split("\n") | index($ip6)) != null) as $active6 |
        {time: now,
         state: ($s.BackendState // "Unavailable"), online: ($s.Self.Online == true), canPause: $s.canPause,
         lastChecked: $checked, lastUpdated: $updated,
         migrationTarget: $migrationTarget, storage: ($storage | split("\n")[0]), storageWarning: ($storage | split("\n")[1]),
         version: ($s.Version // "" | split("-")[0]), bits: $bits,
         warnings: [$s.Health[]? | strings |
             select(. != "Tailscale is stopped." or ($s.BackendState != "NeedsLogin" and $s.BackendState != "Stopped")) |
             gsub("https://login[.]tailscale[.]com/a/[^[:space:]]+"; "[sign-in link]")],
         ip: ([$s.TailscaleIPs[]? | select(contains(":") | not)][0]),
         ip6: (if $active6 or $tunnel6=="netstack" then $ip6 else null end),
         mediaBridge: $bridge,
         ip6State: (if $tunnel6=="netstack" then null elif $tunnel6 == "routerDisabled" or $tunnel6 == "disabled" or $tunnel6 == "unknown" then $tunnel6
             elif $active6 then "active" elif $ip6 then "inactive" else null end),
         choices: $choices, choiceKey: $choiceKey, routes: $routes, routeKey: $routeKey, acceptRoutes: $prefs.acceptRoutes,
         localConflicts: [$choices[] | select(.kind=="LAN" or .kind=="WAN") | .cidr as $net |
             select(($tunnelRoutes | index($net)) != null) | $net],
         unapproved: (if $s.BackendState == "Running" and $s.Self.Online == true and
             ($s.Self.AllowedIPs | type == "array" and length > 0)
             then ([$choices[] | select(.selected) | .cidr] - $s.Self.AllowedIPs) else null end),
         forwardingOwned: $owned, forwardingCanDisable: $liveOff,
         forwardingError: $forwardError,
         forwardingDisabled: [
             if $v4 == "0" and any($routes[]; contains(":") | not) then "IPv4" else empty end,
             if $v6 == "0" and any($routes[]; contains(":")) then "IPv6" else empty end
         ]} + $info + (if $warning then {routeWarning:$warning} else {} end) | @json | gsub("<"; "\\u003c")
    ' > "$web/tailscale-merlin.$$.asp"
    mv "$web/tailscale-merlin.$$.asp" "$web/tailscale-merlin.asp"
}

# Leave existing live forwarding alone. Only a previous version of our own
# service can have left the legacy per-boot marker behind.
request_forwarding() {
    if enable_forwarding; then
        if ! $external; then rm -f "$run/forwarding" /jffs/tailscale/forward-lan; fi
    else
        forward_error='Could not enable persistent IPv4 forwarding. Check init-start.'
        logger -t tailscale-merlin "$forward_error"
    fi
}

# A saved subnet can still be reachable after a mode change. Never infer that
# forwarding is wanted just from a marker, a detected network or an exit node.
has_ipv4_subnet() {
    printf '%s' "$1" | jq -e 'any(.[]; . != "0.0.0.0/0" and (contains(":") | not))' >/dev/null
}
# Upgrade a previously saved request once, after verifying the advertisements.
restore_forwarding() {
    run=/var/run/tailscale-merlin
    wait_for_daemon || exit 1
    exec 7>"$run/route.lock"
    flock -x 7
    if [ -f /jffs/tailscale/forward-lan ]; then
        routes=$(advertised_routes) || exit 1
        if has_ipv4_subnet "$routes"; then request_forwarding; else rm -f /jffs/tailscale/forward-lan; fi
    fi
    status
}

# Manual repair is bound to the advertisements on screen and the live mode.
forward() {
    run=/var/run/tailscale-merlin
    exec 7>"$run/route.lock"
    flock -x 7
    api 'status?peers=false' | jq -e --argjson external "$external" '
        .BackendState=="Running" and ($external==false or .TUN==true)' >/dev/null || exit 1
    routes=$(advertised_routes) || exit 1
    has_ipv4_subnet "$routes" && [ "$1" = "$(route_key "$routes")" ] || exit 1
    request_forwarding
    status
}

# Recheck under route.lock before applying a WebUI or uninstall decision.
can_remove() {
    owns_forwarding || return 1
    routes=$(advertised_routes) || return 1
    printf '%s' "$routes" | jq -e 'all(.[]; contains(":") and . != "::/0")' >/dev/null
}
# Wireless Router mode supplies its own forwarding. Drop our redundant
# command after a successful withdrawal, even if the browser disconnects.
after_withdrawal() {
    if ! $external; then rm -f /jffs/tailscale/forward-lan; fi
    if can_remove && read_mode && [ "$sw_mode" = 1 ]; then
        edit_forwarding remove || forward_error='Could not remove the redundant IPv4 forwarding command. Check init-start.'
    fi
}
unforward() {
    exec 7>/var/run/tailscale-merlin/route.lock
    flock -x 7
    if ! can_remove || ! remove_forwarding confirmed; then
        forward_error='Could not safely remove IPv4 forwarding. Check the advertised routes and init-start.'
    fi
    status
}

# A backup can be absent from peers’ AllowedIPs even when online and approved.
# Warn on connected subnet withdrawal anyway. For Accept alone require a primary.
route_conflicts() {
    api status | jq -ce --argjson choices "$1" --arg bits "$2" --arg accept "$3" '
        select(.BackendState=="Running") | .Peer as $peers |
        [$choices | to_entries[] | .key as $i | .value |
            .cidr as $net | (.kind=="LAN" or .kind=="WAN") as $connected |
            (.selected and $bits[$i:$i+1]=="0") as $withdraw |
            select($withdraw or ($accept=="1" and $connected)) |
            [$peers[]? | select(((.PrimaryRoutes // []) | index($net) != null) or
                ($withdraw and ((.AllowedIPs // []) | index($net) != null))) |
                ((.DNSName // "") | split(".")[0]) // "another device"] as $names |
            (if $withdraw and $connected and $names==[] then null else $names[] end) as $device |
            {cidr:$net, withdraw:$withdraw, device:$device}]
        | unique_by(.cidr,.device)'
}

# Rebuild the list under lock. The browser supplies only the Accept flag and,
# for advertisement changes, a digest of the displayed choices and one bit each.
route() {
    run=/var/run/tailscale-merlin
    exec 7>"$run/route.lock"
    flock -x 7
    live=$(api 'status?peers=false' | jq -er --argjson external "$external" '
        select(.BackendState=="Running" and ($external==false or (.TUN|type)=="boolean")) |
        if .TUN==false then "userspace" else "kernel" end') || exit 1
    request=$1
    # A request ID distinguishes this response from an earlier cancelled Apply.
    case $request in r[0-9]*_*) request=${request#*_};; esac
    reviewed=
    case $request in y*_*) reviewed=${request%%_*}; request=${request#*_};; esac
    config_key=
    case $request in t*_*)
        config_key=${request%%_*}; config_key=${config_key#t}; request=${request#*_}
        $external && printf '%s\n' "$config_key" | grep -Eq '^[0-9a-f]{12}$' || exit 1;;
    esac
    accept=${request%%_*}
    read_mode || exit 1
    detected=$(detected_subnets) || exit 1
    prefs=$(route_prefs) || exit 1
    routes=$(printf '%s' "$prefs" | jq -ce '.routes') || exit 1
    choices=$(subnet_choices "$routes" "$detected") || exit 1
    bits= selected=null
    action=$1
    set --
    case $request in
        [01k]_*)
            bits=${request##*_}
            case $bits in ''|*[!01]*) exit 1;; esac
            [ "$choices" != '[]' ] && [ "$request" = "${accept}_$(route_key "$choices")_$bits" ] || exit 1
            selected=$(printf '%s' "$choices" | jq -ce --arg bits "$bits" '
                select(length == ($bits | length)) |
                [to_entries[] | .key as $i | select($bits[$i:$i+1]=="1") | .value]') || exit 1
            cidrs=$(printf '%s' "$selected" | jq -er 'map(.cidr) | join(",")') || exit 1
            set -- "--advertise-routes=$cidrs";;
        [01]) ;;
        k) [ -n "$config_key" ] || exit 1;; # Save the displayed settings in TAILMON only.
        *) exit 1;;
    esac
    accepting=$accept
    if [ "$accept" = k ] && printf '%s' "$prefs" | jq -e '.acceptRoutes' >/dev/null; then accepting=1; fi
    if [ "$request" != k ] && [ "$live" = kernel ] && [ "$accepting" = 1 ]; then
        conflicts=$(route_conflicts "$choices" "$bits" "$accept") || exit 1
        if [ "$conflicts" != '[]' ]; then
            # Do not let an earlier confirmation cover a different change or peer.
            key=$(route_key "$request:$conflicts")
            if [ "$reviewed" != "y$key" ]; then
                warning=$(jq -cn --arg action "start_tailscaleroutes_$action" --arg key "$key" \
                    --argjson conflicts "$conflicts" '{action:$action,key:$key,conflicts:$conflicts}')
                status "$warning"
                return
            fi
        fi
    fi
    if $external; then
        if ! external_routes "$selected"; then
            status "$(jq -cn --arg action "start_tailscaleroutes_$action" '{action:$action,failed:true}')"
            exit 1
        fi
    else
        case $accept in
            1) set -- "$@" --accept-routes=true;;
            0) set -- "$@" --accept-routes=false;;
        esac
        /jffs/scripts/tailscale-merlin cli set "$@" || exit 1
    fi
    if [ "$request" != "$accept" ]; then
        # Only an explicit new IPv4 selection requests forwarding. Withdrawing
        # a route never disables forwarding without separate confirmation.
        if [ "$live" = kernel ] && printf '%s' "$selected" | jq -e 'any(.[]; (.selected | not) and (.cidr | contains(":") | not))' >/dev/null; then
            request_forwarding
        elif has_ipv4_subnet "$routes" && printf '%s' "$selected" | jq -e 'all(.[]; .cidr | contains(":"))' >/dev/null; then
            after_withdrawal
        fi
    fi
    status
}

# Recheck before interrupting a connection: the page may be out of date.
restart() {
    exec 7>/var/run/tailscale-merlin/route.lock
    flock -x 7
    status
    jq -e '.state == "Running" and .ip6State == "inactive"' "$web/tailscale-merlin.asp" >/dev/null || return 0
    /jffs/scripts/tailscale-merlin restart
    flock -u 7
    # The LocalAPI can respond before the tunnel address is installed.
    i=0
    while [ "$i" -lt 12 ]; do
        sleep 1
        status
        if jq -e '.online and .ip6State == "active"' "$web/tailscale-merlin.asp" >/dev/null; then return; fi
        i=$((i+1))
    done
}

# Change just WantRunning, as in tailscale down and a bare up on a registered
# profile. Don't wait indefinitely for a connection or initiate a fresh login.
connection() {
    run=/var/run/tailscale-merlin
    exec 7>"$run/route.lock"
    flock -x 7
    state=$(connection_status | jq -r 'if .canPause then "Active" else .BackendState end')
    case $1:$state in
        pause:Active) want=false;;
        resume:Stopped) want=true;;
        *) status; exit 1;;
    esac
    if $external && [ "$1" = pause ] && keepalive; then status; exit 1; fi
    if ! curl -qfs --max-time 5 --unix-socket "$socket" \
        -X PATCH -H 'Content-Type: application/json' -d "{\"WantRunningSet\":true,\"WantRunning\":$want}" \
        http://local-tailscaled.sock/localapi/v0/prefs >/dev/null; then
        logger -t TailscaleUpdate "Could not $1 Tailscale"
        status
        exit 1
    fi
    flock -u 7
    # Resuming can briefly leave the backend in Starting. Refresh the snapshot
    # without waiting for the next scheduled check.
    i=0
    while [ "$i" -lt 10 ]; do
        status
        state=$(jq -r '.state' "$web/tailscale-merlin.asp")
        case $1:$state in pause:Running|pause:Starting|pause:NoState|pause:NeedsMachineAuth|resume:Stopped|resume:Starting) ;; *) return;; esac
        sleep 1
        i=$((i+1))
    done
    status
}

# Successful logout deletes the current profile, including its routes. Do not
# withdraw routes before logout: if it fails we want to keep the old settings.
logout() {
    run=/var/run/tailscale-merlin
    exec 7>"$run/setup.lock" 8>"$run/route.lock"
    flock -n 7 || exit 1
    flock -x 8
    api 'status?peers=false' | jq -e '.BackendState=="Running" or .BackendState=="Stopped"' >/dev/null || exit 1
    if $external; then
        curl -qfs --max-time 5 --unix-socket "$socket" -X POST http://local-tailscaled.sock/localapi/v0/logout >/dev/null || exit 1
    elif ! /jffs/scripts/tailscale-merlin cli logout; then
        logger -t TailscaleUpdate 'Tailscale logout failed'
        status
        exit 1
    fi
    rm -f "$web/tailscale-register.asp"
    after_withdrawal
    status
}

# The installer waits only for LocalAPI. Signing in is a separate Merlin action.
wait_for_daemon() {
    i=0
    while [ "$i" -lt 20 ]; do
        state=$(api 'status?peers=false' | jq -r '.BackendState // ""')
        case $state in
            NeedsLogin|Running|Starting|Stopped|NeedsMachineAuth) return 0;;
        esac
        sleep 1
        i=$((i+1))
    done
    echo 'Tailscale did not start. Check /var/run/tailscale-merlin/daemon.log.' >&2
    exit 1
}

# Never publish CLI output, which can contain sign-in links or private settings.
registration_error() {
    jq -n --arg request "$request" --arg error "$1" '{request:$request, error:$error}' > "$run/login.new"
    mv "$run/login.new" "$link"
    status
    exit 1
}

interactive_login() {
    curl -qfs --max-time 5 --unix-socket "$socket" \
        -X POST http://local-tailscaled.sock/localapi/v0/login-interactive >/dev/null
}

# Remote removal leaves the local profile (and possibly its node key) intact.
# Unlike 'up', 'set' leaves unrelated settings alone. Request interactive login
# explicitly, even when tailscaled still has the removed node's key.
setup() {
    request=$1
    case $request in *[!0-9a-fklnt_]*) exit 1;; esac
    printf '%s\n' "$request" | grep -Eq '^(n[0-9]+|[cklt][0-9]+_[0-9a-f]{12})$' || exit 1
    link=$web/tailscale-register.asp
    run=/var/run/tailscale-merlin
    umask 077
    exec 7>"$run/setup.lock" 8>"$run/route.lock"
    flock -n 7 || exit 0
    flock -x 8
    rm -f "$link"
    api 'status?peers=false' | jq -e '.BackendState=="NeedsLogin"' >/dev/null || registration_error state
    prefs=$(route_prefs) || registration_error prefs
    routes=$(printf '%s' "$prefs" | jq -ce '.routes') || registration_error prefs
    tailmon_routes=null
    if $external; then
        tailmon_settings
        registration_review || registration_error prefs
    else
        key=$(route_key "$routes")
    fi
    case $request in
        n*) [ -z "$key" ] || registration_error confirm;;
        *) [ -n "$key" ] && [ "${request#*_}" = "$key" ] || registration_error confirm;;
    esac
    # The browser chooses a source, never a list of addresses. An empty
    # source is not a substitute for an explicit Clear.
    case $request in
        n*) target='[]';;
        # A cached RC2 page may still offer Keep. It must never overwrite TAILMON.
        k*) [ "$routes" != '[]' ] || registration_error confirm
            [ "$tailmon_routes" = null ] || [ "$tailmon_routes" = "$routes" ] || registration_error confirm
            target=$routes;;
        l*|t*)
            [ "$tailmon_routes" != null ] && [ "$tailmon_routes" != "$routes" ] || registration_error confirm
            case $request in l*) target=$routes;; t*) target=$tailmon_routes;; esac
            [ "$target" != '[]' ] || registration_error confirm;;
        c*) target='[]';;
    esac
    if $external; then
        # Custom and unreadable configurations can only keep local routes.
        if [ "$saved" != null ] && [ "$tailmon_routes" = null ] && [ "$target" != "$routes" ]; then
            registration_error tailmon
        fi
        case $request in
            l*|t*|c*) external_routes register "$target" || registration_error sync;;
        esac
    else
        set -- --accept-dns=false --auto-update=false
        case $request in k*) ;; *) set -- "$@" --advertise-routes= --advertise-exit-node=false;; esac
        /jffs/scripts/tailscale-merlin cli set "$@" >/dev/null 2>&1 || registration_error prefs
    fi
    [ "$(advertised_routes)" = "$target" ] || registration_error prefs
    previous=$routes
    routes=$target
    if $external; then
        # Continue registration must match the resulting pair, not the old
        # discrepancy. Stop if another writer changed the saved list.
        expected=$tailmon_routes
        if [ "$expected" != null ]; then expected=$target; fi
        tailmon_settings
        registration_review && [ "$tailmon_routes" = "$expected" ] || registration_error sync
    else
        key=$(route_key "$routes")
    fi
    # Adopting TAILMON's list can withdraw the last IPv4 route too.
    case $request in
        c*) after_withdrawal;;
        t*) if printf '%s' "$previous" | jq -e 'any(.[]; contains(":") | not)' >/dev/null &&
                   ! has_ipv4_subnet "$routes"; then after_withdrawal; fi;;
    esac
    flock -u 8
    interactive_login || registration_error login
    status
    deadline=$(($(date +%s) + 600))
    wait_until=$(($(date +%s) + 25))
    trap 'rm -f "$link" "$run/login.new"' EXIT
    trap 'exit 1' HUP INT TERM
    while [ "$(date +%s)" -lt "$deadline" ]; do
        reply=$(api 'status?peers=false')
        state=$(printf '%s' "$reply" | jq -r '.BackendState')
        case $state in
            Running|NeedsMachineAuth|Starting) break;;
            NeedsLogin)
                if printf '%s' "$reply" | jq -ce --arg request "$request" --argjson deadline "$deadline" --arg routeKey "$key" '
                    .AuthURL // "" | select(test("^https://login[.]tailscale[.]com/a/[a-zA-Z0-9_-]+\\z")) |
                    {url: ., until: $deadline, request: $request, routeKey: $routeKey}' > "$run/login.new"; then
                    mv "$run/login.new" "$link"
                else
                    rm -f "$link"
                fi;;
            *) rm -f "$link";;
        esac
        if [ ! -s "$link" ] && [ "$(date +%s)" -ge "$wait_until" ]; then
            trap - EXIT HUP INT TERM
            registration_error timeout
        fi
        sleep 2
    done
    rm -f "$link" "$run/login.new"
    trap - EXIT HUP INT TERM
    status
}

if $external; then
    case ${1:-} in restart|restore) exit 1;; esac
fi
case ${1:-} in
    forward) forward "$2";;
    unforward) unforward;;
    can-remove) can_remove;;
    route) route "$2";;
    setup) setup "$2";;
    restart) restart;;
    pause|resume) connection "$1";;
    logout) logout;;
    ready)
        # An in-place upgrade may reuse a running daemon without calling launch.
        if ! $external && [ -f /jffs/tailscale/forward-lan ]; then restore_forwarding
        else wait_for_daemon; status; fi;;
    restore) restore_forwarding;;
    boot) register; status;;
    remove-menu) remove_menu "$2";;
    status) status;;
    *) echo "Usage: $0 boot|ready|restore|setup|pause|resume|restart|logout|status|forward digest|unforward|route accept[_digest_bits]" >&2; exit 1;;
esac
