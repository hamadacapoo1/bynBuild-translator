/// سكربت يُحقن في كل صفحات المتصفح (حتى الخفي): الضغط المطول على رابط أو صورة أو فيديو
/// يرسل بياناته إلى قناة LP فيفتح التطبيق قايمة الخيارات. الضغط المطول على النص العادي يبقى كما هو (تحديد النص).
const String kLpJs = r'''
(function () {
  if (window.__lpInit) return;
  window.__lpInit = true;
  var TH = 520, MOVE = 12;
  var timer = null, sx = 0, sy = 0, fired = false, blockUntil = 0;

  function clear() { if (timer) { clearTimeout(timer); timer = null; } }

  function pick(x, y) {
    var res = { href: '', img: '', video: '', poster: '', hasVideo: false };
    var els = [];
    try { els = document.elementsFromPoint ? document.elementsFromPoint(x, y) : [document.elementFromPoint(x, y)]; } catch (e) {}
    for (var i = 0; i < els.length; i++) {
      var e = els[i];
      if (!e) continue;
      if (e.id === '__vt_btn' || (e.closest && e.closest('#__vt_btn'))) return null;
      if (!res.hasVideo && e.tagName === 'VIDEO') { res.hasVideo = true; res.video = e.currentSrc || e.src || ''; res.poster = e.poster || ''; }
      if (!res.img && e.tagName === 'IMG') { res.img = e.currentSrc || e.src || ''; }
      if (!res.href && e.closest) {
        var a = e.closest('a[href]');
        if (a && a.href && !/^javascript:/i.test(a.href)) res.href = a.href;
      }
    }
    if (!res.hasVideo) {
      var vs = document.querySelectorAll('video');
      for (var j = 0; j < vs.length; j++) {
        var r = vs[j].getBoundingClientRect();
        if (r.width > 40 && r.height > 40 && x >= r.left && x <= r.right && y >= r.top && y <= r.bottom) {
          res.hasVideo = true;
          res.video = vs[j].currentSrc || vs[j].src || '';
          res.poster = vs[j].poster || '';
          break;
        }
      }
    }
    return res;
  }

  function fire() {
    timer = null;
    var r = pick(sx, sy);
    if (!r || !(r.href || r.img || r.hasVideo)) return;
    fired = true;
    var og = '';
    try { var om = document.querySelector('meta[property="og:image"]'); og = om ? (om.content || '') : ''; } catch (e) {}
    var thumb = r.hasVideo ? (r.poster || og || '') : (r.img || '');
    try {
      LP.postMessage(JSON.stringify({
        href: r.href, img: r.img, video: r.video, hasVideo: r.hasVideo, thumb: thumb,
        page: location.href, title: document.title || ''
      }));
    } catch (e) {}
  }

  document.addEventListener('touchstart', function (ev) {
    clear();
    if (!ev.touches || ev.touches.length !== 1) return;
    var t = ev.touches[0];
    sx = t.clientX; sy = t.clientY; fired = false;
    timer = setTimeout(fire, TH);
  }, { passive: true, capture: true });

  document.addEventListener('touchmove', function (ev) {
    if (!timer || !ev.touches || !ev.touches.length) return;
    var t = ev.touches[0];
    if (Math.abs(t.clientX - sx) > MOVE || Math.abs(t.clientY - sy) > MOVE) clear();
  }, { passive: true, capture: true });

  function end() {
    clear();
    if (fired) { blockUntil = Date.now() + 500; fired = false; }
  }
  document.addEventListener('touchend', end, { passive: true, capture: true });
  document.addEventListener('touchcancel', function () { clear(); fired = false; }, { passive: true, capture: true });

  document.addEventListener('click', function (ev) {
    if (Date.now() < blockUntil) { ev.preventDefault(); ev.stopPropagation(); }
  }, true);

  document.addEventListener('contextmenu', function (ev) {
    if (fired || Date.now() < blockUntil) { ev.preventDefault(); return; }
    var r = pick(ev.clientX, ev.clientY);
    if (r && (r.href || r.img || r.hasVideo)) ev.preventDefault();
  }, true);
})();
''';
