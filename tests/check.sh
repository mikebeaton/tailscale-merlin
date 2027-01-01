#!/bin/sh
# Run in the repository root. Never touch a real service, router or account.
set -eu
for file in bundle.sh install.sh tailscale-merlin external.sh forwarding.sh flash.sh migrate.sh hooks.sh nvram.sh uninstall.sh ui/ui.sh; do sh -n "$file"; done
./bundle.sh | cmp - install.sh
sed -n '/^<script>$/,/^<\/script>$/p' ui/Tailscale_Merlin.asp | sed '1d;$d' | node --check
node tests/register.js
bash tests/nvram.sh

# A truncated download must not start installing, even between complete commands.
# Check the syntax only: never run the real installer on the build host.
if sed '$d' install.sh | sh -n 2>/dev/null; then exit 1; fi

# Extract the embedded files, stopping before any installation commands.
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
mkdir -p "$t/payload/ui"
sed -n '/^cat > tailscale-merlin /,/^# Check for conflicts/p' install.sh > "$t/extract"
(cd "$t/payload" && sh "$t/extract")
for file in tailscale-merlin external.sh forwarding.sh flash.sh migrate.sh hooks.sh nvram.sh uninstall.sh ui/ui.sh; do cmp "$file" "$t/payload/$file"; done
page=ui/Tailscale_Merlin.asp
version=${RELEASE_TAG:-}
if [ -z "$version" ]; then
    version=unversioned
    if [ -e .git ]; then
        version=$(git rev-parse --short=8 HEAD)
        if [ -n "$(git status --porcelain)" ]; then version=$version-dirty; fi
    fi
fi
grep -Fq "tailscale-merlin</a> $version</div>" "$t/payload/$page"
grep -Fq '<iframe name="hidden_frame" id="hidden_frame"' "$t/payload/$page"
sed "s|<!--build-version-->| $version|" "$page" | cmp - "$t/payload/$page"

# Exercise the actual setup and snapshot functions with synthetic LocalAPI replies.
mkdir "$t/web" "$t/run" "$t/bin"
cat > "$t/bin/service" <<'MOCK'
#!/bin/sh
echo "$*" >> "$T/calls"
if [ "$1" = restart ]; then
    echo '    inet6 fd7a:115c:a1e0::1/128 scope global' >> "$T/tunnel6"
elif [ "$2" = logout ]; then
    [ ! -e "$T/refuse" ] || exit 1
    echo NeedsLogin > "$T/state"
    echo '{"AdvertiseRoutes":null}' > "$T/prefs"
elif [ "$2" = set ] && [ "${3#--accept-routes=}" != "$3" ]; then
    jq --argjson accept "${3#*=}" '.RouteAll=$accept' "$T/prefs" > "$T/new" && mv "$T/new" "$T/prefs"
elif [ "$2" = set ] && [ "$3" = --accept-dns=false ]; then
    if [ -e "$T/refuse" ]; then echo 'secret https://login.tailscale.com/a/private' >&2; exit 1; fi
    if [ "${5:-}" = --advertise-routes= ] && [ ! -e "$T/keep" ]; then
        jq '.AdvertiseRoutes=null' "$T/prefs" > "$T/new" && mv "$T/new" "$T/prefs"
    fi
else
    [ "$2" = set ] && [ ! -f "$T/refuse" ] || exit 1
    jq --arg routes "${3#*=}" '.AdvertiseRoutes = (($routes|split(",")) +
        [.AdvertiseRoutes[]? | select(.=="0.0.0.0/0" or .=="::/0")])' "$T/prefs" > "$T/new" && mv "$T/new" "$T/prefs"
fi
MOCK
chmod +x "$t/bin/service"
export T=$t
sed -e 's@/jffs/scripts/init-start@$T/init-start@g' -e 's@/proc/sys/net/ipv4/ip_forward@$T/ip_forward@g' forwarding.sh > "$t/forwarding.sh"
sed -e 's@/jffs/scripts/tailscale-merlin@$T/bin/service@g' \
    -e 's@/var/run/tailscale-merlin@$T/run@g' -e 's@/www/user@$T/web@g' \
    -e 's@"$dir/forwarding.sh"@"$T/forwarding.sh"@' \
    -e 's@/jffs/tailscale/@$T/@g' -e 's@/proc/sys/net/ipv4/ip_forward@$T/ip_forward@g' \
    -e 's@/proc/sys/net/ipv6/conf/@$T/conf/@g' \
    -e 's|^dir=/jffs/addons/tailscale-merlin$|dir=.|' \
    -e '/^case ${1:-} in/,$d' ui/ui.sh > "$t/test"
cat >> "$t/test" <<'MOCK'
nvram() {
    if [ "$2" = "${FAIL_KEY:-}" ]; then echo 1; return 1; fi
    case $2 in sw_mode) echo "${MODE:-3}";; wlc_psta) echo "${PSTA:-1}";; lan_ifname) echo br0;; wan0_ifname) echo eth0;; sr_enable_x) echo 1;; sr_rulelist) echo "${RULES:-}";; esac; }
