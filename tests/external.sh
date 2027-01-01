#!/bin/sh
# Exercise LocalAPI masks and TAILMON file replacement without a real daemon.
set -eu
dir=$1/external-test
mkdir "$dir"
. ./external.sh
tailmon_config=$dir/tailmon.cfg
socket=/opt/var/run/tailscale/tailscaled.sock
entware=true
has_tailmon() { $entware; }
entware_binary() { :; }
daemon=0
external_socket() { daemon=0; }
route_key() { printf '%s' "$1" | openssl dgst -sha256 -r | cut -c1-12; }
route_prefs() { cat "$dir/prefs"; }
curl() {
    while [ "$1" != -d ]; do shift; done
    echo "$2" > "$dir/mask"
    case ${failure:-} in
        refused) return 1;;
        ignored) return 0;;
        race) echo 'timerloop=99' >> "$tailmon_config";;
    esac
    jq -c --argjson m "$2" '
        if $m.RouteAllSet then .acceptRoutes=$m.RouteAll else . end |
        if $m.AdvertiseRoutesSet then .routes=($m.AdvertiseRoutes|sort) else . end' "$dir/prefs" > "$dir/new"
    mv "$dir/new" "$dir/prefs"
}
cat > "$dir/original" <<'CONFIG'
keepalive=1
tsoperatingmode="Userspace"
exitnode=1
advroutes=1
accroutes=0
sshenable=1
routes="10.0.0.0/8,fd12::/64"
args="--state=/opt/var/tailscaled.state"
customcmdline=""
CONFIG
prefs='{"routes":["0.0.0.0/0","10.0.0.0/8","::/0","fd12::/64"],"acceptRoutes":false}'
routes=$(echo "$prefs" | jq -c .routes)
reset_test() {
    cp "$dir/original" "$tailmon_config"
    config_key=$(route_key "apply:$(tailmon_read "$tailmon_config"):$prefs")
    echo "$prefs" > "$dir/prefs"
    rm -f "$dir/mask"
    failure=
}
reset_test
keepalive
external_status '{"TUN":false}' | jq -e '.storage=="TAILMON" and .networking=="Userspace" and .keepalive and (.different|not)' >/dev/null
bits= accept=1
external_routes null
jq -e '.=={RouteAllSet:true,RouteAll:true}' "$dir/mask" >/dev/null
sed 's/accroutes=0/accroutes=1/' "$dir/original" | cmp - "$tailmon_config"
reset_test
bits=001 accept=k
external_routes '[{"cidr":"192.168.0.0/24"}]'
jq -e '.=={AdvertiseRoutesSet:true,AdvertiseRoutes:["192.168.0.0/24","0.0.0.0/0","::/0"]}' "$dir/mask" >/dev/null
sed 's|^routes=.*|routes="192.168.0.0/24"|' "$dir/original" | cmp - "$tailmon_config"
reset_test
bits=00 accept=1
external_routes '[]'
sed -e 's|^routes=.*|routes=""|' -e 's/advroutes=1/advroutes=0/' -e 's/accroutes=0/accroutes=1/' "$dir/original" | cmp - "$tailmon_config"
for problem in refused ignored race stale duplicate missing custom symlink injection; do
    reset_test
    case $problem in
        refused|ignored|race) failure=$problem;;
        stale) config_key=000000000000;;
        duplicate) echo keepalive=0 >> "$tailmon_config";;
        missing) grep -v '^accroutes=' "$dir/original" > "$tailmon_config";;
        custom) sed 's/Userspace/Custom/' "$dir/original" > "$tailmon_config"; config_key=$(route_key "apply:$(tailmon_read "$tailmon_config"):$prefs");;
        symlink) rm "$tailmon_config"; ln -s "$dir/original" "$tailmon_config";;
        injection) printf 'unsafe="$(touch %s/ran)"\n' "$dir" >> "$tailmon_config";;
    esac
    cp "$tailmon_config" "$dir/expected"
    if external_routes '[]'; then echo "Accepted $problem" >&2; exit 1; fi
    if [ "$problem" = race ]; then echo timerloop=99 >> "$dir/expected"; fi
    cmp "$dir/expected" "$tailmon_config"
    [ ! -e "$dir/ran" ] && [ ! -e "$dir/.routes.$$" ] || exit 1
    if [ -z "$failure" ]; then [ ! -e "$dir/mask" ]; fi
    rm "$tailmon_config"
done
# An independent CLI daemon on the native socket ignores TAILMON entirely.
reset_test
socket=/var/run/tailscale/tailscaled.sock
entware=false
config_key=
if keepalive; then exit 1; fi
external_routes '[]'
cmp "$dir/original" "$tailmon_config"
external_status '{"TUN":true}' | jq -e '.networking=="Kernel" and .tailmon==null' >/dev/null
