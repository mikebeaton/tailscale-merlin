<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<base href="/">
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
#ts-routes, #ts-version {color:inherit}
#ts .update-time {color:#e0e6e9; white-space:nowrap}
#ts .warning {color:#ffdb8a; font-weight:bold}
#ts .links {margin:14px 5px 0; padding-left:20px; list-style:disc; line-height:2.2}
#ts .links a {display:inline-block; min-width:150px; font:inherit; font-weight:bolder; color:#fff; text-decoration:underline}
#ts [hidden] {display:none !important}
#ts #ts-health-empty {color:#fff}
#ts #ts-warnings {cursor:pointer; color:#ffdb8a; font-weight:bold; width:fit-content}
#ts #ts-register, #ts #ts-unregister {margin-left:12px; min-width:100px}
#ts #ts-details {margin:6px 0 0; line-height:1.4; white-space:pre-line; overflow-wrap:anywhere}
#ts #ts-join-note:not(:empty) {display:block; margin-top:5px}
#ts #ts-apply {margin-left:12px; min-width:80px}
#ts #ts-route-note:not(:empty) {margin-top:5px; line-height:1.4}
#ts .credit {margin:16px 5px 0; text-align:right; font-size:12px; color:#bfcacc}
#ts .credit a {color:inherit; text-decoration:underline}
#ts .credit a:hover {color:white}
#ts-snapshot {float:right; display:inline-flex; align-items:center; gap:3px; font-size:12px; font-weight:normal; color:#e0e6e9}
#ts #ts-refresh {display:inline-flex; align-items:center; justify-content:center; width:24px; height:24px;
    padding:0; border:0; border-radius:4px; background:none; color:inherit; cursor:pointer}
#ts #ts-refresh:hover, #ts #ts-refresh:focus-visible {background:#ffffff20; color:white}
#ts #ts-refresh:disabled {cursor:wait}
@media (prefers-reduced-motion: no-preference) {
    #ts-refresh:disabled svg {animation:ts-refresh-spin .8s linear infinite}
}
@keyframes ts-refresh-spin {to {transform:rotate(360deg)}}
#ts-choice {box-sizing:border-box; width:440px; max-width:94vw; background:#4d595d; color:white;
    font:14px/1.45 Arial,sans-serif; border:1px solid #71838a; border-radius:6px; padding:20px}
