#!/bin/sh
# Merlin sidebar entry. All generated files are in RAM.
set -eu
umask 022
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
dir=/jffs/addons/tailscale-merlin
web=/www/user
menu=/www/require/modules/menuTree.js
page=Tailscale_Merlin.asp
url=/user/$page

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
lan_subnet() {
    ip -4 route show dev "$(nvram get lan_ifname)" scope link proto kernel |
        awk '$1 ~ /^[0-9.]+\/[0-9]+$/ {net=$1; n++} END {if (n==1) print net}'
}
status() {
    v4=$(cat /proc/sys/net/ipv4/ip_forward 2>/dev/null || :)
    v6=$(cat /proc/sys/net/ipv6/conf/all/forwarding 2>/dev/null || :)
    # Escape markup in health messages before serving the JSON as an ASP file.
    { api 'status?peers=false'; api prefs; } | jq -res --arg subnet "$(lan_subnet)" --arg v4 "$v4" --arg v6 "$v6" '
        .[0] as $s | .[1] as $p | ($p.AdvertiseRoutes // []) as $routes |
        {time: now | floor,
         state: ($s.BackendState // "Unavailable"), online: ($s.Self.Online == true),
         version: ($s.Version // "" | split("-")[0]),
         warnings: [$s.Health[]? | strings |
             select($s.BackendState != "NeedsLogin" or . != "Tailscale is stopped.") |
             gsub("https://login[.]tailscale[.]com/a/[^[:space:]]+"; "[sign-in link]")],
         ip: ([$s.TailscaleIPs[]? | select(contains(":") | not)][0]),
         subnet: $subnet, routes: $routes,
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
    if [ "$(nvram get sw_mode)" = 3 ] && [ "$(nvram get wlc_psta)" = 1 ]; then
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

# Logout expires the current node key. Keep the installation for registration.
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
    if [ "$(nvram get sw_mode)" = 3 ] && [ "$(nvram get wlc_psta)" = 1 ]; then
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

# Run in the background, not in the installer or Merlin's event handler.
setup() {
    service=/jffs/scripts/tailscale-merlin
    link=$web/tailscale-register.asp
    run=/var/run/tailscale-merlin
    umask 077
    exec 7>"$run/setup.lock"
    flock -n 7 || exit 0
    rm -f "$link"
    api 'status?peers=false' | jq -e '.BackendState=="NeedsLogin"' >/dev/null || { status; return; }
    deadline=$(($(date +%s) + 600))
    # Never log the sign-in URL. Serve it only on the authenticated Merlin page.
    "$service" cli up --accept-dns=false --timeout=10m 7>&- >/dev/null 2>&1 &
    up=$!
    trap 'rm -f "$link" "$run/login.new"; kill "$up" 2>/dev/null || :' EXIT
    trap 'exit 1' HUP INT TERM
    while kill -0 "$up" 2>/dev/null; do
        reply=$(api 'status?peers=false')
        state=$(printf '%s' "$reply" | jq -r '.BackendState')
        if [ "$state" = NeedsLogin ]; then
            if printf '%s' "$reply" | jq -ce --argjson deadline "$deadline" '
                .AuthURL // "" | select(test("^https://login[.]tailscale[.]com/a/[a-zA-Z0-9_-]+\\z")) |
                {url: ., until: $deadline}' > "$run/login.new"; then
                mv "$run/login.new" "$link"
            fi
        else
            rm -f "$link"
            status
        fi
        sleep 2
    done
    result=0
    wait "$up" || result=$?
    trap - EXIT HUP INT TERM
    rm -f "$link" "$run/login.new"
    if [ "$result" = 0 ]; then
        "$service" cli set --auto-update=false || logger -t TailscaleUpdate 'Could not disable built-in updates after registration'
    fi
    status
    return "$result"
}

case ${1:-} in
    route) route "$2" "$3";;
    setup) setup;;
    logout) logout;;
    ready) ready;;
    boot) register; status;;
    status) status;;
    *) echo "Usage: $0 boot|ready|setup|logout|status|route start/stop event" >&2; exit 1;;
esac