logger() { :; }
echo 0 > "$T/ip_forward"
ip() {
    if [ "${5:-}" = 52 ]; then
        [ "$1" = -4 ] && [ -f "$T/table52" ] && cat "$T/table52"
        return 0
    fi
    case $1 in
        -6) [ "$2" = addr ] && [ -f "$T/tunnel6" ] && cat "$T/tunnel6";;
        -4) cat "$T/net";;
    esac
}
flock() { :; }
curl() {
    while [ "$1" != -X ]; do shift; done
    [ "$2" = PATCH ] && [ "$5" = -d ] && [ "$7" = http://local-tailscaled.sock/localapi/v0/prefs ] || exit 1
    echo "$6" >> "$T/calls"
    case $6 in
        '{"WantRunningSet":true,"WantRunning":false}') echo Stopped > "$T/state";;
        '{"WantRunningSet":true,"WantRunning":true}') echo Running > "$T/state";;
        *) exit 1;;
    esac
}
# Signing in is asynchronous. Complete it only after a validated link appears.
interactive_login() {
    echo login >> "$T/calls"
    if [ -e "$T/preserved" ]; then
        cmp "$T/preserved" "$T/prefs" || exit 1
    else
        jq -e '.AdvertiseRoutes == null' "$T/prefs" >/dev/null || exit 1
    fi
    [ ! -e "$T/no-login" ]
}
sleep() {
    [ -s "$web/tailscale-register.asp" ] || exit 1
    cp "$web/tailscale-register.asp" "$T/link"
    echo Running > "$T/state"
}
api() {
    case $1 in
        prefs) cat "$T/prefs";;
        *) if [ -s "$T/health" ]; then cat "$T/health"; return; fi
           printf '{"BackendState":"%s","AuthURL":"https://login.tailscale.com/a/test-only","Self":{"Online":true},"Health":["Tailscale is stopped."]}\n' "$(cat "$T/state")";;
    esac
}
echo '{"AdvertiseRoutes":null,"secret":"private"}' > "$T/prefs"
: > "$T/net"
echo NeedsLogin > "$T/state"
touch "$T/current"
wait_for_daemon
status
[ ! -e "$T/calls" ] && [ ! -e "$web/tailscale-register.asp" ] || exit 1
jq -e '.state == "NeedsLogin" and .warnings == [] and .lastChecked == null and .lastUpdated > 0' "$web/tailscale-merlin.asp" >/dev/null
touch "$T/last-check"
status
jq -e --argjson checked "$(date -r "$T/last-check" +%s)" '.lastChecked == $checked' "$web/tailscale-merlin.asp" >/dev/null
(setup n1)
jq -e '.url == "https://login.tailscale.com/a/test-only" and .until > now' "$T/link" >/dev/null
[ ! -e "$web/tailscale-register.asp" ]
jq -e '.state == "Running" and .routes == [] and .choices == []' "$web/tailscale-merlin.asp" >/dev/null
if grep -Eq 'test-only|private' "$web/tailscale-merlin.asp"; then exit 1; fi
grep -Fxq 'cli set --accept-dns=false --auto-update=false --advertise-routes= --advertise-exit-node=false' "$T/calls"
grep -Fxq 'login' "$T/calls"
if (setup n2); then exit 1; fi
[ "$(wc -l < "$T/calls")" -eq 2 ]
echo '192.168.4.0/23 dev br0 proto kernel scope link src 192.168.4.22' > "$T/net"
choice_key() { read_mode; route_key "$(subnet_choices "$(advertised_routes)" "$(detected_subnets)")"; }
# A failed NVRAM read is not an empty network configuration.
cp "$web/tailscale-merlin.asp" "$T/before"
for key in sw_mode wlc_psta lan_ifname sr_enable_x sr_rulelist; do
    if (FAIL_KEY=$key; status) 2> "$T/err"; then exit 1; fi
    grep -Fq "NVRAM read failed: $key" "$T/err"
    cmp "$T/before" "$web/tailscale-merlin.asp"
