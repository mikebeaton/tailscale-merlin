<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Tailscale - Asuswrt-Merlin</title>
<link rel="icon" href="/images/favicon.png">
<link rel="stylesheet" href="/index_style.css">
<link rel="stylesheet" href="/form_style.css">
<script src="/js/jquery.js"></script>
<script src="/js/httpApi.js"></script>
<script src="/state.js"></script>
<script src="/general.js"></script>
<script src="/popup.js"></script>
<script src="/help.js"></script>
<style>
#ts {background:#4d595d; padding:14px 10px 22px; width:736px}
#ts .splitLine {margin:10px 0 14px}
#ts-status {font-weight:bold}
#ts-status::before {content:""; display:inline-block; width:9px; height:9px; border-radius:50%; background:currentColor; margin-right:7px}
#ts-status.online {color:#a6f2c0}
#ts-routes {color:inherit}
#ts .warning {color:#ffdb8a; font-weight:bold}
#ts .links {margin:14px 5px 0; padding-left:20px; list-style:disc; line-height:2.2}
#ts .links a {display:inline-block; min-width:150px; font:inherit; font-weight:bolder; color:#fff; text-decoration:underline}
#ts .links a:not([href]) {cursor:default; text-decoration:none; color:#bfcacc}
#ts .links [hidden] {display:none}
#ts #ts-join {min-width:162px; margin-right:8px}
#ts #ts-apply {margin-left:12px; min-width:80px}
#ts #ts-route-note {margin-top:5px; line-height:1.4}
#ts .credit {margin:16px 5px 0; text-align:right; font-size:12px; color:#bfcacc}
#ts .credit a {color:inherit; text-decoration:underline}
#ts .credit a:hover {color:white}
#ts-time {float:right; font-size:12px; font-weight:normal; color:#e0e6e9}
</style>
<script>
function showTailscale() {
    document.form.current_page.value = document.form.next_page.value = location.pathname.slice(1);
    show_menu();
    refreshStatus();
}
async function requestService(action) {
    const response = await fetch('/applyapp.cgi', {method:'POST',
        body: new URLSearchParams({action_mode:'apply', rc_service:action})});
    if ((await response.json()).run_service !== action) throw Error('Event rejected');
}
async function registerDevice() {
    const button = document.getElementById('ts-join');
    const note = document.getElementById('ts-join-note');
    const link = document.getElementById('ts-login');
    // Open a tab on the click, before waiting for Merlin, to avoid popup blocking.
    const tab = window.open('about:blank', '_blank');
    if (tab) {
        tab.opener = null;
        tab.document.title = 'Tailscale';
        tab.document.body.textContent = 'Requesting a sign-in link from Tailscale…';
    }
    button.disabled = true;
    note.textContent = 'Requesting a sign-in link…';
    try {
        await requestService('start_tailscaleregister');
        for (let i = 0; i < 30; ++i) {
            await new Promise(resolve => setTimeout(resolve, 1000));
            const response = await fetch('/user/tailscale-register.asp', {cache:'no-store'});
            const login = await response.json().catch(() => null);
            if (!login || !(login.until * 1000 > Date.now()) ||
                !/^https:\/\/login\.tailscale\.com\/a\/[a-zA-Z0-9_-]+$/.test(login.url)) continue;
            link.href = login.url;
            link.hidden = false;
            note.textContent = 'Complete sign-in within ten minutes.';
            if (tab && !tab.closed) tab.location.replace(login.url);
            setTimeout(() => {
                if (link.href === login.url) {
                    link.removeAttribute('href');
                    link.hidden = true;
                    note.textContent = 'Link expired. Click Register this device to try again.';
                }
            }, login.until * 1000 - Date.now());
            return;
        }
    } catch (error) { /* The user can retry without reinstalling. */ }
    finally { button.disabled = false; }
    if (tab && !tab.closed) tab.close();
    note.textContent = 'Could not get a sign-in link. Check your connection and try again.';
}
function configureLAN(data) {
    const box = document.getElementById('ts-advertise');
    const button = document.getElementById('ts-apply');
    const note = document.getElementById('ts-route-note');
    const subnet = data.subnet;
    const valid = /^\d{1,3}(\.\d{1,3}){3}\/\d{1,2}$/.test(subnet);
    const enabled = data.routes.includes(subnet);
    document.getElementById('ts-subnet').textContent = valid ? subnet : '';
    box.disabled = !valid || data.state !== 'Running';
    box.checked = enabled;
    button.disabled = true;
    note.textContent = data.state !== 'Running' ? 'Connect to Tailscale first.' :
        !valid ? 'Could not identify a single LAN subnet.' : enabled ?
        'Check route approval in Tailscale Admin.' : 'Allow remote access to this LAN after route approval.';
    box.onchange = () => { button.disabled = box.checked === enabled; };
    button.onclick = async () => {
        const action = (box.checked ? 'start' : 'stop') + '_tailscalelan_' + subnet.replace(/[./]/g, '_');
        box.disabled = button.disabled = true;
        note.textContent = 'Applying…';
        try {
            await requestService(action);
            for (let i = 0; i < 12; ++i) {
                await new Promise(resolve => setTimeout(resolve, 1000));
                const result = await fetch('/user/tailscale-merlin.asp', {cache:'no-store'});
                if ((await result.json()).routes.includes(subnet) === box.checked) return refreshStatus();
            }
        } catch (error) { /* The request may have reached Merlin. Check before retrying. */ }
        note.textContent = 'Change not confirmed. Reload to check the current routes.';
    };
}
function refreshStatus() {
    const get = id => document.getElementById('ts-' + id);
    get('forwarding').textContent = '';
    fetch('/user/tailscale-merlin.asp', {cache: 'no-store'})
        .then(response => response.json()).then(data => {
            const time = new Date(data.time * 1000);
            get('time').textContent = 'Last checked: ' + time.toLocaleTimeString();
            if (Date.now() - time > 180000) throw Error('Stale status');
            configureLAN(data);
            const running = data.state === 'Running';
            const online = running && data.online;
            const states = {NeedsLogin:'Sign-in required', NeedsMachineAuth:'Awaiting device approval',
                NoState:'Not configured', Unavailable:'Daemon unavailable'};
            const status = get('status');
            status.textContent = running ? (online ? 'Online' : 'Offline') : (states[data.state] || data.state);
            if (data.warnings) status.textContent += ' · Health warnings: ' + data.warnings;
            status.className = online && !data.warnings ? 'online' : 'warning';
            get('version').textContent = data.version || '—';
            get('ip').textContent = data.ip || '—';
            get('routes').textContent = data.routes.join(', ') || (running ? 'None' : '—');
            if (data.forwardingDisabled && data.forwardingDisabled.length) {
                get('forwarding').textContent = ' · ' + data.forwardingDisabled.join(' and ') + ' forwarding disabled';
            }
            get('register').hidden = data.state !== 'NeedsLogin';
            if (get('register').hidden) {
                get('login').removeAttribute('href');
                get('login').hidden = true;
            }
            if (['NeedsLogin', 'NeedsMachineAuth', 'Starting', 'NoState'].includes(data.state)) setTimeout(refreshStatus, 3000);
        }).catch(() => { get('status').textContent = 'Status unavailable'; });
}
</script>
</head>
<body class="bg" onload="showTailscale()">
<div id="TopBanner"></div><div id="Loading" class="popup_bg"></div>
<form name="form">
<input type="hidden" name="current_page"><input type="hidden" name="next_page">
<input type="hidden" name="preferred_lang" id="preferred_lang" value="<% nvram_get("preferred_lang"); %>">
<input type="hidden" name="firmver" value="<% nvram_get("firmver"); %>">
<table class="content" align="center" cellpadding="0" cellspacing="0"><tr>
<td width="17"></td><td valign="top" width="202"><div id="mainMenu"></div><div id="subMenu"></div></td>
<td valign="top"><div id="tabMenu" class="submenuBlock"></div>
<div class="FormTitle" id="ts">
    <div class="formfonttitle"><span id="ts-time"></span>Tailscale</div>
    <div class="splitLine"></div>
    <table class="FormTable" width="100%" cellpadding="4" cellspacing="0">
        <tr><th>Connection</th><td id="ts-status" role="status">Checking…</td></tr>
        <tr><th>Tailscale IPv4 address</th><td id="ts-ip">—</td></tr>
        <tr><th>Advertised routes</th><td><span id="ts-routes">—</span><span id="ts-forwarding" class="warning"></span></td></tr>
        <tr><th>Subnet routing</th><td>
            <label><input type="checkbox" id="ts-advertise" disabled> Advertise LAN <span id="ts-subnet" style="color:inherit"></span></label>
            <input type="button" id="ts-apply" class="button_gen" value="Apply" disabled>
            <div id="ts-route-note" role="status"></div>
        </td></tr>
        <tr><th>Version</th><td id="ts-version">—</td></tr>
    </table>
    <ul class="formfontdesc links">
        <li id="ts-register" hidden>
            <input id="ts-join" type="button" class="button_gen" value="Register this device" onclick="registerDevice()">
            <a id="ts-login" target="_blank" rel="noopener noreferrer" hidden>Open sign-in page</a>
            <span id="ts-join-note" role="status">Sign in to add this router to your tailnet.</span>
        </li>
        <li><a href="https://login.tailscale.com/admin/machines" target="_blank" rel="noopener noreferrer">Tailscale Admin</a> Manage devices and approve routes.</li>
    </ul>
    <div class="credit">Tailscale installation by <a href="https://github.com/mikebeaton/tailscale-merlin" target="_blank" rel="noopener noreferrer">tailscale-merlin</a></div>
</div></td><td width="10"></td></tr></table>
</form><div id="footer"></div>
</body>
</html>
