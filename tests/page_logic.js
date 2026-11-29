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
        alerts, els, intervals: [], status: null, shown: 0, hidden: 0, reloads: 0,
        document: {
            getElementById: el,
            querySelectorAll: () => [],
            form: {action_script: {value: ''}, submit() { ctx.submitted = ctx.document.form.action_script.value; }},
        },
        // popup.js: showLoading is a property of window, hideLoading a global
        window: {showLoading() { ctx.shown++; }},
        hideLoading() { ctx.hidden++; },
        alert: (m) => alerts.push(m), confirm: () => true,
        setInterval: (f) => ctx.intervals.push(f), clearInterval(id) { ctx.intervals[id - 1] = null; },
        setTimeout() {},
        // answers every status request with ctx.status
        XMLHttpRequest: function () {
            this.open = () => {};
            this.send = () => { this.status = 200; this.responseText = JSON.stringify(ctx.status); this.onload(); };
        },
        btoa: (s) => Buffer.from(s, 'binary').toString('base64'),
        atob: (s) => Buffer.from(s, 'base64').toString('binary'),
        unescape, escape, encodeURIComponent, decodeURIComponent, JSON, Date, Math, parseInt, String,
        location: {reload() { ctx.reloads++; }},
    };
    const fn = new Function(...Object.keys(ctx), js +
        '\nreturn {parseConfig, saveSettings, loadSettings, cmpVersion, normBool, awgAction, lastLogLine, dohPresetChanged, dotPresetChanged, listOpts, openListModal, closeListModal, importVpnLink, renderConns, openConnsModal, addSection, deleteSection, userSections: () => userSections, addTunnel, openTunnelModal, applyTunnelModal, deleteTunnel, renameTunnel, tunnelMeta: () => tunnelMeta, extraTunnels: () => extraTunnels, updateTunnelStatus, updateDohStatus, updateStatusUI, custom_settings: (custom_settings = arguments[arguments.length - 1], custom_settings), get cs(){ return custom_settings; }};');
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

// --- progress: the stock popup, driven by runOp, closed by the operation's own end
{
    const key = Buffer.alloc(32, 7).toString('base64');
    const {api, ctx, el} = makeEnv({});
    el('awg_privatekey').value = key;
    el('awg_peer_pubkey').value = key;
    el('awg_peer_endpoint').value = 'vpn.example.com:51820';
    api.saveSettings();
    assert.strictEqual(ctx.shown, 1);
    ctx.window.showLoading(15, 'waiting');      // what start_apply.htm calls after the save
    assert.strictEqual(ctx.shown, 1);           // ...is dropped: no 15 s countdown stuck on "Done"
    assert.strictEqual(el('proceeding_main_txt').textContent, 'Сохранение настроек');
    const tok = ctx.submitted.replace('start_awgsaveconf_', '');
    const poll = ctx.intervals[ctx.intervals.length - 1];
    // a status file still holding the previous operation: keep waiting, no foreign log line
    ctx.status = {op: {id: 'old', state: 'done'}, log: 'Nov 28 20:50:31 Tunnel up'};
    poll();
    assert.strictEqual(ctx.reloads, 0);
    assert.doesNotMatch(el('proceeding_txt').innerHTML, /Tunnel up/);
    ctx.status = {op: {id: tok, state: 'running'}, log: 'Nov 28 20:50:31 old\nNov 28 20:51:02 Waiting for handshake <1>'};
    poll();
    assert.match(el('proceeding_txt').innerHTML, /Waiting for handshake &lt;1&gt;/);
    ctx.status = {op: {id: tok, state: 'done'}, log: ''};
    poll();
    assert.strictEqual(ctx.reloads, 1);         // success: reload at once, popup stays until then
    poll();                                     // a late answer after the end changes nothing
    assert.strictEqual(ctx.reloads, 1);
    assert.strictEqual(ctx.alerts.length, 0, ctx.alerts.join());
}
// --- progress: a failed start closes the popup and says so, no reload
{
    const {api, ctx} = makeEnv({});
    api.awgAction('awgstart');
    const tok = ctx.submitted.replace('start_awgstart_', '');
    ctx.status = {op: {id: tok, state: 'error'}, log: 'Nov 28 20:51:02 ERROR: no handshake'};
    ctx.intervals[0]();
    assert.strictEqual(ctx.hidden, 1);
    assert.strictEqual(ctx.reloads, 0);
    assert.match(ctx.alerts[0], /ошибкой/);
    assert.strictEqual(api.lastLogLine('Nov  2 01:02:03 a\nNov 28 20:51:02 ERROR: x\n'), 'ERROR: x');
}