done
if (FAIL_KEY=lan_ifname; route 1) 2> "$T/err"; then exit 1; fi
grep -Fq 'NVRAM read failed: lan_ifname' "$T/err"
[ "$(wc -l < "$T/calls")" -eq 2 ]
# Mode 3 alone is not sufficient evidence to turn forwarding off.
edit_forwarding add
echo 1 > "$T/ip_forward"
if (FAIL_KEY=wlc_psta; remove_forwarding confirmed) 2> "$T/err"; then exit 1; fi
grep -Fq 'NVRAM read failed: wlc_psta' "$T/err"
if (MODE=2; remove_forwarding confirmed) || (MODE=3; PSTA=2; remove_forwarding confirmed); then exit 1; fi
if (MODE=3; PSTA=0; remove_forwarding automatic); then exit 1; fi
owns_forwarding && [ "$(cat "$ip_forward")" = 1 ] || exit 1
rm "$startup"
echo 0 > "$T/ip_forward"
route "k_$(choice_key)_1"
grep -Fxq 'cli set --advertise-routes=192.168.4.0/23' "$T/calls"
echo '{"AdvertiseRoutes":["192.168.4.0/23","10.1.0.0/16","::/0","0.0.0.0/0"]}' > "$T/prefs"
route "k_$(choice_key)_01"
grep -Fxq 'cli set --advertise-routes=10.1.0.0/16' "$T/calls"
echo '{"AdvertiseRoutes":["192.168.4.0/23"]}' > "$T/prefs"
route "k_$(choice_key)_0"
grep -Fxq 'cli set --advertise-routes=' "$T/calls"
# Keep a WAN advertisement, withdraw an orphan, add a Merlin static route.
# Never offer learned, link-local or default routes, or overwrite newer edits.
(
    MODE=1
    RULES='<10.0.0.0>255.255.0.0>192.168.4.2>1>LAN'
    cp "$T/net" "$T/lan"
    cat >> "$T/net" <<'NET'
192.168.1.0/24 dev eth0 proto kernel scope link src 192.168.1.55
192.168.1.254 dev eth0 proto kernel scope link
10.0.0.0/16 via 192.168.4.2 dev br0
10.0.0.0/8 via 192.168.4.2 dev br0
10.0.1.0/24 dev tailscale0 proto kernel scope link
fd12::/64 dev br0 proto kernel metric 256
fe80::/64 dev br0 proto kernel metric 256
default via 192.168.1.254 dev eth0
NET
    echo '{"AdvertiseRoutes":["192.168.1.0/24","10.1.0.0/16","::/0","0.0.0.0/0"]}' > "$T/prefs"
    status
    jq -e '(.choices|map(.kind))==["LAN","LAN","WAN","Static",""] and
        (.choices|map(select(.selected)|.cidr))==["192.168.1.0/24","10.1.0.0/16"]' "$web/tailscale-merlin.asp" >/dev/null
    id=$(choice_key)
    : > "$T/calls"
    (route "1_${id}_00110")
    [ "$(cat "$T/calls")" = 'cli set --advertise-routes=192.168.1.0/24,10.0.0.0/16 --accept-routes=true' ]
    : > "$T/calls"
    if (route "1_${id}_0011") || (route "1_${id}_0011x"); then exit 1; fi
    echo '{"AdvertiseRoutes":["192.168.4.0/23"]}' > "$T/prefs"
    if (route "1_${id}_00110"); then exit 1; fi
    id=$(choice_key)
    mv "$T/lan" "$T/net"
    if (route "1_${id}_1"); then exit 1; fi
    [ ! -s "$T/calls" ]
)
# An offline backup matters when withdrawing, not when accepting routes.
# Check at Apply time and repeat the warning if the competing peer changes.
(
    snapshot=$web/tailscale-merlin.asp
    echo '{"AdvertiseRoutes":["192.168.4.0/23"],"RouteAll":false}' > "$T/prefs"
    echo '{"BackendState":"Running","Peer":{"x":{"DNSName":"mac.example.","Online":false,"AllowedIPs":["192.168.4.0/23"]}}}' > "$T/health"
    (route r11_1)
    grep -Fxq 'cli set --accept-routes=true' "$T/calls"
    : > "$T/calls"
    change=k_$(choice_key)_0
    (route "r12_$change")
    jq -e --arg event "start_tailscaleroutes_r12_$change" '.routeWarning.action==$event and
        .routeWarning.conflicts==[{cidr:"192.168.4.0/23",device:"mac",withdraw:true}]' "$snapshot" >/dev/null
    old=$(jq -er .routeWarning.key "$snapshot")
    echo '{"BackendState":"Running","Peer":{"y":{"DNSName":"other.example.","PrimaryRoutes":["192.168.4.0/23"]}}}' > "$T/health"
    (route "r13_y${old}_$change")
    [ ! -s "$T/calls" ]
    key=$(jq -er .routeWarning.key "$snapshot")
    [ "$key" != "$old" ]
    (route "r14_y${key}_$change")
    [ "$(cat "$T/calls")" = 'cli set --advertise-routes=' ]
    jq -e '.routeWarning==null' "$snapshot" >/dev/null
    : > "$T/calls"
    echo '{"AdvertiseRoutes":null,"RouteAll":false}' > "$T/prefs"
    (route r15_1)
    jq -e '.routeWarning.conflicts==[{cidr:"192.168.4.0/23",device:"other",withdraw:false}]' "$snapshot" >/dev/null
    [ ! -s "$T/calls" ]
    echo '{"AdvertiseRoutes":["192.168.4.0/23"],"RouteAll":true}' > "$T/prefs"
    (route "r16_0_$(choice_key)_0")
    [ "$(cat "$T/calls")" = 'cli set --advertise-routes= --accept-routes=false' ]
    rm "$T/health"
)
# A backup may be invisible to the primary. Warn even without a peer match,
# but not for an undetected route alone or a change that disables acceptance.
(
    echo '{"AdvertiseRoutes":["192.168.4.0/23"],"RouteAll":true}' > "$T/prefs"
    : > "$T/calls"
    change=k_$(choice_key)_0
    (route "r17_$change")
    [ ! -s "$T/calls" ]
    jq -e '.routeWarning.conflicts==[{cidr:"192.168.4.0/23",device:null,withdraw:true}]' "$web/tailscale-merlin.asp" >/dev/null
    key=$(jq -er .routeWarning.key "$web/tailscale-merlin.asp")
    (route "r18_y${key}_$change")
    [ "$(cat "$T/calls")" = 'cli set --advertise-routes=' ]
    choices='[{"cidr":"192.168.4.0/23","kind":"WAN","selected":true},{"cidr":"10.0.0.0/8","kind":"","selected":true}]'
    [ "$(route_conflicts "$choices" 10 k)" = '[]' ]
    route_conflicts "$choices" 00 1 | jq -e 'length==1 and .[0].cidr=="192.168.4.0/23"' >/dev/null
)
# Manual repair in either installation is bound to the live advertisements.
for installation in true false; do (
    external=$installation
    PSTA=0
    if $external; then external_status() { echo '{}'; }; fi
    rm -f "$startup"
    echo 0 > "$ip_forward"
    echo '{"AdvertiseRoutes":["10.0.0.0/8"]}' > "$T/prefs"
    id=$(route_key "$(advertised_routes)")
    echo '{"BackendState":"Running","TUN":true}' > "$T/health"
    if (forward bad); then exit 1; fi
    echo '{"AdvertiseRoutes":null}' > "$T/prefs"
    if (forward "$id"); then exit 1; fi
    echo '{"AdvertiseRoutes":["10.0.0.0/8"]}' > "$T/prefs"
    if $external; then
        echo '{"BackendState":"Running","TUN":false}' > "$T/health"
        if (forward "$id"); then exit 1; fi
        echo '{"BackendState":"Running","TUN":true}' > "$T/health"
    fi
    [ "$(cat "$ip_forward")" = 0 ]
    echo 1 > "$ip_forward"
    (forward "$id")
    [ ! -e "$startup" ]
    echo 0 > "$ip_forward"
    (forward "$id")
    owns_forwarding && [ "$(cat "$ip_forward")" = 1 ] && [ ! -e "$T/forward-lan" ] || exit 1
    jq -e '.forwardingOwned and .forwardingCanDisable and .forwardingDisabled == []' "$web/tailscale-merlin.asp" >/dev/null
    # A competing command, link or unknown hook is never overwritten or owned.
    echo "$forward_cmd" >> "$startup"
    if owns_forwarding || remove_forwarding confirmed; then exit 1; fi
    rm "$startup"
    ln -s "$T/prefs" "$startup"
    if edit_forwarding add; then exit 1; fi
    rm "$startup"
    # TAILMON's literal command needs no changes, even if disabled this boot.
    printf '#!/bin/sh\n%s\n' "$forward_cmd" > "$startup"
    chmod 750 "$startup"
    cp "$startup" "$T/original"
    echo 0 > "$ip_forward"
    (forward "$id")
    cmp "$T/original" "$startup"
    if owns_forwarding; then exit 1; fi
    [ "$(cat "$ip_forward")" = 1 ]
    rm "$startup" "$T/health"
); done
# Explicit selection persists. Withdrawal alone never turns forwarding off.
for MODE in 1 3; do
    PSTA=0
    echo 0 > "$ip_forward"
    echo '{"AdvertiseRoutes":null}' > "$T/prefs"
    touch "$T/refuse"
    if (route "k_$(choice_key)_1"); then exit 1; fi
    rm "$T/refuse"
    [ ! -e "$startup" ] && [ "$(cat "$ip_forward")" = 0 ] || exit 1
    if [ "$MODE" = 1 ]; then
        printf '#!/bin/sh\nexit 0\n' > "$startup"
        chmod 750 "$startup"
        cp "$startup" "$T/original"
    fi
    (route "k_$(choice_key)_1")
    owns_forwarding && [ "$(cat "$ip_forward")" = 1 ] || exit 1
    echo 0 > "$ip_forward"
    "$startup"
    [ "$(cat "$ip_forward")" = 1 ]
    # An exit node still needs forwarding after its last subnet is withdrawn.
    echo '{"AdvertiseRoutes":["192.168.4.0/23","0.0.0.0/0","::/0"]}' > "$T/prefs"
    (route "k_$(choice_key)_0")
    owns_forwarding && [ "$(cat "$ip_forward")" = 1 ] || exit 1
    echo '{"AdvertiseRoutes":["192.168.4.0/23"]}' > "$T/prefs"
    (route "k_$(choice_key)_0")
    [ "$(cat "$ip_forward")" = 1 ]
    if [ "$MODE" = 1 ]; then
        # Wireless Router: no second action. Keep live forwarding and other hooks.
        cmp "$T/original" "$startup"
        [ "$(ls -ld "$startup" | cut -c1-10)" = '-rwxr-x---' ]
        jq -e '(.forwardingOwned or .forwardingCanDisable) | not' "$web/tailscale-merlin.asp" >/dev/null
        rm "$startup"
        continue
    fi
    owns_forwarding
    for stale in '["::/0"]' '["0.0.0.0/0"]' '["10.0.0.0/8"]' 'false'; do
        echo "{\"AdvertiseRoutes\":$stale}" > "$T/prefs"
        (unforward)
        owns_forwarding && [ "$(cat "$ip_forward")" = 1 ] || exit 1
        jq -e '.forwardingError != ""' "$web/tailscale-merlin.asp" >/dev/null
    done
    echo '{"AdvertiseRoutes":["fdab::/64"]}' > "$T/prefs"
    (unforward)
    [ "$(cat "$ip_forward")" = 0 ] && [ ! -e "$startup" ] || exit 1
