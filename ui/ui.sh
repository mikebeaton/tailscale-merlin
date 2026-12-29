#!/bin/sh
# Merlin sidebar entry. All generated files are in RAM.
set -eu
umask 022
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
dir=/jffs/addons/tailscale-merlin
web=/www/user
menu=/www/require/modules/menuTree.js
page=Tailscale_Merlin.asp
url=/user/$page

menu_entry() {
    cat <<JS
var tools = menuTree.list.findIndex(function (item) {
    return item.tab.some(function (tab) { return tab.url === "Main_Analysis_Content.asp"; });
});
if (tools !== -1) {
    menuTree.list.splice(tools + 1, 0, {menuName: "Tailscale", index: "menu_Tailscale",
        tab: [{url: "$url", tabName: "Tailscale"}]});
    var dots = document.createElement("style");
    dots.textContent = ".menu_Tailscale:before{content:'';display:block;position:relative;top:15px;left:15px;width:6px;height:6px;border-radius:50%;background:#fff;box-shadow:-9px 0 #fff,9px 0 #fff,0 9px #fff,-9px -9px #ffffff66,0 -9px #ffffff66,9px -9px #ffffff66,-9px 9px #ffffff66,9px 9px #ffffff66}";
    document.head.appendChild(dots);
}
JS
}

# The uninstaller holds addonwebui.lock. Only remove our exact, unique block
# from the shared file that is actually mounted, never from a stale copy.
remove_menu() {
    shared=/tmp/menuTree.js
    [ -f "$menu" ] || exit 1
    if ! grep -Fq 'menu_Tailscale' "$menu"; then return; fi
    [ ! -L "$shared" ] && [ "$shared" -ef "$menu" ] || exit 1
    [ "$(grep -Fc " $menu " /proc/mounts)" = 1 ] || exit 1
    menu_entry > "$1/entry"
    first=$(grep -nFx "$(head -n 1 "$1/entry")" "$menu" | cut -d: -f1)
    case $first in ''|*[!0-9]*) exit 1;; esac
    last=$((first + $(wc -l < "$1/entry") - 1))
    sed -n "${first},${last}p" "$menu" | cmp -s - "$1/entry" || exit 1
    sed "${first},${last}d" "$menu" > "$1/clean"
    if grep -Fq 'menu_Tailscale' "$1/clean"; then exit 1; fi

    # Keep the original available for rollback until the new menu is live.
    umount "$menu"
    if ! cmp -s "$1/clean" "$menu" && ! mount -o bind "$1/clean" "$menu"; then
        mount -o bind "$shared" "$menu"
        exit 1
    fi
    mv -f "$1/clean" "$shared"
}

register() {
    nvram get rc_support | grep -qw am_addons || exit 1
    exec 8>/tmp/addonwebui.lock
    flock -x 8
    if [ -e "$web/$page" ] || [ -L "$web/$page" ]; then
        [ ! -L "$web/$page" ] && grep -q 'id="ts-status"' "$web/$page" || exit 1
    fi
    cp "$dir/$page" "$web/$page.new"
    mv "$web/$page.new" "$web/$page"

    old=
    entry="url: \"$url\", tabName: \"Tailscale\""
    if grep -Fq "$entry" "$menu"; then
        : # Already registered. Only the page needed refreshing.
    elif grep -q 'index: "menu_Tailscale"' "$menu"; then
        # Upgrade the old numbered entry in place without touching other add-ons.
        old=$(sed -n '/index: "menu_Tailscale"/{n;s/.*url: "\(user[0-9][0-9]*\.asp\)", tabName: "Tailscale".*/\1/p;}' "$menu")
        [ -n "$old" ] && grep -q 'id="ts-status"' "$web/$old" || exit 1
        sed '/index: "menu_Tailscale"/{n;s|url: "user[0-9][0-9]*\.asp"|url: "'"$url"'"|;}' "$menu" > /tmp/menuTree.js.new
    else
        grep -q '^return menuTree;' "$menu" || exit 1
        grep -q 'url: "Main_Analysis_Content.asp"' "$menu" || exit 1
        # Insert after Network Tools, preserving other add-ons and the stock CSS.
        {
            sed '/^return menuTree;/,$d' "$menu"
            menu_entry
            sed -n '/^return menuTree;/,$p' "$menu"
        } > /tmp/menuTree.js.new
    fi
    if ! grep -Fq "$entry" "$menu"; then
        grep -Fq "$entry" /tmp/menuTree.js.new || exit 1
        if grep -q " $menu " /proc/mounts; then umount "$menu"; fi
        mv /tmp/menuTree.js.new /tmp/menuTree.js
        mount -o bind /tmp/menuTree.js "$menu"
    fi
    if [ -n "$old" ]; then
        rm -f "$web/$old"
        title=$web/${old%.asp}.title
        if [ -f "$title" ] && [ "$(cat "$title")" = Tailscale ]; then rm "$title"; fi
    fi
    flock -u 8
    cru a TailscaleStatus "* * * * * $dir/ui.sh status"
    echo "Merlin menu: Advanced Settings > Tailscale ($url)"
}

