// Functional checks of the web page's JavaScript under node with a tiny DOM stub:
// config import (2.0/3.0/3.1 + MTU), settings save/load round trip, legacy I1-I5 blob
// migration, version comparison. Run: node tests/page_logic.js
'use strict';
const fs = require('fs');
const path = require('path');
const assert = require('assert');

const html = fs.readFileSync(path.join(__dirname, '..', 'addon', 'amneziawg_page.asp'), 'utf8');
const js = html.match(/<script>\n([\s\S]*?)<\/script>/)[1].replace(/<%.*?%>/g, '{}');

function makeEnv(settings) {
    const els = {};
    const el = (id) => els[id] || (els[id] = {id, value: '', checked: false, style: {}, textContent: '', innerHTML: '', disabled: false});
    // every id the page's HTML declares
    for (const m of html.matchAll(/id="([^"]+)"/g)) el(m[1]);
    el('awg_autostart').checked = true;
    const alerts = [];
    const ctx = {
        alerts, els,
        document: {
            getElementById: el,
            querySelectorAll: () => [],
            form: {action_script: {value: ''}, submit() { ctx.submitted = ctx.document.form.action_script.value; }},
        },
        alert: (m) => alerts.push(m), confirm: () => true, setInterval: () => 1, clearInterval() {},
        setTimeout() {}, XMLHttpRequest: function () { this.open = () => {}; this.send = () => {}; },
        btoa: (s) => Buffer.from(s, 'binary').toString('base64'),
        atob: (s) => Buffer.from(s, 'base64').toString('binary'),
        unescape, escape, encodeURIComponent, decodeURIComponent, JSON, Date, Math, parseInt, String,
        location: {reload() {}},
    };
    const fn = new Function(...Object.keys(ctx), js +
        '\nreturn {parseConfig, saveSettings, loadSettings, cmpVersion, normBool, custom_settings: (custom_settings = arguments[arguments.length - 1], custom_settings), get cs(){ return custom_settings; }};');
    const api = fn(...Object.values(ctx), settings || {});
    // stubs for functions defined in Merlin's own scripts / not under test
    return {api, ctx, el};
}

// --- import a 3.1 config
{
    const {api, ctx, el} = makeEnv({});
    el('awg_jc').value = '99';             // stale value from an earlier import must be cleared
    el('awg_header_protection_key').value = 'stale';
    api.parseConfig([
        '[Interface]', 'PrivateKey = AAA=', 'Address = 10.8.1.2/32', 'MTU = 1376', 'Jc = 4',
        'H1 = 100-200', 'I1 = <b 0x01><r 8>', 'RandomTrailers = true', 'DisableCookies = 0', 'Table = off',
        '', '[Peer]', 'PublicKey = BBB=', 'Endpoint = vpn.example.com:51820', 'AllowedIPs = 0.0.0.0/0, ::/0',
    ].join('\r\n'));
    assert.strictEqual(el('awg_mtu').value, '1376');
    assert.strictEqual(el('awg_jc').value, '4');
    assert.strictEqual(el('awg_h1').value, '100-200');
    assert.strictEqual(el('awg_i1').value, '<b 0x01><r 8>');
    assert.strictEqual(el('awg_random_trailers').value, 'on');
    assert.strictEqual(el('awg_disable_cookies').value, 'off');
    assert.strictEqual(el('awg_header_protection_key').value, '');
    assert.strictEqual(el('awg_peer_endpoint').value, 'vpn.example.com:51820');
    assert.match(ctx.alerts[0], /table/);   // unknown keys are reported, not silently dropped
}

// --- save: validation, per-field base64, legacy blob retired, token in action_script
{
    const key = Buffer.alloc(32, 7).toString('base64');
    const {api, ctx, el} = makeEnv({awg_initdata: 'old'});
    el('awg_privatekey').value = key;
    el('awg_peer_pubkey').value = key;
    el('awg_peer_endpoint').value = 'bad endpoint';
    api.saveSettings();
    assert.match(ctx.alerts.pop(), /host:port/);
    el('awg_peer_endpoint').value = '[2001:db8::1]:51820';
    el('awg_jmin').value = '80'; el('awg_jmax').value = '70';
    api.saveSettings();
    assert.match(ctx.alerts.pop(), /Jmin/);
    el('awg_jmin').value = '40';
    el('awg_i2').value = 'тест <r 4>';
    el('awg_peer_allowedips').value = '0.0.0.0/0, ::/0';
    el('awg_autostart').checked = false;
    api.saveSettings();
    assert.strictEqual(ctx.alerts.length, 0, ctx.alerts.join());
    const saved = JSON.parse(el('amng_custom').value);
    assert.strictEqual(saved.awg_initdata, '');
    assert.strictEqual(saved.awg_i1_b64, '');
    assert.strictEqual(Buffer.from(saved.awg_i2_b64, 'base64').toString('utf8'), 'тест <r 4>');
    assert.strictEqual(saved.awg_peer_allowedips, '0.0.0.0/0,::/0');
    assert.strictEqual(saved.awg_autostart, '0');
    assert.match(ctx.submitted, /^start_awgsaveconf_[a-z0-9]+$/);
}

// --- load: legacy blob fills I fields; new keys win over it
{
    const blob = Buffer.from('I1 = <b 0x01>\nI3 = <c>\n').toString('base64');
    let {api, el} = makeEnv({awg_initdata: blob, awg_random_trailers: 'true', awg_autostart: '0'});
    api.loadSettings();
    assert.strictEqual(el('awg_i1').value, '<b 0x01>');
    assert.strictEqual(el('awg_i3').value, '<c>');
    assert.strictEqual(el('awg_random_trailers').value, 'on');
    assert.strictEqual(el('awg_autostart').checked, false);
    ({api, el} = makeEnv({awg_initdata: blob, awg_i2_b64: Buffer.from('<r 9>').toString('base64')}));
    api.loadSettings();
    assert.strictEqual(el('awg_i1').value, '');
    assert.strictEqual(el('awg_i2').value, '<r 9>');
}

// --- version comparison for the update button
{
    const {api} = makeEnv({});
    assert.strictEqual(api.cmpVersion('1.7.0', '1.6.0'), 1);
    assert.strictEqual(api.cmpVersion('1.6.0', '1.7.0'), -1);
    assert.strictEqual(api.cmpVersion('1.10.0', '1.9.9'), 1);
    assert.strictEqual(api.cmpVersion('1.7.0', '1.7.0'), 0);
}
console.log('page logic: all checks passed');