done
unset MODE PSTA
# Upgrade a pre-1.9 preference only while an IPv4 subnet is still advertised.
touch "$T/forward-lan"
echo '{"AdvertiseRoutes":["::/0","0.0.0.0/0","fdab::/64"]}' > "$T/prefs"
(restore_forwarding)
[ ! -e "$startup" ] && [ ! -e "$T/forward-lan" ] || exit 1
echo '{"AdvertiseRoutes":["192.168.4.0/23"]}' > "$T/prefs"
touch "$T/forward-lan" "$T/run/forwarding"
echo 1 > "$ip_forward"
(restore_forwarding)
owns_forwarding && [ ! -e "$T/forward-lan" ] && [ ! -e "$T/run/forwarding" ] || exit 1
# Accepting peer routes and pausing must preserve our own advertisements.
(route 1)
grep -Fxq 'cli set --accept-routes=true' "$T/calls"
# A change of primary can redirect a connected subnet without any local edit.
printf '%s\n' '192.168.4.0/23 dev tailscale0' '10.0.0.0/8' '100.64.0.2' > "$T/table52"
status
jq -e '.localConflicts == ["192.168.4.0/23"]' "$web/tailscale-merlin.asp" >/dev/null
echo '10.0.0.0/8' > "$T/table52"
status
jq -e '.localConflicts == []' "$web/tailscale-merlin.asp" >/dev/null
rm "$T/table52"
cp "$T/prefs" "$T/initial"
(connection pause)
jq -e '.state == "Stopped" and .warnings == [] and .acceptRoutes and .routes == ["192.168.4.0/23"]' "$web/tailscale-merlin.asp" >/dev/null
if (connection pause) || (route 0); then exit 1; fi
(connection resume)
cmp "$T/prefs" "$T/initial"
jq -e '.state == "Running" and .acceptRoutes' "$web/tailscale-merlin.asp" >/dev/null
(route 0)
grep -Fxq 'cli set --accept-routes=false' "$T/calls"
jq -e '.acceptRoutes == false and .routes == ["192.168.4.0/23"]' "$web/tailscale-merlin.asp" >/dev/null
# Apply both changes with one command, never partially apply a stale LAN change.
: > "$T/calls"
if (route 1_aaaaaaaaaaaa_1) || (route 11) || (route kk) || (route 1_junk); then exit 1; fi
[ ! -s "$T/calls" ]
(route "1_$(choice_key)_1")
[ "$(cat "$T/calls")" = 'cli set --advertise-routes=192.168.4.0/23 --accept-routes=true' ]
for state in NoState Starting NeedsMachineAuth Running; do
    echo "{\"BackendState\":\"$state\",\"HaveNodeKey\":true}" > "$T/health"
    status
    jq -e '.canPause' "$web/tailscale-merlin.asp" >/dev/null