# Only publish the fields the page displays. Never serve raw LocalAPI output.
api() {
    curl -qfs --max-time 2 --unix-socket /var/run/tailscale/tailscaled.sock \
        "http://local-tailscaled.sock/localapi/v0/$1" || echo '{}'
}
media_bridge() {
    [ "$(nvram get sw_mode)" = 3 ] && [ "$(nvram get wlc_psta)" = 1 ]
}
lan_subnet() {
    ip -4 route show dev "$(nvram get lan_ifname)" scope link proto kernel |
        awk '$1 ~ /^[0-9.]+\/[0-9]+$/ {net=$1; n++} END {if (n==1) print net}'
}
# Bind a registration choice to the exact list shown, without accepting routes
# from the browser. The short digest detects a changed list, not authorisation.
advertised_routes() {
    api prefs | jq -ce 'select(has("AdvertiseRoutes")) | (.AdvertiseRoutes // []) | sort'
}
route_key() {
    if [ "$1" != '[]' ]; then printf '%s' "$1" | openssl dgst -sha256 -r | cut -c1-12; fi
}
# The active manifest is replaced on installation and after a successful upgrade.
file_time() {
    date -r "$1" +%s 2>/dev/null || echo null
}
status() {
    routes=$(advertised_routes) || routes='[]'
    v4=$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || :)
    v6=$(cat /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null || :)
    bridge=false
    media_bridge && bridge=true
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
    # Escape markup in health messages before serving the JSON as an ASP file.
    api 'status?peers=false' | jq -re --arg subnet "$(lan_subnet)" --arg v4 "$v4" --arg v6 "$v6" \
        --argjson checked "$(file_time /jffs/tailscale/last-check)" --argjson updated "$(file_time /jffs/tailscale/current)" \
        --arg tunnel6 "$tunnel6" --argjson bridge "$bridge" \
        --argjson routes "$routes" --arg routeKey "$(route_key "$routes")" '
        . as $s |
        ([$s.TailscaleIPs[]? | select(contains(":"))][0]) as $ip6 |
        ($ip6 != null and ($tunnel6 | split("\n") | index($ip6)) != null) as $active6 |
        {time: now | floor,
         state: ($s.BackendState // "Unavailable"), online: ($s.Self.Online == true),
         lastChecked: $checked, lastUpdated: $updated,
         version: ($s.Version // "" | split("-")[0]),
         warnings: [$s.Health[]? | strings |
             select($s.BackendState != "NeedsLogin" or . != "Tailscale is stopped.") |
             gsub("https://login[.]tailscale[.]com/a/[^[:space:]]+"; "[sign-in link]")],
         ip: ([$s.TailscaleIPs[]? | select(contains(":") | not)][0]),
         ip6: (if $active6 then $ip6 else null end),
         mediaBridge: $bridge,
         ip6State: (if $tunnel6 == "routerDisabled" or $tunnel6 == "disabled" or $tunnel6 == "unknown" then $tunnel6
             elif $active6 then "active" elif $ip6 then "inactive" else null end),
         subnet: $subnet, routes: $routes, routeKey: $routeKey,
         lanAllowed: (if $s.BackendState == "Running" and $s.Self.Online == true and
             $subnet != "" and ($routes | index($subnet) != null) and
             ($s.Self.AllowedIPs | type == "array" and length > 0)
             then ($s.Self.AllowedIPs | index($subnet) != null) else null end),
         forwardingDisabled: [
             if $v4 == "0" and any($routes[]; contains(":") | not) then "IPv4" else empty end,
             if $v6 == "0" and any($routes[]; contains(":")) then "IPv6" else empty end
         ]} | @json | gsub("<"; "\\u003c")
    ' > "$web/tailscale-merlin.$$.asp"
    mv "$web/tailscale-merlin.$$.asp" "$web/tailscale-merlin.asp"
}

# Only undo forwarding if this integration was responsible for enabling it.
release_forwarding() {
    rm -f /jffs/tailscale/forward-lan
    if [ -f "$run/forwarding" ] && api prefs | jq -e 'has("AdvertiseRoutes") and ([.AdvertiseRoutes[]? | select(contains(":") | not)] | length == 0)' >/dev/null; then
        echo 0 > /proc/sys/net/ipv4/ip_forward
        rm -f "$run/forwarding"
    fi
}

# Never take a route list from the browser. Check that the LAN is still the
# one displayed and preserve routes configured elsewhere, including exit nodes.
route() {
    run=/var/run/tailscale-merlin
    exec 7>"$run/route.lock"
    flock -x 7
    subnet=$(lan_subnet)
    [ -n "$subnet" ] && [ "$2" = "tailscalelan_$(echo "$subnet" | tr './' '__')" ] || exit 1
    api 'status?peers=false' | jq -e '.BackendState=="Running"' >/dev/null
    routes=$(api prefs | jq -er --arg lan "$subnet" --arg action "$1" '
        select(has("AdvertiseRoutes")) | (.AdvertiseRoutes // []) |
        map(select(. != $lan and . != "0.0.0.0/0" and . != "::/0")) |
        if $action=="start" then . + [$lan] else . end | join(",")')
    /jffs/scripts/tailscale-merlin cli set --advertise-routes="$routes"
    if media_bridge; then
        if [ "$1" = start ]; then
            touch /jffs/tailscale/forward-lan
            if [ "$(cat /proc/sys/net/ipv4/ip_forward)" = 0 ]; then
                echo 1 > /proc/sys/net/ipv4/ip_forward
                touch "$run/forwarding"
            fi
        else
            release_forwarding
        fi
    fi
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
    if ! /jffs/scripts/tailscale-merlin cli logout; then
        logger -t TailscaleUpdate 'Tailscale logout failed'
        status
        exit 1
    fi
    rm -f "$web/tailscale-register.asp"
    if media_bridge; then
        release_forwarding
    fi
    status
}

# The installer waits only for LocalAPI. Signing in is a separate Merlin action.
ready() {
    i=0
    while [ "$i" -lt 20 ]; do
        state=$(api 'status?peers=false' | jq -r '.BackendState // ""')
        case $state in
            NeedsLogin|Running|Starting|Stopped|NeedsMachineAuth) status; return;;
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
    curl -qfs --max-time 5 --unix-socket /var/run/tailscale/tailscaled.sock \
        -X POST http://local-tailscaled.sock/localapi/v0/login-interactive >/dev/null
}

# Remote removal leaves the local profile (and possibly its node key) intact.
# Unlike 'up', 'set' leaves unrelated settings alone. Request interactive login
# explicitly, even when tailscaled still has the removed node's key.
setup() {
    request=$1
    case $request in *[!0-9a-fkn_]*) exit 1;; esac
    printf '%s\n' "$request" | grep -Eq '^(n[0-9]+|[ck][0-9]+_[0-9a-f]{12})$' || exit 1
    link=$web/tailscale-register.asp
    run=/var/run/tailscale-merlin
    umask 077
    exec 7>"$run/setup.lock" 8>"$run/route.lock"
    flock -n 7 || exit 0
    flock -x 8
    rm -f "$link"
    api 'status?peers=false' | jq -e '.BackendState=="NeedsLogin"' >/dev/null || registration_error state
    routes=$(advertised_routes) || registration_error prefs
    key=$(route_key "$routes")
    case $request in
        n*) [ "$routes" = '[]' ] || registration_error confirm;;
        *) [ "${request#*_}" = "$key" ] || registration_error confirm;;
    esac
    set -- --accept-dns=false --auto-update=false
    case $request in
        k*) ;; # Keep all advertisements and leave forwarding alone.
        *)  set -- "$@" --advertise-routes= --advertise-exit-node=false
            routes='[]'
            key=;;
    esac
    /jffs/scripts/tailscale-merlin cli set "$@" >/dev/null 2>&1 || registration_error prefs
    [ "$(advertised_routes)" = "$routes" ] || registration_error prefs
    if [ "$routes" = '[]' ] && media_bridge; then
        release_forwarding
    fi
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
                if printf '%s' "$reply" | jq -ce --argjson deadline "$deadline" --arg routeKey "$key" '
                    .AuthURL // "" | select(test("^https://login[.]tailscale[.]com/a/[a-zA-Z0-9_-]+\\z")) |
                    {url: ., until: $deadline, routeKey: $routeKey}' > "$run/login.new"; then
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

case ${1:-} in
    route) route "$2" "$3";;
    setup) setup "$2";;
    logout) logout;;
    ready) ready;;
    boot) register; status;;
    remove-menu) remove_menu "$2";;
    status) status;;
    *) echo "Usage: $0 boot|ready|setup|logout|status|route start/stop event" >&2; exit 1;;
esac
