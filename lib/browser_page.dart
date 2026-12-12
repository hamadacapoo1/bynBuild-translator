import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'background.dart';
import 'browser_lock.dart';
import 'browser_longpress.dart';
import 'browser_translate_btn.dart';
import 'downloads_manager.dart';
import 'downloads_page.dart';
import 'instagram.dart';
import 'overlay_page.dart' show kOverlayCh;
import 'saved_list.dart';
import 'link_download.dart';
import 'queue_manager.dart';
import 'settings.dart' show Sfx, tr;
import 'translator.dart';

const _kSession = 'browser_session_v1';
const _kOrigins = 'browser_origins_v1';
const _kHistory = 'browser_history_v1';
const _maxHistory = 300;
const _kIncog = Color(0xFFB39DFF);
const _kIncogBar = Color(0xFF241A3D);
const _ua = 'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0 Mobile Safari/537.36';
const _maxTabs = 12;
const _autoLockAfter = Duration(seconds: 30);

enum _Stage { loading, setup, locked, ready }

/// طلب ترجمة جاء من زر "ترجمه" تحت الفيديو.
class _VtJob {
  _VtJob(this.tab, this.page, this.url, this.title, this.item,
      {this.saveOnly = false, this.live = false, this.quality, this.exTitle = '', this.exPage});
  final _Tab tab;
  final String page, url, title;
  final DlItem item; // سطر هذا التحميل في تبويب "التحميلات"
  final Quality? quality; // الجودة التي اختارها المستخدم (زر "تحميل")
  final String exTitle;
  final String? exPage;
  final bool saveOnly;
  final bool live; // زر "ترجمة هنا": ترجمة تظهر فوق الفيديو في المتصفح بدون حفظ الفيديو // زر "تحميل": حفظ في المعرض بدون ترجمة
}

class _Tab {
  _Tab({required this.id, required this.incognito, required this.controller, required this.url});
  final int id;
  final bool incognito;
  final WebViewController controller;
  String url;
  String title = '';
  int progress = 0;
  bool canBack = false, canFwd = false;

  /// رابط تاب مُسترجَع لم يُحمَّل بعد (يُحمَّل عند أول فتح له لتوفير الذاكرة).
  String? pending;
}

/// متصفح داخل التطبيق: تابات متعددة + تصفح خفي + قفل بكلمة سر + استرجاع آخر جلسة.
/// تفتح أي موقع، وعند وصولك للصفحة التي فيها الفيديو تضغط "استخدم الرابط"
/// فيرجع رابط الصفحة الحالية إلى الشاشة الرئيسية.
class BrowserPage extends StatefulWidget {
  const BrowserPage({super.key, this.initial});
  final String? initial;

  @override
  State<BrowserPage> createState() => _BrowserPageState();
}

class _BrowserPageState extends State<BrowserPage> with WidgetsBindingObserver {
  static const _ch = MethodChannel('audio_extractor');

  /// آخر عملية تنظيف للتصفح الخفي (static: تكمل حتى لو خرجنا من الصفحة).
  static Future<void>? _cleanup;

  final _tabs = <_Tab>[];
  // سجل الصفحات (التابات العادية فقط، الأحدث أولًا)
  final _history = <Map<String, String>>[];
  int _cur = 0, _nextId = 1;
  _Stage _stage = _Stage.loading;
  final _urlCtrl = TextEditingController();
  final _focus = FocusNode();

  // مواقع زُرتها في التابات العادية: نحفظ كوكيزها قبل بدء التصفح الخفي ونرجّعها بعده
  final _origins = <String>{'https://www.instagram.com'};
  Map<String, String> _snap = {};
  bool _isolated = false;
  Future<void>? _beginF;

  // طلبات زر "ترجمه": تُنفَّذ واحدًا بعد الآخر دون إخراجك من المتصفح
  final _vtJobs = <_VtJob>[];
  bool _vtRunning = false;

  Timer? _saveTimer;
  DateTime? _pausedAt;
  bool _secureOn = false;
  _Tab? _lastNormal;

  int get _ci => _tabs.isEmpty ? 0 : (_cur < 0 ? 0 : (_cur >= _tabs.length ? _tabs.length - 1 : _cur));
  _Tab? get _active => _tabs.isEmpty ? null : _tabs[_ci];

