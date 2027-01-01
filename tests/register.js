// Exercise the actual registration UI without a browser, router or account.
const assert = require('node:assert/strict');
const vm = require('node:vm');
const page = require('node:fs').readFileSync('ui/Tailscale_Merlin.asp', 'utf8');
const script = page.split('<script>')[1].split('</script>')[0];
const url = 'https://login.tailscale.com/a/test-only';

const key = '123456789abc';
const lanCIDR = '192.168.1.0/24';
function subnetData(routes, subnet = lanCIDR) {
    return {routes, choiceKey:key, unapproved:[], choices:subnet ? [{kind:'LAN', cidr:subnet, selected:routes.includes(subnet)}] : []};
}
function mockDocument(fields) {
    const element = () => ({children:[], append(...items) { this.children.push(...items); }, replaceChildren(...items) { this.children = items; }});
    return {createElement:element, getElementById(id) { return fields[id] ??= element(); }};
}
async function test(routes, consent, error, blocked = false, subnet = lanCIDR, lanOnly = false, rog = false, saved = null) {
    const review = !!(routes.length || saved?.length);
    const different = saved && JSON.stringify(saved) !== JSON.stringify(routes);
    const selected = consent === 'keep' ? routes : consent === 'tailmon' ? saved : [];
    const resultKey = !selected.length ? '' : different ? 'abcdef123456' : key;
    const fields = {modelName_top:{textContent:'RT-TEST'}, 'ts-wait':{content:{cloneNode: () => 'template'}}}, requests = [];
    const dialog = fields['ts-choice'] = {open:false, showModal() { this.open = true; }, close() { this.open = false; }};
    const popup = {'router-logo':{}, 'router-model':{}, 'sign-in-status':{}, 'close-tab':{hidden:true}};
    const signal = {aborted:false}, opened = [];
    let target, closed = false, polls = 0;
    const tab = {
        document:{documentElement:{}, body:{replaceChildren(node) { assert.equal(node, 'template'); }},
            getElementById(id) { return popup[id]; }},
        location:{replace(u) { target = u; }}, close() { closed = true; }
    };
    const ctx = {
        URLSearchParams,
        AbortSignal: {timeout(ms) { assert.equal(ms, 35000); return signal; }},
        window: {
            rog_support:rog ? 1 : 0,
            open(...args) { opened.push(args); return blocked ? null : tab; }
        },
        document:mockDocument(fields),
        setTimeout(fn, ms) { if (ms === 1000) fn(); }, clearTimeout() {},
        async fetch(path, options) {
            assert.equal(options.signal, signal);
            if (path === '/applyapp.cgi') {
                const action = options.body.get('rc_service');
                requests.push(action);
                return {json: async () => ({run_service:action})};
            }
            if (++polls > 3) throw Error('Unexpected poll');
            if (error === 'stall' && polls === 2) { signal.aborted = true; throw Error('Timeout'); }
            const request = requests[0].slice('start_tailscalereg_'.length);
            return {json: async () => polls === 1 ? {request:'old',url,routeKey:key,until:Date.now()/1000+600} :
                error ? {request,error} : {request,url,routeKey:resultKey,until:Date.now()/1000+600}};
        }
    };
    vm.runInNewContext(script, ctx);
    vm.runInContext(`savedRoutes=${JSON.stringify(routes)};tailmonRoutes=${JSON.stringify(saved)};routeKey='${review ? key : ''}'`, ctx);
    ctx.configureSubnets({...subnetData(routes,subnet), state:'NeedsLogin'});
    await ctx.registerDevice();
    if (review) {
        assert(dialog.open);
        const options = fields['ts-options'].children;
        const [first] = options[0].children;
        assert.equal(first.type, 'radio');
        assert.equal(!!first.checked, lanOnly);
        assert.equal(fields['ts-confirm'].disabled, !lanOnly);
        assert.equal(options.length, different && saved.length && routes.length ? 3 : 2);
        assert.equal(options.at(-1).children[1].children[0].textContent, 'Clear all advertisements');
        assert.equal(opened.length, 0);
        assert.equal(requests.length, 0);
        if (!consent) {
            first.checked = !lanOnly;
            dialog.close();
            await ctx.registerDevice();
            assert.equal(!!fields['ts-options'].children[0].children[0].checked, lanOnly);
            assert.equal(fields['ts-confirm'].disabled, !lanOnly);
            return assert.equal(requests.length, 0);
        }
        const radio = options[consent === 'keep' ? 0 : consent === 'tailmon' ? options.length-2 : options.length-1].children[0];
        radio.checked = true;
        radio.onchange();
        assert(!fields['ts-confirm'].disabled);
        if (consent === 'changed-lan') ctx.configureSubnets({...subnetData(routes,'10.0.0.0/8'), state:'NeedsLogin'});
        if (consent === 'stale') vm.runInContext('routeKey = "changed"', ctx);
        await fields['ts-confirm'].onclick();
        assert(!dialog.open);
        if (consent === 'stale' || consent === 'changed-lan') return assert.equal(requests.length, 0);
    }
    assert.equal(requests.length, 1);
    const action = consent === 'keep' ? (different ? 'l' : 'k') : consent === 'tailmon' ? 't' : review ? 'c' : 'n';
    assert.match(requests[0], new RegExp('^start_tailscalereg_' + action + '[0-9]+' + (review ? '_' + key : '') + '$'));
    assert.equal(polls, 2);
    assert.equal(target, error || blocked ? undefined : url);
    assert.equal(closed, false);
    if (!blocked) {
        assert.match(tab.document.title, /Asuswrt-Merlin/);
        assert.equal(tab.opener, null);
        assert.equal(popup['router-model'].textContent, 'RT-TEST');
        assert.equal(tab.document.body.className, rog ? 'bg ts-rog' : undefined);
        assert.equal(popup['router-logo'].src, rog ? '/images/New_ui/logo_ROG.png' : undefined);
    }
    if (error) {
        assert.equal(popup['sign-in-status'].textContent, fields['ts-join-note'].textContent);
        assert.equal(popup['sign-in-status'].className, 'failed');
        assert.equal(popup['close-tab'].hidden, false);
        popup['close-tab'].onclick();
        assert(closed);
    } else {
        assert.equal(vm.runInContext('routeKey', ctx), resultKey);
        assert.equal(vm.runInContext('JSON.stringify(savedRoutes)', ctx), JSON.stringify(selected));
        if (saved) assert.equal(vm.runInContext('JSON.stringify(tailmonRoutes)', ctx), JSON.stringify(selected));
        assert.equal(fields['ts-register'].value, 'Continue registration');
        await ctx.registerDevice();
        await ctx.registerDevice();
        assert.equal(requests.length, 1);
        assert.equal(polls, 2);
        assert(!dialog.open);
        assert.equal(opened.length, 3);
        for (const args of opened.slice(1)) assert.deepEqual(args, [url, '_blank', 'noopener,noreferrer']);
    }
    assert.equal(fields['ts-register'].disabled, false);
    if (error === 'stall') assert.match(fields['ts-join-note'].textContent, /did not return/);
    if (error === 'login') assert.match(fields['ts-join-note'].textContent, /could not start sign-in/);
}
// A refresh must reuse the original deadline and never start a registration.
async function reload(login, routes = []) {
    const fields = {'ts-register':{hidden:true, value:'Register'}};
    const calls = [], opened = [];
    const data = {state:'NeedsLogin', time:Date.now()/1000, ...subnetData(routes), routeKey:routes.length ? key : ''};
    let expire;
    const ctx = {
        AbortSignal,
        document:mockDocument(fields),
        window:{open(...args) { opened.push(args); }},
        setTimeout(fn, ms) { if (ms !== 3000) expire = {fn, ms}; }, clearTimeout() { expire = null; },
        async fetch(path) {
            calls.push(path);
            return {json:async () => path === '/user/tailscale-merlin.asp' ? data : login};
        }
    };
    vm.runInNewContext(script, ctx);
    await ctx.refreshTailscaleStatus();
    assert.equal(fields['ts-register'].hidden, false);
    assert.equal(calls.length, 2);
    assert.equal(opened.length, 0);
    return {ctx, fields, calls, opened, expire, data, box:(i=0) => fields['ts-subnets'].children[i].children[0]};
}
async function testTailmonRegistration() {
    const exit = ['0.0.0.0/0','::/0'];
    for (const [local, saved, labels] of [
        [[lanCIDR], [lanCIDR], ['Use matching routes']],
        [[], [lanCIDR], ['Use routes from TAILMON']],
        [[lanCIDR], [], ['Use routes from local tailscale']],
        [[lanCIDR], exit, ['Use routes from local tailscale','Use routes from TAILMON']]
    ]) {
        const {ctx, fields, data, opened} = await reload(null, local);
        const dialog = fields['ts-choice'] = {showModal(){this.open=true;}, close(){this.open=false;}};
        Object.assign(data, {routeKey:key, tailmonRoutes:saved});
        await ctx.refreshTailscaleStatus();
        await ctx.registerDevice();
        assert(dialog.open);
        const options = fields['ts-options'].children;
        assert.deepEqual(options.map(o => o.children[1].children[0].textContent), [...labels, 'Clear all advertisements']);
        assert.match(fields['ts-effect'].textContent, /both local tailscale and TAILMON/);
        assert.equal(ctx.advertisementList([...exit,lanCIDR]), lanCIDR + ' · Exit node');
        assert.equal(ctx.advertisementList(['::/0']), '::/0');
        if (saved === exit) assert.equal(options[1].children[1].children[1], 'Exit node');
        const first = options[0].children[0];
        const matching = JSON.stringify(local) === JSON.stringify(saved);
        assert.equal(!!first.checked, matching);
        first.checked = true;
        first.onchange();
        // A TAILMON-only change while the dialog is open invalidates consent.
        await ctx.refreshTailscaleStatus({...data, routeKey:'changed'});
        await fields['ts-confirm'].onclick();
        assert(!dialog.open && !opened.length);
        assert.match(fields['ts-join-note'].textContent, /changed/);
        for (const choice of ['keep','tailmon','clear']) {
            if (choice === 'keep' && !local.length || choice === 'tailmon' && (!saved.length || matching)) continue;
            await test(local, choice, null, false, lanCIDR, matching, false, saved);
        }
    }
    await test([], null, null, false, lanCIDR, false, false, []);
    await test([], 'tailmon', 'sync', false, lanCIDR, false, false, exit);
}
async function testPageLoad() {
    const good = {time:Date.now()/1000, state:'Running', online:true, routes:[]};
    const stale = {...good, time:good.time-300};
    for (const initial of [good, stale, {}, null, {...good,state:'Unavailable'}, {...good,time:'bad'}]) {
        const fields = {}, actions = [];
        const merlinRefresh = () => {};
        const ctx = {
            refreshStatus:merlinRefresh, show_menu() {}, location:{pathname:'/user/Tailscale_Merlin.asp'},
            document:{form:{current_page:{}, next_page:{}}, addEventListener() {}, ...mockDocument(fields)},
            AbortSignal, URLSearchParams, clearTimeout() {}, setTimeout(fn) { fn(); },
            setInterval() {}, clearInterval() {},
            async fetch(path, options) {
                if (path === '/applyapp.cgi') {
                    const action = options.body.get('rc_service');
                    actions.push(action);
                    return {json:async () => ({run_service:action})};
                }
                if (!initial && !actions.length) throw Error('No snapshot');
                return {json:async () => actions.length ? {...good,time:good.time+1} : initial};
            }
        };
        vm.runInNewContext(script, ctx);
        await ctx.showTailscale();
        assert.equal(ctx.refreshStatus, merlinRefresh);
        assert.deepEqual(actions, ['start_tailscalestatus']);
        assert.equal(fields['ts-status'].textContent, 'Online');
        await ctx.refreshTailscaleStatus({time:'bad'});
        assert.equal(fields['ts-time'].textContent, 'Status as of: n/a');
        assert.equal(fields['ts-status'].className, 'warning');
        assert.equal(ctx.updateTime(1e30), 'n/a');
        assert.equal(actions.length, 1);
    }
}
async function testVisiblePage() {
    const {ctx, fields, data, box} = await reload(null);
    Object.assign(ctx, {show_menu() {}, location:{pathname:'/user/Tailscale_Merlin.asp'}, URLSearchParams});
    let minute, fast, visibility, failed = false;
    const actions = [];
    Object.assign(ctx.document, {form:{current_page:{}, next_page:{}}, hidden:true,
        addEventListener(name, fn) { assert.equal(name, 'visibilitychange'); visibility = fn; }});
    ctx.setInterval = (fn, ms) => { assert.equal(ms, 60000); assert(!minute); return minute = fn; };
    ctx.clearInterval = id => { if (id === minute) minute = null; };
    ctx.setTimeout = (fn, ms) => {
        if (ms === 3000) return fast = fn;
        assert([500,1000].includes(ms)); fn();
    };
    ctx.clearTimeout = id => { if (id === fast) fast = null; };
    ctx.fetch = async (path, options) => {
        if (path === '/applyapp.cgi') {
            const action = options.body.get('rc_service');
            actions.push(action);
            if (failed) throw Error('Offline');
            if (action === 'start_tailscalepause') data.state = 'Stopped';
            data.time++;
            return {json:async () => ({run_service:action})};
        }
        return {json:async () => path.endsWith('register.asp') ? null : {...data}};
    };
    await ctx.showTailscale();
    assert(!minute && !actions.length);
    ctx.document.hidden = false;
    await visibility();
    assert(minute && fast);
    await fast(); // Waiting for login only reads status, not the service queue.
    assert.deepEqual(actions, ['start_tailscalestatus']);
    Object.assign(data, {state:'Running', online:true, canPause:true, acceptRoutes:false,
        ...subnetData([lanCIDR]), unapproved:[lanCIDR], external:true, tailmon:'Kernel', configKey:key,
        tailmonSubnets:[], tailmonAccept:true});
    await fast();
    assert(!fast && minute && actions.length === 1);
    assert.match(fields['ts-route-note'].textContent, /not yet allowed/);
    // These edits initially bring the checkboxes into agreement with TAILMON.
    const accept = fields['ts-accept'];
    box().checked = false; box().onchange();
    accept.checked = true; accept.onchange();
    assert(!fields['ts-tailmon'].textContent && !fields['ts-tailmon-accept'].textContent);
    data.unapproved = [];
    data.tailmonSubnets = [lanCIDR];
    data.tailmonAccept = false;
    await minute();
    assert(!box().checked && accept.checked && !fields['ts-apply'].disabled);
    assert.match(fields['ts-tailmon'].textContent, /will clear/);
    assert.match(fields['ts-tailmon-accept'].textContent, /Accept routes disabled/);
    assert.equal(fields['ts-route-note'].textContent, '');
    assert.equal(actions.length, 2);
    ctx.document.hidden = true;
    await visibility();
    assert(!minute && !fast);
    ctx.document.hidden = false;
    failed = true;
    await visibility();
    assert.equal(actions.length, 3);
    assert.match(fields['ts-refresh-note'].textContent, /failed/);
    failed = false;
    ctx.window.confirm = () => true;
    await Promise.all([minute(), ctx.changeConnection('pause')]);
    assert.deepEqual(actions.slice(3), ['start_tailscalestatus','start_tailscalepause']);
    assert.equal(fields['ts-status'].textContent, 'Paused');
    await minute();
    assert.equal(actions.length, 6);
    data.state = 'NeedsLogin';
    await minute();
    assert(fast);
    ctx.document.hidden = true;
    await visibility();
    assert(!fast && !minute);
}
async function testRefresh() {
    const {ctx, fields, data, box} = await reload(null);
    Object.assign(data, {state:'Running', online:true, warnings:[], acceptRoutes:false, time:Date.now()/1000-60});
    await ctx.refreshTailscaleStatus();
    assert(fields['ts-change-storage'].hidden);
    for (const bits of ['', '32', '64']) {
        await ctx.refreshTailscaleStatus({...data, version:'1.106.6', bits});
        assert.equal(fields['ts-version'].textContent, bits ? `1.106.6 ${bits}-bit` : '1.106.6');
    }
    box().checked = true;
    box().onchange();
    let reads = 0;
    const actions = [];
    ctx.URLSearchParams = URLSearchParams;
    ctx.setTimeout = fn => fn();
    ctx.fetch = async (path, options) => {
        if (path === '/applyapp.cgi') {
            const action = options.body.get('rc_service');
            actions.push(action);
            return {json:async () => ({run_service:action})};
        }
        // The previous snapshot on the router is newer than the one shown.
        ++reads;
        if (reads > 3) throw Error('Unexpected poll');
        return {json:async () => ({...data,time:data.time+(reads < 3 ? 15 : 30),warnings:['New'],migrationTarget:'usb'})};
    };
    const refresh = ctx.refreshNow();
    assert(fields['ts-refresh'].disabled);
    await ctx.refreshNow();
    await refresh;
    assert.deepEqual(actions, ['start_tailscalestatus']);
    assert.equal(reads, 3);
    assert.equal(fields['ts-details'].textContent, 'New');
    assert(!fields['ts-change-storage'].hidden);
    assert.equal(fields['ts-change-storage'].textContent, 'Change to USB storage');
    assert.equal(fields['ts-migrate-title'].textContent, 'Move Tailscale to USB');
    assert.match(fields['ts-migrate-drive'].textContent, /connected permanently/);
    await ctx.refreshTailscaleStatus({...data,migrationTarget:'flash'});
    assert(!fields['ts-change-storage'].hidden);
    assert.equal(fields['ts-change-storage'].textContent, 'Change to flash storage');
    assert.equal(fields['ts-migrate-title'].textContent, 'Move Tailscale to internal flash');
    assert.match(fields['ts-migrate-drive'].textContent, /until .*succeeded/);
    await ctx.refreshTailscaleStatus({...data,migrationTarget:''});
    assert(fields['ts-change-storage'].hidden);
    assert(box().checked && !fields['ts-apply'].disabled);
    const time = fields['ts-time'].textContent;
    ctx.fetch = async () => { throw Error('Offline'); };
    await ctx.refreshNow();
    assert(!fields['ts-refresh'].disabled);
    assert.match(fields['ts-refresh-note'].textContent, /failed/);
    assert.equal(fields['ts-time'].textContent, time);
}
async function testRestart() {
    const {ctx, fields, data} = await reload(null);
    Object.assign(data, {ip6State:'inactive', online:true});
    const button = fields['ts-restart'];
    for (const state of ['Stopped', 'NeedsLogin', 'Starting', 'Running']) {
        await ctx.refreshTailscaleStatus({...data, state});
        assert.equal(button.hidden, state !== 'Running');
    }
    assert.equal(fields['ts-ip6'].className, 'warning');
    const actions = [];
    let polls = 0;
    const ip6 = fields['ts-ip6'];
    ctx.URLSearchParams = URLSearchParams;
    ctx.setTimeout = fn => fn();
    ctx.fetch = async (path, options) => {
        if (path === '/applyapp.cgi') {
            const action = options.body.get('rc_service');
            actions.push(action);
            return {json:async () => ({run_service:action})};
        }
        if (++polls === 1) throw Error('Snapshot removed during restart');
        if (polls === 2) return {json:async () => ({...data,state:'Running'})};
        return {json:async () => ({...data,state:'Running',ip6State:'active',ip6:'fd7a:115c:a1e0::1'})};
    };
    ctx.window.confirm = () => false;
    await ctx.changeConnection('restart');
    assert.deepEqual(actions, []);
    ctx.window.confirm = () => true;
    const pending = ctx.changeConnection('restart');
    assert(button.hidden && button.disabled && fields['ts-pause'].disabled);
    assert.equal(ip6.textContent, 'Restarting Tailscale…');
    assert.equal(fields['ts-join-note'].textContent, '');
    await ctx.refreshTailscaleStatus({...data, state:'Running'});
    assert(button.hidden);
    assert.equal(ip6.textContent, 'Restarting Tailscale…');
    await pending;
    assert.deepEqual(actions, ['start_tailscalerestart']);
    assert.equal(polls, 3);
    assert(button.hidden && !button.disabled && !fields['ts-pause'].disabled);
    assert.equal(ip6.textContent, 'fd7a:115c:a1e0::1');
    await ctx.refreshTailscaleStatus({...data,state:'Running'});
    ctx.fetch = async () => { throw Error('Disconnected'); };
    await ctx.changeConnection('restart');
    assert.match(ip6.textContent, /not confirmed/);
    assert(button.hidden && !fields['ts-pause'].disabled);
    await ctx.refreshTailscaleStatus({...data,state:'Running'});
    assert(!button.hidden && ip6.textContent === 'Assigned but not active');
}
async function testRouting() {
    const {ctx, fields, data, box} = await reload(null);
    Object.assign(data, {state:'Running', online:true, canPause:true, warnings:[], acceptRoutes:false});
    await ctx.refreshTailscaleStatus();
    const pause = fields['ts-pause'], accept = fields['ts-accept'], apply = fields['ts-apply'];
    const actions = [], fetch = ctx.fetch;
    ctx.URLSearchParams = URLSearchParams;
    ctx.setTimeout = (fn, ms) => { if (ms === 1000) fn(); };
    ctx.fetch = async (path, options) => {
        if (path !== '/applyapp.cgi') return fetch(path, options);
        const action = options.body.get('rc_service');
        const command = action.replace(/_r[0-9]+_/, '_');
        actions.push(command);
        switch (command) {
            case 'start_tailscalefwd_123456789abc': data.forwardingDisabled = []; break;
            case 'start_tailscalepause': data.state = 'Stopped'; break;
            case 'start_tailscaleresume': data.state = 'Running'; break;
            case 'start_tailscaleroutes_1_123456789abc_1': data.acceptRoutes = true; Object.assign(data,subnetData([lanCIDR])); break;
            case 'start_tailscaleroutes_0': data.acceptRoutes = false; break;
        }
        return {json:async () => ({run_service:action})};
    };
    assert(!pause.hidden && pause.value === 'Pause' && apply.disabled && !accept.disabled);
    ctx.window.confirm = () => false;
    await pause.onclick();
    assert.deepEqual(actions, []);
    box().checked = accept.checked = true;
    box().onchange(); accept.onchange();
    await ctx.refreshTailscaleStatus();
    assert(!apply.disabled && accept.checked && box().checked);
    await apply.onclick();
    assert(apply.disabled && accept.checked && box().checked);
    ctx.window.confirm = () => true;
    await pause.onclick();
    assert.equal(fields['ts-status'].textContent, 'Paused');
    assert(pause.value === 'Resume' && !fields['ts-unregister'].hidden);
    assert(accept.disabled && box().disabled && accept.checked && box().checked);
    await pause.onclick();
    assert(!accept.disabled && !box().disabled && accept.checked && box().checked);
    accept.checked = false; accept.onchange();
    await apply.onclick();
    assert(box().checked && !accept.checked && apply.disabled);
    assert.deepEqual(actions, ['start_tailscaleroutes_1_123456789abc_1',
        'start_tailscalepause', 'start_tailscaleresume', 'start_tailscaleroutes_0']);
    const enable = fields['ts-enable'];
    assert(enable.hidden);
    await ctx.refreshTailscaleStatus({...data, forwardingDisabled:['IPv6']});
    assert(enable.hidden);
    data.routeKey = key;
    data.forwardingDisabled = ['IPv4'];
    await ctx.refreshTailscaleStatus();
    assert(!enable.hidden);
    ctx.window.confirm = () => false;
    await enable.onclick();
    assert.equal(actions.length, 4);
    ctx.window.confirm = () => true;
    await enable.onclick();
    assert.equal(actions[4], 'start_tailscalefwd_123456789abc');
    assert(enable.hidden && box().checked && !accept.checked);
    const note = fields['ts-accept-note'];
    await ctx.refreshTailscaleStatus({...data, acceptRoutes:true, localConflicts:[lanCIDR]});
    assert.equal(note.className,'warning');
    assert(note.textContent.includes(lanCIDR) && note.textContent.includes('local access'));
    assert(apply.disabled);
    await ctx.refreshTailscaleStatus({...data, acceptRoutes:true, localConflicts:[]});
    assert.equal(note.textContent,'');
    await ctx.refreshTailscaleStatus({...data, acceptRoutes:null});
    assert(accept.disabled && apply.disabled);
    await ctx.refreshTailscaleStatus({...data, state:'NoState', online:false});
    assert(!pause.hidden && pause.value === 'Pause' && fields['ts-unregister'].hidden);
}
async function testForwarding() {
    assert.match(page, /autofocus id="ts-remove-forwarding">Remove/);
    for (const scenario of ['withdraw','keep','exit','unowned','failed','unregister','router','unknown']) {
        const {ctx, fields, data, box} = await reload(null, [lanCIDR]);
        const dialog = fields['ts-forward-dialog'] = {open:false, showModal(){ this.open = true; }, close(){ this.open = false; }};
        const actions = [], fetch = ctx.fetch;
        Object.assign(data, {state:'Running', acceptRoutes:false, external:true, networking:'Kernel',
            forwardingOwned:scenario !== 'unowned', forwardingCanDisable:!['router','unknown'].includes(scenario), forwardingDisabled:['IPv4']});
        await ctx.refreshTailscaleStatus({...data, networking:'Userspace'});
        assert(fields['ts-enable'].hidden);
        await ctx.refreshTailscaleStatus();
        assert(!fields['ts-enable'].hidden && !dialog.open);
        ctx.URLSearchParams = URLSearchParams;
        ctx.window.confirm = () => true;
        ctx.setTimeout = (fn, ms) => { if (ms === 1000) fn(); };
        ctx.fetch = async (path, options) => {
            if (path !== '/applyapp.cgi') return fetch(path, options);
            const action = options.body.get('rc_service');
            actions.push(action);
            if (action === 'start_tailscaleunforward') data.forwardingOwned = false;
            else if (scenario === 'failed') data.routeWarning = {action, failed:true};
            else {
                Object.assign(data, subnetData(scenario === 'exit' ? ['0.0.0.0/0','::/0'] : []));
                if (action === 'start_tailscalelogout') data.state = 'NeedsLogin';
            }
            return {json:async () => ({run_service:action})};
        };
        if (scenario === 'unregister') await ctx.changeConnection('logout');
        else {
            box().checked = false; box().onchange();
            await fields['ts-apply'].onclick();
        }
        assert.equal(actions.length, 1);
        assert.equal(dialog.open, ['withdraw','keep','unregister'].includes(scenario));
        if (!dialog.open) continue;
        if (scenario === 'keep') {
            dialog.close();
            await ctx.refreshTailscaleStatus();
            assert(data.forwardingOwned && !dialog.open && actions.length === 1);
        } else {
            await fields['ts-remove-forwarding'].onclick();
            assert(!dialog.open && !data.forwardingOwned);
            assert.equal(actions[1], 'start_tailscaleunforward');
        }
    }
}
async function testExternal() {
    const {ctx, fields, data, box} = await reload(null);
    Object.assign(data, {state:'Running', canPause:true, online:true, acceptRoutes:false, external:true,
        version:'1.106.6', bits:'64', storage:'TAILMON', networking:'Userspace',
        keepalive:true, tailmon:'Kernel', different:true, tailmonSubnets:[lanCIDR], tailmonAccept:false, configKey:key});
    await ctx.refreshTailscaleStatus();
    const pause = fields['ts-pause'], accept = fields['ts-accept'], apply = fields['ts-apply'];
    assert(pause.disabled && !pause.hidden && !accept.disabled && !box().disabled);
    assert.match(fields['ts-pause-note'].textContent, /Keep Alive/);
    assert.equal(fields['ts-version'].textContent, '1.106.6 64-bit · TAILMON · Userspace mode');
    assert(fields['ts-storage-row'].hidden);
    assert.equal(fields['ts-mode-note'].textContent, 'Restart (R) through TAILMON will switch to Kernel');
    assert.match(fields['ts-tailmon'].textContent, /different saved advertisements/);
    assert.equal(fields['ts-tailmon-accept'].textContent, '');
    assert(!apply.disabled);
    assert(fields['ts-update-info'].hidden && fields['ts-change-storage'].hidden && fields['ts-restart'].hidden);
    const dialog = fields['ts-userspace-dialog'] = {showModal(){ this.open = true; },close(){ this.open = false; }};
    const fetch = ctx.fetch, actions = [];
    ctx.URLSearchParams = URLSearchParams;
    ctx.setTimeout = fn => fn();
    ctx.fetch = async (path, options) => {
        if (path !== '/applyapp.cgi') return fetch(path,options);
        const action = options.body.get('rc_service');
        actions.push(action.replace(/_r[0-9]+_/, '_'));
        data.acceptRoutes = true;
        data.different = false;
        data.tailmonSubnets = [];
        data.tailmonAccept = true;
        return {json:async () => ({run_service:action})};
    };
    await pause.onclick();
    accept.checked = true; accept.onchange();
    await apply.onclick();
    assert(dialog.open && !actions.length);
    ctx.cancelRouteChange(dialog);
    assert(!dialog.open && !accept.checked && !apply.disabled && !actions.length);
    box().checked = true; box().onchange();
    accept.checked = true; accept.onchange();
    await apply.onclick();
    ctx.cancelRouteChange(dialog);
    assert(!accept.checked && box().checked && !apply.disabled);
    box().checked = false; box().onchange();
    accept.checked = true; accept.onchange();
    await apply.onclick();
    await fields['ts-accept-anyway'].onclick();
    assert(!dialog.open && pause.disabled && !accept.disabled && apply.disabled);
    assert.deepEqual(actions, ['start_tailscaleroutes_t' + key + '_1']);
    assert.match(fields['ts-accept-note'].textContent, /Userspace/);
    data.state = 'Stopped';
    data.different = true;
    data.networking = 'Kernel';
    await ctx.refreshTailscaleStatus();
    assert.equal(fields['ts-version'].textContent, '1.106.6 64-bit · TAILMON · Kernel mode');
    assert.equal(fields['ts-mode-note'].textContent, '');
    assert(apply.disabled && !fields['ts-tailmon'].textContent.includes('Apply'));
    await ctx.refreshTailscaleStatus({...data, tailmon:'Userspace'});
    assert.equal(fields['ts-mode-note'].textContent, 'Restart (R) through TAILMON will switch to Userspace');
    assert(!pause.disabled && pause.value === 'Resume');
    for (const tailmon of ['Custom','Unknown']) {
        Object.assign(data, {state:'Running', tailmon});
        await ctx.refreshTailscaleStatus();
        assert(accept.disabled && box().disabled && apply.disabled);
    }
}
// When only TAILMON is behind, the old snapshot already matches every
// checkbox. Wait for the saved settings too, without an Accept warning.
async function testTailmonApply() {
    for (const enabled of [false,true]) {
        const {ctx, fields, data} = await reload(null);
        Object.assign(data, {state:'Running', external:true, networking:'Userspace', tailmon:'Userspace',
            ...subnetData([], ''), acceptRoutes:enabled, different:true, tailmonAccept:!enabled, tailmonSubnets:[], configKey:key});
        const warning = `TAILMON has Accept routes ${enabled ? 'disabled' : 'enabled'}. Apply will save the setting shown here in TAILMON.`;
        await ctx.refreshTailscaleStatus({...data, tailmonSubnets:[lanCIDR]});
        assert.match(fields['ts-tailmon'].textContent, /different saved advertisements/);
        assert.equal(fields['ts-tailmon-accept'].textContent, warning);
        await ctx.refreshTailscaleStatus();
        assert.equal(fields['ts-tailmon'].textContent, '');
        assert.equal(fields['ts-tailmon-accept'].textContent, warning);
        if (enabled) assert.match(fields['ts-accept-note'].textContent, /Userspace/);
        const apply = fields['ts-apply'], accept = fields['ts-accept'];
        assert(!apply.disabled && !accept.disabled && accept.checked === enabled);
        accept.checked = !enabled; accept.onchange();
        assert.equal(fields['ts-tailmon-accept'].textContent, '');
        assert(!apply.disabled); // Still a change to local tailscale.
        accept.checked = enabled; accept.onchange();
        assert.equal(fields['ts-tailmon-accept'].textContent, warning);
        assert(!apply.disabled);
        let polls = 0, action;
        ctx.URLSearchParams = URLSearchParams;
        ctx.setTimeout = (fn, ms) => { if (ms === 1000) fn(); };
        ctx.fetch = async (path, options) => {
            if (path === '/applyapp.cgi') {
                action = options.body.get('rc_service');
                return {json:async () => ({run_service:action})};
            }
            ++polls;
            return {json:async () => polls === 1 ? data : {...data, different:false, tailmonAccept:enabled, configKey:'abcdef123456'}};
        };
        await apply.onclick();
        assert.match(action, /^start_tailscaleroutes_r[0-9]+_t123456789abc_k$/);
        assert.equal(polls, 2);
        assert(apply.disabled && accept.checked === enabled);
        assert.equal(fields['ts-tailmon'].textContent, '');
        assert.equal(fields['ts-tailmon-accept'].textContent, '');
        for (const state of ['Stopped','NeedsLogin','Unavailable']) {
            await ctx.refreshTailscaleStatus({...data,state});
            assert(apply.disabled && !fields['ts-tailmon'].textContent.includes('Apply'));
            assert.equal(fields['ts-tailmon-accept'].textContent, '');
        }
    }
}
async function testTailmonSelection() {
    const {ctx, fields, data, box} = await reload(null);
    const other = '192.168.60.0/24';
    Object.assign(data, {state:'Running', external:true, networking:'Kernel', tailmon:'Kernel',
        acceptRoutes:false, tailmonAccept:false, tailmonSubnets:[lanCIDR,other], configKey:key, different:true});
    const note = fields['ts-tailmon'], apply = fields['ts-apply'];
    await ctx.refreshTailscaleStatus();
    const warning = `TAILMON has different saved advertisements (${lanCIDR}, ${other}). `;
    assert.equal(note.textContent, warning + 'Apply will clear all saved subnet advertisements in TAILMON.');
    box().checked = true; box().onchange();
    // The second saved subnet would still be lost.
    assert.equal(note.textContent, warning + 'Apply will save the subnets selected here in TAILMON.');
    data.tailmonSubnets = [lanCIDR];
    await ctx.refreshTailscaleStatus();
    assert(box().checked && !apply.disabled && !note.textContent);
    box().checked = false; box().onchange();
    assert.equal(note.textContent, `TAILMON has different saved advertisements (${lanCIDR}). Apply will clear all saved subnet advertisements in TAILMON.`);
    assert(!apply.disabled);
    data.tailmonSubnets = [];
    data.different = false;
    await ctx.refreshTailscaleStatus();
    assert(apply.disabled && !note.textContent);
    // An explicit change alone needs no TAILMON warning in either row.
    const accept = fields['ts-accept'];
    accept.checked = true; accept.onchange();
    assert(!apply.disabled && !note.textContent);
    assert.equal(fields['ts-tailmon-accept'].textContent, '');
    accept.checked = false; accept.onchange();
    assert(apply.disabled && !note.textContent && !fields['ts-tailmon-accept'].textContent);
    box().checked = true; box().onchange();
    assert(!note.textContent && !apply.disabled);
    box().checked = false; box().onchange();
    assert(apply.disabled && !note.textContent);
    // Untick one of two advertised subnets. An unrelated mismatch on the
    // other subnet must still be visible, including after a refresh.
    Object.assign(data, {routes:[lanCIDR,other], tailmonSubnets:[lanCIDR,other],
        acceptRoutes:true, tailmonAccept:true, choices:[{kind:'LAN',cidr:lanCIDR,selected:true},
            {kind:'',cidr:other,selected:true}]});
    await ctx.refreshTailscaleStatus();
    box(1).checked = false; box(1).onchange();
    accept.checked = false; accept.onchange();
    assert(!apply.disabled && !note.textContent && !fields['ts-tailmon-accept'].textContent);
    data.tailmonSubnets = [other];
    data.different = true;
    await ctx.refreshTailscaleStatus();
    assert(!box(1).checked && !accept.checked && !apply.disabled);
    assert(note.textContent.includes(`(${other})`) && !fields['ts-tailmon-accept'].textContent);
    box().checked = false; box().onchange();
    assert(!apply.disabled && !note.textContent);
    box().checked = true; box().onchange();
    assert(note.textContent.includes(`(${other})`));
}
async function testTailmonRefresh() {
    const {ctx, fields, data, box} = await reload(null);
    Object.assign(data, {state:'Running', external:true, tailmon:'Kernel', configKey:key,
        acceptRoutes:false, tailmonAccept:false, tailmonSubnets:[]});
    await ctx.refreshTailscaleStatus();
    const accept = fields['ts-accept'], sub = fields['ts-tailmon'], peer = fields['ts-tailmon-accept'];
    ctx.URLSearchParams = URLSearchParams;
    ctx.setTimeout = fn => fn();
    ctx.fetch = async (path, options) => {
        if (path !== '/applyapp.cgi') return {json:async () => ({...data})};
        const action = options.body.get('rc_service');
        assert.equal(action, 'start_tailscalestatus');
        data.time++;
        return {json:async () => ({run_service:action})};
    };
    box().checked = true; box().onchange();
    accept.checked = true; accept.onchange();
    await ctx.refreshNow();
    assert(!sub.textContent && !peer.textContent); // Unchanged refresh keeps explicit edits quiet.
    data.tailmonSubnets = [lanCIDR];
    await ctx.refreshNow();
    assert(!sub.textContent && !peer.textContent);
    data.tailmonSubnets = [];
    await ctx.refreshNow();
    assert(box().checked && accept.checked && !fields['ts-apply'].disabled);
    assert.match(sub.textContent, /different saved advertisements/);
    assert(!peer.textContent); // The acceptance edit is still explicit.
    await ctx.refreshNow();
    assert(sub.textContent && !peer.textContent);
    box().checked = false; box().onchange();
    box().checked = true; box().onchange();
    assert(!sub.textContent && !peer.textContent); // Fresh choice against the updated settings.
}
async function testSubnetChoices() {
    const {ctx, fields, data, box} = await reload(null);
    const wan = '10.0.0.0/8', old = 'fd00::/64';
    const apply = fields['ts-apply'];
    Object.assign(data, {state:'Running', acceptRoutes:true, routes:[wan,old,'0.0.0.0/0','::/0']});
    data.routeKey = key;
    data.forwardingDisabled = ['IPv4'];
    data.choices.push({kind:'WAN',cidr:wan,selected:true},{kind:'',cidr:old,selected:true});
    await ctx.refreshTailscaleStatus();
    assert(!fields['ts-enable'].hidden);
    assert(!box().checked && box(1).checked && box(2).checked && apply.disabled);
    assert.match(fields['ts-subnets'].children[2].children[2].textContent, /Not detected/);
    box(2).checked = false;
    box(2).onchange();
    await ctx.refreshTailscaleStatus();
    assert(!apply.disabled && !box(2).checked);
    ctx.URLSearchParams = URLSearchParams;
    ctx.setTimeout = fn => fn();
    const fetch = ctx.fetch, actions = [];
    ctx.fetch = async (path, options) => {
        if (path !== '/applyapp.cgi') return fetch(path,options);
        const action = options.body.get('rc_service');
        actions.push(action.replace(/_r[0-9]+_/, '_'));
        data.choices.pop();
        data.routes = data.routes.filter(route => route !== old);
        return {json:async () => ({run_service:action})};
    };
    await apply.onclick();
    assert.deepEqual(actions,['start_tailscaleroutes_k_123456789abc_010']);
    assert.equal(fields['ts-subnets'].children.length,2);
    assert(apply.disabled && box(1).checked);
    box().checked = true;
    box().onchange();
    data.choices[0].cidr = '192.168.50.0/24';
    await ctx.refreshTailscaleStatus();
    assert(!box().checked && apply.disabled);
}
async function testRouteWarning(withdraw,device = 'mac',failure = '') {
    const {ctx, fields, data, box} = await reload(null,withdraw ? [lanCIDR] : []);
    const ip = '100.64.12.34';
    Object.assign(data,{state:'Running',acceptRoutes:withdraw,ip});
    const dialog = fields['ts-route-dialog'] = {showModal() { this.open = true; }, close() { this.open = false; }};
    await ctx.refreshTailscaleStatus();
    const input = withdraw ? box() : fields['ts-accept'];
    input.checked = !withdraw;
    input.onchange();
    const actions = [], fetch = ctx.fetch;
    ctx.URLSearchParams = URLSearchParams;
    const deadlines = [];
    ctx.AbortSignal = {timeout(ms) { deadlines.push(ms); return AbortSignal.timeout(ms); }};
    ctx.setTimeout = fn => fn();
    ctx.fetch = async (path, options) => {
        if (path !== '/applyapp.cgi') return fetch(path,options);
        const action = options.body.get('rc_service');
        actions.push(action);
        if (action.includes('_y' + key + '_')) {
            if (failure === 'disconnect') throw Error('Disconnected');
            if (failure === 'timeout') return {json:async () => ({run_service:action})};
            Object.assign(data,subnetData([]),{routeWarning:null,acceptRoutes:true});
        } else {
            data.routeWarning = {action,key,conflicts:[{cidr:lanCIDR,device,withdraw}]};
        }
        return {json:async () => ({run_service:action})};
    };
    const apply = fields['ts-apply'];
    await apply.onclick();
    assert(dialog.open && !apply.disabled && !input.disabled);
    const text = p => p.children.map(item => item.textContent ?? item).join('');
    assert(!fields['ts-recovery']);
    assert.equal(fields['ts-possible'].hidden,!!device);
    assert.equal(fields['ts-known'].hidden,!device);
    assert.equal(fields['ts-conflicts'].textContent,withdraw ? 'Withdraw ' + lanCIDR + (device ? ' · also advertised by mac' : '') :
        'Accept ' + lanCIDR + ' · primary router: mac');
    ctx.cancelRouteChange(dialog);
    assert.equal(actions.length,1);
    assert.equal(fields['ts-accept'].checked,withdraw);
    assert.equal(apply.disabled,!withdraw);
    assert(!input.checked);
    if (!withdraw) { input.checked = true; input.onchange(); }
    await apply.onclick();
    await fields['ts-override'].onclick();
    assert(!dialog.open);
    const note = fields['ts-apply-note'];
    if (failure) {
        assert(!apply.disabled);
        assert.equal(note.textContent,'Change not confirmed.');
        const advice = text(note.children[0]);
        assert(advice.includes('Tailscale IP ' + ip) && advice.includes('Tailscale Admin'));
    } else {
        assert(apply.disabled);
        assert.equal(note.textContent,'');
    }
    assert.deepEqual(deadlines,[8000,8000,8000]);
    assert.equal(actions.length,3);
    assert.equal(actions[2].replace(/^start_tailscaleroutes_r[0-9]+_/,''),'y' + key + '_' + (withdraw ? 'k_' + key + '_0' : '1'));
}
async function testControls() {
    const {ctx, fields, data, box} = await reload(null);
    Object.assign(data, {state:'Running', online:true, acceptRoutes:false, warnings:['First', 'Second']});
    await ctx.refreshTailscaleStatus();
    assert(fields['ts-health-empty'].hidden && !fields['ts-health-list'].hidden);
    assert.equal(fields['ts-warnings'].textContent, '2 active');
    assert.equal(fields['ts-details'].textContent, data.warnings.join('\n'));
    const apply = fields['ts-apply'], note = fields['ts-route-note'];
    for (const [advertised, allowed] of [[true,false], [true,null], [true,true], [false,false]]) {
        ctx.configureSubnets({...data, ...subnetData(advertised ? [lanCIDR] : []), unapproved:allowed === null ? null : (allowed ? [] : [lanCIDR])});
        assert.equal(box().checked, advertised);
        assert.equal(note.className === 'warning', advertised && allowed === false);
        assert.equal(Boolean(note.textContent), advertised && allowed !== true);
        assert(apply.disabled);
        box().checked = !advertised;
        box().onchange();
        assert(!apply.disabled);
        box().checked = advertised;
        box().onchange();
        assert(apply.disabled);
    }
    const actions = [], fetch = ctx.fetch;
    ctx.URLSearchParams = URLSearchParams;
    ctx.setTimeout = (fn, ms) => { if (ms === 1000) fn(); };
    ctx.fetch = async (path, options) => {
        if (path !== '/applyapp.cgi') return fetch(path, options);
        const action = options.body.get('rc_service');
        actions.push(action);
        Object.assign(data, {state:'NeedsLogin', online:false, warnings:[]});
        return {json:async () => ({run_service:action})};
    };
    ctx.window.confirm = () => false;
    await ctx.changeConnection('logout');
    assert.deepEqual(actions, []);
    assert(!fields['ts-unregister'].hidden && !box().disabled);
    ctx.window.confirm = () => true;
    await ctx.changeConnection('logout');
    assert.deepEqual(actions, ['start_tailscalelogout']);
    assert(box().disabled);
    assert(!fields['ts-health-empty'].hidden && fields['ts-health-list'].hidden);
    assert.equal(fields['ts-health-empty'].textContent, 'None');
    assert.equal(fields['ts-details'].textContent, '');
    assert(fields['ts-unregister'].hidden && !fields['ts-register'].hidden);
    data.state = 'Unavailable';
    await ctx.refreshTailscaleStatus();
    assert.equal(fields['ts-health-empty'].textContent, '—');
    data.state = 'Running';
    data.warnings = ['New warning'];
    await ctx.refreshTailscaleStatus();
    assert.equal(fields['ts-warnings'].title, 'New warning');
    data.time -= 300;
    await ctx.refreshTailscaleStatus();
    assert(!fields['ts-health-empty'].hidden && fields['ts-health-list'].hidden);
    assert.equal(fields['ts-health-empty'].textContent, '—');
}
(async () => {
    await testControls();
    await testRestart();
    await testRouting();
    await testForwarding();
    await testExternal();
    await testTailmonApply();
    await testTailmonSelection();
    await testTailmonRefresh();
    await testSubnetChoices();
    await testRouteWarning(true);
    await testRouteWarning(true,null);
    await testRouteWarning(false);
    await testRouteWarning(true,null,'timeout');
    await testRouteWarning(false,'mac','disconnect');
    await testPageLoad();
    await testTailmonRegistration();
    await testVisiblePage();
    await testRefresh();
    const until = Date.now()/1000 + 45;
    const restored = await reload({url,until});
    assert.equal(restored.fields['ts-register'].value, 'Continue registration');
    assert(restored.expire.ms > 0 && restored.expire.ms <= 45000);
    await restored.ctx.registerDevice();
    assert.deepEqual(restored.opened, [[url, '_blank', 'noopener,noreferrer']]);
    assert.deepEqual(restored.calls, ['/user/tailscale-merlin.asp', '/user/tailscale-register.asp']);
    restored.expire.fn();
    assert.equal(restored.fields['ts-register'].value, 'Register');
    const completed = await reload({url,until});
    completed.data.state = 'Running';
    await completed.ctx.refreshTailscaleStatus();
    assert(completed.fields['ts-register'].hidden);
    assert.equal(completed.fields['ts-join-note'].textContent, '');
    assert.equal(completed.fields['ts-checked'].textContent, 'n/a');
    assert.equal(completed.fields['ts-updated'].textContent, 'n/a');
    completed.data.storage = 'Internal flash · 9.0 MiB free of 47.0 MiB';
    completed.data.storageWarning = 'Low space';
    await completed.ctx.refreshTailscaleStatus();
    assert(!completed.fields['ts-storage-row'].hidden);
    assert.equal(completed.fields['ts-storage'].textContent, completed.data.storage);
    assert.equal(completed.fields['ts-storage-note'].textContent, ' · Low space');
    completed.data.storageWarning = null;
    completed.data.lastChecked = 1798516800;
    completed.data.lastUpdated = 1798503929;
    await completed.ctx.refreshTailscaleStatus();
    assert.equal(completed.fields['ts-storage-note'].textContent, '');
    assert.match(completed.fields['ts-checked'].textContent, /Dec 2026/);
    assert.match(completed.fields['ts-updated'].textContent, /Dec 2026/);
    assert.notEqual(completed.fields['ts-checked'].textContent, completed.fields['ts-updated'].textContent);
    assert.equal(completed.fields['ts-ip6'].textContent, '—');
    completed.data.ip6 = 'fd7a:115c:a1e0::1';
    for (const [state, text] of [['active', completed.data.ip6], ['inactive', 'Assigned but not active'],
        ['routerDisabled', 'IPv6 disabled on router'],
        ['disabled', 'IPv6 disabled on Tailscale interface'], ['unknown', 'Status unavailable']]) {
        completed.data.ip6State = state;
        await completed.ctx.refreshTailscaleStatus();
        assert.equal(completed.fields['ts-ip6'].textContent, text);
        assert.equal(completed.fields['ts-restart'].hidden, state !== 'inactive');
    }
    completed.data.mediaBridge = true;
    completed.data.ip6State = 'routerDisabled';
    await completed.ctx.refreshTailscaleStatus();
    assert.equal(completed.fields['ts-ip6'].textContent, 'IPv6 disabled on router in Media Bridge mode');
    completed.data.ip6State = 'disabled';
    await completed.ctx.refreshTailscaleStatus();
    assert.equal(completed.fields['ts-ip6'].textContent, 'IPv6 disabled on Tailscale interface');
    for (const login of [null, {url,until:0}, {url:'https://login.tailscale.com.invalid/a/b',until}, {error:'login'}]) {
        const fresh = await reload(login);
        assert.equal(fresh.fields['ts-register'].value, 'Register');
    }
    const changed = await reload({url,until}, ['192.168.1.0/24']);
    assert.equal(changed.fields['ts-register'].value, 'Register');
    const kept = await reload({url,until,routeKey:key}, ['192.168.1.0/24']);
    assert.equal(kept.fields['ts-register'].value, 'Continue registration');
    await kept.ctx.registerDevice();
    assert.equal(kept.calls.length, 2);
    assert.deepEqual(kept.opened, [[url, '_blank', 'noopener,noreferrer']]);
    kept.data.routeKey = 'changed';
    await kept.ctx.refreshTailscaleStatus();
    assert.equal(kept.fields['ts-register'].value, 'Register');
    await test([]);
    const lan = '192.168.1.0/24';
    for (const choice of ['keep', 'clear', 'changed-lan', 'stale', false]) {
        await test([lan], choice, null, false, lan, true);
    }
    await test([lan], false, null, false, '');
    await test(['0.0.0.0/0'], false, null, false, '0.0.0.0/0');
    await test(['::/0'], false);
    await test([lan, '10.0.0.0/8'], false);
    await test(['192.168.1.0/24','::/0','0.0.0.0/0'], 'keep');
    await test(['192.168.1.0/25'], false);
    await test(['192.168.1.0/24', '::/0'], true);
    await test([], false, 'login');
    await test([], false, 'login', false, lan, false, true);
    await test([], false, 'stall');
    await test([], false, null, true);
})();