// --- DoH: defaults for a fresh install, presets, save, validation, status
{
    const key = Buffer.alloc(32, 7).toString('base64');
    let {api, ctx, el} = makeEnv({});
    api.loadSettings();
    assert.strictEqual(el('awg_doh').checked, false);
    assert.strictEqual(el('awg_doh_url').value, 'https://cloudflare-dns.com/dns-query');
    assert.strictEqual(el('awg_doh_url2').value, 'https://dns.google/dns-query');
    assert.strictEqual(el('doh_preset1').value, 'https://cloudflare-dns.com/dns-query');
    el('doh_preset2').value = 'none';
    api.dohPresetChanged(2);
    assert.strictEqual(el('awg_doh_url2').value, '');
    el('awg_privatekey').value = key; el('awg_peer_pubkey').value = key;
    el('awg_peer_endpoint').value = 'vpn.example.com:51820';
    el('awg_doh').checked = true;
    el('awg_doh_url').value = 'http://plain.example/dns-query';
    api.saveSettings();
    assert.match(ctx.alerts.pop(), /https:\/\//);
    el('awg_doh_url').value = ' https://dns.example.com:8443/dns-query ';
    el('awg_doh_bootstrap').value = '9.9.9.9, 1.1.1';
    api.saveSettings();
    assert.match(ctx.alerts.pop(), /Bootstrap/);
    el('awg_doh_bootstrap').value = '9.9.9.9, 1.1.1.1';
    api.saveSettings();
    assert.strictEqual(ctx.alerts.length, 0, ctx.alerts.join());
    const saved = JSON.parse(el('amng_custom').value);
    assert.strictEqual(saved.awg_doh, '1');
    assert.strictEqual(saved.awg_doh_all, '0');           // DoH for VPN only unless asked
    assert.strictEqual(saved.awg_doh_url, 'https://dns.example.com:8443/dns-query');
    assert.strictEqual(saved.awg_doh_url2, 'none');   // explicit: an empty value may not survive httpd
    assert.strictEqual(saved.awg_doh_bootstrap, '9.9.9.9,1.1.1.1');
    // reloaded: a saved empty secondary stays empty, a custom URL shows "custom"
    ({api, el} = makeEnv(saved));
    api.loadSettings();
    assert.strictEqual(el('awg_doh_url2').value, '');
    assert.strictEqual(el('doh_preset2').value, 'none');
    assert.strictEqual(el('doh_preset1').value, 'custom');
    api.updateDohStatus({doh_state: 'active', doh_urls: 'https://dns.example.com:8443/dns-query ', dot_enabled: true});
    assert.match(el('doh_state').textContent, /^Работает: https:\/\/dns\.example\.com/);
    assert.strictEqual(el('doh_dot_warn').style.display, '');
    api.updateDohStatus({doh_state: 'fallback', dot_enabled: false});
    assert.match(el('doh_state').textContent, /обычный DNS/);
    assert.strictEqual(el('doh_dot_warn').style.display, 'none');
}

// --- DoT: protocol choice, servers, save
{
    const key = Buffer.alloc(32, 7).toString('base64');
    let {api, ctx, el} = makeEnv({});
    api.loadSettings();
    assert.strictEqual(el('awg_dns_proto').value, 'doh');
    assert.strictEqual(el('awg_dot_server').value, '1.1.1.1#cloudflare-dns.com');
    assert.strictEqual(el('awg_dot_server2').value, '8.8.8.8#dns.google');
    assert.strictEqual(el('dot_preset1').value, '1.1.1.1#cloudflare-dns.com');
    el('awg_privatekey').value = key; el('awg_peer_pubkey').value = key;
    el('awg_peer_endpoint').value = 'vpn.example.com:51820';
    el('awg_doh').checked = true;
    el('awg_doh_all').checked = true;
    el('awg_dns_proto').value = 'dot';
    el('awg_dot_server').value = 'https://dns.google/dns-query';      // a DoH URL is not a DoT server
    api.saveSettings();
    assert.match(ctx.alerts.pop(), /DoT-сервер/);
    el('awg_dot_server').value = 'dns.example.net';
    el('dot_preset2').value = 'none';
    api.dotPresetChanged(2);
    api.saveSettings();
    assert.strictEqual(ctx.alerts.length, 0, ctx.alerts.join());
    const saved = JSON.parse(el('amng_custom').value);
    assert.strictEqual(saved.awg_dns_proto, 'dot');
    assert.strictEqual(saved.awg_doh_all, '1');
    assert.strictEqual(saved.awg_dot_server, 'dns.example.net');
    assert.strictEqual(saved.awg_dot_server2, 'none');
    ({api, el} = makeEnv(saved));
    api.loadSettings();
    assert.strictEqual(el('awg_dns_proto').value, 'dot');
    assert.strictEqual(el('dot_preset1').value, 'custom');
    assert.strictEqual(el('awg_dot_server2').value, '');
    assert.strictEqual(el('dot_preset2').value, 'none');
    assert.strictEqual(el('awg_doh_all').checked, true);
}

// --- list modes: VPN / always direct / block, update schedule
{
    const key = Buffer.alloc(32, 7).toString('base64');
    let {api, ctx, el} = makeEnv({awg_geo_autoupdate: '1', awg_geosite_services: 'youtube',
                                  awg_direct_domains: 'bank.example.ru'});
    api.loadSettings();
    assert.strictEqual(el('geo_update_interval').value, '1d');        // pre-2.1 "daily at 4:00"
    assert.strictEqual(el('awg_geosite_services').value, 'youtube');
    assert.strictEqual(el('direct_domains').value, 'bank.example.ru');
    el('awg_privatekey').value = key; el('awg_peer_pubkey').value = key;
    el('awg_peer_endpoint').value = 'vpn.example.com:51820';
    el('block_urls').value = 'https://Example.org/Lists/Ads.TXT';
    el('direct_files').value = '/jffs/Lists/Mine.txt';
    el('block_geosite').value = 'porn';
    el('geo_update_interval').value = '3h';
    el('lists_via_vpn').checked = true;
    api.saveSettings();
    assert.strictEqual(ctx.alerts.length, 0, ctx.alerts.join());
    const saved = JSON.parse(el('amng_custom').value);
    assert.strictEqual(saved.awg_block_urls, 'https://Example.org/Lists/Ads.TXT');   // case kept
    assert.strictEqual(saved.awg_direct_files, '/jffs/Lists/Mine.txt');
    assert.strictEqual(saved.awg_block_geosite, 'porn');
    assert.strictEqual(saved.awg_direct_domains, 'bank.example.ru');
    assert.strictEqual(saved.awg_geo_update_interval, '3h');
    assert.strictEqual(saved.awg_geo_autoupdate, '1');
    assert.strictEqual(saved.awg_lists_via_vpn, '1');
    const opts = api.listOpts('urls');
    assert.strictEqual(opts.keepCase, true);
    assert.strictEqual(opts.validate('ftp://x'), 'Нужна ссылка вида https://...');
    assert.strictEqual(api.listOpts('files').validate('/jffs/a.txt'), '');
    assert.match(api.listOpts('ips').validate('1.2.3'), /IPv4/);
}

// --- list modes in dialogs: one summary line per mode
{
    const {api, el} = makeEnv({awg_geosite_services: 'youtube,telegram', awg_geoip_services: 'telegram,discord',
                               awg_geo_custom_domains: 'a.example.com,b.example.com', awg_block_urls: 'https://x.example/l.txt'});
    api.loadSettings();
    assert.strictEqual(el('list_sum_vpn').textContent, 'telegram, discord, youtube · доменов: 2');
    assert.strictEqual(el('list_sum_direct').textContent, 'пусто');
    assert.strictEqual(el('list_sum_block').textContent, 'ссылок: 1');
    api.openListModal('direct');
    assert.strictEqual(el('list_modal_direct').style.display, 'flex');
    el('direct_domains').value = 'bank.example.ru';
    api.openListModal('block');                       // only one dialog at a time
    assert.strictEqual(el('list_modal_direct').style.display, 'none');
    assert.strictEqual(el('list_sum_direct').textContent, 'доменов: 1');   // refreshed on close
    api.closeListModal();
    assert.strictEqual(el('list_modal_block').style.display, 'none');
}

// --- user sections: load, summary, add, delete, save
{
    const key = Buffer.alloc(32, 7).toString('base64');
    let {api, ctx, el} = makeEnv({awg_sections: 'c1,c3,junk', awg_sec_c1_name: 'Банки', awg_sec_c1_mode: 'direct',
                                  awg_sec_c1_domains: 'bank.example.ru,pay.example.ru',
                                  awg_sec_c3_name: 'Реклама', awg_sec_c3_mode: 'block',
                                  awg_sec_c3_urls: 'https://x.example/ads.txt'});
    api.loadSettings();
    assert.deepStrictEqual(api.userSections(), ['c1', 'c3']);
    assert.strictEqual(el('sec_c1_mode').value, 'direct');
    assert.match(el('list_rows_user').innerHTML, /Банки[\s\S]*Всегда напрямую[\s\S]*доменов: 2[\s\S]*Реклама[\s\S]*ссылок: 1/);
    api.addSection();                                     // c4: after the highest id
    assert.deepStrictEqual(api.userSections(), ['c1', 'c3', 'c4']);
    assert.strictEqual(el('list_modal_c4').style.display, 'flex');
    el('sec_c4_name').value = 'Соцсети, мои';             // separators get replaced
    el('sec_c4_mode').value = 'vpn';
    el('sec_c4_geosite').value = 'twitter,meta';
    api.deleteSection('c1');
    el('awg_privatekey').value = key; el('awg_peer_pubkey').value = key;
    el('awg_peer_endpoint').value = 'vpn.example.com:51820';
    api.saveSettings();
    assert.strictEqual(ctx.alerts.length, 0, ctx.alerts.join());
    const saved = JSON.parse(el('amng_custom').value);
    assert.strictEqual(saved.awg_sections, 'c3,c4');
    assert.strictEqual(saved.awg_sec_c4_name, 'Соцсети  мои');
    assert.strictEqual(saved.awg_sec_c4_mode, 'vpn');
    assert.strictEqual(saved.awg_sec_c4_geosite, 'twitter,meta');
    assert.strictEqual(saved.awg_sec_c3_urls, 'https://x.example/ads.txt');
    assert.strictEqual(saved.awg_sec_c1_domains, '');     // removed section cleared
    // all removed: "none", not an empty value
    ({api, ctx, el} = makeEnv(saved));
    api.loadSettings();
    api.deleteSection('c3'); api.deleteSection('c4');
    el('awg_privatekey').value = key; el('awg_peer_pubkey').value = key;
    el('awg_peer_endpoint').value = 'vpn.example.com:51820';
    api.saveSettings();
    assert.strictEqual(JSON.parse(el('amng_custom').value).awg_sections, 'none');
}

// --- per-device connection stats
{
    const {api, el} = makeEnv({});
    api.renderConns({updated: 1795940000, tunnel_addr: '10.8.1.2', devices: [
        {ip: '192.168.50.11', mac: 'AA:BB:CC:00:00:11', name: 'PS5', vpn: 0, direct: 4, vpn_bytes: 0, direct_bytes: 10, top: []},
        {ip: '192.168.50.10', mac: 'AA:BB:CC:00:00:10', name: '<iPhone>', vpn: 3, direct: 0, vpn_bytes: 10300,
         top: [{dst: '142.250.74.14', port: '443', proto: 'tcp', n: 2, bytes: 10300}]}]});
    const html = el('awg_conns').innerHTML;
    assert.ok(html.indexOf('&lt;iPhone&gt;') < html.indexOf('PS5'), 'most VPN connections first, names escaped');
    assert.match(html, /10\.1 КБ/);
    assert.match(html, /openConnsModal\('192\.168\.50\.10'\)/);
    assert.doesNotMatch(html, /openConnsModal\('192\.168\.50\.11'\)/);   // nothing through the VPN
    api.openConnsModal('192.168.50.10');
    assert.strictEqual(el('conns_modal').style.display, 'flex');
    assert.match(el('conns_modal_rows').innerHTML, /142\.250\.74\.14[\s\S]*443[\s\S]*tcp[\s\S]*>2<[\s\S]*10\.1 КБ/);
    api.renderConns({updated: 1, devices: []});
    assert.match(el('awg_conns').innerHTML, /Нет данных/);
}

// --- status badge: decided by the router (link), never by the browser clock
{
    const {api, el} = makeEnv({});
    const base = {running: true, version: '2.0.2', awg_protocol: '2.0', peers: [{handshake_ts: 1}], log: ''};
    api.updateStatusUI(Object.assign({}, base, {link: 'up'}));          // ts 1 = 1970: ignored
    assert.match(el('awg_badge').innerHTML, /Подключено/);
    assert.strictEqual(el('awg_link_hint').style.display, 'none');
    assert.match(el('awg_info').innerHTML, /Протокол конфига: AmneziaWG 2\.0/);
    api.updateStatusUI(Object.assign({}, base, {link: 'nodata'}));
    assert.match(el('awg_badge').innerHTML, /трафик не идёт/);
    assert.match(el('awg_link_hint').textContent, /S3\/S4 или H3\/H4.*AmneziaWG 2\.0/);
    api.updateStatusUI(Object.assign({}, base, {link: 'down'}));
    assert.match(el('awg_badge').innerHTML, /Нет связи с сервером/);
    assert.match(el('awg_link_hint').textContent, /AmneziaWG 2\.0/);
    api.updateStatusUI(Object.assign({}, base, {running: false, link: ''}));
    assert.match(el('awg_badge').innerHTML, /Остановлен/);
    assert.strictEqual(el('awg_link_hint').style.display, 'none');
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
// --- AmneziaVPN vpn:// shares (built like the app: Qt qCompress = 4-byte size + zlib, base64url)
// --- extra servers: shown as .conf, edited in a dialog, saved under awg_tN_*
{
    const key = (n) => Buffer.alloc(32, n).toString('base64');
    const {api, ctx, el} = makeEnv({
        awg_privatekey: key(1), awg_peer_pubkey: key(2), awg_peer_endpoint: 'main.example.com:51820',
        awg_tunnels: 't2', awg_t2_name: 'Германия', awg_t2_privatekey: key(3), awg_t2_peer_pubkey: key(4),
        awg_t2_peer_endpoint: 'de.example.com:51820', awg_t2_jc: '4', awg_t2_peer_allowedips: '0.0.0.0/0',
        awg_t2_i1_b64: Buffer.from('<b 0x01><r 8>').toString('base64'), awg_t2_backup: 't0',
        awg_default_tunnel: 't2', awg_geo_tunnel: 'gone',
    });
    api.loadSettings();
    assert.deepStrictEqual(api.extraTunnels(), ['t2']);
    assert.strictEqual(el('default_tunnel').value, 't2');
    assert.strictEqual(el('geo_tunnel').value, 't0');              // unknown server -> main
    assert.match(el('awg_tunnel_rows').innerHTML, /de\.example\.com:51820/);
    api.openTunnelModal('t2');
    const conf = el('tun_modal_conf').value;
    assert.match(conf, /^\[Interface\]\nPrivateKey = /);
    assert.match(conf, /\nJc = 4\nI1 = <b 0x01><r 8>\n/);
    assert.match(conf, /\[Peer\][\s\S]*\nEndpoint = de\.example\.com:51820\n/);
    assert.strictEqual(el('tun_modal_title').textContent, 'Сервер «Германия»');
    // status per server
    api.updateTunnelStatus({tunnels: [{id: 't2', running: true, link: 'down', via: 't0', transfer_rx: '1 KiB', transfer_tx: '2 KiB'}]});
    assert.match(el('tun_st_t2').innerHTML, /Нет связи[\s\S]*через «Основной»/);
    // a new server: the first free id, validated like the main one
    api.addTunnel();
    assert.strictEqual(el('tun_modal_title').textContent, 'Новый сервер');
    el('tun_modal_conf').value = '[Interface]\nPrivateKey = nope\n[Peer]\nPublicKey = ' + key(6) + '\nEndpoint = nl.example.com:443\n';
    api.applyTunnelModal();
    assert.match(ctx.alerts.pop(), /Неверный формат ключа/);
    assert.deepStrictEqual(api.extraTunnels(), ['t2']);
    el('tun_modal_conf').value = '[Interface]\nPrivateKey = ' + key(5) + '\nAddress = 10.9.0.2/32\nRandomTrailers = true\nI2 = <r 4>\nPostUp = x\n\n' +
        '[Peer]\nPublicKey = ' + key(6) + '\nEndpoint = nl.example.com:443\nAllowedIPs = 0.0.0.0/0, ::/0\n';
    api.applyTunnelModal();
    assert.match(ctx.alerts.pop(), /postup/);
    assert.deepStrictEqual(api.extraTunnels(), ['t2', 't1']);
    api.tunnelMeta().t0.backup = 't2';
    api.renameTunnel('t0', 'Дом; NL');
    api.deleteTunnel('t2');
    assert.strictEqual(api.tunnelMeta().t0.backup, '');           // the backup went with it
    api.saveSettings();
    const cs = api.cs;
    assert.strictEqual(cs.awg_tunnels, 't1');
    assert.strictEqual(cs.awg_tunnel_name, 'Дом  NL');
    assert.strictEqual(cs.awg_t1_name, 'Сервер 1');
    assert.strictEqual(cs.awg_t1_privatekey, key(5));
    assert.strictEqual(cs.awg_t1_peer_allowedips, '0.0.0.0/0,::/0');
    assert.strictEqual(cs.awg_t1_random_trailers, 'on');
    assert.strictEqual(Buffer.from(cs.awg_t1_i2_b64, 'base64').toString(), '<r 4>');
    assert.strictEqual(cs.awg_t1_i1_b64, '');
    assert.strictEqual(cs.awg_t2_privatekey, '');                  // removed server: keys cleared
    assert.strictEqual(cs.awg_t2_name, '');
    assert.strictEqual(cs.awg_default_tunnel, 't0');               // pointed at the removed one
    assert.match(ctx.submitted, /^start_awgsaveconf_/);
    // no extra servers: "none", not an empty value
    const e2 = makeEnv({awg_privatekey: key(1), awg_peer_pubkey: key(2), awg_peer_endpoint: 'main.example.com:51820'});
    e2.api.loadSettings();
    e2.api.saveSettings();
    assert.strictEqual(e2.api.cs.awg_tunnels, 'none');
    assert.strictEqual(e2.api.cs.awg_tunnel_name, 'Основной');
}

(async () => {
    const zlib = require('zlib');
    const key = (n) => Buffer.alloc(32, n).toString('base64');
    const lc = {config: '[Interface]\nDNS = $PRIMARY_DNS, $SECONDARY_DNS\n', hostName: 'vpn.example.com', port: 55424,
        client_ip: '10.8.1.2', client_priv_key: key(1), server_pub_key: key(2), psk_key: key(3),
        allowed_ips: ['0.0.0.0/0', '::/0'], persistent_keep_alive: '25-35', mtu: '1376',
        Jc: '4', Jmin: '10', Jmax: '50', S1: '20', S2: '30', S3: '15', S4: '12', H1: '100-200', H2: '300', H3: '400', H4: '500',
        I1: '<b 0x01><r 8>', HeaderProtectionKey: key(4), RandomTrailers: 'on'};
    const share = {format_version: 1, description: 'Мой сервер', hostName: 'vpn.example.com', dns1: '1.1.1.1', dns2: '1.0.0.1',
        defaultContainer: 'amnezia-awg2',
        containers: [{container: 'amnezia-awg2', awg: {port: '55424', protocol_version: '3.1', last_config: JSON.stringify(lc)}}]};
    const qcompress = (obj, hint) => {
        const body = Buffer.from(JSON.stringify(obj));
        const head = Buffer.alloc(4); head.writeUInt32BE(hint === undefined ? body.length : hint);
        return Buffer.concat([head, zlib.deflateSync(body)]);
    };
    const link = (buf, pad) => 'vpn://' + buf.toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(pad ? /$^/ : /=+$/, '');

    let {api, ctx, el} = makeEnv({});
    assert.strictEqual(await api.importVpnLink(link(qcompress(share))), true, ctx.alerts.join());
    assert.strictEqual(el('awg_privatekey').value, key(1));
    assert.strictEqual(el('awg_address').value, '10.8.1.2/32');
    assert.strictEqual(el('awg_dns').value, '1.1.1.1, 1.0.0.1');
    assert.strictEqual(el('awg_mtu').value, '1376');
    assert.strictEqual(el('awg_peer_pubkey').value, key(2));
    assert.strictEqual(el('awg_peer_psk').value, key(3));
    assert.strictEqual(el('awg_peer_endpoint').value, 'vpn.example.com:55424');
    assert.strictEqual(el('awg_peer_keepalive').value, '25-35');
    assert.strictEqual(el('awg_h1').value, '100-200');
    assert.strictEqual(el('awg_s4').value, '12');
    assert.strictEqual(el('awg_i1').value, '<b 0x01><r 8>');
    assert.strictEqual(el('awg_header_protection_key').value, key(4));
    assert.strictEqual(el('awg_random_trailers').value, 'on');
    // fake size hint (as in subscription keys), padding kept, and an uncompressed payload
    ({api, ctx, el} = makeEnv({}));
    assert.strictEqual(await api.importVpnLink(link(qcompress(share, 255), true)), true, ctx.alerts.join());
    assert.strictEqual(el('awg_peer_endpoint').value, 'vpn.example.com:55424');
    ({api, ctx, el} = makeEnv({}));
    assert.strictEqual(await api.importVpnLink(link(Buffer.from(JSON.stringify(share)))), true, ctx.alerts.join());
    assert.strictEqual(el('awg_privatekey').value, key(1));
    // "full access" (server admin login) and subscription keys are refused, nothing is filled in
    ({api, ctx, el} = makeEnv({}));
    assert.strictEqual(await api.importVpnLink(link(qcompress({hostName: 'h', userName: 'root', password: 'secret', port: 22, containers: []}))), false);
    assert.match(ctx.alerts.pop(), /полным доступом к серверу/);
    assert.strictEqual(el('awg_privatekey').value, '');
    assert.strictEqual(await api.importVpnLink(link(qcompress({config_version: 2, api_config: {service_type: 'amnezia-premium'}, auth_data: {api_key: 'x'}}, 255))), false);
    assert.match(ctx.alerts.pop(), /подписки[\s\S]*для настройки роутера/);
    assert.strictEqual(await api.importVpnLink('vpn://!!!not-base64'), false);
    assert.match(ctx.alerts.pop(), /Не удалось разобрать/);
})().then(() => console.log('page logic: all checks passed'), (e) => { console.error(e); process.exit(1); });
