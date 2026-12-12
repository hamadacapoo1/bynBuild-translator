/// سكربت يُحقن في صفحات المتصفح الداخلي: يرسم زر "ترجمه" تحت الفيديو الشغّال،
/// وعند الضغط عليه يرسل (رابط الفيديو المباشر إن وُجد + رابط الصفحة + العنوان)
/// إلى قناة VT في تطبيق فلاتر ليحمّله ويضيفه لطابور الترجمة.
import 'settings.dart' show tr;

/// النص بعد استبدال العناوين حسب لغة التطبيق.
String get kVtJs => _kVtJsRaw
    .replaceAll('__BTN__', tr('ترجمه', 'Translate'))
    .replaceAll('__DL__', tr('تحميل', 'Download'))
    .replaceAll('__BUSY__', tr('جارٍ التحضير…', 'Preparing…'))
    .replaceAll('__OKT__', tr('أُضيف للطابور', 'Added to queue'))
    .replaceAll('__OKD__', tr('أُضيف للتحميلات', 'Added to downloads'))
    .replaceAll('__ERT__', tr('تعذّرت الإضافة', 'Could not add'))
    .replaceAll('__ERD__', tr('تعذّر التحميل', 'Download failed'))
    .replaceAll('__LV__', tr('ترجمة هنا', 'Translate here'))
    .replaceAll('__OKL__', tr('تمت الترجمة', 'Translated'))
    .replaceAll('__ERL__', tr('تعذّرت الترجمة', 'Translation failed'));