  // ───────────────────────── دورة الحياة ─────────────────────────

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _boot();
  }

  Future<void> _boot() async {
    final pending = _cleanup;
    if (pending != null) {
      try {
        await pending;
      } catch (_) {}
    }
    final set = await BrowserLock.isSet();
    if (!mounted) return;
    setState(() => _stage = set ? _Stage.locked : _Stage.setup);
    _applySecure();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
      _saveNow();
    } else if (s == AppLifecycleState.resumed) {
      final p = _pausedAt;
      _pausedAt = null;
      if (p != null && _stage == _Stage.ready && DateTime.now().difference(p) > _autoLockAfter) {
        _lock();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _saveNow();
    _endIncognito();
    if (_secureOn) _setSecure(false);
    _urlCtrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  // ───────────────────────── القفل ─────────────────────────

  void _lock() {
    if (!mounted || _stage != _Stage.ready) return;
    FocusManager.instance.primaryFocus?.unfocus();
    // أغلق أي نافذة مفتوحة فوق المتصفح (قائمة التابات مثلًا) حتى لا تظهر فوق شاشة القفل
    Navigator.of(context).popUntil((r) => r is! PopupRoute);
    for (final t in _tabs) {
      t.controller
          .runJavaScript("document.querySelectorAll('video,audio').forEach(function(m){try{m.pause()}catch(e){}})")
          .catchError((_) {});
    }
    setState(() => _stage = _Stage.locked);
    _applySecure();
  }

  Future<void> _afterUnlock() async {
    if (_tabs.isEmpty) await _restore();
    if (!mounted) return;
    setState(() => _stage = _Stage.ready);
    _syncUrlField();
    _applySecure();
  }

  /// "نسيت كلمة السر": مسح كل شيء ثم تعيين كلمة جديدة.
  Future<void> _wipeAll() async {
    await BrowserLock.reset();
    final p = await SharedPreferences.getInstance();
    await p.remove(_kSession);
    await p.remove(_kOrigins);
    await p.remove(_kHistory);
    _history.clear();
    _snap = {};
    _beginF = null;
    _isolated = false;
    await _doCleanup(isolated: true, snap: const {});
    if (!mounted) return;
    setState(() {
      _tabs.clear();
      _cur = 0;
      _lastNormal = null;
      _origins
        ..clear()
        ..add('https://www.instagram.com');
      _stage = _Stage.setup;
    });
  }

  Future<void> _changePassword() async {
    final cur = TextEditingController();
    final nw = TextEditingController();
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(tr('تغيير كلمة السر', 'Change password')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: cur,
              obscureText: true,
              decoration: InputDecoration(labelText: tr('كلمة السر الحالية', 'Current password')),
            ),
            TextField(
              controller: nw,
              obscureText: true,
              decoration: InputDecoration(labelText: tr('كلمة السر الجديدة', 'New password'), errorText: err),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('إلغاء', 'Cancel'))),
            FilledButton(
              onPressed: () async {
                if (nw.text.length < BrowserLock.minLength) {
                  set(() => err = tr('لازم ${BrowserLock.minLength} أحرف على الأقل', 'At least ${BrowserLock.minLength} characters'));
                  return;
                }
                if (!await BrowserLock.verify(cur.text)) {
                  set(() => err = tr('كلمة السر الحالية غير صحيحة', 'Current password is wrong'));
                  return;
                }
                await BrowserLock.setPassword(nw.text);
                if (c.mounted) Navigator.pop(c, true);
              },
              child: Text(tr('حفظ', 'Save')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) _snack(tr('تم تغيير كلمة السر ✓', 'Password changed ✓'));
  }

  // ───────────────────────── منع لقطات الشاشة ─────────────────────────

  void _applySecure() {
    final on = _stage != _Stage.ready || (_active?.incognito ?? false);
    if (on == _secureOn) return;
    _secureOn = on;
    _setSecure(on);
  }

  static Future<void> _setSecure(bool on) async {
    try {
      await _ch.invokeMethod('set_secure', {'on': on});
    } catch (_) {}
  }

  // ───────────────────────── التصفح الخفي ─────────────────────────
  //
  // متصفح أندرويد الداخلي يشارك الكوكيز والكاش بين كل الصفحات، فالعزل يتم هكذا:
  // عند أول تاب خفي نحفظ كوكيز المواقع العادية ثم نمسح الكوكيز (فيبدأ الخفي نظيفًا)،
  // وعند إغلاق آخر تاب خفي نمسح كل ما تراكم (كوكيز، كاش، تخزين المواقع) ونرجّع كوكيز العادي.

  Future<void> _beginIncognito() async {
    Map<String, String>? snap;
    try {
      final r = await _ch.invokeMethod<Map>('cookies_snapshot', {'urls': _origins.toList()});
      snap = {for (final e in (r ?? const {}).entries) '${e.key}': '${e.value}'};
    } catch (_) {}
    if (snap == null) return; // لا نمسح شيئًا إن لم نستطع حفظ لقطة آمنة
    _snap = snap;
    _isolated = true;
    try {
      await _ch.invokeMethod('cookies_clear');
    } catch (_) {}
  }

  void _endIncognito() {
    final b = _beginF;
    if (b == null) return;
    _beginF = null;
    _cleanup = _endInner(b);
  }

  Future<void> _endInner(Future<void> began) async {
    try {
      await began;
    } catch (_) {}
    final snap = _snap;
    final iso = _isolated;
    _snap = {};
    _isolated = false;
    await _doCleanup(isolated: iso, snap: snap);
  }

  static Future<void> _doCleanup({required bool isolated, required Map<String, String> snap}) async {
    if (isolated) {
      try {
        await _ch.invokeMethod('cookies_clear');
      } catch (_) {}
    }
    try {
      final tmp = WebViewController();
      await tmp.clearCache();
      await tmp.clearLocalStorage();
    } catch (_) {}
    if (isolated && snap.isNotEmpty) {
      try {
        await _ch.invokeMethod('cookies_restore', {'map': snap});
      } catch (_) {}
    }
  }



  // ───────────────────────── قايمة الضغط المطول ─────────────────────────

  Future<void> _lpCopy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    _snack(tr('تم النسخ', 'Copied'));
  }

  Future<void> _lpShare(String text) async {
    try {
      await kOverlayCh.invokeMethod('share_text', {'text': text});
    } catch (_) {
      await _lpCopy(text);
    }
  }

  Future<void> _lpOpenTab(_Tab tab, String url) async {
    final ok = await _openTab(incognito: tab.incognito, url: url);
    if (ok) _snack(tr('فُتح في تبويب جديد', 'Opened in a new tab'));
  }

  Future<void> _lpSave(String url, String title, String thumb) async {
    final added = await SavedList.I.add(url, title: title, thumb: thumb);
    _snack(added ? tr('أُضيف للقايمة المحفوظة ✓', 'Added to the saved list ✓') : tr('موجود في القايمة بالفعل.', 'Already in the list.'));
  }

  void _lpVideoJob(_Tab tab, String page, String url, String title, {bool dl = false, bool live = false}) {
    _onVt(tab, jsonEncode({'page': page, 'url': url, 'title': title, 'dl': dl, 'live': live}));
  }

  Future<void> _onLp(_Tab tab, String raw) async {
    if (!mounted || !identical(tab, _active)) return;
    Map<String, dynamic> m;
    try {
      m = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final href = '${m['href'] ?? ''}';
    final img = '${m['img'] ?? ''}';
    final video = '${m['video'] ?? ''}';
    final page = '${m['page'] ?? ''}';
    final title = '${m['title'] ?? ''}'.trim();
    final thumb = '${m['thumb'] ?? ''}';
    final hasVideo = m['hasVideo'] == true;
    final linkOk = href.startsWith('http');
    final imgOk = img.startsWith('http');
    if (!linkOk && !imgOk && !hasVideo) return;
    HapticFeedback.mediumImpact();

    final inc = tab.incognito;
    // أهداف الفيديو: لو الضغط على عنصر فيديو فالصفحة الحالية، ولو على رابط فرابط الصفحة المرتبط به.
    final vPage = hasVideo ? page : (linkOk ? href : '');
    final vUrl = hasVideo ? video : '';
    final canVideo = !inc && vPage.startsWith('http');
    final shown = linkOk ? href : (hasVideo ? page : img);

    final acts = <(IconData, String, VoidCallback)>[];
    if (linkOk) {
      acts.add((Icons.open_in_new_rounded, tr('فتح في تبويب جديد', 'Open in new tab'), () => _lpOpenTab(tab, href)));
      acts.add((Icons.copy_rounded, tr('نسخ الرابط', 'Copy link'), () => _lpCopy(href)));
      acts.add((Icons.share_rounded, tr('مشاركة الرابط', 'Share link'), () => _lpShare(href)));
    }
    if (canVideo) {
      acts.add((Icons.download_rounded, tr('تحميل الفيديو', 'Download video'), () => _lpVideoJob(tab, vPage, vUrl, title, dl: true)));
      acts.add((Icons.translate_rounded, tr('ترجمة الفيديو', 'Translate video'), () => _lpVideoJob(tab, vPage, vUrl, title)));
      if (hasVideo) {
        acts.add((Icons.subtitles_rounded, tr('ترجمة هنا (بدون حفظ)', 'Translate here (no save)'), () => _lpVideoJob(tab, vPage, vUrl, title, live: true)));
      }
      acts.add((Icons.bookmark_add_rounded, tr('إضافة للقايمة المحفوظة', 'Add to saved list'), () => _lpSave(vPage, hasVideo ? title : '', thumb))); // لو الضغط على رابط: الاسم الحقيقي يُجلب من الرابط نفسه
    }
    if (hasVideo && !linkOk) {
      acts.add((Icons.link_rounded, tr('نسخ رابط الصفحة', 'Copy page link'), () => _lpCopy(page)));
      acts.add((Icons.share_rounded, tr('مشاركة رابط الصفحة', 'Share page link'), () => _lpShare(page)));
    }
    if (imgOk) {
      acts.add((Icons.image_outlined, tr('فتح الصورة في تبويب جديد', 'Open image in new tab'), () => _lpOpenTab(tab, img)));
      acts.add((Icons.copy_rounded, tr('نسخ رابط الصورة', 'Copy image link'), () => _lpCopy(img)));
    }
    if (acts.isEmpty) return;

    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1B1B2F),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(shown, maxLines: 2, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12.5, color: Colors.white60)),
            ),
            for (final a in acts)
              ListTile(
                leading: Icon(a.$1),
                title: Text(a.$2),
                onTap: () {
                  Navigator.pop(ctx);
                  a.$3();
                },
              ),
          ]),
        ),
      ),
    );
  }

  // ───────────────────────── زر "ترجمه" تحت الفيديو ─────────────────────────

  void _injectLp(_Tab tab) {
    tab.controller.runJavaScript(kLpJs).catchError((_) {});
  }

  void _injectVt(_Tab tab) {
    _injectLp(tab);
    if (tab.incognito) return;
    tab.controller.runJavaScript(kVtJs).catchError((_) {});
  }

  void _vtState(_Tab tab, String s) {
    tab.controller.runJavaScript("window.__vtState&&window.__vtState('$s')").catchError((_) {});
  }

  /// إنستجرام/فيسبوك: لو الزر لقي الرابط المباشر من جوه الصفحة (بجلسة المستخدم) نستخدمه ونتجاوز الاستخراج الخارجي.
  bool _pageDirect(String page, String url) {
    if (!url.startsWith('http')) return false;
    final h = (Uri.tryParse(page)?.host ?? '').toLowerCase();
    return h.endsWith('instagram.com') || h.endsWith('facebook.com') || h == 'fb.watch' || h.endsWith('.fb.com');
  }

  void _onVt(_Tab tab, String raw) {
    Map<String, dynamic> m;
    try {
      m = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final saveOnly = m['dl'] == true;
    final live = m['live'] == true;
    final page = '${m['page'] ?? ''}';
    final url = '${m['url'] ?? ''}';
    final ck = '${m['cookie'] ?? ''}';
    if (ck.isNotEmpty) LinkDownloader.rememberCookiesForUrl(page.isNotEmpty ? page : url, ck); // تيك توك يحتاج كوكيز الصفحة لتحميل الفيديو
    if (!page.startsWith('http') && !url.startsWith('http')) {
      _vtState(tab, live ? 'lerr' : (saveOnly ? 'derr' : 'err'));
      _snack(saveOnly ? tr('الصفحة دي مش مدعومة للتحميل.', 'This page is not supported for download.') : tr('الصفحة دي مش مدعومة للترجمة.', 'This page is not supported for translation.'));
      return;
    }
    final jt = '${m['title'] ?? ''}'.trim();
    if (live) {
      _vtLive(tab, page, url, jt);
      return;
    }
    if (saveOnly) {
      _vtDownloadPick(tab, page, url, jt);
      return;
    }
    _vtJobs.add(_VtJob(tab, page, url, jt, DownloadsManager.I.start(_vtName(jt, page), translate: true, queued: true)));
    _snack(_vtJobs.length > 1 || _vtRunning
        ? tr('أُضيف للانتظار، هيتحمّل بعد اللي قبله…', 'Added to the wait list, it will download after the previous one…')
        : saveOnly
            ? tr('جارٍ تحميل الفيديو…', 'Downloading the video…')
            : tr('جارٍ تحميل الفيديو وإضافته للترجمة…', 'Downloading the video and adding it to translation…'));
    _vtPump();
  }

  /// أقل جودة متاحة: الترجمة تحتاج الصوت فقط، فنوفّر الحجم والوقت.
  Quality _vtLowest(List<Quality> o) {
    int q(Quality x) => int.tryParse(RegExp(r'(\d{3,4})p').firstMatch(x.label)?.group(1) ?? '') ?? 0;
    final withQ = o.where((x) => q(x) > 0).toList();
    if (withQ.isEmpty) return o.last;
    withQ.sort((a, b) => q(a).compareTo(q(b)));
    return withQ.first;
  }

  void _vtSendSubs(_VtJob j, List<Cue> cues) {
    final data = jsonEncode([
      for (final c in cues) {'s': c.s, 'e': c.e, 't': c.t}
    ]);
    j.tab.controller
        .runJavaScript('window.__vtSubs&&window.__vtSubs(${jsonEncode(data)}, ${jsonEncode(j.page)})')
        .catchError((_) {});
  }

  /// زر "ترجمة هنا": يجلب الفيديو بأقل جودة كملف مؤقت (للصوت فقط)، يترجمه، ويعرض الترجمة فوق الفيديو
  /// داخل المتصفح. الملف المؤقت يُحذف بعد الترجمة ولا يُحفظ في المعرض ولا يظهر في التحميلات.
  void _vtLive(_Tab tab, String page, String url, String title) {
    final item = DlItem(id: -1, name: _vtName(title, page), time: DateTime.now()); // خارج تبويب التحميلات
    _snack(tr('جارٍ تجهيز الترجمة فوق الفيديو…', 'Preparing subtitles over the video…'));
    _vtRunLive(_VtJob(tab, page, url, title, item, live: true));
  }

  Future<void> _vtRunLive(_VtJob j) async {
    final dl = LinkDownloader();
    final trn = Translator(kDefaultApiKey.trim());
    String? tmpPath;
    var last = -1;
    void pct(int p) {
      if (p == last) return;
      last = p;
      _vtState(j.tab, 'lp:$p');
    }

    try {
      pct(0);
      void dlProg(double? p) => pct(p == null ? 0 : (p * 30).round());
      Downloaded? r;
      if (j.page.startsWith('http') && !_pageDirect(j.page, j.url)) {
        try {
          final ex = await LinkExtractor().extract(j.page);
          if (ex.options.isNotEmpty) r = await _vtGetQuality(dl, j, _vtLowest(ex.options), dlProg);
        } on LoginRequiredException {
          rethrow;
        } on TranslateException {
          r = null; // نجرّب الرابط المباشر
        }
      }
      if (r == null && j.url.startsWith('http')) {
        r = await dl.download(j.url, onProgress: dlProg, cancelled: () => !mounted, referer: j.page, nameHint: j.title);
      }
      if (r == null) {
        throw TranslateException(tr('لم أجد رابط فيديو في هذه الصفحة.', 'No video link found on this page.'));
      }
      tmpPath = r.path;
      final lang = await _vtLang();
      Sfx.play('tr_start');
      await trn.run(
        path: r.path,
        lang: lang,
        name: r.name,
        cancelled: () => !mounted,
        onProgress: (cues, done, total) {
          pct(30 + (total > 0 ? (done * 70 / total).round() : 0));
          _vtSendSubs(j, cues);
        },
      );
      _vtState(j.tab, 'lok');
      Sfx.play('tr_end');
    } on LoginRequiredException catch (e) {
      _vtState(j.tab, 'lerr');
      _snack(tr('${e.message}\nسجّل دخولك من المتصفح وجرّب تاني.', '${e.message}\nLog in from the browser and try again.'));
    } on TranslateException catch (e) {
      _vtState(j.tab, 'lerr');
      _snack(e.message);
    } catch (e) {
      _vtState(j.tab, 'lerr');
      _snack(tr('تعذّرت الترجمة: $e', 'Translation failed: $e'));
    } finally {
      trn.close();
      if (tmpPath != null) {
        try {
          await File(tmpPath).delete();
        } catch (_) {}
      }
    }
  }

  String _vtName(String title, String page) {
    if (title.trim().isNotEmpty) return title.trim();
    final h = Uri.tryParse(page)?.host ?? '';
    return h.isEmpty ? tr('فيديو', 'Video') : h;
  }

  /// زر "تحميل": يفحص الجودات المتاحة، ولو فيه أكثر من جودة يعرضها للاختيار.
  Future<void> _vtDownloadPick(_Tab tab, String page, String url, String title) async {
    Quality? chosen;
    var exTitle = '';
    String? exPage;
    final igDirect = _pageDirect(page, url);
    if (page.startsWith('http') && !igDirect) {
      _snack(tr('جارٍ فحص الجودات المتاحة…', 'Checking available qualities…'));
      try {
        final r = await LinkExtractor().extract(page);
        exTitle = (r.title ?? '').trim();
        exPage = r.page;
        if (r.options.length > 1) {
          if (!mounted) return;
          chosen = await _pickQuality(r.options, exTitle.isEmpty ? title : exTitle);
          if (chosen == null) {
            _vtState(tab, 'dcancel');
            return;
          }
        } else if (r.options.length == 1) {
          chosen = r.options.first;
        }
      } on LoginRequiredException catch (e) {
        _vtState(tab, 'derr');
        _snack(tr('${e.message}\nسجّل دخولك من المتصفح وجرّب تاني.', '${e.message}\nLog in from the browser and try again.'));
        return;
      } catch (_) {
        // تعذّر فحص الجودات: نكمل بالطريقة العادية (الرابط المباشر / استخراج تلقائي)
      }
    }
    final name = _vtName(exTitle.isEmpty ? title : exTitle, page);
    final item = DownloadsManager.I.start(name, quality: chosen?.label, queued: true);
    _vtJobs.add(_VtJob(tab, page, url, title, item, saveOnly: true, quality: chosen, exTitle: exTitle, exPage: exPage));
    _vtState(tab, 'dok'); // الزر يرجع جاهز فورًا لفيديو تاني
    _snack(_vtJobs.length > 1 || _vtRunning
        ? tr('أُضيف للانتظار، هيتحمّل بعد اللي قبله…', 'Added to the wait list, it will download after the previous one…')
        : tr('جارٍ تحميل الفيديو…', 'Downloading the video…'));
    _vtPump();
  }

  Future<Quality?> _pickQuality(List<Quality> opts, String title) {
    return showModalBottomSheet<Quality>(
      context: context,
      backgroundColor: const Color(0xFF14152A),
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
                child: Text(tr('اختر جودة التحميل', 'Choose download quality'),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
              ),
              if (title.trim().isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(title.trim(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white60)),
                ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final o in opts)
                      ListTile(
                        leading: const Icon(Icons.high_quality_rounded),
                        title: Text(o.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: o.info.isEmpty ? null : Text(o.info, style: const TextStyle(fontSize: 12)),
                        onTap: () => Navigator.pop(ctx, o),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<Downloaded?> _vtGetQuality(LinkDownloader dl, _VtJob j, Quality opt, void Function(double?) prog) async {
    final t = j.exTitle.trim().isNotEmpty ? j.exTitle.trim() : (j.title.trim().isEmpty ? 'video' : j.title.trim());
    if (opt.video != null) {
      try {
        return await dl.downloadStreams(opt, t, onProgress: prog, cancelled: () => false);
      } on TranslateException {
        return await dl.download(j.page, onProgress: prog, cancelled: () => false);
      }
    }
    return await dl.download(opt.url, onProgress: prog, cancelled: () => false, referer: j.exPage ?? j.page, nameHint: t);
  }

  Future<void> _vtPump() async {
    if (_vtRunning) return;
    _vtRunning = true;
    try {
      while (_vtJobs.isNotEmpty) {
        final j = _vtJobs.removeAt(0);
        var ok = false;
        try {
          ok = await _vtRun(j);
        } catch (_) {
          DownloadsManager.I.fail(j.item, tr('حدث خطأ غير متوقع', 'Unexpected error'));
        }
        if (!j.saveOnly) _vtState(j.tab, ok ? 'ok' : 'err'); // التحميل حالته في تبويب التحميلات
      }
    } finally {
      _vtRunning = false;
      await Bg.end('btr');
    }
  }

  Future<Lang> _vtLang() async {
    try {
      final p = await SharedPreferences.getInstance();
      final code = p.getString('lang');
      return kLangs.firstWhere((l) => l.code == code, orElse: () => kLangs.first);
    } catch (_) {
      return kLangs.first;
    }
  }

  Future<bool> _vtRun(_VtJob j) async {
    final dl = LinkDownloader();
    final shown = j.title.isEmpty ? tr('فيديو', 'Video') : j.title;
    void progBg(double? p) => Bg.update('btr', j.saveOnly ? tr('جارٍ تحميل الفيديو', 'Downloading video') : tr('جارٍ تحميل الفيديو للترجمة', 'Downloading the video for translation'), shown, pct: p == null ? null : (p * 100).round());
    void prog(double? p) {
      DownloadsManager.I.progress(j.item, p);
      progBg(p);
    }
    DownloadsManager.I.begin(j.item);
    Downloaded? r;
    Sfx.play('dl_start');
    try {
      if (j.quality != null) {
        r = await _vtGetQuality(dl, j, j.quality!, prog);
      }
      // 1) الرابط المباشر اللي طلعناه من الصفحة
      if (r == null && j.url.startsWith('http')) {
        try {
          r = await dl.download(j.url,
              onProgress: prog, cancelled: () => false, referer: j.page, nameHint: j.title);
        } on TranslateException {
          r = null; // مش رابط مباشر صالح: نجرّب نستخرجه من الصفحة نفسها
        }
      }
      // 2) استخراج الفيديو من الصفحة (يوتيوب / إنستجرام / مواقع عادية)
      if (r == null && j.page.startsWith('http')) {
        r = await _vtFromPage(dl, j, prog);
      }
    } on LoginRequiredException catch (e) {
      DownloadsManager.I.fail(j.item, e.message);
      _snack(tr('${e.message}\nسجّل دخولك من المتصفح وجرّب تاني.', '${e.message}\nLog in from the browser and try again.'));
      return false;
    } on TranslateException catch (e) {
      DownloadsManager.I.fail(j.item, e.message);
      _snack(e.message);
      return false;
    } catch (e) {
      DownloadsManager.I.fail(j.item, tr('تعذّر تحميل الفيديو: $e', 'Could not download the video: $e'));
      _snack(tr('تعذّر تحميل الفيديو: $e', 'Could not download the video: $e'));
      return false;
    }
    if (r == null) {
      DownloadsManager.I.fail(j.item, tr('لم أجد رابط فيديو في هذه الصفحة.', 'No video link found on this page.'));
      return false;
    }
    Sfx.play('dl_end');
    DownloadsManager.I.rename(j.item, r.name);
    if (j.saveOnly) {
      try {
        DownloadsManager.I.saving(j.item);
        final where = await LinkDownloader.saveToGallery(r.path, r.name);
        try {
          await File(r.path).delete(); // النسخة المؤقتة لم تعد لازمة
        } catch (_) {}
        Bg.done(tr('تم تحميل الفيديو', 'Video downloaded'), r.name);
        DownloadsManager.I.done(j.item, where: where);
        _snack(tr('تم حفظ الفيديو في: $where', 'Video saved to: $where'));
        return true;
      } on TranslateException catch (e) {
        DownloadsManager.I.fail(j.item, e.message);
        _snack(e.message);
        return false;
      } catch (e) {
        DownloadsManager.I.fail(j.item, tr('تعذّر حفظ الفيديو: $e', 'Could not save the video: $e'));
        _snack(tr('تعذّر حفظ الفيديو: $e', 'Could not save the video: $e'));
        return false;
      }
    }
    DownloadsManager.I.done(j.item);
    final lang = await _vtLang();
    final n = await QueueManager.I.add([(path: r.path, name: r.name)], lang);
    if (n > 0) {
      Bg.done(tr('اتضاف للطابور', 'Added to the queue'), r.name);
      _snack(tr('أُضيف الفيديو لطابور الترجمة ✓', 'Video added to the translation queue ✓'));
    } else {
      _snack(tr('الفيديو ده موجود في الطابور بالفعل.', 'This video is already in the queue.'));
    }
    return true;
  }

  Future<Downloaded?> _vtFromPage(LinkDownloader dl, _VtJob j, void Function(double?) prog) async {
    final r = await LinkExtractor().extract(j.page);
    if (r.options.isEmpty) throw TranslateException(tr('لم أجد رابط فيديو في هذه الصفحة.', 'No video link found on this page.'));
    final opt = _vtPick(r.options);
    final title = (r.title ?? j.title).trim().isEmpty ? 'video' : (r.title ?? j.title).trim();
    if (opt.video != null) {
      try {
        return await dl.downloadStreams(opt, title, onProgress: prog, cancelled: () => false);
      } on TranslateException {
        // فشلت الجودة المنفصلة (صورة/صوت): نجرّب النسخة الجاهزة، زي ما بيحصل في الشاشة الرئيسية
        return await dl.download(j.page, onProgress: prog, cancelled: () => false);
      }
    }
    return await dl.download(opt.url,
        onProgress: prog, cancelled: () => false, referer: r.page, nameHint: title);
  }

  /// للترجمة مش محتاجين أعلى جودة: نختار أعلى جودة لحد 720p (أسرع تحميل ورفع).
  Quality _vtPick(List<Quality> o) {
    int q(Quality x) => int.tryParse(RegExp(r'(\d{3,4})p').firstMatch(x.label)?.group(1) ?? '') ?? 0;
    final withQ = o.where((x) => q(x) > 0).toList();
    if (withQ.isEmpty) return o.first;
    withQ.sort((a, b) => q(b).compareTo(q(a)));
    for (final x in withQ) {
      if (q(x) <= 720) return x;
    }
    return withQ.last;
  }

  // ───────────────────────── التابات ─────────────────────────

  Uri _toUri(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return Uri.parse('https://www.google.com');
    try {
      if (t.contains(' ') || (!t.contains('.') && !t.contains('://'))) {
        return Uri.https('www.google.com', '/search', {'q': t});
      }
      return Uri.parse(t.contains('://') ? t : 'https://$t');
    } catch (_) {
      return Uri.https('www.google.com', '/search', {'q': t});
    }
  }

  _Tab _createTab(String raw, bool incognito, {bool lazy = false, String title = ''}) {
    final c = WebViewController();
    final start = _toUri(raw).toString();
    final tab = _Tab(id: _nextId++, incognito: incognito, controller: c, url: start)..title = title;
    c
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setUserAgent(_ua)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (r) {
          final s = Uri.tryParse(r.url)?.scheme ?? '';
          const ok = ['http', 'https', 'about', 'data', 'blob'];
          return ok.contains(s) ? NavigationDecision.navigate : NavigationDecision.prevent;
        },
        onPageStarted: (u) {
          _onUrl(tab, u);
          _injectVt(tab);
        },
        onPageFinished: (u) {
          _onUrl(tab, u);
          _fetchTitle(tab);
          _injectVt(tab);
        },
        onUrlChange: (ch) => _onUrl(tab, ch.url),
        onProgress: (p) {
          tab.progress = p;
          if (mounted && identical(tab, _active)) setState(() {});
        },
      ));
    // زر "ترجمه" لا يعمل في التابات الخفية (حتى لا يُحفظ اسم الفيديو أو ملفه)
    if (!incognito) {
      c.addJavaScriptChannel('VT', onMessageReceived: (m) => _onVt(tab, m.message));
    }
    c.addJavaScriptChannel('LP', onMessageReceived: (m) => _onLp(tab, m.message));
    if (lazy) {
      tab.pending = start;
    } else {
      c.loadRequest(Uri.parse(start));
    }
    return tab;
  }

  void _select(_Tab t) {
    final i = _tabs.indexOf(t);
    if (i < 0) return;
    _cur = i;
    final p = t.pending;
    if (p != null) {
      t.pending = null;
      t.controller.loadRequest(Uri.parse(p));
    }
    if (!t.incognito) _lastNormal = t;
    _syncUrlField();
    _applySecure();
  }

  void _syncUrlField() {
    final a = _active;
    if (a != null && !_focus.hasFocus) _urlCtrl.text = a.url;
  }

  Future<bool> _openTab({required bool incognito, String? url}) async {
    if (_tabs.length >= _maxTabs) {
      _snack(tr('وصلت للحد الأقصى ($_maxTabs تابات). أغلق تابًا أولًا.', 'Maximum reached ($_maxTabs tabs). Close a tab first.'));
      return false;
    }
    if (incognito) {
      await (_beginF ??= _beginIncognito());
    }
    if (!mounted) return false;
    final t = _createTab(url ?? '', incognito);
    setState(() {
      _tabs.add(t);
      _select(t);
    });
    _scheduleSave();
    return true;
  }

  void _removeTabs(List<_Tab> rm) {
    if (rm.isEmpty) return;
    final cur = _active;
    final oldIdx = _ci;
    for (final t in rm) {
      t.controller.loadRequest(Uri.parse('about:blank')); // يوقف أي صوت/فيديو
      _tabs.remove(t);
      if (identical(_lastNormal, t)) _lastNormal = null;
    }
    if (_tabs.isEmpty) {
      final t = _createTab('', false);
      _tabs.add(t);
      _select(t);
    } else if (cur != null && _tabs.contains(cur)) {
      _select(cur);
    } else {
      _select(_tabs[oldIdx >= _tabs.length ? _tabs.length - 1 : oldIdx]);
    }
  }

  void _afterRemove() {
    if (!_tabs.any((t) => t.incognito)) _endIncognito();
    _scheduleSave();
  }

  void _closeTab(_Tab t) {
    setState(() => _removeTabs([t]));
    _afterRemove();
  }

  void _closeAllIncognito() {
    final list = _tabs.where((t) => t.incognito).toList();
    if (list.isEmpty) return;
    setState(() => _removeTabs(list));
    _afterRemove();
  }

  void _onUrl(_Tab tab, String? u) {
    if (!mounted) return;
    if (u != null && u.isNotEmpty) {
      tab.url = u;
      if (!tab.incognito) _rememberOrigin(u);
      if (identical(tab, _active)) _syncUrlField();
    }
    _refreshNav(tab);
    if (!tab.incognito) _scheduleSave();
  }

  Future<void> _refreshNav(_Tab tab) async {
    try {
      final b = await tab.controller.canGoBack();
      final f = await tab.controller.canGoForward();
      tab.canBack = b;
      tab.canFwd = f;
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> _fetchTitle(_Tab tab) async {
    try {
      final t = await tab.controller.getTitle();
      if (t != null && t.trim().isNotEmpty) tab.title = t.trim();
    } catch (_) {}
    if (mounted) setState(() {});
    if (!tab.incognito) {
      _addHistory(tab);
      _scheduleSave();
    }
  }

  void _addHistory(_Tab t) {
    if (t.incognito || !t.url.startsWith('http')) return;
    if (_history.isNotEmpty && _history.first['u'] == t.url) {
      if (t.title.isNotEmpty) _history.first['t'] = t.title;
      return;
    }
    _history.insert(0, {'u': t.url, 't': t.title, 'd': '${DateTime.now().millisecondsSinceEpoch}'});
    if (_history.length > _maxHistory) _history.removeRange(_maxHistory, _history.length);
  }

  void _rememberOrigin(String u) {
    final uri = Uri.tryParse(u);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return;
    if (uri.scheme != 'http' && uri.scheme != 'https') return;
    _origins.add('${uri.scheme}://${uri.host}');
  }

  // ───────────────────────── حفظ واسترجاع الجلسة ─────────────────────────
  // التابات العادية فقط تُحفظ؛ التابات الخفية لا تُحفظ أبدًا.

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 700), _saveNow);
  }

  void _saveNow() {
    if (_stage != _Stage.ready && _tabs.isEmpty) return;
    final normal = _tabs.where((t) => !t.incognito).toList();
    var active = 0;
    final cur = _active;
    final ref = (cur != null && !cur.incognito) ? cur : _lastNormal;
    if (ref != null) {
      final i = normal.indexOf(ref);
      if (i >= 0) active = i;
    }
    final session = jsonEncode({
      'active': active,
      'tabs': [
        for (final t in normal)
          if ((t.pending ?? t.url).startsWith('http')) <String, String>{'u': t.pending ?? t.url, 't': t.title},
      ],
    });
    final origins = _origins.take(80).toList();
    final hist = jsonEncode(_history);
    () async {
      try {
        final p = await SharedPreferences.getInstance();
        await p.setString(_kSession, session);
        await p.setStringList(_kOrigins, origins);
        await p.setString(_kHistory, hist);
      } catch (_) {}
    }();
  }

  Future<void> _restore() async {
    final p = await SharedPreferences.getInstance();
    _origins.addAll(p.getStringList(_kOrigins) ?? const []);
    try {
      final h = jsonDecode(p.getString(_kHistory) ?? '[]') as List;
      _history
        ..clear()
        ..addAll([
          for (final e in h)
            if (e is Map) <String, String>{for (final k in e.entries) '${k.key}': '${k.value}'},
        ]);
    } catch (_) {}
    var restored = <Map<String, dynamic>>[];
    var active = 0;
    try {
      final raw = p.getString(_kSession);
      if (raw != null) {
        final m = jsonDecode(raw) as Map<String, dynamic>;
        restored = [
          for (final e in (m['tabs'] as List? ?? const []))
            if (e is Map && '${e['u']}'.startsWith('http')) Map<String, dynamic>.from(e),
        ];
        active = (m['active'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {}
    if (restored.length > _maxTabs) restored = restored.sublist(0, _maxTabs);
    if (active < 0 || active >= restored.length) active = 0;

    for (var i = 0; i < restored.length; i++) {
      final u = '${restored[i]['u']}';
      _rememberOrigin(u);
      _tabs.add(_createTab(u, false, lazy: i != active, title: '${restored[i]['t'] ?? ''}'));
    }

    final init = widget.initial;
    if (init != null && init.startsWith('http')) {
      final same = _tabs.where((t) => !t.incognito && (t.pending ?? t.url) == init).toList();
      if (same.isNotEmpty) {
        _select(same.first);
        return;
      }
      if (_tabs.length < _maxTabs) {
        final t = _createTab(init, false);
        _tabs.add(t);
        _select(t);
        return;
      }
    }
    if (_tabs.isEmpty) {
      final t = _createTab('', false);
      _tabs.add(t);
      _select(t);
    } else {
      _select(_tabs[active]);
    }
  }

  // ───────────────────────── واجهة التابات ─────────────────────────

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  String _fmt(String? ms) {
    final v = int.tryParse(ms ?? '');
    if (v == null) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(v);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }

  Future<void> _showHistory() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(sheet).size.height * 0.8),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
                child: Row(children: [
                  Expanded(
                    child: Text(tr('السجل (${_history.length})', 'History (${_history.length})'),
                        style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      Navigator.pop(sheet);
                      await _clearDialog();
                    },
                    icon: const Icon(Icons.delete_sweep_rounded),
                    label: Text(tr('مسح', 'Clear')),
                  ),
                ]),
              ),
              if (_history.isEmpty)
                Padding(padding: EdgeInsets.all(32), child: Text(tr('السجل فاضي', 'History is empty')))
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _history.length,
                    itemBuilder: (_, i) {
                      final h = _history[i];
                      final host = Uri.tryParse(h['u'] ?? '')?.host ?? '';
                      final t = (h['t'] ?? '').isNotEmpty ? h['t']! : host;
                      return ListTile(
                        leading: const Icon(Icons.history_rounded),
                        title: Text(t, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text('$host  •  ${_fmt(h['d'])}',
                            maxLines: 1, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr),
                        trailing: IconButton(
                          tooltip: tr('حذف من السجل', 'Delete from history'),
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _history.removeAt(i);
                            setSheet(() {});
                            _scheduleSave();
                          },
                        ),
                        onTap: () {
                          Navigator.pop(sheet);
                          _go(h['u'] ?? '');
                        },
                      );
                    },
                  ),
                ),
              const SizedBox(height: 8),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _clearDialog() async {
    var hist = true, cache = true, tabs = false, cookies = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) {
          Widget opt(String t, bool v, ValueChanged<bool> on, {String? sub}) => CheckboxListTile(
                value: v,
                onChanged: (x) => set(() => on(x ?? false)),
                title: Text(t),
                subtitle: sub == null ? null : Text(sub, style: const TextStyle(fontSize: 12)),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
              );
          return AlertDialog(
            title: Text(tr('مسح بيانات التصفح', 'Clear browsing data')),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                opt(tr('سجل الصفحات', 'Page history'), hist, (x) => hist = x),
                opt(tr('الكاش وتخزين المواقع', 'Cache and site storage'), cache, (x) => cache = x),
                opt(tr('التابات المحفوظة', 'Saved tabs'), tabs, (x) => tabs = x, sub: tr('يقفل التابات العادية المفتوحة ولا يرجّعها المرة الجاية', 'Closes the open normal tabs and does not restore them next time')),
                opt(tr('الكوكيز وتسجيلات الدخول', 'Cookies and logins'), cookies, (x) => cookies = x, sub: tr('يشمل تسجيل دخول إنستجرام في التطبيق', 'Includes the Instagram login inside the app')),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('إلغاء', 'Cancel'))),
              FilledButton(
                onPressed: (hist || cache || tabs || cookies) ? () => Navigator.pop(c, true) : null,
                child: Text(tr('مسح', 'Clear')),
              ),
            ],
          );
        },
      ),
    );
    if (ok != true || !mounted) return;
    await _clearData(hist: hist, cache: cache, tabs: tabs, cookies: cookies);
  }

  Future<void> _clearData({
    required bool hist,
    required bool cache,
    required bool tabs,
    required bool cookies,
  }) async {
    final p = await SharedPreferences.getInstance();
    if (hist) {
      _history.clear();
      await p.remove(_kHistory);
    }
    if (tabs) {
      await p.remove(_kSession);
      if (mounted) {
        setState(() => _removeTabs(_tabs.where((t) => !t.incognito).toList()));
        _afterRemove();
      }
    }
    if (cookies) {
      _snap = {}; // لا نرجّع كوكيز قديمة بعد انتهاء التصفح الخفي
      try {
        await _ch.invokeMethod('cookies_clear');
      } catch (_) {}
      _origins
        ..clear()
        ..add('https://www.instagram.com');
      await p.remove(_kOrigins);
    }
    if (cache) {
      try {
        final tmp = WebViewController();
        await tmp.clearCache();
        await tmp.clearLocalStorage();
      } catch (_) {}
    }
    _snack(tr('تم المسح ✓', 'Cleared ✓'));
  }

  Future<bool?> _chooseKind() {
    return showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(tr('فتح تاب جديد', 'Open a new tab'), style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.tab_rounded, size: 28),
            title: Text(tr('تاب عادي', 'Normal tab')),
            subtitle: Text(tr('يتحفظ ويفتح تاني آخر مرة تدخل المتصفح', 'Saved and reopened the next time you enter the browser')),
            onTap: () => Navigator.pop(c, false),
          ),
          ListTile(
            leading: const Icon(Icons.visibility_off_rounded, size: 28, color: _kIncog),
            title: Text(tr('تاب خفي', 'Private tab')),
            subtitle: Text(tr('مبيتحفظش، ويتمسح كل أثره (كوكيز وكاش) أول ما تقفله', 'Not saved, and all its traces (cookies and cache) are erased when you close it')),
            onTap: () => Navigator.pop(c, true),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }

  Future<bool> _addTabFlow() async {
    final incog = await _chooseKind();
    if (incog == null) return false;
    return _openTab(incognito: incog);
  }

  Future<void> _showTabs() async {
    FocusManager.instance.primaryFocus?.unfocus();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) {
          void refresh() {
            if (sheet.mounted) setSheet(() {});
          }

          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.of(sheet).size.height * 0.75),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 8, 4),
                  child: Row(children: [
                    Expanded(
                      child: Text(tr('التابات (${_tabs.length})', 'Tabs (${_tabs.length})'),
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    ),
                    if (_tabs.any((t) => t.incognito))
                      TextButton(
                        onPressed: () {
                          _closeAllIncognito();
                          refresh();
                        },
                        child: Text(tr('إغلاق الخفية', 'Close private')),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: () async {
                        final ok = await _addTabFlow();
                        if (ok && sheet.mounted) Navigator.pop(sheet);
                      },
                      icon: const Icon(Icons.add_rounded),
                      label: Text(tr('تاب جديد', 'New tab')),
                    ),
                  ]),
                ),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _tabs.length,
                    itemBuilder: (_, i) {
                      final t = _tabs[i];
                      final sel = i == _ci;
                      final host = Uri.tryParse(t.pending ?? t.url)?.host ?? '';
                      final title = t.title.isNotEmpty ? t.title : (host.isNotEmpty ? host : tr('تاب جديد', 'New tab'));
                      return ListTile(
                        selected: sel,
                        selectedTileColor: Theme.of(sheet).colorScheme.primary.withValues(alpha: 0.10),
                        leading: Icon(
                          t.incognito ? Icons.visibility_off_rounded : Icons.public_rounded,
                          color: t.incognito ? _kIncog : null,
                        ),
                        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(
                          t.incognito ? tr('خفي • $host', 'Private • $host') : host,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection: TextDirection.ltr,
                          textAlign: TextAlign.start,
                        ),
                        trailing: IconButton(
                          tooltip: tr('إغلاق التاب', 'Close tab'),
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _closeTab(t);
                            refresh();
                          },
                        ),
                        onTap: () {
                          setState(() => _select(t));
                          Navigator.pop(sheet);
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
              ]),
            ),
          );
        },
      ),
    );
  }

  Future<void> _onMenu(String v) async {
    switch (v) {
      case 'new':
        await _addTabFlow();
        break;
      case 'closeIncog':
        _closeAllIncognito();
        break;
      case 'history':
        await _showHistory();
        break;
      case 'downloads':
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DownloadsPage()));
        break;
      case 'clear':
        await _clearDialog();
        break;
      case 'lock':
        _lock();
        break;
      case 'pw':
        await _changePassword();
        break;
    }
  }

  // ───────────────────────── تصفح وأزرار ─────────────────────────

  void _go(String v) {
    _focus.unfocus();
    final a = _active;
    if (a == null) return;
    a.pending = null;
    a.controller.loadRequest(_toUri(v));
  }

  Future<void> _use() async {
    final a = _active;
    if (a == null) return;
    final u = (await a.controller.currentUrl()) ?? a.url;
    if (!mounted) return;
    if (!u.startsWith('http')) {
      _snack(tr('افتح صفحة فيها الفيديو أولًا.', 'Open a page with the video first.'));
      return;
    }
    Navigator.of(context).pop(u);
  }

  Widget _tabsButton(Color color) {
    return IconButton(
      tooltip: tr('التابات', 'Tabs'),
      onPressed: _showTabs,
      icon: Container(
        width: 26,
        height: 26,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border.all(color: color, width: 2),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Text('${_tabs.length}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color)),
      ),
    );
  }

  Widget _main(BuildContext context) {
    final a = _active;
    final incog = a?.incognito ?? false;
    final iconColor = incog ? _kIncog : (Theme.of(context).iconTheme.color ?? Colors.white);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: incog ? _kIncogBar : null,
        titleSpacing: 0,
        leading: IconButton(
          tooltip: tr('إغلاق', 'Close'),
          icon: const Icon(Icons.close_rounded),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: TextField(
          controller: _urlCtrl,
          focusNode: _focus,
          keyboardType: TextInputType.url,
          textDirection: TextDirection.ltr,
          textInputAction: TextInputAction.go,
          onSubmitted: _go,
          enableSuggestions: !incog,
          autocorrect: !incog,
          enableIMEPersonalizedLearning: !incog,
          style: const TextStyle(fontSize: 14),
          decoration: InputDecoration(
            hintText: incog ? tr('بحث خفي', 'Private search') : tr('اكتب رابطًا أو كلمة للبحث', 'Type a link or a search word'),
            isDense: true,
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.08),
            prefixIcon: incog ? const Icon(Icons.visibility_off_rounded, size: 18, color: _kIncog) : null,
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
          ),
        ),
        actions: [
          IconButton(
            tooltip: tr('تحديث', 'Refresh'),
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => a?.controller.reload(),
          ),
        ],
        bottom: (a != null && a.progress < 100)
            ? PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3, value: a.progress / 100),
              )
            : null,
      ),
      body: IndexedStack(
        index: _ci,
        children: [
          for (final t in _tabs)
            KeyedSubtree(
              key: ValueKey(t.id),
              child: WebViewWidget(controller: t.controller),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          color: incog ? _kIncogBar : null,
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
          child: Row(children: [
            IconButton(
              tooltip: tr('رجوع', 'Back'),
              icon: const Icon(Icons.arrow_back_rounded),
              onPressed: (a?.canBack ?? false) ? () => a?.controller.goBack() : null,
            ),
            IconButton(
              tooltip: tr('للأمام', 'Forward'),
              icon: const Icon(Icons.arrow_forward_rounded),
              onPressed: (a?.canFwd ?? false) ? () => a?.controller.goForward() : null,
            ),
            const SizedBox(width: 4),
            Expanded(
              child: FilledButton.icon(
                onPressed: _use,
                icon: const Icon(Icons.download_rounded),
                label: Text(tr('استخدم الرابط', 'Use the link')),
              ),
            ),
            _tabsButton(iconColor),
            PopupMenuButton<String>(
              tooltip: tr('المزيد', 'More'),
              onSelected: _onMenu,
              itemBuilder: (_) => [
                PopupMenuItem(value: 'new', child: Text(tr('تاب جديد', 'New tab'))),
                if (_tabs.any((t) => t.incognito))
                  PopupMenuItem(value: 'closeIncog', child: Text(tr('إغلاق كل التابات الخفية', 'Close all private tabs'))),
                PopupMenuItem(value: 'history', child: Text(tr('السجل', 'History'))),
                PopupMenuItem(value: 'downloads', child: Text(tr('التحميلات', 'Downloads'))),
                PopupMenuItem(value: 'clear', child: Text(tr('مسح بيانات التصفح', 'Clear browsing data'))),
                PopupMenuItem(value: 'lock', child: Text(tr('قفل المتصفح الآن', 'Lock the browser now'))),
                PopupMenuItem(value: 'pw', child: Text(tr('تغيير كلمة السر', 'Change password'))),
              ],
            ),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = _stage == _Stage.ready;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_stage != _Stage.ready) {
          Navigator.of(context).pop();
          return;
        }
        final a = _active;
        if (a != null && await a.controller.canGoBack()) {
          await a.controller.goBack();
        } else if (mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          // نُبقي التابات في الذاكرة (Offstage) أثناء القفل حتى ترجع كما كانت بعد فتح القفل
          if (_tabs.isNotEmpty) Offstage(offstage: !ready, child: _main(context)),
          if (!ready)
            Positioned.fill(
              child: _stage == _Stage.loading
                  ? const Scaffold(body: Center(child: CircularProgressIndicator()))
                  : BrowserLockView(
                      key: ValueKey(_stage),
                      setup: _stage == _Stage.setup,
                      onDone: _afterUnlock,
                      onClose: () => Navigator.of(context).pop(),
                      onForgot: _wipeAll,
                    ),
            ),
        ],
      ),
    );
  }
}
