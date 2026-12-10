import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'settings.dart' show tr, Sfx;

/// ⚠️ غيّر هذا السطر إلى مستودعك على GitHub بالشكل: اسم-الحساب/اسم-المستودع
/// مثال: 'ahmed123/video_translator'
const kGithubRepo = 'hamadacapoo1/bynBuild-video_translator';

class UpdateInfo {
  UpdateInfo({required this.version, required this.notes, required this.url});
  final String version; // مثل 1.0.3
  final String notes;
  final String url; // رابط التحميل المباشر لملف الـ APK
}

class UpdateChecker {
  static List<int> _parts(String v) {
    final clean = v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first.split('-').first;
    return clean.split('.').map((e) => int.tryParse(e) ?? 0).toList();
  }

  static bool _isNewer(String latest, String current) {
    final a = _parts(latest), b = _parts(current);
    for (var i = 0; i < 3; i++) {
      final x = i < a.length ? a[i] : 0;
      final y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }

  /// أحدث إصدار وجده آخر فحص على GitHub (للعرض فقط).
  static String? lastSeenTag;

  /// رقم الإصدار من الـ Release: من اسم الـ tag، وإن لم يكن رقمًا نبحث في اسم الـ Release.
  static String _verOf(Map item) {
    final tag = (item['tag_name'] ?? '').toString();
    if (_parts(tag).any((e) => e > 0)) return tag;
    final name = (item['name'] ?? '').toString();
    final m = RegExp(r'\d+\.\d+(\.\d+)?').firstMatch(name);
    return m?.group(0) ?? tag;
  }

  static Future<String> currentVersion() async => (await PackageInfo.fromPlatform()).version;

  /// يرجع null إذا كان التطبيق على آخر إصدار، ويرمي رسالة نصية عند الفشل.
  static Future<UpdateInfo?> check() async {
    if (kGithubRepo.startsWith('OWNER')) {
      throw tr('لم يتم تحديد مستودع GitHub في الكود (ملف updater.dart).', 'No GitHub repository is set in the code (updater.dart file).');
    }
    final current = await currentVersion();
    http.Response r;
    try {
      r = await http.get(
        Uri.parse('https://api.github.com/repos/$kGithubRepo/releases?per_page=50&_=${DateTime.now().millisecondsSinceEpoch}'),
        headers: {
          'Accept': 'application/vnd.github+json',
          'User-Agent': 'video_translator',
          'Cache-Control': 'no-cache',
          'Pragma': 'no-cache',
        },
      ).timeout(const Duration(seconds: 15));
    } on SocketException {
      throw tr('لا يوجد اتصال بالإنترنت.', 'No internet connection.');
    } on http.ClientException {
      throw tr('لا يوجد اتصال بالإنترنت.', 'No internet connection.');
    } on TimeoutException {
      throw tr('انتهت مهلة الاتصال بـ GitHub.', 'The connection to GitHub timed out.');
    }
    if (r.statusCode == 404) throw tr('لا يوجد أي إصدار منشور على GitHub بعد.', 'No release has been published on GitHub yet.');
    if (r.statusCode == 403) throw tr('GitHub رفض الطلب مؤقتًا (كثرة المحاولات). جرّب بعد قليل.', 'GitHub temporarily rejected the request (too many attempts). Try again shortly.');
    if (r.statusCode != 200) throw tr('تعذّر التحقق (رمز ${r.statusCode}).', 'Could not check (code ${r.statusCode}).');

    final list = jsonDecode(utf8.decode(r.bodyBytes));
    if (list is! List || list.isEmpty) {
      throw tr('لا يوجد أي إصدار منشور على GitHub بعد.', 'No release has been published on GitHub yet.');
    }
    // لا نعتمد على ترتيب GitHub (يرتّب بتاريخ الـ commit): نقارن كل الإصدارات
    // ونختار الأعلى رقمًا الأحدث من إصدار الجهاز وفيه ملف APK.
    String? seen, bestVer, bestUrl, pendingVer;
    Map? best;
    var pendingFiles = <String>[];
    for (final item in list) {
      if (item is! Map) continue;
      if (item['draft'] == true) continue;
      final ver = _verOf(item);
      if (ver.isEmpty) continue;
      if (seen == null || _isNewer(ver, seen)) seen = ver;
      if (!_isNewer(ver, current)) continue;
      String? url;
      final names = <String>[];
      final assets = item['assets'];
      if (assets is List) {
        for (final a in assets) {
          if (a is! Map) continue;
          final name = (a['name'] ?? '').toString();
          names.add(name);
          final isApk = name.toLowerCase().endsWith('.apk') || a['content_type'] == 'application/vnd.android.package-archive';
          final link = (a['browser_download_url'] ?? '').toString();
          if (url == null && isApk && link.isNotEmpty) url = link;
        }
      }
      if (url != null) {
        if (bestVer == null || _isNewer(ver, bestVer)) {
          best = item;
          bestVer = ver;
          bestUrl = url;
        }
      } else if (pendingVer == null || _isNewer(ver, pendingVer)) {
        pendingVer = ver;
        pendingFiles = names;
      }
    }
    lastSeenTag = seen;
    if (best != null && bestVer != null && bestUrl != null) {
      return UpdateInfo(
        version: bestVer.replaceFirst(RegExp(r'^[vV]'), ''),
        notes: (best['body'] ?? '')
            .toString()
            .split(RegExp(r'\r?\n'))
            .where((l) => !l.toLowerCase().contains('full changelog'))
            .join('\n')
            .trim(),
        url: bestUrl,
      );
    }
    if (pendingVer != null) {
      final v = pendingVer.replaceFirst(RegExp(r'^[vV]'), '');
      final files = pendingFiles.isEmpty ? tr('بدون ملفات', 'no files') : pendingFiles.join(', ');
      throw tr(
          'الإصدار $v منشور، لكن مفيش ملف APK مرفوع فيه (الملفات: $files). لو البناء لسه شغال جرّب بعد دقايق، ولو خلص ارفع ملف app-release.apk داخل الـ Release.',
          'Version $v is published, but it has no APK file attached (files: $files). If the build is still running try again in a few minutes; otherwise attach app-release.apk to the release.');
    }
    return null;
  }

  /// الزر: يتحقق ثم يعرض النتيجة.
  static Future<void> checkAndShow(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
    UpdateInfo? info;
    String? error;
    String current = '';
    try {
      current = await currentVersion();
      info = await check();
    } catch (e) {
      error = e.toString();
    }
    if (!context.mounted) return;
    Navigator.of(context, rootNavigator: true).pop(); // إغلاق دائرة الانتظار

    if (error != null) {
      messenger.showSnackBar(SnackBar(content: Text(error)));
      return;
    }
    if (info == null) {
      final seen = (lastSeenTag ?? '').replaceFirst(RegExp(r'^[vV]'), '');
      messenger.showSnackBar(SnackBar(
          content: Text(tr('أنت على آخر إصدار ($current) ✓' + (seen.isEmpty ? '' : '\nآخر إصدار على GitHub: $seen'),
              'You are on the latest version ($current) ✓' + (seen.isEmpty ? '' : '\nLatest on GitHub: $seen')))));
      return;
    }
    await _showUpdate(context, info, current);
  }

  static bool _startupDone = false;

  /// عند فتح التطبيق: يتحقق بصمت، ولا يظهر شيء إلا إن وُجد تحديث جديد (مرة لكل تشغيل).
  static Future<void> checkOnStartup(BuildContext context) async {
    if (_startupDone) return;
    _startupDone = true;
    try {
      final current = await currentVersion();
      final info = await check();
      if (info == null || !context.mounted) return;
      await _showUpdate(context, info, current);
    } catch (_) {}
  }

  /// نافذة "يوجد تحديث جديد" مع التحميل والتثبيت.
  static Future<void> _showUpdate(BuildContext context, UpdateInfo info, String current) async {
    final messenger = ScaffoldMessenger.of(context);
    final i = info;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('يوجد تحديث جديد', 'A new update is available')),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(tr('الإصدار الجديد: ${i.version}', 'New version: ${i.version}'), style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(tr('إصدارك الحالي: $current', 'Your current version: $current')),
              if (i.notes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(tr('ما الجديد:', 'What\'s new:'), style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(i.notes, style: const TextStyle(fontSize: 13)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('لاحقًا', 'Later'))),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: i.url));
              messenger.showSnackBar(SnackBar(content: Text(tr('تم نسخ رابط التحميل المباشر', 'Direct download link copied'))));
            },
            child: Text(tr('نسخ الرابط', 'Copy link')),
          ),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('تحميل وتثبيت ⬇️', 'Download and install ⬇️'))),
        ],
      ),
    );
    if (go == true && context.mounted) {
      await _downloadAndInstall(context, i);
    }
  }

  static const _ch = MethodChannel('audio_extractor');

  /// يحمّل الـ APK داخل التطبيق مع شريط تقدّم، ثم يفتح شاشة التثبيت.
  static Future<void> _downloadAndInstall(BuildContext context, UpdateInfo i) async {
    final messenger = ScaffoldMessenger.of(context);
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/update_${i.version}.apk');

    // إن كان الملف محمّلًا بالكامل من محاولة سابقة نستخدمه مباشرة
    final cached = await file.exists() && await file.length() > 1024 * 1024;
    if (!cached) {
      final progress = ValueNotifier<({double? p, String t})>((p: null, t: '…'));
      var cancelled = false;
      if (!context.mounted) return;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => PopScope(
          canPop: false,
          child: AlertDialog(
            title: Text(tr('جارٍ تحميل التحديث', 'Downloading the update')),
            content: ValueListenableBuilder<({double? p, String t})>(
              valueListenable: progress,
              builder: (_, v, __) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(value: v.p, minHeight: 6),
                  const SizedBox(height: 10),
                  Text(v.p == null ? v.t : '${(v.p! * 100).round()}% • ${v.t}', textDirection: TextDirection.ltr),
                ],
              ),
            ),
            actions: [TextButton(onPressed: () => cancelled = true, child: Text(tr('إيقاف', 'Stop')))],
          ),
        ),
      );

      String? error;
      try {
        error = await _fetch(i.url, file, progress, () => cancelled);
      } catch (e) {
        error = tr('تعذّر تحميل التحديث. اضغط تحميل مرة أخرى وسيكمل من مكانه.', 'Could not download the update. Tap Download again and it will resume from where it stopped.');
      }
      if (context.mounted) Navigator.of(context, rootNavigator: true).pop(); // إغلاق نافذة التقدّم
      if (error != null) {
        messenger.showSnackBar(SnackBar(
          content: Text(error.isEmpty ? tr('تم إيقاف التحميل. سيكمل من نفس المكان عند الضغط مرة أخرى.', 'Download stopped. It will resume from the same place when you tap again.') : error),
        ));
        return;
      }
    }

    try {
      final r = await _ch.invokeMethod<String>('install_apk', {'path': file.path});
      if (r == 'signature_mismatch' && context.mounted) {
        // لا نبقي ملف التحديث: لن يُقبل فوق هذه النسخة
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('التوقيع مختلف', 'Different signature')),
            content: Text(
              tr('ملف التحديث موقَّع بمفتاح مختلف عن النسخة المثبّتة حاليًا، ولهذا يرفض أندرويد التحديث فوقها.\n\n'
              'الحل (مرة واحدة فقط):\n'
              '1) احفظ ما تحتاجه من الترجمات كملفات SRT، فمسح التطبيق يمسح سجله.\n'
              '2) امسح النسخة القديمة ثم ثبّت التحديث.\n'
              '3) بعدها تتحدث التحديثات القادمة فوق بعضها بشرط أن يكون مفتاح التوقيع في GitHub ثابتًا '
              '(Secret باسم ANDROID_KEYSTORE_BASE64).', 'The update file is signed with a different key than the installed version, so Android refuses to update over it.\n\nThe fix (one time only):\n1) Save the translations you need as SRT files, because uninstalling the app erases its history.\n2) Uninstall the old version, then install the update.\n3) After that, future updates install over each other as long as the signing key on GitHub stays the same (Secret named ANDROID_KEYSTORE_BASE64).'),
              style: TextStyle(height: 1.6),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('حسنًا', 'OK')))],
          ),
        );
      } else if (r == 'downgrade') {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        messenger.showSnackBar(SnackBar(
          duration: Duration(seconds: 8),
          content: Text(tr('رقم البناء في ملف التحديث أقدم من المثبّت حاليًا، فيرفضه أندرويد. '
              'ابنِ إصدارًا جديدًا من GitHub (Tag جديد) ثم حدّث.', 'The build number in the update file is older than the installed one, so Android rejects it. Build a new release from GitHub (new Tag) and then update.')),
        ));
      } else if (r == 'need_permission') {
        messenger.showSnackBar(SnackBar(
          duration: Duration(seconds: 8),
          content: Text(tr('فعّل \"السماح من هذا المصدر\" لهذا التطبيق، ثم ارجع واضغط زرار التحديث تاني '
              '(التحميل محفوظ ومش هيتعاد).', 'Enable "Allow from this source" for this app, then come back and tap the update button again (the download is saved and will not repeat).')),
        ));
      }
    } on PlatformException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(tr('تعذّر فتح شاشة التثبيت: ${e.message ?? e.code}', 'Could not open the install screen: ${e.message ?? e.code}'))));
    }
  }

  static const _segCount = 6; // عدد الاتصالات المتوازية
  static const _ua = 'video_translator';
  static String get _noNet => tr('لا يوجد اتصال بالإنترنت. اضغط تحميل مرة أخرى وسيكمل من مكانه.', 'No internet connection. Tap Download again and it will resume from where it stopped.');
  static String get _stalled => tr('توقّف التحميل. تأكد من الاتصال، وسيكمل من نفس المكان عند المحاولة التالية.', 'Download stopped. Check the connection, and it will resume from the same place on the next try.');

  static String _mb(int b) => (b / (1024 * 1024)).toStringAsFixed(1);

  /// يحمّل الـ APK على عدة اتصالات متوازية (أسرع)، ويحفظ كل جزء في ملف مستقل
  /// فإن توقّف التحميل لأي سبب يكمل من حيث وقف، حتى بعد إغلاق التطبيق.
  /// يرجع null عند النجاح، و'' عند الإيقاف اليدوي، أو رسالة الخطأ.
  static Future<String?> _fetch(
    String url,
    File file,
    ValueNotifier<({double? p, String t})> progress,
    bool Function() cancelled,
  ) async {
    final uri = Uri.parse(url);

    // 1) فحص سريع: حجم الملف ودعم التحميل المجزّأ
    int? total;
    var ranged = false;
    final probe = http.Client();
    try {
      final req = http.Request('GET', uri)
        ..headers['User-Agent'] = _ua
        ..headers['Range'] = 'bytes=0-0';
      final resp = await probe.send(req).timeout(const Duration(seconds: 30));
      if (resp.statusCode == 206) {
        final m = RegExp(r'/(\d+)\s*$').firstMatch(resp.headers['content-range'] ?? '');
        total = m == null ? null : int.tryParse(m.group(1)!);
        ranged = total != null && total > 0;
      } else if (resp.statusCode == 200) {
        total = resp.contentLength;
      } else {
        return tr('تعذّر تحميل التحديث (رمز ${resp.statusCode}).', 'Could not download the update (code ${resp.statusCode}).');
      }
    } on SocketException {
      return _noNet;
    } on http.ClientException {
      return _noNet;
    } on TimeoutException {
      return _stalled;
    } catch (_) {
      return tr('تعذّر تحميل التحديث.', 'Could not download the update.');
    } finally {
      probe.close();
    }

    File seg(int k) => File('${file.path}.p$k');
    final meta = File('${file.path}.meta');
    Future<void> dropParts() async {
      for (var k = 0; k < _segCount; k++) {
        try {
          if (await seg(k).exists()) await seg(k).delete();
        } catch (_) {}
      }
      try {
        if (await meta.exists()) await meta.delete();
      } catch (_) {}
    }

    // 2) الخادم لا يدعم التجزئة: تحميل عادي (بلا استئناف)
    if (!ranged) {
      await dropParts();
      final client = http.Client();
      try {
        final req = http.Request('GET', uri)..headers['User-Agent'] = _ua;
        final resp = await client.send(req).timeout(const Duration(seconds: 30));
        if (resp.statusCode != 200) return tr('تعذّر تحميل التحديث (رمز ${resp.statusCode}).', 'Could not download the update (code ${resp.statusCode}).');
        final sink = seg(0).openWrite();
        var got = 0;
        try {
          await for (final c in resp.stream.timeout(const Duration(seconds: 30))) {
            if (cancelled()) break;
            sink.add(c);
            got += c.length;
            progress.value = (
              p: (total != null && total > 0) ? got / total : null,
              t: '${_mb(got)}${total != null && total > 0 ? ' / ${_mb(total)}' : ''} MB',
            );
          }
        } finally {
          await sink.close();
        }
        if (cancelled()) {
          await dropParts();
          return '';
        }
        if (total != null && total > 0 && got != total) {
          await dropParts();
          return tr('التحميل ما اكتملش. جرّب تاني.', 'The download did not complete. Try again.');
        }
        await seg(0).rename(file.path);
        return null;
      } on SocketException {
        await dropParts();
        return _noNet;
      } on http.ClientException {
        await dropParts();
        return _noNet;
      } on TimeoutException {
        await dropParts();
        return _stalled;
      } catch (_) {
        await dropParts();
        return tr('تعذّر تحميل التحديث.', 'Could not download the update.');
      } finally {
        client.close();
      }
    }

    // 3) تحميل مجزّأ مع استئناف
    final tot = total!;
    final n = _segCount;
    var valid = false;
    try {
      if (await meta.exists()) {
        final m = jsonDecode(await meta.readAsString()) as Map<String, dynamic>;
        valid = m['total'] == tot && m['n'] == n && m['url'] == url;
      }
    } catch (_) {}
    if (!valid) {
      await dropParts();
      await meta.writeAsString(jsonEncode({'total': tot, 'n': n, 'url': url}));
    }

    final size = (tot + n - 1) ~/ n;
    final starts = <int>[for (var k = 0; k < n; k++) k * size];
    final lens = <int>[for (var k = 0; k < n; k++) math.max(0, math.min(tot, k * size + size) - k * size)];
    final got = List<int>.filled(n, 0);
    for (var k = 0; k < n; k++) {
      final f = seg(k);
      var have = await f.exists() ? await f.length() : 0;
      if (have > lens[k]) {
        await f.delete();
        have = 0;
      }
      got[k] = have;
    }

    final startBytes = got.fold<int>(0, (a, b) => a + b);
    final sw = Stopwatch()..start();
    var lastUi = DateTime.fromMillisecondsSinceEpoch(0);
    void report({bool force = false}) {
      final now = DateTime.now();
      if (!force && now.difference(lastUi).inMilliseconds < 150) return;
      lastUi = now;
      final sum = got.fold<int>(0, (a, b) => a + b);
      final secs = sw.elapsedMilliseconds / 1000;
      final speed = secs >= 1 ? ' • ${_mb(((sum - startBytes) / secs).round())} MB/s' : '';
      progress.value = (p: sum / tot, t: '${_mb(sum)} / ${_mb(tot)} MB$speed');
    }

    report(force: true);

    var abort = false;
    String? fail;
    bool stop() => abort || cancelled();

    Future<void> work(int k) async {
      final f = seg(k);
      var fails = 0;
      while (!stop() && got[k] < lens[k]) {
        final client = http.Client();
        IOSink? sink;
        try {
          got[k] = await f.exists() ? await f.length() : 0;
          if (got[k] >= lens[k]) break;
          final from = starts[k] + got[k];
          final req = http.Request('GET', uri)
            ..headers['User-Agent'] = _ua
            ..headers['Range'] = 'bytes=$from-${starts[k] + lens[k] - 1}';
          final resp = await client.send(req).timeout(const Duration(seconds: 30));
          if (resp.statusCode != 206) throw const HttpException('range');
          sink = f.openWrite(mode: FileMode.append);
          await for (final c in resp.stream.timeout(const Duration(seconds: 30))) {
            if (stop()) break;
            final room = lens[k] - got[k];
            if (room <= 0) break;
            final chunk = c.length > room ? c.sublist(0, room) : c;
            sink.add(chunk);
            got[k] += chunk.length;
            report();
          }
          await sink.flush();
          fails = 0;
        } catch (_) {
          fails++;
          if (fails > 8) rethrow;
          await Future.delayed(Duration(seconds: math.min(fails * 2, 10)));
        } finally {
          try {
            await sink?.close();
          } catch (_) {}
          client.close();
        }
      }
    }

    Future<void> safe(int k) async {
      try {
        await work(k);
      } catch (_) {
        abort = true;
        fail ??= _stalled;
      }
    }

    await Future.wait([for (var k = 0; k < n; k++) safe(k)]);
    report(force: true);
    if (fail != null) return fail; // الأجزاء المحمّلة تبقى محفوظة للاستئناف
    if (cancelled()) return '';

    // 4) تأكيد الأحجام ثم تجميع الأجزاء في ملف الـ APK
    for (var k = 0; k < n; k++) {
      final have = await seg(k).exists() ? await seg(k).length() : 0;
      if (have != lens[k]) {
        try {
          if (await seg(k).exists()) await seg(k).delete();
        } catch (_) {}
        return tr('جزء من التحميل ناقص. اضغط تحميل مرة أخرى وسيكمل.', 'Part of the download is missing. Tap Download again and it will continue.');
      }
    }
    progress.value = (p: null, t: tr('جارٍ تجهيز الملف…', 'Preparing the file…'));
    final merged = File('${file.path}.merge');
    final out = merged.openWrite();
    try {
      for (var k = 0; k < n; k++) {
        await out.addStream(seg(k).openRead());
      }
    } finally {
      await out.close();
    }
    if (await merged.length() != tot) {
      try {
        await merged.delete();
      } catch (_) {}
      await dropParts();
      return tr('تعذّر تجميع الملف. اضغط تحميل مرة أخرى.', 'Could not assemble the file. Tap Download again.');
    }
    await merged.rename(file.path);
    await dropParts();
    return null;
  }
}
