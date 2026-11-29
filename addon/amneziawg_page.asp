<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Transitional//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-transitional.dtd">
<html xmlns="http://www.w3.org/1999/xhtml">
<head>
<meta http-equiv="X-UA-Compatible" content="IE=Edge"/>
<meta http-equiv="Content-Type" content="text/html; charset=utf-8" />
<meta HTTP-EQUIV="Pragma" CONTENT="no-cache">
<meta HTTP-EQUIV="Expires" CONTENT="-1">
<link rel="shortcut icon" href="images/favicon.png">
<link rel="icon" href="images/favicon.png">
<title>AmneziaWG</title>
<link rel="stylesheet" type="text/css" href="index_style.css">
<link rel="stylesheet" type="text/css" href="form_style.css">
<script type="text/javascript" src="/js/jquery.js"></script>
<script language="JavaScript" type="text/javascript" src="/help.js"></script>
<script language="JavaScript" type="text/javascript" src="/state.js"></script>
<script language="JavaScript" type="text/javascript" src="/general.js"></script>
<script language="JavaScript" type="text/javascript" src="/popup.js"></script>
<script language="JavaScript" type="text/javascript" src="/validator.js"></script>
<script type="text/javascript" src="/js/httpApi.js"></script>
<style>
.awg-status {
    padding: 8px 16px;
    border-radius: 4px;
    font-weight: bold;
    display: inline-block;
    font-size: 13px;
    letter-spacing: 0.5px;
    text-transform: uppercase;
}
.awg-status.running {
    background: #1a6e2e;
    color: #fff;
    border: 1px solid #2a8b42;
}
.awg-status.stopped {
    background: #8b0000;
    color: #fff;
    border: 1px solid #a00;
}
.awg-status.connecting {
    background: #b8860b;
    color: #fff;
    border: 1px solid #daa520;
}

.awg-section {
    margin: 14px 0 6px 0;
    font-size: 14px;
    font-weight: bold;
    text-transform: uppercase;
    letter-spacing: 0.5px;
}

.awg-log {
    font-family: "Courier New", "Lucida Console", monospace;
    font-size: 11px;
    padding: 10px;
    height: 180px;
    overflow-y: auto;
    border: 1px solid #444;
    border-radius: 3px;
    white-space: pre-wrap;
    word-wrap: break-word;
}

.awg-btn { margin: 0 4px; }

#awg_peers_table { width: 100%; }
#awg_peers_table thead td {
    font-weight: bold;
    text-transform: uppercase;
    font-size: 11px;
    letter-spacing: 0.5px;
}
#awg_peers_table tbody td {
    padding: 6px 8px;
    font-size: 12px;
}

