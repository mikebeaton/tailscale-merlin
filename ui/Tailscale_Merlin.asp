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
#ts {padding:14px 10px 22px; width:736px}
#ts .splitLine {margin:10px 0 14px}
#ts-status {font-weight:bold}
#ts-status::before {content:""; display:inline-block; width:9px; height:9px; border-radius:50%; background:currentColor; margin-right:7px}
#ts-status.online {color:#a6f2c0}
#ts td span {color:inherit}
#ts .update-time {color:#e0e6e9; white-space:nowrap}
#ts .warning {color:#ffdb8a; font-weight:bold}
#ts .route-actions {display:flex; align-items:center; justify-content:space-between; gap:12px; margin:14px 5px 0}
#ts #ts-apply-note:not(:empty) {text-align:right; margin:6px 5px 0}
#ts #ts-apply-note.recovery:not(:empty) {text-align:left; line-height:1.45; color:#ffdb8a}
#ts #ts-apply-note p {margin:4px 0 0}
#ts .links {margin:0; padding-left:20px; list-style:disc; line-height:2.2}
#ts .links a {margin-right:5px; font:inherit; font-weight:bolder; color:#fff; text-decoration:underline}
#ts [hidden] {display:none !important}
#ts #ts-warnings {cursor:pointer; color:#ffdb8a; font-weight:bold; width:fit-content}
/* ROG fixes the hover width at 122px, even for longer labels. */
#ts .button_gen, .ts-dialog .button_gen {width:auto}
#ts #ts-register, #ts #ts-pause, #ts #ts-unregister {margin-left:12px}
#ts #ts-details {margin:6px 0 0; line-height:1.4; white-space:pre-line; overflow-wrap:anywhere}
#ts #ts-pause-note:not(:empty), #ts #ts-join-note:not(:empty) {display:block; margin-top:5px}
#ts-tailmon {overflow-wrap:anywhere}
#ts-subnets label {display:block; line-height:1.8}
#ts #ts-enable, #ts #ts-restart {margin-left:10px}
#ts #ts-pause:disabled, #ts #ts-apply:disabled {opacity:.5; text-shadow:none; pointer-events:none}
#ts #ts-route-note:not(:empty), #ts #ts-accept-note:not(:empty), #ts #ts-tailmon-accept:not(:empty) {margin-top:5px; line-height:1.4}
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
.ts-dialog {box-sizing:border-box; width:440px; max-width:94vw; color:white;
    font:14px/1.45 Arial,sans-serif; border-radius:6px; padding:20px}
.ts-dialog::backdrop {background:rgba(0,0,0,.55)}
.ts-dialog h2 {font-size:17px; margin:0 0 14px; text-shadow:1px 1px black}
.ts-dialog p {margin:10px 0}
#ts-conflicts {white-space:pre-line}
#ts #ts-change-storage {border:0; background:none; color:inherit; font:inherit; cursor:pointer; text-decoration:underline; padding:0; margin-left:8px}
#ts-conflicts, #ts-migrate code {display:block; padding:8px 12px; overflow-wrap:anywhere}
#ts-options {display:grid; gap:7px}
#ts-options label {display:flex; align-items:flex-start; gap:9px; padding:9px 10px; cursor:pointer;
    border:1px solid transparent; border-radius:3px; overflow-wrap:anywhere}
