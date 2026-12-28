// Exercise the actual registration UI without a browser, router or account.
const assert = require('node:assert/strict');
const vm = require('node:vm');
const page = require('node:fs').readFileSync('ui/Tailscale_Merlin.asp', 'utf8');
const script = page.split('<script>')[1].split('</script>')[0];
const url = 'https://login.tailscale.com/a/test-only';

async function test(routes, consent, error, blocked = false) {
    const fields = {modelName_top:{textContent:'RT-TEST'}, 'ts-wait':{content:{cloneNode: () => 'template'}}}, requests = [], prompts = [];
    const popup = {'router-model':{}, 'sign-in-status':{}, 'close-tab':{hidden:true}};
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
            open(...args) { opened.push(args); return blocked ? null : tab; },
            confirm(text) { prompts.push(text); return consent; }
        },
        document: {getElementById(id) { return fields[id] ??= {}; }},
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
            const request = requests[0].split('_').pop();
            return {json: async () => polls === 1 ? {request:'old',error:'prefs'} :
                error ? {request,error} : {url,until:Date.now()/1000+600}};
        }
    };
    vm.runInNewContext(script + ';savedRoutes = ' + JSON.stringify(routes), ctx);
    await ctx.registerDevice();
    assert.equal(prompts.length, routes.length ? 1 : 0);
    for (const route of routes) assert(prompts[0].includes(route));
    if (routes.length && !consent) return assert.equal(requests.length, 0);
    assert.equal(requests.length, 1);
    assert.match(requests[0], routes.length ? /^start_tailscalereg_c\d+$/ : /^start_tailscalereg_n\d+$/);
    assert.equal(polls, 2);
    assert.equal(target, error || blocked ? undefined : url);
    assert.equal(closed, false);
    if (!blocked) {
        assert.match(tab.document.title, /Asuswrt-Merlin/);
        assert.equal(tab.opener, null);
        assert.equal(popup['router-model'].textContent, 'RT-TEST');
    }
    if (error) {
        assert.equal(popup['sign-in-status'].textContent, fields['ts-join-note'].textContent);
        assert.equal(popup['sign-in-status'].className, 'failed');
        assert.equal(popup['close-tab'].hidden, false);
        popup['close-tab'].onclick();
        assert(closed);
    } else {
        assert.equal(fields['ts-register'].value, 'Continue registration');
        await ctx.registerDevice();
        await ctx.registerDevice();
        assert.equal(requests.length, 1);
        assert.equal(polls, 2);
        assert.equal(prompts.length, routes.length ? 1 : 0);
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
    const data = {state:'NeedsLogin', time:Date.now()/1000, routes, subnet:'192.168.1.0/24'};
    let expire;
    const ctx = {
        AbortSignal,
        document:{getElementById(id) { return fields[id] ??= {}; }},
        window:{open(...args) { opened.push(args); }},
        setTimeout(fn, ms) { if (ms !== 3000) expire = {fn, ms}; }, clearTimeout() { expire = null; },
        async fetch(path) {
            calls.push(path);
            return {json:async () => path === '/user/tailscale-merlin.asp' ? data : login};
        }
    };
    vm.runInNewContext(script, ctx);
    await ctx.refreshStatus();
    assert.equal(fields['ts-register'].hidden, false);
    assert.equal(calls.length, routes.length ? 1 : 2);
    assert.equal(opened.length, 0);
    return {ctx, fields, calls, opened, expire, data};
}
(async () => {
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
    await completed.ctx.refreshStatus();
    assert(completed.fields['ts-register'].hidden);
    assert.equal(completed.fields['ts-join-note'].textContent, '');
    for (const login of [null, {url,until:0}, {url:'https://login.tailscale.com.invalid/a/b',until}, {error:'login'}]) {
        const fresh = await reload(login);
        assert.equal(fresh.fields['ts-register'].value, 'Register');
    }
    const changed = await reload({url,until}, ['192.168.1.0/24']);
    assert.equal(changed.fields['ts-register'].value, 'Register');
    await test([]);
    await test(['192.168.1.0/24'], false);
    await test(['192.168.1.0/24', '::/0'], true);
    await test([], false, 'login');
    await test([], false, 'stall');
    await test([], false, null, true);
})();
