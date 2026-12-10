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
    .replaceAll('__OKD__', tr('تم التحميل', 'Downloaded'))
    .replaceAll('__ERT__', tr('تعذّرت الإضافة', 'Could not add'))
    .replaceAll('__ERD__', tr('تعذّر التحميل', 'Download failed'));

const _kVtJsRaw = r'''
(function () {
  if (window.__vtInit) return;
  window.__vtInit = true;

  var btn = null, bT = null, bD = null, curDl = false, target = null, busy = false, resetT = null;
  var LABEL = '\uD83C\uDF10 __BTN__';
  var LABEL_DL = '\u2B07 __DL__';
  var MEDIA = /\.(mp4|webm|mkv|mov|m4v)(?![A-Za-z0-9_])/i;

  function isHttp(u) { return !!u && /^https?:/i.test(u); }

  function mkBtn(bg, txt) {
    var b = document.createElement('div');
    b.textContent = txt;
    b.setAttribute('style',
      'padding:9px 18px;border-radius:22px;background:' + bg + ';color:#fff;' +
      'font:600 15px/1.2 system-ui,sans-serif;box-shadow:0 2px 10px rgba(0,0,0,.5);' +
      'user-select:none;-webkit-user-select:none;touch-action:manipulation;cursor:pointer;');
    return b;
  }

  function mk() {
    var box = document.createElement('div');
    box.id = '__vt_btn';
    box.setAttribute('style',
      'position:fixed;z-index:2147483647;display:none;gap:8px;direction:rtl;white-space:nowrap;');
    bT = mkBtn('#6750A4', LABEL);
    bD = mkBtn('#2E7D32', LABEL_DL);
    bT.addEventListener('click', function (e) { onTap(e, false); }, true);
    bD.addEventListener('click', function (e) { onTap(e, true); }, true);
    box.appendChild(bT);
    box.appendChild(bD);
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

  function setLabel(t, dl) { var x = dl ? bD : bT; if (x) x.textContent = t; }
  function resetLabels() { setLabel(LABEL, false); setLabel(LABEL_DL, true); }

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

  function onTap(ev, dl) {
    ev.preventDefault();
    ev.stopPropagation();
    if (busy || !target) return;
    curDl = !!dl;
    var src = target.currentSrc || target.src || '';
    var blob = /^blob:/i.test(src);
    var url = elementUrls(target)[0] || '';
    if (!url && !blob) url = perfUrls()[0] || '';
    busy = true;
    clearTimeout(resetT);
    setLabel('\u23F3 __BUSY__', curDl);
    try {
      VT.postMessage(JSON.stringify({
        page: location.href, url: url, title: document.title || '', blob: blob, dl: curDl
      }));
    } catch (e) {
      window.__vtState('err');
    }
  }

  // يستدعيها التطبيق عند انتهاء المهمة: busy | ok | err
  window.__vtState = function (s) {
    clearTimeout(resetT);
    if (s === 'busy') { busy = true; setLabel('\u23F3 __BUSY__', curDl); return; }
    busy = false;
    setLabel(s === 'ok' ? (curDl ? '\u2713 __OKD__' : '\u2713 __OKT__') : (curDl ? '\u2717 __ERD__' : '\u2717 __ERT__'), curDl);
    resetT = setTimeout(resetLabels, 3000);
  };

  setInterval(place, 700);
  ['scroll', 'resize', 'play', 'playing', 'pause', 'loadeddata', 'fullscreenchange']
    .forEach(function (e) { document.addEventListener(e, place, true); });
  place();
})();
''';