#ts-options label:has(:checked) {border-color:currentColor}
#ts-options input {margin:3px 0 0; flex:none}
#ts-options strong {display:block}
#ts-confirm:disabled {opacity:.5; cursor:default}
.ts-dialog .actions {display:flex; justify-content:flex-end; gap:10px; flex-wrap:wrap; margin-top:18px}
.ts-dialog button:focus-visible {outline:2px solid white}
</style>
<script>
async function showTailscale() {
    // Merlin normally compares the filename alone with the sidebar URL.
    current_url = location.pathname;
    document.form.current_page.value = document.form.next_page.value = location.pathname.slice(1);
    show_menu();
    // Only a visible page needs periodic status checks. Actions and registration
    // publish their own snapshots, so their faster polls remain read-only.
    let minuteTimer;
    function visibilityChanged() {
        clearInterval(minuteTimer);
        clearTimeout(statusTimer);
        if (document.hidden) return;
        minuteTimer = setInterval(refreshNow, 60000);
        return refreshNow();
    }
    document.addEventListener('visibilitychange', visibilityChanged);
    await visibilityChanged();
}
async function requestService(action, signal) {
    const response = await fetch('/applyapp.cgi', {method:'POST', signal,
        body: new URLSearchParams({action_mode:'apply', rc_service:action})});
    if ((await response.json()).run_service !== action) throw Error('Event rejected');
}
let savedRoutes = [];
let tailmonRoutes = null;
let tailmonLocked = false;
let detectedLAN = '';
let subnetBoxes = [];
let routeKey = '';
let pendingLogin = null;
let clearedIPv4 = false;
let expiryTimer;
let statusTimer;
let refreshing;
let displayedAt;
let applying = false;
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
        (login.routeKey && savedRoutes.length ? ' Saved routes will be advertised to the tailnet you join.' : '');
    expiryTimer = setTimeout(() => {
        setLogin(null);
        note.textContent = 'Link expired. Click Register to try again.';
    }, deadline - Date.now());
}
function advertisementList(routes) {
    if (!routes.includes('0.0.0.0/0') || !routes.includes('::/0')) return routes.join(' · ');
    return routes.filter(r => r !== '0.0.0.0/0' && r !== '::/0').concat('Exit node').join(' · ');
}
function registerDevice() {
    if (document.getElementById('ts-register').disabled) return;
    if (validLogin(pendingLogin) && (pendingLogin.routeKey || '') === routeKey) {
        window.open(pendingLogin.url, '_blank', 'noopener,noreferrer');
        return;
    }
    setLogin(null);
    if (!savedRoutes.length && !tailmonRoutes?.length) return startRegistration('n', '');
    const dialog = document.getElementById('ts-choice');
    const options = document.getElementById('ts-options');
    const confirm = document.getElementById('ts-confirm');
    const reviewed = routeKey;
    const lan = detectedLAN;
    const different = tailmonRoutes && JSON.stringify(tailmonRoutes) !== JSON.stringify(savedRoutes);
    const lanOnly = !different && !tailmonLocked && !!lan && lan !== '0.0.0.0/0' && savedRoutes.length === 1 && savedRoutes[0] === lan;
    options.replaceChildren();
    confirm.disabled = true;
    function offer(choice, title, routes) {
        const label = document.createElement('label');
        const radio = document.createElement('input');
        radio.type = 'radio';
        radio.name = 'ts-advertisements';
        radio.autocomplete = 'off';
        const text = document.createElement('span');
        const heading = document.createElement('strong');
        heading.textContent = title;
        text.append(heading);
        if (routes.length) {
            label.className = 'pop_div_bg';
            text.append(advertisementList(routes));
        }
        label.append(radio, text);
        options.append(label);
        radio.onchange = () => {
            confirm.disabled = false;
            confirm.onclick = () => {
                if (!radio.checked) return;
                dialog.close();
                if (!reviewed || reviewed !== routeKey || lan !== detectedLAN) {
                    document.getElementById('ts-join-note').textContent = 'Saved routes have changed. Review them again.';
                    return;
                }
                return startRegistration(choice, reviewed, routes);
            };
        };
        if (choice === 'k' && lanOnly) {
            radio.checked = true;
            radio.onchange();
        }
    }
    if (different) {
        if (savedRoutes.length) offer('l', 'Use routes from local tailscale', savedRoutes);
        if (tailmonRoutes.length) offer('t', 'Use routes from TAILMON', tailmonRoutes);
    } else {
        offer('k', tailmonRoutes ? 'Use matching routes' : 'Use saved routes', savedRoutes);
    }
    if (!tailmonLocked) offer('c', 'Clear all advertisements', []);
    document.getElementById('ts-effect').textContent = tailmonLocked ?
        'The WebUI can’t change TAILMON’s configuration. Review its settings in TAILMON before registering.' :
        (tailmonRoutes ? 'Close TAILMON’s Configuration menu first. Register applies your choice to both local tailscale and TAILMON' :
            'Register applies your choice to local tailscale') + ' before sign-in. Cancelling sign-in won’t undo it.';
    dialog.showModal();
}
async function startRegistration(choice, reviewed, selected = []) {
    const button = document.getElementById('ts-register');
    const request = choice + Math.floor(Math.random() * 100000000) + (reviewed ? '_' + reviewed : '');
    const errors = {
        state: 'Could not confirm that registration is needed. Refresh Merlin and try again.',
        confirm: 'Saved routes have changed. Refresh Merlin and review them before registering.',
        sync: 'Could not confirm the selected advertisements. Refresh and check the saved routes before trying again.',
        tailmon: 'Cannot safely clear advertisements in TAILMON. Check its configuration and operating mode before trying again.',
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
        if (window.rog_support) {
            tab.document.body.className = 'bg ts-rog';
            tab.document.getElementById('router-logo').src = '/images/New_ui/logo_ROG.png';
        }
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
        if (refreshing) await refreshing;
        await requestService('start_tailscalereg_' + request, signal);
        while (!signal.aborted) {
            await new Promise(resolve => setTimeout(resolve, 1000));
            const login = await readLogin(signal);
            if (!login || login.request !== request) continue;
            if (Object.hasOwn(errors, login.error)) {
                message = errors[login.error];
                break;
            }
            if (!validLogin(login)) continue;
            // The next status poll may not yet reflect the verified choice.
            clearedIPv4 = savedRoutes.some(route => !route.includes(':')) && !selected.some(route => !route.includes(':'));
            savedRoutes = selected;
            if (tailmonRoutes) tailmonRoutes = selected;
            routeKey = login.routeKey || '';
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
// Merlin queues the request. Wait for the daemon's snapshot to confirm it.
async function applyChange(action, note, message, done, onConflict, recovery) {
    // A click during an automatic refresh must not be silently dropped.
    if (refreshing) await refreshing;
    if (applying) return;
    const controls = ['pause','unregister','apply','accept','enable','restart']
        .map(id => document.getElementById('ts-' + id)).concat(subnetBoxes);
    clearTimeout(statusTimer);
    applying = true;
    const enabled = controls.filter(control => !control.disabled);
    enabled.forEach(control => control.disabled = true);
    const restarting = action === 'start_tailscalerestart';
    if (restarting) document.getElementById('ts-restart').hidden = true;
    note.className = '';
    note.textContent = message;
    let result, warning;
    try {
        // Route changes normally take one poll. Show recovery advice promptly
        // if the change cuts off the LAN, but allow longer for reconnection.
        const signal = AbortSignal.timeout(onConflict ? 8000 : 18000);
        await requestService(action, signal);
        for (let i = 0; i < 15; ++i) {
            await new Promise(resolve => setTimeout(resolve, 1000));
            // Stopping the daemon removes the snapshot until it starts again.
            let data;
            try { data = await readStatus(signal); }
            catch (error) {
                if (restarting && !signal.aborted) continue;
                throw error;
            }
            if (onConflict && data.routeWarning?.action === action) { warning = data.routeWarning; break; }
            if (done(data)) { result = data; break; }
        }
    } catch (error) { /* A pause or logout may have closed this connection. */ }
    finally { applying = false; enabled.forEach(control => control.disabled = false); }
    if (warning) {
        note.textContent = '';
        if (warning.failed) {
            note.className = 'warning';
            note.textContent = 'Could not confirm all changes. Refresh and check the active and saved settings before retrying.';
            return;
        }
        return onConflict(warning);
    }
    if (result) {
        const withdrewIPv4 = action.startsWith('start_tailscaleroutes_') && savedRoutes.some(route => !route.includes(':'));
        const updated = await refreshTailscaleStatus(result);
        if (updated && (withdrewIPv4 || action === 'start_tailscalelogout')) offerRemoval(result);
        return updated;
    }
    if (restarting) {
        note.className = 'warning';
        note.textContent = 'IPv6 activation not confirmed. Refresh status to check.';
    } else if (recovery) {
        note.className = 'recovery';
        note.textContent = 'Change not confirmed.';
        note.append(recovery);
    } else {
        note.textContent = 'Change not confirmed. Refresh status from the LAN to check.';
    }
}
function offerRemoval(data) {
    if (!data.forwardingCanDisable || !data.forwardingOwned || data.routes.some(route => !route.includes(':') || route === '::/0')) return;
    const dialog = document.getElementById('ts-forward-dialog');
    document.getElementById('ts-remove-forwarding').onclick = () => {
        dialog.close();
        return applyChange('start_tailscaleunforward', document.getElementById('ts-apply-note'),
            'Removing IPv4 forwarding…', snapshot => snapshot.forwardingOwned === false || snapshot.forwardingError);
    };
    dialog.showModal();
}
function changeConnection(action) {
    if (action === 'restart') {
        if (!window.confirm('Restart Tailscale to apply the router’s current network settings?\n\nThis will briefly interrupt Tailscale connections.')) return;
        return applyChange('start_tailscalerestart', document.getElementById('ts-ip6'),
            'Restarting Tailscale…', data => data.state === 'Running' && data.ip6State === 'active');
    }
    if (action === 'pause' && document.getElementById('ts-pause').disabled) return;
    if (action === 'pause' && !window.confirm('Pause Tailscale on this router?\n\nThis disconnects remote access through Tailscale until you click Resume. Registration and settings are kept.')) return;
    if (action === 'logout' && !window.confirm('Unregister this router from Tailscale?\n\nThis will end remote access through Tailscale and remove all advertised routes from the local Tailscale profile. Tailscale will stay installed.')) return;
    const message = {pause:'Pausing…', resume:'Resuming…', logout:'Unregistering…'};
    const states = {pause:['Stopped'], resume:['Running','Starting','NeedsLogin','NeedsMachineAuth'], logout:['NeedsLogin']};
    return applyChange('start_tailscale' + action, document.getElementById('ts-join-note'),
        message[action], data => states[action].includes(data.state));
}
// Build the advice before Apply: the router may be unreachable afterwards.
function routeRecovery(ip) {
    const p = document.createElement('p');
    const admin = document.createElement('b');
    admin.textContent = 'Tailscale Admin';
    p.append('If you have lost local access, ');
    if (ip) {
        const address = document.createElement('b');
        address.textContent = ip;
        p.append('try connecting to the router via its Tailscale IP ', address, ', or ');
    }
    p.append('remove approval for conflicting routes on other devices in ', admin, '.');
    return p;
}
function cancelRouteChange(dialog) {
    dialog.close();
    const accept = document.getElementById('ts-accept');
    if (accept.checked && !accept.defaultChecked) {
        accept.checked = false;
        accept.onchange();
    }
}
function confirmRouteChange(warning, submit) {
    const dialog = document.getElementById('ts-route-dialog');
    const possible = warning.conflicts.some(c => !c.device);
    document.getElementById('ts-possible').hidden = !possible;
    document.getElementById('ts-known').hidden = possible;
    document.getElementById('ts-conflicts').textContent = warning.conflicts.map(({cidr,device,withdraw}) =>
        withdraw ? 'Withdraw ' + cidr + (device ? ' · also advertised by ' + device : '') :
            'Accept ' + cidr + ' · primary router: ' + device).join('\n');
    document.getElementById('ts-override').onclick = () => {
        dialog.close();
        return submit(warning.key);
    };
    dialog.showModal();
}
function configureSubnets(data) {
    clearTimeout(statusTimer);
    const list = document.getElementById('ts-subnets');
    const accept = document.getElementById('ts-accept');
    const apply = document.getElementById('ts-apply');
    const note = document.getElementById('ts-route-note');
    const result = document.getElementById('ts-apply-note');
    const running = data.state === 'Running';
    const known = typeof data.acceptRoutes === 'boolean';
    const locked = data.tailmon === 'Unknown' || data.tailmon === 'Custom';
    tailmonLocked = locked;
    const managed = running && known && !locked && data.configKey && Array.isArray(data.tailmonSubnets);
    const tm = document.getElementById('ts-tailmon');
    const tmAccept = document.getElementById('ts-tailmon-accept');
    tm.className = 'warning';
    tmAccept.textContent = '';
    if (data.tailmon === 'Unknown') tm.textContent = 'Cannot read TAILMON settings. Check its configuration before editing routes.';
    else if (data.tailmon === 'Custom') tm.textContent = 'Manage routes in TAILMON’s custom command line.';
    else tm.textContent = '';
    const choices = data.choices || [];
    const lans = choices.filter(c => c.kind === 'LAN' && !c.cidr.includes(':'));
    detectedLAN = lans.length === 1 ? lans[0].cidr : '';
    // Carry edits across a refresh by network and source, never by row number.
    const edited = box => !box.disabled && box.checked !== box.defaultChecked;
    const pending = new Map(subnetBoxes.filter(edited).map(box => [box.value, box]));
    // TAILMON change warnings follow two principles:
    //
    // 1. Warn about unintended side effects, not the user's explicit choices.
    // 2. Preserve the user's choices across refreshes, but not implicit
    //    consent to overwrite subsequently changed settings.
    function watch(box, saved, previous) {
        const changesSaved = () => managed && edited(box) && box.checked !== saved;
        box.explicitChange = previous?.explicitChange && changesSaved();
        box.onchange = () => {
            box.explicitChange = changesSaved();
            changed();
        };
    }
    const keepAccept = edited(accept);
    accept.disabled = locked || !running || !known;
    if (accept.disabled || !keepAccept) accept.checked = data.acceptRoutes === true;
    accept.defaultChecked = data.acceptRoutes === true;
    watch(accept, data.tailmonAccept, accept);
    const acceptNote = document.getElementById('ts-accept-note');
    acceptNote.className = '';
    acceptNote.textContent = !known && running ? 'Route preference unavailable.' : '';
    if (running && data.localConflicts?.length) {
        acceptNote.className = 'warning';
        acceptNote.textContent = 'Tailscale has a route to a directly connected network (' + data.localConflicts.join(', ') +
            '). This may block local access to this router. Untick Accept routes and click Apply, or remove approval for the conflicting route in Tailscale Admin.';
    }
    if (data.networking === 'Userspace' && data.acceptRoutes) {
        acceptNote.className = 'warning';
        acceptNote.textContent = 'Userspace mode does not install accepted routes in the router’s routing table.';
    }
    list.replaceChildren();
    subnetBoxes = choices.map(({cidr, kind, selected}) => {
        const label = document.createElement('label');
        const box = document.createElement('input');
        box.type = 'checkbox';
        box.value = kind + ':' + cidr;
        box.disabled = locked || !running || !known || !data.choiceKey;
        box.defaultChecked = selected;
        const previous = pending.get(box.value);
        box.checked = !box.disabled && previous ? previous.checked : selected;
        watch(box, data.tailmonSubnets?.includes(cidr), previous);
        const name = kind === 'Static' ? 'static route' : kind;
        label.append(box, ' Advertise ' + (name ? name + ' ' : '') + cidr);
        if (!kind) {
            const warning = document.createElement('span');
            warning.className = 'warning';
            warning.textContent = ' · Not detected';
            label.append(warning);
        }
        list.append(label);
        return box;
    });
    const flag = () => !edited(accept) ? 'k' : (accept.checked ? '1' : '0');
    function changed() {
        result.textContent = '';
        apply.disabled = flag() === 'k' && !subnetBoxes.some(edited);
        if (!managed) return;
        // Apply the user's explicit edits to TAILMON's list first. Only
        // warn if saving the whole selection would change something else.
        const expected = new Set(data.tailmonSubnets);
        const selected = [];
        subnetBoxes.forEach((box, i) => {
            const cidr = choices[i].cidr;
            if (box.checked) selected.push(cidr);
            if (!box.explicitChange) return;
            if (box.checked) expected.add(cidr);
            else expected.delete(cidr);
        });
        const subnetsDiffer = selected.length !== expected.size || selected.some(cidr => !expected.has(cidr));
        const acceptDiffers = !accept.explicitChange && accept.checked !== data.tailmonAccept;
        if (subnetsDiffer || acceptDiffers) apply.disabled = false;
        tm.className = subnetsDiffer ? 'warning' : '';
        if (subnetsDiffer) {
            const saved = data.tailmonSubnets.join(', ') || 'none';
            tm.textContent = 'TAILMON has different saved advertisements (' + saved + '). ' + (selected.length ?
                'Apply will save the subnets selected here in TAILMON.' :
                'Apply will clear all saved subnet advertisements in TAILMON.');
        } else {
            tm.textContent = '';
        }
        tmAccept.textContent = acceptDiffers ? 'TAILMON has Accept routes ' + (data.tailmonAccept ? 'enabled' : 'disabled') +
            '. Apply will save the setting shown here in TAILMON.' : '';
    }
    changed();
    apply.onclick = () => {
        if (apply.disabled) return;
        const peer = flag();
        const advertise = subnetBoxes.some(edited);
        const bits = subnetBoxes.map(box => box.checked ? '1' : '0').join('');
        const change = (data.configKey ? 't' + data.configKey + '_' : '') + peer + (advertise ? '_' + data.choiceKey + '_' + bits : '');
        const ip = data.ip || data.ip6;
        function submit(reviewed) {
            const event = 'start_tailscaleroutes_r' + Date.now() + '_' + (reviewed ? 'y' + reviewed + '_' : '') + change;
            if (event.length > 255) {
                result.textContent = 'Too many subnets for a Merlin service request.';
                return;
            }
            return applyChange(event, result, 'Applying…', snapshot =>
                snapshot.state === 'Running' && typeof snapshot.acceptRoutes === 'boolean' &&
                (!data.configKey || (snapshot.configKey && snapshot.different === false)) &&
                (!advertise || choices.every((c,i) => snapshot.routes.includes(c.cidr) === (bits[i] === '1'))) &&
                (peer === 'k' || snapshot.acceptRoutes === (peer === '1')),
                warning => confirmRouteChange(warning, submit), reviewed ? routeRecovery(ip) : null);
        }
        if (peer === '1' && data.networking === 'Userspace') {
            const dialog = document.getElementById('ts-userspace-dialog');
            document.getElementById('ts-accept-anyway').onclick = () => { dialog.close(); return submit(); };
            dialog.showModal();
            return;
        }
        return submit();
    };
    note.className = '';
    note.textContent = !choices.length && running && known ? 'No subnets detected.' : '';
    if (running && choices.some(c => c.selected) && (!data.unapproved || data.unapproved.length)) {
        if (data.unapproved) {
            note.className = 'warning';
            const what = data.unapproved.length === 1 && data.unapproved[0] === detectedLAN ? 'LAN' : data.unapproved.join(', ');
            note.textContent = what + ' advertised but not yet allowed. Check route approval for this device in Tailscale Admin. Changes may take a few moments to arrive.';
        } else {
            note.textContent = 'Approval status unknown.';
        }
    }
}
function snapshotDate(seconds) {
    if (!Number.isFinite(seconds) || seconds <= 0) return null;
    const date = new Date(seconds * 1000);
    return Number.isFinite(date.getTime()) ? date : null;
}
function updateTime(seconds) {
    const date = snapshotDate(seconds);
    if (!date) return 'n/a';
    return date.toLocaleString('en-GB', {
        day:'numeric', month:'short', year:'numeric', hour:'2-digit', minute:'2-digit'
    });
}
async function readStatus(signal) {
    const response = await fetch('/user/tailscale-merlin.asp', {cache:'no-store', signal});
    return response.json();
}
async function refreshNow() {
    if (document.hidden || refreshing || applying || document.getElementById('ts-register').disabled) return;
    clearTimeout(statusTimer);
    const button = document.getElementById('ts-refresh');
    button.disabled = true;
    refreshing = requestSnapshot();
    try { await refreshing; }
    finally { refreshing = null; button.disabled = false; }
}
async function requestSnapshot() {
    const note = document.getElementById('ts-refresh-note');
    note.textContent = '';
    let previous;
    try {
        // Merlin queues service events. Compare against the router's current
        // snapshot, not the potentially much older one displayed in this tab.
        const signal = AbortSignal.timeout(10000);
        previous = await readStatus(signal).catch(() => null);
        await requestService('start_tailscalestatus', signal);
        while (!signal.aborted) {
            await new Promise(resolve => setTimeout(resolve, 500));
            const data = await readStatus(signal).catch(() => null);
            if (snapshotDate(data?.time) && data.time !== previous?.time) {
                await refreshTailscaleStatus(data);
                return;
            }
        }
    } catch (error) { /* Fall back to the last snapshot if still usable. */ }
    if (!displayedAt || Date.now() - displayedAt > 180000) await refreshTailscaleStatus(previous || {});
    note.textContent = 'Refresh failed.';
}
// Merlin's state.js owns refreshStatus(xhr) for its /ajax_status.xml poll.
function refreshTailscaleStatus(snapshot) {
    const get = id => document.getElementById('ts-' + id);
    const showWarnings = warnings => {
        const active = Array.isArray(warnings) && warnings.length > 0;
        get('health-empty').hidden = active;
        get('health-empty').textContent = Array.isArray(warnings) ? 'None' : '—';
        get('health-list').hidden = !active;
        const count = get('warnings');
        count.textContent = active ? warnings.length + ' active' : '';
        count.title = get('details').textContent = active ? warnings.join('\n') : '';
    };
    get('forwarding').textContent = '';
    return (snapshot ? Promise.resolve(snapshot) : readStatus()).then(async data => {
            // Ignore an earlier background poll while an action owns the controls.
            if (applying) return;
            const time = snapshotDate(data?.time);
            if (!time || Date.now() - time > 180000 || !Array.isArray(data.routes) || !data.state) throw Error('Invalid or stale status');
            displayedAt = time;
            get('time').textContent = 'Status as of: ' + time.toLocaleTimeString();
            get('refresh-note').textContent = '';
            savedRoutes = data.routes;
            tailmonRoutes = data.tailmonRoutes || null;
            routeKey = data.routeKey || '';
            configureSubnets(data);
            const running = data.state === 'Running';
            const online = running && data.online;
            const paused = data.state === 'Stopped';
            const states = {Stopped:'Paused', NeedsLogin:'Registration required', NeedsMachineAuth:'Awaiting device approval',
                NoState:'Checking registration…', Unavailable:'Daemon unavailable'};
            const status = get('status');
            status.textContent = running ? (online ? 'Online' : 'Offline') : (states[data.state] || data.state);
            status.className = online ? 'online' : 'warning';
            showWarnings(data.state === 'Unavailable' ? null : data.warnings);
            get('pause').hidden = !paused && !data.canPause;
            get('unregister').hidden = !running && !paused;
            get('pause').value = paused ? 'Resume' : 'Pause';
            get('pause').disabled = !!data.keepalive && !paused && !get('pause').hidden;
            get('pause-note').textContent = get('pause').disabled ? (data.tailmon === 'Unknown' ?
                'Cannot check Keep Alive in TAILMON.' : 'Turn off Keep Alive in TAILMON to pause Tailscale.') : '';
            get('storage-row').hidden = !!data.external;
            get('mode-note').textContent = data.networking && ['Kernel','Userspace'].includes(data.tailmon) && data.networking !== data.tailmon ?
                'Restart (R) through TAILMON will switch to ' + data.tailmon : '';
            get('update-info').hidden = !!data.external;
            get('pause').onclick = () => changeConnection(paused ? 'resume' : 'pause');
            get('storage').textContent = data.storage || '—';
            const toUSB = data.migrationTarget === 'usb';
            const changeStorage = get('change-storage');
            changeStorage.hidden = !toUSB && data.migrationTarget !== 'flash';
            changeStorage.textContent = toUSB ? 'Change to USB storage' : 'Change to flash storage';
            get('migrate-title').textContent = toUSB ? 'Move Tailscale to USB' : 'Move Tailscale to internal flash';
            get('migrate-drive').textContent = toUSB ?
                'Keep the USB drive connected permanently. Tailscale will run from it.' :
                'Keep the USB drive connected until the router confirms the move to internal flash succeeded.';
            get('storage-note').textContent = data.storageWarning ? ' · ' + data.storageWarning : '';
            const version = data.version ? data.version + (data.bits ? ' ' + data.bits + '-bit' : '') : '—';
            const mode = data.networking ? data.networking + ' mode' : '';
            get('version').textContent = data.external ? [version, data.storage, mode].filter(Boolean).join(' · ') : version;
            get('checked').textContent = updateTime(data.lastChecked);
            get('updated').textContent = updateTime(data.lastUpdated);
            get('ip').textContent = data.ip || '—';
            const ipv6 = {routerDisabled:data.mediaBridge ? 'IPv6 disabled on router in Media Bridge mode' : 'IPv6 disabled on router',
                disabled:'IPv6 disabled on Tailscale interface',
                inactive:'Assigned but not active', unknown:'Status unavailable'};
            get('ip6').textContent = ipv6[data.ip6State] || data.ip6 || '—';
            const canRestart = !data.external && running && data.ip6State === 'inactive';
            get('ip6').className = canRestart ? 'warning' : '';
            get('restart').hidden = !canRestart;
            get('routes-label').textContent = paused ? 'Saved routes' : 'Advertised routes';
            get('routes').textContent = data.routes.join(', ') || (running || paused ? 'None' : '—');
            if (data.forwardingDisabled && data.forwardingDisabled.length) {
                get('forwarding').textContent = ' · ' + data.forwardingDisabled.join(' and ') + ' forwarding disabled';
            }
            get('enable').hidden = (data.external && data.networking !== 'Kernel') || !(running && routeKey && data.choices?.some(c => c.selected && !c.cidr.includes(':')) &&
                data.forwardingDisabled?.includes('IPv4'));
            get('enable').onclick = () => {
                if (!window.confirm('Enable IPv4 forwarding system-wide on this router now and at startup?')) return;
                const event = 'start_tailscalefwd_' + routeKey;
                return applyChange(event, get('apply-note'), 'Enabling IPv4 forwarding…', snapshot =>
                    snapshot.state === 'Running' && snapshot.routeKey === routeKey &&
                    (snapshot.forwardingError || (Array.isArray(snapshot.forwardingDisabled) && !snapshot.forwardingDisabled.includes('IPv4'))));
            };
            if (data.forwardingError) {
                get('apply-note').className = 'warning';
                get('apply-note').textContent = data.forwardingError;
            }
            if (clearedIPv4 && !data.routes.some(route => !route.includes(':')) && data.state !== 'Unavailable') {
                clearedIPv4 = false;
                offerRemoval(data);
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
            if (!document.hidden && ['NeedsLogin', 'NeedsMachineAuth', 'Starting', 'NoState'].includes(data.state)) {
                statusTimer = setTimeout(refreshTailscaleStatus, 3000);
            }
            return data.state !== 'Unavailable';
        }).catch(() => {
            if (applying) return;
            get('pause-note').textContent = '';
            get('restart').hidden = get('change-storage').hidden = true;
            get('ip6').textContent = 'Status unavailable';
            get('enable').hidden = get('register').hidden = get('pause').hidden = get('unregister').hidden = true;
            showWarnings(null);
            subnetBoxes.forEach(box => box.disabled = true);
            get('accept').disabled = true;
            get('accept-note').textContent = '';
            get('apply').disabled = true;
            get('tailmon').textContent = '';
            get('tailmon-accept').textContent = '';
            setLogin(null);
            displayedAt = null;
            get('time').textContent = 'Status as of: n/a';
            get('status').className = 'warning';
            get('status').textContent = 'Status unavailable';
            return false;
        });
}
</script>
</head>
<body class="bg" onload="showTailscale()">
<template id="ts-wait">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <link rel="icon" href="/images/favicon.png">
    <link rel="stylesheet" href="/index_style.css">
    <link rel="stylesheet" href="/form_style.css">
    <style>
        body {margin:0; background-color:#21333e; color:white; font:14px Arial,sans-serif}
        main {max-width:460px; margin:clamp(24px,18vh,160px) auto 0; padding:0 16px}
        header {display:flex; align-items:center; min-height:42px; border-radius:5px 5px 0 0;
            background:#18262e url(/images/New_ui/title_bg.png) -10px -9px no-repeat}
        header img {margin:-9px -95px -3px -10px}
        header span {font-size:18px; font-weight:bold; text-shadow:1px 1px black; overflow-wrap:anywhere}
        .ts-rog header {background:#090909}
        .ts-rog header img {width:42%; height:auto; margin:6px 14px}
        .ts-rog p::before {border-color:#91071f; border-top-color:white}
        section {padding:20px; border-radius:0 0 5px 5px}
        h1.formfonttitle {margin:0 0 12px; font-size:17px}
        .splitLine {width:100%}
        p {display:flex; align-items:center; gap:12px; line-height:1.5; margin:18px 0 2px}
        p::before {content:''; flex:none; width:15px; height:15px; border:2px solid #71838a;
            border-top-color:#fff; border-radius:50%; animation:spin 1s linear infinite}
        @keyframes spin {to {transform:rotate(360deg)}}
        @media (prefers-reduced-motion:reduce) {p::before {animation:none}}
        p.failed {color:#ffdb8a; align-items:baseline}
        p.failed::before {content:'!'; animation:none; text-align:center; line-height:15px; font-weight:bold; border-color:currentColor}
        #close-tab {margin-top:18px; width:auto}
        button:focus-visible {outline:2px solid white}
    </style>
    <main>
        <header><img id="router-logo" src="/images/New_ui/asustitle.png" width="218" height="54" alt="ASUS"><span id="router-model"></span></header>
        <section class="content_bg web_frame">
            <h1 class="formfonttitle">Tailscale registration</h1>
            <div class="splitLine"></div>
            <p id="sign-in-status" role="status">Requesting a sign-in link from Tailscale…</p>
            <button id="close-tab" class="button_gen" hidden>Close tab</button>
        </section>
    </main>
</template>
<dialog class="ts-dialog content_bg web_frame" id="ts-migrate" aria-labelledby="ts-migrate-title">
    <h2 id="ts-migrate-title">Change Tailscale storage</h2>
    <p>Connect to the router over SSH from the LAN, not through Tailscale. Run:</p>
    <code class="pop_div_bg">/jffs/scripts/tailscale-merlin migrate</code>
    <p id="ts-migrate-drive"></p>
    <p>Tailscale must be online, paused or awaiting registration. If it can’t connect, pause it before migrating.</p>
    <p>Tailscale will restart briefly. Your registration and settings stay the same.</p>
    <div class="actions"><button type="button" class="button_gen" autofocus onclick="document.getElementById('ts-migrate').close()">Close</button></div>
</dialog>
<dialog class="ts-dialog content_bg web_frame" id="ts-choice" aria-labelledby="ts-choice-title">
    <h2 id="ts-choice-title">Register this router with Tailscale?</h2>
    <p id="ts-question">What should this router advertise on the tailnet you join?</p>
    <div id="ts-options" role="radiogroup" aria-labelledby="ts-question"></div>
    <p id="ts-effect"></p>
    <div class="actions">
        <button type="button" class="button_gen" onclick="document.getElementById('ts-choice').close()">Cancel</button>
        <button type="button" class="button_gen" id="ts-confirm" disabled>Register</button>
    </div>
</dialog>
<dialog class="ts-dialog content_bg web_frame" id="ts-forward-dialog" aria-labelledby="ts-forward-title">
    <h2 id="ts-forward-title">Remove IPv4 forwarding?</h2>
    <p>tailscale-merlin enabled IPv4 forwarding on this router. Tailscale no longer needs it, but other services may now depend on it.</p>
    <div class="actions">
        <button type="button" class="button_gen" onclick="document.getElementById('ts-forward-dialog').close()">Keep enabled</button>
        <button type="button" class="button_gen" autofocus id="ts-remove-forwarding">Remove</button>
    </div>
</dialog>
<dialog class="ts-dialog content_bg web_frame" id="ts-userspace-dialog" aria-labelledby="ts-userspace-title">
    <h2 id="ts-userspace-title">Accept remote routes in userspace mode?</h2>
    <p>Tailscale will save this setting, but it won’t install these routes in the router’s routing table in userspace mode.</p>
    <div class="actions">
        <button type="button" class="button_gen" autofocus onclick="cancelRouteChange(this.closest('dialog'))">Cancel</button>
        <button type="button" class="button_gen" id="ts-accept-anyway">Apply anyway</button>
    </div>
</dialog>
<dialog class="ts-dialog content_bg web_frame" id="ts-route-dialog" aria-labelledby="ts-route-title">
    <h2 id="ts-route-title">You may lose local access to this router</h2>
    <strong id="ts-conflicts" class="pop_div_bg"></strong>
    <p id="ts-possible" hidden>If another Tailscale device advertises the same subnet, this router may send replies through that device instead of your LAN, even if the device is offline.</p>
    <p id="ts-known">With <b>Accept routes</b> enabled, this router may send local traffic through another Tailscale device, even if it’s offline.</p>
    <p>To avoid this, cancel and untick <b>Accept routes</b>.</p>
    <div class="actions">
        <button type="button" class="button_gen" autofocus onclick="cancelRouteChange(this.closest('dialog'))">Cancel</button>
        <button type="button" class="button_gen" id="ts-override">Apply anyway</button>
    </div>
</dialog>
<div id="TopBanner"></div><div id="Loading" class="popup_bg"></div>
<!-- Required by Merlin's shared banner actions, including USB eject. -->
<iframe name="hidden_frame" id="hidden_frame" width="0" height="0" frameborder="0"></iframe>
<form name="form">
<input type="hidden" name="current_page"><input type="hidden" name="next_page">
<input type="hidden" name="preferred_lang" id="preferred_lang" value="<% nvram_get("preferred_lang"); %>">
<input type="hidden" name="firmver" value="<% nvram_get("firmver"); %>">
<table class="content" align="center" cellpadding="0" cellspacing="0"><tr>
<td width="17"></td><td valign="top" width="202"><div id="mainMenu"></div><div id="subMenu"></div></td>
<td valign="top"><div id="tabMenu" class="submenuBlock"></div>
<div class="FormTitle content_bg" id="ts">
    <div class="formfonttitle">
        <span id="ts-snapshot">
            <span id="ts-refresh-note" class="warning" role="status"></span>
            <span id="ts-time" aria-live="polite">Status as of: n/a</span>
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
            <input type="button" class="button_gen" id="ts-pause" value="Pause" hidden>
            <input type="button" class="button_gen" id="ts-unregister" value="Unregister" onclick="changeConnection('logout')" hidden>
            <span id="ts-pause-note" class="warning"></span>
            <span id="ts-join-note" role="status"></span>
        </td></tr>
        <tr><th>Health warnings</th><td>
            <span id="ts-health-empty">—</span>
            <details id="ts-health-list" hidden>
                <summary id="ts-warnings"></summary>
                <div id="ts-details"></div>
            </details>
        </td></tr>
        <tr><th>Tailscale IPv4 address</th><td id="ts-ip">—</td></tr>
        <tr><th>Tailscale IPv6 address</th><td>
            <span id="ts-ip6" role="status">—</span>
            <input type="button" class="button_gen" id="ts-restart" value="Restart Tailscale" onclick="changeConnection('restart')" hidden>
        </td></tr>
        <tr><th id="ts-routes-label">Advertised routes</th><td>
            <span id="ts-routes">—</span><span id="ts-forwarding" class="warning"></span>
            <input type="button" id="ts-enable" class="button_gen" value="Enable" title="Enable IPv4 forwarding" hidden>
        </td></tr>
        <tr><th>Subnet routing</th><td>
            <div id="ts-subnets"></div>
            <div id="ts-route-note" role="status"></div>
            <div id="ts-tailmon" role="status"></div>
        </td></tr>
        <tr><th>Remote subnets</th><td>
            <label><input type="checkbox" id="ts-accept" disabled> Accept routes advertised by other nodes</label>
            <div id="ts-accept-note" role="status"></div>
            <div id="ts-tailmon-accept" class="warning" role="status"></div>
        </td></tr>
        <tr><th>Tailscale Version</th><td>
            <span id="ts-version">—</span>
            <span id="ts-update-info">
            <span class="update-time">· Last checked: <time id="ts-checked">n/a</time></span>
            <span class="update-time">· Last updated: <time id="ts-updated">n/a</time></span></span>
            <div id="ts-mode-note" class="warning"></div>
        </td></tr>
        <tr id="ts-storage-row"><th>Installation</th><td>
            <span id="ts-storage">—</span>
            <button type="button" id="ts-change-storage" hidden onclick="document.getElementById('ts-migrate').showModal()"></button><span id="ts-storage-note" class="warning"></span>
        </td></tr>
    </table>
    <div class="route-actions">
        <ul class="formfontdesc links">
            <li><a href="https://login.tailscale.com/admin/machines" target="_blank" rel="noopener noreferrer">Tailscale Admin</a> Manage devices and approve routes.</li>
        </ul>
        <input type="button" id="ts-apply" class="button_gen" value="Apply" disabled>
    </div>
    <div id="ts-apply-note" role="status"></div>
    <div class="credit">Tailscale integration provided by <a href="https://github.com/mikebeaton/tailscale-merlin" target="_blank" rel="noopener noreferrer">tailscale-merlin</a><!--build-version--></div>
</div></td><td width="10"></td></tr></table>
</form><div id="footer"></div>
</body>
</html>
