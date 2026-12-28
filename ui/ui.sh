#!/bin/sh
# Merlin sidebar entry. All generated files are in RAM.
set -eu
umask 022
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
dir=/jffs/addons/tailscale-merlin
web=/www/user
menu=/www/require/modules/menuTree.js

register() {
    nvram get rc_support | grep -qw am_addons || exit 1
    . /usr/sbin/helper.sh
    exec 8>/tmp/addonwebui.lock
    flock -x 8
    if grep -q 'index: "menu_Tailscale"' "$menu"; then
        # Merlin matches by file contents, so a changed page would get a new slot.
        am_webui_page=$(sed -n '/index: "menu_Tailscale"/{n;s/.*url: "\(user[0-9]*\.asp\)", tabName: "Tailscale".*/\1/p;}' "$menu")
        [ -n "$am_webui_page" ] && grep -q 'id="ts-status"' "$web/$am_webui_page" || exit 1
        cp "$dir/Tailscale.asp" "$web/$am_webui_page.new"
        mv "$web/$am_webui_page.new" "$web/$am_webui_page"
    else
        am_get_webui_page "$dir/Tailscale.asp"
        [ "$am_webui_page" != none ] || exit 1
        grep -q '^return menuTree;' "$menu" || exit 1
        grep -q 'url: "Main_Analysis_Content.asp"' "$menu" || exit 1
        cp "$dir/Tailscale.asp" "$web/$am_webui_page"
        echo Tailscale > "$web/${am_webui_page%.asp}.title"
        # Insert after Network Tools, preserving other add-ons and the stock CSS.
        {
            sed '/^return menuTree;/,$d' "$menu"
            cat <<JS
var tools = menuTree.list.findIndex(function (item) {
    return item.tab.some(function (tab) { return tab.url === "Main_Analysis_Content.asp"; });
});
if (tools !== -1) {
    menuTree.list.splice(tools + 1, 0, {menuName: "Tailscale", index: "menu_Tailscale",
        tab: [{url: "$am_webui_page", tabName: "Tailscale"}]});
    var dots = document.createElement("style");
    dots.textContent = ".menu_Tailscale:before{content:'';display:block;position:relative;top:15px;left:15px;width:6px;height:6px;border-radius:50%;background:#fff;box-shadow:-9px 0 #fff,9px 0 #fff,0 9px #fff,-9px -9px #ffffff66,0 -9px #ffffff66,9px -9px #ffffff66,-9px 9px #ffffff66,9px 9px #ffffff66}";
    document.head.appendChild(dots);
}
JS
            sed -n '/^return menuTree;/,$p' "$menu"
        } > /tmp/menuTree.js.new
        if grep -q " $menu " /proc/mounts; then umount "$menu"; fi
        mv /tmp/menuTree.js.new /tmp/menuTree.js
        mount -o bind /tmp/menuTree.js "$menu"
    fi
    flock -u 8
    cru a TailscaleStatus "* * * * * $dir/ui.sh status"
    echo "Advanced Settings > Tailscale (/$am_webui_page)"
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
    { api 'status?peers=false'; api prefs; } | jq -ces --arg subnet "$(lan_subnet)" --arg v4 "$v4" --arg v6 "$v6" '
        .[0] as $s | .[1] as $p | ($p.AdvertiseRoutes // []) as $routes |
        {time: now | floor,
         state: ($s.BackendState // "Unavailable"), online: ($s.Self.Online == true),
         version: ($s.Version // "" | split("-")[0]), warnings: ($s.Health | length),
         ip: ([$s.TailscaleIPs[]? | select(contains(":") | not)][0]),
         subnet: $subnet, routes: $routes, management: ($p.RunWebClient == true),
         forwardingDisabled: [
             if $v4 == "0" and any($routes[]; contains(":") | not) then "IPv4" else empty end,
             if $v6 == "0" and any($routes[]; contains(":")) then "IPv6" else empty end
         ]}
    ' > "$web/tailscale-merlin.$$.asp"
    mv "$web/tailscale-merlin.$$.asp" "$web/tailscale-merlin.asp"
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
            rm -f /jffs/tailscale/forward-lan
            if [ -f "$run/forwarding" ] && api prefs | jq -e 'has("AdvertiseRoutes") and ([.AdvertiseRoutes[]? | select(contains(":") | not)] | length == 0)' >/dev/null; then
                echo 0 > /proc/sys/net/ipv4/ip_forward
                rm -f "$run/forwarding"
            fi
        fi
    fi
    status
}

# Only offer sign-in while the administrator is running the installer.
setup() {
    service=/jffs/scripts/tailscale-merlin
    link=$web/tailscale-register.asp
    run=/var/run/tailscale-merlin
    exec 7>"$run/setup.lock"
    flock -n 7 || { echo 'Registration already in progress' >&2; exit 1; }
    rm -f "$link"
    i=0
    while [ "$i" -lt 20 ]; do
        i=$((i+1))
        state=$(api 'status?peers=false' | jq -r '.BackendState // ""')
        case $state in
            NeedsLogin) break;;
            Running|Starting|Stopped|NeedsMachineAuth) status; return;;
        esac
        sleep 1
    done
    [ "$state" = NeedsLogin ] || { echo 'Tailscale did not start' >&2; exit 1; }

    # The CLI also prints the login URL. Do not send it to a terminal or log.
    "$service" cli up --accept-dns=false --timeout=10m >/dev/null 2>&1 &
    up=$!
    trap 'rm -f "$link" "$run/login.new"; kill "$up" 2>/dev/null || :' EXIT
    trap 'exit 1' HUP INT TERM
    umask 077
    i=0
    while [ "$i" -lt 30 ]; do
        i=$((i+1))
        if api 'status?peers=false' | jq -ce '
            select(.BackendState=="NeedsLogin") | .AuthURL // "" |
            select(test("^https://login[.]tailscale[.]com/a/[a-zA-Z0-9_-]+\\z")) |
            {url: ., until: ((now|floor)+600)}' > "$run/login.new"; then
            status
            mv "$run/login.new" "$link"
            echo 'In Merlin, open Advanced Settings > Tailscale > Register this device within 10 minutes.'
            break
        fi
        kill -0 "$up" 2>/dev/null || break
        sleep 1
    done
    if [ ! -s "$link" ] && kill -0 "$up" 2>/dev/null; then
        echo 'No Tailscale registration link received. Check connectivity and rerun install.sh.' >&2
        exit 1
    fi
    result=0
    wait "$up" || result=$?
    trap - EXIT HUP INT TERM
    rm -f "$link" "$run/login.new"
    if [ "$result" != 0 ]; then
        status
        echo 'Tailscale sign-in failed or timed out. Rerun install.sh to try again.' >&2
        exit 1
    fi
    "$service" cli set --auto-update=false --webclient
    status
}

case ${1:-} in
    route) route "$2" "$3";;
    setup) setup;;
    boot) register; status;;
    status) status;;
    *) echo "Usage: $0 boot|setup|status|route start/stop event" >&2; exit 1;;
esac