done
echo '{"BackendState":"NoState","HaveNodeKey":false}' > "$T/health"
if (connection pause); then exit 1; fi
jq -e '.canPause == false' "$web/tailscale-merlin.asp" >/dev/null
rm "$T/health"
# Unknown, not allowed, allowed and not advertised, respectively.
status
jq -e 'has("unapproved") and .unapproved == null' "$web/tailscale-merlin.asp" >/dev/null
echo '{"BackendState":"Running","Self":{"Online":true,"AllowedIPs":["100.64.0.1/32"]}}' > "$T/health"
status
jq -e '.unapproved == ["192.168.4.0/23"]' "$web/tailscale-merlin.asp" >/dev/null
echo '{"BackendState":"Running","Self":{"Online":true,"AllowedIPs":["100.64.0.1/32","192.168.4.0/23"]}}' > "$T/health"
status
jq -e '.unapproved == []' "$web/tailscale-merlin.asp" >/dev/null
echo '{"AdvertiseRoutes":null}' > "$T/prefs"
status
jq -e '.unapproved == []' "$web/tailscale-merlin.asp" >/dev/null
# Assigned addresses are not evidence that the tunnel can use IPv6.
echo '{"BackendState":"Running","Self":{"Online":true},"TailscaleIPs":["100.64.0.1","fd7a:115c:a1e0::1"]}' > "$T/health"
mkdir -p "$T/conf/all" "$T/conf/tailscale0" "$T/conf/br0"
for dir in "$T"/conf/*; do echo 1 > "$dir/disable_ipv6"; done
status
jq -e '.mediaBridge == true and .ip6 == null and .ip6State == "routerDisabled"' "$web/tailscale-merlin.asp" >/dev/null
(PSTA=0; status)
jq -e '.mediaBridge == false and .ip6 == null and .ip6State == "routerDisabled"' "$web/tailscale-merlin.asp" >/dev/null
# The global switch can still read 1 when another interface has IPv6 enabled.
echo 0 > "$T/conf/br0/disable_ipv6"
status
jq -e '.ip == "100.64.0.1" and .ip6 == null and .ip6State == "disabled"' "$web/tailscale-merlin.asp" >/dev/null
echo 0 > "$T/conf/tailscale0/disable_ipv6"
status
jq -e '.ip6State == "unknown"' "$web/tailscale-merlin.asp" >/dev/null
echo '    inet6 fd7a:115c:a1e0::10/128 scope global' > "$T/tunnel6"
echo '    inet6 fd7a:115c:a1e0::1/128 scope global tentative' >> "$T/tunnel6"
status
jq -e '.ip6 == null and .ip6State == "inactive"' "$web/tailscale-merlin.asp" >/dev/null
# Recheck before restarting, even if a stale page still offers the button.
: > "$T/calls"
(sleep() { :; }; restart)
(restart)
[ "$(cat "$T/calls")" = restart ]
jq -e '.ip6 == "fd7a:115c:a1e0::1" and .ip6State == "active"' "$web/tailscale-merlin.asp" >/dev/null
# Text is preserved as JSON but cannot be interpreted as Merlin markup.
echo '{"BackendState":"Running","Health":["First warning","<%test%> https://login.tailscale.com/a/test-only"]}' > "$T/health"
status
jq -e '.warnings == ["First warning","<%test%> [sign-in link]"]' "$web/tailscale-merlin.asp" >/dev/null
if grep -Eq 'test-only|<%' "$web/tailscale-merlin.asp"; then exit 1; fi
rm "$T/health"
# In AP mode Unregister leaves forwarding for a separate confirmation.
echo '{"AdvertiseRoutes":["192.168.4.0/23"]}' > "$T/prefs"
touch "$T/refuse" "$T/forward-lan" "$T/run/forwarding"
echo 1 > "$T/ip_forward"
if (logout); then exit 1; fi
[ "$(cat "$T/ip_forward")" = 1 ]
[ -e "$T/forward-lan" ]
jq -e '.routes == ["192.168.4.0/23"]' "$web/tailscale-merlin.asp" >/dev/null
rm "$T/refuse"
(logout)
grep -Fxq 'cli logout' "$T/calls"
owns_forwarding && [ "$(cat "$ip_forward")" = 1 ] || exit 1
[ ! -e "$T/forward-lan" ]
jq -e '.state == "NeedsLogin" and .routes == []' "$web/tailscale-merlin.asp" >/dev/null
if (logout); then exit 1; fi
(setup n1)
jq -e '.state == "Running"' "$web/tailscale-merlin.asp" >/dev/null
# Remote deletion leaves a key, a previous LAN (now different), manual routes
# and exit-node advertisements. A stale page cannot clear them without consent.
echo NeedsLogin > "$T/state"
echo '{"BackendState":"NeedsLogin","HaveNodeKey":true}' > "$T/health"
echo '{"AdvertiseRoutes":["192.168.1.0/24","10.0.0.0/8","::/0","0.0.0.0/0"],"LoggedOut":false,"Hostname":"keep"}' > "$T/prefs"
touch "$T/forward-lan" "$T/run/forwarding"
echo 1 > "$T/ip_forward"
: > "$T/calls"
if (setup n3); then exit 1; fi
jq -e '.error == "confirm" and .request == "n3"' "$web/tailscale-register.asp" >/dev/null
[ ! -s "$T/calls" ]
status
id=$(jq -er '.routeKey | select(length==12)' "$web/tailscale-merlin.asp")
if (setup "t3_$id"); then exit 1; fi
if (setup k3_aaaaaaaaaaaa); then exit 1; fi
if (setup c3_aaaaaaaaaaaa); then exit 1; fi
[ ! -s "$T/calls" ]
touch "$T/refuse"
if (setup "c4_$id"); then exit 1; fi
jq -e --arg req "c4_$id" '. == {request:$req,error:"prefs"}' "$web/tailscale-register.asp" >/dev/null
rm "$T/refuse"
touch "$T/keep"
if (setup "c5_$id"); then exit 1; fi
[ -e "$T/forward-lan" ] && [ "$(cat "$T/ip_forward")" = 1 ] || exit 1
if grep -Fxq login "$T/calls"; then exit 1; fi
rm "$T/keep" "$T/health"
# Keep preserves the full saved list and both forwarding markers, including
# when login cannot start. No advertisement flags should reach tailscale set.
cp "$T/prefs" "$T/preserved"
touch "$T/no-login"
if (setup "k5_$id"); then exit 1; fi
jq -e '.error == "login"' "$web/tailscale-register.asp" >/dev/null
cmp "$T/prefs" "$T/preserved"
rm "$T/no-login"
: > "$T/calls"
(setup "k6_$id")
grep -Fxq 'cli set --accept-dns=false --auto-update=false' "$T/calls"
jq -e --arg key "$id" '.routeKey==$key' "$T/link" >/dev/null
jq -e --arg key "$id" '.state=="Running" and .routeKey==$key and (.routes|length)==4' "$web/tailscale-merlin.asp" >/dev/null
cmp "$T/prefs" "$T/preserved"
[ -e "$T/forward-lan" ] && [ -e "$T/run/forwarding" ] && [ "$(cat "$T/ip_forward")" = 1 ] || exit 1
rm "$T/preserved"
echo NeedsLogin > "$T/state"
: > "$T/calls"
(setup "c6_$id")
jq -e '.state == "Running" and .routes == []' "$web/tailscale-merlin.asp" >/dev/null
jq -e '.Hostname == "keep"' "$T/prefs" >/dev/null
[ ! -e "$T/forward-lan" ] && [ "$(cat "$ip_forward")" = 1 ] || exit 1
(PSTA=1; unforward)
[ ! -e "$startup" ] && [ "$(cat "$ip_forward")" = 0 ] || exit 1
[ "$(grep -cx login "$T/calls")" = 1 ]
# Unregister in Wireless Router mode silently cleans up our command only.
edit_forwarding add
echo 1 > "$ip_forward"
(MODE=1; logout)
[ ! -e "$startup" ] && [ "$(cat "$ip_forward")" = 1 ] || exit 1
(setup n9)
# Existing forwarding is not ours to disable. A failed login is safe to retry.
echo 1 > "$T/ip_forward"
(logout)
touch "$T/no-login"
if (setup n7); then exit 1; fi
jq -e '. == {request:"n7",error:"login"}' "$web/tailscale-register.asp" >/dev/null
rm "$T/no-login"
(setup n8)
[ ! -e "$web/tailscale-register.asp" ]
[ "$(cat "$T/ip_forward")" = 1 ]
# Registration reviews both sources. Use the real external writer, replacing
# only the daemon, interactive sign-in and filesystem discovery.
(
    . ./external.sh
    external=true entware=true dir=$T socket=test socket_unavailable=1
    tailmon_config=$T/tailmon.cfg
    has_tailmon() { $entware; }
    entware_binary() { :; }
    external_socket() { :; }
    interactive_login() { echo login >> "$T/calls"; }
    curl() {
        while [ "$1" != -d ]; do shift; done
        printf '%s' "$2" | jq -e 'keys==["AdvertiseRoutes","AdvertiseRoutesSet"] and .AdvertiseRoutesSet==true' >/dev/null || return 1
        echo patch >> "$T/calls"
        if [ -e "$T/refuse" ]; then return 1; fi
        if [ -e "$T/race" ]; then echo 'timerloop=45' >> "$tailmon_config"; fi
        jq --argjson mask "$2" '.AdvertiseRoutes=$mask.AdvertiseRoutes' "$T/prefs" > "$T/new" && mv "$T/new" "$T/prefs"
    }
    cat > "$T/original-tm" <<'CFG'
keepalive=0
tsoperatingmode="Kernel"
exitnode=1
advroutes=1
routes="10.0.0.0/8,fd12::/64"
accroutes=1
sshenable=1
CFG
    # Apply with no edits copies both displayed route settings to TAILMON
    # without a daemon PATCH, even with no local subnet choices.
    (
        echo '{"BackendState":"Running","TUN":true}' > "$T/health"
        cp "$T/net" "$T/previous-net"
        : > "$T/net"
        : > "$T/calls"
        route_file=$web/tailscale-merlin.asp
        for mismatch in subnets accept both; do
            cp "$T/original-tm" "$tailmon_config"
            case $mismatch in
                subnets) echo '{"AdvertiseRoutes":[],"RouteAll":true}' > "$T/prefs";;
                accept) echo '{"AdvertiseRoutes":["fd12::/64","10.0.0.0/8"],"RouteAll":false}' > "$T/prefs";;
                both) echo '{"AdvertiseRoutes":["192.0.2.0/24"],"RouteAll":false}' > "$T/prefs";;
            esac
            status
            id=$(jq -er 'select(.different and .tailmonSubnets==["10.0.0.0/8","fd12::/64"] and .tailmonAccept) |
                .configKey' "$route_file")
            (route "r90_t${id}_k")
            jq -e '.different==false and .tailmonSubnets==.routes and .tailmonAccept==.acceptRoutes and .routeWarning==null' "$route_file" >/dev/null
            grep -Fxq 'exitnode=1' "$tailmon_config"
            grep -Fxq 'sshenable=1' "$tailmon_config"
            [ ! -s "$T/calls" ]
        done
        # A stale live profile or configuration must not overwrite either side.
        cp "$T/original-tm" "$tailmon_config"
        status
        id=$(jq -er .configKey "$route_file")
        echo '{"AdvertiseRoutes":[],"RouteAll":true}' > "$T/prefs"
        if (route "r91_t${id}_k"); then exit 1; fi
        jq -e '.routeWarning.failed' "$route_file" >/dev/null
        cmp "$T/original-tm" "$tailmon_config"
        id=$(jq -er .configKey "$route_file")
        sed 's/^accroutes=1/accroutes=0/' "$T/original-tm" > "$tailmon_config"
        if (route "r92_t${id}_k"); then exit 1; fi
        grep -Fxq 'accroutes=0' "$tailmon_config"
        [ ! -s "$T/calls" ]
        mv "$T/previous-net" "$T/net"
        rm "$T/health"
    )
    reset_registration() {
        cp "$T/original-tm" "$tailmon_config"
        echo '{"AdvertiseRoutes":["192.168.4.0/23","0.0.0.0/0","::/0"],"RouteAll":true,"RunSSH":true}' > "$T/prefs"
        echo NeedsLogin > "$T/state"
        : > "$T/calls"
        status
        id=$(jq -er '.routeKey | select(length==12)' "$web/tailscale-merlin.asp")
    }
    reset_registration
    jq -e '.tailmonRoutes==["0.0.0.0/0","10.0.0.0/8","::/0","fd12::/64"]' "$web/tailscale-merlin.asp" >/dev/null
    cp "$T/prefs" "$T/before"
    # An RC2 Keep request must not be reinterpreted as an instruction to sync.
    old=$(route_key "$(advertised_routes):$(route_key "$(tailmon_read "$tailmon_config")")")
    if (setup "k10_$old"); then exit 1; fi
    [ ! -s "$T/calls" ]
    if (setup "k10_$id"); then exit 1; fi
    (setup "l10_$id")
    cmp "$T/before" "$T/prefs"
    sed 's|^routes=.*|routes="192.168.4.0/23"|' "$T/original-tm" | cmp - "$tailmon_config"
    [ "$(cat "$T/calls")" = login ]
    check_link() {
        echo NeedsLogin > "$T/state"
        status
        jq -e --slurpfile link "$T/link" --arg request "$1" '
            .routes==.tailmonRoutes and .routeKey==$link[0].routeKey and $link[0].request==$request' "$web/tailscale-merlin.asp" >/dev/null
    }
    check_link "l10_$id"
    # Matching lists need neither a LocalAPI patch nor a configuration edit.
    id=$(jq -er .routeKey "$web/tailscale-merlin.asp")
    : > "$T/calls"
    if (setup "t20_$id"); then exit 1; fi
    (setup "k20_$id")
    [ "$(cat "$T/calls")" = login ]
    check_link "k20_$id"
    # Adopt local subnets without an exit node, then the exit node alone.
    for list in '["10.0.0.0/8"]' '["0.0.0.0/0","::/0"]'; do
        reset_registration
        echo "{\"AdvertiseRoutes\":$list}" > "$T/prefs"
        status
        id=$(jq -er .routeKey "$web/tailscale-merlin.asp")
        (setup "l21_$id")
        [ "$(cat "$T/calls")" = login ]
        check_link "l21_$id"
    done
    # A TAILMON-only list requires explicit adoption. Copy neither Accept nor SSH.
    reset_registration
    echo '{"AdvertiseRoutes":[],"RouteAll":false,"RunSSH":false,"Hostname":"unchanged"}' > "$T/prefs"
    if (setup "t22_$id"); then exit 1; fi
    id=$(jq -er .routeKey "$web/tailscale-merlin.asp")
    if (setup "l22_$id"); then exit 1; fi
    [ ! -s "$T/calls" ]
    (setup "t22_$id")
    [ "$(cat "$T/calls")" = "$(printf 'patch\nlogin')" ]
    jq -e '.=={AdvertiseRoutes:["0.0.0.0/0","10.0.0.0/8","::/0","fd12::/64"],RouteAll:false,RunSSH:false,Hostname:"unchanged"}' "$T/prefs" >/dev/null
    cmp "$T/original-tm" "$tailmon_config"
    check_link "t22_$id"
    # Replace, don't merge: TAILMON can also withdraw a local exit node.
    reset_registration
    sed 's/exitnode=1/exitnode=0/' "$T/original-tm" > "$tailmon_config"
    if (setup "t23_$id"); then exit 1; fi
    [ ! -s "$T/calls" ]
    id=$(jq -er .routeKey "$web/tailscale-merlin.asp")
    (setup "t23_$id")
    jq -e '.AdvertiseRoutes==["10.0.0.0/8","fd12::/64"] and .RouteAll and .RunSSH' "$T/prefs" >/dev/null
    check_link "t23_$id"
    # A partial default is not equivalent to TAILMON's exit-node switch.
    reset_registration
    echo '{"AdvertiseRoutes":["::/0"]}' > "$T/prefs"
    status
    id=$(jq -er .routeKey "$web/tailscale-merlin.asp")
    if (setup "l24_$id"); then exit 1; fi
    cmp "$T/original-tm" "$tailmon_config"
    [ ! -s "$T/calls" ]
    reset_registration
    sed 's/exitnode=1/exitnode=0/' "$T/original-tm" > "$tailmon_config"
    if (setup "c11_$id"); then exit 1; fi
    [ ! -s "$T/calls" ]
    reset_registration
    touch "$T/refuse"
    if (setup "c12_$id"); then exit 1; fi
    rm "$T/refuse"
    cmp "$T/original-tm" "$tailmon_config"
    [ "$(cat "$T/calls")" = patch ]
    reset_registration
    touch "$T/race"
    if (setup "c13_$id"); then exit 1; fi
    rm "$T/race"
    grep -Fxq timerloop=45 "$tailmon_config"
    [ "$(cat "$T/calls")" = patch ]
    # The daemon is already clear after the racing save. TAILMON still needs review.
    if (setup n14); then exit 1; fi
    jq -e '.routes==[] and (.tailmonRoutes|length)==4' "$web/tailscale-merlin.asp" >/dev/null
    id=$(jq -er '.routeKey | select(length==12)' "$web/tailscale-merlin.asp")
    (setup "c15_$id")
    grep -Fxq timerloop=45 "$tailmon_config"
    check_link "c15_$id"
    reset_registration
    (setup "c16_$id")
    sed 's/^exitnode=1/exitnode=0/;s/^advroutes=1/advroutes=0/;s/^routes=.*/routes=""/' "$T/original-tm" | cmp - "$tailmon_config"
    jq -e '.AdvertiseRoutes==[] and .RouteAll and .RunSSH' "$T/prefs" >/dev/null
    [ "$(cat "$T/calls")" = "$(printf 'patch\nlogin')" ]
    check_link "c16_$id"
    for change in 's/Kernel/Custom/' '/^exitnode=/d'; do
        reset_registration
        sed "$change" "$T/original-tm" > "$tailmon_config"
        status
        id=$(jq -er .routeKey "$web/tailscale-merlin.asp")
        if (setup "t17_$id") || (setup "c17_$id"); then exit 1; fi
        [ ! -s "$T/calls" ]
        (setup "k17_$id")
        [ "$(cat "$T/calls")" = login ]
    done
)
MOCK
bash "$t/test"

