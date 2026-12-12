import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_lock.dart';
import 'app_menu.dart';
import 'downloads_manager.dart';
import 'downloads_page.dart';
import 'background.dart';
import 'browser_page.dart';
import 'history.dart';
import 'instagram.dart';
import 'link_download.dart';
import 'overlay_page.dart';
import 'player_page.dart';
import 'settings.dart';
import 'queue_manager.dart';
import 'queue_page.dart';
import 'saved_list.dart';
import 'translator.dart';
import 'updater.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await AppSettings.I.load();
  await DownloadsManager.I.load();
  await SavedList.I.load();
  runApp(const App());
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: AppSettings.I,
      builder: (context, _) => MaterialApp(
        title: tr('مترجم الفيديو', 'Video Translator'),
        debugShowCheckedModeBanner: false,
        locale: AppSettings.I.locale,
        supportedLocales: const [Locale('ar'), Locale('en')],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: kPrimary, brightness: Brightness.dark),
          scaffoldBackgroundColor: const Color(0xFF0D0E1A),
        ),
        builder: (context, child) => LockGate(child: child ?? const SizedBox()),
        home: const HomePage(),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  SharedPreferences? _prefs;
  final String _apiKey = kDefaultApiKey;
  Lang _lang = kLangs.first;
  List<Map<String, String>> _recents = [];
  bool _picking = false;
  final TextEditingController _linkCtrl = TextEditingController();
  final LinkDownloader _dl = LinkDownloader();
  bool _downloading = false, _cancelDl = false;
  double? _dlProgress;
  final LinkExtractor _ex = LinkExtractor();
  bool _extracting = false;
  List<Quality> _options = [];
  final TextEditingController _directCtrl = TextEditingController();
  final Map<String, String> _titles = {};
  final Map<String, Quality> _optByUrl = {};
  bool _igLogged = false;
  bool _igPrompted = false; // سؤال تسجيل الدخول يظهر مرة واحدة لكل رابط إنستجرام
  final Map<String, String> _referers = {};
  static const _shareCh = MethodChannel('share_intent');
  final GlobalKey<ScaffoldState> _sk = GlobalKey<ScaffoldState>();

  void _onSettings() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    AppSettings.I.addListener(_onSettings);
    _load();
    QueueManager.I.load();
    // رابط يصل أثناء فتح التطبيق (مشاركة من تطبيق آخر)
    _shareCh.setMethodCallHandler((call) async {
      if (call.method == 'shared') _onShared(call.arguments as String?);
      if (call.method == 'event') _onEvent(call.arguments);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await _askFirstRunPermissions();
      if (!mounted) return;
      UpdateChecker.checkOnStartup(context);
      // رابط فتح التطبيق من الأساس (تشغيل بارد)
      try {
        final t = await _shareCh.invokeMethod<String>('initial');
        if (t != null) _onShared(t);
      } catch (_) {}
      // فيديو مُشارَك كملف، أو أمر جاء من الأزرار العايمة فوق التطبيقات الأخرى
      try {
        final ev = await _shareCh.invokeMethod<Object>('initial_event');
        if (ev != null) _onEvent(ev);
      } catch (_) {}
    });
  }

  /// أول تشغيل: يشرح الصلاحيات (الإشعارات، تجاوز تحسين البطارية، تثبيت التطبيقات) ويطلبها بالترتيب.
  /// الإنترنت وحفظ الفيديوهات في المعرض لا يحتاجان موافقة يدوية.
  Future<void> _askFirstRunPermissions() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getBool('perms_asked_v2') == true) return;
      const ch = MethodChannel('audio_extractor');
      final st = Map<String, dynamic>.from(await ch.invokeMethod('perm_state') as Map);
      final needNotif = st['notif'] != true;
      final needBat = st['battery'] != true;
      final needInst = st['install'] != true;
      if (!needNotif && !needBat && !needInst) {
        await p.setBool('perms_asked_v2', true);
        return;
      }
      if (!mounted) return;
      Widget row(IconData i, String t) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(i, size: 20, color: Colors.white70),
              const SizedBox(width: 10),
              Expanded(child: Text(t, style: const TextStyle(height: 1.5))),
            ]),
          );
      final go = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: Text(tr('صلاحيات التطبيق', 'App permissions')),
          content: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('لكي يعمل التطبيق بشكل كامل يحتاج الصلاحيات التالية:', 'For the app to work fully it needs these permissions:'), style: TextStyle(height: 1.5)),
              const SizedBox(height: 14),
              if (needNotif) row(Icons.notifications_active_outlined, tr('الإشعارات: لعرض تقدم الترجمة والتحميل.', 'Notifications: to show translation and download progress.')),
              if (needBat)
                row(Icons.battery_charging_full_rounded,
                    tr('تجاوز تحسين البطارية: ليكمل الترجمة والتحميل في الخلفية دون أن يوقفه النظام.', 'Battery optimization bypass: so translation and downloads continue in the background.')),
              if (needInst) row(Icons.system_update_alt_rounded, tr('تثبيت التطبيقات: لتثبيت التحديثات الجديدة.', 'Install apps: to install new updates.')),
              const SizedBox(height: 4),
              Text(tr('ستظهر لك نوافذ النظام تباعًا؛ اضغط "سماح" في كل واحدة.', 'System dialogs will appear one by one; tap "Allow" on each.'),
                  style: TextStyle(color: Colors.white60, fontSize: 12.5, height: 1.5)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('لاحقًا', 'Later'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('متابعة', 'Continue'))),
          ],
        ),
      );
      await p.setBool('perms_asked_v2', true);
      if (go != true) return;
      if (needNotif) await ch.invokeMethod('request_notif');
      if (needBat) await ch.invokeMethod('request_battery');
      if (needInst) await ch.invokeMethod('open_install_settings');
    } catch (_) {}
  }

  String? _firstUrl(String? raw) {
    final m = RegExp(r'https?://[^\s]+', caseSensitive: false).firstMatch(raw ?? '');
    if (m == null) return null;
    return m.group(0)!.replaceAll(RegExp(r'[)\]}>.,;!؟،"\x27]+$'), '');
  }

  Future<void> _moveToBack() async {
    try {
      await kOverlayCh.invokeMethod('move_to_back');
    } catch (_) {}
  }

  /// رابط وصل من تطبيق آخر (مشاركة): نسأل المستخدم يحفظ أم يترجم أم يضيف للقايمة.
  Future<void> _onShared(String? raw) async {
    if (!mounted) return;
    final url = _firstUrl(raw);
    if (url == null) {
      _snack(tr('لم أجد رابطًا في المحتوى المشارَك.', 'No link found in the shared content.'));
      return;
    }
    await _handleIncomingLink(url);
  }

  Future<String?> _askIncomingAction(String url) {
    Widget opt(IconData i, String t, String sub, String v, BuildContext ctx) => ListTile(
          leading: Icon(i, color: kLight),
          title: Text(t),
          subtitle: Text(sub, style: const TextStyle(fontSize: 12)),
          onTap: () => Navigator.pop(ctx, v),
        );
    return showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1B1B2F),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(tr('وصلني رابط فيديو', 'Video link received'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(url, maxLines: 2, overflow: TextOverflow.ellipsis, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12, color: Colors.white54)),
            ),
            opt(Icons.download_rounded, tr('حفظ الفيديو', 'Save video'), tr('تحميل الفيديو في المعرض بدون ترجمة', 'Download to the gallery without translating'), 'save', ctx),
            opt(Icons.translate_rounded, tr('ترجمة الفيديو', 'Translate video'), tr('تحميل الفيديو وترجمته', 'Download and translate'), 'translate', ctx),
            opt(Icons.bookmark_add_rounded, tr('إضافة للقايمة', 'Add to list'), tr('احفظه لتحمّله أو تترجمه بعدين', 'Keep it to download or translate later'), 'list', ctx),
          ]),
        ),
      ),
    );
  }

  bool _isYtLink(String v) => v.contains('youtube.com') || v.contains('youtu.be');

  /// أقرب جودة لسقف معيّن (الأعلى لحد السقف، وإلا الأدنى المتاحة).
  Quality _pickAuto(List<Quality> o, int cap) {
    int q(Quality x) => int.tryParse(RegExp(r'(\d{3,4})p').firstMatch(x.label)?.group(1) ?? '') ?? 0;
    final withQ = o.where((x) => q(x) > 0).toList()..sort((a, b) => q(b).compareTo(q(a)));
    if (withQ.isEmpty) return o.first;
    for (final x in withQ) {
      if (q(x) <= cap) return x;
    }
    return withQ.last;
  }

  /// يوتيوب: نستخرج الجودات ونختار واحدة تلقائيًا بنفس طريقة المتصفح (اللي بتنجح) بدل التحميل السريع بجودة ثابتة.
  Future<void> _autoPickYoutube(String url, {required bool forTranslate}) async {
    try {
      final r = await _ex.extract(url);
      if (!mounted || r.options.isEmpty) return;
      for (final o in r.options) {
        _optByUrl[o.url] = o;
        _referers[o.url] = r.page;
        if (r.title != null) _titles[o.url] = r.title!;
      }
      final opt = _pickAuto(r.options, forTranslate ? 720 : 1080);
      setState(() {
        _options = r.options;
        _directCtrl.text = opt.url;
      });
    } catch (_) {
      // نكمل بالتحميل السريع العادي
    }
  }

  /// forced: 'save' | 'translate' | 'list' (من الأزرار العايمة). back: الرجوع للتطبيق السابق بعد التنفيذ.
  Future<void> _handleIncomingLink(String url, {String? forced, bool back = false}) async {
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst); // العودة للشاشة الرئيسية
    setState(() {
      _linkCtrl.text = url;
      _directCtrl.clear();
      _options = [];
      _igPrompted = false;
    });
    final act = forced ?? await _askIncomingAction(url);
    if (!mounted) return;
    if (act == null) {
      await _onLinkChanged(url); // أغلق القايمة: يبقى الرابط في الخانة كما كان
      return;
    }
    if (act == 'list') {
      final added = await SavedList.I.add(url);
      _snack(added ? tr('أُضيف للقايمة المحفوظة ✓', 'Added to the saved list ✓') : tr('موجود في القايمة بالفعل.', 'Already in the list.'));
      if (back) await _moveToBack();
      return;
    }
    if (_downloading) {
      _snack(tr('انتظر انتهاء التحميل الحالي ثم جرّب مرة أخرى.', 'Wait for the current download to finish, then try again.'));
      if (back) await _moveToBack();
      return;
    }
    await _onLinkChanged(url);
    if (!mounted) return;
    if (_isYtLink(url)) {
      _snack(tr('جارٍ تجهيز الفيديو…', 'Preparing the video…'));
      await _autoPickYoutube(url, forTranslate: act == 'translate');
      if (!mounted) return;
    }
    if (back) {
      _snack(tr('بدأ التحميل… هتلاقيه في تبويب التحميلات.', 'Download started… find it in the Downloads tab.'));
      unawaited(_fromLink(saveOnly: act == 'save'));
      await Future.delayed(const Duration(milliseconds: 1500));
      await _moveToBack();
    } else {
      await _fromLink(saveOnly: act == 'save');
    }
  }

  Future<void> _onEvent(Object? raw) async {
    if (raw is! Map || !mounted) return;
    final m = Map<String, dynamic>.from(raw);
    switch ('${m['type']}') {
      case 'file':
        await _onSharedFile('${m['path']}', '${m['name']}');
        break;
      case 'quick':
        final url = _firstUrl('${m['url']}');
        if (url == null) {
          _snack(tr('انسخ رابط الفيديو أولًا ثم اضغط الزر.', 'Copy the video link first, then tap the button.'));
          await _moveToBack();
          return;
        }
        _snack(tr('وصل الرابط: ${Uri.tryParse(url)?.host ?? url}', 'Link received: ${Uri.tryParse(url)?.host ?? url}'));
        final a = '${m['action']}';
        final forced = a == 'list' ? 'list' : (a == 'translate' ? 'translate' : 'save');
        await _handleIncomingLink(url, forced: forced, back: forced != 'translate');
        break;
    }
  }

  /// فيديو مُشارَك كملف من تطبيق آخر (معرض، واتساب…): حفظ أو ترجمة أو إضافة للطابور.
  Future<void> _onSharedFile(String path, String name) async {
    if (!mounted) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    Widget opt(IconData i, String t, String sub, String v, BuildContext ctx) => ListTile(
          leading: Icon(i, color: kLight),
          title: Text(t),
          subtitle: Text(sub, style: const TextStyle(fontSize: 12)),
          onTap: () => Navigator.pop(ctx, v),
        );
    final act = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      backgroundColor: const Color(0xFF1B1B2F),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(tr('وصلني فيديو', 'Video received'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: Colors.white54)),
            ),
            opt(Icons.save_alt_rounded, tr('حفظ الفيديو', 'Save video'), tr('حفظ نسخة في المعرض', 'Save a copy to the gallery'), 'save', ctx),
            opt(Icons.translate_rounded, tr('ترجمة الفيديو', 'Translate video'), tr('فتحه وترجمته الآن', 'Open and translate now'), 'translate', ctx),
            opt(Icons.queue_play_next_rounded, tr('إضافة لطابور الترجمة', 'Add to translation queue'), tr('يُترجم بعد الفيديوهات اللي قبله', 'Translated after the videos before it'), 'queue', ctx),
          ]),
        ),
      ),
    );
    if (!mounted) return;
    if (act == null) {
      try {
        await File(path).delete();
      } catch (_) {}
      return;
    }
    if (act == 'save') {
      try {
        final where = await LinkDownloader.saveToGallery(path, name);
        _snack(tr('تم حفظ الفيديو في: $where', 'Video saved to: $where'));
      } on TranslateException catch (e) {
        _snack(e.message);
      } catch (e) {
        _snack(tr('تعذّر حفظ الفيديو: $e', 'Could not save the video: $e'));
      }
      try {
        await File(path).delete();
      } catch (_) {}
    } else if (act == 'queue') {
      final n = await QueueManager.I.add([(path: path, name: name)], _lang);
      _snack(n > 0 ? tr('أُضيف الفيديو لطابور الترجمة ✓', 'Video added to the translation queue ✓') : tr('هذا الفيديو موجود في الطابور بالفعل.', 'This video is already in the queue.'));
    } else {
      await _open(path, name);
    }
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final code = p.getString('lang');
    final rec = <Map<String, String>>[];
    for (final s in p.getStringList('recents') ?? const <String>[]) {
      try {
        rec.add((jsonDecode(s) as Map).map((k, v) => MapEntry(k.toString(), v.toString())));
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _prefs = p;
      _lang = kLangs.firstWhere((l) => l.code == code, orElse: () => kLangs.first);
      _recents = rec;
    });
  }

  Future<void> _pick() async {
    setState(() => _picking = true);
    try {
      final r = await FilePicker.platform.pickFiles(type: FileType.any, allowMultiple: false);
      final f = r?.files.single;
      if (f?.path != null) await _open(f!.path!, f.name);
    } catch (e) {
      _snack(tr('تعذّر فتح الملف: $e', 'Could not open file: $e'));
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  @override
  void dispose() {
    _cancelDl = true;
    AppSettings.I.removeListener(_onSettings);
    _shareCh.setMethodCallHandler(null);
    _linkCtrl.dispose();
    _directCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteLink() async {
    final d = await Clipboard.getData(Clipboard.kTextPlain);
    final t = d?.text?.trim();
    if (t != null && t.isNotEmpty) {
      setState(() => _linkCtrl.text = t);
      _onLinkChanged(t);
    }
  }

  bool _looksIg(String v) => v.contains('instagram.com') || v.contains('instagr.am');

  /// مواقع لازم نستخرج منها الرابط المباشر قبل التحميل (الرابط نفسه صفحة وليس ملف فيديو).
  bool _needsExtract(String v) =>
      _looksIg(v) || v.contains('tiktok.com') || v.contains('facebook.com') || v.contains('fb.watch') || RegExp(r'(^|//)(www\.|m\.)?fb\.com/').hasMatch(v);

  // رابط إنستجرام كامل (فيه مسار بعد الدومين) وليس مجرد كلمة instagram.com
  bool _fullIgLink(String v) => RegExp(r'(instagram\.com|instagr\.am)/\S+', caseSensitive: false).hasMatch(v);

  Future<void> _onLinkChanged(String v) async {
    if (_looksIg(v)) {
      final ok = await InstagramAuth.isLoggedIn();
      if (!mounted) return;
      setState(() => _igLogged = ok);
      // أول ما يوضع رابط إنستجرام وهو غير مسجّل الدخول: نفتح تسجيل الدخول مباشرة
      if (!ok && !_igPrompted && _fullIgLink(v)) {
        _igPrompted = true;
        if (await _askLogin(tr('لتحميل الفيديو من إنستجرام يُفضّل تسجيل الدخول.', 'Logging in is recommended to download from Instagram.'))) {
          await _loginInstagram();
        }
      }
    } else {
      _igPrompted = false;
      if (mounted) setState(() {});
    }
  }

  Future<bool> _loginInstagram() async {
    final ok = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => const InstagramLoginPage()),
    );
    if (ok == true && mounted) {
      setState(() => _igLogged = true);
      _snack(tr('تم تسجيل الدخول إلى إنستجرام ✓', 'Logged in to Instagram ✓'));
    }
    return ok == true;
  }

  Future<void> _logoutInstagram() async {
    if (!await _confirm(tr('تسجيل الخروج من إنستجرام؟', 'Log out of Instagram?'))) return;
    await InstagramAuth.logout();
    if (mounted) setState(() => _igLogged = false);
  }

  Future<bool> _askLogin(String msg) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('تسجيل الدخول مطلوب', 'Login required')),
        content: Text(tr('$msg\nسجّل الدخول بحسابك مرة واحدة وسيتذكّره التطبيق.', '$msg\nLog in once and the app will remember you.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('تسجيل الدخول', 'Log in'))),
        ],
      ),
    );
    return ok == true;
  }

  Widget _igRow() {
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsetsDirectional.only(start: 14, end: 4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        Icon(_igLogged ? Icons.check_circle_rounded : Icons.account_circle_outlined,
            size: 20, color: _igLogged ? const Color(0xFF4ADE80) : Colors.white60),
        const SizedBox(width: 10),
        Expanded(
          child: Text(_igLogged ? tr('مسجّل الدخول في إنستجرام', 'Logged in to Instagram') : tr('غير مسجّل الدخول في إنستجرام', 'Not logged in to Instagram'),
              style: const TextStyle(fontSize: 13)),
        ),
        TextButton(
          onPressed: _igLogged ? _logoutInstagram : _loginInstagram,
          child: Text(_igLogged ? tr('تسجيل خروج', 'Log out') : tr('تسجيل الدخول', 'Log in')),
        ),
      ]),
    );
  }

  Future<void> _fromLink({bool saveOnly = false, bool toQueue = false}) async {
    var direct = _directCtrl.text.trim();
    if (direct.isEmpty && _needsExtract(_linkCtrl.text)) {
      // رابط إنستجرام/تيك توك/فيسبوك: نستخرج الرابط المباشر أولًا (وقد يطلب تسجيل الدخول)
      await _extract();
      if (!mounted) return;
      direct = _directCtrl.text.trim();
      if (direct.isEmpty) return; // أكثر من جودة: يختار المستخدم تبويبًا
    }
    final text = direct.isNotEmpty ? direct : _linkCtrl.text.trim();
    if (text.isEmpty) {
      _snack(tr('الصق رابط الفيديو أولًا.', 'Paste the video link first.'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _downloading = true;
      _cancelDl = false;
      _dlProgress = null;
    });
    Downloaded? r;
    final dli = DownloadsManager.I.start(_titles[text] ?? text, quality: _optByUrl[text]?.label, translate: !saveOnly);
    String? dlErr;
    Sfx.play('dl_start');
    try {
      void prog(double? p) {
        DownloadsManager.I.progress(dli, p);
        Bg.update('dl', tr('جارٍ تحميل الفيديو', 'Downloading video'), _titles[text] ?? text, pct: p == null ? null : (p * 100).round());
        if (mounted) setState(() => _dlProgress = p);
      }

      final opt = _optByUrl[text];
      if (opt?.video != null) {
        try {
          r = await _dl.downloadStreams(
            opt!,
            _titles[text] ?? 'video',
            onProgress: prog,
            cancelled: () => _cancelDl || !mounted,
          );
        } on TranslateException catch (e) {
          // فشلت هذه الجودة (يوتيوب يرفض/يوقف الإرسال): نجرّب النسخة الجاهزة (صوت وصورة معًا)
          final page = _referers[text] ?? _linkCtrl.text.trim();
          if (_cancelDl || !mounted || page.isEmpty) rethrow;
          _snack(tr('${e.message}\nجارٍ المحاولة بجودة أقل…', '${e.message}\nRetrying with lower quality…'));
          setState(() => _dlProgress = null);
          r = await _dl.download(
            page,
            onProgress: prog,
            cancelled: () => _cancelDl || !mounted,
          );
        }
      } else {
        r = await _dl.download(
          text,
          onProgress: prog,
          cancelled: () => _cancelDl || !mounted,
          referer: _referers[text],
          nameHint: _titles[text],
        );
      }
    } on TranslateException catch (e) {
      dlErr = e.message;
      _snack(e.message);
    } catch (e) {
      dlErr = tr('تعذّر تحميل الفيديو: $e', 'Could not download the video: $e');
      _snack(dlErr);
    }
    await Bg.end('dl');
    if (r != null) Sfx.play('dl_end');
    if (r != null) Bg.done(tr('اكتمل تحميل الفيديو', 'Video download complete'), r.name);
    if (r != null) {
      DownloadsManager.I.rename(dli, r.name);
    } else {
      DownloadsManager.I.fail(dli, dlErr ?? tr('أُلغي التحميل', 'Download cancelled'));
    }
    if (mounted) setState(() => _downloading = false);
    if (r != null && mounted) {
      if (saveOnly) {
        try {
          DownloadsManager.I.saving(dli);
          final where = await LinkDownloader.saveToGallery(r.path, r.name);
          try {
            await File(r.path).delete(); // النسخة المؤقتة لم تعد لازمة
          } catch (_) {}
          DownloadsManager.I.done(dli, where: where);
          _snack(tr('تم حفظ الفيديو في: $where', 'Video saved to: $where'));
        } on TranslateException catch (e) {
          DownloadsManager.I.fail(dli, e.message);
          _snack(e.message);
        } catch (e) {
          DownloadsManager.I.fail(dli, tr('تعذّر حفظ الفيديو: $e', 'Could not save the video: $e'));
          _snack(tr('تعذّر حفظ الفيديو: $e', 'Could not save the video: $e'));
        }
      } else if (toQueue) {
        DownloadsManager.I.done(dli);
        _linkCtrl.clear();
        _igPrompted = false;
        _directCtrl.clear();
        setState(() => _options = []);
        final n = await QueueManager.I.add([(path: r.path, name: r.name)], _lang);
        _snack(n > 0 ? tr('أُضيف الفيديو لطابور الترجمة ✓', 'Video added to the translation queue ✓') : tr('هذا الفيديو موجود في الطابور بالفعل.', 'This video is already in the queue.'));
      } else {
        DownloadsManager.I.done(dli);
        _linkCtrl.clear();
        _igPrompted = false;
        _directCtrl.clear();
        setState(() => _options = []);
        await _open(r.path, r.name);
      }
    }
  }

  Future<void> _extract() async {
    final text = _linkCtrl.text.trim();
    if (text.isEmpty) {
      _snack(tr('الصق رابط الصفحة أولًا.', 'Paste the page link first.'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _extracting = true;
      _options = [];
      _directCtrl.clear();
    });
    try {
      final r = await _ex.extract(text);
      if (!mounted) return;
      for (final o in r.options) {
        _optByUrl[o.url] = o;
        _referers[o.url] = r.page;
        if (r.title != null) _titles[o.url] = r.title!;
      }
      setState(() {
        _options = r.options;
        if (r.options.length == 1) _directCtrl.text = r.options.first.url;
      });
      _snack(r.options.length == 1
          ? tr('تم استخراج الرابط المباشر ✓', 'Direct link extracted ✓')
          : tr('وجدت ${r.options.length} جودات، اختر واحدة من التبويبات.', 'Found ${r.options.length} qualities, pick one from the tabs.'));
    } on LoginRequiredException catch (e) {
      if (mounted) setState(() => _extracting = false);
      if (mounted && await _askLogin(e.message) && await _loginInstagram()) {
        await _extract();
      }
      return;
    } on TranslateException catch (e) {
      _snack(e.message);
    } catch (e) {
      _snack(tr('تعذّر قراءة الصفحة: $e', 'Could not read the page: $e'));
    }
    if (mounted) setState(() => _extracting = false);
  }

  Widget _qualityTabs() {
    final cur = _directCtrl.text.trim();
    Quality? sel;
    for (final o in _options) {
      if (o.url == cur) sel = o;
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(tr('الجودات المتاحة (${_options.length}):', 'Available qualities (${_options.length}):'),
            style: const TextStyle(fontSize: 13, color: Colors.white70)),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final o in _options)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ChoiceChip(
                    label: Text(o.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                    selected: o.url == cur,
                    showCheckmark: false,
                    onSelected: (_) => setState(() => _directCtrl.text = o.url),
                  ),
                ),
            ],
          ),
        ),
        if (sel != null && sel.info.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(sel.info, style: const TextStyle(fontSize: 12.5, color: Colors.white60, height: 1.5)),
          ),
      ],
    );
  }

  Widget _linkCard(TextTheme t) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        color: Colors.white.withValues(alpha: 0.06),
        border: Border.all(color: kLight.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: kPrimary.withValues(alpha: 0.25), shape: BoxShape.circle),
              child: Icon(Icons.link_rounded, color: kLight),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('ترجمة فيديو من رابط', 'Translate a video from a link'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                  Text(tr('يوتيوب • رابط مباشر • أو صفحة فيها فيديو لاستخراج رابطه', 'YouTube • direct link • or a page containing a video'),
                      style: t.bodySmall?.copyWith(color: Colors.white60)),
                ],
              ),
            ),
          ]),
          const SizedBox(height: 14),
          TextField(
            controller: _linkCtrl,
            enabled: !_downloading,
            keyboardType: TextInputType.url,
            textDirection: TextDirection.ltr,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _fromLink(),
            onChanged: _onLinkChanged,
            decoration: InputDecoration(
              hintText: 'https://...',
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.06),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
              suffixIcon: IconButton(
                tooltip: tr('لصق', 'Paste'),
                icon: const Icon(Icons.content_paste_rounded),
                onPressed: _downloading ? null : _pasteLink,
              ),
            ),
          ),
          if (_looksIg(_linkCtrl.text)) _igRow(),
          const SizedBox(height: 12),
          if (_downloading) ...[
            Row(children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: LinearProgressIndicator(minHeight: 6, value: _dlProgress),
                ),
              ),
              const SizedBox(width: 12),
              Text(_dlProgress == null ? '…' : '${(_dlProgress! * 100).round()}%',
                  style: const TextStyle(fontWeight: FontWeight.bold)),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(child: Text(tr('جارٍ تحميل الفيديو…', 'Downloading video…'), style: TextStyle(color: Colors.white70))),
              TextButton(onPressed: () => setState(() => _cancelDl = true), child: Text(tr('إلغاء', 'Cancel'))),
            ]),
          ] else ...[
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _extracting ? null : _extract,
                icon: _extracting
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.travel_explore_rounded),
                label: Text(_extracting ? tr('جارٍ فحص الرابط…', 'Checking the link…') : tr('استخراج الرابط المباشر والجودات', 'Extract direct link and qualities')),
              ),
            ),
            if (_options.isNotEmpty) ...[
              const SizedBox(height: 14),
              _qualityTabs(),
            ],
            const SizedBox(height: 14),
            TextField(
              controller: _directCtrl,
              keyboardType: TextInputType.url,
              textDirection: TextDirection.ltr,
              minLines: 1,
              maxLines: 2,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: tr('الرابط المباشر', 'Direct link'),
                hintText: tr('يظهر هنا بعد الاستخراج/اختيار الجودة', 'Appears here after extraction / picking a quality'),
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.06),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                suffixIcon: IconButton(
                  tooltip: tr('نسخ', 'Copy'),
                  icon: const Icon(Icons.copy_rounded, size: 20),
                  onPressed: () {
                    final v = _directCtrl.text.trim();
                    if (v.isEmpty) return;
                    Clipboard.setData(ClipboardData(text: v));
                    _snack(tr('تم نسخ الرابط', 'Link copied'));
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _extracting ? null : _fromLink,
                icon: const Icon(Icons.download_rounded),
                label: Text(tr('حمّل وافتح للترجمة', 'Download and open to translate')),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _extracting ? null : () => _fromLink(toQueue: true),
                icon: const Icon(Icons.playlist_add_rounded),
                label: Text(tr('حمّل وأضف لطابور الترجمة', 'Download and add to translation queue')),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _extracting ? null : () => _fromLink(saveOnly: true),
                icon: const Icon(Icons.save_alt_rounded),
                label: Text(tr('تحميل الفيديو بدون ترجمة', 'Download video without translation')),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openBrowser() async {
    if (_downloading) {
      _snack(tr('انتظر انتهاء التحميل الحالي أو ألغه أولًا.', 'Wait for the current download to finish or cancel it first.'));
      return;
    }
    final cur = _linkCtrl.text.trim();
    final url = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => BrowserPage(initial: cur.startsWith('http') ? cur : null)),
    );
    if (url == null || !mounted) return;
    setState(() {
      _linkCtrl.text = url;
      _directCtrl.clear();
      _options = [];
    });
    _onLinkChanged(url);
    _snack(tr('تم وضع الرابط في خانة "ترجمة فيديو من رابط" ✓', 'Link placed in the "Translate a video from a link" box ✓'));
  }

  Widget _browserCard(TextTheme t) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: _openBrowser,
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            color: Colors.white.withValues(alpha: 0.06),
            border: Border.all(color: kLight.withValues(alpha: 0.2)),
          ),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: kPrimary.withValues(alpha: 0.25), shape: BoxShape.circle),
              child: Icon(Icons.public_rounded, color: kLight),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr('متصفح للبحث عن الفيديو', 'Browser to find the video'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                  Text(tr('افتح أي موقع، وخذ رابط الصفحة اللي فيها الفيديو للتحميل', 'Open any site and take the link of the page that has the video'),
                      style: t.bodySmall?.copyWith(color: Colors.white60)),
                ],
              ),
            ),
            Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: Colors.white54),
          ]),
        ),
      ),
    );
  }

  Widget _navCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Widget? badge,
  }) {
    final t = Theme.of(context).textTheme;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Ink(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            color: Colors.white.withValues(alpha: 0.06),
            border: Border.all(color: kLight.withValues(alpha: 0.2)),
          ),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: kPrimary.withValues(alpha: 0.25), shape: BoxShape.circle),
              child: Icon(icon, color: kLight),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: t.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                  Text(subtitle, style: t.bodySmall?.copyWith(color: Colors.white60)),
                ],
              ),
            ),
            if (badge != null) badge,
            Icon(Directionality.of(context) == TextDirection.rtl ? Icons.chevron_left_rounded : Icons.chevron_right_rounded, color: Colors.white54),
          ]),
        ),
      ),
    );
  }

  Widget _queueCard() {
    return ListenableBuilder(
      listenable: QueueManager.I,
      builder: (context, _) {
        final q = QueueManager.I;
        final active = q.waitingCount;
        final sub = q.items.isEmpty
            ? 'أضف عدة فيديوهات وتُترجم واحدًا بعد الآخر'
            : q.isRunning
                ? 'يعمل الآن • $active بالانتظار • ${q.doneCount} اكتملت'
                : '$active بالانتظار • ${q.doneCount} اكتملت${q.errorCount > 0 ? ' • ${q.errorCount} فشلت' : ''}';
        return _navCard(
          icon: Icons.queue_play_next_rounded,
          title: 'طابور الترجمة',
          subtitle: sub,
          badge: q.isRunning
              ? const Padding(
                  padding: EdgeInsetsDirectional.only(end: 8),
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
                )
              : null,
          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => QueuePage(lang: _lang))),
        );
      },
    );
  }

  Future<void> _open(String path, String name) async {
    if (!await File(path).exists()) {
      _snack(tr('الملف لم يعد موجودًا، اختره من جديد.', 'The file no longer exists, pick it again.'));
      return;
    }
    _recents.removeWhere((m) => m['path'] == path);
    _recents.insert(0, {'path': path, 'name': name});
    if (_recents.length > 8) _recents = _recents.sublist(0, 8);
    await _prefs?.setStringList('recents', _recents.map(jsonEncode).toList());
    if (!mounted) return;
    setState(() {});
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlayerPage(path: path, name: name, lang: _lang, apiKey: _apiKey.trim()),
    ));
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<bool> _confirm(String msg) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(msg),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('إلغاء', 'Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('مسح', 'Delete'))),
        ],
      ),
    );
    return ok == true;
  }

  /// يحذف النسخة المؤقتة التي أنشأها منتقي الملفات (لا يمسّ الملف الأصلي).
  Future<void> _deleteCopy(String? path) async {
    if (path == null || !path.contains('/cache/')) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  Future<void> _removeRecent(Map<String, String> m) async {
    if (!await _confirm(tr('مسح "${m['name'] ?? ''}" من القائمة؟', 'Remove "${m['name'] ?? ''}" from the list?'))) return;
    await _deleteCopy(m['path']);
    _recents.remove(m);
    await _prefs?.setStringList('recents', _recents.map(jsonEncode).toList());
    if (mounted) setState(() {});
  }

  Future<void> _clearRecents() async {
    if (!await _confirm(tr('مسح كل الفيديوهات من القائمة؟', 'Remove all videos from the list?'))) return;
    for (final m in _recents) {
      await _deleteCopy(m['path']);
    }
    _recents = [];
    await _prefs?.setStringList('recents', <String>[]);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final menu = AppMenu(
      lang: _lang,
      onLang: (l) {
        setState(() => _lang = l);
        _prefs?.setString('lang', l.code);
      },
      onQueue: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => QueuePage(lang: _lang))),
      onDownloads: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DownloadsPage())),
      onHistory: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HistoryPage())),
      onUpdate: () => UpdateChecker.checkAndShow(context),
      onSaved: () async {
        final r = await Navigator.of(context).push<SavedPick>(MaterialPageRoute(builder: (_) => const SavedListPage()));
        if (r != null && mounted) await _handleIncomingLink(r.url, forced: r.saveOnly ? 'save' : 'translate');
      },
      onOverlay: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const OverlayPage())),
    );
    return Scaffold(
      key: _sk,
      drawer: rtl ? null : menu,
      endDrawer: rtl ? menu : null,
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [kBgTop, Color(0xFF0D0E1A)],
          ),
        ),
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Row(textDirection: TextDirection.ltr, children: [
                IconButton(
                  tooltip: tr('القائمة', 'Menu'),
                  icon: const Icon(Icons.menu_rounded, size: 28, color: Colors.white),
                  onPressed: () => rtl ? _sk.currentState?.openEndDrawer() : _sk.currentState?.openDrawer(),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Directionality(
                    textDirection: Directionality.of(context),
                    child: Row(children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Image.asset('assets/icon.png', width: 48, height: 48),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tr('مترجم الفيديو', 'Video Translator'), style: t.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
                            Text(tr('ترجمة بالذكاء الاصطناعي (Groq / Gemini)', 'AI translation (Groq / Gemini)'),
                                style: t.bodySmall?.copyWith(color: Colors.white60)),
                          ],
                        ),
                      ),
                    ]),
                  ),
                ),
              ]),
              const SizedBox(height: 28),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(28),
                  onTap: _picking ? null : _pick,
                  child: Ink(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(28),
                      gradient: LinearGradient(
                        begin: Alignment.topRight,
                        end: Alignment.bottomLeft,
                        colors: [kPrimary, kDark],
                      ),
                      boxShadow: [BoxShadow(color: kPrimary.withValues(alpha: 0.33), blurRadius: 30, offset: Offset(0, 12))],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.18), shape: BoxShape.circle),
                          child: _picking
                              ? const SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white))
                              : const Icon(Icons.video_library_rounded, size: 28, color: Colors.white),
                        ),
                        const SizedBox(height: 18),
                        Text(_picking ? tr('جارٍ تجهيز الملف…', 'Preparing the file…') : tr('اختر فيديو من جهازك', 'Pick a video from your device'),
                            style: t.titleLarge?.copyWith(fontWeight: FontWeight.bold, color: Colors.white)),
                        const SizedBox(height: 6),
                        Text(tr('MP4 • MKV • AVI • MOV • WebM • FLV • TS • 3GP وغيرها', 'MP4 • MKV • AVI • MOV • WebM • FLV • TS • 3GP and more'),
                            style: t.bodySmall?.copyWith(color: Colors.white70)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              _browserCard(t),
              const SizedBox(height: 16),
              _linkCard(t),
              if (_recents.isNotEmpty) ...[
                const SizedBox(height: 28),
                Row(children: [
                  Expanded(
                    child: Text(tr('آخر ما شاهدته', 'Recently watched'), style: t.titleMedium?.copyWith(fontWeight: FontWeight.bold)),
                  ),
                  TextButton.icon(
                    onPressed: _clearRecents,
                    icon: const Icon(Icons.delete_sweep_rounded, size: 20),
                    label: Text(tr('مسح الكل', 'Clear all')),
                  ),
                ]),
                const SizedBox(height: 10),
                for (final m in _recents)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: ListTile(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      leading: Icon(Icons.play_circle_fill_rounded, color: kPrimary),
                      title: Text(m['name'] ?? '', maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: IconButton(
                        tooltip: tr('مسح', 'Delete'),
                        icon: const Icon(Icons.delete_outline_rounded),
                        onPressed: () => _removeRecent(m),
                      ),
                      onTap: () => _open(m['path'] ?? '', m['name'] ?? ''),
                    ),
                  ),
              ],
              const SizedBox(height: 24),
              Text(
                tr('تتم الترجمة عبر الإنترنت، ويُحفظ ما تُرجم لكل فيديو فلا يُعاد دفع كلفته عند فتحه ثانيةً.', 'Translation happens online. What was translated is saved per video, so it is not paid for again when reopened.'),
                textAlign: TextAlign.center,
                style: t.bodySmall?.copyWith(color: Colors.white38, height: 1.6),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