#ts-choice::backdrop {background:rgba(0,0,0,.55)}
#ts-choice h2 {font-size:17px; margin:0 0 14px; text-shadow:1px 1px black}
#ts-choice p {margin:10px 0}
#ts-saved {display:block; background:#303c40; padding:8px 12px; overflow-wrap:anywhere}
#ts-choice label {display:block; font-weight:bold; margin-top:16px; cursor:pointer}
#ts-choice .actions {display:flex; justify-content:flex-end; gap:10px; flex-wrap:wrap; margin-top:18px}
#ts-choice button:focus-visible {outline:2px solid white}
</style>
<script>
function showTailscale() {
    // Merlin normally compares the filename alone with the sidebar URL.
    current_url = location.pathname;
    document.form.current_page.value = document.form.next_page.value = location.pathname.slice(1);
    show_menu();
    refreshStatus();
}
async function requestService(action, signal) {
    const response = await fetch('/applyapp.cgi', {method:'POST', signal,
        body: new URLSearchParams({action_mode:'apply', rc_service:action})});
    if ((await response.json()).run_service !== action) throw Error('Event rejected');
}
let savedRoutes = [];
let detectedLAN = '';
let routeKey = '';
let pendingLogin = null;
let expiryTimer;
let statusTimer;
async function readLogin(signal) {
    const response = await fetch('/user/tailscale-register.asp', {cache:'no-store', signal});
    return response.json().catch(() => null);
}
function validLogin(login) {
    return login && Number.isFinite(login.until) && login.until * 1000 > Date.now() &&
        typeof login.url === 'string' && /^https:\/\/login\.tailscale\.com\/a\/[a-zA-Z0-9_-]+$/.test(login.url);
}
function setLogin(login) {
    clearTimeout(expiryTimer);
    pendingLogin = login;
    document.getElementById('ts-register').value = login ? 'Continue registration' : 'Register';
    const note = document.getElementById('ts-join-note');
    note.textContent = '';
    if (!login) return;
    const deadline = login.until * 1000;
    note.textContent = 'Complete sign-in by ' + new Date(deadline).toLocaleTimeString() + '.' +
        (login.routeKey ? ' Saved routes will be advertised to the tailnet you join.' : '');
    expiryTimer = setTimeout(() => {
        setLogin(null);
        note.textContent = 'Link expired. Click Register to try again.';
    }, deadline - Date.now());
}
function registerDevice() {
    if (document.getElementById('ts-register').disabled) return;
    if (validLogin(pendingLogin) && (pendingLogin.routeKey || '') === routeKey) {
        window.open(pendingLogin.url, '_blank', 'noopener,noreferrer');
        return;
    }
    setLogin(null);
    if (!savedRoutes.length) return startRegistration('n', '');
    const dialog = document.getElementById('ts-choice');
    const keep = document.getElementById('ts-keep');
    const reviewed = routeKey;
    const lan = detectedLAN;
    const lanOnly = !!lan && lan !== '0.0.0.0/0' && savedRoutes.length === 1 && savedRoutes[0] === lan;
    document.getElementById('ts-list').hidden = lanOnly;
    document.getElementById('ts-saved').textContent = savedRoutes.join(', ');
    document.getElementById('ts-keep-label').textContent = lanOnly ? 'Keep advertising LAN (' + lan + ')' : 'Keep advertised routes';
    document.getElementById('ts-general').hidden = lanOnly;
    const hint = document.getElementById('ts-lan-hint');
    hint.hidden = !lanOnly;
    keep.checked = lanOnly;
    keep.onchange = () => {
        hint.textContent = keep.checked
            ? 'This LAN will be advertised to whichever tailnet you join.'
            : 'The LAN advertisement will be cleared before sign-in, even if you subsequently cancel sign-in.';
    };
    keep.onchange();
    document.getElementById('ts-confirm').onclick = () => {
        dialog.close();
        if (!reviewed || reviewed !== routeKey || lan !== detectedLAN) {
            document.getElementById('ts-join-note').textContent = 'Saved routes have changed. Review them again.';
            return;
        }
        return startRegistration(keep.checked ? 'k' : 'c', reviewed);
    };
    dialog.showModal();
}
async function startRegistration(choice, reviewed) {
    const button = document.getElementById('ts-register');
    const request = choice + Math.floor(Math.random() * 100000000) + (reviewed ? '_' + reviewed : '');
    const errors = {
        state: 'Could not confirm that registration is needed. Refresh Merlin and try again.',
        confirm: 'Saved routes have changed. Refresh Merlin and review them before registering.',
        prefs: 'Could not prepare Tailscale settings. Check the advertised routes and try again.',
        login: 'Tailscale could not start sign-in. Check the router’s Tailscale service and try again.',
        timeout: 'Tailscale did not return a sign-in link. Check the internet connection and try again.'
    };
    const note = document.getElementById('ts-join-note');
    // Open a tab on the click, before waiting for Merlin, to avoid popup blocking.
    const tab = window.open('about:blank', '_blank');
    if (tab) {
        tab.opener = null;
        tab.document.title = 'Tailscale registration - Asuswrt-Merlin';
        tab.document.documentElement.lang = 'en';
        tab.document.body.replaceChildren(document.getElementById('ts-wait').content.cloneNode(true));
        const model = document.getElementById('modelName_top');
        if (model) tab.document.getElementById('router-model').textContent = model.textContent;
        tab.document.getElementById('close-tab').onclick = () => tab.close();
    }
    button.disabled = true;
    note.textContent = 'Requesting a sign-in link…';
    let message = errors.timeout;
    // Bound the entire exchange, including stalled HTTP requests.
    const signal = AbortSignal.timeout(35000);
    try {
        await requestService('start_tailscalereg_' + request, signal);
        while (!signal.aborted) {
            await new Promise(resolve => setTimeout(resolve, 1000));
            const login = await readLogin(signal);
            if (login && login.request === request && Object.hasOwn(errors, login.error)) {
                message = errors[login.error];
                break;
            }
            if (!validLogin(login)) continue;
            if ((login.routeKey || '') !== (choice === 'k' ? reviewed : '')) {
                message = 'A different registration is in progress. Refresh Merlin to check it.';
                break;
            }
            // The next status poll may not yet reflect the confirmed withdrawal.
            if (choice === 'c') {
                savedRoutes = [];
                routeKey = '';
            }
            setLogin(login);
            if (tab && !tab.closed) tab.location.replace(login.url);
            return;
        }
    } catch (error) {
        if (!signal.aborted) message = 'Could not contact Merlin. Refresh the page and try again.';
    } finally { button.disabled = false; }
    note.textContent = message;
    if (tab && !tab.closed) {
        // The user may have navigated away while Merlin was responding.
        try {
            const result = tab.document.getElementById('sign-in-status');
            if (!result) return;
            result.textContent = message;
            result.className = 'failed';
            tab.document.getElementById('close-tab').hidden = false;
            tab.document.title = 'Sign-in failed - Asuswrt-Merlin';
        } catch (error) { /* The tab now belongs to another site. */ }
    }
}
async function unregisterDevice() {
    if (!window.confirm('Unregister this router from Tailscale?\n\nThis will end remote access through Tailscale and remove all advertised routes from the local Tailscale profile. Tailscale will stay installed.')) return;
    const button = document.getElementById('ts-unregister');
    const note = document.getElementById('ts-join-note');
    button.disabled = true;
    document.getElementById('ts-advertise').disabled = true;
    document.getElementById('ts-apply').hidden = true;
    note.textContent = 'Unregistering…';
    try {
        await requestService('start_tailscalelogout');
        for (let i = 0; i < 15; ++i) {
            await new Promise(resolve => setTimeout(resolve, 1000));
            const response = await fetch('/user/tailscale-merlin.asp', {cache:'no-store'});
            if ((await response.json()).state === 'NeedsLogin') {
                note.textContent = '';
                return refreshStatus();
            }
        }
    } catch (error) { /* The Tailscale connection may already have closed. */ }
    finally { button.disabled = false; }
    note.textContent = 'Could not confirm logout. Reload Merlin from the LAN to check.';
}
function configureLAN(data) {
    clearTimeout(statusTimer);
    const box = document.getElementById('ts-advertise');
    const button = document.getElementById('ts-apply');
    const note = document.getElementById('ts-route-note');
    const subnet = data.subnet;
    const valid = /^\d{1,3}(\.\d{1,3}){3}\/\d{1,2}$/.test(subnet);
    const enabled = data.routes.includes(subnet);
    const editing = !box.disabled && !button.hidden && detectedLAN === subnet;
    detectedLAN = valid ? subnet : '';
    document.getElementById('ts-subnet').textContent = detectedLAN;
    box.disabled = !valid || data.state !== 'Running';
    if (!editing || box.disabled) box.checked = enabled;
    button.hidden = box.checked === enabled;
    note.className = '';
    note.textContent = !valid && data.state === 'Running' ? 'Could not identify a single LAN subnet.' : '';
    if (data.state === 'Running' && valid && enabled && data.lanAllowed !== true) {
        if (data.lanAllowed === false) {
            note.className = 'warning';
            note.textContent = 'LAN advertised but not yet allowed. Check route approval for this device in Tailscale Admin. Changes may take a few minutes to arrive.';
        } else {
            note.textContent = 'Approval status unknown.';
        }
        // Pick up approval from the next status snapshot without undoing an edit.
        statusTimer = setTimeout(() => {
            if (!box.disabled && box.checked === enabled) refreshStatus();
        }, 15000);
    }
    box.onchange = () => { button.hidden = box.checked === enabled; };
    button.onclick = async () => {
        const action = (box.checked ? 'start' : 'stop') + '_tailscalelan_' + subnet.replace(/[./]/g, '_');
        box.disabled = true;
        button.hidden = true;
        note.className = '';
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
function updateTime(seconds) {
    if (!seconds) return 'n/a';
    return new Date(seconds * 1000).toLocaleString('en-GB', {
        day:'numeric', month:'short', year:'numeric', hour:'2-digit', minute:'2-digit'
    });
}
async function readStatus(signal) {
    const response = await fetch('/user/tailscale-merlin.asp', {cache:'no-store', signal});
    return response.json();
}
async function refreshNow() {
    const button = document.getElementById('ts-refresh');
    const note = document.getElementById('ts-refresh-note');
    if (button.disabled) return;
    button.disabled = true;
    note.textContent = '';
    try {
        // Merlin queues service events. Compare against the router's current
        // snapshot, not the potentially much older one displayed in this tab.
        const signal = AbortSignal.timeout(10000);
        const previous = await readStatus(signal).catch(() => null);
        await requestService('start_tailscalestatus', signal);
        while (!signal.aborted) {
            await new Promise(resolve => setTimeout(resolve, 500));
            const data = await readStatus(signal);
            if (Number.isFinite(data.time) && data.time !== previous?.time) return await refreshStatus(data);
        }
    } catch (error) { /* Keep the previous snapshot and its timestamp. */ }
    finally { button.disabled = false; }
    note.textContent = 'Refresh failed.';
}
function refreshStatus(snapshot) {
    const get = id => document.getElementById('ts-' + id);
    const showWarnings = warnings => {
        const active = Array.isArray(warnings) && warnings.length > 0;
        get('health-empty').hidden = active;
        get('health-empty').textContent = Array.isArray(warnings) ? 'None' : '-';
        get('health-list').hidden = !active;
        const count = get('warnings');
        count.textContent = active ? warnings.length + ' active' : '';
        count.title = get('details').textContent = active ? warnings.join('\n') : '';
    };
    get('forwarding').textContent = '';
    return (snapshot ? Promise.resolve(snapshot) : readStatus()).then(async data => {
            const time = new Date(data.time * 1000);
            get('time').textContent = 'Status as of: ' + time.toLocaleTimeString();
            if (Date.now() - time > 180000) throw Error('Stale status');
            get('refresh-note').textContent = '';
            savedRoutes = data.routes;
            routeKey = data.routeKey || '';
            configureLAN(data);
            const running = data.state === 'Running';
            const online = running && data.online;
            const states = {NeedsLogin:'Registration required', NeedsMachineAuth:'Awaiting device approval',
                NoState:'Not configured', Unavailable:'Daemon unavailable'};
            const status = get('status');
            status.textContent = running ? (online ? 'Online' : 'Offline') : (states[data.state] || data.state);
            status.className = online ? 'online' : 'warning';
            showWarnings(data.state === 'Unavailable' ? null : data.warnings);
            get('unregister').hidden = !running && data.state !== 'Stopped';
            get('version').textContent = data.version || '—';
            get('checked').textContent = updateTime(data.lastChecked);
            get('updated').textContent = updateTime(data.lastUpdated);
            get('ip').textContent = data.ip || '—';
            const ipv6 = {routerDisabled:data.mediaBridge ? 'IPv6 disabled on router in Media Bridge mode' : 'IPv6 disabled on router',
                disabled:'IPv6 disabled on Tailscale interface',
                inactive:'Assigned but not active', unknown:'Status unavailable'};
            get('ip6').textContent = ipv6[data.ip6State] || data.ip6 || '—';
            get('routes').textContent = data.routes.join(', ') || (running ? 'None' : '—');
            if (data.forwardingDisabled && data.forwardingDisabled.length) {
                get('forwarding').textContent = ' · ' + data.forwardingDisabled.join(' and ') + ' forwarding disabled';
            }
            const register = get('register');
            if (data.state !== 'NeedsLogin') {
                register.hidden = true;
                if (get('choice').open) get('choice').close();
                setLogin(null);
            } else if (register.hidden) {
                // Restore an existing link on page load, before offering a fresh registration.
                const login = await readLogin(AbortSignal.timeout(3000)).catch(() => null);
                if (validLogin(login) && (login.routeKey || '') === routeKey &&
                    (!savedRoutes.length || routeKey)) setLogin(login);
                register.hidden = false;
            } else if (pendingLogin && ((pendingLogin.routeKey || '') !== routeKey || !validLogin(pendingLogin))) {
                setLogin(null);
            }
            if (['NeedsLogin', 'NeedsMachineAuth', 'Starting', 'NoState'].includes(data.state)) statusTimer = setTimeout(refreshStatus, 3000);
        }).catch(() => {
            get('register').hidden = get('unregister').hidden = true;
            showWarnings(null);
            get('advertise').disabled = true;
            get('apply').hidden = true;
            setLogin(null);
            get('status').textContent = 'Status unavailable';
        });
}
</script>
</head>
<body class="bg" onload="showTailscale()">
<template id="ts-wait">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <link rel="icon" href="/images/favicon.png">
    <link rel="stylesheet" href="/form_style.css">
    <style>
        body {margin:0; background:#21333e; color:white; font:14px Arial,sans-serif}
        main {max-width:460px; margin:clamp(24px,18vh,160px) auto 0; padding:0 16px}
        header {display:flex; align-items:center; min-height:42px; border-radius:5px 5px 0 0;
            background:#18262e url(/images/New_ui/title_bg.png) -10px -9px no-repeat}
        header img {margin:-9px -95px -3px -10px}
        header span {font-size:18px; font-weight:bold; text-shadow:1px 1px black; overflow-wrap:anywhere}
        section {padding:20px; background:#4d595d; border-radius:0 0 5px 5px}
        h1.formfonttitle {margin:0 0 12px; font-size:17px}
        .splitLine {width:100%}
        p {display:flex; align-items:center; gap:12px; line-height:1.5; margin:18px 0 2px}
        p::before {content:''; flex:none; width:15px; height:15px; border:2px solid #71838a;
            border-top-color:#fff; border-radius:50%; animation:spin 1s linear infinite}
        @keyframes spin {to {transform:rotate(360deg)}}
        @media (prefers-reduced-motion:reduce) {p::before {animation:none}}
        p.failed {color:#ffdb8a; align-items:baseline}
        p.failed::before {content:'!'; animation:none; text-align:center; line-height:15px; font-weight:bold; border-color:currentColor}
        button {margin-top:18px}
        button:focus-visible {outline:2px solid white}
    </style>
    <main>
        <header><img src="/images/New_ui/asustitle.png" width="218" height="54" alt="ASUS"><span id="router-model"></span></header>
        <section>
            <h1 class="formfonttitle">Tailscale registration</h1>
            <div class="splitLine"></div>
            <p id="sign-in-status" role="status">Requesting a sign-in link from Tailscale…</p>
            <button id="close-tab" class="button_gen" hidden>Close tab</button>
        </section>
    </main>
</template>
<dialog id="ts-choice" aria-labelledby="ts-choice-title">
    <h2 id="ts-choice-title">Register this router with Tailscale?</h2>
    <div id="ts-list">
        <p>Saved route advertisements:</p>
        <strong id="ts-saved"></strong>
    </div>
    <label><input id="ts-keep" type="checkbox" autocomplete="off" autofocus> <span id="ts-keep-label">Keep advertised routes</span></label>
    <p id="ts-lan-hint" aria-live="polite"></p>
    <div id="ts-general">
        <p>If ticked, these routes will be advertised to whichever tailnet you join.</p>
        <p>Otherwise, all saved routes will be cleared before sign-in, including manually configured routes and any exit-node advertisement. You’ll need to advertise them again, even if you subsequently cancel sign-in.</p>
    </div>
    <div class="actions">
        <button type="button" class="button_gen" onclick="document.getElementById('ts-choice').close()">Cancel</button>
        <button type="button" class="button_gen" id="ts-confirm">Register</button>
    </div>
</dialog>
<div id="TopBanner"></div><div id="Loading" class="popup_bg"></div>
<form name="form">
<input type="hidden" name="current_page"><input type="hidden" name="next_page">
<input type="hidden" name="preferred_lang" id="preferred_lang" value="<% nvram_get("preferred_lang"); %>">
<input type="hidden" name="firmver" value="<% nvram_get("firmver"); %>">
<table class="content" align="center" cellpadding="0" cellspacing="0"><tr>
<td width="17"></td><td valign="top" width="202"><div id="mainMenu"></div><div id="subMenu"></div></td>
<td valign="top"><div id="tabMenu" class="submenuBlock"></div>
<div class="FormTitle" id="ts">
    <div class="formfonttitle">
        <span id="ts-snapshot">
            <span id="ts-refresh-note" class="warning" role="status"></span>
            <span id="ts-time" aria-live="polite"></span>
            <button type="button" id="ts-refresh" title="Refresh Tailscale status" aria-label="Refresh Tailscale status" onclick="refreshNow()">
                <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.25" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">
                    <path d="M21 10a9 9 0 1 0-1 7M21 4v6h-6"/>
                </svg>
            </button>
        </span>Tailscale
    </div>
    <div class="splitLine"></div>
    <table class="FormTable" width="100%" cellpadding="4" cellspacing="0">
        <tr><th>Connection</th><td>
            <span id="ts-status" role="status">Checking…</span>
            <input type="button" class="button_gen" id="ts-register" value="Register" onclick="registerDevice()" hidden>
            <input type="button" class="button_gen" id="ts-unregister" value="Unregister" onclick="unregisterDevice()" hidden>
            <span id="ts-join-note" role="status"></span>
        </td></tr>
        <tr><th>Health warnings</th><td>
            <span id="ts-health-empty">-</span>
            <details id="ts-health-list" hidden>
                <summary id="ts-warnings"></summary>
                <div id="ts-details"></div>
            </details>
        </td></tr>
        <tr><th>Tailscale IPv4 address</th><td id="ts-ip">—</td></tr>
        <tr><th>Tailscale IPv6 address</th><td id="ts-ip6">—</td></tr>
        <tr><th>Advertised routes</th><td><span id="ts-routes">—</span><span id="ts-forwarding" class="warning"></span></td></tr>
        <tr><th>LAN Subnet routing</th><td>
            <label><input type="checkbox" id="ts-advertise" disabled> Advertise LAN <span id="ts-subnet" style="color:inherit"></span></label>
            <input type="button" id="ts-apply" class="button_gen" value="Apply" hidden>
            <div id="ts-route-note" role="status"></div>
        </td></tr>
        <tr><th>Tailscale Version</th><td>
            <span id="ts-version">—</span>
            <span class="update-time">- Last checked: <time id="ts-checked">n/a</time></span>
            <span class="update-time">- Last updated: <time id="ts-updated">n/a</time></span>
        </td></tr>
    </table>
    <ul class="formfontdesc links">
        <li><a href="https://login.tailscale.com/admin/machines" target="_blank" rel="noopener noreferrer">Tailscale Admin</a> Manage devices and approve routes.</li>
    </ul>
    <div class="credit">Tailscale integration provided by <a href="https://github.com/mikebeaton/tailscale-merlin" target="_blank" rel="noopener noreferrer">tailscale-merlin</a><!--build-version--></div>
</div></td><td width="10"></td></tr></table>
</form><div id="footer"></div>
</body>
</html>