# Drive selection: mimic Merlin's mount table and terminal input. Only eligible
# volumes get numbers; a new label or device number must not break startup.
sed -n '/^volumes()/,/^manifest()/p' tailscale-merlin | sed '$d' | sed \
    -e 's@/proc/mounts@"$T/mounts"@g' -e 's@/dev/tty@"$T/choice"@g' > "$t/usb"
cat >> "$t/usb" <<'MOCK'
run=$T/run
fail() { echo "$*" >&2; exit 1; }
blkid() {
    case $1 in
        /dev/sda8) echo 'device without UUID';;
        /dev/sda6) echo 'device: UUID="cccc"';;
        /dev/sdb1) echo 'device: UUID="bbbb"';;
        *) echo 'device: UUID="aaaa"';;
    esac
}
mount_path() { printf '%s/%s\n' "$T" "${1##*/}" | sed 's/\\040/ /g'; }
free_kb() { case $1 in */Small) echo 100;; *) echo 300000;; esac; }
mkdir "$T/My Drive" "$T/Other" "$T/Renamed" "$T/Small" "$T/NoUUID" "$T/RO" "$T/Noexec" "$T/Old"
cat > "$T/mounts" <<'MOUNTS'
/dev/sda1 /tmp/mnt/Flash vfat rw,relatime
/dev/sda2 /tmp/mnt/Windows tntfs rw,relatime
/dev/sda3 /tmp/mnt/Old ext3 rw,relatime
/dev/sda4 /tmp/mnt/RO ext4 ro,relatime
/dev/sda5 /tmp/mnt/Noexec ext4 rw,noexec
/dev/sda6 /tmp/mnt/Small ext4 rw,relatime
/dev/sda8 /tmp/mnt/NoUUID ext4 rw,relatime
MOUNTS
[ -z "$(usb_list)" ]
mkdir "$T/My Drive/.tailscale"
printf '%s\n' '/dev/sda7 /tmp/mnt/My\040Drive ext4 rw,relatime' >> "$T/mounts"
[ -z "$(usb_list)" ]
rmdir "$T/My Drive/.tailscale"
[ "$(usb_list)" = "aaaa $T/My Drive" ]
[ ! -e "$run/choices" ]
echo '/dev/sdb1 /tmp/mnt/Other ext4 rw,relatime' >> "$T/mounts"
echo 2 > "$T/choice"
choose_usb > "$T/list"
find_usb
[ "$usb" = "$T/Other" ]
echo 1 > "$T/choice"
choose_usb > "$T/list"
find_usb
[ "$usb" = "$T/My Drive" ]
echo '/dev/sdc1 /tmp/mnt/Renamed ext4 rw,relatime' > "$T/mounts"
find_usb
[ "$usb" = "$T/Renamed" ]
echo '/dev/sdb1 /tmp/mnt/Renamed ext4 rw,relatime' > "$T/mounts"
if find_usb; then exit 1; fi
MOCK
sh -eu "$t/usb"