const _kVtJsRaw = r'''
(function () {
  if (window.__vtInit) return;
  window.__vtInit = true;

  var btn = null, bT = null, bD = null, bL = null, target = null;
  var busyT = false, busyD = false, busyL = false, resetT = null, resetD = null, resetL = null;
  var subs = [], subEl = null, subHref = '';
  var LABEL = '\uD83C\uDF10 __BTN__';
  var LABEL_DL = '\u2B07 __DL__';
  var LABEL_LV = '\uD83D\uDCAC __LV__';
  var MEDIA = /\.(mp4|webm|mkv|mov|m4v)(?![A-Za-z0-9_])/i;

  function isHttp(u) { return !!u && /^https?:/i.test(u); }

  function mkBtn(bg, txt) {
    var b = document.createElement('div');
    b.textContent = txt;
    b.setAttribute('style',
      'padding:8px 13px;border-radius:22px;background:' + bg + ';color:#fff;white-space:nowrap;' +
      'font:600 14px/1.2 system-ui,sans-serif;box-shadow:0 2px 10px rgba(0,0,0,.5);' +
      'user-select:none;-webkit-user-select:none;touch-action:manipulation;cursor:pointer;');
    return b;
  }

  function mk() {
    var box = document.createElement('div');
    box.id = '__vt_btn';
    box.setAttribute('style',
      'position:fixed;z-index:2147483647;display:none;gap:6px;direction:rtl;' +
      'flex-wrap:wrap;justify-content:center;max-width:94vw;');
    bT = mkBtn('#6750A4', LABEL);
    bD = mkBtn('#2E7D32', LABEL_DL);
    bL = mkBtn('#00796B', LABEL_LV);
    bT.addEventListener('click', function (e) { onTap(e, 'tr'); }, true);
    bD.addEventListener('click', function (e) { onTap(e, 'dl'); }, true);
    bL.addEventListener('click', function (e) { onTap(e, 'live'); }, true);
    box.appendChild(bT);
    box.appendChild(bD);
    box.appendChild(bL);
    return box;
  }

  function vis(v) {
    var r = v.getBoundingClientRect();
    var w = Math.min(r.right, innerWidth) - Math.max(r.left, 0);
    var h = Math.min(r.bottom, innerHeight) - Math.max(r.top, 0);
    return { r: r, w: w, h: h, area: (w > 0 && h > 0) ? w * h : 0 };
  }

  function pick() {
    var best = null, ba = 0, vs = document.querySelectorAll('video');
    for (var i = 0; i < vs.length; i++) {
      var v = vs[i];
      if (!v.currentSrc && !v.src && v.readyState < 1) continue;
      var s = vis(v);
      if (s.w < 160 || s.h < 90) continue;
      if (v.paused && !(v.currentTime > 0)) continue;
      if (s.area > ba) { ba = s.area; best = v; }
    }
    return best;
  }

  function place() {
    var v = pick();
    target = v;
    if (!btn) btn = mk();
    if (!v) { btn.style.display = 'none'; return; }
    var host = document.fullscreenElement || document.documentElement;
    if (btn.parentNode !== host) {
      try { host.appendChild(btn); } catch (e) { return; }
    }
    var s = vis(v), r = s.r;
    btn.style.display = 'flex';
    var bw = btn.offsetWidth || 110, bh = btn.offsetHeight || 36;
    var cx = (Math.max(r.left, 0) + Math.min(r.right, innerWidth)) / 2;
    var left = Math.max(8, Math.min(innerWidth - bw - 8, cx - bw / 2));
    var top = r.bottom + 8;
    if (top + bh > innerHeight - 8) {
      // الفيديو ملاصق لأسفل الشاشة: نضع الزر داخله فوق شريط التحكم
      top = Math.min(r.bottom, innerHeight) - bh - 56;
    }
    top = Math.max(8, top);
    btn.style.left = left + 'px';
    btn.style.top = top + 'px';
  }

  function setLabel(t, w) { var x = w === 'dl' ? bD : (w === 'live' ? bL : bT); if (x) x.textContent = t; }

  function elementUrls(v) {
    var out = [];
    function add(u) {
      try {
        if (!u) return;
        u = new URL(u, location.href).href;
        if (isHttp(u) && out.indexOf(u) < 0) out.push(u);
      } catch (e) {}
    }
    add(v.currentSrc); add(v.src);
    var ss = v.querySelectorAll('source');
    for (var i = 0; i < ss.length; i++) add(ss[i].src || ss[i].getAttribute('src'));
    return out;
  }

  function perfUrls() {
    var res = [];
    try {
      var es = performance.getEntriesByType('resource');
      for (var i = es.length - 1; i >= 0; i--) {
        var n = es[i].name;
        if (!isHttp(n) || /\.(m3u8|mpd)/i.test(n)) continue;
        if (MEDIA.test(n.split('#')[0]) || es[i].initiatorType === 'video') res.push(n);
        if (res.length >= 3) break;
      }
    } catch (e) {}
    return res;
  }

  // إنستجرام: نجلب رابط الفيديو من داخل الصفحة نفسها (نفس الجلسة والكوكيز) لأن الطلب من التطبيق قد يرد فارغًا.
  function isIg() { return /(^|\.)instagram\.com$/i.test(location.hostname); }
  function igCode() {
    var m = location.pathname.match(/\/(?:p|reel|reels|tv)\/([A-Za-z0-9_-]+)/);
    return m ? m[1] : '';
  }
  function igId(code) {
    var a = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    if (code.length > 28) code = code.substring(0, code.length - 28);
    var id = BigInt(0), b = BigInt(64);
    for (var i = 0; i < code.length; i++) {
      var k = a.indexOf(code.charAt(i));
      if (k < 0) return '';
      id = id * b + BigInt(k);
    }
    return id.toString();
  }
  function igPickUrl(j) {
    var it = j && j.items && j.items[0];
    if (!it) return '';
    var vv = it.video_versions;
    if ((!vv || !vv.length) && it.carousel_media) {
      for (var i = 0; i < it.carousel_media.length; i++) {
        var cv = it.carousel_media[i].video_versions;
        if (cv && cv.length) { vv = cv; break; }
      }
    }
    return (vv && vv.length && vv[0].url) ? vv[0].url : '';
  }
  function igDom() {
    try {
      var h = document.documentElement.innerHTML.replace(/\\\//g, '/').replace(/\\u0026/g, '&').replace(/&amp;/g, '&');
      var res = [/"video_versions":\[\{[^\]]*?"url":"(https:[^"]+)"/, /"video_url":"(https:[^"]+)"/, /"playable_url(?:_quality_hd)?":"(https:[^"]+)"/];
      for (var i = 0; i < res.length; i++) {
        var m = res[i].exec(h);
        if (m && m[1]) return m[1];
      }
    } catch (e) {}
    return '';
  }
  // فيسبوك: الفيديو بيتشغّل من blob، فنقرأ رابط الملف من بيانات الصفحة نفسها (بجلسة المستخدم).
  function isFb() { return /(^|\.)(facebook\.com|fb\.watch|fb\.com)$/i.test(location.hostname); }
  function isTt() { return /(^|\.)tiktok\.com$/i.test(location.hostname); }
  function fbDom() {
    try {
      var h = document.documentElement.innerHTML.replace(/\\\//g, '/').replace(/\\u0026/g, '&').replace(/\\u0025/g, '%').replace(/&amp;/g, '&');
      var res = [
        /"browser_native_hd_url":"(https:[^"]+)"/, /"playable_url_quality_hd":"(https:[^"]+)"/,
        /"browser_native_sd_url":"(https:[^"]+)"/, /"playable_url":"(https:[^"]+)"/,
        /"progressive_url":"(https:[^"]+)"/, /"hd_src":"(https:[^"]+)"/, /"sd_src":"(https:[^"]+)"/
      ];
      for (var i = 0; i < res.length; i++) {
        var m = res[i].exec(h);
        if (m && m[1]) return m[1];
      }
    } catch (e) {}
    return '';
  }
  function igResolve(cb) {
    var done = false;
    function fin(u) { if (done) return; done = true; cb(u || ''); }
    setTimeout(function () { fin(igDom()); }, 12000);
    try {
      var code = igCode(), id = code ? igId(code) : '';
      if (!id) { fin(igDom()); return; }
      var csrf = (document.cookie.match(/csrftoken=([^;]+)/) || [])[1] || '';
      var h = { 'X-IG-App-ID': '936619743392459', 'X-ASBD-ID': '129477', 'X-Requested-With': 'XMLHttpRequest', 'X-CSRFToken': csrf };
      try { var c = sessionStorage.getItem('www-claim-v2'); if (c) h['X-IG-WWW-Claim'] = c; } catch (e) {}
      fetch('/api/v1/media/' + id + '/info/', { credentials: 'include', headers: h })
        .then(function (r) { return r.json(); })
        .then(function (j) { fin(igPickUrl(j) || igDom()); })
        .catch(function () { fin(igDom()); });
    } catch (e) { fin(igDom()); }
  }

  function onTap(ev, mode) {
    ev.preventDefault();
    ev.stopPropagation();
    if (!target) return;
    if (mode === 'dl' ? busyD : (mode === 'live' ? busyL : busyT)) return;
    var src = target.currentSrc || target.src || '';
    var blob = /^blob:/i.test(src);
    var url = elementUrls(target)[0] || '';
    if (!url && !blob) url = perfUrls()[0] || '';
    if (mode === 'dl') { busyD = true; clearTimeout(resetD); }
    else if (mode === 'live') { busyL = true; clearTimeout(resetL); }
    else { busyT = true; clearTimeout(resetT); }
    setLabel('\u23F3 __BUSY__', mode);
    function send(u) {
      try {
        VT.postMessage(JSON.stringify({
          page: location.href, url: u, title: document.title || '', blob: blob,
          dl: mode === 'dl', live: mode === 'live',
          cookie: isTt() ? (document.cookie || '') : ''
        }));
      } catch (e) {
        window.__vtState(mode === 'dl' ? 'derr' : (mode === 'live' ? 'lerr' : 'err'));
      }
    }
    if (isIg() && !isHttp(url)) {
      igResolve(function (u) { send(isHttp(u) ? u : url); });
    } else if (isFb() && !isHttp(url)) {
      var fu = fbDom();
      send(isHttp(fu) ? fu : url);
    } else {
      send(url);
    }
  }

  // يستدعيها التطبيق: للترجمة busy | ok | err ، للتحميل dok | derr | dcancel ،
  // وللترجمة المباشرة lbusy | lp:NN | lok | lerr
  window.__vtState = function (s) {
    var c = s.charAt(0);
    if (c === 'd') {
      clearTimeout(resetD);
      busyD = false;
      if (s === 'dcancel') { setLabel(LABEL_DL, 'dl'); return; }
      setLabel(s === 'dok' ? '\u2713 __OKD__' : '\u2717 __ERD__', 'dl');
      resetD = setTimeout(function () { setLabel(LABEL_DL, 'dl'); }, 2000);
      return;
    }
    if (c === 'l') {
      clearTimeout(resetL);
      if (s.indexOf('lp:') === 0) { busyL = true; setLabel('\u23F3 ' + s.substring(3) + '%', 'live'); return; }
      if (s === 'lbusy') { busyL = true; setLabel('\u23F3 __BUSY__', 'live'); return; }
      busyL = false;
      setLabel(s === 'lok' ? '\u2713 __OKL__' : '\u2717 __ERL__', 'live');
      resetL = setTimeout(function () { setLabel(LABEL_LV, 'live'); }, 3000);
      return;
    }
    clearTimeout(resetT);
    if (s === 'busy') { busyT = true; setLabel('\u23F3 __BUSY__', 'tr'); return; }
    busyT = false;
    setLabel(s === 'ok' ? '\u2713 __OKT__' : '\u2717 __ERT__', 'tr');
    resetT = setTimeout(function () { setLabel(LABEL, 'tr'); }, 3000);
  };

  // ترجمة مباشرة: نعرض السطر المناسب فوق الفيديو حسب وقت التشغيل
  function tickSubs() {
    if (!subs.length) return;
    if (subHref && subHref !== location.href) { subs = []; if (subEl) subEl.style.display = 'none'; return; }
    var v = target;
    if (!v) { if (subEl) subEl.style.display = 'none'; return; }
    var t = v.currentTime, txt = '';
    for (var i = 0; i < subs.length; i++) {
      var c = subs[i];
      if (t >= c.s - 0.05 && t <= c.e) { txt = c.t; break; }
    }
    if (!subEl) {
      subEl = document.createElement('div');
      subEl.id = '__vt_sub';
      subEl.setAttribute('style',
        'position:fixed;z-index:2147483646;display:none;pointer-events:none;text-align:center;' +
        'color:#fff;background:rgba(0,0,0,.68);padding:4px 10px;border-radius:8px;' +
        'font:600 16px/1.35 system-ui,sans-serif;text-shadow:0 1px 2px #000;');
    }
    var host = document.fullscreenElement || document.documentElement;
    if (subEl.parentNode !== host) { try { host.appendChild(subEl); } catch (e) { return; } }
    if (!txt) { subEl.style.display = 'none'; return; }
    var r = vis(v).r;
    var left = Math.max(r.left, 0), right = Math.min(r.right, innerWidth);
    subEl.textContent = txt;
    subEl.style.display = 'block';
    subEl.style.maxWidth = Math.max(120, (right - left) * 0.92) + 'px';
    var bw = subEl.offsetWidth || 0, bh = subEl.offsetHeight || 0;
    subEl.style.left = Math.max(0, (left + right) / 2 - bw / 2) + 'px';
    subEl.style.top = Math.max(0, Math.min(r.bottom, innerHeight) - bh - 56) + 'px';
  }
  window.__vtSubs = function (json, href) {
    try {
      if (href && href !== location.href) return;
      subs = JSON.parse(json);
      subHref = href || '';
    } catch (e) {}
    tickSubs();
  };
  setInterval(tickSubs, 250);

  setInterval(place, 700);
  ['scroll', 'resize', 'play', 'playing', 'pause', 'loadeddata', 'fullscreenchange']
    .forEach(function (e) { document.addEventListener(e, place, true); });
  place();
})();
''';
