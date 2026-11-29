// Stand-in for Merlin's /popup.js, written for the web UI simulator (not Merlin's code).
// Behaviour follows release/src/router/www/popup.js of RMerl/asuswrt-merlin.ng branch 3004.388:
// - showLoading(seconds, flag) shows #Loading and counts seconds down with a percentage;
// - at 0 it shows Main_alert_proceeding_desc3 ("Done") and, unless flag == "waiting",
//   hides itself 1 s later; with "waiting" it stays until something hides it or reloads;
// - showLoading() without a number shows the popup with no countdown and no auto hide.
var awgSimLoading = {timer: null, y: 0, step: 0};
var MAIN_ALERT_DESC1 = 'Пожалуйста, подождите';
var MAIN_ALERT_DESC3 = 'Выполнено';
var MAIN_ALERT_DESC4 = 'Применение настроек...';

function LoadingTime(seconds, flag){
    showtext(document.getElementById('proceeding_main_txt'), MAIN_ALERT_DESC1 + '...');
    document.getElementById('Loading').style.visibility = 'visible';
    awgSimLoading.y += awgSimLoading.step;
    if(typeof seconds !== 'number' || seconds < 0) return;
    if(seconds !== 0){
        showtext(document.getElementById('proceeding_main_txt'), MAIN_ALERT_DESC4);
        showtext(document.getElementById('proceeding_txt'),
            '<span style="color:#FFFFCC;">' + Math.round(awgSimLoading.y) + '% </span>' + MAIN_ALERT_DESC1);
        awgSimLoading.timer = setTimeout(function(){ LoadingTime(seconds - 1, flag); }, 1000);
    } else {
        showtext(document.getElementById('proceeding_main_txt'), MAIN_ALERT_DESC3);
        showtext(document.getElementById('proceeding_txt'), '');
        awgSimLoading.y = 0;
        if(flag !== 'waiting') setTimeout(hideLoading, 1000);
    }
}

function showLoading(seconds, flag){
    window.scrollTo(0, 0);
    disableCheckChangedStatus();
    document.getElementsByTagName('html')[0].style.overflow = 'hidden';
    document.getElementById('loadingBlock').style.marginTop = '180px';
    document.getElementById('Loading').style.width = document.documentElement.scrollWidth + 'px';
    document.getElementById('Loading').style.height = Math.max(document.documentElement.scrollHeight,
        document.documentElement.clientHeight) + 'px';
    awgSimLoading.step = 100 / seconds;
    awgSimLoading.y = 0;
    window.awgSimLoadingCalls = (window.awgSimLoadingCalls || []).concat([[seconds, flag]]);
    LoadingTime(seconds, flag);
}

function hideLoading(){
    document.getElementById('Loading').style.visibility = 'hidden';
    document.getElementsByTagName('html')[0].style.overflow = '';
    document.getElementById('Loading').style.width = 'initial';
    document.getElementById('Loading').style.height = 'initial';
}