sh tests/launch.sh
sh tests/update.sh
sh tests/flash.sh

# Exercise the sidebar in a temporary web root, without mounting anything.
sed -n '/^page=/,/^# Only publish/p' ui/ui.sh | sed 's|/tmp/|$T/|g; s|/proc/mounts|$T/menu-mounts|g' > "$t/menu-test"
cat >> "$t/menu-test" <<'MOCK'
set -eu
dir=ui
external=false
web=$T/web
menu=$T/menu
nvram_get() { echo am_addons; }
flock() { :; }
cru() { :; }
mount() {
    if [ -f "$T/fail-bind" ] && [ "$3" != "$T/menuTree.js" ]; then return 1; fi
    ln -f "$3" "$menu" && echo "tmpfs $menu tmpfs rw" > "$T/menu-mounts"
}
umount() { [ "$1" = "$menu" ] || exit 1; touch "$T/unmounted"; rm "$menu"; cp "$T/stock" "$menu"; : > "$T/menu-mounts"; }
: > "$T/menu-mounts"
echo 'url: "Main_Analysis_Content.asp"
return menuTree;' > "$menu"
cp "$menu" "$T/stock"
register
register
[ ! -e "$T/unmounted" ]
[ "$(grep -Fc 'url: "/user/Tailscale_Merlin.asp"' "$menu")" = 1 ]
cmp "$web/Tailscale_Merlin.asp" "$dir/Tailscale_Merlin.asp"
# A running v1.0.0-v1.7.0 menu, with other add-ons on both sides.
cp "$menu" "$T/current"
with_neighbours() { echo '// before'; cat "$1"; echo '// after'; }
with_neighbours "$T/current" > "$T/upgraded"
with_neighbours "$T/stock" > "$T/remaining"
sed -e "1r tests/menu-v1.js" "$T/stock" > "$T/legacy"
with_neighbours "$T/legacy" > "$menu"
cp "$menu" "$T/before-upgrade"
touch "$T/fail-bind"
if (register); then exit 1; fi
cmp "$T/before-upgrade" "$menu"
[ "$menu" -ef "$T/menuTree.js" ]
rm "$T/fail-bind"
register
cmp "$T/upgraded" "$menu"
rm "$T/unmounted"
register
[ ! -e "$T/unmounted" ]
remove_menu "$T"
cmp "$T/remaining" "$menu"
# The new uninstaller also handles a legacy block directly.
cat "$T/before-upgrade" > "$menu"
remove_menu "$T"
cmp "$T/remaining" "$menu"
# An edited or duplicate block must never be guessed at, even on upgrade.
refuse_changes() {
    cp "$menu" "$T/protected"
    rm -f "$T/unmounted"
    register 2> "$T/menu-warning"
    grep -Fq 'Could not safely update' "$T/menu-warning"
    if (remove_menu "$T"); then exit 1; fi
    cmp "$T/protected" "$menu"
    [ ! -f "$T/unmounted" ]
}
sed 's/var dots/var changed/' "$T/legacy" > "$menu"
refuse_changes
cat "$T/current" tests/menu-v1.js > "$menu"
refuse_changes
cat "$T/current" "$T/current" > "$menu"
refuse_changes
cat "$T/legacy" > "$menu"
# A previous version used an allocated slot, not necessarily the first one.
sed 's|/user/Tailscale_Merlin.asp|user12.asp|' "$menu" > "$T/old-menu"
cp "$T/old-menu" "$menu"
echo unrelated > "$web/user12.asp"
if (register); then exit 1; fi
cmp "$T/old-menu" "$menu"
grep -qx unrelated "$web/user12.asp"
cp "$dir/Tailscale_Merlin.asp" "$web/user12.asp"
echo Tailscale > "$web/user12.title"
register
[ -e "$T/unmounted" ]
[ ! -e "$web/user12.asp" ] && [ ! -e "$web/user12.title" ] || exit 1
grep -Fq 'url: "/user/Tailscale_Merlin.asp"' "$menu"
cmp "$T/current" "$menu"
# Do not touch an edited block or a different backing file.
sed 's/var dots/var other/' "$T/current" > "$menu"
refuse_changes
rm "$menu"
cp "$T/legacy" "$menu"
refuse_changes
cp "$T/current" "$menu"
ln -f "$menu" "$T/menuTree.js"
remove_menu "$T"
cmp "$menu" "$T/stock"
[ ! -s "$T/menu-mounts" ]
MOCK
sh "$t/menu-test"

sh tests/hooks.sh "$t"
sh tests/external.sh "$t"