#awg_client_table { width: 100%; margin-top: 6px; }
#awg_client_table td { padding: 5px 8px; }
.awg-remove-btn {
    background: transparent; border: 1px solid #a00; color: #c00;
    padding: 3px 10px; border-radius: 3px; cursor: pointer; font-size: 14px;
}
.awg-remove-btn:hover { background: #a00; color: #fff; }
.awg-add-btn, .awg-import-btn {
    cursor: pointer;
    font-size: 12px;
}
.awg-ac-wrap { position:relative; display:inline-block; width:95%; }
.awg-ac-list { position:absolute; top:100%; left:0; right:0; max-height:200px; overflow-y:auto; border:1px solid #444; border-top:none; z-index:999; display:none; border-radius:0 0 4px 4px; background:#2f3a3e; }
.awg-ac-list div { padding:4px 8px; cursor:pointer; font-size:12px; }
.awg-ac-list div:hover, .awg-ac-list div.selected { background:#666; color:#fff; }
.awg-ac-list::-webkit-scrollbar { width:5px; }
.awg-ac-list::-webkit-scrollbar-thumb { background:#888; border-radius:3px; }

.awg-taglist { position:relative; width:95%; }
.awg-taglist-row { display:flex; gap:6px; }
.awg-taglist-row input[type=text] { flex:1; }
.awg-chips { margin-top:6px; min-height:20px; }
.awg-chips-empty { color:#666; font-size:11px; }
.awg-chip { display:inline-flex; align-items:center; gap:6px; background:#3a464b; border:1px solid #55666b; border-radius:12px; padding:3px 10px; margin:2px 4px 2px 0; font-size:12px; }
.awg-chip-remove { cursor:pointer; color:#e77; font-weight:bold; line-height:1; }
.awg-chip-remove:hover { color:#f00; }
.awg-taglist-error { color:#f66; font-size:11px; margin-top:4px; }
/* list mode dialogs (below the stock loading popup, z-index 9999) */
.awg-list-modal { display:none; position:fixed; top:0; left:0; right:0; bottom:0; background:rgba(0,0,0,0.55);
    z-index:9000; align-items:center; justify-content:center; }
.awg-list-box { background:#2b373b; border:1px solid #55666b; border-radius:6px; width:820px; max-width:95%;
    max-height:88vh; overflow-y:auto; box-shadow:0 4px 24px rgba(0,0,0,0.5); }
.awg-list-head { display:flex; align-items:baseline; gap:8px; padding:10px 14px; font-weight:bold; font-size:14px;
    border-bottom:1px solid #55666b; position:sticky; top:0; background:#2b373b; z-index:2; }
.awg-list-subtitle { font-weight:normal; font-size:11px; color:#888; }
.awg-list-x { margin-left:auto; cursor:pointer; font-size:22px; line-height:1; color:#ccc; }
.awg-list-x:hover { color:#fff; }
.awg-list-foot { display:flex; align-items:center; gap:12px; padding:10px 14px; font-size:11px; color:#888;
    position:sticky; bottom:0; background:#2b373b; border-top:1px solid #55666b; z-index:2; }
.awg-list-sum { color:#ccc; font-size:12px; }
</style>
<script>
var custom_settings = <% get_custom_settings(); %>;
var statusTimer = null;
var currentVersion = '';
// Mirrors GEOSITE_SERVICES / GEOIP_SERVICES in amneziawg.sh -- static, so the
// suggestions work before the first download too.
var geoSiteList = ['anime','block','cloudflare','cloudfront','digitalocean','discord','geoblock','google_ai','google_meet','google_play','hdrezka','hetzner','hodca','meta','news','ovh','porn','roblox','ru_inside','ru_outside','telegram','tiktok','twitter','ua_inside','youtube'];
var geoIpList = ['cloudflare','cloudfront','digitalocean','discord','google_meet','hetzner','meta','ovh','roblox','telegram','twitter'];

// Plain text fields stored 1:1 in custom_settings (key == element id).
var CONFIG_FIELDS = [
    'awg_privatekey', 'awg_address', 'awg_listenport', 'awg_dns', 'awg_mtu',
    'awg_peer_pubkey', 'awg_peer_psk', 'awg_peer_endpoint',
    'awg_peer_allowedips', 'awg_peer_keepalive',
    'awg_jc', 'awg_jmin', 'awg_jmax',
    'awg_s1', 'awg_s2', 'awg_s3', 'awg_s4',
    'awg_h1', 'awg_h2', 'awg_h3', 'awg_h4',
    'awg_header_protection_key', 'awg_content_padding',
    'awg_rekey_after', 'awg_rekey_timeout', 'awg_reject_after',
    'awg_keepalive_timeout', 'awg_max_handshake_attempts',
    'awg_random_trailers', 'awg_disable_cookies',
    'awg_doh_url', 'awg_doh_url2', 'awg_doh_bootstrap', 'awg_dot_server', 'awg_dot_server2'
];
// DoT server: "IP#TLS name" or a name (resolved through the bootstrap DNS)
var DOT_SERVER_RE = /^(\d{1,3}(\.\d{1,3}){3}#[A-Za-z0-9.-]+|[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+)$/;
var DOT_DEFAULT = '1.1.1.1#cloudflare-dns.com';
var DOT_DEFAULT2 = '8.8.8.8#dns.google';
var DOT_PRESETS = ['1.1.1.1#cloudflare-dns.com', '8.8.8.8#dns.google', '9.9.9.9#dns.quad9.net',
    '94.140.14.14#dns.adguard-dns.com', '94.140.14.140#unfiltered.adguard-dns.com'];
var DOH_URL_RE = /^https:\/\/[A-Za-z0-9.-]+(:\d{1,5})?(\/\S*)?$/;
var DOH_DEFAULT_URL = 'https://cloudflare-dns.com/dns-query';
var DOH_DEFAULT_URL2 = 'https://dns.google/dns-query';
// the preset <option> values of doh_preset1/2
var DOH_PRESET_URLS = ['https://cloudflare-dns.com/dns-query', 'https://dns.google/dns-query',
    'https://dns.quad9.net/dns-query', 'https://dns.adguard-dns.com/dns-query',
    'https://unfiltered.adguard-dns.com/dns-query'];
var DOH_STATES = {
    install: 'Устанавливается https-dns-proxy или stubby...',
    time: 'Ждём синхронизации времени роутера (NTP), до этого работает обычный DNS',
    starting: 'Запускается...',
    active: 'Работает',
    active_vpn: 'Работает для VPN',
    fallback: 'DoH-серверы не отвечают: временно обычный DNS провайдера, повтор каждые 2 минуты',
    error: 'Ошибка, используется обычный DNS. Подробности в журнале ниже'
};
// .conf key (lowercase) -> element id, per section
var CONF_IFACE_KEYS = {
    privatekey: 'awg_privatekey', address: 'awg_address', listenport: 'awg_listenport',
    dns: 'awg_dns', mtu: 'awg_mtu',
    jc: 'awg_jc', jmin: 'awg_jmin', jmax: 'awg_jmax',
    s1: 'awg_s1', s2: 'awg_s2', s3: 'awg_s3', s4: 'awg_s4',
    h1: 'awg_h1', h2: 'awg_h2', h3: 'awg_h3', h4: 'awg_h4',
    i1: 'awg_i1', i2: 'awg_i2', i3: 'awg_i3', i4: 'awg_i4', i5: 'awg_i5',
    headerprotectionkey: 'awg_header_protection_key', contentpaddingaddition: 'awg_content_padding',
    rekeyaftertime: 'awg_rekey_after', rekeytimeout: 'awg_rekey_timeout',
    rejectaftertime: 'awg_reject_after', keepalivetimeout: 'awg_keepalive_timeout',
    maxhandshakeattempts: 'awg_max_handshake_attempts',
    randomtrailers: 'awg_random_trailers', disablecookies: 'awg_disable_cookies'
};
var CONF_PEER_KEYS = {
    publickey: 'awg_peer_pubkey', presharedkey: 'awg_peer_psk', endpoint: 'awg_peer_endpoint',
    allowedips: 'awg_peer_allowedips', persistentkeepalive: 'awg_peer_keepalive'
};
// element id -> the key written into a .conf (extra servers are edited as .conf text)
var CONF_NAMES = {
    awg_privatekey: 'PrivateKey', awg_address: 'Address', awg_listenport: 'ListenPort', awg_dns: 'DNS', awg_mtu: 'MTU',
    awg_jc: 'Jc', awg_jmin: 'Jmin', awg_jmax: 'Jmax', awg_s1: 'S1', awg_s2: 'S2', awg_s3: 'S3', awg_s4: 'S4',
    awg_h1: 'H1', awg_h2: 'H2', awg_h3: 'H3', awg_h4: 'H4',
    awg_i1: 'I1', awg_i2: 'I2', awg_i3: 'I3', awg_i4: 'I4', awg_i5: 'I5',
    awg_header_protection_key: 'HeaderProtectionKey', awg_content_padding: 'ContentPaddingAddition',
    awg_rekey_after: 'RekeyAfterTime', awg_rekey_timeout: 'RekeyTimeout', awg_reject_after: 'RejectAfterTime',
    awg_keepalive_timeout: 'KeepaliveTimeout', awg_max_handshake_attempts: 'MaxHandshakeAttempts',
    awg_random_trailers: 'RandomTrailers', awg_disable_cookies: 'DisableCookies',
    awg_peer_pubkey: 'PublicKey', awg_peer_psk: 'PresharedKey', awg_peer_endpoint: 'Endpoint',
    awg_peer_allowedips: 'AllowedIPs', awg_peer_keepalive: 'PersistentKeepalive'
};
// Merlin drops everything after a space in some values: strip blanks here.
var NO_SPACE_FIELDS = {awg_peer_allowedips: 1, awg_address: 1, awg_dns: 1,
    awg_doh_url: 1, awg_doh_url2: 1, awg_doh_bootstrap: 1, awg_dot_server: 1, awg_dot_server2: 1};
var WG_KEY_RE = /^[A-Za-z0-9+\/]{42}[AEIMQUYcgkosw048]=$/;

function escHtml(s){
    return String(s).replace(/&/g,'&amp;').replace(/</g,'&lt;').replace(/>/g,'&gt;').replace(/"/g,'&quot;').replace(/'/g,'&#39;');
}
function setVal(id, val){
    var el = document.getElementById(id);
    if(el) el.value = val;
}
function getVal(id){
    var el = document.getElementById(id);
    return el ? el.value.trim() : '';
}
// UTF-8 safe base64 (btoa/atob alone throw on non-Latin1 text)
function b64enc(s){ return btoa(unescape(encodeURIComponent(s))); }
function b64dec(s){ return decodeURIComponent(escape(atob(s))); }
function normBool(v){
    v = String(v).trim().toLowerCase();
    if(v === '1' || v === 'on' || v === 'true' || v === 'yes') return 'on';
    if(v === '0' || v === 'off' || v === 'false' || v === 'no') return 'off';
    return '';
}
function cmpVersion(a, b){
    var x = String(a).split('.'), y = String(b).split('.');
    for(var i = 0; i < Math.max(x.length, y.length); i++){
        var d = (parseInt(x[i], 10) || 0) - (parseInt(y[i], 10) || 0);
        if(d) return d > 0 ? 1 : -1;
    }
    return 0;
}

// ---- progress: Merlin's own loading popup (popup.js) ----
// Every form submit loads start_apply.htm into hidden_frame, and after a
// settings save it calls parent.showLoading(action_wait, "waiting"): a 15 s
// countdown that then sits on "Done" until something reloads the page, however
// long the operation really takes. runOp knows when the operation ends, so it
// opens the popup itself (no countdown) and those calls are dropped.
var stockShowLoading = window.showLoading;
window.showLoading = function(){};

function setLoadingText(title, msg, detail){
    var main = document.getElementById('proceeding_main_txt');
    var sub = document.getElementById('proceeding_txt');
    if(main) main.textContent = title;
    if(sub) sub.innerHTML =
        '<div style="font-size:12px; font-weight:normal; margin-top:6px;">' + escHtml(msg || '') + '</div>' +
        (detail ? '<div style="font-size:11px; font-weight:normal; color:#FFFFCC; margin-top:4px; word-wrap:break-word;">' + escHtml(detail) + '</div>' : '');
}
// last log line without the "Nov 28 20:50:31 " prefix
function lastLogLine(log){
    var lines = String(log || '').split('\n');
    for(var i = lines.length - 1; i >= 0; i--){
        var l = lines[i].replace(/^[A-Z][a-z]{2} +\d+ [\d:]+ /, '').trim();
        if(l) return l.length > 120 ? l.slice(0, 117) + '...' : l;
    }
    return '';
}

// ---- per-device connection stats (/user/awg_conns.htm, written by the backend
// every minute while the tunnel runs and on request)
var connsData = null;
function hsize(b){
    b = +b || 0;
    if(b >= 1073741824) return (b / 1073741824).toFixed(1) + ' ГБ';
    if(b >= 1048576) return (b / 1048576).toFixed(1) + ' МБ';
    if(b >= 1024) return (b / 1024).toFixed(1) + ' КБ';
    return b + ' Б';
}
function renderConns(c){
    connsData = c;
    var tb = document.getElementById('awg_conns');
    if(!c || !c.devices || !c.devices.length){
        tb.innerHTML = '<tr><td colspan="7" style="text-align:center; color:#666;">Нет данных: статистика собирается, пока туннель запущен</td></tr>';
    } else {
        var devs = c.devices.slice().sort(function(a, b){ return (b.vpn - a.vpn) || (b.direct - a.direct); });
        tb.innerHTML = devs.map(function(d){
            return '<tr><td>' + escHtml(d.name || '—') + '</td><td>' + escHtml(d.ip) + '</td><td style="font-size:11px;">' +
                escHtml(d.mac || '—') + '</td><td>' + d.vpn + '</td><td>' + d.direct + '</td><td>' +
                (d.vpn_bytes ? hsize(d.vpn_bytes) : '—') + '</td><td style="text-align:center;">' +
                (d.top && d.top.length ? '<input type="button" class="button_gen" value="Куда" style="font-size:11px; padding:2px 8px;" onclick="openConnsModal(\'' + escHtml(d.ip) + '\');">' : '') +
                '</td></tr>';
        }).join('');
    }
    var up = document.getElementById('conns_updated');
    if(up) up.textContent = c && c.updated ? 'обновлено ' + new Date(c.updated * 1000).toLocaleTimeString() : '';
}
function fetchConns(cb){
    var xhr = new XMLHttpRequest();
    xhr.open('GET', '/user/awg_conns.htm?_=' + Date.now(), true);
    xhr.timeout = 4000;
    xhr.onload = function(){
        var c = null;
        if(xhr.status === 200){ try { c = JSON.parse(xhr.responseText); } catch(e){} }
        cb(c);
    };
    xhr.onerror = xhr.ontimeout = function(){ cb(null); };
    xhr.send();
}
// now=true: ask the router for fresh numbers (a quiet service event, no
// popup) and re-read once the file is newer than what is shown
function refreshConns(now){
    if(!now){ fetchConns(renderConns); return; }
    var since = connsData && connsData.updated || 0;
    document.form.action_script.value = 'start_awgconns_' + Date.now().toString(36);
    document.form.submit();
    var tries = 0;
    var t = setInterval(function(){
        fetchConns(function(c){
            if((c && c.updated > since) || ++tries >= 10){ clearInterval(t); if(c) renderConns(c); }
        });
    }, 1000);
}
function openConnsModal(ip){
    var d = null;
    (connsData && connsData.devices || []).forEach(function(x){ if(x.ip === ip) d = x; });
    if(!d) return;
    document.getElementById('conns_modal_title').textContent = 'Куда обращается ' + (d.name ? d.name + ' (' + d.ip + ')' : d.ip);
    document.getElementById('conns_modal_rows').innerHTML = (d.top || []).map(function(t){
        return '<tr><td>' + escHtml(t.dst) + '</td><td>' + escHtml(t.port || '—') + '</td><td>' + escHtml(t.proto) + '</td><td>' +
            t.n + '</td><td>' + (t.bytes ? hsize(t.bytes) : '—') + '</td>' +
            '<td class="tun_only"' + (extraTunnels.length ? '' : ' style="display:none;"') + '>' + escHtml(t.tunnel ? tunnelName(t.tunnel) : '—') + '</td></tr>';
    }).join('');
    document.getElementById('conns_modal').style.display = 'flex';
}
function closeConnsModal(){ document.getElementById('conns_modal').style.display = 'none'; }

function fetchStatus(cb){
    var xhr = new XMLHttpRequest();
    xhr.open('GET', '/user/awg_status.htm?_=' + Date.now(), true);
    xhr.timeout = 4000;
    xhr.onload = function(){
        var s = null;
        if(xhr.status === 200){ try { s = JSON.parse(xhr.responseText); } catch(e){} }
        cb(s);
    };
    xhr.onerror = xhr.ontimeout = function(){ cb(null); };
    xhr.send();
}

// Run a backend operation and wait for ITS completion: the service event
// carries a token, the backend echoes it in status.op. Earlier versions
// matched log text instead and stopped on lines left from the last run.
// reload: true = reload the page when the operation succeeded, 'always' = also
// after a failure (the popup stays up until the page is gone).
function runOp(action, title, msg, maxSeconds, reload){
    var token = (Date.now().toString(36) + Math.random().toString(36).slice(2, 6)).replace(/[^a-z0-9]/g, '');
    if(statusTimer){ clearInterval(statusTimer); statusTimer = null; }
    setButtonsDisabled(true);
    if(stockShowLoading) stockShowLoading();
    setLoadingText(title, msg, '');
    document.form.action_script.value = 'start_' + action + '_' + token;
    document.form.submit();
    var started = Date.now(), ended = false;
    var poll = setInterval(function(){
        fetchStatus(function(s){
            if(ended) return;   // a slow answer that arrived after the end
            var mine = s && s.op && s.op.id === token;
            var finished = mine && s.op.state !== 'running';
            var secs = Math.round((Date.now() - started) / 1000);
            var timedOut = secs > maxSeconds;
            if(!finished && !timedOut){
                setLoadingText(title, msg + ' ' + secs + ' с', mine ? lastLogLine(s.log) : '');
                return;
            }
            ended = true;
            clearInterval(poll);
            var ok = finished && s.op.state === 'done';
            if(ok && reload){
                setLoadingText('Готово', 'Обновляем страницу...', '');
                location.reload();
                return;
            }
            hideLoading();
            setButtonsDisabled(false);
            if(s) updateStatusUI(s);
            if(!statusTimer) statusTimer = setInterval(refreshStatus, 5000);
            if(timedOut && !finished) alert('Операция всё ещё выполняется на роутере. Обновите страницу чуть позже и проверьте журнал.');
            else if(!ok) alert('Операция завершилась с ошибкой. Подробности в журнале ниже.');
            if(reload === 'always') location.reload();
        });
    }, 1500);
}

function setButtonsDisabled(dis){
    var ids = ['btn_start', 'btn_stop', 'btn_restart', 'btn_apply', 'btn_geo_update'];
    for(var i = 0; i < ids.length; i++){
        var el = document.getElementById(ids[i]);
        if(el) el.disabled = dis;
    }
}

function initial(){
    show_menu();
    loadSettings();
    refreshStatus();
    statusTimer = setInterval(refreshStatus, 5000);
    refreshConns(false);
    setInterval(function(){ refreshConns(false); }, 20000);
    for(var li = 0; li < LIST_UI.length; li++) initTagList(LIST_UI[li][0], listOpts(LIST_UI[li][2]));
    document.addEventListener('keydown', function(e){ if(e.key === 'Escape'){ closeListModal(); closeConnsModal(); closeTunnelModal(); } });
    checkForUpdate();
}

function checkForUpdate(){
    var xhr = new XMLHttpRequest();
    xhr.open('GET', 'https://api.github.com/repos/stxlvn/asuswrt-merlin-amneziawg/releases/latest', true);
    xhr.timeout = 10000;
    xhr.onload = function(){
        if(xhr.status !== 200) return;
        try {
            var latest = (JSON.parse(xhr.responseText).tag_name || '').replace(/^v/, '');
            showUpdateButton(latest);
        } catch(e){}
    };
    xhr.send();
}

function showUpdateButton(latest){
    if(!currentVersion){ setTimeout(function(){ showUpdateButton(latest); }, 1000); return; }
    var ub = document.getElementById('awg_update_btn');
    if(!ub || !latest || cmpVersion(latest, currentVersion) <= 0) return;
    ub.style.display = 'inline';
    ub.innerHTML = '<input type="button" class="button_gen" value="Обновить до v' + escHtml(latest) +
        '" onclick="doUpdate();" style="font-size:11px; padding:2px 10px;">';
}

function doUpdate(){
    if(!confirm('Обновить AmneziaWG?\nТуннель будет перезапущен, если он был запущен.')) return;
    runOp('awgdoupdate', 'Обновление AmneziaWG', 'Скачиваем и устанавливаем новую версию...', 300, true);
}

function loadSettings(){
    for(var i = 0; i < CONFIG_FIELDS.length; i++){
        var v = custom_settings[CONFIG_FIELDS[i]];
        if(v !== undefined) setVal(CONFIG_FIELDS[i], CONFIG_FIELDS[i] === 'awg_random_trailers' || CONFIG_FIELDS[i] === 'awg_disable_cookies' ? normBool(v) : v);
    }
    // I1-I5: one base64 key per field since 2.0.0, one blob before that
    var haveNew = false;
    for(var n = 1; n <= 5; n++){
        var b = custom_settings['awg_i' + n + '_b64'];
        if(b){ haveNew = true; try { setVal('awg_i' + n, b64dec(b)); } catch(e){} }
    }
    if(!haveNew && custom_settings.awg_initdata){
        try {
            var lines = b64dec(custom_settings.awg_initdata).split('\n');
            for(var l = 0; l < lines.length; l++){
                var m = lines[l].match(/^\s*I([1-5])\s*=\s*(.*?)\s*$/i);
                if(m) setVal('awg_i' + m[1], m[2]);
            }
        } catch(e){}
    }
    document.getElementById('default_policy').value = custom_settings.awg_default_policy || 'direct';
    document.getElementById('awg_autostart').checked = (custom_settings.awg_autostart !== '0');
    // DoH: never saved = the defaults. "No secondary" is stored as 'none',
    // not as '': whether httpd keeps a key with an empty value is unknown.
    document.getElementById('awg_doh').checked = (custom_settings.awg_doh === '1');
    document.getElementById('awg_doh_all').checked = (custom_settings.awg_doh_all === '1');
    if(!custom_settings.awg_doh_url) setVal('awg_doh_url', DOH_DEFAULT_URL);
    if(!custom_settings.awg_doh_url2) setVal('awg_doh_url2', DOH_DEFAULT_URL2);
    else if(custom_settings.awg_doh_url2 === 'none') setVal('awg_doh_url2', '');
    if(!custom_settings.awg_dot_server) setVal('awg_dot_server', DOT_DEFAULT);
    if(!custom_settings.awg_dot_server2) setVal('awg_dot_server2', DOT_DEFAULT2);
    else if(custom_settings.awg_dot_server2 === 'none') setVal('awg_dot_server2', '');
    document.getElementById('awg_dns_proto').value = custom_settings.awg_dns_proto === 'dot' ? 'dot' : 'doh';
    syncDohPreset(1);
    syncDohPreset(2);
    syncDotPreset(1);
    syncDotPreset(2);
    updateDohVisibility();
    loadTunnels();
    loadClients();
    loadGeoSettings();
    updateGeoVisibility();
}

// get(id) -> the value of a config field (the form, or a parsed extra server)
function validateConf(get){
    var pk = get('awg_privatekey'), pub = get('awg_peer_pubkey'), ep = get('awg_peer_endpoint');
    if(!pk || !pub || !ep) return 'Обязательно: приватный ключ, публичный ключ пира и адрес сервера.';
    if(!WG_KEY_RE.test(pk) || !WG_KEY_RE.test(pub)) return 'Неверный формат ключа: нужен ключ WireGuard из 44 символов base64.';
    var psk = get('awg_peer_psk'), hpk = get('awg_header_protection_key');
    if(psk && !WG_KEY_RE.test(psk)) return 'Неверный формат общего ключа (PSK).';
    if(hpk && !WG_KEY_RE.test(hpk)) return 'Неверный формат ключа защиты заголовков.';
    if(!/^(\[[0-9a-fA-F:]+\]|[A-Za-z0-9._-]+):\d{1,5}$/.test(ep)) return 'Адрес сервера должен быть в виде host:port (например server.example.com:51820).';
    var jmin = get('awg_jmin'), jmax = get('awg_jmax');
    if(jmin && jmax && parseInt(jmin, 10) > parseInt(jmax, 10)) return 'Jmin не может быть больше Jmax.';
    var mtu = get('awg_mtu');
    if(mtu && !(/^\d+$/.test(mtu) && +mtu >= 576 && +mtu <= 9000)) return 'MTU должен быть числом от 576 до 9000.';
    return '';
}

// No server at all: a DoH-only setup (the backend then applies DoH to the whole network)
function serverEmpty(){
    return !getVal('awg_privatekey') && !getVal('awg_peer_pubkey') && !getVal('awg_peer_endpoint');
}

function validateForm(){
    var cerr = serverEmpty() && !extraTunnels.length ? '' : validateConf(getVal);
    if(cerr) return cerr;
    var terr = validateTunnels();
    if(terr) return terr;
    var rows = document.querySelectorAll('#awg_client_rows tr');
    for(var i = 0; i < rows.length; i++){
        var ip = rows[i].querySelector('.client_ip').value.trim();
        var mac = rows[i].querySelector('.client_mac').value.trim();
        if(ip && !/^\d{1,3}(\.\d{1,3}){3}(\/\d{1,2})?$/.test(ip)) return 'Неверный IP устройства: ' + ip;
        if(mac && !/^([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}$/.test(mac)) return 'Неверный MAC устройства: ' + mac;
        if(!ip && !mac) return 'У каждого устройства должен быть IP или MAC.';
    }
    if(document.getElementById('awg_doh').checked){
        var u1 = getVal('awg_doh_url'), u2 = getVal('awg_doh_url2'), bs = getVal('awg_doh_bootstrap').replace(/\s+/g, '');
        var t1 = getVal('awg_dot_server').replace(/\s+/g, ''), t2 = getVal('awg_dot_server2').replace(/\s+/g, '');
        if(document.getElementById('awg_dns_proto').value === 'dot'){
            if(!DOT_SERVER_RE.test(t1)) return 'DoT-сервер: IP#имя (например 1.1.1.1#cloudflare-dns.com) или имя (dns.google).';
            if(t2 && !DOT_SERVER_RE.test(t2)) return 'Запасной DoT-сервер: IP#имя или имя.';
        } else {
            if(!DOH_URL_RE.test(u1)) return 'Адрес основного DoH-сервера должен начинаться с https:// (например https://dns.google/dns-query).';
            if(u2 && !DOH_URL_RE.test(u2)) return 'Адрес запасного DoH-сервера должен начинаться с https://.';
        }
        if(bs && !/^\d{1,3}(\.\d{1,3}){3}(,\d{1,3}(\.\d{1,3}){3})*$/.test(bs)) return 'Bootstrap DNS: IPv4-адреса через запятую, например 1.1.1.1,8.8.8.8.';
    }
    return '';
}

// ---- DoH ----
function syncDohPreset(n){
    var url = getVal(n === 1 ? 'awg_doh_url' : 'awg_doh_url2');
    var sel = document.getElementById('doh_preset' + n);
    sel.value = DOH_PRESET_URLS.indexOf(url) >= 0 ? url : (n === 2 && !url ? 'none' : 'custom');
}
function dohPresetChanged(n){
    var sel = document.getElementById('doh_preset' + n);
    var id = n === 1 ? 'awg_doh_url' : 'awg_doh_url2';
    if(sel.value === 'none') setVal(id, '');
    else if(sel.value !== 'custom') setVal(id, sel.value);
    else document.getElementById(id).focus();
}
function syncDotPreset(n){
    var v = getVal(n === 1 ? 'awg_dot_server' : 'awg_dot_server2');
    var sel = document.getElementById('dot_preset' + n);
    sel.value = DOT_PRESETS.indexOf(v) >= 0 ? v : (n === 2 && !v ? 'none' : 'custom');
}
function dotPresetChanged(n){
    var sel = document.getElementById('dot_preset' + n);
    var id = n === 1 ? 'awg_dot_server' : 'awg_dot_server2';
    if(sel.value === 'none') setVal(id, '');
    else if(sel.value !== 'custom') setVal(id, sel.value);
    else document.getElementById(id).focus();
}
function updateDohVisibility(){
    var on = document.getElementById('awg_doh').checked;
    var dot = document.getElementById('awg_dns_proto').value === 'dot';
    var rows = document.querySelectorAll('.doh_row');
    for(var i = 0; i < rows.length; i++){
        var cls = ' ' + rows[i].className + ' ';
        var hide = (dot && cls.indexOf(' doh_url_row ') >= 0) || (!dot && cls.indexOf(' dot_row ') >= 0);
        rows[i].style.display = on && !hide ? '' : 'none';
    }
    var names = document.querySelectorAll('.doh_proto_name');
    for(var j = 0; j < names.length; j++) names[j].textContent = dot ? 'DoT' : 'DoH';
    var all = document.getElementById('awg_doh_all'), solo = serverEmpty();
    if(solo && !all.disabled) all.setAttribute('data-saved', all.checked ? '1' : '0');
    if(!solo && all.disabled) all.checked = all.getAttribute('data-saved') === '1';
    if(solo) all.checked = true;
    all.disabled = solo;
    document.getElementById('doh_solo_note').style.display = solo ? '' : 'none';
}
function updateDohStatus(s){
    var on = document.getElementById('awg_doh').checked;
    var st = s.doh_state || 'off';
    var el = document.getElementById('doh_state');
    var txt = st === 'off' ? '' : (DOH_STATES[st] || st);
    if((st === 'active' || st === 'active_vpn') && s.doh_urls) txt += ': ' + s.doh_urls;
    el.textContent = txt;
    el.style.color = (st === 'active' || st === 'active_vpn') ? '#5cb85c' : (st === 'fallback' || st === 'error' ? '#f66' : '#888');
    document.getElementById('doh_dot_warn').style.display = (on && s.dot_enabled) ? '' : 'none';
}

function saveSettings(){
    var err = validateForm();
    if(err){ alert(err); return; }
    for(var i = 0; i < CONFIG_FIELDS.length; i++){
        var id = CONFIG_FIELDS[i], el = document.getElementById(id);
        if(!el) continue;
        var v = el.value.trim();
        if(NO_SPACE_FIELDS[id]) v = v.replace(/\s+/g, '');
        custom_settings[id] = v;
    }
    // I1-I5 contain <, > and spaces: base64, one key each (keeps every value
    // under Merlin's per-value size limit), and retire the old blob.
    for(var n = 1; n <= 5; n++){
        var iv = getVal('awg_i' + n);
        custom_settings['awg_i' + n + '_b64'] = iv ? b64enc(iv) : '';
    }
    custom_settings.awg_initdata = '';
    custom_settings.awg_default_policy = document.getElementById('default_policy').value;
    custom_settings.awg_autostart = document.getElementById('awg_autostart').checked ? '1' : '0';
    custom_settings.awg_doh = document.getElementById('awg_doh').checked ? '1' : '0';
    var dohAll = document.getElementById('awg_doh_all');
    custom_settings.awg_doh_all = (dohAll.disabled ? dohAll.getAttribute('data-saved') === '1' : dohAll.checked) ? '1' : '0';
    custom_settings.awg_dns_proto = document.getElementById('awg_dns_proto').value;
    if(!custom_settings.awg_doh_url2) custom_settings.awg_doh_url2 = 'none';
    if(!custom_settings.awg_dot_server2) custom_settings.awg_dot_server2 = 'none';
    custom_settings.awg_clients = serializeClients();
    for(var li = 0; li < LIST_UI.length; li++){
        var lel = document.getElementById(LIST_UI[li][0]);
        if(lel) custom_settings[LIST_UI[li][1]] = lel.value;
    }
    custom_settings.awg_geo_update_interval = document.getElementById('geo_update_interval').value;
    custom_settings.awg_geo_autoupdate = custom_settings.awg_geo_update_interval === 'off' ? '0' : '1';
    custom_settings.awg_lists_via_vpn = document.getElementById('lists_via_vpn').checked ? '1' : '0';
    saveTunnels();
    saveUserSections();

    if(!confirm('Сохранить настройки?\nЕсли туннель запущен и изменились ключи, адрес или параметры обфускации, он будет перезапущен.')) return;
    document.getElementById('amng_custom').value = JSON.stringify(custom_settings);
    runOp('awgsaveconf', 'Сохранение настроек', 'Сохраняем и применяем настройки...', 240, true);
}

// === Servers (tunnels): t0 is the form above (awg_*), t1..t7 are extra servers with
// the same fields under awg_tN_*, listed in awg_tunnels ("none" = none). An extra
// server is edited as .conf text. Devices, "VPN (all)" and VPN list sections pick a
// server; a server may name a backup (awg_backup / awg_tN_backup).
var TUNNEL_IDS = ['t1', 't2', 't3', 't4', 't5', 't6', 't7'];
var TUNNEL_FIELDS = CONFIG_FIELDS.filter(function(k){ return !/^awg_do[ht]_/.test(k); });
var extraTunnels = [];
var removedTunnels = [];
var tunnelMeta = {t0: {name: '', backup: ''}};   // id -> {name, backup, conf, fields}
var tunnelStatus = {};                          // id -> entry of status.tunnels
var editTunnel = '';
var TUN_LINK = {up: ['Подключено', '#5cb85c'], nodata: ['Нет трафика', '#fc0'], down: ['Нет связи', '#f66']};

function tunKey(id, field){ return 'awg_' + id + '_' + field; }
function allTunnels(){ return ['t0'].concat(extraTunnels); }
function tunnelDefaultName(id){ return id === 't0' ? 'Основной' : 'Сервер ' + id.slice(1); }
function tunnelName(id){ var m = tunnelMeta[id]; return (m && m.name) || tunnelDefaultName(id); }

function tunnelConfFromSettings(id){
    var L = ['[Interface]'], P = ['[Peer]'];
    Object.keys(CONF_NAMES).forEach(function(f){
        var m = f.match(/^awg_i([1-5])$/), v = '';
        if(m){
            var b = custom_settings[tunKey(id, 'i' + m[1] + '_b64')];
            if(b){ try { v = b64dec(b); } catch(e){} }
        } else {
            v = custom_settings[tunKey(id, f.slice(4))] || '';
        }
        if(v) (/^awg_peer_/.test(f) ? P : L).push(CONF_NAMES[f] + ' = ' + v);
    });
    return L.join('\n') + '\n\n' + P.join('\n') + '\n';
}

function loadTunnels(){
    extraTunnels = [];
    removedTunnels = [];
    tunnelMeta = {t0: {name: custom_settings.awg_tunnel_name || '', backup: custom_settings.awg_backup || ''}};
    String(custom_settings.awg_tunnels || '').split(',').forEach(function(id){
        id = id.trim();
        if(TUNNEL_IDS.indexOf(id) >= 0 && extraTunnels.indexOf(id) < 0) extraTunnels.push(id);
    });
    extraTunnels.forEach(function(id){
        var conf = tunnelConfFromSettings(id);
        tunnelMeta[id] = {name: custom_settings[tunKey(id, 'name')] || '', backup: custom_settings[tunKey(id, 'backup')] || '',
            conf: conf, fields: confToFields(conf).fields};
    });
    allTunnels().forEach(function(id){
        if(allTunnels().indexOf(tunnelMeta[id].backup) < 0 || tunnelMeta[id].backup === id) tunnelMeta[id].backup = '';
    });
    var dt = document.getElementById('default_tunnel');
    if(dt) dt.innerHTML = tunnelOptionsHtml(custom_settings.awg_default_tunnel, false);
    setVal('default_tunnel', allTunnels().indexOf(custom_settings.awg_default_tunnel) >= 0 ? custom_settings.awg_default_tunnel : 't0');
    var gt = document.getElementById('geo_tunnel');
    if(gt) gt.innerHTML = tunnelOptionsHtml(custom_settings.awg_geo_tunnel, false);
    setVal('geo_tunnel', allTunnels().indexOf(custom_settings.awg_geo_tunnel) >= 0 ? custom_settings.awg_geo_tunnel : 't0');
    renderTunnelRows();
}

// <option>s of every server; withDefault adds "default" (value "")
function tunnelOptionsHtml(sel, withDefault){
    var h = withDefault ? '<option value=""' + (sel ? '' : ' selected') + '>по умолчанию</option>' : '';
    allTunnels().forEach(function(id){
        h += '<option value="' + id + '"' + (id === sel ? ' selected' : '') + '>' + escHtml(tunnelName(id)) + '</option>';
    });
    return h;
}

function tunnelStatusHtml(id){
    var t = tunnelStatus[id];
    if(!t) return '<span style="color:#888;">—</span>';
    var h;
    if(!t.running) h = '<span style="color:#888;">Остановлен</span>';
    else {
        var l = TUN_LINK[t.link] || TUN_LINK.down;
        h = '<span style="color:' + l[1] + ';">&#9679; ' + l[0] + '</span>' +
            '<br><span style="font-size:11px; color:#888;">' + escHtml(t.transfer_rx || '0 B') + ' / ' + escHtml(t.transfer_tx || '0 B') + '</span>';
    }
    if(t.via) h += '<br><span style="font-size:11px; color:#fc0;">трафик идёт через «' + escHtml(tunnelName(t.via)) + '»</span>';
    return h;
}

function renderTunnelRows(){
    var tb = document.getElementById('awg_tunnel_rows');
    if(tb) tb.innerHTML = allTunnels().map(function(id){
        var m = tunnelMeta[id];
        var ep = id === 't0' ? getVal('awg_peer_endpoint') : ((m.fields && m.fields.awg_peer_endpoint) || '');
        var bopts = '<option value="">нет</option>' + allTunnels().filter(function(x){ return x !== id; }).map(function(x){
            return '<option value="' + x + '"' + (m.backup === x ? ' selected' : '') + '>' + escHtml(tunnelName(x)) + '</option>';
        }).join('');
        return '<tr><td><input type="text" class="input_20_table" maxlength="32" value="' + escHtml(m.name || '') +
            '" placeholder="' + escHtml(tunnelDefaultName(id)) + '" onchange="renameTunnel(\'' + id + '\', this.value);"></td>' +
            '<td style="word-break:break-all;">' + escHtml(ep || '—') + '</td>' +
            '<td id="tun_st_' + id + '">' + tunnelStatusHtml(id) + '</td>' +
            '<td><select class="input_option" style="width:100%;" onchange="tunnelMeta[\'' + id + '\'].backup = this.value;">' + bopts + '</select></td>' +
            '<td style="text-align:center;">' + (id === 't0'
                ? '<span style="font-size:11px; color:#888;">настройки выше</span>'
                : '<input type="button" class="button_gen" value="Конфиг" style="font-size:11px; padding:2px 8px;" onclick="openTunnelModal(\'' + id + '\');"> ' +
                  '<button type="button" class="awg-remove-btn" title="Удалить" onclick="deleteTunnel(\'' + id + '\');">&times;</button>') +
            '</td></tr>';
    }).join('');
    updateTunnelVisibility();
}

function renameTunnel(id, name){
    tunnelMeta[id].name = String(name || '').trim().replace(/[,;]/g, ' ');
    renderTunnelRows();
    refreshTunnelSelects();
}

// Re-fill every server choice (devices, default, sections) after servers changed.
function refreshTunnelSelects(){
    var sels = document.querySelectorAll('select.tun_select');
    for(var i = 0; i < sels.length; i++){
        var s = sels[i], def = s.getAttribute('data-default') === '1', v = s.value;
        if(allTunnels().indexOf(v) < 0) v = def ? '' : 't0';
        s.innerHTML = tunnelOptionsHtml(v, def);
        s.value = v;
    }
    renderSectionRows();
    updateTunnelVisibility();
}

function updateTunnelVisibility(){
    var multi = extraTunnels.length > 0;
    var els = document.querySelectorAll('.tun_only');
    for(var i = 0; i < els.length; i++) els[i].style.display = multi ? '' : 'none';
}

function updateTunnelStatus(s){
    tunnelStatus = {};
    (s.tunnels || []).forEach(function(t){ tunnelStatus[t.id] = t; });
    allTunnels().forEach(function(id){
        var el = document.getElementById('tun_st_' + id);
        if(el) el.innerHTML = tunnelStatusHtml(id);
    });
}

function addTunnel(){
    var free = TUNNEL_IDS.filter(function(id){ return extraTunnels.indexOf(id) < 0; });
    if(!free.length){ alert('Можно добавить не больше ' + TUNNEL_IDS.length + ' дополнительных серверов.'); return; }
    openTunnelModal(free[0]);
}

function openTunnelModal(id){
    var m = tunnelMeta[id] || {};
    var isNew = extraTunnels.indexOf(id) < 0;
    editTunnel = id;
    setVal('tun_modal_name', isNew ? '' : (m.name || ''));
    document.getElementById('tun_modal_name').placeholder = tunnelDefaultName(id);
    setVal('tun_modal_conf', isNew ? '' : (m.conf || ''));
    setVal('tun_modal_link', '');
    document.getElementById('tun_modal_title').textContent = isNew ? 'Новый сервер' : 'Сервер «' + tunnelName(id) + '»';
    document.getElementById('tunnel_modal').style.display = 'flex';
}

function closeTunnelModal(){
    var m = document.getElementById('tunnel_modal');
    if(m) m.style.display = 'none';
    editTunnel = '';
}

// import into the dialog: file, vpn:// link
function tunnelModalSetConf(conf, name){
    setVal('tun_modal_conf', conf);
    if(name && !getVal('tun_modal_name')) setVal('tun_modal_name', String(name).replace(/[,;]/g, ' ').slice(0, 32));
}

function applyTunnelModal(){
    var id = editTunnel;
    if(!id) return;
    var conf = document.getElementById('tun_modal_conf').value;
    var r = confToFields(conf);
    var err = validateConf(function(k){ return String(r.fields[k] || '').trim(); });
    if(err){ alert(err); return; }
    var m = tunnelMeta[id] || {backup: ''};
    m.name = getVal('tun_modal_name').replace(/[,;]/g, ' ');
    m.conf = conf;
    m.fields = r.fields;
    tunnelMeta[id] = m;
    if(extraTunnels.indexOf(id) < 0) extraTunnels.push(id);
    removedTunnels = removedTunnels.filter(function(x){ return x !== id; });
    closeTunnelModal();
    renderTunnelRows();
    refreshTunnelSelects();
    if(r.unknown.length) alert('Не используются роутером: ' + r.unknown.join(', '));
}

function deleteTunnel(id){
    if(!confirm('Удалить сервер «' + tunnelName(id) + '»?\nОн остановится после «Применить». Устройства и секции, выбравшие его, перейдут на сервер по умолчанию.')) return;
    extraTunnels = extraTunnels.filter(function(x){ return x !== id; });
    removedTunnels.push(id);
    delete tunnelMeta[id];
    allTunnels().forEach(function(t){ if(tunnelMeta[t].backup === id) tunnelMeta[t].backup = ''; });
    renderTunnelRows();
    refreshTunnelSelects();
}

function validateTunnels(){
    for(var i = 0; i < extraTunnels.length; i++){
        var f = tunnelMeta[extraTunnels[i]].fields || {};
        var err = validateConf(function(k){ return String(f[k] || '').trim(); });
        if(err) return 'Сервер «' + tunnelName(extraTunnels[i]) + '»: ' + err;
    }
    return '';
}

function clearTunnelKeys(id){
    for(var k in custom_settings) if(k.indexOf('awg_' + id + '_') === 0) custom_settings[k] = '';
}

function saveTunnels(){
    // "none", not "": an empty value might not reach custom_settings.txt
    custom_settings.awg_tunnels = extraTunnels.join(',') || 'none';
    custom_settings.awg_tunnel_name = tunnelName('t0');
    custom_settings.awg_backup = tunnelMeta.t0.backup || '';
    var dt = getVal('default_tunnel'), gt = getVal('geo_tunnel');
    custom_settings.awg_default_tunnel = allTunnels().indexOf(dt) >= 0 ? dt : 't0';
    custom_settings.awg_geo_tunnel = allTunnels().indexOf(gt) >= 0 ? gt : 't0';
    removedTunnels.forEach(clearTunnelKeys);
    extraTunnels.forEach(function(id){
        var m = tunnelMeta[id], f = m.fields || {};
        clearTunnelKeys(id);
        custom_settings[tunKey(id, 'name')] = tunnelName(id);
        custom_settings[tunKey(id, 'backup')] = m.backup || '';
        TUNNEL_FIELDS.forEach(function(k){
            var v = String(f[k] || '').trim();
            if(NO_SPACE_FIELDS[k]) v = v.replace(/\s+/g, '');
            custom_settings[tunKey(id, k.slice(4))] = v;
        });
        for(var n = 1; n <= 5; n++){
            var iv = String(f['awg_i' + n] || '').trim();
            custom_settings[tunKey(id, 'i' + n + '_b64')] = iv ? b64enc(iv) : '';
        }
    });
}

// === Маршрутизация: по устройствам с индивидуальными политиками ===

function loadClients(){
    var data = custom_settings.awg_clients || '';
    var tbody = document.getElementById('awg_client_rows');
    tbody.innerHTML = '';
    if(!data) return;
    var entries = data.split(';');
    for(var i = 0; i < entries.length; i++){
        if(!entries[i]) continue;
        var parts = entries[i].split(',');
        addClientRow(parts[0] || '', parts[1] || '', parts[2] || 'vpn_all', parts[3] || '', parts[4] || '');
    }
    updateGeoVisibility();
}

function addClientRow(ip, name, policy, mac, tunnel){
    var tbody = document.getElementById('awg_client_rows');
    var tr = document.createElement('tr');
    policy = policy || 'vpn_all';
    mac = mac || '';
    tunnel = allTunnels().indexOf(tunnel) >= 0 ? tunnel : '';
    tr.innerHTML =
        '<td><input type="text" class="client_ip input_20_table" value="' + escHtml(ip) + '" placeholder="192.168.1.100"></td>' +
        '<td><input type="text" class="client_mac input_20_table" value="' + escHtml(mac) + '" placeholder="AA:BB:CC:DD:EE:FF" style="font-size:11px;"></td>' +
        '<td><input type="text" class="client_name input_20_table" value="' + escHtml(name) + '" placeholder="iPhone, PS5, TV..."></td>' +
        '<td><select class="client_policy input_option" onchange="updateGeoVisibility();" style="width:100%;">' +
            '<option value="vpn_all"' + (policy==='vpn_all'?' selected':'') + '>VPN (всё)</option>' +
            '<option value="vpn_geo"' + (policy==='vpn_geo'?' selected':'') + '>VPN (гео)</option>' +
            '<option value="direct"' + (policy==='direct'?' selected':'') + '>Напрямую</option>' +
        '</select></td>' +
        '<td class="tun_only"' + (extraTunnels.length ? '' : ' style="display:none;"') + '><select class="client_tunnel tun_select input_option" data-default="1" style="width:100%;" title="Сервер для «VPN (всё)»; «VPN (гео)» идёт по серверам секций">' +
            tunnelOptionsHtml(tunnel, true) + '</select></td>' +
        '<td style="text-align:center;"><button type="button" class="awg-remove-btn" onclick="this.closest(\'tr\').remove(); updateGeoVisibility();">&times;</button></td>';
    tbody.appendChild(tr);
    updateGeoVisibility();
}

function serializeClients(){
    var rows = document.querySelectorAll('#awg_client_rows tr');
    var parts = [];
    for(var i = 0; i < rows.length; i++){
        var ip = rows[i].querySelector('.client_ip').value.trim();
        var mac = rows[i].querySelector('.client_mac').value.trim();
        var name = rows[i].querySelector('.client_name').value.trim();
        var policy = rows[i].querySelector('.client_policy').value;
        var tsel = rows[i].querySelector('.client_tunnel');
        var tun = tsel && allTunnels().indexOf(tsel.value) >= 0 ? tsel.value : '';
        // MAC привязывает правило к устройству независимо от того, какой IP
        // ему выдаст DHCP при следующей аренде -- см. amneziawg.sh setup_firewall(),
        // при наличии mac матчинг идёт по -m mac, а не по IP.
        if(ip) parts.push(ip + ',' + name.replace(/[,;]/g, ' ') + ',' + policy + ',' + mac + (tun ? ',' + tun : ''));
    }
    return parts.join(';');
}

function updateGeoVisibility(){
    // Показываем гео-настройки, если хотя бы одно устройство или политика по умолчанию использует vpn_geo
    var defPolicy = document.getElementById('default_policy').value;
    var hasGeo = (defPolicy === 'vpn_geo');
    if(!hasGeo){
        var selects = document.querySelectorAll('.client_policy');
        for(var i = 0; i < selects.length; i++){
            if(selects[i].value === 'vpn_geo'){ hasGeo = true; break; }
        }
    }
    document.getElementById('geo_section').style.display = hasGeo ? '' : 'none';
    document.getElementById('list_row_vpn').style.display = hasGeo ? '' : 'none';
    // "always direct" only matters when something goes through the VPN
    var anyVpn = (defPolicy !== 'direct');
    if(!anyVpn){
        var sel = document.querySelectorAll('.client_policy');
        for(var j = 0; j < sel.length; j++){
            if(sel[j].value !== 'direct'){ anyVpn = true; break; }
        }
    }
    document.getElementById('list_row_direct').style.display = anyVpn ? '' : 'none';
    // a device's server only matters for "VPN (all)"; "VPN (geo)" follows the sections
    var crow = document.querySelectorAll('#awg_client_rows tr');
    for(var k = 0; k < crow.length; k++){
        var ts = crow[k].querySelector('.client_tunnel'), ps = crow[k].querySelector('.client_policy');
        if(ts && ps) ts.disabled = ps.value !== 'vpn_all';
    }
}

// === GeoIP / GeoSite ===

// List modes: element id, setting key, kind (VPN keys are the pre-2.1 ones).
var LIST_UI = [
    ['awg_geoip_services', 'awg_geoip_services', 'geoip'], ['awg_geosite_services', 'awg_geosite_services', 'geosite'],
    ['geo_custom_domains', 'awg_geo_custom_domains', 'domains'], ['geo_custom_ips', 'awg_geo_custom_ips', 'ips'],
    ['geo_urls', 'awg_geo_urls', 'urls'], ['geo_files', 'awg_geo_files', 'files']
];
['direct', 'block'].forEach(function(m){
    ['geoip', 'geosite', 'domains', 'ips', 'urls', 'files'].forEach(function(k){
        LIST_UI.push([m + '_' + k, 'awg_' + m + '_' + k, k]);
    });
});
var DOMAIN_RE = /^[a-z0-9_-]+(\.[a-z0-9_-]+)+$/;
var CIDR_RE = /^\d{1,3}(\.\d{1,3}){3}(\/\d{1,2})?$/;
function listOpts(kind){
    switch(kind){
    case 'geoip': return {placeholder: 'Например: telegram', suggestions: function(){ return geoIpList; }};
    case 'geosite': return {placeholder: 'Например: youtube', suggestions: function(){ return geoSiteList; }};
    case 'domains': return {placeholder: 'example.com',
        validate: function(v){ return DOMAIN_RE.test(v) ? '' : 'Неверный домен: ' + v; }};
    case 'ips': return {placeholder: '8.8.8.8 или 1.1.1.0/24',
        validate: function(v){ return CIDR_RE.test(v) ? '' : 'Нужен IPv4-адрес или подсеть, например 1.1.1.0/24'; }};
    case 'urls': return {placeholder: 'https://example.com/list.txt', keepCase: true,
        validate: function(v){ return /^https?:\/\/[^\s,]+$/.test(v) ? '' : 'Нужна ссылка вида https://...'; }};
    default: return {placeholder: '/jffs/lists/my.txt', keepCase: true,
        validate: function(v){ return /^\/[^\s,]+$/.test(v) ? '' : 'Нужен полный путь на роутере, например /jffs/lists/my.txt'; }};
    }
}
function listModeOf(id){ return id.indexOf('direct_') === 0 ? 'direct' : (id.indexOf('block_') === 0 ? 'block' : 'vpn'); }

// ---- user sections: ids c1, c2, ...; awg_sections + awg_sec_<id>_<field>
var SECTION_KINDS = ['geoip', 'geosite', 'domains', 'ips', 'urls', 'files'];
var SECTION_LABELS = {geoip: 'Сервисы GeoIP', geosite: 'Сервисы GeoSite', domains: 'Свои домены',
    ips: 'Свои IP / подсети', urls: 'Списки по ссылке', files: 'Файлы на роутере'};
var MODE_NAMES = {vpn: 'Через VPN', direct: 'Всегда напрямую', block: 'Блокировать'};
var userSections = [];
var removedSections = [];
function isBuiltinSection(id){ return id === 'vpn' || id === 'direct' || id === 'block'; }
function secId(id, f){ return 'sec_' + id + '_' + f; }
// [element id, kind] of every list field of a section
function sectionFields(id){
    if(isBuiltinSection(id)){
        return LIST_UI.filter(function(f){ return listModeOf(f[0]) === id; }).map(function(f){ return [f[0], f[2]]; });
    }
    return SECTION_KINDS.map(function(f){ return [secId(id, f), f]; });
}
function sectionModalHtml(id){
    var src = '<br><span style="font-weight:normal; font-size:11px; color:#888;">github.com/itdoginfo/allow-domains</span>';
    var rows = SECTION_KINDS.map(function(f){
        var svc = (f === 'geoip' || f === 'geosite');
        return '<tr><th width="35%">' + SECTION_LABELS[f] + (svc ? src : '') + '</th><td>' +
            '<input type="text" class="input_32_table" id="' + secId(id, f) + '" style="width:95%;" maxlength="' + (svc ? 512 : 2000) + '">' +
            (f === 'urls' ? '<div style="color:#666; font-size:11px; margin-top:3px;">Текстовые списки: по одному в строке, hosts, dnsmasq, v2fly, Clash, AdGuard, JSON sing-box. Не .srs/.mrs/.dat.</div>' : '') +
            (f === 'files' ? '<div style="color:#666; font-size:11px; margin-top:3px;">Полный путь, например /jffs/lists/my.txt.</div>' : '') +
            '</td></tr>';
    }).join('');
    rows = '<tr class="tun_only"' + (extraTunnels.length ? '' : ' style="display:none;"') + '><th width="35%">Сервер<br><span style="font-weight:normal; font-size:11px; color:#888;">для режима «Через VPN»</span></th><td>' +
        '<select id="' + secId(id, 'tunnel') + '" class="input_option tun_select">' + tunnelOptionsHtml('t0', false) + '</select></td></tr>' + rows;
    var opts = ['vpn', 'direct', 'block'].map(function(m){ return '<option value="' + m + '">' + MODE_NAMES[m] + '</option>'; }).join('');
    return '<div id="list_modal_' + id + '" class="awg-list-modal" onclick="if(event.target === this) closeListModal();"><div class="awg-list-box">' +
        '<div class="awg-list-head"><input type="text" id="' + secId(id, 'name') + '" class="input_20_table" maxlength="32" placeholder="Название секции">' +
        '<select id="' + secId(id, 'mode') + '" class="input_option">' + opts + '</select>' +
        '<span class="awg-list-x" title="Закрыть" onclick="closeListModal();">&times;</span></div>' +
        '<table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable">' + rows + '</table>' +
        '<div class="awg-list-foot"><input type="button" class="button_gen" value="Готово" onclick="closeListModal();">' +
        '<input type="button" class="button_gen" value="Удалить секцию" onclick="deleteSection(\'' + id + '\');">' +
        '<span>Изменения сохраняются кнопкой «Применить» на странице.</span></div></div></div>';
}
// Dialog for one section (in a browser) and its values.
function buildSection(id){
    var dom = typeof document.createElement === 'function';
    var cont = document.getElementById('list_modals_user');
    if(dom && cont){
        var tmp = document.createElement('div');
        tmp.innerHTML = sectionModalHtml(id);
        cont.appendChild(tmp.firstChild);
    }
    var pre = 'awg_sec_' + id + '_';
    setVal(secId(id, 'name'), custom_settings[pre + 'name'] || ('Секция ' + id.slice(1)));
    var mode = custom_settings[pre + 'mode'];
    setVal(secId(id, 'mode'), MODE_NAMES[mode] ? mode : 'vpn');
    var stun = custom_settings[pre + 'tunnel'];
    setVal(secId(id, 'tunnel'), allTunnels().indexOf(stun) >= 0 ? stun : 't0');
    SECTION_KINDS.forEach(function(f){ setVal(secId(id, f), custom_settings[pre + f] || ''); });
    if(dom && cont) SECTION_KINDS.forEach(function(f){ initTagList(secId(id, f), listOpts(f)); });
}
function loadUserSections(){
    userSections = [];
    removedSections = [];
    String(custom_settings.awg_sections || '').split(',').forEach(function(id){
        id = id.trim();
        if(/^c\d+$/.test(id) && userSections.indexOf(id) < 0) userSections.push(id);
    });
    userSections.forEach(buildSection);
    renderSectionRows();
}
function renderSectionRows(){
    var tb = document.getElementById('list_rows_user');
    if(!tb) return;
    tb.innerHTML = userSections.map(function(id){
        var mode = getVal(secId(id, 'mode')) || 'vpn';
        var via = mode === 'vpn' && extraTunnels.length ? ' · ' + escHtml(tunnelName(getVal(secId(id, 'tunnel')) || 't0')) : '';
        return '<tr id="list_row_' + id + '"><th width="30%">' + escHtml(getVal(secId(id, 'name')) || ('Секция ' + id.slice(1))) +
            '<br><span style="font-weight:normal; font-size:11px; color:#888;">' + (MODE_NAMES[mode] || '') + via + '</span></th>' +
            '<td><span id="list_sum_' + id + '" class="awg-list-sum">' + escHtml(listSummary(id)) + '</span></td>' +
            '<td width="110" style="text-align:center;"><input type="button" class="button_gen" value="Настроить" onclick="openListModal(\'' + id + '\');"></td></tr>';
    }).join('');
}
function addSection(){
    var n = 0;
    userSections.concat(removedSections).forEach(function(id){ n = Math.max(n, parseInt(id.slice(1), 10) || 0); });
    var id = 'c' + (n + 1);
    custom_settings['awg_sec_' + id + '_name'] = 'Новая секция';
    custom_settings['awg_sec_' + id + '_mode'] = 'direct';
    userSections.push(id);
    buildSection(id);
    renderSectionRows();
    openListModal(id);
    var nm = document.getElementById(secId(id, 'name'));
    if(nm && nm.select) nm.select();
}
function deleteSection(id){
    if(!confirm('Удалить секцию «' + (getVal(secId(id, 'name')) || id) + '»?\nОна пропадёт после «Применить».')) return;
    closeListModal();
    userSections = userSections.filter(function(x){ return x !== id; });
    removedSections.push(id);
    var m = document.getElementById('list_modal_' + id);
    if(m && m.parentNode) m.parentNode.removeChild(m);
    renderSectionRows();
}
function saveUserSections(){
    // "none", not "": an empty value might not reach custom_settings.txt
    custom_settings.awg_sections = userSections.join(',') || 'none';
    userSections.forEach(function(id){
        var pre = 'awg_sec_' + id + '_';
        custom_settings[pre + 'name'] = (getVal(secId(id, 'name')) || ('Секция ' + id.slice(1))).replace(/[,;]/g, ' ');
        custom_settings[pre + 'mode'] = getVal(secId(id, 'mode')) || 'vpn';
        var st = getVal(secId(id, 'tunnel'));
        custom_settings[pre + 'tunnel'] = allTunnels().indexOf(st) >= 0 ? st : 't0';
        SECTION_KINDS.forEach(function(f){ custom_settings[pre + f] = getVal(secId(id, f)); });
    });
    removedSections.forEach(function(id){
        ['name', 'mode', 'tunnel'].concat(SECTION_KINDS).forEach(function(f){ custom_settings['awg_sec_' + id + '_' + f] = ''; });
    });
}

// One line per section for the compact "Lists" table.
function listSummary(sid){
    var svc = [], n = {domains: 0, ips: 0, urls: 0, files: 0};
    var fields = sectionFields(sid);
    for(var i = 0; i < fields.length; i++){
        var v = getVal(fields[i][0]);
        var items = v ? v.split(',').map(function(x){ return x.trim(); }).filter(function(x){ return x; }) : [];
        if(fields[i][1] === 'geoip' || fields[i][1] === 'geosite'){
            for(var j = 0; j < items.length; j++) if(svc.indexOf(items[j]) < 0) svc.push(items[j]);
        } else {
            n[fields[i][1]] += items.length;
        }
    }
    var parts = [];
    if(svc.length) parts.push(svc.slice(0, 6).join(', ') + (svc.length > 6 ? ' и ещё ' + (svc.length - 6) : ''));
    if(n.domains) parts.push('доменов: ' + n.domains);
    if(n.ips) parts.push('адресов: ' + n.ips);
    if(n.urls) parts.push('ссылок: ' + n.urls);
    if(n.files) parts.push('файлов: ' + n.files);
    return parts.join(' · ') || 'пусто';
}
function updateListSummaries(){
    ['vpn', 'direct', 'block'].forEach(function(m){
        var el = document.getElementById('list_sum_' + m);
        if(el) el.textContent = listSummary(m);
    });
    renderSectionRows();
}
var openListMode = '';
function openListModal(mode){
    closeListModal();
    openListMode = mode;
    document.getElementById('list_modal_' + mode).style.display = 'flex';
}
function closeListModal(){
    if(openListMode) document.getElementById('list_modal_' + openListMode).style.display = 'none';
    openListMode = '';
    updateListSummaries();
}

function loadGeoSettings(){
    for(var i = 0; i < LIST_UI.length; i++) setVal(LIST_UI[i][0], custom_settings[LIST_UI[i][1]] || '');
    var iv = custom_settings.awg_geo_update_interval || (custom_settings.awg_geo_autoupdate === '1' ? '1d' : 'off');
    document.getElementById('geo_update_interval').value = iv;
    document.getElementById('lists_via_vpn').checked = (custom_settings.awg_lists_via_vpn === '1');
    loadUserSections();
    updateListSummaries();
}

function updateGeoLists(){
    var btn = document.getElementById('btn_geo_update');
    var msg = (btn && btn.value === 'Скачать списки')
        ? 'Скачать выбранные списки GeoIP и доменов?'
        : 'Перекачать выбранные списки GeoIP и доменов?';
    if(!confirm(msg + '\nСохраните настройки перед этим, если меняли выбор сервисов.')) return;
    runOp('awgupdategeo', 'Обновление гео-списков', 'Скачиваем выбранные списки GeoIP/GeoSite...', 300, 'always');
}

function fetchDhcpClients(){
    var xhr = new XMLHttpRequest();
    xhr.open('GET', '/appGet.cgi?hook=get_clientlist()&_=' + Date.now(), true);
    xhr.onload = function(){
        if(xhr.status === 200){
            try {
                var data = JSON.parse(xhr.responseText);
                var cl = data.get_clientlist || data;
                var lines = [];
                for(var key in cl){
                    if(!cl.hasOwnProperty(key)) continue;
                    var c = cl[key];
                    // Merlin keys get_clientlist() by MAC and marks currently-connected
                    // devices with isOnline -- skip stale entries for devices that
                    // haven't been seen on the LAN in a while, otherwise the picker
                    // fills up with long-gone clients.
                    if(c && typeof c === 'object' && c.ip && String(c.isOnline) === '1'){
                        lines.push({ip: c.ip, name: c.name || c.nickName || key, mac: key});
                    }
                }
                if(lines.length > 0){
                    showClientPicker(lines);
                } else {
                    fetchDhcpLeases();
                }
            } catch(e){
                fetchDhcpLeases();
            }
        } else {
            fetchDhcpLeases();
        }
    };
    xhr.onerror = function(){ fetchDhcpLeases(); };
    xhr.send();
}

function fetchDhcpLeases(){
    var xhr = new XMLHttpRequest();
    xhr.open('GET', '/update_clients.asp?_=' + Date.now(), true);
    xhr.onload = function(){
        if(xhr.status === 200){
            var lines = [];
            var text = xhr.responseText;
            // формат dnsmasq.leases: expiry mac ip hostname clientid
            var rows = text.match(/\d+\.\d+\.\d+\.\d+/g);
            if(rows){
                // Разбираем построчно IP + имя хоста
                var rawLines = text.split('\n');
                for(var i = 0; i < rawLines.length; i++){
                    var parts = rawLines[i].trim().split(/\s+/);
                    if(parts.length >= 4 && parts[2].match(/^\d+\.\d+\.\d+\.\d+$/)){
                        lines.push({ip: parts[2], name: parts[3] === '*' ? parts[1] : parts[3], mac: parts[1]});
                    }
                }
            }
            if(lines.length > 0){
                showClientPicker(lines);
            } else {
                var input = prompt('Введите IP устройств для добавления (через запятую):');
                if(input) addManualIPs(input);
            }
        }
    };
    xhr.onerror = function(){
        var input = prompt('Введите IP устройств для добавления (через запятую):');
        if(input) addManualIPs(input);
    };
    xhr.send();
}

function showClientPicker(clients){
    var msg = 'Устройства DHCP:\n\n';
    for(var i = 0; i < clients.length; i++){
        msg += (i+1) + ') ' + clients[i].ip + ' — ' + clients[i].name + '\n';
    }
    msg += '\nВведите номера (например 1,3,5) или IP напрямую:';
    var input = prompt(msg);
    if(!input) return;

    var items = input.split(',');
    for(var i = 0; i < items.length; i++){
        var v = items[i].trim();
        var num = parseInt(v);
        if(!isNaN(num) && num >= 1 && num <= clients.length){
            var c = clients[num - 1];
            addClientRow(c.ip, c.name, 'vpn_all', c.mac);
        } else if(v.match(/^\d+\.\d+\.\d+\.\d+$/)){
            addClientRow(v, '', 'vpn_all');
        }
    }
}

function addManualIPs(input){
    var ips = input.split(',');
    for(var i = 0; i < ips.length; i++){
        var ip = ips[i].trim();
        if(ip) addClientRow(ip, '', 'vpn_all');
    }
}

function awgAction(action){
    if(action === 'awgstart' && !confirm('Запустить туннель AmneziaWG?')) return;
    var badge = document.getElementById('awg_badge');
    var isStop = action === 'awgstop';
    badge.className = 'awg-status connecting';
    badge.innerHTML = isStop ? '&#9679; Остановка...' : '&#9679; Подключение...';
    var titles = {awgstart: 'Запуск AmneziaWG', awgstop: 'Остановка AmneziaWG', awgrestart: 'Перезапуск AmneziaWG'};
    var msgs = {awgstart: 'Поднимаем туннель и ждём рукопожатия с сервером...',
                awgstop: 'Останавливаем туннель...', awgrestart: 'Перезапускаем туннель...'};
    runOp(action, titles[action], msgs[action], 150);
}

function refreshStatus(){
    fetchStatus(function(s){ if(s) updateStatusUI(s); else setOfflineUI(); });
}

function updateStatusUI(s){
    var badge = document.getElementById('awg_badge');
    var info = document.getElementById('awg_info');
    var peers = document.getElementById('awg_peers');
    var logbox = document.getElementById('awg_log');

    updateDohStatus(s);
    updateTunnelStatus(s);
    if(s.version){
        currentVersion = s.version;
        document.getElementById('awg_version_info').textContent = 'v' + s.version;
    }
    // The router decides (its own clock, threshold from RekeyAfterTime) and
    // refreshes the status every minute. The browser's clock is not used:
    // comparing it with a handshake time from a stale file showed "no
    // connection" for working tunnels.
    var fresh = s.link === 'up';
    var hint = '';
    var proto = s.awg_protocol ? 'AmneziaWG ' + s.awg_protocol : 'AmneziaWG';
    if(s.running && s.link === 'nodata'){
        // A handshake proves only S1/S2, H1/H2 and I1-I5; the data packets use S3/S4 and H3/H4.
        badge.className = 'awg-status connecting';
        badge.innerHTML = '&#9679; Рукопожатие есть, трафик не идёт';
        hint = 'Сервер отвечает на рукопожатие, но данные через туннель не проходят. Обычно не совпадают S3/S4 или H3/H4, ' +
            'либо на сервере другая версия AmneziaWG (конфиг рассчитан на ' + proto + ').';
        document.getElementById('btn_start').style.display = 'none';
        document.getElementById('btn_stop').style.display = '';
        document.getElementById('btn_restart').style.display = '';
    } else if(s.running && fresh){
        badge.className = 'awg-status running';
        badge.innerHTML = '&#9679; Подключено';
        document.getElementById('btn_start').style.display = 'none';
        document.getElementById('btn_stop').style.display = '';
        document.getElementById('btn_restart').style.display = '';
    } else if(s.running){
        // Interface is up but there is no recent handshake with the server
        badge.className = 'awg-status connecting';
        badge.innerHTML = '&#9679; Нет связи с сервером';
        hint = 'Сервер не отвечает на рукопожатие. Проверьте адрес сервера и ключи. Конфиг рассчитан на ' + proto +
            ': версия AmneziaWG на сервере и параметры Jc, Jmin, Jmax, S1-S4, H1-H4, I1-I5 должны совпадать с сервером.';
        document.getElementById('btn_start').style.display = 'none';
        document.getElementById('btn_stop').style.display = '';
        document.getElementById('btn_restart').style.display = '';
    } else {
        badge.className = 'awg-status stopped';
        badge.innerHTML = '&#9679; Остановлен';
        document.getElementById('btn_start').style.display = '';
        document.getElementById('btn_stop').style.display = 'none';
        document.getElementById('btn_restart').style.display = 'none';
    }

    var hintEl = document.getElementById('awg_link_hint');
    hintEl.textContent = hint;
    hintEl.style.display = hint ? '' : 'none';

    info.innerHTML = '';
    if(s.interface_addr) info.innerHTML += 'Адрес: ' + escHtml(s.interface_addr) + '<br>';
    if(s.awg_protocol) info.innerHTML += 'Протокол конфига: ' + escHtml(proto) + '<br>';
    if(s.public_key) info.innerHTML += 'Публичный ключ: ' + escHtml(s.public_key.substring(0,12)) + '...<br>';
    if(s.listen_port) info.innerHTML += 'Порт прослушивания: ' + escHtml(s.listen_port) + '<br>';

    var html = '';
    if(s.peers && s.peers.length > 0){
        for(var i = 0; i < s.peers.length; i++){
            var p = s.peers[i];
            html += '<tr>';
            html += '<td>' + escHtml(p.endpoint || '-') + '</td>';
            html += '<td>' + escHtml(p.allowed_ips || '-') + '</td>';
            html += '<td>' + escHtml(p.transfer_rx || '0 B') + ' / ' + escHtml(p.transfer_tx || '0 B') + '</td>';
            html += '<td>' + escHtml(p.latest_handshake || 'никогда') + '</td>';
            html += '</tr>';
        }
    }
    peers.innerHTML = html;

    if(s.log) logbox.textContent = s.log;

    // Информация о маршрутах
    var rulesEl = document.getElementById('awg_active_rules');
    if(s.running){
        var infoParts = [];
        if(s.device_rules > 0) infoParts.push('устройств с правилами: ' + s.device_rules);
        if(s.geo_cidrs > 0) infoParts.push('GeoIP-диапазонов: ' + s.geo_cidrs);
        if(s.geo_domains > 0) infoParts.push('доменов: ' + s.geo_domains);
        if(s.ipset_count > s.geo_cidrs) infoParts.push('IP из DNS: ' + (s.ipset_count - s.geo_cidrs));
        if(s.direct_entries > 0) infoParts.push('напрямую: ' + s.direct_entries);
        if(s.block_entries > 0) infoParts.push('блокируется: ' + s.block_entries);
        rulesEl.innerHTML = infoParts.join(' &middot; ') || 'нет активных правил';
        rulesEl.style.color = '#93E7FF';
    } else {
        rulesEl.innerHTML = '';
    }

    // Обновление текста кнопки гео-списков в зависимости от наличия базы
    var geoBtn = document.getElementById('btn_geo_update');
    if(geoBtn){
        if(s.geo_downloaded){
            geoBtn.value = 'Обновить сейчас';
        } else {
            geoBtn.value = 'Скачать списки';
            geoBtn.style.fontWeight = 'bold';
        }
    }
}

function setOfflineUI(){
    var badge = document.getElementById('awg_badge');
    badge.className = 'awg-status stopped';
    badge.innerHTML = '&#9679; Остановлен';
    document.getElementById('btn_start').style.display = '';
    document.getElementById('btn_stop').style.display = 'none';
    document.getElementById('btn_restart').style.display = 'none';
}

function copyLog(){
    var logEl = document.getElementById('awg_log');
    var text = logEl ? logEl.textContent : '';
    var btn = document.getElementById('btn_copy_log');
    function report(ok){
        if(!btn) return;
        var old = btn.value;
        btn.value = ok ? 'Скопировано!' : 'Не удалось скопировать';
        setTimeout(function(){ btn.value = old; }, 2000);
    }
    function fallbackCopy(){
        var ta = document.createElement('textarea');
        ta.value = text;
        ta.style.position = 'fixed';
        ta.style.top = '0';
        ta.style.left = '0';
        ta.style.opacity = '0';
        document.body.appendChild(ta);
        ta.focus();
        ta.select();
        var ok = false;
        try { ok = document.execCommand('copy'); } catch(e){ ok = false; }
        document.body.removeChild(ta);
        report(ok);
    }
    // Merlin's web UI usually runs on plain http:// on the LAN, where the
    // Clipboard API is unavailable (secure-context only) -- try it as a
    // progressive enhancement, but the execCommand fallback is what
    // actually works in the common case.
    if(navigator.clipboard && navigator.clipboard.writeText){
        navigator.clipboard.writeText(text).then(function(){ report(true); }, fallbackCopy);
    } else {
        fallbackCopy();
    }
}


// ---- AmneziaVPN vpn:// shares (the app: "Share" -> tab "Connection", format "For the
// AmneziaVPN app"; labels from amnezia-client 5.1.1.10): vpn:// + base64url of a Qt
// qCompress blob (4-byte size hint + zlib), or of the JSON itself. The AWG
// config is in containers[].awg.last_config (a JSON string); the client builds
// the tunnel from its fields (client_priv_key, client_ip, server_pub_key,
// psk_key, hostName/port, mtu, the AWG keys), so the .conf is rebuilt from them.
var AWG_LINK_KEYS = ['Jc', 'Jmin', 'Jmax', 'S1', 'S2', 'S3', 'S4', 'H1', 'H2', 'H3', 'H4', 'I1', 'I2', 'I3', 'I4', 'I5',
    'HeaderProtectionKey', 'ContentPaddingAddition', 'RekeyAfterTime', 'RekeyTimeout', 'RejectAfterTime',
    'KeepaliveTimeout', 'MaxHandshakeAttempts', 'RandomTrailers', 'DisableCookies'];
function decodeVpnPayload(text){
    var t = String(text || '').trim();
    if(t.charAt(0) === '{') return Promise.resolve(t);
    var b64 = t.replace(/vpn:\/\//g, '').replace(/[^A-Za-z0-9_-]/g, '').replace(/-/g, '+').replace(/_/g, '/');
    while(b64.length % 4) b64 += '=';
    var bin;
    try { bin = atob(b64); } catch(e){ return Promise.reject(new Error('base64')); }
    var bytes = new Uint8Array(bin.length);
    for(var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    var raw = function(){ return new TextDecoder().decode(bytes); };
    // the 4-byte size hint is ignored (subscription keys carry a fake one)
    if(typeof DecompressionStream !== 'function' || bytes.length < 7 || bytes[4] !== 0x78) return Promise.resolve(raw());
    var stream = new Blob([bytes.slice(4)]).stream().pipeThrough(new DecompressionStream('deflate'));
    return new Response(stream).text().catch(raw);
}
// Amnezia JSON -> {conf, name} or {error}
function amneziaJsonToConf(j){
    if(!j || typeof j !== 'object') return {error: 'Это не ссылка AmneziaVPN.'};
    if(j.userName || j.password || (j.port && +j.port > 0))
        return {error: 'Это ссылка «Поделиться полным доступом к серверу и VPN»: в ней логин и пароль к серверу, а не настройки подключения. ' +
            'Она не сохранена. В AmneziaVPN откройте «Поделиться» → вкладка «Соединение», формат подключения «Для приложения AmneziaVPN» и вставьте ту ссылку.'};
    if(j.auth_data || j.api_key || j.api_config || (j.config_version && !j.containers))
        return {error: 'Это ключ подписки Amnezia Premium / Free, а не конфигурация: роутер не может получить по нему настройки. ' +
            'В приложении AmneziaVPN откройте подписку, раздел «Конфигурационные файлы — для настройки роутера», ' +
            'скачайте .conf на нужную страну и импортируйте его кнопкой «Импорт конфига». ' +
            'Ссылка vpn:// бывает только у своего сервера: в AmneziaVPN «Поделиться» → вкладка «Соединение», формат подключения «Для приложения AmneziaVPN».'};
    if(j.format_version && +j.format_version > 1) return {error: 'Ссылка из более новой версии AmneziaVPN (format_version ' + j.format_version + ').'};
    var conts = j.containers || [];
    var pick = null, i;
    for(i = 0; i < conts.length && !pick; i++) if(conts[i].container === j.defaultContainer) pick = conts[i];
    ['amnezia-awg2', 'amnezia-awg', 'amnezia-wireguard'].forEach(function(n){
        if(pick && (pick.awg || pick.wireguard)) return;
        for(var k = 0; k < conts.length; k++) if(conts[k].container === n){ pick = conts[k]; break; }
    });
    var proto = pick && (pick.awg || pick.wireguard);
    if(!proto) return {error: 'В ссылке нет AmneziaWG или WireGuard (возможно, это OpenVPN или XRay: роутер их не поддерживает).'};
    if(!proto.last_config) return {error: 'В ссылке нет настроек подключения (last_config).'};
    var lc;
    try { lc = typeof proto.last_config === 'string' ? JSON.parse(proto.last_config) : proto.last_config; }
    catch(e){ return {error: 'Не удалось прочитать last_config.'}; }
    var host = lc.cascade_endpoint || lc.hostName || j.hostName;
    var port = lc.cascade_port || lc.port || proto.port;
    if(!lc.client_priv_key || !lc.server_pub_key || !host || !port)
        return {error: 'В ссылке нет ключей или адреса сервера.'};
    var addr = String(lc.client_ip || '').trim();
    if(addr && addr.indexOf('/') < 0) addr += '/32';
    var dns = [j.dns1, j.dns2].filter(function(d){ return d && /^\d{1,3}(\.\d{1,3}){3}$/.test(d); });
    var L = ['[Interface]', 'PrivateKey = ' + lc.client_priv_key];
    if(addr) L.push('Address = ' + addr);
    if(dns.length) L.push('DNS = ' + dns.join(', '));
    if(lc.mtu) L.push('MTU = ' + lc.mtu);
    AWG_LINK_KEYS.forEach(function(k){
        var v = (lc[k] !== undefined && lc[k] !== '') ? lc[k] : proto[k];
        if(v !== undefined && v !== '' && v !== null) L.push(k + ' = ' + v);
    });
    L.push('', '[Peer]', 'PublicKey = ' + lc.server_pub_key);
    if(lc.psk_key) L.push('PresharedKey = ' + lc.psk_key);
    var allowed = lc.allowed_ips && lc.allowed_ips.length ? lc.allowed_ips : ['0.0.0.0/0', '::/0'];
    L.push('AllowedIPs = ' + (allowed.join ? allowed.join(', ') : allowed));
    L.push('Endpoint = ' + (String(host).indexOf(':') >= 0 ? '[' + host + ']' : host) + ':' + port);
    if(lc.persistent_keep_alive) L.push('PersistentKeepalive = ' + lc.persistent_keep_alive);
    var conf = L.join('\n') + '\n';
    if(conf.indexOf('$') >= 0) return {error: 'В ссылке остались незаполненные шаблоны ($...): это не готовая конфигурация.'};
    return {conf: conf, name: j.description || j.hostName || ''};
}
// onConf(conf, name): where the rebuilt .conf goes (the form by default);
// inputId: the link field to clear.
function importVpnLink(text, onConf, inputId){
    inputId = inputId || 'vpn_link';
    if(!String(text || '').trim()){ alert('Вставьте ссылку vpn://'); return Promise.resolve(false); }
    return decodeVpnPayload(text).then(function(json){
        var j;
        try { j = JSON.parse(json); } catch(e){ throw new Error('json'); }
        var r = amneziaJsonToConf(j);
        setVal(inputId, '');
        if(r.error){ alert(r.error); return false; }
        (onConf || parseConfig)(r.conf, r.name);
        return true;
    }).catch(function(){
        setVal(inputId, '');
        alert('Не удалось разобрать ссылку: нужна ссылка vpn:// из «Поделиться» в AmneziaVPN или файл .conf.');
        return false;
    });
}

function importConfig(onConf){
    var fileInput = document.getElementById('awg_config_file');
    if(!fileInput){
        fileInput = document.createElement('input');
        fileInput.type = 'file';
        fileInput.id = 'awg_config_file';
        fileInput.accept = '.conf,.txt,.vpn,.json';
        fileInput.style.display = 'none';
        document.body.appendChild(fileInput);
    }
    fileInput.value = '';
    fileInput.onchange = function(){
        if(!fileInput.files || !fileInput.files[0]) return;
        var reader = new FileReader();
        reader.onload = function(e){
            var t = String(e.target.result || '');
            // .vpn files and Amnezia JSON hold a vpn:// share, not a .conf
            if(/^\s*(vpn:\/\/|\{)/.test(t) || !/\[Interface\]/i.test(t)) importVpnLink(t, onConf);
            else (onConf || parseConfig)(t, '');
        };
        reader.readAsText(fileInput.files[0]);
    };
    fileInput.click();
}

// .conf text -> {fields: {element id: value}, unknown: [keys the router does not use]}
function confToFields(text){
    var fields = {}, lines = String(text || '').split(/\r?\n/);
    var section = '', unknown = [];
    for(var i = 0; i < lines.length; i++){
        var line = lines[i].trim();
        if(!line || line.charAt(0) === '#' || line.charAt(0) === ';') continue;
        var sec = line.match(/^\[(\w+)\]$/);
        if(sec){ section = sec[1].toLowerCase(); continue; }
        var eq = line.indexOf('=');
        if(eq < 1) continue;
        // Ported from advocdiaboly/asuswrt-merlin-amneziawg@fbf595e (Dmitry Fomin):
        // keys are case-insensitive.
        var key = line.slice(0, eq).trim().toLowerCase();
        var val = line.slice(eq + 1).trim();
        var map = section === 'interface' ? CONF_IFACE_KEYS : (section === 'peer' ? CONF_PEER_KEYS : null);
        if(!map) continue;
        if(map[key]){
            if(key === 'randomtrailers' || key === 'disablecookies') val = normBool(val);
            fields[map[key]] = val;
        } else if(unknown.indexOf(key) === -1){
            unknown.push(key);
        }
    }
    return {fields: fields, unknown: unknown};
}

function parseConfig(text){
    if(!text) return;
    // Clear everything an import can set: a 2.0 config must not inherit 3.0
    // fields left over from an earlier import (mismatched handshake).
    var k, r = confToFields(text);
    for(k in CONF_IFACE_KEYS) setVal(CONF_IFACE_KEYS[k], '');
    for(k in CONF_PEER_KEYS) setVal(CONF_PEER_KEYS[k], '');
    for(k in r.fields) setVal(k, r.fields[k]);
    renderTunnelRows();
    updateDohVisibility();
    var note = r.unknown.length ? '\n\nНе используются роутером: ' + r.unknown.join(', ') : '';
    alert('Конфиг импортирован. Проверьте поля и нажмите «Применить».' + note);
}

// === Списки с добавлением/удалением пунктов (GeoIP, GeoSite, свои домены/IP) ===

function initTagList(fieldId, opts){
    opts = opts || {};
    var hidden = document.getElementById(fieldId);
    if(!hidden) return;

    var wrap = document.createElement('div');
    wrap.className = 'awg-taglist';
    hidden.parentNode.insertBefore(wrap, hidden);
    hidden.style.display = 'none';
    wrap.appendChild(hidden);

    var row = document.createElement('div');
    row.className = 'awg-taglist-row';
    wrap.appendChild(row);

    var input = document.createElement('input');
    input.type = 'text';
    input.className = 'input_25_table';
    input.placeholder = opts.placeholder || 'Введите значение...';
    row.appendChild(input);

    var addBtn = document.createElement('input');
    addBtn.type = 'button';
    addBtn.className = 'button_gen';
    addBtn.value = '+ Добавить';
    row.appendChild(addBtn);

    var sugBox = document.createElement('div');
    sugBox.className = 'awg-ac-list';
    wrap.appendChild(sugBox);

    var chipsBox = document.createElement('div');
    chipsBox.className = 'awg-chips';
    wrap.appendChild(chipsBox);

    var errBox = document.createElement('div');
    errBox.className = 'awg-taglist-error';
    errBox.style.display = 'none';
    wrap.appendChild(errBox);
    var errTimer = null;
    function showError(msg){
        errBox.textContent = msg;
        errBox.style.display = 'block';
        clearTimeout(errTimer);
        errTimer = setTimeout(function(){ errBox.style.display = 'none'; }, 4000);
    }

    function getItems(){
        return hidden.value ? hidden.value.split(',').map(function(s){ return s.trim(); }).filter(function(s){ return s; }) : [];
    }
    function setItems(items){
        hidden.value = items.join(',');
        renderChips();
    }
    function renderChips(){
        var items = getItems();
        chipsBox.innerHTML = '';
        if(items.length === 0){
            var empty = document.createElement('span');
            empty.className = 'awg-chips-empty';
            empty.textContent = 'Список пуст';
            chipsBox.appendChild(empty);
            return;
        }
        items.forEach(function(item){
            var chip = document.createElement('span');
            chip.className = 'awg-chip';
            chip.appendChild(document.createTextNode(item));
            var x = document.createElement('span');
            x.className = 'awg-chip-remove';
            x.innerHTML = '&times;';
            x.title = 'Удалить';
            x.onclick = function(){ setItems(getItems().filter(function(v){ return v !== item; })); };
            chip.appendChild(x);
            chipsBox.appendChild(chip);
        });
    }
    function hideSug(){ sugBox.style.display = 'none'; }
    function showSug(){
        if(!opts.suggestions) return;
        var q = input.value.trim().toLowerCase();
        var existing = getItems();
        var list = typeof opts.suggestions === 'function' ? opts.suggestions() : opts.suggestions;
        var matches = (list || []).filter(function(s){
            return existing.indexOf(s) === -1 && (q.length === 0 || s.indexOf(q) !== -1);
        }).slice(0, 20);
        sugBox.innerHTML = '';
        if(matches.length === 0){ hideSug(); return; }
        matches.forEach(function(m){
            var d = document.createElement('div');
            d.textContent = m;
            d.onmousedown = function(e){ e.preventDefault(); input.value = m; addFromInput(); };
            sugBox.appendChild(d);
        });
        sugBox.style.display = 'block';
    }
    function addFromInput(){
        var v = input.value.trim();
        if(!opts.keepCase) v = v.toLowerCase();
        v = v.replace(/\s+/g, '');
        if(!v) return;
        if(opts.validate){
            var verr = opts.validate(v);
            if(verr){ showError(verr); return; }
        }
        // Reject unknown names against the known catalog instead of silently
        // saving a typo (e.g. "cloldflare") that only surfaces later as a
        // buried "not cached" warning in the log.
        if(opts.suggestions){
            var list = typeof opts.suggestions === 'function' ? opts.suggestions() : opts.suggestions;
            if(list && list.length > 0 && list.indexOf(v) === -1){
                showError('Неизвестное имя "' + v + '". Выберите вариант из списка ниже.');
                return;
            }
        }
        var items = getItems();
        if(items.indexOf(v) === -1){ items.push(v); setItems(items); }
        input.value = '';
        hideSug();
        input.focus();
    }
    addBtn.onclick = addFromInput;
    input.addEventListener('keydown', function(e){
        if(e.key === 'Enter'){ e.preventDefault(); addFromInput(); }
    });
    if(opts.suggestions){
        input.addEventListener('focus', showSug);
        input.addEventListener('input', showSug);
        input.addEventListener('blur', function(){ setTimeout(hideSug, 200); });
    }

    renderChips();
}
</script>
</head>
<body onload="initial();" onunload="clearInterval(statusTimer);">
<div id="TopBanner"></div>
<div id="Loading" class="popup_bg"></div>
<iframe name="hidden_frame" id="hidden_frame" src="about:blank" width="0" height="0" frameborder="0"></iframe>

<form method="post" name="form" id="ruleForm" action="/start_apply.htm" target="hidden_frame">
<input type="hidden" name="productid" value="<% nvram_get("productid"); %>">
<input type="hidden" name="current_page" value="">
<input type="hidden" name="next_page" value="">
<input type="hidden" name="modified" value="0">
<input type="hidden" name="action_mode" value="apply">
<input type="hidden" name="action_script" value="">
<input type="hidden" name="action_wait" value="15">
<input type="hidden" name="amng_custom" id="amng_custom" value="">

<table class="content" align="center" cellpadding="0" cellspacing="0">
<tr>
    <td width="17">&nbsp;</td>
    <td valign="top" width="202">
        <div id="mainMenu"></div>
        <div id="subMenu"></div>
    </td>
    <td valign="top">
        <div id="tabMenu" class="submenuBlock"></div>
        <table width="98%" border="0" align="left" cellpadding="0" cellspacing="0">
        <tr>
            <td valign="top">

            <!-- ==================== STATUS ==================== -->
            <table width="760px" border="0" cellpadding="4" cellspacing="0" bordercolor="#6b8fa3" class="FormTitle" id="FormTitle">
            <tr><td bgcolor="#4D595D" valign="top">
                <div>&nbsp;</div>
                <div class="formfonttitle" style="display:flex; align-items:center; gap:10px;">
                    <span style="font-size:20px; font-weight:bold; letter-spacing:1px;">AmneziaWG</span>
                    <span style="font-size:13px; font-weight:normal;">VPN-клиент</span>
                    <span id="awg_version_info" style="margin-left:auto; font-size:11px; opacity:0.6;"></span>
                    <span id="awg_update_btn" style="display:none;"></span>
                </div>
                <div style="margin:10px 0 10px 5px;" class="splitLine"></div>

                <!-- Status & Actions -->
                <table width="100%" border="0" cellpadding="4" cellspacing="0">
                <tr>
                    <th width="20%">Статус</th>
                    <td>
                        <span id="awg_badge" class="awg-status stopped">Остановлен</span>
                        &nbsp;&nbsp;
                        <input type="button" id="btn_start" class="button_gen awg-btn" value="Запустить" onclick="awgAction('awgstart');">
                        <input type="button" id="btn_stop" class="button_gen awg-btn" value="Остановить" style="display:none;" onclick="awgAction('awgstop');">
                        <input type="button" id="btn_restart" class="button_gen awg-btn" value="Перезапустить" style="display:none;" onclick="awgAction('awgrestart');">
                        <div id="awg_link_hint" style="display:none; font-size:11px; color:#fc0; margin-top:6px;"></div>
                    </td>
                </tr>
                <tr>
                    <th width="20%">Интерфейс</th>
                    <td><span id="awg_info">-</span></td>
                </tr>
                <tr>
                    <th width="20%">Автозапуск</th>
                    <td><label><input type="checkbox" id="awg_autostart" checked> Запускать туннель при загрузке роутера</label>
                        <span style="color:#888; font-size:11px;">(сохраняется кнопкой «Применить»)</span></td>
                </tr>
                </table>

                <!-- Peers Table -->
                <div class="awg-section">Подключенные пиры</div>
                <table width="100%" border="0" cellpadding="4" cellspacing="0" class="FormTable_table" id="awg_peers_table">
                <thead><tr>
                    <td width="25%">Адрес сервера</td>
                    <td width="25%">Разрешённые IP</td>
                    <td width="25%">Трафик (RX/TX)</td>
                    <td width="25%">Последнее рукопожатие</td>
                </tr></thead>
                <tbody id="awg_peers">
                    <tr><td colspan="4" style="text-align:center; color:#666;">Нет пиров</td></tr>
                </tbody>
                </table>

                <!-- ==================== CONNECTIONS ==================== -->
                <div class="awg-section" style="display:flex; align-items:center; justify-content:space-between;">
                    <span>Устройства и соединения</span>
                    <span>
                        <span id="conns_updated" style="font-size:11px; color:#888; font-weight:normal; text-transform:none; margin-right:8px;"></span>
                        <input type="button" class="button_gen" value="Обновить" onclick="refreshConns(true);" style="font-size:11px; padding:2px 10px; text-transform:none; font-weight:normal;">
                    </span>
                </div>
                <table width="100%" border="0" cellpadding="4" cellspacing="0" class="FormTable_table" id="awg_conns_table">
                <thead><tr>
                    <td width="24%">Устройство</td>
                    <td width="15%">Локальный IP</td>
                    <td width="17%">MAC</td>
                    <td width="11%">Через VPN</td>
                    <td width="11%">Напрямую</td>
                    <td width="12%">Трафик VPN</td>
                    <td width="10%"></td>
                </tr></thead>
                <tbody id="awg_conns">
                    <tr><td colspan="7" style="text-align:center; color:#666;">Нет данных: статистика собирается, пока туннель запущен</td></tr>
                </tbody>
                </table>
                <div style="color:#666; font-size:11px; margin-top:4px;">
                    Открытые соединения из таблицы соединений роутера. Видны адреса и порты, домены там не хранятся.
                </div>
                <div id="conns_modal" class="awg-list-modal" onclick="if(event.target === this) closeConnsModal();">
                <div class="awg-list-box">
                    <div class="awg-list-head"><span id="conns_modal_title">Куда обращается устройство</span>
                        <span class="awg-list-x" title="Закрыть" onclick="closeConnsModal();">&times;</span></div>
                    <table width="100%" border="0" cellpadding="4" cellspacing="0" class="FormTable_table">
                    <thead><tr><td width="32%">Адрес</td><td width="12%">Порт</td><td width="12%">Протокол</td><td width="14%">Соединений</td><td width="14%">Трафик</td><td width="16%" class="tun_only" style="display:none;">Сервер</td></tr></thead>
                    <tbody id="conns_modal_rows"></tbody>
                    </table>
                    <div class="awg-list-foot"><input type="button" class="button_gen" value="Закрыть" onclick="closeConnsModal();">
                        <span>Только соединения через VPN, до 15 адресов с наибольшим числом соединений.</span></div>
                </div>
                </div>

                <div style="margin:15px 0 10px 0;" class="splitLine"></div>

                <!-- ==================== CONFIG ==================== -->
                <div class="awg-section">Конфигурация</div>
                <div style="margin-bottom:8px;">
                    <input type="button" class="button_gen" value="Импорт конфига" onclick="importConfig();">
                    <span style="color:#AAA; margin-left:10px; font-size:12px;">Файл .conf или .vpn из клиента Amnezia VPN</span>
                    <div style="margin-top:6px;">
                        <input type="text" class="input_32_table" id="vpn_link" style="width:60%;" placeholder="Или вставьте ссылку vpn://..." autocomplete="off">
                        <input type="button" class="button_gen" value="Импорт ссылки" onclick="importVpnLink(getVal('vpn_link'));">
                    </div>
                </div>

                <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable">
                <thead><tr><td colspan="2">Интерфейс</td></tr></thead>
                <tr>
                    <th width="35%">Приватный ключ</th>
                    <td><input type="password" class="input_32_table" id="awg_privatekey" oninput="updateDohVisibility();" maxlength="64" autocomplete="off"></td>
                </tr>
                <tr>
                    <th>Адрес</th>
                    <td><input type="text" class="input_20_table" id="awg_address" maxlength="32" placeholder="10.7.0.2/24"></td>
                </tr>
                <tr>
                    <th>Порт прослушивания</th>
                    <td><input type="text" class="input_6_table" id="awg_listenport" maxlength="5" placeholder="51820"></td>
                </tr>
                <tr>
                    <th>DNS</th>
                    <td><input type="text" class="input_20_table" id="awg_dns" maxlength="64" placeholder="1.1.1.1">
                        <div style="color:#888; font-size:11px; margin-top:3px;">Только для справки: устройства в сети получают DNS роутера (dnsmasq).</div></td>
                </tr>
                <tr>
                    <th>MTU</th>
                    <td><input type="text" class="input_6_table" id="awg_mtu" maxlength="4" placeholder="1280"> <span style="color:#888; font-size:11px;">по умолчанию 1280</span></td>
                </tr>
                </table>

                <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable" style="margin-top:8px;">
                <thead><tr><td colspan="2">Пир</td></tr></thead>
                <tr>
                    <th width="35%">Публичный ключ</th>
                    <td><input type="text" class="input_32_table" id="awg_peer_pubkey" oninput="updateDohVisibility();" maxlength="64"></td>
                </tr>
                <tr>
                    <th>Общий ключ (PSK)</th>
                    <td><input type="password" class="input_32_table" id="awg_peer_psk" maxlength="64" autocomplete="off" placeholder="(опционально)"></td>
                </tr>
                <tr>
                    <th>Адрес сервера</th>
                    <td><input type="text" class="input_25_table" id="awg_peer_endpoint" oninput="updateDohVisibility();" maxlength="64" placeholder="server.example.com:51820"></td>
                </tr>
                <tr>
                    <th>Разрешённые IP</th>
                    <td><input type="text" class="input_25_table" id="awg_peer_allowedips" maxlength="128" placeholder="0.0.0.0/0"></td>
                </tr>
                <tr>
                    <th>Persistent Keepalive</th>
                    <td><input type="text" class="input_6_table" id="awg_peer_keepalive" maxlength="11" placeholder="25"> сек <span style="color:#888; font-size:11px;">число или диапазон, например 25-35</span></td>
                </tr>
                </table>

                <!-- ==================== OBFUSCATION ==================== -->
                <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable" style="margin-top:8px;">
                <thead><tr><td colspan="2">Обфускация AmneziaWG</td></tr></thead>
                <tr>
                    <th width="35%">Jc (кол-во мусорных пакетов)</th>
                    <td><input type="text" class="input_6_table" id="awg_jc" maxlength="5" placeholder="4"> (0-128)</td>
                </tr>
                <tr>
                    <th>Jmin (мин. размер мусора)</th>
                    <td><input type="text" class="input_6_table" id="awg_jmin" maxlength="5" placeholder="40"> байт</td>
                </tr>
                <tr>
                    <th>Jmax (макс. размер мусора)</th>
                    <td><input type="text" class="input_6_table" id="awg_jmax" maxlength="5" placeholder="70"> байт</td>
                </tr>
                <tr>
                    <th>S1 (паддинг инициализации)</th>
                    <td><input type="text" class="input_6_table" id="awg_s1" maxlength="5" placeholder="20"> байт</td>
                </tr>
                <tr>
                    <th>S2 (паддинг ответа)</th>
                    <td><input type="text" class="input_6_table" id="awg_s2" maxlength="5" placeholder="30"> байт</td>
                </tr>
                <tr>
                    <th>S3</th>
                    <td><input type="text" class="input_6_table" id="awg_s3" maxlength="5" placeholder="0"> байт</td>
                </tr>
                <tr>
                    <th>S4</th>
                    <td><input type="text" class="input_6_table" id="awg_s4" maxlength="5" placeholder="0"> байт</td>
                </tr>
                <tr>
                    <th>H1 (заголовок инициализации)</th>
                    <td><input type="text" class="input_25_table" id="awg_h1" maxlength="32" placeholder="1234567891"></td>
                </tr>
                <tr>
                    <th>H2 (заголовок ответа)</th>
                    <td><input type="text" class="input_25_table" id="awg_h2" maxlength="32" placeholder="1987654321"></td>
                </tr>
                <tr>
                    <th>H3 (заголовок cookie)</th>
                    <td><input type="text" class="input_25_table" id="awg_h3" maxlength="32" placeholder="1112223334"></td>
                </tr>
                <tr>
                    <th>H4 (заголовок данных)</th>
                    <td><input type="text" class="input_25_table" id="awg_h4" maxlength="32" placeholder="4445556667"></td>
                </tr>
                <tr>
                    <th>I1 (мусор инициализации)</th>
                    <td><input type="text" class="input_32_table" id="awg_i1" style="width:95%; font-size:11px;" maxlength="2048" placeholder="Заполняется автоматически при импорте конфига"></td>
                </tr>
                <tr>
                    <th>I2</th>
                    <td><input type="text" class="input_32_table" id="awg_i2" style="width:95%; font-size:11px;" maxlength="2048" placeholder="(опционально)"></td>
                </tr>
                <tr>
                    <th>I3</th>
                    <td><input type="text" class="input_32_table" id="awg_i3" style="width:95%; font-size:11px;" maxlength="2048" placeholder="(опционально)"></td>
                </tr>
                <tr>
                    <th>I4</th>
                    <td><input type="text" class="input_32_table" id="awg_i4" style="width:95%; font-size:11px;" maxlength="2048" placeholder="(опционально)"></td>
                </tr>
                <tr>
                    <th>I5</th>
                    <td><input type="text" class="input_32_table" id="awg_i5" style="width:95%; font-size:11px;" maxlength="2048" placeholder="(опционально)"></td>
                </tr>
                </table>

                <!-- ==================== AMNEZIAWG 3.0 ==================== -->
                <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable" style="margin-top:8px;">
                <thead><tr><td colspan="2">AmneziaWG 3.0 / 3.1 <span style="font-weight:normal; font-size:11px; color:#888;">опционально, оставьте пустым для серверов только с 2.0</span></td></tr></thead>
                <tr>
                    <th width="35%">Ключ защиты заголовков</th>
                    <td><input type="password" class="input_32_table" id="awg_header_protection_key" maxlength="64" autocomplete="off" placeholder="Заполняется автоматически при импорте конфига"></td>
                </tr>
                <tr>
                    <th>Доп. паддинг содержимого</th>
                    <td><input type="text" class="input_25_table" id="awg_content_padding" maxlength="16" placeholder="44-61"> байт</td>
                </tr>
                <tr>
                    <th>Пересоздание ключа через</th>
                    <td><input type="text" class="input_25_table" id="awg_rekey_after" maxlength="16" placeholder="104-121"> сек</td>
                </tr>
                <tr>
                    <th>Таймаут пересоздания ключа</th>
                    <td><input type="text" class="input_25_table" id="awg_rekey_timeout" maxlength="16" placeholder="5-8"> сек</td>
                </tr>
                <tr>
                    <th>Отклонение соединения через</th>
                    <td><input type="text" class="input_25_table" id="awg_reject_after" maxlength="16" placeholder="151-185"> сек</td>
                </tr>
                <tr>
                    <th>Таймаут keepalive</th>
                    <td><input type="text" class="input_25_table" id="awg_keepalive_timeout" maxlength="16" placeholder="9-16"> сек</td>
                </tr>
                <tr>
                    <th>Макс. попыток рукопожатия</th>
                    <td><input type="text" class="input_25_table" id="awg_max_handshake_attempts" maxlength="16" placeholder="16-21"></td>
                </tr>
                <tr>
                    <th>Random trailers (3.1)</th>
                    <td><select id="awg_random_trailers" class="input_option">
                            <option value="">не задано</option><option value="on">включено</option><option value="off">выключено</option>
                        </select>
                        <span style="color:#888; font-size:11px;">должно совпадать с сервером</span></td>
                </tr>
                <tr>
                    <th>Disable cookies (3.1)</th>
                    <td><select id="awg_disable_cookies" class="input_option">
                            <option value="">не задано</option><option value="on">включено</option><option value="off">выключено</option>
                        </select></td>
                </tr>
                </table>

                <!-- ==================== SERVERS ==================== -->
                <div class="awg-section">Серверы</div>
                <div style="color:#888; font-size:11px; margin-bottom:6px;">
                    Основной сервер настраивается выше. Дополнительные серверы работают одновременно с ним: устройствам
                    с политикой «VPN (всё)» и секциям «Через VPN» можно выбрать свой сервер. Если у сервера задан
                    резервный, при потере связи его трафик идёт через резервный и возвращается, когда связь восстановится
                    (проверка раз в минуту).
                </div>
                <table width="100%" border="0" cellpadding="4" cellspacing="0" class="FormTable_table" id="awg_tunnels_table">
                <thead><tr>
                    <td width="22%">Название</td>
                    <td width="24%">Адрес сервера</td>
                    <td width="20%">Статус</td>
                    <td width="18%">Резервный</td>
                    <td width="16%"></td>
                </tr></thead>
                <tbody id="awg_tunnel_rows"></tbody>
                </table>
                <div style="margin-top:6px;">
                    <input type="button" class="button_gen" value="+ Добавить сервер" onclick="addTunnel();">
                    <span style="color:#888; font-size:11px; margin-left:8px;">До 7 дополнительных серверов: .conf, файл .vpn или ссылка vpn://.</span>
                </div>
                <div id="tunnel_modal" class="awg-list-modal" onclick="if(event.target === this) closeTunnelModal();">
                <div class="awg-list-box">
                    <div class="awg-list-head"><span id="tun_modal_title">Сервер</span>
                        <span class="awg-list-x" title="Закрыть" onclick="closeTunnelModal();">&times;</span></div>
                    <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable">
                    <tr>
                        <th width="22%">Название</th>
                        <td><input type="text" class="input_20_table" id="tun_modal_name" maxlength="32"></td>
                    </tr>
                    <tr>
                        <th>Импорт</th>
                        <td>
                            <input type="button" class="button_gen" value="Файл .conf / .vpn" onclick="importConfig(tunnelModalSetConf);">
                            <div style="margin-top:6px;">
                                <input type="text" class="input_32_table" id="tun_modal_link" style="width:60%;" placeholder="Или вставьте ссылку vpn://..." autocomplete="off">
                                <input type="button" class="button_gen" value="Импорт ссылки" onclick="importVpnLink(getVal('tun_modal_link'), tunnelModalSetConf, 'tun_modal_link');">
                            </div>
                        </td>
                    </tr>
                    <tr>
                        <th>Конфиг</th>
                        <td>
                            <textarea id="tun_modal_conf" rows="16" spellcheck="false" autocomplete="off"
                                style="width:97%; font-family:monospace; font-size:11px; background:#475A5F; color:#fff; border:1px solid #929EA1;"
                                placeholder="[Interface]&#10;PrivateKey = ...&#10;Address = 10.8.1.2/32&#10;Jc = 4&#10;...&#10;&#10;[Peer]&#10;PublicKey = ...&#10;Endpoint = server.example.com:51820&#10;AllowedIPs = 0.0.0.0/0"></textarea>
                            <div style="color:#666; font-size:11px; margin-top:3px;">Формат .conf из AmneziaVPN / AmneziaWG, версии 1.0-3.1. Table, PostUp и подобные строки роутер не использует.</div>
                        </td>
                    </tr>
                    </table>
                    <div class="awg-list-foot"><input type="button" class="button_gen" value="Готово" onclick="applyTunnelModal();">
                        <input type="button" class="button_gen" value="Отмена" onclick="closeTunnelModal();">
                        <span>Изменения сохраняются кнопкой «Применить» на странице.</span></div>
                </div>
                </div>

                <!-- ==================== ROUTING ==================== -->
                <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable" style="margin-top:8px;">
                <thead><tr><td colspan="2">Политика маршрутизации</td></tr></thead>
                <tr>
                    <th width="35%">Политика по умолчанию</th>
                    <td>
                        <select id="default_policy" class="input_option" onchange="updateGeoVisibility();"
                                style="font-size:13px; font-weight:bold;">
                            <option value="direct">Напрямую (без VPN)</option>
                            <option value="vpn_all">VPN — весь трафик</option>
                            <option value="vpn_geo">VPN — только гео</option>
                        </select>
                        <span style="color:#666; font-size:11px; margin-left:8px;">Для устройств, не указанных ниже</span>
                        <span id="awg_active_rules" style="margin-left:12px; color:#666; font-size:11px;"></span>
                    </td>
                </tr>
                <tr class="tun_only" style="display:none;">
                    <th>Сервер для «VPN (всё)»</th>
                    <td><select id="default_tunnel" class="input_option tun_select"><option value="t0">Основной</option></select>
                        <span style="color:#666; font-size:11px; margin-left:8px;">для политики по умолчанию и устройств без своего выбора</span></td>
                </tr>
                </table>

                <div class="awg-section">Правила устройств</div>
                <div style="color:#888; font-size:11px; margin-bottom:6px;">
                    Устройства, добавленные из списка DHCP, привязываются по MAC-адресу -- правило
                    продолжит работать, даже если DHCP выдаст устройству другой IP. Вручную введённые
                    IP без MAC остаются привязаны к IP и могут "потеряться" при смене адреса.
                </div>
                <table width="100%" border="0" cellpadding="4" cellspacing="0" class="FormTable_table" id="awg_client_table">
                <thead><tr>
                    <td width="18%">IP-адрес</td>
                    <td width="20%">MAC-адрес</td>
                    <td width="20%">Название устройства</td>
                    <td width="27%">Политика</td>
                    <td width="18%" class="tun_only" style="display:none;">Сервер</td>
                    <td width="15%">Действие</td>
                </tr></thead>
                <tbody id="awg_client_rows">
                </tbody>
                </table>
                <div style="margin-top:6px;">
                    <input type="button" class="button_gen" value="+ Добавить устройство" onclick="addClientRow('','','vpn_all');">
                    <input type="button" class="button_gen" value="+ Из списка DHCP" onclick="fetchDhcpClients();" style="margin-left:6px;">
                </div>

                <!-- ==================== GEO ROUTING ==================== -->
                <div id="geo_section" style="display:none;">

                <div style="border:1px solid #55666b; border-radius:4px; padding:10px 14px; margin-top:10px; font-size:12px; color:#ccc;">
                    <b>DNS устройств перехватывается.</b> Пока туннель запущен, обычные DNS-запросы всех устройств (порт 53)
                    уходят на роутер (<% nvram_get("lan_ipaddr"); %>), даже если у устройства указан другой DNS. DoT, DoQ и DNS по
                    IPv6 отклоняются, а известным DoH-серверам, Firefox и iCloud Private Relay роутер отвечает «нет такого домена»,
                    поэтому браузеры и телефоны сами переходят на DNS роутера. Настраивать устройства не нужно.<br>
                    <span style="color:#fc0;">Исключение:</span> если в браузере вручную включён «Безопасный DNS» с малоизвестным
                    DoH-сервером, гео-маршрутизация для этого браузера не сработает: выключите эту настройку в нём.
                </div>

                </div>

                <!-- ==================== LISTS (modes edited in dialogs) ==================== -->
                <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable" style="margin-top:8px;">
                <thead><tr><td colspan="3">Списки</td></tr></thead>
                <tr id="list_row_vpn">
                    <th width="30%">Через VPN<br><span style="font-weight:normal; font-size:11px; color:#888;">для устройств с политикой «VPN (гео)»</span></th>
                    <td><span id="list_sum_vpn" class="awg-list-sum">пусто</span></td>
                    <td width="110" style="text-align:center;"><input type="button" class="button_gen" value="Настроить" onclick="openListModal('vpn');"></td>
                </tr>
                <tr id="list_row_direct">
                    <th width="30%">Всегда напрямую<br><span style="font-weight:normal; font-size:11px; color:#888;">мимо VPN для всех устройств, в том числе «VPN (всё)»</span></th>
                    <td><span id="list_sum_direct" class="awg-list-sum">пусто</span></td>
                    <td width="110" style="text-align:center;"><input type="button" class="button_gen" value="Настроить" onclick="openListModal('direct');"></td>
                </tr>
                <tr id="list_row_block">
                    <th width="30%">Блокировать<br><span style="font-weight:normal; font-size:11px; color:#888;">для всех, пока туннель запущен: домены не резолвятся, адреса отклоняются</span></th>
                    <td><span id="list_sum_block" class="awg-list-sum">пусто</span></td>
                    <td width="110" style="text-align:center;"><input type="button" class="button_gen" value="Настроить" onclick="openListModal('block');"></td>
                </tr>
                <tbody id="list_rows_user"></tbody>
                <tr>
                    <td colspan="3" style="text-align:left;">
                        <input type="button" class="button_gen" value="+ Добавить секцию" onclick="addSection();">
                        <span style="color:#888; font-size:11px; margin-left:8px;">Свои секции со своим режимом и списками, например «Банки» напрямую или «Реклама» в блок.</span>
                    </td>
                </tr>
                </table>
                <div id="list_modal_vpn" class="awg-list-modal" onclick="if(event.target === this) closeListModal();">
                <div class="awg-list-box">
                    <div class="awg-list-head">Через VPN <span class="awg-list-subtitle">для устройств с политикой «VPN (гео)»</span>
                        <span class="awg-list-x" title="Закрыть" onclick="closeListModal();">&times;</span></div>
                    <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable">
                <tr class="tun_only" style="display:none;">
                    <th width="35%">Сервер</th>
                    <td><select id="geo_tunnel" class="input_option tun_select"><option value="t0">Основной</option></select></td>
                </tr>
                <tr>
                    <th width="35%">Сервисы GeoIP<br><span style="font-weight:normal; font-size:11px; color:#888;">github.com/itdoginfo/allow-domains</span></th>
                    <td>
                        <input type="text" class="input_32_table" id="awg_geoip_services" style="width:95%;" maxlength="512">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Работает без DNS: прямое сопоставление по IP. Подходит для Telegram и других мессенджеров.</div>
                    </td>
                </tr>
                <tr>
                    <th>Сервисы GeoSite<br><span style="font-weight:normal; font-size:11px; color:#888;">github.com/itdoginfo/allow-domains</span></th>
                    <td><input type="text" class="input_32_table" id="awg_geosite_services" style="width:95%;" maxlength="512"></td>
                </tr>
                <tr>
                    <th>Свои домены</th>
                    <td>
                        <input type="text" class="input_32_table" id="geo_custom_domains" style="width:95%;" maxlength="2000">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Поддомены включаются автоматически.</div>
                    </td>
                </tr>
                <tr>
                    <th>Свои IP / подсети</th>
                    <td><input type="text" class="input_32_table" id="geo_custom_ips" style="width:95%;" maxlength="2000"></td>
                </tr>
                <tr>
                    <th>Списки по ссылке</th>
                    <td>
                        <input type="text" class="input_32_table" id="geo_urls" style="width:95%;" maxlength="2000">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Текстовые списки доменов и IPv4: по одному в строке, hosts, dnsmasq, v2fly (domain:/full:), Clash (DOMAIN-SUFFIX, IP-CIDR, payload), AdGuard (||домен^), JSON rule-set sing-box. Бинарные .srs, .mrs и .dat не поддерживаются. Обновляются вместе с остальными списками.</div>
                    </td>
                </tr>
                <tr>
                    <th>Файлы на роутере</th>
                    <td>
                        <input type="text" class="input_32_table" id="geo_files" style="width:95%;" maxlength="2000">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Полный путь, например /jffs/lists/my.txt. Читаются при каждом применении.</div>
                    </td>
                </tr>
                    </table>
                    <div class="awg-list-foot">
                        <input type="button" class="button_gen" value="Готово" onclick="closeListModal();">
                        <span>Изменения сохраняются кнопкой «Применить» на странице.</span>
                    </div>
                </div>
                </div>
                <div id="list_modal_direct" class="awg-list-modal" onclick="if(event.target === this) closeListModal();">
                <div class="awg-list-box">
                    <div class="awg-list-head">Всегда напрямую <span class="awg-list-subtitle">мимо VPN для всех устройств, в том числе «VPN (всё)»</span>
                        <span class="awg-list-x" title="Закрыть" onclick="closeListModal();">&times;</span></div>
                    <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable">
                <tr>
                    <th width="35%">Сервисы GeoIP<br><span style="font-weight:normal; font-size:11px; color:#888;">github.com/itdoginfo/allow-domains</span></th>
                    <td>
                        <input type="text" class="input_32_table" id="direct_geoip" style="width:95%;" maxlength="512">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Например, сервисы, которым нужен ваш реальный IP.</div>
                    </td>
                </tr>
                <tr>
                    <th>Сервисы GeoSite<br><span style="font-weight:normal; font-size:11px; color:#888;">github.com/itdoginfo/allow-domains</span></th>
                    <td><input type="text" class="input_32_table" id="direct_geosite" style="width:95%;" maxlength="512"></td>
                </tr>
                <tr>
                    <th>Свои домены</th>
                    <td>
                        <input type="text" class="input_32_table" id="direct_domains" style="width:95%;" maxlength="2000">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Поддомены включаются автоматически.</div>
                    </td>
                </tr>
                <tr>
                    <th>Свои IP / подсети</th>
                    <td><input type="text" class="input_32_table" id="direct_ips" style="width:95%;" maxlength="2000"></td>
                </tr>
                <tr>
                    <th>Списки по ссылке</th>
                    <td>
                        <input type="text" class="input_32_table" id="direct_urls" style="width:95%;" maxlength="2000">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Текстовые списки доменов и IPv4: по одному в строке, hosts, dnsmasq, v2fly (domain:/full:), Clash (DOMAIN-SUFFIX, IP-CIDR, payload), AdGuard (||домен^), JSON rule-set sing-box. Бинарные .srs, .mrs и .dat не поддерживаются. Обновляются вместе с остальными списками.</div>
                    </td>
                </tr>
                <tr>
                    <th>Файлы на роутере</th>
                    <td>
                        <input type="text" class="input_32_table" id="direct_files" style="width:95%;" maxlength="2000">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Полный путь, например /jffs/lists/my.txt. Читаются при каждом применении.</div>
                    </td>
                </tr>
                    </table>
                    <div class="awg-list-foot">
                        <input type="button" class="button_gen" value="Готово" onclick="closeListModal();">
                        <span>Изменения сохраняются кнопкой «Применить» на странице.</span>
                    </div>
                </div>
                </div>
                <div id="list_modal_block" class="awg-list-modal" onclick="if(event.target === this) closeListModal();">
                <div class="awg-list-box">
                    <div class="awg-list-head">Блокировать <span class="awg-list-subtitle">для всех, пока туннель запущен: домены не резолвятся, адреса отклоняются</span>
                        <span class="awg-list-x" title="Закрыть" onclick="closeListModal();">&times;</span></div>
                    <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable">
                <tr>
                    <th width="35%">Сервисы GeoIP<br><span style="font-weight:normal; font-size:11px; color:#888;">github.com/itdoginfo/allow-domains</span></th>
                    <td>
                        <input type="text" class="input_32_table" id="block_geoip" style="width:95%;" maxlength="512">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Адреса этих сервисов отклоняются для всех устройств.</div>
                    </td>
                </tr>
                <tr>
                    <th>Сервисы GeoSite<br><span style="font-weight:normal; font-size:11px; color:#888;">github.com/itdoginfo/allow-domains</span></th>
                    <td><input type="text" class="input_32_table" id="block_geosite" style="width:95%;" maxlength="512"></td>
                </tr>
                <tr>
                    <th>Свои домены</th>
                    <td>
                        <input type="text" class="input_32_table" id="block_domains" style="width:95%;" maxlength="2000">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Поддомены включаются автоматически.</div>
                    </td>
                </tr>
                <tr>
                    <th>Свои IP / подсети</th>
                    <td><input type="text" class="input_32_table" id="block_ips" style="width:95%;" maxlength="2000"></td>
                </tr>
                <tr>
                    <th>Списки по ссылке</th>
                    <td>
                        <input type="text" class="input_32_table" id="block_urls" style="width:95%;" maxlength="2000">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Текстовые списки доменов и IPv4: по одному в строке, hosts, dnsmasq, v2fly (domain:/full:), Clash (DOMAIN-SUFFIX, IP-CIDR, payload), AdGuard (||домен^), JSON rule-set sing-box. Бинарные .srs, .mrs и .dat не поддерживаются. Обновляются вместе с остальными списками.</div>
                    </td>
                </tr>
                <tr>
                    <th>Файлы на роутере</th>
                    <td>
                        <input type="text" class="input_32_table" id="block_files" style="width:95%;" maxlength="2000">
                        <div style="color:#666; font-size:11px; margin-top:3px;">Полный путь, например /jffs/lists/my.txt. Читаются при каждом применении.</div>
                    </td>
                </tr>
                    </table>
                    <div class="awg-list-foot">
                        <input type="button" class="button_gen" value="Готово" onclick="closeListModal();">
                        <span>Изменения сохраняются кнопкой «Применить» на странице.</span>
                    </div>
                </div>
                </div>

                <div id="list_modals_user"></div>

                <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable" style="margin-top:8px;">
                <thead><tr><td colspan="2">Обновление списков</td></tr></thead>
                <tr>
                    <th width="35%">Обновлять</th>
                    <td>
                        <select id="geo_update_interval" class="input_option">
                            <option value="off">Вручную</option>
                            <option value="1h">Каждый час</option>
                            <option value="3h">Каждые 3 часа</option>
                            <option value="12h">Каждые 12 часов</option>
                            <option value="1d">Раз в сутки (в 4:00)</option>
                            <option value="3d">Раз в 3 дня (в 4:00)</option>
                        </select>
                        &nbsp;&nbsp;
                        <input type="button" class="button_gen" id="btn_geo_update" value="Обновить сейчас" onclick="updateGeoLists();">
                        <div style="color:#666; font-size:11px; margin-top:6px;">
                            <label><input type="checkbox" id="lists_via_vpn"> Скачивать списки через VPN</label>
                            (если провайдер режет GitHub или сайты со списками; без туннеля качаются напрямую)
                        </div>
                    </td>
                </tr>
                </table>

                <!-- ==================== DoH ==================== -->
                <table width="100%" border="1" cellpadding="4" cellspacing="0" class="FormTable" style="margin-top:8px;">
                <thead><tr><td colspan="2">DNS через HTTPS / TLS (DoH / DoT)</td></tr></thead>
                <tr>
                    <th width="35%">Шифрованный DNS</th>
                    <td>
                        <label><input type="checkbox" id="awg_doh" onchange="updateDohVisibility();"> Включить</label>
                        <div style="color:#666; font-size:11px; margin-top:3px;">
                            Домены из VPN-списков и устройства с политикой «VPN (всё)» резолвятся через HTTPS или TLS:
                            провайдер не видит эти запросы и не может подменить ответ заглушкой.
                        </div>
                        <div id="doh_state" style="font-size:11px; margin-top:3px; color:#888;"></div>
                        <div id="doh_dot_warn" style="display:none; font-size:11px; margin-top:3px; color:#fc0;">
                            Включён стоковый DNS-over-TLS (WAN &gt; DNS Privacy Protocol). Пока включён DoH, он не используется — его можно выключить.
                        </div>
                    </td>
                </tr>
                <tr class="doh_row">
                    <th>Сеть вне VPN</th>
                    <td>
                        <label><input type="checkbox" id="awg_doh_all"> Применить <span class="doh_proto_name">DoH</span> и для сети вне VPN</label>
                        <div id="doh_solo_note" style="display:none; font-size:11px; margin-top:3px; color:#fc0;">Сервер VPN не указан: <span class="doh_proto_name">DoH</span> работает для всей сети без туннеля.</div>
                        <div style="color:#666; font-size:11px; margin-top:3px;">Весь DNS роутера и всех устройств, в том числе при остановленном туннеле. DNS-запросы устройств перехватываются роутером, даже если у устройства указан свой DNS-сервер.</div>
                    </td>
                </tr>
                <tr class="doh_row">
                    <th>Протокол</th>
                    <td>
                        <select id="awg_dns_proto" class="input_option" onchange="updateDohVisibility();">
                            <option value="doh">DoH: DNS через HTTPS (порт 443)</option>
                            <option value="dot">DoT: DNS через TLS (порт 853)</option>
                        </select>
                        <div style="color:#666; font-size:11px; margin-top:3px;">DoH труднее заблокировать: он похож на обычный HTTPS. DoT работает через stubby (из прошивки или из Entware).</div>
                    </td>
                </tr>
                <tr class="doh_row dot_row">
                    <th>Основной DoT-сервер</th>
                    <td>
                        <select id="dot_preset1" class="input_option" onchange="dotPresetChanged(1);">
                            <option value="1.1.1.1#cloudflare-dns.com">Cloudflare</option>
                            <option value="8.8.8.8#dns.google">Google</option>
                            <option value="9.9.9.9#dns.quad9.net">Quad9</option>
                            <option value="94.140.14.14#dns.adguard-dns.com">AdGuard (блокирует рекламу)</option>
                            <option value="94.140.14.140#unfiltered.adguard-dns.com">AdGuard без фильтрации</option>
                            <option value="custom">Свой сервер</option>
                        </select>
                        <input type="text" class="input_32_table" id="awg_dot_server" maxlength="255" style="width:60%;" placeholder="1.1.1.1#cloudflare-dns.com или dns.example.com">
                    </td>
                </tr>
                <tr class="doh_row dot_row">
                    <th>Запасной DoT-сервер</th>
                    <td>
                        <select id="dot_preset2" class="input_option" onchange="dotPresetChanged(2);">
                            <option value="none">Нет</option>
                            <option value="1.1.1.1#cloudflare-dns.com">Cloudflare</option>
                            <option value="8.8.8.8#dns.google">Google</option>
                            <option value="9.9.9.9#dns.quad9.net">Quad9</option>
                            <option value="94.140.14.14#dns.adguard-dns.com">AdGuard (блокирует рекламу)</option>
                            <option value="94.140.14.140#unfiltered.adguard-dns.com">AdGuard без фильтрации</option>
                            <option value="custom">Свой сервер</option>
                        </select>
                        <input type="text" class="input_32_table" id="awg_dot_server2" maxlength="255" style="width:60%;" placeholder="необязательно">
                    </td>
                </tr>
                <tr class="doh_row doh_url_row">
                    <th>Основной DoH-сервер</th>
                    <td>
                        <select id="doh_preset1" class="input_option" onchange="dohPresetChanged(1);">
                            <option value="https://cloudflare-dns.com/dns-query">Cloudflare</option>
                            <option value="https://dns.google/dns-query">Google</option>
                            <option value="https://dns.quad9.net/dns-query">Quad9</option>
                            <option value="https://dns.adguard-dns.com/dns-query">AdGuard (блокирует рекламу)</option>
                            <option value="https://unfiltered.adguard-dns.com/dns-query">AdGuard без фильтрации</option>
                            <option value="custom">Свой URL</option>
                        </select>
                        <input type="text" class="input_32_table" id="awg_doh_url" maxlength="255" style="width:60%;" placeholder="https://dns.example.com/dns-query">
                    </td>
                </tr>
                <tr class="doh_row doh_url_row">
                    <th>Запасной DoH-сервер</th>
                    <td>
                        <select id="doh_preset2" class="input_option" onchange="dohPresetChanged(2);">
                            <option value="none">Нет</option>
                            <option value="https://cloudflare-dns.com/dns-query">Cloudflare</option>
                            <option value="https://dns.google/dns-query">Google</option>
                            <option value="https://dns.quad9.net/dns-query">Quad9</option>
                            <option value="https://dns.adguard-dns.com/dns-query">AdGuard (блокирует рекламу)</option>
                            <option value="https://unfiltered.adguard-dns.com/dns-query">AdGuard без фильтрации</option>
                            <option value="custom">Свой URL</option>
                        </select>
                        <input type="text" class="input_32_table" id="awg_doh_url2" maxlength="255" style="width:60%;" placeholder="необязательно">
                    </td>
                </tr>
                <tr class="doh_row">
                    <th>Bootstrap DNS<br><span style="font-weight:normal; font-size:11px; color:#888;">чтобы найти адрес сервера по имени</span></th>
                    <td>
                        <input type="text" class="input_32_table" id="awg_doh_bootstrap" maxlength="100" placeholder="1.1.1.1,8.8.8.8,9.9.9.9">
                        <div style="color:#666; font-size:11px; margin-top:3px;">
                            Для DoH при первом включении из Entware ставится https-dns-proxy. Если серверы не отвечают,
                            роутер временно вернётся на обычный DNS и будет проверять их каждые 2 минуты.
                            Без галочки «вне VPN» DoH работает, пока запущен туннель. Без сервера VPN (только DoH) — для всей сети.
                            Устройства, которым DNS Director или VPN-клиент роутера назначает свой DNS, идут мимо DoH.
                        </div>
                    </td>
                </tr>
                </table>

                <!-- Apply -->
                <div style="margin-top:12px; text-align:center;">
                    <input type="button" class="button_gen" id="btn_apply" value="Применить" onclick="saveSettings();">
                </div>

                <!-- ==================== LOG ==================== -->
                <div class="awg-section" style="margin-top:15px; display:flex; align-items:center; justify-content:space-between;">
                    <span>Журнал</span>
                    <input type="button" class="button_gen" id="btn_copy_log" value="Копировать" onclick="copyLog();" style="font-size:11px; padding:2px 10px; text-transform:none; font-weight:normal;">
                </div>
                <div id="awg_log" class="awg-log">Ожидание данных...</div>
                <div style="text-align:right; font-size:11px; opacity:0.5; margin-top:4px;">
                    <a href="https://github.com/stxlvn/asuswrt-merlin-amneziawg" target="_blank" style="text-decoration:none;">&copy; stxlvn</a>
                </div>

            </td></tr>
            </table>

            </td>
        </tr>
        </table>
    </td>
</tr>
</table>
</form>

<div id="footer"></div>

</body>
</html>
