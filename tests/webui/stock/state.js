// Stand-in for Merlin's /state.js (+ the bits of general.js addon pages use), written for the
// web UI simulator (not Merlin's code). show_menu() fills the banner/menu placeholders and, like
// the real one, builds the #Loading popup markup (show_loading_obj in state.js, branch 3004.388:
// a table#loadingBlock with span#proceeding_main_txt and span#proceeding_txt).
var re_mode = '0';

function showtext(obj, str){ if(obj) obj.innerHTML = str; }
function translate(s){ return s; }
function disableCheckChangedStatus(){}
function isSupport(){ return false; }

function show_loading_obj(){
    document.getElementById('Loading').innerHTML =
        '<table cellpadding="5" cellspacing="0" id="loadingBlock" class="loadingBlock" align="center"><tr>' +
        '<td width="20%" height="80" align="center"><div class="sim-spinner"></div></td>' +
        '<td><span id="proceeding_main_txt" style="color:#FFFFFF;">' + MAIN_ALERT_DESC4 + '</span> ' +
        '<span id="proceeding_txt" style="color:#FFFFFF;"></span></td></tr></table>';
}

function show_menu(){
    show_loading_obj();
    document.getElementById('TopBanner').innerHTML =
        '<div class="sim-banner">RT-AX58U &middot; Merlin web UI simulator (tests/webui) &middot; ' +
        '<a href="/__sim/state" target="_blank">state</a></div>';
    document.getElementById('mainMenu').innerHTML =
        '<div class="sim-menu"><div>Network Map</div><div>Guest Network</div><div class="on">VPN</div><div>Firewall</div></div>';
    document.getElementById('tabMenu').innerHTML =
        '<div class="sim-tabs"><span>VPN Server</span><span>VPN Client</span><span>VPN Director</span>' +
        '<span class="on">AmneziaWG</span></div>';
    var f = document.getElementById('footer');
    if(f) f.innerHTML = '<div class="sim-footer">simulated router &middot; backend: addon/amneziawg.sh under tests/sim.py</div>';
}
